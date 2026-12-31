import SwiftUI
import EmberKit

@MainActor
protocol MenuPanelSource: DashboardSource {
    var running: Set<EmberAction> { get }
    var actionFailure: ActionRunner.Failure? { get }
    var clockMenu: MenuRows.ClockMenu { get }
    var waitingUpdate: String? { get }
}

extension DashboardData: MenuPanelSource {}

extension LiveDashboardSource: MenuPanelSource {
    var waitingUpdate: String? { shown { env.updates.waitingUpdate } }
    var clockMenu: MenuRows.ClockMenu {
        shown {
            let live = env.live
            return MenuRows.clockMenu(clockDisabled: live.isClockDisabled, usage: live.usage,
                                      clockHealth: live.clockHealth, apps: live.apps,
                                      matrixPower: live.isTracked(.clockHealth) ? live.displayPower : nil)
        }
    }
}

struct MenuPanel: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var isVisible = true
    @State private var held = HeldWhileHidden()

    var body: some View {
        MenuPanelContent(source: LiveDashboardSource(env: env, visible: isVisible, held: held),
                         canCheckForUpdates: env.updates.canCheckForUpdates, perform: perform)
            .taskWhileVisible(id: env.serverURL) {
                async let feeds: Void = env.live.refreshMenuFeeds()
                if !env.settings.pomodoro.isLoaded { await env.settings.pomodoro.load() }
                if !env.settings.meetings.isLoaded { await env.settings.meetings.load() }
                await feeds
            }
            .background(WindowVisibilityReader(isVisible: $isVisible))
            .environment(\.windowVisible, isVisible)
    }

    private func perform(_ command: MenuPanelCommand) {
        if case .run(let action) = command {
            Task { await env.actions.run(action) }
            return
        }
        dismiss()
        switch command {
        case .run: break
        case .dashboard(let page): presentDashboard(page, using: openWindow)
        case .settings(let route): openSettings(route, using: openWindow)
        case .about: activateForUser { NSApp.orderFrontStandardAboutPanel(nil) }
        case .checkForUpdates: activateForUser { env.updates.checkForUpdates() }
        case .quit: NSApplication.shared.terminate(nil)
        }
    }
}

enum MenuPanelCommand {
    case run(EmberAction)
    case dashboard(DashboardPage)
    case settings(SettingsRoute?)
    case about, checkForUpdates, quit
}

struct MenuPanelContent<Source: MenuPanelSource>: View {
    let source: Source
    var canCheckForUpdates = true
    let perform: (MenuPanelCommand) -> Void

    @Environment(\.windowVisible) private var visible

    static var width: CGFloat { 344 }

