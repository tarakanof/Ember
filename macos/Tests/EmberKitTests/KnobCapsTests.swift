import Testing
import Foundation
@testable import EmberKit

private func knob(fw: String?, caps: KnobCaps? = nil) -> KnobDevice {
    var d = KnobDevice(id: "knob-61fc8c", hwID: "a0b1c261fc8c", name: "Knob", createdAt: Date(timeIntervalSince1970: 0),
                       effectiveCaps: caps)
    if let fw {
        d.lastCheckin = KnobCheckin(seenAt: Date(timeIntervalSince1970: 0), fw: fw, ip: "192.0.2.10", rssi: -58,
                                    heapInternalFree: 0, heapInternalLargest: 0, uptimeS: 0, appliedVersion: 1)
    }
    return d
}

struct KnobCapsTests {
    @Test func knobGatesReadEffectiveCaps() {
        let caps = KnobCaps(pages: ["bot", "weather"], features: ["view_wait"], source: "reported")
        let k = knob(fw: "0.9.41", caps: caps)
        #expect(!k.supports(feature: KnobCaps.statsIntervals), "caps win over a fw that would pass the semver gate")
        #expect(!k.supports(page: KnobCaps.nowPlayingPage))
        #expect(!k.supports(page: "pomodoro"))
        #expect(k.supports(page: "weather"))
        #expect(k.supportedPages == ["bot", "weather"])
        #expect(AppCatalog.apps(.knob, supportedPages: k.supportedPages) == [.bot, .weather])

        let newer = knob(fw: "0.1.0", caps: KnobCaps(pages: ["bot", "nowplaying"], features: [KnobCaps.statsIntervals]))
        #expect(newer.supports(feature: KnobCaps.statsIntervals), "caps win over a fw below the semver gate")
        #expect(newer.supports(page: KnobCaps.nowPlayingPage))
    }

    @Test func knobGatesFallBackToFirmwareWithoutEffectiveCaps() {
        #expect(knob(fw: "0.7.0").supports(feature: KnobCaps.statsIntervals))
        #expect(!knob(fw: "0.6.9").supports(feature: KnobCaps.statsIntervals))
        #expect(!knob(fw: nil).supports(feature: KnobCaps.statsIntervals))
        #expect(!knob(fw: "0.9.41").supports(feature: "np_control"), "an unknown token has no semver fallback")
        #expect(knob(fw: "0.9.0").supports(page: KnobCaps.nowPlayingPage))
        #expect(!knob(fw: "0.8.9").supports(page: KnobCaps.nowPlayingPage))
        #expect(knob(fw: nil).supports(page: "pomodoro"))
        #expect(knob(fw: "0.9.0").supportedPages == ["bot", "pomodoro", "weather", "nowplaying"])
        #expect(knob(fw: "0.8.0").supportedPages == ["bot", "pomodoro", "weather"])
    }

