import Foundation
import Testing
@testable import ClawRouter

@Test func projectResults() throws {
    let json = #"""
    [{"name":"a","dir":"/x","place":"mac","state":"done","headline":"h","since":"2026-12-27T10:00:00Z","branch":null,"folded":true,
      "results":["https://example.com/a","file:///etc/passwd","Agent Drive: /outputs/a.html","Agent Drive: /outputs/","javascript:alert(1)"]},
     {"name":"b","dir":"/x","place":"mac","state":"working","headline":"h","since":"2026-12-27T10:00:00Z","branch":null}]
    """#
    let p = try JSONDecoder().decode([Project].self, from: Data(json.utf8))
    #expect(p[0].links.map(\.absoluteString) == ["https://example.com/a"])
    #expect(p[0].driveFiles == ["/outputs/a.html"])
    #expect(p[1].links.isEmpty && p[1].folded == nil)      // an older cr
    let start = try Date("2026-12-27T10:00:00Z", strategy: .iso8601)
    #expect([25, 180, 2880].map { p[1].age(start + $0 * 60) } == ["25 min", "3 h", "2 days"])
}
