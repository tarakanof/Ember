import AppKit
import SwiftUI
import EmberKit

struct DashboardToolbar: ToolbarContent {
    let env: AppEnvironment
    let source: LiveDashboardSource
    let page: DashboardPage

    var body: some ToolbarContent {
        ToolbarItemGroup {
            ForEach(PomodoroControls.items(for: source.pomodoro.value)) { item in
                Button {
                    Task { await env.actions.run(.pomodoro(item.action)) }
                } label: {
                    Label { Text(item.title) } icon: { Image(systemName: item.systemImage) }
                }
                .help(Text(item.title))
                .disabled(!source.connection.isOnline || source.pomodoro.error == .featureOff
                          || source.running.contains(.pomodoro(item.action)))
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
            if let source = page.source {
                Button("Source Settings", systemImage: "slider.horizontal.3") { showSettings(.source(source)) }
                    .help("Open settings for this source")
            }
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await env.refreshDashboard() } }
                .help("Refresh (⌘R)")
            Button("Open in Browser", systemImage: "safari") { openStatsDashboard() }
                .help("Open the server's statistics page")
                .disabled(env.serverURL == nil)
        }
    }

    private func openStatsDashboard() {
        guard let base = env.serverURL else { return }
        NSWorkspace.shared.open(base.appending(path: "v1/pomodoro/dashboard"))
    }
}

struct DashboardPane: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.windowVisible) private var isVisible
    @State private var held = HeldWhileHidden()
    let page: DashboardPage

    var body: some View {
        content
            .taskWhileVisible { await env.live.track(page.feeds) }
            .task(id: env.serverURL) { await env.loadDashboardConfigs() }
            .onReceive(NotificationCenter.default.publisher(for: .emberRefreshRequested)) { _ in
                Task { await env.loadDashboardConfigs() }
            }
    }

    @ViewBuilder private var content: some View {
        let source = LiveDashboardSource(env: env, visible: isVisible, held: held)
        if source.connection == .unconfigured {
            ContentUnavailableView {
                Label("Ember isn't connected to a server", systemImage: "network.slash")
            } description: {
                Text("Enter the server's address in Connection settings, or pick one Ember found on your network.")
            } actions: {
                Button("Open Connection Settings") { showSettings(.app(.connection)) }
            }
        } else {
            ScrollView {
                DashboardContent(source: source, page: page, onRetry: { Task { await env.refreshDashboard() } })
            }
        }
    }
}

struct LiveDashboardSource: DashboardSource, Equatable {
    let env: AppEnvironment
    let visible: Bool
    let held: HeldWhileHidden

    nonisolated static func == (a: Self, b: Self) -> Bool { a.env === b.env && a.visible == b.visible }

    func shown<T>(_ key: String = #function, _ read: () -> T) -> T {
        held.value(key, visible: visible, read)
    }

    var connection: ConnectionHealth { shown { env.live.connection } }
    var serverVersion: String? { shown { env.live.serverVersion } }
    var snapshot: Loadable<Snapshot> { shown { env.live.snapshot } }
    var pomodoro: Loadable<PomoState> { shown { env.live.pomodoro } }
    var stats: Loadable<PomoStats> { shown { env.live.stats } }
    var usage: Loadable<UsageSnapshot> { shown { env.live.usage } }
    var meetings: Loadable<MeetingsState> { shown { env.live.meetings } }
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
    var running: Set<EmberAction> { shown { env.actions.running } }
}

extension Notification.Name {
    static let emberRefreshRequested = Notification.Name("com.ember.refreshRequested")
}
