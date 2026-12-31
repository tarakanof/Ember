import Foundation

public enum MenuRows {

    public struct Header: Sendable {
        public let title: LocalizedStringResource
        public let detail: String?
    }

    public static let activityMaxLength = 48

    public static func header(connection: ConnectionHealth, hasEverLoaded: Bool, winning: Session?,
                              offlineReason: FeedError? = nil,
                              locale: Locale = .current, timeZone: TimeZone = .current) -> Header {
        switch connection {
        case .unconfigured:
            return Header(title: "Not set up", detail: nil)
        case .connecting:
            return Header(title: "Connecting…", detail: nil)
        case .offline where offlineReason == .localNetworkDenied:
            return Header(title: "Offline — Local Network access is off for Ember", detail: nil)
        case .offline(let since) where offlineReason == .timedOut && hasEverLoaded:
            return Header(title: LocalizedStringResource(
                "Offline — server not responding since \(time(since, locale: locale, timeZone: timeZone))",
                comment: "Menu header: the server stopped answering in time; the time it began (matches \"Offline — server unreachable since %@\")."),
                          detail: nil)
        case .offline(let since):
            guard hasEverLoaded else { return Header(title: "Offline", detail: nil) }
            return Header(title: "Offline — server unreachable since \(time(since, locale: locale, timeZone: timeZone))",
                          detail: nil)
        case .online, .degraded:
            guard let winning else { return Header(title: "Idle", detail: nil) }
            let p = SessionPresentation(winning)
            return Header(title: p.headerTitle, detail: p.subtitle(maxLength: activityMaxLength))
        }
    }

    public static func accessibilityValue(connection: ConnectionHealth, winning: Session?) -> LocalizedStringResource {
        switch connection {
        case .unconfigured: "Not set up"
        case .connecting: "Connecting…"
        case .offline: "Offline"
        case .online, .degraded: winning.map { SessionPresentation($0).headerTitle } ?? "Idle"
        }
    }

    public static func printAccessibility(_ print: BotPrint) -> LocalizedStringResource? {
        switch print {
        case .none: nil
        case .starting: "print starting"
        case .printing(let percent):
            LocalizedStringResource("printing \(percent) %",
                                    comment: "VoiceOver: appended to the menu-bar state while the bot shows a print; its progress in whole percent.")
        case .attention: "printer needs you"
        case .done: "print done"
        }
    }

    public struct LabelState: Equatable, Sendable {
        public let state: String
        public let glyph: String
        public let trayStyle: String
        public let trayTint: String
        public let accessibilityValue: String
    }

    public static func label(connection: ConnectionHealth, winning: Session?, prefs: MenuPrefs,
                             print: BotPrint = .none) -> LabelState {
        var value = String(localized: accessibilityValue(connection: connection, winning: winning))
        if prefs.trayStyle == "bot", let suffix = printAccessibility(print) {
            value += ", " + String(localized: suffix)
        }
        return LabelState(state: winning?.state ?? "idle",
                          glyph: glyphForTool(winning?.tool ?? "", prefs),
                          trayStyle: prefs.trayStyle,
                          trayTint: prefs.trayTint,
                          accessibilityValue: value)
    }

    public struct SessionList: Equatable, Sendable {
        public let rows: [AgentsTable.Row]
        public let hidden: Int
        public let running: Int
        public let waiting: Int
    }

    public static func sessionList(_ sessions: [Session], limit: Int = 5) -> SessionList {
        let table = AgentsTable(sessions: sessions)
        let shown = Array(table.rows.prefix(table.rows.count == limit + 1 ? limit + 1 : limit))
        return SessionList(rows: shown, hidden: table.rows.count - shown.count,
                           running: table.running, waiting: table.waiting)
    }

    struct SessionWindow: Equatable {
        let tool: String
        let percent: Int
        let resetsAt: Date
        let session: Session
    }

    static func sessionFiveHour(_ sessions: [Session], now: Date) -> [SessionWindow] {
        let candidates = sessions.filter {
            $0.rateWindowPct != nil && $0.rateResetAt > 0 && !$0.tool.isEmpty
        }
        let latest = Dictionary(grouping: candidates, by: \.tool)
            .compactMapValues { $0.max { $0.updatedAt < $1.updatedAt } }
        return latest.compactMap { tool, s -> SessionWindow? in
            guard let pct = s.rateWindowPct else { return nil }
            let at = Date(timeIntervalSince1970: TimeInterval(s.rateResetAt))
            guard at > now else { return nil }
            return SessionWindow(tool: tool, percent: pct, resetsAt: at, session: s)
        }
        .sorted { $0.tool < $1.tool }
    }

    public static func liveSessions(_ snapshot: Loadable<Snapshot>) -> [Session] {
        guard case .loaded(let snap, _) = snapshot else { return [] }
        return snap.sessions
    }

