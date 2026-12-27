import SwiftUI

/// The tools `cr` knows, with what the app needs to show and sign in to them.
struct Service: Identifiable, Hashable {
    enum SignIn { case browser, terminal }

    let id, name: String
    let color: Color
    let install: URL          // where to get the tool
    let account: String       // the site to change accounts on before adding another
    var signIn = SignIn.browser
    var several = true        // can hold more than one login

    static let all = [
        Service(id: "claude", name: "Claude", color: Color(red: 0.87, green: 0.42, blue: 0.27),
                install: URL(string: "https://claude.com/product/claude-code")!, account: "claude.ai"),
        Service(id: "codex", name: "Codex", color: Color(red: 0.06, green: 0.60, blue: 0.50),
                install: URL(string: "https://developers.openai.com/codex/cli")!, account: "chatgpt.com"),
        Service(id: "devin", name: "Devin", color: Color(red: 0.18, green: 0.45, blue: 0.88),
                install: URL(string: "https://docs.devin.ai/cli")!, account: "app.devin.ai"),
        Service(id: "cursor", name: "Cursor", color: Color(red: 0.42, green: 0.45, blue: 0.50),
                install: URL(string: "https://cursor.com/cli")!, account: "cursor.com"),
        Service(id: "gemini", name: "Gemini", color: Color(red: 0.23, green: 0.53, blue: 0.95),
                install: URL(string: "https://geminicli.com")!, account: "google.com", signIn: .terminal, several: false),
        Service(id: "antigravity", name: "Antigravity", color: Color(red: 0.10, green: 0.45, blue: 0.91),
                install: URL(string: "https://antigravity.google")!, account: "google.com", signIn: .terminal, several: false),
        Service(id: "grok", name: "Grok", color: Color(red: 0.36, green: 0.38, blue: 0.44),
                install: URL(string: "https://docs.x.ai/build/overview")!, account: "x.ai"),
        Service(id: "opencode", name: "OpenCode", color: Color(red: 0.72, green: 0.52, blue: 0.16),
                install: URL(string: "https://opencode.ai/download")!, account: "opencode.ai", signIn: .terminal),
    ]
    static func named(_ id: String) -> Service { all.first { $0.id == id } ?? all[0] }

    /// For text: the grey ones would be hard to read on a dark menu.
    var ink: Color { ["cursor", "grok"].contains(id) ? .primary.opacity(0.75) : color }

    var logo: NSImage {
        let image = NSImage(contentsOf: Router.home.appending(path: "menubar/logos/\(id).svg")) ?? NSImage()
        image.isTemplate = true
        return image
    }
}

/// One line of `cr scan`.
struct Scan: Decodable, Equatable {
    let provider: String
    let installed: Bool
    let signedIn: Bool?       // nil: could not be checked
    let email, plan: String?
    let added: Bool
    let accounts: Int
}

/// `cr cloud --json`: where sandboxes run, and which ones there are.
struct Cloud: Decodable, Equatable {
    struct Provider: Decodable, Equatable, Hashable { let name: String; let problems: [String] }
    struct Sandbox: Decodable, Equatable, Identifiable {
        let id, name, provider, state: String
        let running: Bool
        let startedAt: String?
        var started: Date? {
            startedAt.flatMap { (try? Date($0, strategy: .iso8601)) ?? (try? Date($0, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) }
        }
    }
    let installed: Bool
    let providers: [Provider]
    let sandboxes: [Sandbox]
    let errors: [String]
    var running: [Sandbox] { sandboxes.filter(\.running) }
    /// "9 suspended, 1 stopped"
    func resting(_ provider: String) -> String {
        Dictionary(grouping: sandboxes.filter { !$0.running && $0.provider == provider }, by: \.state).sorted { $0.key < $1.key }
            .map { "\($0.value.count) \($0.key)" }.joined(separator: ", ")
    }
}

/// `cr team list --json`: the projects that agents of the chief work on.
struct Project: Decodable, Equatable, Identifiable {
    let name, dir, place, state, headline: String
    let since: String
    let branch: String?
    /// Links and files in Agent Drive from its reports, newest first.
    let results: [String]?
    /// A finished one-off that the user has seen.
    let folded: Bool?
    var id: String { name }
    private var latest: ArraySlice<String> { (results ?? []).prefix(6) }      // more would make the menu long
    var links: [URL] { latest.compactMap { URL(string: $0) }.filter { ["http", "https"].contains($0.scheme) && $0.host() != nil } }
    var driveFiles: [String] { latest.filter { $0.hasPrefix("Agent Drive: /") && !$0.hasSuffix("/") }.map { String($0.dropFirst("Agent Drive: ".count)) } }
    /// "25 min", "3 h" or "2 days" in its present state.
    func age(_ now: Date = .now) -> String {
        guard let then = try? Date(since, strategy: .iso8601) else { return "" }
        let m = max(0, Int(now.timeIntervalSince(then) / 60))
        return m < 60 ? "\(m) min" : m < 2880 ? "\(m / 60) h" : "\(m / 1440) days"
    }
    var working: Bool { state == "working" }
    var needsYou: Bool { ["question", "blocked", "failed", "interrupted"].contains(state) }
    /// In the menu's words.
    var status: String {
        switch state {
        case "working": "Working"
        case "question": "Has a question"
        case "blocked": "Blocked"
        case "failed": "Failed"
        case "interrupted": "Interrupted"
        case "stopped": "Stopped"
        default: "Done"
        }
    }
}

/// One service in `cr status --json --all`.
struct Status: Decodable, Equatable {
    struct AutoSwitch: Decodable, Equatable { let on: Bool; let at: Int }
    struct Window: Decodable, Equatable, Hashable { let label: String; let leftPct: Int; let resetsAt: String? }
    struct Resets: Decodable, Equatable { let available: Int? }
    struct Account: Decodable, Equatable, Identifiable {
        let name, provider, kind: String
        let email, workspace, plan: String?
        let enabled, loginExpired, mainLogin, exhausted, stale: Bool
        let checkedAt: String?
        let resetCredits: Resets?
        let windows: [Window]
        var id: String { "\(provider)/\(name)" }
        var left: Int? { windows.map(\.leftPct).min() }
        var checked: Date? { checkedAt.flatMap { try? Date($0, strategy: .iso8601) } }
        /// Several workspaces can share an email address, so those are told apart.
        var title: String { (email.flatMap { $0.isEmpty ? nil : $0 }) ?? name }
        var detail: String { [plan, workspace == "personal" ? nil : workspace].compactMap(\.self).joined(separator: " · ") }
    }
    let provider, policy: String
    let autoSwitch: AutoSwitch
    let accounts: [Account]
}
