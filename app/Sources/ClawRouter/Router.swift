import AppKit
import Observation
import ServiceManagement

/// Everything the app knows comes from running `cr`; it keeps no accounts of its own.
@MainActor @Observable final class Router {
    static let shared = Router()

    /// The folder with `cr`: inside the app, or another one while developing.
    nonisolated static let home = ProcessInfo.processInfo.environment["CLAWROUTER_HOME"].map { URL(filePath: $0) }
        ?? Bundle.main.resourceURL!.appending(path: "claw-router")
    nonisolated static var cr: String { home.appending(path: "cr").path }

    var scans: [String: Scan] = [:]
    var scanning: Set<String> = []
    var statuses: [Status] = []
    var cloud: Cloud?
    var projects: [Project] = []
    var refreshing = false
    var error: String?
    var commandInstalled = false
    var opensAtLogin = SMAppService.mainApp.status == .enabled

    private var environment: [String: String]?
    private var asked: [String: Int] = [:]        // so that a slow, older scan never replaces a newer one
    private(set) var binOnPath = true
    private var timer: Timer?

    var accounts: [Status.Account] { statuses.flatMap(\.accounts) }
    func accounts(_ service: Service) -> [Status.Account] { statuses.first { $0.provider == service.id }?.accounts ?? [] }
    var claude: Status? { statuses.first { $0.provider == "claude" } }
    func policy(_ s: Service) -> String? { statuses.first { $0.provider == s.id }?.policy }
    /// Signed in on this Mac, but not in the list yet.
    var found: [Service] { Service.all.filter { scans[$0.id].map { $0.signedIn == true && !$0.added } ?? false } }
    /// The number in the menu bar: what the account in use has left.
    var headline: (Service, Int)? {
        let all = accounts.filter { $0.enabled && $0.left != nil }
        guard let a = all.first(where: \.mainLogin) ?? all.first else { return nil }
        return (Service.named(a.provider), a.left!)
    }

    // MARK: Running cr

    struct Result { let code: Int32; let out, err: String }

    /// The PATH of the user's terminal; an app opened from the Finder gets a bare one.
    func shellEnvironment() async -> [String: String] {
        if let environment { return environment }
        var env = ProcessInfo.processInfo.environment
        for key in ["CLAUDE_CONFIG_DIR", "CODEX_HOME", "CR_ACCOUNT"] { env[key] = nil }
        env["CR_NO_ADOPT"] = "1"                  // only what is chosen here is added
        let shell = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
        let probe = await Self.launch(shell, ["-ilc", "/usr/bin/printf '\\n<cr>%s</cr><home>%s</home>\\n' \"$PATH\" \"$CR_HOME\""], env, timeout: 6)
        let theirs = probe.out.firstMatch(of: /<cr>([^<]*)<\/cr>/).map { String($0.1) }
        // The same accounts as the terminal, also when they are kept in another folder.
        if let folder = probe.out.firstMatch(of: /<home>([^<]+)<\/home>/) { env["CR_HOME"] = String(folder.1) }
        let home = NSHomeDirectory()
        binOnPath = theirs?.split(separator: ":").contains { $0 == "\(home)/.local/bin" } ?? true
        env["PATH"] = [theirs, env["PATH"], "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin:/bin:/usr/sbin:/sbin"]
            .compactMap(\.self).joined(separator: ":")
        env["NO_COLOR"] = "1"
        environment = env
        return env
    }

    @discardableResult func run(_ args: String...) async -> Result { await run(args) }
    @discardableResult func run(_ args: [String]) async -> Result {
        await Self.launch("/bin/bash", [Self.cr] + args, await shellEnvironment(), timeout: 120)
    }

