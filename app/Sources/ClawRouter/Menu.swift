import SwiftUI

/// One account on one line: plan, account, what is left as a bar, and each limit with its reset.
private struct AccountRow<Actions: View>: View {
    let account: Status.Account
    /// A tool that reports no limits has no heading; its name leads the line.
    var tool: Service?
    @ViewBuilder let actions: Actions

    /// The longest limit first, as that one decides for days.
    /// Two fit on the line; of more, the two with the least left, as those stop the work.
    private var windows: [Status.Window] {
        let tight = Set(account.windows.indices.sorted { account.windows[$0].leftPct < account.windows[$1].leftPct }.prefix(2))
        let shown = account.windows.indices.filter(tight.contains).map { account.windows[$0] }
        return shown.filter { !$0.label.hasPrefix("5h") } + shown.filter { $0.label.hasPrefix("5h") }
    }
    private var long: Bool { (account.plan ?? "").count > 10 }
    /// Beside the account: its workspace, and a plan that does not fit in the first column.
    private var beside: String {
        [tool == nil && !long ? nil : account.plan, account.workspace == "personal" ? nil : account.workspace].compactMap(\.self).joined(separator: " · ")
    }
    private var state: String? {
        if account.loginExpired { return "Needs sign-in" }
        if !account.enabled { return "Paused" }
        if account.mainLogin { return "In use" }
        // Said only when it is really old: a reading is missed now and then.
        guard account.stale, !account.windows.isEmpty, let at = account.checked, at.timeIntervalSinceNow < -900 else { return nil }
        return "Read \(at.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))"
    }

    var body: some View {
        GridRow {
            if let tool { Heading(name: tool.name, color: tool.ink, logo: tool.logo, size: 12) }
            else { Text(long ? "" : account.plan ?? "").foregroundStyle(.primary.opacity(0.7)) }
            HStack(spacing: 6) {
                Text(account.title).fontWeight(.medium)
                if !beside.isEmpty { Text(beside).foregroundStyle(.primary.opacity(0.7)) }
                if let state { Text(state).fontWeight(.medium).foregroundStyle(account.loginExpired ? AnyShapeStyle(.orange) : AnyShapeStyle(.tint))
                    .help(state == "In use" ? "Claude itself is signed in to this account" : "") }
            }
            if let w = windows.first { Blocks(left: w.leftPct) } else { empty }
            limit(windows.first)
            limit(windows.dropFirst().first)
            actions
        }
        .font(.system(size: 12)).monospacedDigit().lineLimit(1)
        .opacity(account.enabled ? 1 : 0.55)
    }

    private var empty: some View { Color.clear.frame(width: 0, height: 0) }
    @ViewBuilder private func limit(_ window: Status.Window?) -> some View {
        if let window {
            let reset = window.resetsAt.flatMap { Meter.until($0) } ?? "", name = Meter.name(window)
            HStack(spacing: 6) {
                Text(name).foregroundStyle(.primary.opacity(0.7)).frame(width: 42, alignment: .leading)
                Text("\(window.leftPct)%").foregroundStyle(Meter.color(window.leftPct)).fontWeight(.medium).frame(width: 36, alignment: .trailing)
                Text(reset).foregroundStyle(.primary.opacity(0.7)).frame(width: 56, alignment: .leading)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name): \(window.leftPct) percent left\(reset.isEmpty ? "" : ", resets in \(reset)")")
        } else { empty }
    }
}

