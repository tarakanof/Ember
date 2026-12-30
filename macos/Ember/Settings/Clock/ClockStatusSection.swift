import SwiftUI
import AppKit
import EmberKit

struct ClockStatusSection: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(DeviceSettingsModel.self) private var device
    @State private var confirmRestart = false
    @State private var showDiscover = false

    private var health: ClockHealth? { env.live.clockHealth.value }
    private var disabledNotice: LocalizedStringResource? { ClockHealthReadout.disabledNotice(env.live.clockHealth) }
    private var probe: ClockHealth.Device? { health?.device }
    private var celsius: Bool { device.settings.draft.useCelsius ?? true }

    private var serverLostClock: Bool {
        ClockDiscovery.serverLostClock(health: env.live.clockHealth, settingsLoaded: device.isLoaded,
                                       settingsError: device.loadError)
    }

    var body: some View {
        Section {
            if let notice = disabledNotice {
                Label(String(localized: notice), systemImage: "clock.badge.xmark")
                    .foregroundStyle(.secondary)
            } else if serverLostClock {
                LabeledContent {
                    Button("Find Clock from This Mac…") { openDiscover() }
                } label: {
                    Label("The server can't reach the clock", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            LabeledContent("Address") {
                Text(verbatim: device.config?.baseURL.nonEmpty ?? "—")
                    .textSelection(.enabled)
            }
            LabeledContent("Firmware") {
                HStack(spacing: 8) {
                    Text(verbatim: probe?.firmware ?? device.stats?.version ?? "—")
                    if health?.updateAvailable == true, let latest = health?.latestFirmware {
                        Button {
                            if let url = device.config?.webURL { NSWorkspace.shared.open(url) }
                        } label: {
                            Label {
                                Text("Update Available: \(latest)", comment: "Settings › Clock: a newer clock firmware version exists; the placeholder is that version (\"0.9.3\").")
                            } icon: {
                                Image(systemName: "arrow.down.circle.fill")
                            }
                        }
                        .buttonStyle(.link)
                        .help("Opens the clock's web page, which installs firmware updates.")
                    }
                }
            }
            if let battery = probe?.batteryPercent ?? device.stats?.batteryPercent {
                LabeledContent("Battery") {
                    HStack(spacing: 6) {
                        if probe?.lowBattery == true {
                            Label("Low", systemImage: "battery.25percent").foregroundStyle(.orange)
                        }
                        Text(verbatim: Percent.text(battery))
                    }
                }
            }
            if let t = probe?.temperatureC ?? device.stats?.temperature {
                LabeledContent("Temperature") { Text(temperature(t)) }
            }
            if let h = probe?.humidityPercent ?? device.stats?.humidity {
                LabeledContent("Humidity") { Text(Percent.text(h)) }
            }
            if let rssi = probe?.wifiRssiDbm {
                LabeledContent("Wi-Fi") { wifiSignalText(rssi) }
            }
            if let up = probe?.uptimeSec ?? device.stats?.uptimeSeconds {
                LabeledContent("Uptime") { Text(DurationText.uptime(up)) }
            }
            if let p = health?.publish, let delivered = ClockReadout.delivered(ok: p.ok24h, fail: p.fail24h) {
                LabeledContent("Updates delivered") {
                    Text("\(delivered) in 24 h")
                }
                .help("How many of the server's pushes reached the clock in the last 24 hours.")
            }
            LabeledContent("Hardware stats") {
                Button("Show Hardware") { showSettings(.device(clockDeviceID, .hardware(.health))) }
            }
            HStack {
                Button("Discover Clocks…") { openDiscover() }
                    .disabled(disabledNotice != nil)
                Button("Open Web UI") {
                    if let url = device.config?.webURL { NSWorkspace.shared.open(url) }
                }
                .disabled(device.config?.webURL == nil)
                Spacer()
                Button("Restart Clock…", role: .destructive) { confirmRestart = true }
                    .disabled(disabledNotice != nil || !device.isLoaded || env.actions.running.contains(.clock(.reboot)))
            }
        } header: {
            Text("Status")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if disabledNotice != nil {
                    Text("The server was started with the clock turned off (EMBER_CLOCK=off). Turn it back on to manage the clock here.")
                } else {
                    Text("Ember finds the clock on its own. Pick one with Discover Clocks to pin it on the server; this Mac searches too, for when the server can't.")
                }
                if let failure = env.actions.lastError, failure.action == .clock(.reboot) {
                    Label { Text("Couldn't restart the clock: \(Text(failure.error.message))") } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .foregroundStyle(.red)
                }
            }
        }
        .taskWhileVisible { await env.live.track(.clockHealth) }
        .confirmationDialog("Restart the clock?", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("Restart", role: .destructive) { Task { await env.actions.run(.clock(.reboot)) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The clock is unavailable for a few seconds while it restarts.")
        }
        .sheet(isPresented: $showDiscover, onDismiss: { env.clockDiscovery.stop() }) { DiscoverClocksSheet() }
    }

    private func openDiscover() {
        env.clockDiscovery.stop()
        showDiscover = true
    }

    private func temperature(_ celsiusValue: Double) -> String {
        let m = Measurement(value: celsiusValue, unit: UnitTemperature.celsius)
        let shown = celsius ? m : m.converted(to: .fahrenheit)
        return shown.formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                            numberFormatStyle: .number.precision(.fractionLength(1))))
    }

}

struct DiscoverClocksSheet: View {
    @Environment(AppEnvironment.self) private var env
    @Environment(DeviceSettingsModel.self) private var device
    @Environment(\.dismiss) private var dismiss
    @State private var search = 0

    private var local: ClockDiscovery { env.clockDiscovery }
    private var searching: Bool { device.running.contains(.discover) || local.isScanning }
    private var choices: [ClockChoice] {
        ClockChoice.merge(server: device.discovered ?? [], mac: local.clocks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Clocks on Your Network").font(.headline)
            Form {
                ForEach(choices) { c in
                    LabeledContent {
                        if ClockURL.same(c.clock.baseURL, device.config?.baseURL) {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                .accessibilityLabel("In use")
                        } else {
                            Button("Use") {
                                Task {
                                    await device.use(c.clock)
                                    if device.actionErrors[.useClock] == nil { dismiss() }
                                }
                            }
                            .disabled(device.running.contains(.useClock))
                        }
                    } label: {
                        Text(verbatim: c.clock.baseURL)
                        Text("\(c.clock.host) · firmware \(c.clock.version) · \(Text(sourceLabel(c.source)))",
                             comment: "Discovered clock subtitle: host name, firmware version, who found it (e.g. found by this Mac).")
                    }
                }
                if searching {
                    LabeledContent {
                        ProgressView().controlSize(.small)
                    } label: {
                        Text("Searching…").foregroundStyle(.secondary)
                    }
                } else if choices.isEmpty {
                    Text("No clocks found. Check that the clock is on and on the same network.")
                        .foregroundStyle(.secondary)
                }
                accessRow
                if let e = device.actionErrors[.discover] ?? device.actionErrors[.useClock] {
                    Label { Text(e.message) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                        .foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Search Again") { search += 1 }
                    .disabled(searching)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480, height: 360)
        .onExitCommand { dismiss() }
        .task(id: search) {
            async let server: Void = device.discover()
            async let mac: Void = local.scan()
            _ = await (server, mac)
        }
    }

    @ViewBuilder private var accessRow: some View {
        if local.clocks.isEmpty {
            switch local.access {
            case .ok:
                EmptyView()
            case .needsAccess:
                LabeledContent {
                    Button("Review Permissions…") {
                        dismiss()
                        showSettings(.app(.permissions))
                    }
                } label: {
                    Label("This Mac can't search: Local Network access is off",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            case .unavailable:
                Label("This Mac can't search the network", systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func sourceLabel(_ source: ClockChoice.Source) -> LocalizedStringKey {
        switch source {
        case .server: "found by the server"
        case .mac: "found by this Mac"
        case .both: "found by the server and this Mac"
        }
    }
}

extension String {
    var nonEmpty: String? {
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
