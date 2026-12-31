import SwiftUI
import AppKit
import EmberKit

@main
struct EmberApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    private var env: AppEnvironment { delegate.env }

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environment(env)
                .capturesOpenWindow(into: env)
        } label: {
            MenuBarLabel(state: env.menuBarLabel)
        }
        .menuBarExtraStyle(.window)
        .commands { EmberCommands(env: env) }

        Window("Ember", id: WindowID.dashboard) {
            SettingsRootView()
                .environment(env)
                .capturesOpenWindow(into: env)
        }
        .defaultSize(width: 1060, height: 760)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(UserDefaults.standard.bool(forKey: "dashboard.openAtLaunch") ? .presented : .suppressed)
        .restorationBehavior(.disabled)
    }
}

private struct EmberCommands: Commands {
    let env: AppEnvironment

    var body: some Commands {
        CommandGroup(replacing: .appSettings) { OpenWindowCommand(title: "Settings…", id: WindowID.settings, key: ",") }
        CommandGroup(before: .windowArrangement) {
            OpenWindowCommand(title: "Open Dashboard", id: WindowID.dashboard, key: "0")
            Divider()
        }
        CommandGroup(after: .textEditing) {
            Button("Search Settings") {
                NotificationCenter.default.post(name: .findEmberSettings, object: nil)
            }
            .keyboardShortcut("f", modifiers: .command)
        }
        CommandGroup(after: .toolbar) {
            Button("Refresh") {
                Task {
                    NotificationCenter.default.post(name: .emberRefreshRequested, object: nil)
                    await env.live.refreshNow()
                    if env.isSettingsOpen {
                        await env.settings.loadAll()
                        await env.deviceSettings.load(force: true)
                    }
                }
            }
            .keyboardShortcut("r", modifiers: .command)
        }
    }
}

private struct OpenWindowCommand: View {
    let title: LocalizedStringKey
    let id: String
    let key: KeyEquivalent
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(title) { presentWindow(id: id, using: openWindow) }
        .keyboardShortcut(key, modifiers: .command)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let env = AppEnvironment()

    func applicationDidFinishLaunching(_ note: Notification) {
        #if DEBUG
        HardwareSnapshotRenderer.runIfRequested()
        DashboardSnapshotRenderer.runIfRequested()
        SettingsSnapshotRenderer.runIfRequested()
        MenuPanelSnapshotRenderer.runIfRequested()
        NavigationProbe.runIfRequested(env: env)
        #endif
        NSApp.setActivationPolicy(.accessory)
        BotAnimator.shared.activationPolicyDidChange(.accessory)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(syncPolicy),
                       name: NSWindow.didBecomeKeyNotification, object: nil)
        nc.addObserver(self, selector: #selector(syncPolicy),
                       name: NSWindow.willCloseNotification, object: nil)
    }

    func applicationWillTerminate(_ note: Notification) {
        env.knobControls.shutdown()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        DockMenu.make(env: env)
    }

    @objc private func syncPolicy() {
        DispatchQueue.main.async {
            let hasWindow = NSApp.windows.contains { w in
                w.isVisible && w.styleMask.contains(.titled) && !(w is NSPanel)
            }
            let wanted: NSApplication.ActivationPolicy = hasWindow ? .regular : .accessory
            if NSApp.activationPolicy() != wanted {
                NSApp.setActivationPolicy(wanted)
                BotAnimator.shared.activationPolicyDidChange(wanted)
                if wanted == .regular {
                    NSApp.activate()
                    AppEnvironment.applyAppIcon(AppEnvironment.loadPrefs().appIcon)
                }
            }
        }
    }
}
