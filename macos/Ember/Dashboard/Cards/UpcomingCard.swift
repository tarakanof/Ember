import SwiftUI
import EmberKit

struct UpcomingCard: View {
    let meetings: Loadable<MeetingsState>
    let reminders: [UpcomingItem]
    var meetingsEnabled: Bool?
    var now = Date()

    var body: some View {
        DashboardCard(title: "Upcoming", systemImage: "calendar") {
            FeedStateView(feed: model(), placeholder: Self.placeholder, isEmpty: \.isEmpty,
                          emptyTitle: "Nothing in the next 36 hours", emptySymbol: "calendar") { items in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        row(item)
                        if item.id != items.last?.id { Divider().padding(.leading, 26) }
                    }
                }
            }
        }
    }

    private func model() -> Loadable<[UpcomingItem]> {
        let merge = { (m: MeetingsState?) in
            UpcomingItem.merge(meetings: m?.upcoming ?? [], reminders: reminders, now: now)
        }
        if meetingsEnabled == false || meetings.error == .featureOff {
            return .loaded(merge(nil), at: now)
        }
        if meetings.value == nil, !reminders.isEmpty { return .loaded(merge(nil), at: now) }
        return meetings.map { merge($0) }
    }

    private func row(_ item: UpcomingItem) -> some View {
        HStack(spacing: 8) {
            UpcomingSymbol(kind: item.kind)
            Text(verbatim: item.title)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            UpcomingTime(date: item.date, now: now)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    static let placeholder: [UpcomingItem] = [
        UpcomingItem(id: "1", kind: .meeting, title: "Team standup", date: .now.addingTimeInterval(900)),
        UpcomingItem(id: "2", kind: .reminder, title: "Call the bank", date: .now.addingTimeInterval(7200)),
        UpcomingItem(id: "3", kind: .meeting, title: "One-on-one", date: .now.addingTimeInterval(14400)),
    ]
}

struct UpcomingSymbol: View {
    let kind: UpcomingItem.Kind

    var body: some View {
        Image(systemName: kind == .meeting ? "calendar" : "checklist")
            .foregroundStyle(kind == .meeting ? Color.accentColor : Color.orange)
            .frame(width: 18)
            .accessibilityLabel(kind == .meeting ? Text("Meeting") : Text("Reminder"))
    }
}

struct UpcomingTime: View {
    let date: Date
    let now: Date

    var body: some View {
        label
            .font(.callout)
            .foregroundStyle(date.timeIntervalSince(now) < UpcomingItem.relativeBelow ? .primary : .secondary)
            .monospacedDigit()
    }

    @ViewBuilder
    private var label: some View {
        let delta = date.timeIntervalSince(now)
        if delta < 60 {
            Text("Now")
        } else if delta < UpcomingItem.relativeBelow {
            Text("in \(Int((delta / 60).rounded())) min")
        } else if Calendar.current.isDate(date, inSameDayAs: now) {
            Text(date, format: .dateTime.hour().minute())
        } else {
            Text(date, format: .dateTime.weekday(.abbreviated).hour().minute())
        }
    }
}
