#if DEBUG
import AppKit
import SwiftUI
import EmberKit

@MainActor
enum MenuPanelSnapshotRenderer {
    nonisolated static let environmentKey = "EMBER_MENU_SNAPSHOTS"

    nonisolated static var isRequested: Bool { ProcessInfo.processInfo.environment[environmentKey] != nil }

    static func runIfRequested() {
        guard let dir = ProcessInfo.processInfo.environment[environmentKey] else { return }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        Task { @MainActor in
            for (name, source) in samples {
                for scheme in [ColorScheme.light, .dark] {
                    await render(MenuPanelContent(source: source, perform: { _ in }), scheme: scheme,
                                 to: out.appending(path: "\(name)-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
            exit(0)
        }
    }

    private static let apps = try! JSONDecoder().decode(
        [AppToggle].self, from: Data(#"[{"name":"claude","enabled":true},{"name":"weather","enabled":false}]"#.utf8))

    static var samples: [(String, DashboardData)] {
        var busy = DashboardFixtures.established
        busy.snapshot = .loaded(DashboardFixtures.menuSnapshot, at: busy.now)
        busy.pomodoro = .loaded(DashboardFixtures.pomo(phase: "focus", running: false, paused: true,
                                                       remaining: 1122, planned: 1500, round: 2), at: busy.now)
        busy.clockMenu = MenuRows.clockMenu(clockDisabled: false, usage: busy.usage, clockHealth: .loading,
                                            apps: .loaded(apps, at: busy.now),
                                            matrixPower: nil)
        var idle = DashboardFixtures.newUser
        idle.snapshot = .loaded(Snapshot(sessions: []), at: idle.now)
        idle.clockMenu = busy.clockMenu
        idle.waitingUpdate = "0.95.0"
        var stale = busy
        stale.pomodoro = .failed(.offline, last: DashboardFixtures.pomo(phase: "focus", running: true, remaining: 1122,
                                                                        planned: 1500, round: 2),
                                 lastAt: Date().addingTimeInterval(-90))
        var noStats = idle
        noStats.stats = .loading
        var offline = DashboardFixtures.offline
        offline.connection = .offline(since: offline.now.addingTimeInterval(-600))
        var setup = DashboardFixtures.loading
        setup.connection = .unconfigured
        return [("busy", busy), ("idle", idle), ("stale", stale), ("no-stats", noStats), ("offline", offline), ("setup", setup)]
    }

    private static func render<V: View>(_ view: V, scheme: ColorScheme, to url: URL) async {
        let host = NSHostingView(rootView: view
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, scheme)
            .environment(\.controlActiveState, .key))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
        window.contentView = host
        window.setContentSize(host.fittingSize)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }
}
#endif
