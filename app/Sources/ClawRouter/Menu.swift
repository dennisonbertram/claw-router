import SwiftUI

struct AccountLine: View {
    let account: Status.Account
    /// Said only when it is really old: a reading is missed now and then.
    private var old: String? {
        guard account.stale, !account.windows.isEmpty, let at = account.checked, at.timeIntervalSinceNow < -900 else { return nil }
        return "Last read \(at.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(nsImage: Service.named(account.provider).logo).resizable().scaledToFit().frame(width: 13, height: 13)
                Text(account.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if account.mainLogin { Text("In use").font(.caption2.weight(.semibold)).padding(.horizontal, 6).padding(.vertical, 2).background(.tint.opacity(0.2), in: .capsule) }
                Spacer(minLength: 4)
                Text(account.loginExpired ? "Needs sign-in" : !account.enabled ? "Paused" : old ?? account.detail)
                    .font(.caption).foregroundStyle(account.loginExpired ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary.opacity(0.7))).lineLimit(1)
            }
            ForEach(account.windows, id: \.self) { Meter(window: $0) }
        }
        .opacity(account.enabled ? 1 : 0.55)
    }
}

/// The sandboxes of Cloudy Cloud: which providers it uses, and what runs there now.
private struct CloudSection: View {
    let cloud: Cloud
    private static let color = Color(red: 0.45, green: 0.50, blue: 0.95)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cloudy Cloud").font(.subheadline.weight(.semibold)).foregroundStyle(Self.color)
            ForEach(cloud.providers, id: \.self) { p in
                HStack(spacing: 6) {
                    Image(systemName: p.problems.isEmpty ? "cloud.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(p.problems.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange)).font(.caption).frame(width: 13)
                    Text(p.name == "e2b" ? "E2B" : p.name.capitalizedFirst).fontWeight(.medium)
                    Spacer(minLength: 4)
                    Text(p.problems.isEmpty ? count(p.name) : "Needs attention").font(.caption)
                        .foregroundStyle(p.problems.isEmpty ? AnyShapeStyle(.primary.opacity(0.7)) : AnyShapeStyle(.orange))
                }
                .help(p.problems.joined(separator: "\n"))
            }
            ForEach(cloud.running) { s in
                HStack(spacing: 6) {
                    Circle().fill(s.state == "running" ? .green : .orange).frame(width: 6, height: 6).frame(width: 13)
                    Text(s.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 4)
                    Group {
                        if let at = s.started, s.state == "running" { Text(at, format: .relative(presentation: .numeric, unitsStyle: .abbreviated)) } else { Text(s.state) }
                    }
                    .font(.caption).foregroundStyle(.primary.opacity(0.7))
                }
                .font(.callout).accessibilityElement(children: .combine)
                .help("\(s.name) on \(s.provider), \(s.state)")
            }
            if !cloud.resting.isEmpty { note("Not running: \(cloud.resting)") }
            ForEach(cloud.errors, id: \.self) { note($0) }
        }
    }
    private func count(_ provider: String) -> String {
        let n = cloud.running.filter { $0.provider == provider }.count
        return n == 0 ? "Nothing running" : "\(n) running"
    }
    private func note(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.primary.opacity(0.7)).padding(.leading, 19) }
}

struct MenuPanel: View {
    @Environment(Router.self) private var router
    @Environment(\.openWindow) private var openWindow
    @State private var height: CGFloat = 200

    var body: some View {
        VStack(spacing: 0) {
            if router.accounts.isEmpty && router.cloud?.installed != true {
                VStack(spacing: 10) {
                    Text("No accounts yet").font(.headline)
                    Text("Scan this Mac to find the ones you have.").foregroundStyle(.secondary)
                    Button("Set up", action: setup).buttonStyle(.glassProminent)
                }
                .padding(28)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Service.all.filter { !router.accounts($0).isEmpty }) { s in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(s.name).font(.subheadline.weight(.semibold)).foregroundStyle(s.color)
                                ForEach(router.accounts(s)) { a in
                                    HStack(alignment: .top, spacing: 8) { AccountLine(account: a); actions(a, s) }
                                }
                            }
                        }
                        if let cloud = router.cloud, cloud.installed { CloudSection(cloud: cloud) }
                    }
                    .padding(16)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .frame(height: min(height, max(400, (NSScreen.main?.visibleFrame.height ?? 720) - 110))).scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            HStack(spacing: 14) {
                Button("Add or set up…", systemImage: "plus", action: setup)
                Spacer()
                if router.refreshing { ProgressView().controlSize(.small) }
                else { Button("Refresh", systemImage: "arrow.clockwise") { Task { await router.refresh() }; Task { await router.loadCloud() } }.labelStyle(.iconOnly).help("Read the limits again") }
                Button("Quit", systemImage: "power") { NSApp.terminate(nil) }.labelStyle(.iconOnly).help("Quit Claw Router")
            }
            .buttonStyle(.borderless).padding(.horizontal, 16).padding(.vertical, 11)
        }
        .frame(width: 390)
        .task { await router.load() }
        .task { await router.loadCloud() }
    }

    private func setup() { openWindow(id: "setup"); NSApp.activate() }

    private func actions(_ a: Status.Account, _ s: Service) -> some View {
        Menu {
            if s.id == "claude" && a.kind == "subscription" && !a.mainLogin && !a.loginExpired {
                Button("Use for all open sessions") { Task { await act("switch", a.name) } }
            }
            Button("New session in Terminal") { Task { await router.openTerminal(["/bin/bash", Router.cr, "--account", a.name]) } }
            if let n = a.resetCredits?.available, n > 0 {
                Button("Use a limit reset… (\(n) left)") {
                    if ask("Use one limit reset for \(a.title)?", "It has \(n) left. This cannot be undone.", "Use reset") { Task { await act("reset", a.name, "--yes") } }
                }
            }
            Divider()
            Button(a.enabled ? "Pause" : "Use again") { Task { await act(a.enabled ? "disable" : "enable", a.name) } }
            Button("Remove from list…") {
                if ask("Remove \(a.title) from Claw Router?", "Its conversations stay on this Mac.", "Remove") { Task { await act("remove", a.name); await router.scan([s], quiet: true) } }
            }
        } label: { Image(systemName: "ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Actions for \(a.title)")
    }

    private func act(_ args: String...) async {
        let r = await router.run(args)
        await router.load()
        if r.code != 0 { _ = ask("That did not work", Router.message(r.err), nil) }
    }

    /// The menu closes when a sheet would open, so questions get a window of their own.
    private func ask(_ title: String, _ text: String, _ yes: String?) -> Bool {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = text
        alert.addButton(withTitle: yes ?? "OK")
        if yes != nil { alert.addButton(withTitle: "Cancel") }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn && yes != nil
    }
}
