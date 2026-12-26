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
    var refreshing = false
    var error: String?
    var commandInstalled = false
    var opensAtLogin = SMAppService.mainApp.status == .enabled

    private var environment: [String: String]?
    private var timer: Timer?

    var accounts: [Status.Account] { statuses.flatMap(\.accounts) }
    func accounts(_ service: Service) -> [Status.Account] { statuses.first { $0.provider == service.id }?.accounts ?? [] }
    var claude: Status? { statuses.first { $0.provider == "claude" } }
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
        let shell = getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
        let probe = await Self.launch(shell, ["-ilc", "/usr/bin/printf '\\n<cr>%s</cr>\\n' \"$PATH\""], env, timeout: 6)
        let theirs = probe.out.firstMatch(of: /<cr>([^<]*)<\/cr>/).map { String($0.1) }
        let home = NSHomeDirectory()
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

    func load() async {
        let r = await run("status", "--json", "--all")
        if let list = try? JSONDecoder().decode([Status].self, from: Data(r.out.utf8)) { statuses = list }
        else { error = "Could not read your accounts. \(Self.message(r.err))" }
        let link = NSHomeDirectory() + "/.local/bin/cr"
        commandInstalled = FileManager.default.fileExists(atPath: link)
    }

    func scan(_ services: [Service] = Service.all) async {
        scanning.formUnion(services.map(\.id))
        _ = await shellEnvironment()
        await withTaskGroup(of: Void.self) { group in
            for s in services {
                group.addTask { @MainActor in
                    let r = await self.run("scan", s.id)
                    // Without an answer the service is shown as "could not be checked".
                    self.scans[s.id] = (try? JSONDecoder().decode(Scan.self, from: Data(r.out.utf8)))
                        ?? Scan(provider: s.id, installed: true, signedIn: nil, email: nil, plan: nil, added: false, accounts: 0)
                    self.scanning.remove(s.id)
                }
            }
        }
        await load()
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

    /// Read new usage every five minutes, unless `cr menubar install` already does.
    func keepFresh() {
        guard timer == nil else { return }
        timer = .scheduledTimer(withTimeInterval: 300, repeats: true) { _ in Task { @MainActor in await self.tick() } }
        Task { await tick() }
    }
    private func tick() async {
        await load()
        let agent = NSHomeDirectory() + "/Library/LaunchAgents/com.clawrouter.refresh.plist"
        // Nothing is read before there is an account, so setup finds the Mac as it was.
        if !accounts.isEmpty && !FileManager.default.fileExists(atPath: agent) { await refresh() }
    }

    // MARK: The Mac around it

    /// Opened from the disk image, the app would leave links to a place that goes away.
    var isInstalled: Bool { ["/Applications/", NSHomeDirectory() + "/Applications/"].contains { Bundle.main.bundlePath.hasPrefix($0) } }

    func setOpensAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { self.error = "macOS did not allow that: \(error.localizedDescription)" }
        opensAtLogin = SMAppService.mainApp.status == .enabled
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