    nonisolated static func launch(_ path: String, _ args: [String], _ env: [String: String], timeout: Double) async -> Result {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let p = Process(), out = Pipe(), err = Pipe()
                p.executableURL = URL(filePath: path); p.arguments = args; p.environment = env
                p.currentDirectoryURL = URL(filePath: NSHomeDirectory())
                p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = err
                do { try p.run() } catch { return done.resume(returning: Result(code: 127, out: "", err: error.localizedDescription)) }
                let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                // Both pipes at once, or a full one would block the other.
                var e = Data(); let group = DispatchGroup()
                DispatchQueue.global().async(group: group) { e = err.fileHandleForReading.readDataToEndOfFile() }
                let o = out.fileHandleForReading.readDataToEndOfFile()
                group.wait(); p.waitUntilExit(); stop.cancel()
                done.resume(returning: Result(code: p.terminationStatus, out: String(decoding: o, as: UTF8.self), err: String(decoding: e, as: UTF8.self)))
            }
        }
    }

    /// Run a command that changes something, then show the new state or what went wrong.
    @discardableResult func perform(_ args: String...) async -> Bool {
        let r = await run(args)
        if r.code != 0 { error = Self.message(r.err) }
        await load()
        return r.code == 0
    }

    /// The last thing cr said, without its "cr" prefix.
    nonisolated static func message(_ text: String) -> String {
        let line = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } ?? "Something went wrong."
        return line.hasPrefix("cr ") ? String(line.dropFirst(3)).capitalizedFirst : line.capitalizedFirst
    }

    // MARK: Reading

    @discardableResult func load() async -> Bool {
        let r = await run("status", "--json", "--all")
        if let list = try? JSONDecoder().decode([Status].self, from: Data(r.out.utf8)) { statuses = list }
        else { error = "Could not read your accounts. \(Self.message(r.err))" }
        let link = URL(filePath: NSHomeDirectory() + "/.local/bin/cr").resolvingSymlinksInPath()
        commandInstalled = FileManager.default.fileExists(atPath: link.deletingLastPathComponent().appending(path: "lib/switch.sh").path)
        return r.code == 0
    }

    /// `quiet` looks again without showing that it does.
    func scan(_ services: [Service] = Service.all, quiet: Bool = false) async {
        if !quiet { scanning.formUnion(services.map(\.id)) }
        for s in services { asked[s.id, default: 0] += 1 }
        let mine = asked
        _ = await shellEnvironment()
        await withTaskGroup(of: Void.self) { group in
            for s in services {
                group.addTask { @MainActor in
                    let r = await self.run("scan", s.id)
                    guard self.asked[s.id] == mine[s.id] else { return }
                    // Without an answer the service is shown as "could not be checked".
                    self.scans[s.id] = (try? JSONDecoder().decode(Scan.self, from: Data(r.out.utf8)))
                        ?? Scan(provider: s.id, installed: true, signedIn: nil, email: nil, plan: nil, added: false, accounts: 0)
                    self.scanning.remove(s.id)
                }
            }
        }
        await load()
    }

    func loadCloud() async {
        let r = await run("cloud", "--json")
        cloud = try? JSONDecoder().decode(Cloud.self, from: Data(r.out.utf8))
    }

    func loadProjects() async {
        let r = await run("team", "list", "--json")
        if let list = try? JSONDecoder().decode([Project].self, from: Data(r.out.utf8)) { projects = list }
    }

    /// Opens the chief in Terminal. When it is open already, `cr` brings its window to the front, or says where it is.
    func openChief() async -> String? {
        let env = await shellEnvironment()
        // The folders of lib/common.sh: the second is that of older installations.
        let homes = env["CR_HOME"].flatMap { $0.isEmpty ? nil : [$0] } ?? [NSHomeDirectory() + "/.claw-router", NSHomeDirectory() + "/.claude-router"]
        for folder in homes.map({ $0 + "/chief" }) {
            guard let pid = (try? String(contentsOfFile: folder + "/pid", encoding: .utf8)).flatMap({ Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
                  await Self.launch("/bin/ps", ["-p", "\(pid)", "-o", "command="], env, timeout: 5).out.contains(folder + "/settings.json") else { continue }
            let r = await run("chief")
            return r.code == 0 ? nil : Self.message(r.err)
        }
        await openTerminal(["/bin/bash", Self.cr, "chief"])
        return nil
    }

    /// Saves a file from Agent Drive in Downloads and shows it there. Returns what went wrong.
    func download(_ path: String) async -> String? {
        let name = URL(filePath: path).lastPathComponent
        let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appending(path: "Agent Drive \(UUID().uuidString.prefix(8))")
        let file = folder.appending(path: name)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return error.localizedDescription }
        let r = await Self.launch("/usr/bin/env", ["agent-drive", "get", path, file.path], await shellEnvironment(), timeout: 300)
        guard r.code == 0 else { try? FileManager.default.removeItem(at: folder); return Self.message(r.err) }
        NSWorkspace.shared.activateFileViewerSelecting([file])
        return nil
    }

    func addFound(_ services: [Service]) async {
        for s in services {
            let r = await run("--provider", s.id, "add-current")
            if r.code != 0 { error = Self.message(r.err) }
        }
        await scan(services)
        await refresh()
    }

    func refresh() async {
        guard !refreshing else { return }
        refreshing = true; defer { refreshing = false }
        await run("status", "--refresh", "--all", "--quiet")
        await load()
    }

    /// Read new usage every five minutes, unless something else just did, like `cr menubar install`.
    func keepFresh() {
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 300, repeats: true) { _ in Task { @MainActor in await self.tick() } }
        Task { await tick() }
    }
    private func tick() async {
        await load()
        let old = Date.now.addingTimeInterval(-240)
        if accounts.contains(where: { $0.enabled && $0.kind == "subscription" && ($0.checked ?? .distantPast) < old }) { await refresh() }
    }

    // MARK: The Mac around it

    /// Opened from the disk image, the app would leave links to a place that goes away.
    var isInstalled: Bool { ["/Applications/", NSHomeDirectory() + "/Applications/"].contains { Bundle.main.bundlePath.hasPrefix($0) } }

    func setOpensAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { self.error = "macOS did not allow that: \(error.localizedDescription)" }
        opensAtLogin = SMAppService.mainApp.status == .enabled
        if on && SMAppService.mainApp.status == .requiresApproval {
            self.error = "It is turned off in System Settings. Turn on Claw Router under Login Items there."
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    func installCommand() {
        let bin = URL(filePath: NSHomeDirectory()).appending(path: ".local/bin")
        do {
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            // A link to a copy that is gone is no use to anybody.
            let link = bin.appending(path: "cr").path
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) != nil, !FileManager.default.fileExists(atPath: link) {
                try FileManager.default.removeItem(atPath: link)
            }
            try FileManager.default.createSymbolicLink(at: bin.appending(path: "cr"), withDestinationURL: URL(filePath: Self.cr))
            commandInstalled = true
        } catch { self.error = "Could not add the command: \(error.localizedDescription)" }
    }

    /// For what needs a real terminal window: opens the user's own terminal app.
    func openTerminal(_ command: [String], note: String? = nil) async {
        let env = await shellEnvironment()
        let words = command.map(Self.quote).joined(separator: " ")
        let file = FileManager.default.temporaryDirectory.appending(path: "claw-router-\(UUID().uuidString).command")
        let text = """
        #!/bin/bash
        rm -f "$0"
        export PATH=\(Self.quote(env["PATH"] ?? ""))
        \(env["CR_HOME"].map { "export CR_HOME=" + Self.quote($0) } ?? "unset CR_HOME")
        cd ~; clear
        \(note.map { "echo \(Self.quote($0)); echo" } ?? "")
        \(words)

        """
        do {
            try text.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            if !NSWorkspace.shared.open(file) { error = "Could not open a terminal window." }
        } catch { self.error = "Could not open a terminal window: \(error.localizedDescription)" }
    }
    nonisolated static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
