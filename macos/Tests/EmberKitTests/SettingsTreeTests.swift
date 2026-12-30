import Testing
import Foundation
@testable import EmberKit

private let clock = SettingsDevice(id: "clock", kind: .clock, name: "Clock", state: .ready)
private let knob = SettingsDevice(id: "knob-61fc8c", kind: .knob, name: "Desk knob", state: .ready)
private let noKnob = SettingsDevice(id: "knob", kind: .knob, name: "Knob", state: .notSetUp)
private let loadingKnob = SettingsDevice(id: "knob", kind: .knob, name: "Knob", state: .loading)
private let unreachableKnob = SettingsDevice(id: "knob", kind: .knob, name: "Knob", state: .unavailable)

struct SettingsTreeTests {
    @Test func knobPreviewRequiresARenderableFace() {
        for page in ["bot", "weather", "pomodoro", "nowplaying", "print"] {
            #expect(AppCatalog.hasKnobPreview(page))
        }
        for page in ["day", "controls", "room", "unknown"] {
            #expect(!AppCatalog.hasKnobPreview(page))
        }
    }

    @Test func storageKeyIsTheOldPaneKey() {
        #expect(SettingsRoute.storageKey == "settings.pane")
        #expect(SettingsRoute.expandedKey == "settings.expanded")
    }

    @Test(arguments: [
        (SettingsRoute.app(.general), "app/general"),
        (.source(.weather), "source/weather"),
        (.source(.dayClock), "source/day-clock"),
        (.device("clock", .hardware(.timeDate)), "device/clock/hardware/time-date"),
        (.device("knob-61fc8c", .hardware(.display)), "device/knob-61fc8c/hardware/display"),
        (.device("clock", .hardware(.health)), "device/clock/hardware/health"),
        (.device("knob-61fc8c", .hardware(.health)), "device/knob-61fc8c/hardware/health"),
        (.device("clock", .apps), "device/clock/apps"),
        (.device("clock", .app(.weather)), "device/clock/app/weather"),
        (.device("knob-61fc8c", .app(.day)), "device/knob-61fc8c/app/day"),
        (.device("clock", .app(.print)), "device/clock/app/print"),
        (.device("knob-61fc8c", .app(.print)), "device/knob-61fc8c/app/print"),
    ])
    func routeRoundTripsThroughItsPath(route: SettingsRoute, path: String) {
        #expect(route.stored == path)
        #expect(SettingsRoute(stored: path) == route)
    }

    @Test(arguments: [
        ("general", SettingsRoute.app(.general)),
        ("app", .app(.general)),
        ("connection", .app(.connection)),
        ("permissions", .app(.permissions)),
        ("sounds", .app(.sounds)),
        ("clock", .device("clock", .hardware(.status))),
        ("device", .device("clock", .hardware(.status))),
        ("knob", .device("knob", .hardware(.status))),
        ("agents", .source(.agents)),
        ("display", .source(.agents)),
        ("focus", .source(.focus)),
        ("pomodoro", .source(.focus)),
        ("weather", .source(.weather)),
        ("calendar", .source(.calendar)),
        ("meetings", .source(.calendar)),
        ("reminders", .source(.calendar)),
        ("app/day-clock", .source(.dayClock)),
    ])
    func legacyPaneNameMapsToRoute(name: String, want: SettingsRoute) {
        #expect(SettingsRoute(stored: name) == want)
    }

    @Test(arguments: ["nonsense", "", "app/nope", "device//apps", "device/clock/hardware", "device/clock/app/x", "source/weather/x"])
    func unknownStoredValueFallsBackToConnection(name: String) {
        #expect(SettingsRoute(stored: name) == .app(.connection))
    }

    @Test func missingStoredValueFallsBackToConnection() {
        #expect(SettingsRoute(stored: nil) == .app(.connection))
    }

    @Test func deviceKindFromID() {
        #expect(DeviceKind(deviceID: "clock") == .clock)
        #expect(DeviceKind(deviceID: "clock-a1b2c3") == .clock)
        #expect(DeviceKind(deviceID: "knob-61fc8c") == .knob)
        #expect(DeviceKind(deviceID: "knobby") == nil)
    }

    @Test func knobShowsOnlyAppsItsFirmwareSupports() {
        #expect(AppCatalog.apps(.knob, supportedPages: ["bot", "weather", "nowplaying"]) == [.bot, .weather, .nowplaying])
        #expect(AppCatalog.knobPage(.nowplaying) == "nowplaying" && AppCatalog.source(of: .nowplaying) == .music)
    }

