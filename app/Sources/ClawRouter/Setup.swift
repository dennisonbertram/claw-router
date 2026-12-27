import SwiftUI

struct Setup: View {
    enum Step: Int, CaseIterable { case welcome, subscriptions, options, done }

    @Environment(Router.self) private var router
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("setupFinished") private var finished = false
    @State private var step: Step
    @State private var signIn: SignIn?
    @Namespace private var glass

    init(step: Step) { _step = State(initialValue: step) }

    var body: some View {
        ZStack {
            Streams(order: Double(step.rawValue) / 3, faint: step == .subscriptions || step == .options)
            VStack(spacing: 0) {
                Group {
                    switch step {
                    case .welcome: welcome
                    case .subscriptions: subscriptions
                    case .options: options
                    case .done: done
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.blurReplace)
                bar
            }
            .disabled(signIn != nil).blur(radius: signIn == nil ? 0 : 6)
            .accessibilityHidden(signIn != nil)
            if let current = signIn {
                Color.black.opacity(0.18).ignoresSafeArea()
                SignInPanel(signIn: current) { signIn = nil }.id(current.id)
                    .accessibilityAddTraits(.isModal).transition(.blurReplace)
            }
        }
        .animation(.smooth(duration: 0.35), value: signIn?.id)
        .frame(width: 860, height: 640)
        .alert("That did not work", isPresented: Binding(get: { router.error != nil }, set: { if !$0 { router.error = nil } })) {
            Button("OK") {}
        } message: { Text(router.error ?? "") }
        .task { if let s = Preview.signIn { signIn = SignIn(s) } }
        .task { if step == .subscriptions { await router.scan(quiet: !router.scans.isEmpty) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Back from a terminal or an install page: look again.
            guard step == .subscriptions, signIn == nil, router.scanning.isEmpty else { return }
            Task { await router.scan(quiet: !router.scans.isEmpty) }
        }
    }

    private func go(_ next: Step) {
        withAnimation(.smooth(duration: 0.8)) { step = next }
        if next == .subscriptions { Task { await router.scan(quiet: !router.scans.isEmpty) } }
    }

    // MARK: Welcome

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer()
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 12) {
                    ForEach(Service.all) { s in
                        Image(nsImage: s.logo).resizable().scaledToFit().frame(width: 25, height: 25)
                            .frame(width: 58, height: 58)
                            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 18, style: .continuous))
                            .help(s.name)
                    }
                }
            }
            .accessibilityElement().accessibilityLabel("Claude, Codex, Devin, Cursor, Gemini, Grok and OpenCode")
            .padding(.bottom, 14)
            VStack(spacing: 12) {
                Text("All your AI subscriptions, working together").font(.system(size: 38, weight: .bold)).multilineTextAlignment(.center)
                Text("Claw Router shows what each account has left and moves you to one with room when you reach a limit.")
                    .font(.title3).foregroundStyle(.primary.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 500)
            }
            .padding(.horizontal, 44).padding(.vertical, 32)
            .frame(maxWidth: 660)
            .glassEffect(.regular, in: .rect(cornerRadius: 34, style: .continuous))
            Spacer()
        }
    }

    // MARK: Subscriptions

    private var subscriptions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .bottom) {
                    title(heading, subheading)
                    Spacer()
                    if router.found.count > 1 {
                        Button("Add all \(router.found.count)") { Task { await router.addFound(router.found) } }
                            .buttonStyle(.glassProminent).controlSize(.large).disabled(!router.scanning.isEmpty)
                    }
                }
                GlassEffectContainer(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(present) { s in
                            Card(service: s, signIn: { start(s, $0) }).glassEffectID(s.id, in: glass)
                        }
                    }
                }
                if !missing.isEmpty {
                    Text("Not on this Mac yet").font(.headline).padding(.top, 4)
                    GlassEffectContainer(spacing: 10) {
                        HStack(spacing: 10) {
                            ForEach(missing) { s in
                                Link(destination: s.install) {
                                    HStack(spacing: 8) { Logo(service: s, size: 24); Text("Get \(s.name)"); Image(systemName: "arrow.up.right").font(.caption) }
                                }
                                .quiet().controlSize(.large)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 44).padding(.top, 46).padding(.bottom, 20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .animation(.smooth, value: router.scans)
    }

    // While looking, every service has its card.
    private var present: [Service] { Service.all.filter { router.scans[$0.id]?.installed ?? true || !router.accounts($0).isEmpty } }
    private var missing: [Service] { Service.all.filter { !present.contains($0) } }

    private var heading: String {
        if router.scans.count < Service.all.count { return "Looking around your Mac…" }
        let n = router.accounts.filter { $0.kind != "backend" }.count, f = router.found.count
        if f > 0 { return "Found \(f) subscription\(f == 1 ? "" : "s") to add" }
        return n == 0 ? "Sign in to your first one" : "\(n) account\(n == 1 ? "" : "s") ready"
    }
    private var subheading: String {
        if router.scans.count < Service.all.count { return "Checking which tools you have and where you are signed in." }
        if !router.found.isEmpty { return "You are already signed in to these, so adding them takes one click." }
        return router.accounts.isEmpty ? "Choose a tool below. Your browser opens to sign in." : "Have a second subscription? Add it to the same card."
    }

    private func start(_ service: Service, _ account: String?) {
        if service.signIn == .terminal {
            let command = service.id == "gemini" ? ["gemini"] : ["/bin/bash", Router.cr] + (account.map { ["login", $0] } ?? ["--provider", service.id, "login"])
            Task { await router.openTerminal(command, note: service.id == "gemini" ? "To sign in, type /auth" : nil) }
        } else { signIn = SignIn(service, account: account) }
    }

    // MARK: Options

    private var options: some View {
        VStack(alignment: .leading, spacing: 18) {
            title("Make it yours", "You can change these at any time.")
            VStack(spacing: 0) {
                if movesClaude || movesCodex {
                    option("arrow.triangle.swap", "Switch accounts for me", switchText,
                           isOn: router.claude?.autoSwitch.on == true) { on in Task { await router.perform("config", "auto-switch", on ? "on" : "off") } }
                    Divider().padding(.leading, 68)
                }
                if !several.isEmpty {
                    option("gauge.with.dots.needle.67percent", "Start with the most room",
                           "New sessions you start with cr use the account that has the most left.",
                           isOn: several.allSatisfy { router.policy($0) == "usage-aware" }) { on in
                        Task { for s in several { await router.perform("--provider", s.id, "policy", on ? "usage-aware" : "round-robin") } } }
                    Divider().padding(.leading, 68)
                }
                option("menubar.arrow.up.rectangle", "Open at login",
                       router.isInstalled ? "Keeps your limits in the menu bar." : "Move Claw Router to your Applications folder first.",
                       isOn: router.opensAtLogin, enabled: router.isInstalled) { router.setOpensAtLogin($0) }
                Divider().padding(.leading, 68)
                option("terminal", "Add the cr command",
                       router.commandInstalled ? router.binOnPath ? "Installed. \(commandText)"
                               : "Installed. To use it, add ~/.local/bin to the PATH of your terminal."
                           : router.isInstalled ? commandText : "Move Claw Router to your Applications folder first.",
                       isOn: router.commandInstalled, enabled: router.isInstalled && !router.commandInstalled) { _ in router.installCommand() }
            }
            .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 90).padding(.top, 60)
    }

    /// The tools with more than one subscription that show what is left.
    private var several: [Service] {
        Service.all.filter { router.accounts($0).filter { $0.kind == "subscription" }.count > 1 && router.accounts($0).contains { !$0.windows.isEmpty } }
    }
    private var movesClaude: Bool { several.contains { $0.id == "claude" } && router.claude?.accounts.contains(where: \.mainLogin) == true }
    private var movesCodex: Bool { router.accounts.filter { $0.provider == "codex" && $0.kind == "subscription" }.count > 1 }
    private var switchText: String {
        let at = "when theirs has used \(router.claude?.autoSwitch.at ?? 95)%."
        if !movesCodex { return "Open Claude sessions move to an account with room \(at)" }
        return movesClaude ? "Open Claude sessions, and Codex sessions you start with cr codex, move to an account with room \(at)"
            : "Codex sessions you start with cr codex move to an account with room \(at)"
    }

    /// How to start each tool that has an account. A plain `cr` opens the chief.
    private var commandText: String {
        let ready = Service.all.filter { router.accounts($0).contains { $0.enabled && $0.kind != "backend" } }.map { $0.id == "claude" ? "cr claude for Claude" : "cr \($0.id) for \($0.name)" }
        return ready.isEmpty ? "Starts your tools from a terminal, on an account with room." : "In a terminal, type \(router.accounts(.named("claude")).contains { $0.enabled && $0.kind != "backend" } ? "cr to have one agent run your projects, or " : "")\(ready.formatted(.list(type: .or)))."
    }

    private var limitText: String {
        if (router.claude?.accounts.filter { $0.kind == "subscription" }.count ?? 0) < 2 { return "Add a second account with “Add or set up…” in the menu, and use that one until the limit resets." }
        if router.claude?.accounts.contains(where: \.mainLogin) != true { return "Close the session and start a new one. It gets an account with room." }
        return router.claude?.autoSwitch.on == true
            ? "At \(router.claude?.autoSwitch.at ?? 95)%, Claude sessions on the account in use move to one with room."
            : "In the menu, click ··· next to a Claude account with room and choose Use for all open sessions."
    }

    private func option(_ icon: String, _ name: String, _ text: String, isOn: Bool, enabled: Bool = true, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            row(icon, name, text, padding: 0)
        }
        .toggleStyle(.switch).disabled(!enabled)
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private func row(_ icon: String, _ name: String, _ text: String, padding: CGFloat = 1) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon).font(.title2).frame(width: 32).foregroundStyle(.tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline)
                Text(text).foregroundStyle(.primary.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(.horizontal, 20 * padding).padding(.vertical, 16 * padding)
    }

    // MARK: Done

    private var done: some View {
        VStack(spacing: 20) {
            Spacer()
            if router.accounts.isEmpty {
                VStack(spacing: 14) {
                    Text("No accounts yet").font(.system(size: 34, weight: .bold))
                    Text("Add one, and Claw Router shows what it has left.").font(.title3).foregroundStyle(.primary.opacity(0.75))
                    Button("Add an account") { go(.subscriptions) }.buttonStyle(.glassProminent).controlSize(.large)
                }
                .padding(36).glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("You’re all set")
                }
                .font(.system(size: 34, weight: .bold))
                VStack(spacing: 0) {
                    row("menubar.rectangle", "See what’s left", "Click the small logo in the menu bar, at the top right of your screen. If you can’t see it there, open Claw Router again.")
                    Divider().padding(.leading, 68)
                    row("terminal", "Start working", router.commandInstalled && router.binOnPath
                        ? "\(commandText) It picks an account with room." : "In the menu, click ··· next to an account and choose New session in Terminal.")
                    Divider().padding(.leading, 68)
                    row("arrow.triangle.swap", "Keep going at a limit", limitText)
                }
                .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
                .frame(maxWidth: 640)
                Link("Read the guide", destination: guide).buttonStyle(.link)
            }
            Spacer()
        }
    }

    // MARK: Shared

    private func title(_ text: String, _ under: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text).font(.system(size: 30, weight: .bold)).contentTransition(.opacity)
            Text(under).font(.title3).foregroundStyle(.primary.opacity(0.75))
        }
    }

    private var bar: some View {
        HStack {
            Button("Back") { go(Step(rawValue: step.rawValue - 1)!) }
                .quiet().opacity(step == .welcome ? 0 : 1).disabled(step == .welcome)
            Spacer()
            HStack(spacing: 7) {
                ForEach(Step.allCases, id: \.self) { s in
                    Capsule().fill(.primary.opacity(s == step ? 0.75 : 0.22)).frame(width: s == step ? 20 : 7, height: 7)
                }
            }
            .accessibilityElement().accessibilityLabel("Step \(step.rawValue + 1) of \(Step.allCases.count)")
            Spacer()
            Button(forward) {
                if step == .done { finished = true; dismissWindow(id: "setup") } else { go(Step(rawValue: step.rawValue + 1)!) }
            }
            .emphasis(step == .subscriptions ? router.found.isEmpty : step != .done || !router.accounts.isEmpty).keyboardShortcut(.defaultAction)
            .disabled(step == .subscriptions && !router.scanning.isEmpty)
        }
        .controlSize(.extraLarge)
        .padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 12)
    }
    private var forward: String {
        switch step { case .welcome: "Scan this Mac"; case .subscriptions, .options: "Continue"; case .done: "Finish" }
    }
}