    var body: some View {
        TimelineView(WindowPeriodicSchedule(interval: 30, windowVisible: visible)) { context in
            let now = source.fixedNow ?? context.date
            VStack(spacing: 8) {
                if let version = source.waitingUpdate {
                    MenuPanelUpdateRow(version: version) { perform(.checkForUpdates) }
                }
                if source.connection.isOnline {
                    MenuPanelAgents(sessions: source.snapshot.value?.sessions ?? [], now: now) { perform(.dashboard(.agents)) }
                    if source.pomodoro.error != .featureOff {
                        MenuPanelFocus(stats: source.stats.value, pomodoro: source.pomodoro, config: source.pomoConfig,
                                       running: source.running, now: now,
                                       open: { perform(.dashboard(.focus)) }, run: { perform(.run(.pomodoro($0))) })
                    }
                    if let next = upcoming(now).first {
                        MenuPanelNext(item: next, now: now) { perform(.dashboard(.today)) }
                    }
                    MenuPanelClock(menu: source.clockMenu, running: source.running, perform: perform)
                } else {
                    MenuPanelConnection(connection: source.connection, header: header, perform: perform)
                }
                if let failure = source.actionFailure {
                    Label { Text(MenuRows.failure(failure.action, failure.error)) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                }
                footer
            }
            .padding(10)
        }
        .frame(width: Self.width)
    }

    private var header: MenuRows.Header {
        MenuRows.header(connection: source.connection, hasEverLoaded: source.snapshot.value != nil,
                        winning: nil, offlineReason: source.snapshot.error)
    }

    private func upcoming(_ now: Date) -> [UpcomingItem] {
        UpcomingItem.merge(meetings: source.meetingsEnabled == false ? [] : source.meetings.value?.upcoming ?? [],
                           reminders: source.remindersEnabled ? source.reminders : [], now: now)
    }

    private var footer: some View {
        HStack(spacing: 2) {
            Button { perform(.dashboard(.today)) } label: {
                Label("Open Dashboard", systemImage: "macwindow")
                    .padding(.horizontal, 8)
                    .frame(height: 28)
            }
            .buttonStyle(PanelButtonStyle())
            .keyboardShortcut("0", modifiers: .command)
            Spacer()
            PanelIconButton(title: "Settings…", symbol: "gearshape") { perform(.settings(nil)) }
                .keyboardShortcut(",", modifiers: .command)
            Menu {
                Button("Clock Settings…") { perform(.settings(.device(clockDeviceID, .hardware(.status)))) }
                Button("Knob Settings…") { perform(.settings(.device(DeviceKind.knob.placeholderID, .hardware(.status)))) }
                Divider()
                Button("About Ember") { perform(.about) }
                Button("Check for Updates…") { perform(.checkForUpdates) }
                    .disabled(!canCheckForUpdates)
                Divider()
                Button("Quit Ember") { perform(.quit) }
                    .keyboardShortcut("q", modifiers: .command)
            } label: {
                PanelMenuLabel(symbol: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(PanelButtonStyle())
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
    }
}

private struct MenuPanelAgents: View {
    let sessions: [Session]
    let now: Date
    let open: () -> Void

    var body: some View {
        let list = MenuRows.sessionList(sessions)
        PanelSection {
            HStack(alignment: .firstTextBaseline) {
                Text("Agents").font(.headline)
                Spacer()
                if list.running + list.waiting > 0 {
                    Text("\(list.running) running · \(list.waiting) waiting")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
            if list.rows.isEmpty {
                Text("No active sessions")
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }
            ForEach(list.rows) { row in
                Button(action: open) { MenuPanelSessionRow(session: row.session, now: now) }
                    .buttonStyle(PanelButtonStyle())
            }
            if list.hidden > 0 {
                Button(action: open) {
                    Text("\(list.hidden) more", comment: "Menu panel: how many further agent sessions the Dashboard shows.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 26)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(PanelButtonStyle())
            }
        }
    }
}

private struct MenuPanelSessionRow: View {
    let session: Session
    let now: Date

    var body: some View {
        let state = session.stateEnum
        let urgent = state == .waiting || state == .error
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle()
                .fill(EmberColors.state(state))
                .frame(width: 8, height: 8)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] }
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: session.project ?? String(localized: AppNames.display(session.tool)))
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(verbatim: origin)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(Text(state.displayName)) · \(RelativeText.short(session.stateSince ?? session.updatedAt, now: now))",
                         comment: "Menu panel: an agent session's state, then how long ago it began (\"Waiting · 2 min\").")
                        .font(.caption.weight(urgent ? .semibold : .regular))
                        .foregroundStyle(urgent ? .primary : .secondary)
                        .monospacedDigit()
                        .fixedSize()
                }
                if let activity = SessionPresentation(session).subtitle(maxLength: 80) {
                    Text(verbatim: activity)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var origin: String {
        let tool = session.project == nil ? nil : String(localized: AppNames.display(session.tool))
        return [tool, session.source.isEmpty ? nil : session.source].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct MenuPanelFocus: View {
    let stats: PomoStats?
    let pomodoro: Loadable<PomoState>
    let config: PomoConfig?
    let running: Set<EmberAction>
    let now: Date
    let open: () -> Void
    let run: (PomodoroAction) -> Void

    @Environment(\.windowVisible) private var visible

    private var state: PomoState? { pomodoro.value }
    private var summary: FocusSummary { FocusSummary(stats: stats, pomodoro: pomodoro) }

    var body: some View {
        PanelSection {
            HStack(spacing: 6) {
                Button(action: open) { readout }
                    .buttonStyle(PanelButtonStyle())
                controls
            }
            .padding(.horizontal, 6)
        }
    }

    private var readout: some View {
        HStack(spacing: 10) {
            let gauge = summary.gauge
            Gauge(value: gauge.value, in: 0...gauge.total) { Text("Focus") } currentValueLabel: {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            }
            .gaugeStyle(RingGaugeStyle(tint: tint, lineWidth: 5))
            .frame(width: 42, height: 42)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                title.font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1)
                detail.font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        guard case .phase(let phase, _, _, _, _) = summary.ring else { return "timer" }
        return phase.isBreak ? "cup.and.saucer.fill" : "timer"
    }

    private var tint: Color {
        switch summary.ring {
        case .phase(let phase, _, _, _, _): EmberColors.phase(phase, config: config)
        case .goal: summary.dailyGoalMet ? .green : .accentColor
        }
    }

    @ViewBuilder
    private var title: some View {
        switch summary.ring {
        case .phase(_, let remaining, _, let endsAt, _):
            if visible, let endsAt {
                Text(timerInterval: now...max(now, endsAt), countsDown: true)
            } else {
                Text(DurationText.remaining(remaining))
            }
        case .goal where stats == nil: Text("Focus")
        case .goal(let done, let goal?): Text("\(done) of \(goal)")
        case .goal(let done, nil): Text("^[\(done) session](inflect: true) today")
        }
    }

    @ViewBuilder
    private var detail: some View {
        switch summary.ring {
        case .phase where pomodoro.isStale:
            if let since = pomodoro.loadedAt { StaleChip(since: since) }
        case .phase(let phase, _, _, _, let round):
            switch state?.mode {
            case .paused:
                Text("\(Text(phase.displayName)) · paused", comment: "Menu panel: the Pomodoro phase, while its timer is paused.")
            case .parked:
                Text("\(Text(phase.displayName)) · ready to start", comment: "Menu panel: the next Pomodoro phase, waiting for the user to start it.")
            default:
                Text("\(Text(phase.displayName)) · round \(round)", comment: "Menu panel: the running Pomodoro phase, then its round number.")
            }
        case .goal where stats == nil:
            EmptyView()
        case .goal:
            Text("\(DurationText.minutes(summary.focusMinutesToday)) focus today", comment: "Menu panel: total focus time today, as a duration (\"1h 15m focus today\").")
        }
    }

    @ViewBuilder
    private var controls: some View {
        let items = PomodoroControls.items(for: state)
        if items.count == 1, let start = items.first {
            Button { run(start.action) } label: {
                Label { Text(start.title) } icon: { Image(systemName: start.systemImage) }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .modifier(PrimaryShortcut(key: start.shortcutKey))
            .disabled(running.contains(.pomodoro(start.action)))
        } else {
            HStack(spacing: 2) {
                ForEach(items) { item in
                    PanelIconButton(title: item.title, symbol: item.systemImage,
                                    prominent: item.shortcutKey != nil) { run(item.action) }
                        .modifier(PrimaryShortcut(key: item.shortcutKey))
                        .disabled(running.contains(.pomodoro(item.action)))
                }
            }
        }
    }
}

private struct MenuPanelNext: View {
    let item: UpcomingItem
    let now: Date
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                UpcomingSymbol(kind: item.kind)
                Text(verbatim: item.title).lineLimit(1)
                Spacer(minLength: 8)
                UpcomingTime(date: item.date, now: now)
            }
            .padding(10)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PanelButtonStyle(radius: panelRadius))
        .panelSurface()
    }
}

private struct MenuPanelClock: View {
    let menu: MenuRows.ClockMenu
    let running: Set<EmberAction>
    let perform: (MenuPanelCommand) -> Void

    var body: some View {
        PanelSection {
            HStack(spacing: 2) {
                Label("Clock", systemImage: "display").font(.headline)
                Spacer()
                if let notice = menu.disabledNotice {
                    Text(notice).font(.callout).foregroundStyle(.secondary)
                } else {
                    button("Previous App", "chevron.left", .previous)
                    button("Next App", "chevron.right", .next)
                    button("Dismiss Notification", "bell.slash", .dismiss)
                    power
                    if !menu.apps.isEmpty { apps }
                }
            }
            .frame(minHeight: 28)
            .padding(.leading, 10)
            .padding(.trailing, 6)
        }
    }

    private func button(_ title: LocalizedStringResource, _ symbol: String, _ action: ClockAction) -> some View {
        PanelIconButton(title: title, symbol: symbol) { perform(.run(.clock(action))) }
            .disabled(running.contains(.clock(action)))
    }

    @ViewBuilder
    private var power: some View {
        if menu.power.count == 1, let item = menu.power.first {
            button(item.title, "power", .power(item.on))
        } else if !menu.power.isEmpty {
            Menu {
                ForEach(menu.power) { item in
                    Button { perform(.run(.clock(.power(item.on)))) } label: { Text(item.title) }
                }
            } label: {
                PanelMenuLabel(symbol: "power")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(PanelButtonStyle())
            .fixedSize()
            .help("Display power")
            .accessibilityLabel("Display power")
        }
    }

    private var apps: some View {
        Menu {
            Section("Show on Clock") {
                ForEach(menu.apps) { app in
                    Toggle(isOn: Binding(get: { app.enabled },
                                         set: { perform(.run(.setApp(app.name, enabled: $0))) })) {
                        Text(app.title)
                    }
                }
            }
            Divider()
            Button("Clock Agent Settings…") { perform(.settings(.device(clockDeviceID, .app(.agents)))) }
        } label: {
            PanelMenuLabel(symbol: "square.grid.2x2")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(PanelButtonStyle())
        .fixedSize()
        .help("Show on Clock")
        .accessibilityLabel("Show on Clock")
    }
}

private struct MenuPanelConnection: View {
    let connection: ConnectionHealth
    let header: MenuRows.Header
    let perform: (MenuPanelCommand) -> Void

    var body: some View {
        PanelSection {
            VStack(spacing: 10) {
                if connection == .connecting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "network.slash").font(.title2).foregroundStyle(.secondary)
                }
                Text(header.title).multilineTextAlignment(.center)
                switch connection {
                case .unconfigured:
                    Button("Set Up Ember…") { perform(.settings(.app(.connection))) }.buttonStyle(.borderedProminent)
                case .offline:
                    Button("Open Connection Settings") { perform(.settings(.app(.connection))) }
                default:
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(14)
        }
    }
}

private struct MenuPanelUpdateRow: View {
    let version: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack {
                Label {
                    Text("Update Available: \(version)…", comment: "Menu item when the daily check found a newer Ember the user hasn't looked at yet; the placeholder is its version (0.91.0). Opens the update window.")
                } icon: {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                }
                Spacer()
            }
            .padding(10)
        }
        .buttonStyle(PanelButtonStyle(radius: panelRadius))
        .panelSurface()
    }
}

private let panelRadius: CGFloat = 12

private struct PanelSection<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelSurface()
    }
}

private extension View {
    func panelSurface() -> some View {
        background(.quaternary.opacity(0.5),
                   in: RoundedRectangle(cornerRadius: panelRadius, style: .continuous))
    }
}

private struct PanelButtonStyle: ButtonStyle {
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        Hovering(configuration: configuration, radius: radius)
    }

    private struct Hovering: View {
        let configuration: Configuration
        let radius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .contentShape(shape)
                .background(.primary.opacity(!isEnabled ? 0 : configuration.isPressed ? 0.16 : hovering ? 0.08 : 0), in: shape)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
        }
    }
}

private struct PanelMenuLabel: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .frame(width: 28, height: 28)
    }
}

private struct PanelIconButton: View {
    let title: LocalizedStringResource
    let symbol: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 28, height: 28)
                .background(prominent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear), in: Circle())
        }
        .buttonStyle(PanelButtonStyle(radius: prominent ? 14 : 8))
        .help(Text(title))
        .accessibilityLabel(Text(title))
    }
}

private struct PrimaryShortcut: ViewModifier {
    let key: Character?

    func body(content: Content) -> some View {
        if let key {
            content.keyboardShortcut(KeyEquivalent(key), modifiers: [.command, .shift])
        } else {
            content
        }
    }
}
