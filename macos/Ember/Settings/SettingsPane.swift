import SwiftUI
import EmberKit

extension AppPane {
    var title: LocalizedStringResource {
        switch self {
        case .general:     "General"
        case .connection:  "Connection"
        case .permissions: "Permissions"
        case .sounds:      "Sounds & Alerts"
        }
    }

    var systemImage: String {
        switch self {
        case .general:     "gearshape"
        case .connection:  "network"
        case .permissions: "hand.raised"
        case .sounds:      "bell.badge"
        }
    }
}

extension SourceID {
    var title: LocalizedStringResource {
        switch self {
        case .agents:   "Agents"
        case .dayClock: "Day Clock"
        case .focus:    "Focus"
        case .weather:  "Weather"
        case .calendar: "Calendar"
        case .music:    "Music"
        case .printer:  "3D Printer"
        }
    }

    var systemImage: String {
        switch self {
        case .agents:   "sparkles"
        case .dayClock: "clock.badge.checkmark"
        case .focus:    "timer"
        case .weather:  "cloud.sun"
        case .calendar: "calendar"
        case .music:    "music.note"
        case .printer:  EmberSymbol.printer3D
        }
    }
}

extension HardwarePage {
    var title: LocalizedStringResource {
        switch self {
        case .status:   "Status"
        case .health:   "Hardware"
        case .display:  "Display"
        case .timeDate: "Time & Date"
        case .buttons:  "Buttons"
        case .sensors:  "Sensors"
        case .sounds:   "Sounds"
        case .behavior: "Behavior"
        }
    }

    var systemImage: String {
        switch self {
        case .status:   "info.circle"
        case .health:   "waveform.path.ecg"
        case .display:  "sun.max"
        case .timeDate: "calendar.badge.clock"
        case .buttons:  "hand.tap"
        case .sensors:  "thermometer.medium"
        case .sounds:   "speaker.wave.2"
        case .behavior: "slider.horizontal.3"
        }
    }
}

extension AppID {
    var title: LocalizedStringResource {
        switch self {
        case .agents:   "Agents"
        case .bot:      "Bot"
        case .day:      "Day Clock"
        case .focus:    "Focus"
        case .weather:  "Weather"
        case .calendar: "Calendar"
        case .nowplaying: "Now Playing"
        case .controls: "Controls"
        case .print:    "3D Printer"
        }
    }

    var systemImage: String {
        switch self {
        case .agents:   "sparkles"
        case .bot:      "face.smiling"
        case .day:      "clock.badge.checkmark"
        case .focus:    "timer"
        case .weather:  "cloud.sun"
        case .calendar: "calendar"
        case .nowplaying: "music.note"
        case .controls: "dial.medium"
        case .print:    EmberSymbol.printer3D
        }
    }
}

extension DeviceKind {
    var title: LocalizedStringResource {
        switch self {
        case .clock: "Clock"
        case .knob:  "Knob"
        }
    }

    var systemImage: String {
        switch self {
        case .clock: "clock"
        case .knob:  "dial.medium"
        }
    }

    var appsTitle: LocalizedStringResource {
        switch self {
        case .clock: "Rotation"
        case .knob:  "Pages"
        }
    }

    var appsSystemImage: String {
        switch self {
        case .clock: "arrow.triangle.2.circlepath"
        case .knob:  "rectangle.stack"
        }
    }
}

extension SettingsTree {
    func node(for route: SettingsRoute) -> SettingsTree.Device? {
        guard let id = route.deviceID else { return nil }
        return devices.first { $0.id == id }
    }

    private func kind(of route: SettingsRoute) -> DeviceKind {
        node(for: route)?.device.kind ?? route.deviceID.flatMap { DeviceKind(deviceID: $0) } ?? .clock
    }

    func title(for route: SettingsRoute) -> LocalizedStringResource {
        switch route {
        case .app(let p): p.title
        case .source(let s): s.title
        case .device(_, .hardware(let h)): h.title
        case .device(_, .app(let a)): a.title
        case .device(_, .apps): kind(of: route).appsTitle
        case .demo: "Demo"
        }
    }