    @Test func knobWithTheDayPageShowsTheDayClockApp() {
        let pages = ["bot", "day", "weather", "nowplaying", "pomodoro"]
        #expect(AppCatalog.apps(.knob, supportedPages: pages) == [.bot, .day, .focus, .weather, .nowplaying])
        #expect(AppCatalog.knobPage(.day) == "day" && AppCatalog.source(of: .day) == .dayClock)
        #expect(!AppCatalog.apps(.knob).contains(.day))
        #expect(!AppCatalog.apps(.clock).contains(.day))
    }

    @Test func knobControlsAppAppearsOnlyWithTheCap() {
        #expect(!AppCatalog.apps(.knob).contains(.controls))
        #expect(!AppCatalog.apps(.knob, supportedPages: ["bot", "weather", "nowplaying"]).contains(.controls))
        #expect(AppCatalog.apps(.knob, supportedPages: ["bot", "controls"]) == [.bot, .controls])
        #expect(AppCatalog.knobPage(.controls) == "controls" && AppCatalog.source(of: .controls) == nil)
    }

    @Test func knobPrintAppAppearsOnlyWhenTheKnobReportsThePage() {
        #expect(!AppCatalog.apps(.knob).contains(.print))
        #expect(!AppCatalog.apps(.knob, supportedPages: ["bot", "weather"]).contains(.print))
        #expect(AppCatalog.apps(.knob, supportedPages: ["bot", "print"]) == [.bot, .print])
        #expect(AppCatalog.knobPage(.print) == "print" && AppCatalog.source(of: .print) == .printer)
    }

    @Test func thePrinterAppIsShownOnThePrinterSourceOfBothDevices() {
        var k = knob
        k.supportedPages = ["bot", "print"]
        let shown = SettingsTree(devices: [clock, k]).apps(showing: .printer)
        #expect(shown.map(\.route) == [.device(clock.id, .app(.print)), .device(k.id, .app(.print))])
    }

