import AppKit
import SwiftUI
import Testing
@testable import EmberKit

@MainActor
private final class PaneLog {
    var built: [String] = []
    var events: [String] = []
}

private struct LoggedPane: View {
    let key: String
    let log: PaneLog
    @State private var visits = 0

    init(key: String, log: PaneLog) {
        self.key = key
        self.log = log
        log.built.append(key)
    }

    var body: some View {
        Text(verbatim: key)
            .onAppear { visits += 1; log.events.append("\(key) appears \(visits)") }
            .onDisappear { log.events.append("\(key) leaves") }
            .task {
                log.events.append("\(key) loads")
                try? await Task.sleep(for: .seconds(3600))
                log.events.append("\(key) stops")
            }
    }
}

@MainActor
private final class DeckWindow {
    let deck: PaneDeck<String>
    let log = PaneLog()
    private let window: NSWindow
    private let host: NSHostingView<PaneDeckView<String, LoggedPane>>

    init(limit: Int, first: String) {
        deck = PaneDeck(limit: limit)
        host = NSHostingView(rootView: Self.view(deck, first, log))
        window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 300, height: 200),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
    }

    private static func view(_ deck: PaneDeck<String>, _ key: String, _ log: PaneLog) -> PaneDeckView<String, LoggedPane> {
        PaneDeckView(deck, showing: key) { LoggedPane(key: $0, log: log) }
    }

    func show(_ key: String) { host.rootView = Self.view(deck, key, log) }

    func waits(for event: String) async -> Bool {
        for _ in 0..<400 {
            if log.events.contains(event) { return true }
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func closeDeck() { deck.close() }

    func reopenDeck() { deck.reopen() }

    func close() { window.orderOut(nil) }
}

private final class SizeLog: NSView {
    var sizes: [NSSize] = []
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        sizes.append(size)
    }
}

@MainActor
@Suite(.serialized)
struct PaneDeckTests {
    @Test func comingBackToAPaneDoesNotRebuildIt() async {
        let w = DeckWindow(limit: 4, first: "a")
        defer { w.close() }
        #expect(await w.waits(for: "a loads"))
        w.show("b")
        #expect(await w.waits(for: "b loads"))
        w.show("a")
        #expect(await w.waits(for: "a appears 2"))
        #expect(w.log.built == ["a", "b"])
    }

    @Test func leavingAPaneStopsItsWork() async {
        let w = DeckWindow(limit: 4, first: "a")
        defer { w.close() }
        #expect(await w.waits(for: "a loads"))
        w.show("b")
        #expect(await w.waits(for: "a leaves"))
        #expect(await w.waits(for: "a stops"))
    }

    @Test func closingTheWindowMakesTheShownPaneLeave() async {
        let w = DeckWindow(limit: 4, first: "a")
        defer { w.close() }
        #expect(await w.waits(for: "a loads"))
        w.show("b")
        #expect(await w.waits(for: "b loads"))
        w.closeDeck()
        #expect(await w.waits(for: "b leaves"))
        #expect(await w.waits(for: "b stops"))
        #expect(w.deck.keys == ["b"])
        w.reopenDeck()
        #expect(await w.waits(for: "b appears 2"))
        #expect(w.log.built == ["a", "b"])
    }

    @Test func aKnobThatGetsItsRealIDKeepsItsPane() {
        let page = DevicePage.hardware(.status)
        #expect(SettingsRoute.device("knob-000002", page).paneKey == SettingsRoute.device("knob", page).paneKey)
        #expect(SettingsRoute.device("clock-000001", page).paneKey != SettingsRoute.device("knob", page).paneKey)
        #expect(SettingsRoute.device("knob", .apps).paneKey != SettingsRoute.device("knob", page).paneKey)
        #expect(SettingsRoute.app(.general).paneKey == .app(.general))
    }

    @Test func theLeastRecentPaneIsDropped() async {
        let w = DeckWindow(limit: 2, first: "a")
        defer { w.close() }
        #expect(await w.waits(for: "a loads"))
        w.show("b")
        #expect(await w.waits(for: "b loads"))
        w.show("a")
        #expect(await w.waits(for: "a appears 2"))
        w.show("c")
        #expect(await w.waits(for: "c loads"))
        #expect(w.deck.keys == ["a", "c"])
    }

    @Test func aPaneNeverSeesAnEmptyContainer() {
        let container = PaneContainer()
        let pane = SizeLog()
        container.show(pane)
        #expect(pane.superview == nil)
        container.setFrameSize(NSSize(width: 300, height: 200))
        #expect(pane.superview === container)
        #expect(pane.sizes == [NSSize(width: 300, height: 200)])
        container.setFrameSize(NSSize(width: 400, height: 200))
        #expect(pane.frame.size == NSSize(width: 400, height: 200))
    }

    @Test func trimmingKeepsTheShownPane() {
        let deck = PaneDeck<String>(limit: 4)
        for key in ["a", "b", "c"] { _ = deck.pane(key) { NSView() } }
        deck.trim(to: 1)
        #expect(deck.keys == ["c"])
        deck.trim(to: 0)
        #expect(deck.keys == ["c"])
    }
}
