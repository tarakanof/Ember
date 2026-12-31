#if DEBUG
import AppKit
import SwiftUI
import EmberKit

@MainActor
enum SettingsSnapshotRenderer {
    nonisolated static let environmentKey = "EMBER_SETTINGS_SNAPSHOTS"

    nonisolated static var isRequested: Bool { ProcessInfo.processInfo.environment[environmentKey] != nil }

    static func runIfRequested() {
        guard let dir = ProcessInfo.processInfo.environment[environmentKey] else { return }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { @MainActor in
            let tree = SettingsTree(devices: DeviceKind.allCases.map {
                SettingsDevice(id: $0.placeholderID, kind: $0, name: String(localized: $0.title), state: .ready)
            })
            let fullKnob = SettingsDevice(id: "knob", kind: .knob, name: "Knob", state: .ready,
                                          supportedPages: AppID.allCases.compactMap(AppCatalog.knobPage))
            let devices = SettingsTree(devices: [tree.devices[0].device, fullKnob])
            for width in [550, 824] {
                let strips = VStack(spacing: 14) {
                    ForEach(devices.devices) { node in
                        if let app = node.apps.first, let setting = node.hardware.first {
                            DeviceToolbar(node: node, route: app, compact: width < 740)
                            DevicePageStrip(node: node, route: app, width: CGFloat(width))
                            DevicePageStrip(node: node, route: setting, width: CGFloat(width))
                        }
                    }
                }
                .padding(.vertical)
                .frame(width: CGFloat(width))
                .environment(\.settingsTree, devices)
                await render(strips, scheme: width == 550 ? .light : .dark,
                             to: out.appending(path: "device-navigation-\(width).png"))
            }
            let search = HStack(spacing: 1) {
                ForEach(["brightness", "quiet hours", "weekly goal", "knob wifi"], id: \.self) { query in
                    SearchSample(tree: devices, query: query)
                }
            }
            await render(search, scheme: .light, to: out.appending(path: "settings-search.png"))
            let sample = HStack(spacing: 0) {
                List { SettingsResults(tree: tree, query: "clock") }
                    .listStyle(.sidebar)
                    .frame(width: 220)
                VStack {
                    DeviceToolbar(node: tree.devices[0], route: tree.devices[0].route, compact: false)
                    Form {
                    ClockCard(screen: .loaded(DashboardFixtures.ledFrame, at: DashboardFixtures.now),
                              actions: ClockDisplayActions(displayPower: true))
                    }
                }
                .formStyle(.grouped)
                .environment(\.settingsTree, tree)
            }
            .frame(width: 900, height: 520)
            await render(sample, scheme: .light, to: out.appending(path: "clock-search.png"))
            for scheme in [ColorScheme.light, .dark] {
                await render(SidebarSample(), scheme: scheme,
                             to: out.appending(path: "printer-sidebar-\(scheme == .dark ? "dark" : "light").png"))
            }
            exit(0)
        }
    }

    private struct SearchSample: View {
        let tree: SettingsTree
        let query: String
        @FocusState private var focused: Bool

        var body: some View {
            List {
                DashboardRows(query: query)
                SettingsResults(tree: tree, query: query)
            }
            .listStyle(.sidebar)
            .safeAreaInset(edge: .top, spacing: 0) {
                SettingsSearchField(query: .constant(query), focused: $focused)
            }
            .frame(width: 236, height: 280)
        }
    }

    private struct SidebarSample: View {
        var body: some View {
            HStack(alignment: .top, spacing: 24) {
                List {
                    Section("Sources") {
                        row(String(localized: SourceID.weather.title), SourceID.weather.systemImage)
                        row(String(localized: SourceID.printer.title), SourceID.printer.systemImage)
                        row(String(localized: SourceID.music.title), SourceID.music.systemImage)
                    }
                    Section("Clock") {
                        row(String(localized: AppID.weather.title), AppID.weather.systemImage)
                        row(String(localized: AppID.print.title), AppID.print.systemImage)
                    }
                    Section("Knob") {
                        row(String(localized: AppID.weather.title), AppID.weather.systemImage)
                        row(String(localized: AppID.print.title), AppID.print.systemImage)
                    }
                }
                .listStyle(.sidebar)
                .frame(width: 240, height: 360)
                Form { SourceLinkSection(source: .printer) }
                    .formStyle(.grouped)
                    .frame(width: 380, height: 160)
                VStack(alignment: .leading, spacing: 18) {
                    ForEach([12.0, 16.0, 24.0, 48.0], id: \.self) { size in
                        HStack(spacing: 14) {
                            SymbolImage(EmberSymbol.printer3D).font(.system(size: size))
                            Image(systemName: "cloud.sun").font(.system(size: size))
                            Text(verbatim: "\(Int(size)) pt").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.top, 20)
            }
            .padding(20)
        }

        private func row(_ title: String, _ symbol: String) -> some View {
            Label { Text(verbatim: title) } icon: { SymbolImage(symbol) }
        }
    }

    private static func render<V: View>(_ view: V, scheme: ColorScheme, to url: URL) async {
        let root = view
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            .environment(\.controlActiveState, .key)
        let host = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 900, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        host.frame.size = host.fittingSize
        window.setContentSize(host.fittingSize)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(800))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
#endif