    @Test func knobDeviceDecodesEffectiveCaps() throws {
        let json = #"""
        {"devices":[{"id":"knob-61fc8c","kind":"cinder-knob","hw_id":"a0b1c261fc8c","name":"Knob",
        "created_at":"2026-10-01T00:00:00Z","config_version":3,"rotation_pending":false,"rotated_at":null,
        "last_checkin":null,
        "effective_caps":{"view":[1,1],"pages":["bot","pomodoro"],"features":["stats_intervals"],
        "limits":{"view_bytes":16383,"config_bytes":1024},"source":"reported"}},
        {"id":"knob-000001","kind":"cinder-knob","hw_id":"000000000001","name":"Old server",
        "created_at":"2026-10-01T00:00:00Z","config_version":1,"rotation_pending":false,"rotated_at":null,
        "last_checkin":null}]}
        """#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let list = try d.decode(KnobDeviceList.self, from: Data(json.utf8))
        let caps = try #require(list.devices[0].effectiveCaps)
        #expect(caps == KnobCaps(view: [1, 1], pages: ["bot", "pomodoro"], features: ["stats_intervals"],
                                 limits: .init(viewBytes: 16383, configBytes: 1024), source: "reported"))
        #expect(list.devices[0].supports(feature: KnobCaps.statsIntervals))
        #expect(list.devices[1].effectiveCaps == nil)
    }

    @Test func knobDeviceListSurvivesMalformedEffectiveCaps() throws {
        let json = #"""
        {"devices":[{"id":"knob-61fc8c","kind":"cinder-knob","hw_id":"a0b1c261fc8c","name":"Knob",
        "created_at":"2026-10-01T00:00:00Z","config_version":3,"rotation_pending":false,"rotated_at":null,
        "last_checkin":null,"effective_caps":{"view":"1..2","pages":"bot"}}]}
        """#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let list = try d.decode(KnobDeviceList.self, from: Data(json.utf8))
        #expect(list.devices.count == 1)
        #expect(list.devices[0].effectiveCaps == nil)
        #expect(list.devices[0].supports(page: "bot"), "falls back to the semver gates")
    }

    @Test func knobDeviceDecodesCapsError() throws {
        let json = #"{"view":[1,1],"pages":["bot"],"features":[],"source":"legacy","caps_error":"page \"bot\" listed twice"}"#
        let caps = try JSONDecoder().decode(KnobCaps.self, from: Data(json.utf8))
        #expect(caps.capsError == #"page "bot" listed twice"#)
    }

    @Test func knobFirmwareFallbackSortsPreReleasesBelowTheirRelease() {
        #expect(!KnobDevice.firmware("0.9.0-rc.1", atLeast: [0, 9, 0]), "matches the server's legacy table")
        #expect(KnobDevice.firmware("0.9.0+local", atLeast: [0, 9, 0]), "build metadata is ignored")
        #expect(KnobDevice.firmware("0.9.1-rc.1", atLeast: [0, 9, 0]))
        #expect(!knob(fw: "0.9.0-rc.1").supports(page: KnobCaps.nowPlayingPage))
    }
}

private func degrees(_ c: [KnobRotationChoice]) -> [Int] { c.map(\.degrees) }

extension KnobCapsTests {
    @Test func knobRotationChoicesFollowCaps() {
        let both = knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [180, 0]))
        #expect(both.supportedRotations == [0, 180])
        #expect(both.rotationChoices(current: 0) == [.init(degrees: 0, supported: true), .init(degrees: 180, supported: true)])
        #expect(both.rotationChoices(current: nil).isEmpty, "a server that sends no rotation hides the picker")

        let all = knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [0, 90, 180, 270]))
        #expect(degrees(all.rotationChoices(current: 0)) == [0, 90, 180, 270])
        #expect(all.rotationChoices(current: 0).allSatisfy { $0.supported })

        #expect(knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"])).rotationChoices(current: 0).isEmpty)
        #expect(knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [0])).rotationChoices(current: 0).isEmpty)
        #expect(knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [])).rotationChoices(current: 0).isEmpty)
        #expect(knob(fw: "0.9.41").rotationChoices(current: 0).isEmpty, "no effective_caps means [0]")
        #expect(knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [45, 0])).supportedRotations == [0])
    }

    @Test func knobRotationPickerMarksAStoredValueTheCapsDropped() {
        let narrow = knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [0, 90]))
        #expect(narrow.rotationChoices(current: 180) == [.init(degrees: 0, supported: true), .init(degrees: 90, supported: true),
                                                         .init(degrees: 180, supported: false)])
        #expect(narrow.rotationChoices(current: 90).allSatisfy { $0.supported }, "an unsupported angle is not a normal choice")

        let zeroOnly = knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], rotations: [0]))
        #expect(zeroOnly.rotationChoices(current: 180) == [.init(degrees: 0, supported: true), .init(degrees: 180, supported: false)],
                "a stored 180 stays resettable after the caps fall back to [0]")
        #expect(knob(fw: "0.9.41").rotationChoices(current: 270) == [.init(degrees: 0, supported: true), .init(degrees: 270, supported: false)],
                "a legacy knob with a stored rotation can be set back to 0")
    }

    @Test func knobCapsDecodeRotations() throws {
        let with = try JSONDecoder().decode(KnobCaps.self, from: Data(#"{"view":[1,1],"pages":["bot"],"features":[],"rotations":[0,180],"source":"reported"}"#.utf8))
        #expect(with.rotations == [0, 180])
        let without = try JSONDecoder().decode(KnobCaps.self, from: Data(#"{"view":[1,1],"pages":["bot"],"features":[],"source":"legacy"}"#.utf8))
        #expect(without.rotations == nil)
    }

    @Test func knobWeatherMomentsRowsNeedTheWxMomentsToken() {
        let with = knob(fw: "0.9.65", caps: KnobCaps(pages: ["bot"], features: [KnobCaps.wxMoments], source: "reported"))
        #expect(KnobCaps.wxMoments == "wx_moments")
        #expect(with.supports(feature: KnobCaps.wxMoments))
        let without = knob(fw: "0.9.64", caps: KnobCaps(pages: ["bot"], features: ["view_wait", "wx_faces"], source: "reported"))
        #expect(!without.supports(feature: KnobCaps.wxMoments), "0.9.61-0.9.64 apply moments but don't report the token")
        #expect(!knob(fw: "0.9.65").supports(feature: KnobCaps.wxMoments), "no semver fallback for a server without effective_caps")
    }

    @Test func knobSwipePagesGateIsFirmware0915() {
        #expect(knob(fw: "0.9.15").supportsSwipePages)
        #expect(knob(fw: "0.9.92").supportsSwipePages)
        #expect(knob(fw: "0.10.0").supportsSwipePages)
        #expect(!knob(fw: "0.9.14").supportsSwipePages)
        #expect(!knob(fw: "0.9.15-rc.1").supportsSwipePages)
        #expect(!knob(fw: nil).supportsSwipePages)
        #expect(knob(fw: "0.9.41", caps: KnobCaps(pages: ["bot"], features: [])).supportsSwipePages,
                "caps list no swipe token, so the firmware version decides")
    }

    @Test func knobSwipeToggleNeedsFirmwareAndTheServerKey() throws {
        let base = #""brightness":{"follow_ember":true,"level":153,"floor":10,"startup":153},"pages":[{"id":"bot","on":true}],"home":"bot","poll_ms":2000,"bot":{"sleepy_after_s":300,"demo_hold_s":20}"#
        let decode = { (extra: String) in try JSONDecoder().decode(KnobSettings.self, from: Data(("{" + base + extra + "}").utf8)) }
        let oldServer = try decode("")
        let on = try decode(#","swipe_pages":true"#)
        let off = try decode(#","swipe_pages":false"#)
        let newFW = knob(fw: "0.9.15"), oldFW = knob(fw: "0.9.14")

        #expect(!oldServer.showsSwipeToggle(for: newFW), "a server without the key would 400 the PUT")
        #expect(!oldServer.showsSwipeFooter(for: newFW))
        #expect(on.showsSwipeToggle(for: newFW))
        #expect(on.showsSwipeFooter(for: newFW))
        #expect(off.showsSwipeToggle(for: newFW))
        #expect(!off.showsSwipeFooter(for: newFW))
        #expect(!on.showsSwipeToggle(for: oldFW))
        #expect(!on.showsSwipeFooter(for: oldFW))
        #expect(!on.showsSwipeToggle(for: nil))
    }

    @Test func knobPrintRowsNeedThePrintPageAndTheMomentsToken() throws {
        let base = #""brightness":{"follow_ember":true,"level":153,"floor":10,"startup":153},"pages":[{"id":"bot","on":true},{"id":"print","on":false}],"home":"bot","poll_ms":2000,"bot":{"sleepy_after_s":300,"demo_hold_s":20}"#
        let s = try JSONDecoder().decode(KnobSettings.self, from: Data(("{" + base + "}").utf8))
        #expect(KnobCaps.printPage == "print" && KnobCaps.printMoments == "print_moments")
        let printing = knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot", "print"], features: [KnobCaps.printMoments], source: "reported"))
        #expect(s.pagesShown(on: printing).map(\.id) == ["bot", "print"])
        #expect(printing.supports(feature: KnobCaps.printMoments))
        let older = knob(fw: "0.10.0", caps: KnobCaps(pages: ["bot"], features: [], source: "reported"))
        #expect(s.pagesShown(on: older).map(\.id) == ["bot"], "the server appends print to every stored config")
        #expect(!older.supports(feature: KnobCaps.printMoments))
        #expect(s.pagesShown(on: knob(fw: "9.9.9")).map(\.id) == ["bot"], "no semver fallback for the print page")
        #expect(s.pagesShown(on: nil).map(\.id) == ["bot"])
    }
}
