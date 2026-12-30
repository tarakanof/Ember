import Testing
import Observation
@testable import EmberKit

@MainActor @Observable private final class Source {
    var count = 0
    var name: String?
}

@MainActor private final class Changes {
    private(set) var seen = false

    func track(_ read: () -> Void) {
        withObservationTracking(read) { MainActor.assumeIsolated { self.seen = true } }
    }
}

@MainActor struct HeldWhileHiddenTests {
    private let source = Source()
    private let held = HeldWhileHidden()
    private let changes = Changes()

    private func count(visible: Bool) -> Int {
        held.value("count", visible: visible) { source.count }
    }

    @Test func hiddenReadKeepsTheShownValueAndDoesNotObserve() {
        _ = count(visible: true)
        var read = -1
        changes.track { read = count(visible: false) }
        source.count = 5
        #expect(read == 0)
        #expect(!changes.seen)
        #expect(count(visible: false) == 0)
    }

    @Test func shownAgainReadsTheCurrentValueAndObserves() {
        _ = count(visible: true)
        source.count = 5
        var read = -1
        changes.track { read = count(visible: true) }
        #expect(read == 5)
        source.count = 6
        #expect(changes.seen)
    }

    @Test func hiddenReadWithNothingHeldReadsTheSource() {
        source.name = "a"
        #expect(held.value("name", visible: false) { source.name } == "a")
    }

    @Test func aHeldNilStaysNil() {
        _ = held.value("name", visible: true) { source.name }
        source.name = "a"
        #expect(held.value("name", visible: false) { source.name } == nil)
    }
}

#if canImport(AppKit)
import SwiftUI
import AppKit

@MainActor @Observable private final class Screen {
    var visible = true
}

@MainActor private final class Drawn {
    var renders = 0
    var value = -1
    var date = Date.distantPast
}

private struct Card: View {
    let screen: Screen
    let source: Source
    let held: HeldWhileHidden
    let drawn: Drawn

    var body: some View {
        let visible = screen.visible
        TimelineView(WindowPeriodicSchedule(interval: 60, windowVisible: visible)) { context in
            let value = held.value("count", visible: visible) { source.count }
            let _ = {
                drawn.renders += 1
                drawn.value = value
                drawn.date = context.date
            }()
            Text(verbatim: "\(value) \(context.date)")
        }
    }
}

extension HeldWhileHiddenTests {
    @Test func hiddenViewStaysAsShownAndIsCurrentOnceShownAgain() async {
        let screen = Screen()
        let drawn = Drawn()
        let host = NSHostingView(rootView: Card(screen: screen, source: source, held: held, drawn: drawn))
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 40)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = host
        func settle() async {
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        await settle()
        screen.visible = false
        await settle()
        source.count = 5
        await settle()
        let settled = drawn.renders
        source.count = 6
        await settle()
        source.count = 7
        await settle()
        #expect(drawn.renders == settled)
        #expect(drawn.value == 0)
        let shownAt = Date()
        screen.visible = true
        await settle()
        #expect(drawn.value == 7)
        #expect(drawn.date >= shownAt)
    }
}
#endif
