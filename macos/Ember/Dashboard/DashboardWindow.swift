import AppKit
import SwiftUI
import EmberKit

struct DashboardWindow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.openURL) private var openURL
    @Environment(\.openWindow) private var openWindow

    @State private var isVisible = true
    @State private var held = HeldWhileHidden()

    static let heldFeeds: [Feed] = [.stats, .usage, .meetings, .clockHealth, .screen, .activity,
                                    .heatmap, .weather, .dayState, .dayHistory, .dayWeeks]

    private var source: LiveDashboardSource { LiveDashboardSource(env: env, visible: isVisible, held: held) }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Ember")
                .navigationSubtitle(Text(source.connection.subtitle(
                    serverHost: env.serverURL?.host(), serverVersion: source.serverVersion,
                    offlineReason: source.snapshot.error)))
                .toolbar { toolbar }
        }
        .frame(minWidth: 720, minHeight: 560)
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .environment(\.windowVisible, isVisible)
        .task(id: isVisible) {
            guard isVisible else { return }
            await env.live.track(Self.heldFeeds)
        }
        .task(id: env.serverURL) { await loadConfigs() }
        .onReceive(NotificationCenter.default.publisher(for: .emberRefreshRequested)) { _ in
            Task { await loadConfigs() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if source.connection == .unconfigured {
            ContentUnavailableView {
                Label("Ember isn't connected to a server", systemImage: "network.slash")
            } description: {
                Text("Enter the server's address in Connection settings, or pick one Ember found on your network.")
            } actions: {
                Button("Open Connection Settings") { openSettings(.app(.connection), using: openWindow) }
            }
        } else {
            ScrollView {
                DashboardContent(source: source, onRetry: refresh)
            }
            .overlay(alignment: .bottom) { ActionErrorBanner(source: source) }
        }
    }

    private func loadConfigs() async {
        async let pomodoro: Void = env.settings.pomodoro.load()
        async let meetings: Void = env.settings.meetings.load()
        async let day: Void = env.settings.day.load()
        _ = await (pomodoro, meetings, day)
    }

    private func refresh() {
        Task {
            await env.live.refreshNow()
            await loadConfigs()
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            ForEach(PomodoroControls.items(for: source.pomodoro.value)) { item in
                Button {
                    Task { await env.actions.run(.pomodoro(item.action)) }
                } label: {
                    Label { Text(item.title) } icon: { Image(systemName: item.systemImage) }
                }
                .help(Text(item.title))
                .disabled(!source.connection.isOnline || source.pomodoro.error == .featureOff
                          || source.actions.running.contains(.pomodoro(item.action)))
            }
        }
        if let failure = source.actionFailure, case .pomodoro = failure.action {
            ToolbarItem {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .help(Text(failure.error.message))
                    .accessibilityLabel(Text(failure.error.message))
            }
        }
        ToolbarItemGroup {
            Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                .help("Refresh (⌘R)")
            Button("Open in Browser", systemImage: "safari") { openStatsDashboard() }
                .help("Open the server's statistics page")
                .disabled(env.serverURL == nil)
        }
    }

    private func openStatsDashboard() {
        guard let base = env.serverURL else { return }
        openURL(base.appending(path: "v1/pomodoro/dashboard"))
    }
}

struct LiveDashboardSource: DashboardSource, Equatable {
    let env: AppEnvironment
    let visible: Bool
    let held: HeldWhileHidden

    nonisolated static func == (a: Self, b: Self) -> Bool { a.env === b.env && a.visible == b.visible }

    private func shown<T>(_ key: String = #function, _ read: () -> T) -> T {
        held.value(key, visible: visible, read)
    }

    var connection: ConnectionHealth { shown { env.live.connection } }
    var serverVersion: String? { shown { env.live.serverVersion } }
    var snapshot: Loadable<Snapshot> { shown { env.live.snapshot } }
    var pomodoro: Loadable<PomoState> { shown { env.live.pomodoro } }
    var stats: Loadable<PomoStats> { shown { env.live.stats } }
    var usage: Loadable<UsageSnapshot> { shown { env.live.usage } }
    var meetings: Loadable<MeetingsState> { shown { env.live.meetings } }
    var screen: Loadable<[Int]> { shown { env.live.screen } }
    var clockHealth: Loadable<ClockHealth> { shown { env.live.clockHealth } }
    var weather: Loadable<WeatherState> { shown { env.live.weather } }
    var activity: Loadable<ActivitySummary> { shown { env.live.activity } }
    var dayState: Loadable<DayState> { shown { env.live.dayState } }
    var dayHistory: Loadable<DayHistory> { shown { env.live.dayHistory } }
    var dayWeeks: Loadable<DayWeeks> { shown { env.live.dayWeeks } }
    var dayEnabledSetting: Bool? { shown { env.settings.day.applied?.enabled } }
    var heatmap: Loadable<Heatmap> { shown { env.live.heatmap } }
    var reminders: [UpcomingItem] {
        shown {
            env.reminderWatcher.upcoming.map {
                UpcomingItem(id: "r|\($0.id)", kind: .reminder, title: $0.title, date: $0.due)
            }
        }
    }
    var remindersEnabled: Bool { shown { env.reminderWatcher.prefs?.enabled == true } }
    var pomoConfig: PomoConfig? { shown { env.settings.pomodoro.applied } }
    var meetingsEnabled: Bool? { shown { env.settings.meetings.applied?.enabled } }
    var actionFailure: ActionRunner.Failure? { shown { env.actions.lastError } }
    var calendar: Calendar { .current }
    var fixedNow: Date? { nil }
    var actions: DashboardActions {
        let runner = env.actions
        return shown {
            DashboardActions(clock: { action in Task { await runner.run(.clock(action)) } },
                             running: runner.running, displayPower: env.live.displayPower,
                             pendingDisplayPower: runner.pendingDisplayPower)
        }
    }
}

extension Notification.Name {
    static let emberRefreshRequested = Notification.Name("com.ember.refreshRequested")
}

private struct ActionErrorBanner: View {
    let source: LiveDashboardSource

    var body: some View {
        if let failure = source.actionFailure, case .clock = failure.action {
            Label { Text(failure.error.message) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.callout)
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.background, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
