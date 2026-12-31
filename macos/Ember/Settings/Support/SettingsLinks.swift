import SwiftUI
import EmberKit

struct SourceLinkSection: View {
    let source: SourceID
    var isOff = false

    var body: some View {
        Section {
            LabeledContent {
                Button("Source Settings…") { showSettings(.source(source)) }
            } label: {
                Label { Text(source.title) } icon: { SymbolImage(source.systemImage) }
            }
        } header: {
            Text("Source")
        } footer: {
            if isOff {
                Label("This source is off, so this app shows nothing. Turn it on in the source's settings.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                Text("What's shown comes from the source, set once for every device. This page sets only how this device shows it.")
            }
        }
    }
}

struct ShownOnSection: View {
    @Environment(\.settingsTree) private var tree
    let source: SourceID

    var body: some View {
        let apps = tree.apps(showing: source)
        if !apps.isEmpty {
            Section {
                ForEach(apps, id: \.route) { app in
                    LabeledContent {
                        Button("Edit…") { showSettings(app.route) }
                            .accessibilityLabel(Text("Edit \(String(localized: tree.title(for: app.route))) on \(app.device.name)",
                                                     comment: "VoiceOver label of a Shown On link: the app (\"Weather\"), then the device's name (\"Clock\")."))
                    } label: {
                        Label {
                            Text(verbatim: app.device.name)
                            Text(tree.title(for: app.route))
                        } icon: {
                            Image(systemName: app.device.kind.systemImage)
                        }
                    }
                }
            } header: {
                Text("Shown On")
            } footer: {
                Text("Each device has its own look for this source.")
            }
        }
    }
}

private extension View {
    func deviceNavigationBar() -> some View {
        padding(4)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.separator.opacity(0.5)))
            .buttonStyle(.plain)
    }

    func deviceNavigationItem(selected: Bool, compact: Bool = false) -> some View {
        font(compact ? .caption.weight(.medium) : .body.weight(.medium))
            .fixedSize()
            .padding(.horizontal, compact ? 5 : 12)
            .frame(height: 28)
            .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: Capsule())
            .contentShape(Capsule())
    }
}

struct DeviceToolbar: View {
    let node: SettingsTree.Device
    let route: SettingsRoute
    let compact: Bool
    @State private var lastApp: SettingsRoute?
    @State private var lastSetting: SettingsRoute?

    var body: some View {
        HStack(spacing: 2) {
            item("Status", "info.circle", node.route)
            if let target = node.appsRoute {
                item(node.device.kind.appsTitle, node.device.kind.appsSystemImage, target)
            }
            if let target = destination(node.apps, previous: lastApp) {
                item("Apps", "square.grid.2x2", target)
            }
            if let target = destination(node.hardware, previous: lastSetting) {
                item("Device settings", "slider.horizontal.3", target)
            }
        }
        .fixedSize()
        .deviceNavigationBar()
        .onChange(of: route, initial: true) { _, current in
            if node.apps.contains(current) { lastApp = current }
            if node.hardware.contains(current) { lastSetting = current }
        }
    }

    private func destination(_ pages: [SettingsRoute], previous: SettingsRoute?) -> SettingsRoute? {
        if pages.contains(route) { return route }
        if let previous, pages.contains(previous) { return previous }
        return pages.first
    }

    private func item(_ title: LocalizedStringResource, _ symbol: String, _ target: SettingsRoute) -> some View {
        Button { showSettings(target) } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).frame(width: 16, height: 16)
                if !compact { Text(title) }
            }
            .deviceNavigationItem(selected: route == target)
        }
        .help(Text(title))
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(route == target ? .isSelected : [])
    }
}

private enum PageStripFit {
    case regular, compact, scrolling

    init(titles: [String], width: CGFloat) {
        let room = width - 36
        if Self.length(titles, compact: false) <= room {
            self = .regular
        } else if Self.length(titles, compact: true) <= room {
            self = .compact
        } else {
            self = .scrolling
        }
    }

    private static func length(_ titles: [String], compact: Bool) -> CGFloat {
        let size = NSFont.preferredFont(forTextStyle: compact ? .caption1 : .body).pointSize
        let font = NSFont.systemFont(ofSize: size, weight: .medium)
        let extra: CGFloat = 16 + (compact ? 3 + 10 : 5 + 24)
        return titles.reduce(CGFloat(titles.count - 1) * 2) { total, title in
            total + (title as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + extra
        }
    }
}

struct DevicePageStrip: View {
    @Environment(\.settingsTree) private var tree
    let node: SettingsTree.Device
    let route: SettingsRoute
    let width: CGFloat

    var body: some View {
        let pages = node.pages(for: route)
        if !pages.isEmpty {
            let titles = pages.map { String(localized: tree.title(for: $0)) }
            Group {
                switch PageStripFit(titles: titles, width: width) {
                case .regular: choices(pages, compact: false)
                case .compact: choices(pages, compact: true)
                case .scrolling:
                    ScrollView(.horizontal) {
                        choices(pages, compact: true)
                    }
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: .constant(route), anchor: .center)
                }
            }
            .deviceNavigationBar()
            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
    }

    private func choices(_ pages: [SettingsRoute], compact: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(pages, id: \.self) { target in
                let selected = route == target
                let title = tree.title(for: target)
                Button { showSettings(target) } label: {
                    HStack(spacing: compact ? 3 : 5) {
                        SymbolImage(tree.systemImage(for: target))
                            .frame(width: 16, height: 16)
                        Text(title)
                    }
                    .deviceNavigationItem(selected: selected, compact: compact)
                }
                .help(Text(title))
                .accessibilityLabel(Text(title))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .id(target)
            }
        }
        .scrollTargetLayout()
        .fixedSize()
    }
}
