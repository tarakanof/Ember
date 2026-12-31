import SwiftUI
import EmberKit

struct SettingsRootView: View {
    @Environment(AppEnvironment.self) private var env
    @AppStorage(SettingsRoute.storageKey) private var routeName = SettingsRoute.fallback.stored
    @AppStorage(SettingsRoute.revealKey) private var reveal = 0
    @AppStorage(DeveloperTools.storageKey) private var developerTools = false

    @Bindable private var navigation = WindowNavigation.shared
    @State private var isVisible = true
    @State private var columns = NavigationSplitViewVisibility.all
    @FocusState private var searching: Bool
    @State private var panes = WindowPanes()

    private var tree: SettingsTree { SettingsTree(devices: devices, developerTools: developerTools) }

    private var devices: [SettingsDevice] {
        let knob = env.knob
        let knobState: SettingsDevice.State =
            knob.knob != nil ? .ready
            : !knob.isLoaded ? (knob.loadError == nil ? .loading : .unavailable)
            : .notSetUp
        return [
            SettingsDevice(id: KnobDevice.clock(in: knob.devices)?.id ?? clockDeviceID, kind: .clock, name: String(localized: DeviceKind.clock.title), state: .ready),
            SettingsDevice(id: knob.knob?.id ?? DeviceKind.knob.placeholderID, kind: .knob,
                           name: knob.knob?.name ?? String(localized: DeviceKind.knob.title), state: knobState,
                           supportedPages: knob.knob?.supportedPages),
        ]
    }

    private var selection: Binding<SidebarDestination?> {
        Binding(
            get: {
                if let page = navigation.page { return .dashboard(page) }
                return .settings(tree.sidebarRoute(SettingsRoute(stored: routeName), searching: !navigation.query.isEmpty))
            },
            set: { destination in
                switch destination {
                case .dashboard(let page):
                    navigation.page = page
                case .settings(let route):
                    routeName = route.stored
                    navigation.page = nil
                case nil: break
                }
            })
    }

    var body: some View {
        let tree = tree
        let route = tree.resolve(SettingsRoute(stored: routeName))
        NavigationSplitView(columnVisibility: $columns) {
            List(selection: selection) {
                DashboardRows(query: navigation.query)
                if navigation.query.isEmpty {
                    Section("Devices") {
                        ForEach(tree.devices) { node in
                            DeviceRow(device: node.device)
                                .tag(SidebarDestination.settings(node.route))
                        }
                    }
                    SettingsGroups(tree: tree, route: navigation.page == nil ? route : nil)
                } else {
                    SettingsResults(tree: tree, query: navigation.query)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsSearchField(query: $navigation.query, focused: $searching)
                    .onSubmit {
                        let query = navigation.query.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !query.isEmpty else { return }
                        if let page = DashboardRows.matching(query).first {
                            selection.wrappedValue = .dashboard(page)
                        } else if let route = SettingsResults(tree: tree, query: query).firstRoute {
                            selection.wrappedValue = .settings(route)
                        } else {
                            return
                        }
                        searching = false
                    }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 236, max: 270)
        } detail: {
            WindowPaneView(panes: panes, destination: navigation.page.map(SidebarDestination.dashboard) ?? .settings(route))
                .modifier(WindowPaneChrome(env: env, page: navigation.page, route: route, tree: tree))
        }
        .frame(minWidth: 820, minHeight: 560)
        .taskWhileVisible { await env.live.track(.clockHealth) }
        .repeatsWhileVisible(every: .seconds(30)) { await env.knob.loadRegistry() }
        .taskWhileVisible(id: env.serverURL) { env.loadMissingSettings() }
        .onAppear {
            settle(tree)
            env.isSettingsOpen = navigation.page == nil
            panes.deck.reopen()
        }
        .onChange(of: navigation.page == nil) { _, settings in env.isSettingsOpen = settings }
        .onDisappear {
            env.isSettingsOpen = false
            panes.deck.close()
        }
        .onReceive(NotificationCenter.default.publisher(for: .findEmberSettings)) { _ in
            columns = .all
            searching = true
        }
        .onChange(of: routeName) { settle(tree) }
        .onChange(of: reveal) {
            navigation.query = ""
            settle(tree)
        }
        .onChange(of: tree, initial: true) { _, new in
            panes.update(tree: new)
            settle(new)
        }
        .onChange(of: isVisible, initial: true) { _, visible in panes.update(windowVisible: visible) }
        .background(WindowVisibilityReader(isVisible: $isVisible))
        .environment(\.windowVisible, isVisible)
    }

    private func settle(_ tree: SettingsTree) {
        let route = tree.resolve(SettingsRoute(stored: routeName))
        if !tree.holdsStoredRoute, route.stored != routeName { routeName = route.stored }
    }
}

private struct DeviceRow: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(\.windowVisible) private var windowVisible
    let device: SettingsDevice

