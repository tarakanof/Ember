import SwiftUI
import EmberKit

extension DashboardPage {
    var source: SourceID? {
        switch self {
        case .today: nil
        case .focus: .focus
        case .agents: .agents
        case .dayClock: .dayClock
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .today: "Today"
        case .focus: "Focus trends"
        case .agents: "Agent activity"
        case .dayClock: "Work hours"
        }
    }

    var badge: (symbol: String, color: Color) {
        switch self {
        case .today: ("sun.max.fill", .orange)
        case .focus: ("timer", .indigo)
        case .agents: ("waveform.path.ecg", .teal)
        case .dayClock: ("clock.fill", .blue)
        }
    }
}

enum SidebarDestination: Hashable {
    case dashboard(DashboardPage)
    case settings(SettingsRoute)
}

@MainActor
@Observable
final class WindowNavigation {
    static let shared = WindowNavigation()
    var page: DashboardPage? = .today
    var query = ""
}

struct DashboardRows: View {
    var query = ""

    static func matching(_ query: String) -> [DashboardPage] {
        DashboardPage.allCases.filter {
            SettingsSearch.matches(query, labels: [String(localized: "Dashboard"), String(localized: $0.title), $0.source.map { String(localized: $0.title) } ?? ""])
        }
    }

    var body: some View {
        let pages = Self.matching(query)
        if !pages.isEmpty {
            Section("Dashboard") {
                ForEach(pages, id: \.self) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.badge.symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(item.badge.color.gradient, in: RoundedRectangle(cornerRadius: 7))
                            .accessibilityHidden(true)
                        Text(item.title).font(.body.weight(.medium))
                    }
                    .padding(.vertical, 4)
                    .tag(SidebarDestination.dashboard(item))
                }
            }
        }
    }
}

struct DeviceLabel: View {
    let device: SettingsDevice
    let online: Bool?

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.kind == .clock ? "rectangle.inset.filled" : "dial.medium.fill")
                .font(.system(size: 21))
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: device.name).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) {
                    Circle().fill(online == true ? Color.green : .secondary).frame(width: 6, height: 6)
                    status
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
    }

    private var status: Text {
        switch device.state {
        case .loading: Text("Loading…")
        case .unavailable: Text("Unreachable")
        case .notSetUp: Text("Set up device")
        case .ready:
            if let online { Text(online ? "Online" : "Offline") } else { Text("Status unknown") }
        }
    }
}

struct SettingsGroups: View {
    let tree: SettingsTree
    let route: SettingsRoute?
    @State private var sourcesOpen = false
    @State private var appOpen = false

    var body: some View {
        Section("Settings") {
            group("Sources", "Data shared by devices", tree.sources, open: $sourcesOpen)
            group("App", "Connection, alerts and more", tree.app + tree.tools, open: $appOpen)
        }
        .onChange(of: route, initial: true) { _, selection in
            sourcesOpen = selection.map(tree.sources.contains) ?? false
            appOpen = selection.map { tree.app.contains($0) || tree.tools.contains($0) } ?? false
        }
    }

    private func group(_ title: LocalizedStringKey, _ detail: LocalizedStringKey,
                       _ routes: [SettingsRoute], open: Binding<Bool>) -> some View {
        DisclosureGroup(isExpanded: open) {
            ForEach(routes, id: \.self) { item in
                Text(tree.title(for: item))
                    .padding(.vertical, 2)
                    .tag(SidebarDestination.settings(item))
            }
        } label: {
            Button {
                open.wrappedValue.toggle()
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}
