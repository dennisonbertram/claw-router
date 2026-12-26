import AppKit
import Observation

/// One `cr login` running in a terminal of its own, because the tools print
/// their link, and ask for a code, only to a terminal.
@MainActor @Observable final class SignIn: Identifiable {
    /// The one that is running, so that quitting can end it.
    static var current: SignIn?

    enum State: Equatable { case waiting, added(String), renewed, failed(String) }

    nonisolated let id = UUID()
    let service: Service
    let account: String?              // renew this one, instead of adding
    var state = State.waiting
    var link: URL?
    var wantsCode = false

    private var process: Process?
    private var terminal: FileHandle?
    private var text = ""
    private var cancelled = false

    init(_ service: Service, account: String? = nil) { self.service = service; self.account = account }

    func start(_ router: Router) async {
        state = .waiting; link = nil; wantsCode = false; text = ""; cancelled = false
        let env = await router.shellEnvironment()
        guard !cancelled else { return }
        let before = Set(router.accounts.map(\.id))
        // The first Claude account goes where open sessions look, so they can be moved later.
        let first = service.id == "claude" && !router.accounts(service).contains(where: \.mainLogin)
        var main: Int32 = 0, side: Int32 = 0
        var size = winsize(ws_row: 50, ws_col: 4000, ws_xpixel: 0, ws_ypixel: 0)   // wide, so that no link wraps
        guard openpty(&main, &side, nil, nil, &size) == 0 else { state = .failed("Could not start the sign-in."); return }
        let reader = FileHandle(fileDescriptor: main, closeOnDealloc: true), writer = FileHandle(fileDescriptor: side, closeOnDealloc: true)
        let p = Process()
        p.executableURL = URL(filePath: "/bin/bash")
        p.arguments = [Router.cr] + (account.map { ["login", $0] } ?? (first ? ["login", "--main"] : ["--provider", service.id, "login"]))
        p.environment = env.merging(["TERM": "xterm-256color"]) { $1 }
        p.currentDirectoryURL = URL(filePath: NSHomeDirectory())
        p.standardInput = writer; p.standardOutput = writer; p.standardError = writer
        reader.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            Task { @MainActor in self.read(String(decoding: data, as: UTF8.self)) }
        }
        Self.current = self
        let code: Int32 = await withCheckedContinuation { done in
            p.terminationHandler = { done.resume(returning: $0.terminationStatus) }
            do { try p.run(); process = p; terminal = reader }
            catch { p.terminationHandler = nil; done.resume(returning: 127) }
        }
        process = nil
        if Self.current === self { Self.current = nil }
        try? await Task.sleep(for: .milliseconds(150))     // its last words
        reader.readabilityHandler = nil; terminal = nil
        // It may have finished just before it was cancelled, so look either way.
        await router.scan([service])
        guard !cancelled else { return }
        if code != 0 { state = .failed(Self.reason(text)) }
        else if await !router.load() { state = .failed("You are signed in, but your accounts could not be read. Try again in a moment.") }
        else if let new = router.accounts.first(where: { $0.provider == service.id && !before.contains($0.id) }) { state = .added(new.title) }
        else { state = .renewed }
        if code == 0 { Task { await router.refresh() } }
    }

    private func read(_ chunk: String) {
        text += chunk
        let plain = Self.plain(text)
        if link == nil { link = Self.link(plain) }
        if plain.localizedCaseInsensitiveContains("paste code") { wantsCode = true }
    }

    func send(code: String) {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        try? terminal?.write(contentsOf: Data((clean + "\r").utf8))
    }

    /// Stops the tool, not `cr`, so that cr can clean up after it. The tool may not
    /// have started yet, or have helpers, so this goes on until cr is done. What cr
    /// runs itself takes a moment only; what is still there the next time is the tool.
    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        guard let p = process else { return }
        Task {
            var last: Set<pid_t> = []
            for _ in 0..<25 where p.isRunning {
                let now = Set(Self.leaves(p.processIdentifier)).subtracting([p.processIdentifier])
                for pid in now.intersection(last) { kill(pid, SIGTERM) }
                last = now
                try? await Task.sleep(for: .milliseconds(400))
            }
            if p.isRunning { p.terminate() }
        }
    }

    nonisolated static func leaves(_ pid: pid_t) -> [pid_t] {
        var buffer = [pid_t](repeating: 0, count: 256)
        let n = Int(proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size)))
        let children = buffer.prefix(max(0, min(n, buffer.count))).filter { $0 > 0 }
        return children.isEmpty ? [pid] : children.flatMap(leaves)
    }

    /// Terminal output without colours, links and cursor movement.
    nonisolated static func plain(_ s: String) -> String {
        s.replacing(/\u{1B}\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\)/, with: "")
            .replacing(/\u{1B}\[[0-9;?]*[A-Za-z]/, with: "")
            .replacing("\r", with: "")
    }
    nonisolated static func link(_ plain: String) -> URL? {
        // Only a finished line: the rest of the link may still be on its way.
        guard let m = plain.firstMatch(of: /(https:\/\/[^\s"<>]+)\s/) else { return nil }
        return URL(string: String(m.1))
    }
    nonisolated static func reason(_ text: String) -> String {
        let said = Router.message(plain(text))
        return said.contains("login did not finish") || said.contains("login failed") ? "The sign-in did not finish, so nothing was added." : said
    }
}