    private func online(at now: Date) -> Bool? {
        switch device.kind {
        case .clock:
            return env.live.clockHealth.value?.device?.reachable
        case .knob:
            guard device.state == .ready, let knob = env.knob.knob else { return nil }
            return knob.isOnline(now: now)
        }
    }

    var body: some View {
        TimelineView(WindowPeriodicSchedule(interval: 30, windowVisible: windowVisible)) { context in
            let online = online(at: context.date)
            DeviceLabel(device: device, online: online)
            .accessibilityLabel(accessibilityText(online: online))
        }
    }

    private func accessibilityText(online: Bool?) -> Text {
        let kind = String(localized: device.kind.title)
        let who = device.name == kind ? device.name : "\(device.name), \(kind)"
        switch (device.state, online) {
        case (.notSetUp, _):
            return Text("\(who), not set up",
                        comment: "VoiceOver label of a Settings sidebar device that isn't set up: its name (and kind, \"Desk knob, Knob\").")
        case (.unavailable, _):
            return Text("\(who), unreachable",
                        comment: "VoiceOver label of a Settings sidebar device whose server didn't answer: its name (and kind, \"Desk knob, Knob\").")
        case (_, true?):
            return Text("\(who), online",
                        comment: "VoiceOver label of a Settings sidebar device: its name (and kind, \"Desk knob, Knob\").")
        case (_, false?):
            return Text("\(who), offline",
                        comment: "VoiceOver label of a Settings sidebar device: its name (and kind, \"Desk knob, Knob\").")
        default:
            return Text("\(who), status unknown",
                        comment: "VoiceOver label of a Settings sidebar device whose reachability isn't known yet: its name (and kind, \"Desk knob, Knob\").")
        }
    }
}

struct SettingsDetail: View {
    let route: SettingsRoute
    let tree: SettingsTree

    var body: some View {
        switch route {
        case .app(.general):     GeneralPane()
        case .app(.connection):  ConnectionPane()
        case .app(.permissions): PermissionsPane()
        case .app(.sounds):      QuietHoursPane()
        case .source(.agents):   AgentsSourcePane()
        case .source(.dayClock): DayClockPane()
        case .source(.focus):    FocusSourcePane()
        case .source(.weather):  WeatherSourcePane()
        case .source(.calendar): CalendarSourcePane()
        case .source(.music):    MusicSourcePane()
        case .source(.printer):  PrinterSourcePane()
        case .demo:              KnobDemoPane()
        case .device(let id, let page):
            switch tree.node(for: route)?.device.kind ?? DeviceKind(deviceID: id) {
            case .clock?: ClockDetail(page: page)
            case .knob?: KnobDetail(page: page)
            case nil: ConnectionPane()
            }
        }
    }
}

private struct ClockDetail: View {
    let page: DevicePage

    var body: some View {
        switch page {
        case .hardware(.health):   ClockHardwarePane()
        case .hardware(.display):  ClockPage { DisplaySection() }
        case .hardware(.timeDate): ClockPage { TimeDateSection() }
        case .hardware(.buttons):  ClockPage { ButtonsSection() }
        case .hardware(.sensors):  ClockPage { SensorsSection() }
        case .hardware(.sounds):   ClockSoundsPane()
        case .hardware:            ClockStatusPane()
        case .apps:                ClockPage { RotationSection(); NativeAppsSection() }
        case .app(.agents):        ClockAgentsAppPane()
        case .app(.focus):         ClockFocusAppPane()
        case .app(.weather):       ClockWeatherAppPane()
        case .app(.calendar):      ClockCalendarAppPane()
        case .app(.print):         ClockPrinterAppPane()
        case .app:                 ClockPage { RotationSection(); NativeAppsSection() }
        }
    }
}