/// One service: who is signed in, and the single next thing to do.
private struct Card: View {
    let service: Service
    let signIn: (String?) -> Void
    @Environment(Router.self) private var router
    @State private var adding = false

    var body: some View {
        let scan = router.scans[service.id], accounts = router.accounts(service)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Logo(service: service)
                VStack(alignment: .leading, spacing: 2) {
                    Text(service.name).font(.title3.weight(.semibold))
                    Text(line(scan, accounts)).font(.callout).foregroundStyle(.primary.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                action(scan, accounts)
            }
            if !accounts.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(accounts) { a in
                        HStack(spacing: 8) {
                            Image(systemName: a.loginExpired ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(a.loginExpired ? .orange : .green)
                                .accessibilityLabel(a.loginExpired ? "Needs a new sign-in" : "Ready")
                            Text(a.title).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 6)
                            Text(a.detail).foregroundStyle(.primary.opacity(0.75)).lineLimit(1)
                            if a.loginExpired { Button("Sign in") { signIn(a.name) }.buttonStyle(.link) }
                        }
                        .font(.callout)
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(scan?.signedIn == true && scan?.added == false ? .regular.tint(service.color.opacity(0.22)) : .regular,
                     in: .rect(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityLabel(service.name)
    }

    private func line(_ scan: Scan?, _ accounts: [Status.Account]) -> String {
        guard let scan else { return "Checking…" }
        if scan.signedIn == true && !scan.added { return [scan.email, scan.plan].compactMap(\.self).joined(separator: " · ").nonEmpty ?? "Signed in" }
        if !accounts.isEmpty { return "\(accounts.count) account\(accounts.count == 1 ? "" : "s")" }
        return !scan.installed ? "Not on this Mac" : scan.signedIn == nil ? "Could not be checked" : "Not signed in"
    }

    @ViewBuilder private func action(_ scan: Scan?, _ accounts: [Status.Account]) -> some View {
        if adding || scan == nil || router.scanning.contains(service.id) { ProgressView().controlSize(.small) }
        else if let scan, scan.signedIn == true, !scan.added {
            Button("Add") { adding = true; Task { await router.addFound([service]); adding = false } }.emphasis(router.found.count == 1)
        } else if let scan, scan.installed {
            if scan.signedIn == nil && accounts.isEmpty { Button("Check again") { Task { await router.scan([service]) } }.quiet() }
            else if accounts.isEmpty { Button("Sign in") { signIn(nil) }.quiet() }
            else if service.several { Button("Add another", systemImage: "plus") { signIn(nil) }.labelStyle(.titleAndIcon).quiet().accessibilityLabel("Add another \(service.name) account") }
        }
    }
}

private extension View {
    /// Clear glass: a tint would fill it, and only the main button should be coloured.
    func quiet() -> some View { buttonStyle(.glass).tint(nil) }
    @ViewBuilder func emphasis(_ main: Bool) -> some View { if main { buttonStyle(.glassProminent) } else { quiet() } }
}
private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

private struct SignInPanel: View {
    @State var signIn: SignIn
    let close: () -> Void
    @Environment(Router.self) private var router
    @State private var begun = false
    @State private var code = ""
    @State private var copied = false

    private var service: Service { signIn.service }
    /// The browser remembers the last account, so a second one needs a word first.
    private var known: [String] { signIn.account == nil ? router.accounts(service).map(\.title) : [] }

    private var renewing: String? {
        router.accounts(service).first { $0.name == signIn.account }.map { $0.detail.isEmpty ? $0.title : "\($0.title) (\($0.detail))" }
    }

    var body: some View {
        VStack(spacing: 16) {
            Logo(service: service, size: 64).padding(.top, 6)
            if !begun { first } else {
                switch signIn.state {
                case .waiting: waiting
                case .added(let who): result("checkmark.circle.fill", .green, "\(service.name) is ready", "Added \(who).")
                case .renewed: result("checkmark.circle.fill", .green, known.isEmpty ? "Signed in again" : "Already in your list",
                    known.isEmpty ? "\(service.name) is ready to use." : "To add a different account, change accounts on \(service.account) first.")
                case .failed(let why): result("exclamationmark.triangle.fill", .orange, "Not signed in", why)
                }
            }
        }
        .padding(28).frame(width: 440)
        .glassEffect(.regular, in: .rect(cornerRadius: 32, style: .continuous))
        .onAppear { if known.isEmpty { begin() } }
        .onDisappear { signIn.cancel() }          // also when the window is closed
        .animation(.smooth, value: signIn.state).animation(.smooth, value: begun)
    }

    private func begin() { begun = true; code = ""; copied = false; Task { await signIn.start(router) } }

    private var first: some View {
        VStack(spacing: 16) {
            words("Add another \(service.name) account",
                  "Your browser may still be signed in as \(known.first ?? "someone else"). Open \(service.account) and change to the other account first.")
            Button("Open \(service.account)", systemImage: "safari") { NSWorkspace.shared.open(URL(string: "https://\(service.account)")!) }.buttonStyle(.link)
            HStack { Button("Cancel", action: close).quiet(); Button("Continue", action: begin).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction) }
                .controlSize(.large)
        }
    }

    private var waiting: some View {
        VStack(spacing: 16) {
            words("Finish in your browser", "Sign in to \(service.name) there\(renewing.map { " as \($0)" } ?? ""). This window continues by itself.")
            ProgressView().controlSize(.small)
            if let link = signIn.link {
                HStack(spacing: 16) {
                    Button("Open the page again") { NSWorkspace.shared.open(link) }
                    Button(copied ? "Copied" : "Copy link") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link.absoluteString, forType: .string); copied = true
                    }
                    .help("Paste it in a private window to use another account")
                }
                .buttonStyle(.link)
            }
            if signIn.wantsCode {
                HStack {
                    TextField("Code, if the page shows one", text: $code).textFieldStyle(.roundedBorder).onSubmit { signIn.send(code: code) }
                    Button("Use code") { signIn.send(code: code) }.quiet().disabled(code.isEmpty)
                }
            }
            Button("Cancel") { signIn.cancel(); close() }.quiet().controlSize(.large).keyboardShortcut(.cancelAction)
        }
    }

    private func result(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(color)
            words(title, text)
            HStack {
                if case .failed = signIn.state { Button("Close", action: close).quiet(); Button("Try again", action: begin).buttonStyle(.glassProminent) }
                else { Button("Done", action: close).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction) }
            }
            .controlSize(.large)
        }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title2.bold())
            Text(text).foregroundStyle(.primary.opacity(0.75)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
    }
}
