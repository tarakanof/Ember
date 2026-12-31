import SwiftUI
import EmberKit

@MainActor
@Observable
final class WindowPanes {
    private(set) var tree = SettingsTree(devices: [])
    private(set) var windowVisible = true
    private(set) var width: CGFloat = 824
    @ObservationIgnored let deck = PaneDeck<SidebarDestination>(limit: 12)

    func update(tree: SettingsTree) {
        if tree != self.tree { self.tree = tree }
    }

    func update(windowVisible: Bool) {
        if windowVisible != self.windowVisible { self.windowVisible = windowVisible }
    }

    func update(width: CGFloat) {
        if width > 0, width != self.width { self.width = width }
    }
}

private extension SidebarDestination {
    var paneKey: SidebarDestination {
        if case .settings(let route) = self { .settings(route.paneKey) } else { self }
    }
}

struct WindowPaneView: View {
    @Environment(AppEnvironment.self) private var env
    let panes: WindowPanes
    let destination: SidebarDestination

    var body: some View {
        let env = env
        let panes = panes
        PaneDeckView(panes.deck, showing: destination.paneKey) { WindowPane(env: env, panes: panes, destination: $0) }
            .ignoresSafeArea()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panes.update(width: $0) }
    }
}

struct WindowPaneChrome: ViewModifier {
    let env: AppEnvironment
    let page: DashboardPage?
    let route: SettingsRoute
    let tree: SettingsTree
    @Environment(\.windowVisible) private var isVisible
    @State private var held = HeldWhileHidden()
    @State private var compact = false

    private var source: LiveDashboardSource { LiveDashboardSource(env: env, visible: isVisible, held: held) }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Bool.self) { $0.size.width < 740 } action: { compact = $0 }
            .navigationTitle(page.map { Text($0.title) } ?? tree.windowTitle(for: route))
            .navigationSubtitle(page == nil ? settingsSubtitle : dashboardSubtitle)
            .toolbar {
                if let page {
                    DashboardToolbar(env: env, source: source, page: page)
                } else if let node = tree.node(for: route), node.appsRoute != nil {
                    ToolbarItem(placement: .principal) {
                        DeviceToolbar(node: node, route: route, compact: compact)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
    }

    private var dashboardSubtitle: Text {
        let source = source
        let offline: FeedError? = if case .offline = source.connection { source.snapshot.error } else { nil }
        return Text(source.connection.subtitle(serverHost: env.serverURL?.host(), serverVersion: source.serverVersion,
                                               offlineReason: offline))
    }

    private var settingsSubtitle: Text {
        let status = AggregateSaveStatus.combine((env.settings.all + env.deviceSettings.all + env.knob.all + [env.clockConfig]).map(\.status))
        if let message = status.subtitle { return Text(message) }
        switch route {
        case .source: return Text("Shared source settings")
        case .device(_, .app), .device(_, .apps): return Text("Device apps")
        case .device: return Text("Device settings")
        case .app, .demo: return Text("App settings")
        }
    }
}

private struct WindowPane: View {
    let env: AppEnvironment
    let panes: WindowPanes
    let destination: SidebarDestination
    #if DEBUG
    @State private var counted = false
    #endif

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .environment(env)
            .environment(env.deviceSettings)
            .environment(\.settingsTree, panes.tree)
            .environment(\.windowVisible, panes.windowVisible)
            #if DEBUG
            .onAppear {
                if !counted { NavigationProbe.paneBuilt() }
                counted = true
            }
            #endif
    }

    @ViewBuilder private var content: some View {
        switch destination {
        case .dashboard(let page):
            DashboardPane(page: page)
        case .settings(let key):
            let route = panes.tree.resolve(key)
            SettingsDetail(route: route, tree: panes.tree)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let node = panes.tree.node(for: route) { DevicePageStrip(node: node, route: route, width: panes.width) }
                }
        }
    }
}
