import AppKit
import SwiftUI

@MainActor
public final class PaneDeck<Key: Hashable> {
    public let limit: Int
    public var keys: [Key] { recent }
    private var panes: [Key: NSView] = [:]
    private var recent: [Key] = []
    weak var container: PaneContainer?

    public init(limit: Int) { self.limit = max(1, limit) }

    func pane(_ key: Key, make: () -> NSView) -> NSView {
        recent.removeAll { $0 == key }
        recent.append(key)
        let pane = panes[key] ?? make()
        panes[key] = pane
        trim(to: limit)
        return pane
    }

    public func close() {
        trim(to: 1)
        container?.isOpen = false
    }

    public func reopen() { container?.isOpen = true }

    public func trim(to count: Int) {
        while recent.count > max(1, count) {
            panes.removeValue(forKey: recent.removeFirst())
        }
    }
}

public final class PaneContainer: NSView {
    private var shown: NSView?
    var isOpen = true {
        didSet {
            if isOpen { install() } else { subviews.forEach { $0.removeFromSuperview() } }
        }
    }

    func show(_ pane: NSView) {
        guard shown !== pane || pane.superview !== self else { return }
        shown = pane
        subviews.forEach { $0.removeFromSuperview() }
        install()
    }

    public override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        install()
    }

    private func install() {
        guard isOpen, let shown, !bounds.isEmpty else { return }
        if shown.frame != bounds { shown.frame = bounds }
        if shown.superview !== self { addSubview(shown) }
    }
}

public struct PaneDeckView<Key: Hashable, Pane: View>: NSViewRepresentable {
    private let deck: PaneDeck<Key>
    private let key: Key
    private let pane: (Key) -> Pane

    public init(_ deck: PaneDeck<Key>, showing key: Key, @ViewBuilder pane: @escaping (Key) -> Pane) {
        self.deck = deck
        self.key = key
        self.pane = pane
    }

    public func makeNSView(context: Context) -> PaneContainer { PaneContainer() }

    public func updateNSView(_ container: PaneContainer, context: Context) {
        deck.container = container
        container.show(deck.pane(key) {
            let host = NSHostingView(rootView: pane(key))
            host.sizingOptions = []
            return host
        })
    }

    public func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaneContainer, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

extension SettingsRoute {
    public var paneKey: SettingsRoute {
        guard case .device(let id, let page) = self, let kind = DeviceKind(deviceID: id) else { return self }
        return .device(kind.placeholderID, page)
    }
}
