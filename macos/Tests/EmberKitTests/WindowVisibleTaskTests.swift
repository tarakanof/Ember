import Testing
import Foundation
@testable import EmberKit

#if canImport(AppKit)
import SwiftUI
import AppKit

@MainActor @Observable private final class Box {
    var visible = true
    var id = 0
    var enabled = true
    var worked = 0
    var followed = 0
}

private struct Stub: View {
    let box: Box
    let clock: ManualClock
    let startsAfterWait: Bool

    var body: some View {
        Text(verbatim: "\(box.visible) \(box.id)")
            .repeatsWhileVisible(every: .seconds(5), id: box.id, when: box.enabled, startsAfterWait: startsAfterWait,
                                 sleep: { try await clock.sleep($0) }) { box.worked += 1 }
            .task {
                while !Task.isCancelled {
                    do { try await clock.sleep(.seconds(1)) } catch { return }
                    box.followed += 1
                }
            }
            .environment(\.windowVisible, box.visible)
    }
}

@MainActor private struct Hosted {
    let box = Box()
    let clock = ManualClock()
    let host: NSHostingView<Stub>
    let window: NSWindow

    init(startsAfterWait: Bool = false) {
        host = NSHostingView(rootView: Stub(box: box, clock: clock, startsAfterWait: startsAfterWait))
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
        window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.contentView = host
    }

    func settle() async {
        host.layoutSubtreeIfNeeded()
        for _ in 0..<5 {
            await clock.settle()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    func advance(_ seconds: Int) async {
        await settle()
        await clock.advance(by: .seconds(seconds))
        await settle()
    }

    func set(visible: Bool) async {
        box.visible = visible
        await settle()
    }
}

struct WindowVisibleTaskTests {
    @MainActor @Test func hiddenWindowStopsTheWorkWhileAnUngatedTaskGoesOn() async {
        let h = Hosted()
        await h.settle()
        #expect(h.box.worked == 1)
        await h.advance(5)
        #expect(h.box.worked == 2)
        await h.set(visible: false)
        let followed = h.box.followed
        await h.advance(60)
        #expect(h.box.worked == 2)
        #expect(h.box.followed == followed + 60)
    }

    @MainActor @Test(arguments: [false, true]) func shownAgainWorksAtOnce(startsAfterWait: Bool) async {
        let h = Hosted(startsAfterWait: startsAfterWait)
        await h.settle()
        await h.advance(5)
        let before = h.box.worked
        await h.set(visible: false)
        await h.set(visible: true)
        #expect(h.box.worked == before + 1)
        await h.advance(5)
        #expect(h.box.worked == before + 2)
    }

    @MainActor @Test func workThatStartsAfterAWaitDoesSoOnAppearAndOnANewID() async {
        let h = Hosted(startsAfterWait: true)
        await h.settle()
        #expect(h.box.worked == 0)
        await h.advance(5)
        #expect(h.box.worked == 1)
        h.box.id = 1
        await h.settle()
        #expect(h.box.worked == 1)
    }

    @MainActor @Test func disabledWorkStaysIdleUntilEnabled() async {
        let h = Hosted()
        h.box.enabled = false
        await h.advance(30)
        #expect(h.box.worked == 0)
        h.box.enabled = true
        await h.settle()
        #expect(h.box.worked == 1)
    }

    @Test func timelineTicksOnlyWhileTheWindowShows() {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        func first(_ visible: Bool) -> [TimeInterval] {
            let entries = WindowPeriodicSchedule(interval: 5, windowVisible: visible).entries(from: start, mode: .normal)
            return entries.prefix(3).map { $0.timeIntervalSince(start) }
        }
        #expect(first(true) == [0, 5, 10])
        #expect(first(false) == [0])
    }

    @Test func botPreviewAnimatesOnlyWhileTheWindowShows() {
        #expect(KnobBotLive.ticks(animated: true, onScreen: true, windowVisible: true))
        #expect(!KnobBotLive.ticks(animated: true, onScreen: true, windowVisible: false))
        #expect(!KnobBotLive.ticks(animated: true, onScreen: false, windowVisible: true))
        #expect(!KnobBotLive.ticks(animated: false, onScreen: true, windowVisible: true))
    }
}
#endif