    public static func pomodoroStatus(_ state: PomoState?, locale: Locale = .current) -> LocalizedStringResource? {
        guard let state else { return nil }
        let phase = String(localized: state.phaseEnum.displayName)
        let left = DurationText.remaining(state.remainingSec, locale: locale)
        switch state.mode {
        case .idle: return nil
        case .running: return "\(phase) · \(left) left · round \(state.round)"
        case .paused: return "\(phase) · paused · \(left) left"
        case .parked: return "\(phase) · ready to start"
        }
    }

    public struct PomodoroGroup: Equatable, Sendable {
        public let items: [PomodoroItem]
        public let isEnabled: Bool
    }

    public static func pomodoroControls(_ pomodoro: Loadable<PomoState>, connection: ConnectionHealth) -> PomodoroGroup? {
        if pomodoro.error == .featureOff { return nil }
        return PomodoroGroup(items: PomodoroControls.items(for: pomodoro.value), isEnabled: connection.isOnline)
    }

    public static func failure(_ action: EmberAction, _ error: FeedError) -> LocalizedStringResource {
        let reason = String(localized: shortReason(error))
        switch action {
        case .pomodoro(.start): return "Couldn't start: \(reason)"
        case .pomodoro(.pause): return "Couldn't pause: \(reason)"
        case .pomodoro(.resume): return "Couldn't resume: \(reason)"
        case .pomodoro(.skip): return "Couldn't skip: \(reason)"
        case .pomodoro(.stop): return "Couldn't stop: \(reason)"
        case .setApp(let name, let enabled):
            let app = String(localized: AppNames.display(name))
            return enabled ? "Couldn't show \(app): \(reason)" : "Couldn't hide \(app): \(reason)"
        case .clock(.next), .clock(.previous): return "Couldn't switch apps: \(reason)"
        case .clock(.dismiss): return "Couldn't dismiss the notification: \(reason)"
        case .clock(.power(true)): return "Couldn't turn the display on: \(reason)"
        case .clock(.power(false)): return "Couldn't turn the display off: \(reason)"
        case .clock(.reboot): return "Couldn't restart the clock: \(reason)"
        }
    }

    private static func shortReason(_ error: FeedError) -> LocalizedStringResource {
        switch error {
        case .offline: "server unreachable"
        case .timedOut: LocalizedStringResource("server not responding",
                                                comment: "Short reason after a failed menu action: the server didn't answer in time.")
        case .localNetworkDenied: "Local Network access is off"
        case .unauthorized: "unauthorized"
        case .rateLimited: "rate-limited"
        case .featureOff: "not supported by this server"
        case .clockTimedOut: LocalizedStringResource("clock didn't finish in time",
                                                     comment: "Short reason after a failed menu action: the clock was too slow to finish it.")
        case .server: "server error"
        case .rejected(let reason): reason
        }
    }

    public struct PowerItem: Identifiable, Sendable {
        public let on: Bool
        public let title: LocalizedStringResource
        public var id: Bool { on }
    }

    public static func displayPower(usage: Loadable<UsageSnapshot>, clockHealth: Loadable<ClockHealth>,
                                    matrixPower: Bool?) -> [PowerItem] {
        guard usage.value != nil || clockHealth.value != nil else { return [] }
        guard clockHealth.value?.isDisabled != true else { return [] }
        let off = PowerItem(on: false, title: "Turn Display Off")
        let on = PowerItem(on: true, title: "Turn Display On")
        switch matrixPower {
        case true?: return [off]
        case false?: return [on]
        case nil: return [off, on]
        }
    }

    public struct ClockMenu: Sendable {
        public let disabledNotice: LocalizedStringResource?
        public let power: [PowerItem]
        public let apps: [AppRow]

        public init(disabledNotice: LocalizedStringResource?, power: [PowerItem], apps: [AppRow]) {
            self.disabledNotice = disabledNotice
            self.power = power
            self.apps = apps
        }

        public var showsActions: Bool { disabledNotice == nil }
    }

    public static func clockMenu(clockDisabled: Bool, usage: Loadable<UsageSnapshot>,
                                 clockHealth: Loadable<ClockHealth>, apps: Loadable<[AppToggle]>,
                                 matrixPower: Bool?) -> ClockMenu {
        if clockDisabled {
            return ClockMenu(disabledNotice: ClockHealthReadout.disabledText, power: [], apps: [])
        }
        return ClockMenu(disabledNotice: nil,
                         power: displayPower(usage: usage, clockHealth: clockHealth, matrixPower: matrixPower),
                         apps: showOnClock(apps))
    }

    public struct AppRow: Identifiable, Sendable {
        public let name: String
        public let title: LocalizedStringResource
        public let enabled: Bool
        public var id: String { name }
    }

    public static func showOnClock(_ apps: Loadable<[AppToggle]>) -> [AppRow] {
        (apps.value ?? []).map { AppRow(name: $0.name, title: AppNames.display($0.name), enabled: $0.enabled) }
    }

    private static func time(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)
        style.timeZone = timeZone
        return date.formatted(style)
    }
}