    @Test func everyAppHasASource() {
        for app in AppID.allCases where app != .controls { #expect(AppCatalog.source(of: app) != nil) }
    }

    @Test func theKnobsDayAppIsShownOnTheDayClockSource() {
        var k = knob
        k.supportedPages = ["bot", "day", "weather"]
        let shown = SettingsTree(devices: [clock, k]).apps(showing: .dayClock)
        #expect(shown.map(\.route) == [.device(k.id, .app(.day))])
    }

    @Test func treeGroupsAppSourcesAndDevices() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.app == [.app(.general), .app(.connection), .app(.permissions), .app(.sounds)])
        #expect(tree.sources == [.source(.agents), .source(.dayClock), .source(.focus), .source(.weather), .source(.calendar), .source(.music), .source(.printer)])
        #expect(tree.devices.map(\.id) == ["clock", "knob-61fc8c"])
        let c = tree.devices[0]
        #expect(c.route == .device("clock", .hardware(.status)))
        #expect(c.hardware == [.health, .display, .timeDate, .buttons, .sensors, .sounds].map { .device("clock", .hardware($0)) })
        #expect(c.appsRoute == .device("clock", .apps))
        #expect(c.apps == [.agents, .focus, .weather, .calendar, .print].map { .device("clock", .app($0)) })
        let k = tree.devices[1]
        #expect(k.hardware == [.health, .display, .behavior].map { .device("knob-61fc8c", .hardware($0)) })
        #expect(k.apps == [.bot, .focus, .weather].map { .device("knob-61fc8c", .app($0)) })
    }

    @Test func knobNotSetUpHasNoChildren() {
        let node = SettingsTree(devices: [clock, noKnob]).devices[1]
        #expect(node.hardware.isEmpty)
        #expect(node.apps.isEmpty)
        #expect(node.appsRoute == nil)
    }

    @Test func resolveKeepsAValidRoute() {
        let tree = SettingsTree(devices: [clock, knob])
        for route in tree.app + tree.sources + tree.devices.flatMap({ [$0.route] + $0.hardware + $0.apps }) {
            #expect(tree.resolve(route) == route)
        }
        #expect(tree.resolve(.device("clock", .apps)) == .device("clock", .apps))
    }

    @Test func legacyKnobRouteFindsTheRegisteredKnob() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.resolve(SettingsRoute(stored: "knob")) == .device("knob-61fc8c", .hardware(.status)))
    }

    @Test func hardwarePageIsRevealedUnderItsDevice() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.resolve(.device("knob", .hardware(.health))) == .device("knob-61fc8c", .hardware(.health)))
        #expect(tree.expansionIDs(revealing: .device("knob-61fc8c", .hardware(.health))) == ["knob-61fc8c"])
    }

    @Test func goneDeviceResolvesToFirstOfItsKind() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.resolve(.device("knob-000000", .app(.weather))) == .device("knob-61fc8c", .app(.weather)))
    }

    @Test func unknownDeviceKindResolvesToFallback() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.resolve(.device("lamp-1", .apps)) == .app(.connection))
    }

    @Test func unsupportedAppResolvesToTheDevicesApps() {
        var k = knob
        k.supportedPages = ["bot"]
        let tree = SettingsTree(devices: [clock, k])
        #expect(tree.resolve(.device(k.id, .app(.weather))) == .device(k.id, .apps))
        #expect(tree.resolve(.device("clock", .app(.bot))) == .device("clock", .apps))
    }

    @Test func pageTheKindLacksResolvesToStatus() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.resolve(.device(knob.id, .hardware(.sensors))) == .device(knob.id, .hardware(.status)))
        #expect(tree.resolve(.device("clock", .hardware(.behavior))) == .device("clock", .hardware(.status)))
    }

    @Test func routeUnderNotSetUpKnobResolvesToItsSetupNode() {
        let tree = SettingsTree(devices: [clock, noKnob])
        #expect(tree.resolve(.device("knob-61fc8c", .app(.bot))) == .device("knob", .hardware(.status)))
    }

    @Test func routeUnderLoadingDeviceIsHeld() {
        let tree = SettingsTree(devices: [clock, loadingKnob])
        let stored = SettingsRoute.device("knob-61fc8c", .app(.weather))
        #expect(tree.resolve(stored) == stored)
    }

    @Test func routeUnderUnavailableDeviceIsHeld() {
        let tree = SettingsTree(devices: [clock, unreachableKnob])
        let stored = SettingsRoute.device("knob-61fc8c", .app(.weather))
        #expect(tree.resolve(stored) == stored)
        #expect(tree.holdsStoredRoute)
    }

    @Test func unavailableKnobHasNoChildren() {
        let node = SettingsTree(devices: [clock, unreachableKnob]).devices[1]
        #expect(node.hardware.isEmpty)
        #expect(node.apps.isEmpty)
    }

    @Test func treeHoldsStoredRouteOnlyWhileADeviceIsUnknown() {
        #expect(SettingsTree(devices: [clock, loadingKnob]).holdsStoredRoute)
        #expect(!SettingsTree(devices: [clock, noKnob]).holdsStoredRoute)
        #expect(!SettingsTree(devices: [clock, knob]).holdsStoredRoute)
    }

    @Test func revealReopensACollapsedAncestor() {
        let tree = SettingsTree(devices: [clock, knob])
        let route = SettingsRoute.device("clock", .app(.agents))
        #expect(tree.expanded(["knob-61fc8c"], revealing: route) == ["knob-61fc8c", "clock", "clock/apps"])
        #expect(tree.expanded(["clock/apps"], revealing: route) == ["clock", "clock/apps"])
        #expect(tree.expanded([], revealing: .source(.weather)).isEmpty)
    }

    @Test func revealingADeepRouteExpandsItsAncestors() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.expansionIDs(revealing: .device("clock", .app(.weather))) == ["clock", "clock/apps"])
        #expect(tree.expansionIDs(revealing: .device("clock", .hardware(.display))) == ["clock"])
        #expect(tree.expansionIDs(revealing: .device("clock", .apps)) == ["clock"])
        #expect(tree.expansionIDs(revealing: .device("clock", .hardware(.status))).isEmpty)
        #expect(tree.expansionIDs(revealing: .source(.weather)).isEmpty)
    }

    @Test func expandedSetRoundTrips() {
        let set: Set = ["knob-61fc8c/apps", "clock", "clock/apps"]
        let stored = SettingsTree.storedExpanded(set)
        #expect(stored == "clock,clock/apps,knob-61fc8c/apps")
        #expect(SettingsTree.expandedSet(stored) == set)
        #expect(SettingsTree.expandedSet("").isEmpty)
    }

    @Test func sourceListsEveryDeviceAppShowingIt() {
        let tree = SettingsTree(devices: [clock, knob])
        #expect(tree.apps(showing: .weather).map(\.route)
                == [.device("clock", .app(.weather)), .device(knob.id, .app(.weather))])
        #expect(tree.apps(showing: .agents).map(\.route)
                == [.device("clock", .app(.agents)), .device(knob.id, .app(.bot))])
        #expect(tree.apps(showing: .calendar).map(\.route) == [.device("clock", .app(.calendar))])
        #expect(SettingsTree(devices: [clock, noKnob]).apps(showing: .weather).count == 1)
    }
}

