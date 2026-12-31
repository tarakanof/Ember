import Testing
import Foundation
@testable import EmberKit

private let en = Locale(identifier: "en_US")
private let utc = TimeZone(identifier: "UTC")!
private let now = Date(timeIntervalSince1970: 1_790_416_800)

extension String {
    fileprivate var ns: String { replacingOccurrences(of: "\u{202F}", with: " ") }
}

private func session(_ json: String) throws -> Session {
    try JSONDecoder().decode(Session.self, from: Data(json.utf8))
}

private func session(tool: String, source: String = "", state: String, id: String = "s",
                     updated: TimeInterval = 0, context: Int? = nil, rate: Int? = nil,
                     rateResetAt: Int64 = 0) throws -> Session {
    var s = try session(#"{"tool":"\#(tool)","state":"\#(state)","session":"\#(id)"}"#)
    s.source = source
    s.updatedAt = now.addingTimeInterval(updated)
    s.contextPct = context
    s.rateWindowPct = rate
    s.rateResetAt = rateResetAt
    return s
}

private func pomo(_ phase: String, running: Bool = false, paused: Bool = false,
                  remaining: Int = 1122, round: Int = 2) -> PomoState {
    PomoState(phase: phase, running: running, paused: paused, remainingSec: remaining,
              plannedSec: 1500, round: round)
}

struct MenuRowsTests {
    @Test func sessionListPutsAttentionFirstAndCounts() throws {
        let done = try session(tool: "claude", state: "done", id: "a")
        let running = try session(tool: "codex", state: "running", id: "b", updated: -10)
        let waiting = try session(tool: "claude", state: "waiting", id: "c", updated: -50)
        let list = MenuRows.sessionList([done, running, waiting])
        #expect(list.rows.map(\.session.session) == ["c", "b", "a"])
        #expect((list.running, list.waiting, list.hidden) == (1, 1, 0))
    }

    @Test func sessionListHidesOnlyWhatDoesNotFit() throws {
        let six = try (0..<6).map { try session(tool: "claude", state: "running", id: "\($0)", updated: -Double($0)) }
        #expect(MenuRows.sessionList(six, limit: 5).rows.count == 6)
        #expect(MenuRows.sessionList(six, limit: 5).hidden == 0)
        let list = MenuRows.sessionList(six, limit: 3)
        #expect(list.rows.map(\.session.session) == ["0", "1", "2"])
        #expect(list.hidden == 3)
        #expect(list.running == 6)
    }

    @Test func headerShowsTheWinningSessionAndItsActivity() throws {
        let s = try session(#"{"source":"m4","tool":"claude","state":"running","activity":"Bash: sed -n 1,237p cmd/ember/device.go and then some more text"}"#)
        let h = MenuRows.header(connection: .online(since: now), hasEverLoaded: true, winning: s, locale: en, timeZone: utc)
        #expect(h.title.text == "Claude on m4 — Running")
        #expect(h.detail?.count == 48)
        #expect(h.detail?.hasPrefix("Bash: sed -n 1,237p") == true)
    }

    @Test func headerSanitisesActivity() throws {
        let s = try session(#"{"tool":"claude","state":"running","activity":"<task-notification>x</task-notification>"}"#)
        let h = MenuRows.header(connection: .online(since: now), hasEverLoaded: true, winning: s, locale: en, timeZone: utc)
        #expect(h.detail == nil)
    }

    @Test func headerIsIdleWhenConnectedWithoutAWinner() {
        let h = MenuRows.header(connection: .degraded(failures: 1), hasEverLoaded: true, winning: nil, locale: en, timeZone: utc)
        #expect(h.title.text == "Idle")
        #expect(h.detail == nil)
    }

    @Test func headerExplainsTheConnection() {
        let since = now.addingTimeInterval(-600)
        #expect(MenuRows.header(connection: .unconfigured, hasEverLoaded: false, winning: nil).title.text == "Not set up")
        #expect(MenuRows.header(connection: .connecting, hasEverLoaded: false, winning: nil).title.text == "Connecting…")
        #expect(MenuRows.header(connection: .offline(since: since), hasEverLoaded: false, winning: nil,
                                locale: en, timeZone: utc).title.text.ns == "Offline")
        #expect(MenuRows.header(connection: .offline(since: since), hasEverLoaded: true, winning: nil,
                                locale: en, timeZone: utc).title.text.ns == "Offline — server unreachable since 9:50 AM")
    }

    @Test func accessibilityValueFollowsTheHeader() throws {
        let s = try session(tool: "codex", source: "m5", state: "waiting")
        #expect(MenuRows.accessibilityValue(connection: .online(since: now), winning: s).text == "Codex on m5 — Waiting")
        #expect(MenuRows.accessibilityValue(connection: .online(since: now), winning: nil).text == "Idle")
        #expect(MenuRows.accessibilityValue(connection: .offline(since: now), winning: nil).text == "Offline")
    }
}