    func systemImage(for route: SettingsRoute) -> String {
        switch route {
        case .app(let p): p.systemImage
        case .source(let s): s.systemImage
        case .device(_, .hardware(let h)): h.systemImage
        case .device(_, .app(let a)): a.systemImage
        case .device(_, .apps): kind(of: route).appsSystemImage
        case .demo: "play.rectangle"
        }
    }

    func windowTitle(for route: SettingsRoute) -> Text {
        guard let node = node(for: route) else { return Text(title(for: route)) }
        let name = node.device.name
        if case .device(_, .hardware(.status)) = route { return Text(verbatim: name) }
        return Text("\(String(localized: title(for: route))) — \(name)",
                    comment: "Settings window title for a device's page: the page (\"Weather\"), then the device's name (\"Clock\").")
    }
}

private struct SettingsTreeKey: EnvironmentKey {
    static let defaultValue = SettingsTree(devices: [])
}

extension EnvironmentValues {
    var settingsTree: SettingsTree {
        get { self[SettingsTreeKey.self] }
        set { self[SettingsTreeKey.self] = newValue }
    }
}

@MainActor
func showSettings(_ route: SettingsRoute) {
    WindowNavigation.shared.page = nil
    let defaults = UserDefaults.standard
    defaults.set(route.stored, forKey: SettingsRoute.storageKey)
    defaults.set(defaults.integer(forKey: SettingsRoute.revealKey) &+ 1, forKey: SettingsRoute.revealKey)
}

let clockDeviceID = DeviceKind.clock.placeholderID

struct SettingsResults: View {
    let tree: SettingsTree
    let query: String

    private struct Result: Identifiable {
        let id: SettingsRoute
        let hit: SettingsSearch.Hit
    }

    private struct Group: Identifiable {
        let id: String
        let title: String
        let routes: [Result]
    }

    var firstRoute: SettingsRoute? { groups.first?.routes.first?.id }

    private var groups: [Group] {
        var result: [Group] = []
        func add(_ id: String, _ title: String, _ routes: [SettingsRoute], aliases: [String] = []) {
            let matches = routes.compactMap { route -> Result? in
                var labels = aliases + [title, String(localized: tree.title(for: route))]
                if case .device(_, .app) = route { labels.append(String(localized: "Apps")) }
                guard let hit = SettingsSearch.hit(query, labels: labels, route: route) else { return nil }
                return Result(id: route, hit: hit)
            }
            if !matches.isEmpty { result.append(Group(id: id, title: title, routes: matches)) }
        }
        for node in tree.devices where node.device.state != .loading {
            let routes = [node.route] + node.hardware + [node.appsRoute].compactMap { $0 } + node.apps
            add(node.id, node.device.name, routes, aliases: [String(localized: node.device.kind.title), node.device.kind.rawValue])
        }
        add("sources", String(localized: "Sources"), tree.sources)
        add("app", String(localized: "App"), tree.app + tree.tools)
        return result
    }

    var body: some View {
        let matches = groups
        if matches.isEmpty && DashboardRows.matching(query).isEmpty {
            Text("No matching settings or reports").foregroundStyle(.secondary)
        }
        ForEach(matches) { group in
            Section {
                ForEach(group.routes) { result in
                    let route = result.id
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tree.title(for: route))
                            if case .control(let label) = result.hit {
                                Text(verbatim: label).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    } icon: {
                        SymbolImage(tree.systemImage(for: route))
                    }
                    .tag(SidebarDestination.settings(route))
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text(verbatim: group.title)
            }
        }
    }
}

extension Notification.Name {
    static let findEmberSettings = Notification.Name("com.ember.findSettings")
}

struct SettingsSearchField: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .focused(focused)
                .onExitCommand {
                    query = ""
                    focused.wrappedValue = false
                }
            if !query.isEmpty {
                Button("Clear search", systemImage: "xmark.circle.fill") {
                    query = ""
                    focused.wrappedValue = true
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            } else if !focused.wrappedValue {
                Text(verbatim: "⌘F").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused.wrappedValue ? Color.accentColor : .clear, lineWidth: 2))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
