import SwiftUI
import EmberKit

struct ClockCard: View {
    let screen: Loadable<[Int]>
    var actions = ClockDisplayActions()

    var body: some View {
        DashboardCard(title: "Live display", systemImage: "clock", height: DashboardCardHeight.mirror) {
            HStack(alignment: .center, spacing: 24) {
                mirror
                controls
                    .fixedSize()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } accessory: {
            if let at = screen.loadedAt, screen.isStale { StaleChip(since: at) }
        }
    }

    private var pixels: [Int] { screen.value ?? Array(repeating: 0, count: 256) }

    private var mirror: some View {
        MatrixScreenView(pixels: pixels)
            .ledBezel(padding: 10, cornerRadius: 10)
            .overlay {
                if screen.value == nil, !screen.isLoading {
                    Label("Clock unreachable", systemImage: "wifi.slash")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Clock display")
            .accessibilityValue(screen.value == nil ? Text("Not available") : Text(verbatim: ""))
    }

    @ViewBuilder
    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            ControlGroup {
                button(.previous, "Previous App", "chevron.backward")
                button(.next, "Next App", "chevron.forward")
                button(.dismiss, "Dismiss Notification", "xmark")
            }
            .controlGroupStyle(.navigation)
            .labelStyle(.iconOnly)
            .fixedSize()
            if let power = actions.displayPower {
                let pending = actions.pendingDisplayPower
                HStack(spacing: 6) {
                    Text("Display").accessibilityHidden(true)
                    Toggle("Display", isOn: Binding(get: { pending ?? power }, set: { actions.clock(.power($0)) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(pending != nil)
                    if pending != nil { ProgressView().controlSize(.mini) }
                }
            }
        }
    }

    private func button(_ action: ClockAction, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        Button(title, systemImage: symbol) { actions.clock(action) }
            .help(title)
            .disabled(screen.value == nil || actions.running.contains(.clock(action)))
    }
}

struct ClockDisplayActions {
    var clock: (ClockAction) -> Void = { _ in }
    var running: Set<EmberAction> = []
    var displayPower: Bool?
    var pendingDisplayPower: Bool?
}

struct ClockActionErrorBanner: View {
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        if let failure = env.actions.lastError, case .clock = failure.action {
            Label { Text(failure.error.message) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.callout)
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.background, in: Capsule())
                .overlay(Capsule().strokeBorder(.separator))
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