private func prefs(claude: String = "claude", codex: String = "codex",
                   style: String = "glyph", tint: String = "mono") -> MenuPrefs {
    MenuPrefs(appIcon: "bot", trayClaudeGlyph: claude, trayCodexGlyph: codex,
              trayIdleGlyph: "ember-e-pixel", trayStyle: style, trayTint: tint)
}

extension MenuRowsTests {
    @Test func labelShowsTheWinnersStateAndGlyph() throws {
        let s = try session(tool: "codex", source: "m5", state: "waiting")
        let label = MenuRows.label(connection: .online(since: now), winning: s, prefs: prefs(codex: "codex-alt"))
        #expect(label.state == "waiting")
        #expect(label.glyph == "codex-alt")
        #expect(label.accessibilityValue == "Codex on m5 — Waiting")
    }

    @Test func labelWithoutAWinnerIsIdle() {
        let label = MenuRows.label(connection: .online(since: now), winning: nil, prefs: prefs())
        #expect(label.state == "idle")
        #expect(label.glyph == "ember-e-pixel")
        #expect(label.accessibilityValue == "Idle")
    }

    @Test func labelCarriesTheTrayPrefs() {
        let label = MenuRows.label(connection: .online(since: now), winning: nil, prefs: prefs(style: "bot", tint: "color"))
        #expect(label.trayStyle == "bot")
        #expect(label.trayTint == "color")
    }

    @Test func labelSaysOfflineWhenTheConnectionIsDown() throws {
        let s = try session(tool: "claude", state: "running")
        #expect(MenuRows.label(connection: .offline(since: now), winning: s, prefs: prefs()).accessibilityValue == "Offline")
    }

    @Test func labelIgnoresConnectionChangesTheIconDoesntShow() throws {
        let s = try session(tool: "claude", state: "running")
        let online = MenuRows.label(connection: .online(since: now), winning: s, prefs: prefs())
        #expect(MenuRows.label(connection: .online(since: now.addingTimeInterval(60)), winning: s, prefs: prefs()) == online)
        #expect(MenuRows.label(connection: .degraded(failures: 2), winning: s, prefs: prefs()) == online)
    }

    @Test func labelIconFollowsTheGlyphPrefNotTheTool() throws {
        let claude = try session(tool: "claude", state: "running")
        let codex = try session(tool: "codex", state: "running")
        let shared = prefs(claude: "ember-e-pixel", codex: "ember-e-pixel")
        let before = MenuRows.label(connection: .online(since: now), winning: claude, prefs: shared)
        #expect(MenuRows.label(connection: .online(since: now), winning: claude, prefs: prefs()) != before)
        let other = MenuRows.label(connection: .online(since: now), winning: codex, prefs: shared)
        #expect(other.glyph == before.glyph)
        #expect(other.state == before.state)
    }

    @Test func labelIgnoresWhatOnlyTheMenuShows() throws {
        var s = try session(tool: "claude", source: "m4", state: "running")
        let before = MenuRows.label(connection: .online(since: now), winning: s, prefs: .default)
        s.updatedAt = now.addingTimeInterval(3)
        s.activity = "Bash: npm test"
        #expect(MenuRows.label(connection: .online(since: now), winning: s, prefs: .default) == before)
        s.state = "waiting"
        #expect(MenuRows.label(connection: .online(since: now), winning: s, prefs: .default) != before)
    }

}

private func usageSnapshot(_ tools: [UsageSnapshot.Tool]) -> UsageSnapshot {
    UsageSnapshot(generatedAt: now, staleAfterSec: 900, tools: tools)
}

extension MenuRowsTests {
    @Test func onlyALiveSnapshotHasSessions() throws {
        let s = try session(tool: "claude", state: "running")
        let snap = Snapshot(sessions: [s, s])
        #expect(MenuRows.liveSessions(.loaded(snap, at: now)).count == 2)
        #expect(MenuRows.liveSessions(.failed(.offline, last: snap, lastAt: now)).isEmpty)
        #expect(MenuRows.liveSessions(.loading).isEmpty)
    }
}