private let controlHomes: [(pane: String, control: String, home: SettingsRoute)] = [
    ("agents", "preview", .device("clock", .app(.agents))),
    ("agents", "reporting", .source(.agents)),
    ("agents", "source card", .device("clock", .app(.agents))),
    ("agents", "activity card", .device("clock", .app(.agents))),
    ("agents", "usage cards", .device("clock", .app(.agents))),
    ("agents", "usage threshold", .source(.agents)),
    ("agents", "per-model usage", .device("clock", .app(.agents))),
    ("agents", "context glass", .device("clock", .app(.agents))),
    ("agents", "bottom bar", .device("clock", .app(.agents))),
    ("agents", "activity trail", .device("clock", .app(.agents))),
    ("agents", "hide when idle", .source(.agents)),
    ("agents", "attention hold", .source(.agents)),
    ("menu", "show on clock", .device("clock", .app(.agents))),
    ("focus", "preview", .device("clock", .app(.focus))),
    ("focus", "enable", .source(.focus)),
    ("focus", "durations", .source(.focus)),
    ("focus", "goals", .source(.focus)),
    ("focus", "auto-start", .source(.focus)),
    ("focus", "stop after", .source(.focus)),
    ("focus", "colors", .device("clock", .app(.focus))),
    ("weather", "preview", .device("clock", .app(.weather))),
    ("weather", "enable", .source(.weather)),
    ("weather", "location", .source(.weather)),
    ("weather", "units", .source(.weather)),
    ("weather", "refresh", .source(.weather)),
    ("weather", "air quality alert", .source(.weather)),
    ("weather", "severe alert", .source(.weather)),
    ("weather", "current tile", .device("clock", .app(.weather))),
    ("weather", "tile native icon", .device("clock", .app(.weather))),
    ("weather", "moon phase", .device("clock", .app(.weather))),
    ("weather", "overlay", .device("clock", .app(.weather))),
    ("weather", "forecast tile", .device("clock", .app(.weather))),
    ("weather", "hours ahead", .device("clock", .app(.weather))),
    ("weather", "air tile", .device("clock", .app(.weather))),
    ("weather", "popups", .device("clock", .app(.weather))),
    ("weather", "popup native icons", .device("clock", .app(.weather))),
    ("weather", "icon ids", .device("clock", .app(.weather))),
    ("calendar", "previews", .device("clock", .app(.calendar))),
    ("calendar", "show next meeting", .source(.calendar)),
    ("calendar", "tile lead", .device("clock", .app(.calendar))),
    ("calendar", "popup lead", .device("clock", .app(.calendar))),
    ("calendar", "upcoming", .source(.calendar)),
    ("calendar", "reminders access", .source(.calendar)),
    ("calendar", "reminders enable", .source(.calendar)),
    ("calendar", "reminder lead", .source(.calendar)),
    ("calendar", "next due", .source(.calendar)),
    ("calendar", "reminder hold", .device("clock", .app(.calendar))),
    ("calendar", "reminder show for", .device("clock", .app(.calendar))),
    ("calendar", "reminder native icon", .device("clock", .app(.calendar))),
    ("sounds", "quiet hours", .app(.sounds)),
    ("sounds", "clock sound", .device("clock", .hardware(.sounds))),
    ("sounds", "chimes", .device("clock", .hardware(.sounds))),
    ("sounds", "reminder sound", .device("clock", .hardware(.sounds))),
    ("clock", "status", .device("clock", .hardware(.status))),
    ("dashboard", "clock health", .device("clock", .hardware(.health))),
    ("dashboard", "knob stats", .device(knob.id, .hardware(.health))),
    ("clock", "display", .device("clock", .hardware(.display))),
    ("clock", "rotation", .device("clock", .apps)),
    ("clock", "built-in apps", .device("clock", .apps)),
    ("clock", "app colors", .device("clock", .apps)),
    ("clock", "time and date", .device("clock", .hardware(.timeDate))),
    ("clock", "sensors", .device("clock", .hardware(.sensors))),
    ("clock", "buttons", .device("clock", .hardware(.buttons))),
    ("knob", "status", .device(knob.id, .hardware(.status))),
    ("knob", "display", .device(knob.id, .hardware(.display))),
    ("knob", "pages", .device(knob.id, .apps)),
    ("knob", "poll", .device(knob.id, .hardware(.behavior))),
    ("knob", "bot", .device(knob.id, .app(.bot))),
    ("knob", "advanced", .device(knob.id, .hardware(.behavior))),
    ("general", "general", .app(.general)),
    ("connection", "connection", .app(.connection)),
    ("permissions", "permissions", .app(.permissions)),
]