private struct Blocks: View {
    let left: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<5) { i in
                RoundedRectangle(cornerRadius: 1.5).fill(Double(left) >= Double(i) * 20 + 10 ? AnyShapeStyle(Meter.color(left)) : AnyShapeStyle(.primary.opacity(0.14)))
                    .frame(width: 8, height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct Heading: View {
    let name: String, color: Color
    var logo: NSImage?
    var symbol = "cloud.fill"
    var size: CGFloat = 13
    var body: some View {
        HStack(spacing: 6) {
            if let logo { Image(nsImage: logo).resizable().scaledToFit().frame(width: 13, height: 13) } else { Image(systemName: symbol).font(.system(size: 11)).frame(width: 13) }
            Text(name).font(.system(size: size, weight: .semibold))
        }
        .foregroundStyle(color).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }
}

/// The sandboxes of Cloudy Cloud: which providers it uses, and what runs there now.
private struct CloudSection: View {
    let cloud: Cloud
    private static let color = Color(red: 0.45, green: 0.50, blue: 0.95)

    var body: some View {
        Heading(name: "Cloudy Cloud", color: Self.color).padding(.top, 6)
        ForEach(providers, id: \.self) { p in
            GridRow {
                Text(p.name == "e2b" ? "E2B" : p.name.capitalizedFirst).foregroundStyle(.primary.opacity(0.7))
                Text(p.problems.isEmpty ? summary(p.name) : short(p.problems.joined(separator: "; ")))
                    .foregroundStyle(p.problems.isEmpty ? AnyShapeStyle(.primary) : AnyShapeStyle(.orange)).gridCellColumns(4)
            }
            .font(.system(size: 12))
            ForEach(cloud.running.filter { $0.provider == p.name }) { s in
                GridRow {
                    Color.clear.frame(width: 0, height: 0)
                    HStack(spacing: 6) {
                        Circle().fill(s.state == "running" ? .green : .orange).frame(width: 6, height: 6)
                        Text(short(s.name)).fontWeight(.medium)
                        Group {
                            if let at = s.started, s.state == "running" { Text("started \(at, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))") } else { Text(s.state) }
                        }
                        .foregroundStyle(.primary.opacity(0.7))
                    }
                    .frame(maxWidth: 460, alignment: .leading).accessibilityElement(children: .combine).gridCellColumns(4)
                }
                .font(.system(size: 12))
            }
        }
        ForEach(cloud.errors, id: \.self) { Text(short($0)).font(.system(size: 12)).foregroundStyle(.orange) }
    }
    /// A sandbox is shown even when its provider is not in the list, or the list could not be read.
    private var providers: [Cloud.Provider] {
        let known = Set(cloud.providers.map(\.name))
        return cloud.providers + Set(cloud.sandboxes.map(\.provider)).subtracting(known).sorted().map { Cloud.Provider(name: $0, problems: []) }
    }
    private func short(_ text: String) -> String { text.count > 80 ? text.prefix(79) + "…" : text }
    /// "2 running · 9 suspended, 1 stopped"
    private func summary(_ provider: String) -> String {
        let n = cloud.running.filter { $0.provider == provider }.count
        let now = n > 0 ? "\(n) running" : cloud.errors.isEmpty ? "Nothing running" : "Not known what is running"
        let rest = cloud.resting(provider)
        return rest.isEmpty ? now : "\(now) · \(rest)"
    }
}

/// What the chief's agents work on. Those that need the user come first.
private struct ProjectRow<Actions: View>: View {
    let project: Project
    @ViewBuilder let actions: Actions
    var body: some View {
        GridRow {
            HStack(spacing: 6) {
                Circle().fill(project.needsYou ? .orange : project.working ? .green : .secondary).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(project.status).foregroundStyle(project.needsYou ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary.opacity(0.7)))
            }
            HStack(spacing: 6) {
                Text(project.name).fontWeight(.medium).fixedSize()
                Text(project.headline).foregroundStyle(.primary.opacity(0.7)).truncationMode(.tail)
                Spacer(minLength: 0)
                TimelineView(.everyMinute) { t in Text(project.age(t.date)) }.monospacedDigit().foregroundStyle(.primary.opacity(0.6)).fixedSize()
            }
            .frame(maxWidth: 600, alignment: .leading).help(project.headline).gridCellColumns(4)
            actions
        }
        .font(.system(size: 12)).lineLimit(1)
    }
}

struct MenuPanel: View {
    @Environment(Router.self) private var router
    @Environment(\.openWindow) private var openWindow
    @State private var showFinished = false
    @State private var size = CGSize(width: 390, height: 200)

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
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                        if !router.projects.isEmpty {
                            Heading(name: "Projects", color: .primary, symbol: "person.2.fill")
                            let finished = router.projects.filter { $0.folded == true }
                            ForEach(router.projects.filter { $0.folded != true }) { p in ProjectRow(project: p) { projectActions(p) } }
                            if !finished.isEmpty {
                                Button { showFinished.toggle() } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: showFinished ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 6)
                                        Text("Finished earlier (\(finished.count))")
                                    }
                                    .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.7)).contentShape(.rect)
                                }
                                .buttonStyle(.plain).accessibilityValue(showFinished ? "Shown" : "Hidden")
                                if showFinished { ForEach(finished) { p in ProjectRow(project: p) { projectActions(p) } } }
                            }
                            Color.clear.frame(width: 0, height: 1)
                        }
                        let used = Service.all.filter { !router.accounts($0).isEmpty }
                        let limited = used.filter { router.accounts($0).contains { !$0.windows.isEmpty } }
                        ForEach(limited) { s in
                            if s == limited.first {
                                GridRow(alignment: .bottom) {
                                    Heading(name: s.name, color: s.ink, logo: s.logo).gridCellColumns(3)
                                    columnNames
                                    if limited.contains(where: { router.accounts($0).contains { $0.windows.count > 1 } }) { columnNames }
                                }
                            } else { Heading(name: s.name, color: s.ink, logo: s.logo).padding(.top, 6) }
                            ForEach(router.accounts(s)) { a in AccountRow(account: a) { actions(a, s) } }
                        }
                        if !limited.isEmpty && limited.count < used.count { Color.clear.frame(width: 0, height: 1) }
                        ForEach(used.filter { !limited.contains($0) }) { s in
                            ForEach(router.accounts(s)) { a in AccountRow(account: a, tool: s) { actions(a, s) } }
                        }
                        if let cloud = router.cloud, cloud.installed { CloudSection(cloud: cloud) }
                    }
                    .fixedSize()
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                }
                .frame(width: size.width, height: min(size.height, max(400, (NSScreen.main?.visibleFrame.height ?? 720) - 110))).scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            HStack(spacing: 14) {
                Button("Add or set up…", systemImage: "plus", action: setup)
                Button("How to use it", systemImage: "questionmark.circle") { NSWorkspace.shared.open(guide) }
                Spacer()
                if router.refreshing { ProgressView().controlSize(.small) }
                else { Button("Refresh", systemImage: "arrow.clockwise") { Task { await router.refresh() }; Task { await router.loadCloud() }; Task { await router.loadProjects() } }.labelStyle(.iconOnly).help("Read the limits again") }
                Button("Quit", systemImage: "power") { NSApp.terminate(nil) }.labelStyle(.iconOnly).help("Quit Claw Router")
            }
            .buttonStyle(.borderless).padding(.horizontal, 16).padding(.vertical, 8)
        }
        .frame(minWidth: 320).fixedSize()
        .task { await router.load() }
        .task { await router.loadCloud() }
        .task { while !Task.isCancelled { await router.loadProjects(); try? await Task.sleep(for: .seconds(5)) } }
    }

    /// Above the numbers of `AccountRow.limit`, in the same widths. Each number says the same to VoiceOver.
    private var columnNames: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 42, height: 0)
            Text("Left").frame(width: 36, alignment: .trailing)
            Text("Resets in").fixedSize().frame(width: 56, alignment: .leading)
        }
        .font(.system(size: 11)).foregroundStyle(.primary.opacity(0.6)).accessibilityHidden(true)
    }

    private func setup() { openWindow(id: "setup"); NSApp.activate() }

    private func projectActions(_ p: Project) -> some View {
        Menu {
            if p.links.count == 1 { Button("Open result") { NSWorkspace.shared.open(p.links[0]) } }
            else if !p.links.isEmpty {
                Menu("Open result") { ForEach(p.links, id: \.self) { url in Button(url.absoluteString.replacing(/^https?:\/\//, with: "")) { NSWorkspace.shared.open(url) } } }
            }
            ForEach(p.driveFiles, id: \.self) { f in
                Button("Download \(f.split(separator: "/").suffix(2).joined(separator: "/"))") { Task { if let e = await router.download(f) { _ = ask("Could not download it", e, nil) } } }
            }
            if !p.links.isEmpty || !p.driveFiles.isEmpty { Divider() }
            Button("Open the chief") { Task { if let e = await router.openChief() { _ = ask("The chief", e, nil) } } }
            if p.working { Button("Stop") { Task { await team("stop", p.name) } } }
            else {
                if p.place == "mac" { Button("Talk to this agent in Terminal") { Task { await router.openTerminal(["/bin/bash", Router.cr, "team", "open", p.name]) } } }
                Button("Remove from list") { Task { await team("remove", p.name) } }
            }
            Divider()
            Button("Show folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: p.dir)]) }
        } label: { Image(systemName: "ellipsis") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Actions for \(p.name)")
    }
    private func team(_ args: String...) async {
        let r = await router.run(["team"] + args)
        await router.loadProjects()
        if r.code != 0 { _ = ask("That did not work", Router.message(r.err), nil) }
    }

    private func actions(_ a: Status.Account, _ s: Service) -> some View {
        Menu {
            if s.id == "claude" && a.kind == "subscription" && !a.mainLogin && !a.loginExpired {
                Button("Use for all open sessions") { Task { await act("switch", a.name) } }
            }
            if s.id == "codex" && a.kind == "subscription" && a.enabled && !a.loginExpired && !a.exhausted && router.claude?.autoSwitch.on == true && router.accounts(s).filter({ $0.kind == "subscription" && $0.enabled }).count > 1 {
                Button("Use for open cr sessions") { Task { await act("switch", a.name) } }
            }
            Button("New session in Terminal") { Task { await router.openTerminal(["/bin/bash", Router.cr, "--account", a.name]) } }
            if let n = a.resetCredits?.available, n > 0 {
                Button("Use a limit reset… (\(n) left)") {
                    if ask("Use one limit reset for \(a.title)?", "It has \(n) left. This cannot be undone.", "Use reset") { Task { await act("reset", a.name, "--yes") } }
                }
            }
            if s.id == "claude" && a.kind == "subscription" {
                Button("Use a reset… (opens Claude)") { Task { await router.openTerminal(["/bin/bash", Router.cr, "reset", a.name]) } }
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