extension MenuRowsTests {
    @Test func pomodoroStatusLine() {
        #expect(MenuRows.pomodoroStatus(nil) == nil)
        #expect(MenuRows.pomodoroStatus(pomo("idle")) == nil)
        #expect(MenuRows.pomodoroStatus(pomo("focus", running: true), locale: en)?.text == "Focus · 18:42 left · round 2")
        #expect(MenuRows.pomodoroStatus(pomo("short_break", running: true, paused: true), locale: en)?.text
                == "Short Break · paused · 18:42 left")
        #expect(MenuRows.pomodoroStatus(pomo("long_break"), locale: en)?.text == "Long Break · ready to start")
    }

    @Test func pomodoroControlsParkedVersusPaused() {
        let online = ConnectionHealth.online(since: now)
        let paused = MenuRows.pomodoroControls(.loaded(pomo("focus", running: true, paused: true), at: now), connection: online)
        #expect(paused?.items.map(\.action) == [.resume, .skip, .stop])
        #expect(paused?.isEnabled == true)
        let parked = MenuRows.pomodoroControls(.loaded(pomo("short_break"), at: now), connection: online)
        #expect(parked?.items.map(\.action) == [.resume, .stop])
        #expect(parked?.items.first?.shortcutKey == "p")
        let idle = MenuRows.pomodoroControls(.loading, connection: online)
        #expect(idle?.items.map(\.action) == [.start])
    }

    @Test func pomodoroControlsHiddenWhenOffAndDisabledWhenOffline() {
        #expect(MenuRows.pomodoroControls(.failed(.featureOff, last: nil, lastAt: nil), connection: .online(since: now)) == nil)
        let offline = MenuRows.pomodoroControls(.loaded(pomo("focus", running: true), at: now), connection: .offline(since: now))
        #expect(offline?.isEnabled == false)
        #expect(offline?.items.map(\.action) == [.pause, .skip, .stop])
    }
}

extension MenuRowsTests {
    @Test func failureRowNamesTheActionAndAShortReason() {
        #expect(MenuRows.failure(.pomodoro(.start), .unauthorized).text == "Couldn't start: unauthorized")
        #expect(MenuRows.failure(.pomodoro(.skip), .offline).text == "Couldn't skip: server unreachable")
        #expect(MenuRows.failure(.clock(.power(false)), .featureOff).text
                == "Couldn't turn the display off: not supported by this server")
        #expect(MenuRows.failure(.setApp("ember-weather", enabled: false), .rateLimited).text
                == "Couldn't hide Weather: rate-limited")
        #expect(MenuRows.failure(.clock(.next), .server("boom")).text == "Couldn't switch apps: server error")
    }

    @Test func displayPowerHiddenWhenTheClockIsDisabled() throws {
        let usage = Loadable<UsageSnapshot>.loaded(usageSnapshot([]), at: now)
        let json = #"{"generated_at":"2026-09-26T10:00:00Z","publish":{"counting_since":"2026-09-26T09:00:00Z","ok_24h":0,"fail_24h":0,"success_ratio_24h":null,"ok_total":0,"fail_total":0,"retries_total":0,"last_at":null,"last_ok":false},"disabled":true,"device":null}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let health = try d.decode(ClockHealth.self, from: Data(json.utf8))
        #expect(MenuRows.displayPower(usage: usage, clockHealth: .loaded(health, at: now), matrixPower: nil).isEmpty)
    }

    @Test func displayPowerHiddenUntilTheServerSupportsIt() {
        let off = Loadable<UsageSnapshot>.failed(.featureOff, last: nil, lastAt: nil)
        let health = Loadable<ClockHealth>.loading
        #expect(MenuRows.displayPower(usage: off, clockHealth: health, matrixPower: nil).isEmpty)
        let usage = Loadable<UsageSnapshot>.loaded(usageSnapshot([]), at: now)
        #expect(MenuRows.displayPower(usage: usage, clockHealth: health, matrixPower: nil).map(\.on) == [false, true])
        #expect(MenuRows.displayPower(usage: usage, clockHealth: health, matrixPower: true).map(\.on) == [false])
        #expect(MenuRows.displayPower(usage: usage, clockHealth: health, matrixPower: false).map(\.title.text) == ["Turn Display On"])
    }

    @Test func showOnClockListsAppsWithDisplayNames() {
        #expect(MenuRows.showOnClock(.failed(.featureOff, last: nil, lastAt: nil)).isEmpty)
        let apps = MenuRows.showOnClock(.loaded([AppToggle(name: "claude", enabled: true),
                                                 AppToggle(name: "ember-weather", enabled: false)], at: now))
        #expect(apps.map(\.title.text) == ["Claude", "Weather"])
        #expect(apps.map(\.enabled) == [true, false])
    }
}

private func project(_ tool: String, source: String, state: String, id: String, project: String?,
                     updated: TimeInterval = 0) throws -> Session {
    var s = try session(tool: tool, source: source, state: state, id: id, updated: updated)
    s.project = project
    return s
}

