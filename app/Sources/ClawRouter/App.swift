import SwiftUI

let guide = URL(string: "https://dennisonbertram.github.io/claw-router/guide/")!

@main struct ClawRouterApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate
    @AppStorage("setupFinished") private var finished = false
    private let router = Router.shared

    var body: some Scene {
        Window("Claw Router", id: "setup") {
            Group {
                if Preview.show == "menu" { MenuPanel().background(.regularMaterial) }
                else { Setup(step: Preview.step ?? (finished ? .subscriptions : .welcome)) }
            }
                .environment(router).tint(Service.named("claude").color)
                .onAppear { NSApp.setActivationPolicy(.regular); NSApp.activate() }
                .onDisappear { NSApp.setActivationPolicy(.accessory) }
        }
        .windowStyle(.hiddenTitleBar).windowResizability(.contentSize).windowBackgroundDragBehavior(.enabled)
        .defaultPosition(.center)
        .defaultLaunchBehavior(finished && Preview.show == nil ? .suppressed : .presented)
        .restorationBehavior(.disabled)
        .commands { CommandGroup(replacing: .help) { Link("How to use Claw Router", destination: guide) } }

        MenuBarExtra {
            MenuPanel().environment(router).tint(Service.named("claude").color)
        } label: {
            if let (service, left) = router.headline {
                Image(nsImage: Self.small(service.logo)); Text("\(left)%")
            } else { Image(systemName: "arrow.triangle.merge").accessibilityLabel("Claw Router") }
        }
        .menuBarExtraStyle(.window)
    }

    static func small(_ logo: NSImage) -> NSImage { logo.size = NSSize(width: 15, height: 15); return logo }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    // Only in the menu bar, unless its window is open.
    func applicationWillFinishLaunching(_ notification: Notification) {
        if UserDefaults.standard.bool(forKey: "setupFinished") && Preview.show == nil { NSApp.setActivationPolicy(.accessory) }
    }
    func applicationDidFinishLaunching(_ notification: Notification) { Router.shared.keepFresh(); Preview.start() }
    // A sign-in that is under way ends first, so that nothing is left behind.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let running = SignIn.current else { return .terminateNow }
        running.cancel()
        Task {
            for _ in 0..<120 where SignIn.current != nil { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    // Opening the app again shows its window, also when macOS hides the menu bar item.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { true }
}

/// To look at one screen while developing: CLAWROUTER_SHOW is a step (0 to 3),
/// "menu", or the name of a service to sign in to. CLAWROUTER_LOOK: light or dark.
@MainActor enum Preview {
    private static let env = ProcessInfo.processInfo.environment
    static let show = env["CLAWROUTER_SHOW"]
    static var step: Setup.Step? { show.flatMap(Int.init).flatMap(Setup.Step.init) ?? signIn.map { _ in .subscriptions } }
    static var signIn: Service? { Service.all.first { $0.id == show } }
    static func start() {
        if let look = env["CLAWROUTER_LOOK"] { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
    }
}
