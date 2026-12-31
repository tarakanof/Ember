#if DEBUG
import AppKit
import SwiftUI
import EmberKit

@MainActor
enum NavigationProbe {
    nonisolated static var isRequested: Bool { output != nil && envPath != nil }
    nonisolated static var envPath: URL? { path("EMBER_NAVIGATION_PROBE_ENV") }
    nonisolated private static var output: URL? { path("EMBER_NAVIGATION_PROBE") }

    nonisolated private static func path(_ key: String) -> URL? {
        ProcessInfo.processInfo.environment[key].map { URL(fileURLWithPath: $0) }
    }

    private struct InstalledAgents: SMAppServiceControlling, ProducerCommandRunning {
        func register(plistName: String) throws {}
        func unregister(plistName: String) throws {}
        func status(plistName: String) -> AgentRegistration {
            guard ProducerAgent.allCases.contains(where: { $0.plistName == plistName }) else { return .notRegistered }
            Thread.sleep(forTimeInterval: 0.06)
            return .enabled
        }
        func run(executable: String, arguments: [String]) throws -> CommandResult {
            CommandResult(exitCode: 0, stdout: "", stderr: "")
        }
    }

    static func producers() -> ProducerInstallService {
        ProducerInstallService(sm: InstalledAgents(), runner: InstalledAgents(),
                               bundleMacOSDir: Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS"),
                               home: FileManager.default.homeDirectoryForCurrentUser,
                               fileExists: { !$0.hasSuffix(ClaudeHookRegistration.killSwitchRelPath) },
                               readFile: { path in
                                   guard path.hasSuffix(".claude/settings.json") else { return nil }
                                   return Data(#"{"enabledPlugins":{"ember@ember":true}}"#.utf8)
                               })
    }

    final class GrantedPermissions: PermissionSources {
        func localNetwork() async -> LocalNetworkStatus { .granted }
        func producers() async -> ProducerSnapshot? {
            ProducerSnapshot(agents: ProducerAgent.allCases.map { ($0, .on) }, toggle: .on)
        }
        func reminders() -> (status: AccessStatus, inUse: Bool) { (.granted, true) }
        func location() -> AccessStatus { .granted }
        func musicAutomation() async -> (status: AccessStatus?, inUse: Bool) { (.granted, true) }
    }

    private struct Visit: Encodable {
        let page: String
        var blockedMs = 0.0
        var waitedMs = 0.0
    }

    private struct Report: Encodable {
        var unloaded: [String] = []
        var rebuilt = 0
        var first: [Visit] = []
        var again: [Visit] = []
    }

    private static var freshPanes = 0
    private static var visit: Visit?
    private static var passStart = 0.0
    private static var idle = 0.0
    private static var idleSince: Double?

    static func paneBuilt() { freshPanes += 1 }

    static func runIfRequested(env: AppEnvironment) {
        guard isRequested, let output else { return }
        observeMainRunLoop()
        Task { @MainActor in
            env.live.start()
            let window = await dashboardWindow()
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(3))
            var report = Report()
            report.unloaded = unloaded(env)
            let pages = pages(env)
            let detour = DashboardPage.focus
            _ = await measure("detour", for: 500, in: window) { WindowNavigation.shared.page = detour }
            for (name, open) in pages {
                report.first.append(await measure(name, for: 500, in: window, open))
                _ = await measure("detour", for: 200, in: window) { WindowNavigation.shared.page = detour }
                report.again.append(await measure(name, for: 450, in: window, open))
            }
            report.rebuilt = freshPanes - pages.count - 2
            try? JSONEncoder().encode(report).write(to: output)
            exit(0)
        }
    }

    private static func dashboardWindow() async -> NSWindow {
        while true {
            let open = NSApp.windows.first { $0.identifier?.rawValue.hasPrefix(WindowID.dashboard) == true && $0.isVisible }
            if let open { return open }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private static func unloaded(_ env: AppEnvironment) -> [String] {
        let s = env.settings
        let loaded = [
            "pomodoro": s.pomodoro.isLoaded, "weather": s.weather.isLoaded, "meetings": s.meetings.isLoaded,
            "usage": s.usage.isLoaded, "quiet": s.quiet.isLoaded, "display": s.display.isLoaded,
            "controls": s.controls.isLoaded, "day": s.day.isLoaded, "usage accounts": s.usageAccounts.isLoaded,
            "reminders": s.reminders.isLoaded, "agents": s.agentsEnv.isLoaded, "connection": s.connectionEnv.isLoaded,
            "producer tuning": s.producerTuning.isLoaded, "agents reporting": env.producerInstall.snapshot != nil,
            "built-in server": env.builtInServer.isLoaded, "connection test": env.connectionTest.result != nil,
            "clock": env.deviceSettings.isLoaded, "clock apps": !env.deviceSettings.apps.isEmpty,
            "clock buttons": env.deviceSettings.buttons != nil, "clock sounds": env.deviceSettings.audio != .unknown,
            "clock record": env.clockConfig.config.isLoaded, "knob": env.knob.settings.isLoaded,
            "printer": PrinterModelCache.shared.model(for: env.connection.client).config.isLoaded,
        ]
        return loaded.filter { !$0.value }.keys.sorted()
    }

    private static func pages(_ env: AppEnvironment) -> [(String, () -> Void)] {
        let clock = SettingsDevice(id: KnobDevice.clock(in: env.knob.devices)?.id ?? clockDeviceID, kind: .clock,
                                   name: "Clock", state: .ready)
        let knob = SettingsDevice(id: env.knob.knob?.id ?? DeviceKind.knob.placeholderID, kind: .knob, name: "Knob",
                                  state: env.knob.knob == nil ? .notSetUp : .ready,
                                  supportedPages: env.knob.knob?.supportedPages)
        let tree = SettingsTree(devices: [clock, knob])
        let devices = tree.devices.flatMap { [$0.route] + [$0.appsRoute].compactMap { $0 } + $0.apps + $0.hardware }
        return (devices + tree.sources + tree.app).map { route in (route.stored, { showSettings(route) }) }
    }

    private static func measure(_ name: String, for dwell: Double, in window: NSWindow, _ open: () -> Void) async -> Visit {
        var content = fingerprint(window)
        let idleBefore = idle
        passStart = cpu()
        visit = Visit(page: name)
        open()
        var waited = 0.0
        while waited < dwell {
            try? await Task.sleep(for: .milliseconds(8))
            waited = idle - idleBefore
            let now = fingerprint(window)
            if now != content {
                content = now
                visit?.waitedMs = waited
            }
        }
        defer { visit = nil }
        return visit ?? Visit(page: name)
    }

    private static func observeMainRunLoop() {
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { _, activity in
            MainActor.assumeIsolated {
                if activity == .afterWaiting {
                    if let since = idleSince { idle += uptime() - since }
                    idleSince = nil
                    passStart = cpu()
                    return
                }
                idleSince = uptime()
                guard let current = visit else { return }
                visit?.blockedMs = max(current.blockedMs, cpu() - passStart)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    private static func cpu() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
    private static func uptime() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e6 }

    private static func fingerprint(_ window: NSWindow) -> [Int] {
        var views = 0, controls = 0, enabled = 0, height = 0
        func walk(_ view: NSView) {
            views += 1
            if let control = view as? NSControl {
                controls += 1
                if control.isEnabled { enabled += 1 }
            }
            if let scroll = view as? NSScrollView { height += Int(scroll.documentView?.frame.height ?? 0) }
            view.subviews.forEach(walk)
        }
        if let content = window.contentView { walk(content) }
        return [views, controls, enabled, height]
    }
}
#endif
