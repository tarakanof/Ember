import Testing
import Foundation
@testable import EmberKit

private func menuStrings() throws -> [LocalizedStringResource] {
    let now = Date(timeIntervalSince1970: 1_790_416_800)
    let s = try JSONDecoder().decode(Session.self, from: Data(#"{"tool":"claude","state":"running","session":"a","context_pct":5}"#.utf8))
    var out: [LocalizedStringResource] = []

    let connections: [ConnectionHealth] = [.unconfigured, .connecting, .online(since: now), .offline(since: now)]
    for c in connections {
        for loaded in [false, true] {
            out.append(MenuRows.header(connection: c, hasEverLoaded: loaded, winning: nil).title)
        }
        out.append(MenuRows.accessibilityValue(connection: c, winning: nil))
    }

    var named = s
    named.state = "waiting"
    named.project = "p"
    out.append(MenuRows.header(connection: .online(since: now), hasEverLoaded: true, winning: named).title)
    named.source = "m4"
    out.append(MenuRows.header(connection: .online(since: now), hasEverLoaded: true, winning: named).title)

    let timers = [(true, false), (true, true), (false, false)].map {
        PomoState(phase: "focus", running: $0.0, paused: $0.1, remainingSec: 1, plannedSec: 1, round: 1)
    }
    out += timers.compactMap { MenuRows.pomodoroStatus($0) }
    let clock: [ClockAction] = [.next, .previous, .dismiss, .power(true), .power(false), .reboot]
    let actions: [EmberAction] = PomodoroAction.allCases.map { .pomodoro($0) }
        + [.setApp("x", enabled: true), .setApp("x", enabled: false)]
        + clock.map { .clock($0) }
    out += actions.map { MenuRows.failure($0, .offline) }
    out += ["server unreachable", "unauthorized", "rate-limited", "not supported by this server", "server error"]

    let usage = Loadable<UsageSnapshot>.loaded(UsageSnapshot(generatedAt: now, staleAfterSec: 1, tools: []), at: now)
    out += MenuRows.displayPower(usage: usage, clockHealth: .loading, matrixPower: nil).map(\.title)
    out.append(ClockHealthReadout.disabledText)
    return out
}

struct MenuStringCatalogTests {
    @Test func menuStringsAreInTheAppCatalog() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Ember/Localizable.xcstrings")
        let catalog = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let keys = Set((catalog["strings"] as? [String: Any] ?? [:]).keys)
        let strings = try menuStrings()
        #expect(strings.count > 30)
        let missing = Set(strings.map(\.key)).subtracting(keys).sorted()
        #expect(missing.isEmpty, "add to Localizable.xcstrings: \(missing)")
    }
}
