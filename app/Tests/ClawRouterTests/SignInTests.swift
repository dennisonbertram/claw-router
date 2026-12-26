import Foundation
import Testing
@testable import ClawRouter

@Suite(.serialized) @MainActor struct SignInTests {
    @Test func readsTheLinkOnlyWhenItIsComplete() {
        let claude = "Opening browser\r\nvisit:\r\n\u{1B}]8;;https://claude.ai/oauth?a=1\u{07}\u{1B}[94mhttps://claude.ai/oauth?a=1"
        #expect(SignIn.link(SignIn.plain(claude)) == nil)
        #expect(SignIn.link(SignIn.plain(claude + "\u{1B}[39m\u{1B}]8;;\u{07}\r\nPaste code"))?.absoluteString == "https://claude.ai/oauth?a=1")
        #expect(SignIn.link("server on http://localhost:1455.\nhttps://auth.openai.com/x?y=z\n")?.host() == "auth.openai.com")
    }

    @Test func timeLeft() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(Meter.until("2027-01-15T09:30:00.123456+00:00", now: now) == "1h 30m")
        #expect(Meter.until("2027-01-17T09:00:00Z", now: now) == "2d 1h")
        #expect(Meter.until("2020-01-01T00:00:00Z", now: now) == "now")
        #expect(Meter.until("soon", now: now) == nil)
    }

    @Test func quotesForTheTerminal() { #expect(Router.quote("it's $HOME") == "'it'\\''s $HOME'") }

    /// Needs CLAWROUTER_HOME with demo/cr, and a CLAWROUTER_DEMO_STATE of its own; see test.sh.
    @Test func signsInWithACode() async throws {
        let router = Router()
        await router.scan()
        #expect(router.found.map(\.id) == ["claude", "codex", "devin"])
        await router.addFound([Service.named("claude")])
        #expect(router.accounts.count == 1)
        let signIn = SignIn(Service.named("claude"))
        let run = Task { await signIn.start(router) }
        try await wait { signIn.wantsCode }
        #expect(signIn.link?.host() == "example.com")
        signIn.send(code: " 1234 \n")
        await run.value
        #expect(signIn.state == .added("ada@studio.example"))
    }

    @Test func cancelEndsTheToolAndLetsCrCleanUp() async throws {
        let router = Router()
        let signIn = SignIn(Service.named("codex"))
        let run = Task { await signIn.start(router) }
        try await wait { signIn.wantsCode }
        signIn.cancel()
        await run.value
        #expect(signIn.state == .waiting)
        #expect(FileManager.default.fileExists(atPath: ProcessInfo.processInfo.environment["CLAWROUTER_DEMO_STATE"]! + "/cleaned"))
    }

    private func wait(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(100)) }
        try #require(done())
    }
}
