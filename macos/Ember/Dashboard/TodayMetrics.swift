import SwiftUI
import EmberKit

struct TodayMetrics: View {
    let activity: Loadable<ActivitySummary>
    let stats: Loadable<PomoStats>?

    @State private var bySource = false

    var body: some View {
        let total = activity.dailyAgentTotals
        let focus = stats?.error == nil ? stats?.value?.today : nil
        let showFocus = stats != nil && stats?.error != .featureOff
        let showActivity = activity.error != .featureOff
        if showFocus || showActivity {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(stats == nil ? "Today" : "Daily totals").font(.headline)
                    Spacer()
                    if (showActivity && activity.error != nil) || (showFocus && stats?.error != nil) {
                        Text("Some totals unavailable")
                    } else if activity.value?.recording == false {
                        Label("Activity recording off", systemImage: "pause.circle")
                    }
                }
                .foregroundStyle(.secondary)
                HStack(spacing: 0) {
                    if showFocus {
                        metric("Focus time", "timer", .orange, focus.map { DurationText.minutes($0.focusMin) })
                        if showActivity { Divider() }
                    }
                    if showActivity {
                        metric("Agent time", "cpu", .blue, total.map(activeTime))
                            .help("Recorded active time across all agents today")
                        Divider()
                        metric("Agent sessions", "sparkles", .purple, total?.sessions.formatted())
                        Divider()
                        metric("Waits for input", "hand.raised", .teal, total?.attention.formatted())
                            .help("Number of times agents entered the waiting state today")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                if stats == nil, case .loaded(let summary, _) = activity,
                   !summary.today.byTool.isEmpty || !summary.today.bySource.isEmpty {
                    Divider()
                    breakdown(summary.today)
                }
            }
            .padding(16)
            .dashboardSurface()
        }
    }

    private func activeTime(_ row: ActivitySummary.Totals) -> String {
        DurationText.minutes(Int((Double(row.activeSec) / 60).rounded()))
    }

    private func breakdown(_ today: ActivitySummary.Window) -> some View {
        let rows = bySource ? today.bySource : today.byTool
        return Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 8) {
            GridRow {
                Picker("Group activity by", selection: $bySource) {
                    Text("Tool").tag(false)
                    Text("Source").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .frame(maxWidth: .infinity, alignment: .leading)
                Text("Agent time")
                Text("Sessions")
                Text("Waits for input")
            }
            .foregroundStyle(.secondary)
            ForEach(rows) { row in
                GridRow {
                    Group {
                        if let key = row.key {
                            if bySource { Text(verbatim: key) } else { Text(AppNames.display(key)) }
                        } else {
                            Text("Unknown")
                        }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(verbatim: activeTime(row))
                    Text(row.sessions, format: .number)
                    Text(row.attention, format: .number)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .monospacedDigit()
        .font(.callout)
    }

    private func metric(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ value: String?) -> some View {
        VStack(spacing: 6) {
            Text(verbatim: value ?? "—")
                .font(.system(.title, design: .rounded, weight: .semibold))
                .monospacedDigit()
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(color)
                Text(title).foregroundStyle(.secondary)
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { Text(verbatim: $0) } ?? Text("Not available"))
    }
}