extension SettingsTreeTests {
    @Test func everyListedControlHomeIsANodeAndListedOnce() {
        let keys = controlHomes.map { "\($0.pane)/\($0.control)" }
        #expect(Set(keys).count == keys.count, "a control is listed twice")
        let tree = SettingsTree(devices: [clock, knob])
        for c in controlHomes {
            #expect(tree.resolve(c.home) == c.home, "\(c.pane) › \(c.control) has no node: \(c.home.stored)")
        }
        let oldPanes = ["general", "connection", "clock", "knob", "agents", "focus", "weather", "calendar", "sounds", "permissions"]
        for pane in oldPanes { #expect(controlHomes.contains { $0.pane == pane }, "\(pane) lost every control") }
    }
}

extension SettingsTreeTests {
    @Test func sidebarKeepsDeviceSelectedAcrossPages() {
        let tree = SettingsTree(devices: [clock, knob])
        let weather = SettingsRoute.device("knob", .app(.weather))
        #expect(tree.sidebarRoute(weather, searching: false) == .device(knob.id, .hardware(.status)))
        #expect(tree.sidebarRoute(weather, searching: true) == .device(knob.id, .app(.weather)))
        #expect(tree.sidebarRoute(.device("clock", .hardware(.buttons)), searching: false) == .device("clock", .hardware(.status)))
        #expect(tree.sidebarRoute(.source(.weather), searching: false) == .source(.weather))
    }
}

extension SettingsTreeTests {
    @Test func devicePageStripFollowsTheSelectedSection() {
        let devices = SettingsTree(devices: [clock, knob]).devices
        for node in devices {
            #expect(node.pages(for: node.route).isEmpty)
            #expect(node.pages(for: .device(node.id, .apps)).isEmpty)
            for route in node.apps { #expect(node.pages(for: route) == node.apps) }
            for route in node.hardware { #expect(node.pages(for: route) == node.hardware) }
        }
        #expect(devices[0].pages(for: .device(knob.id, .app(.weather))).isEmpty)
    }
}

extension SettingsTreeTests {
    @Test func controlSearchUsesOnlyTheSelectedDevicesSettings() {
        let display = DevicePage.hardware(.display)
        let clockDisplay = SettingsRoute.device(clock.id, display)
        let knobDisplay = SettingsRoute.device(knob.id, display)
        #expect(SettingsSearch.hit("brightness", labels: ["Display"], route: clockDisplay) == .control("Brightness"))
        #expect(SettingsSearch.hit("knob brightness", labels: ["Desk Knob", "Display"], route: knobDisplay) != nil)
        #expect(SettingsSearch.hit("knob brightness", labels: ["Clock", "Display"], route: clockDisplay) == nil)
        #expect(SettingsSearch.hit("dim after", labels: ["Clock", "Display"], route: clockDisplay) == nil)
        #expect(SettingsSearch.hit("display", labels: ["Clock", "Display"], route: clockDisplay) == .page)
    }

    @Test func controlSearchMatchesPhrasesAndCommonSpellings() {
        #expect(SettingsSearch.hit("quiet hours", labels: ["Sounds & Alerts"], route: .app(.sounds)) != nil)
        #expect(SettingsSearch.hit("wifi", labels: ["Behavior"], route: .device(knob.id, .hardware(.behavior))) != nil)
        #expect(SettingsSearch.hit("weekly goal", labels: ["Focus"], route: .source(.focus)) == .control("Weekly goal"))
        #expect(SettingsSearch.hit("pomodoro weekly goal", labels: ["Focus"], route: .source(.focus)) == .control("Weekly goal"))
        #expect(SettingsSearch.hit("daily weekly", labels: ["Focus"], route: .source(.focus)) == nil)
    }
}