extension MenuRowsTests {
    @Test func sessionDecodesProjectAndStateSince() throws {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let s = try d.decode(Session.self, from: Data(#"{"tool":"claude","state":"waiting","project":"learn-language","state_since":"2026-10-14T09:00:00Z"}"#.utf8))
        #expect(s.project == "learn-language")
        #expect(s.stateSince == ISO8601DateFormatter().date(from: "2026-10-14T09:00:00Z"))
        let old = try session(#"{"tool":"claude","state":"waiting"}"#)
        #expect(old.project == nil)
        #expect(old.stateSince == nil)
    }

    @Test func headerNamesTheWaitingProjectAndItsHost() throws {
        let s = try project("claude", source: "m4", state: "waiting", id: "a", project: "learn-language")
        let h = MenuRows.header(connection: .online(since: now), hasEverLoaded: true, winning: s, locale: en, timeZone: utc)
        #expect(h.title.text == "learn-language — Waiting · m4")
        #expect(MenuRows.accessibilityValue(connection: .online(since: now), winning: s).text == "learn-language — Waiting · m4")
    }

    @Test func headerWithoutAProjectKeepsTheToolAndHost() throws {
        let s = try project("claude", source: "m4", state: "waiting", id: "a", project: nil)
        let h = MenuRows.header(connection: .online(since: now), hasEverLoaded: true, winning: s, locale: en, timeZone: utc)
        #expect(h.title.text == "Claude on m4 — Waiting")
    }

    @Test func clockMenuOffersEveryActionWhileTheClockIsEnabled() {
        let usage = Loadable<UsageSnapshot>.loaded(usageSnapshot([]), at: now)
        let apps = Loadable<[AppToggle]>.loaded([AppToggle(name: "claude", enabled: true)], at: now)
        let menu = MenuRows.clockMenu(clockDisabled: false, usage: usage, clockHealth: .loading, apps: apps, matrixPower: true)
        #expect(menu.showsActions)
        #expect(menu.disabledNotice == nil)
        #expect(menu.power.map(\.on) == [false])
        #expect(menu.apps.map(\.name) == ["claude"])
    }

    @Test func clockMenuLeavesTheClockDisabledVerdictToTheModel() throws {
        let usage = Loadable<UsageSnapshot>.loaded(usageSnapshot([]), at: now)
        let json = #"{"generated_at":"2026-09-26T10:00:00Z","publish":{"counting_since":"2026-09-26T09:00:00Z","ok_24h":0,"fail_24h":0,"success_ratio_24h":null,"ok_total":0,"fail_total":0,"retries_total":0,"last_at":null,"last_ok":false},"disabled":true,"device":null}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let health = try d.decode(ClockHealth.self, from: Data(json.utf8))
        let apps = Loadable<[AppToggle]>.loaded([AppToggle(name: "claude", enabled: true)], at: now)
        let menu = MenuRows.clockMenu(clockDisabled: false, usage: usage, clockHealth: .loaded(health, at: now),
                                      apps: apps, matrixPower: nil)
        #expect(menu.showsActions)
        #expect(menu.apps.map(\.name) == ["claude"])
    }

    @Test func voiceOverHearsTheBotsPrint() {
        let online = ConnectionHealth.online(since: Date(timeIntervalSince1970: 0))
        let bot = MenuPrefs.default
        #expect(MenuRows.label(connection: online, winning: nil, prefs: bot, print: .printing(percent: 42)).accessibilityValue == "Idle, printing 42 %")
        #expect(MenuRows.label(connection: online, winning: nil, prefs: bot, print: .done).accessibilityValue == "Idle, print done")
        #expect(MenuRows.label(connection: online, winning: nil, prefs: bot, print: .starting).accessibilityValue == "Idle, print starting")
        #expect(MenuRows.label(connection: online, winning: nil, prefs: bot, print: .attention(percent: 3)).accessibilityValue == "Idle, printer needs you")
        #expect(MenuRows.label(connection: online, winning: nil, prefs: bot, print: .none).accessibilityValue == "Idle")
        var glyphs = bot
        glyphs.trayStyle = "glyphs"
        #expect(MenuRows.label(connection: online, winning: nil, prefs: glyphs, print: .printing(percent: 42)).accessibilityValue == "Idle")
    }

    @Test func botPrintNeedsTheBotSomewhere() {
        var p = MenuPrefs.default
        #expect(p.showsBotPrint(dockVisible: false))
        p.botPrint = false
        #expect(!p.showsBotPrint(dockVisible: true))
        p = MenuPrefs.default
        p.trayStyle = "glyphs"
        #expect(p.showsBotPrint(dockVisible: true))
        #expect(!p.showsBotPrint(dockVisible: false), "a Dock-only bot shows nothing while the app has no Dock tile")
        #expect(p.mayShowBotPrint)
        p.appIcon = "spark"
        #expect(!p.showsBotPrint(dockVisible: true))
        #expect(!p.mayShowBotPrint)
    }
}
