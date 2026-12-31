import Foundation

public enum SettingsSearch {
    public enum Hit: Equatable, Sendable {
        case page
        case control(String)
    }

    public static func matches(_ query: String, labels: [String]) -> Bool {
        let text = normalized(labels.joined(separator: " "))
        return normalized(query).split(whereSeparator: \.isWhitespace).allSatisfy {
            text.localizedStandardContains(String($0))
        }
    }

    private static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "‑", with: "-")
            .replacingOccurrences(of: "wi-fi", with: "wifi", options: .caseInsensitive)
            .replacingOccurrences(of: "colour", with: "color", options: .caseInsensitive)
            .replacingOccurrences(of: "-", with: " ")
    }

    private static let index: [SettingsRoute: [(title: String, text: String)]] = {
        var routes = AppPane.allCases.map(SettingsRoute.app) + SourceID.allCases.map(SettingsRoute.source) + [.demo]
        let pages = HardwarePage.allCases.map(DevicePage.hardware) + AppID.allCases.map(DevicePage.app) + [.apps]
        for kind in DeviceKind.allCases {
            routes += pages.map { .device(kind.placeholderID, $0) }
        }
        return Dictionary(uniqueKeysWithValues: routes.map { route in
            let alias: String = switch route {
            case .source(.focus), .device(_, .app(.focus)): "Pomodoro"
            case .source(.dayClock), .device(_, .app(.day)): String(localized: "Work hours")
            default: ""
            }
            return (route, controls(route).map { control in
                let title = String(localized: control)
                return (title, normalized(alias + " " + title))
            })
        })
    }()

    public static func hit(_ query: String, labels: [String], route: SettingsRoute) -> Hit? {
        let page = normalized(labels.joined(separator: " "))
        let remaining = normalized(query).split(whereSeparator: \.isWhitespace).map(String.init)
            .filter { !page.localizedStandardContains($0) }
        if remaining.isEmpty { return .page }
        let key: SettingsRoute
        if case .device(let id, let page) = route {
            key = .device((DeviceKind(deviceID: id) ?? .clock).placeholderID, page)
        } else {
            key = route
        }
        return index[key]?.first { entry in
            remaining.allSatisfy { entry.text.localizedStandardContains($0) }
        }.map { .control($0.title) }
    }

    private static func controls(_ route: SettingsRoute) -> [LocalizedStringResource] {
        switch route {
        case .app(.general):
            ["Menu bar icon", "Menu bar color", "Animated bot", "Tool glyphs", "Dock icon", "Launch at login",
             "Open Dashboard at launch", "Startup", "Check for updates automatically", "Version", "Show developer tools"]
        case .app(.connection):
            ["Server URL", "Run on this Mac", "Network discovery", "Test Connection", "Token", "Source",
             "Use source color", "Show Data Folder", "Show Log"]
        case .app(.permissions):
            ["Local Network", "Location", "Reminders", "Apple Music", "Automation", "Login Items", "Background Items"]
        case .app(.sounds):
            ["Quiet Hours", "Mute sounds at night"]
        case .source(.agents):
            ["Claude Code", "Codex", "T3 Code", "Producers", "Fix Hooks", "Usage accounts", "Show usage from",
             "Hide when idle", "Attention hold", "Cross-check with claude agents", "Follow the app-server daemon"]
        case .source(.dayClock):
            ["Work hours", "Default stop time", "Break hint", "Auto clock-out", "Grace"]
        case .source(.focus):
            ["Enable Pomodoro", "Durations", "Custom focus", "Short break", "Long break", "Rounds before long break",
             "Daily goal", "Weekly goal", "Stop after", "Start the next phase automatically"]
        case .source(.weather):
            ["Provider", "Model", "Use Current Location", "Coordinates", "Latitude", "Longitude", "Units",
             "Refresh every", "Air quality alert from", "Severe weather alert"]
        case .source(.calendar):
            ["Show next meeting", "Calendar feeds", "Ring the clock for due reminders", "Next Due"]
        case .source(.music):
            ["Send Apple Music to Ember", "Now Playing", "Track", "Artist", "Album", "Pictures", "Artwork"]
        case .source(.printer):
            ["Printer address", "PrusaLink", "Show print progress on the bot"]
        case .device(let id, let page):
            deviceControls(page, knob: DeviceKind(deviceID: id) == .knob)
        case .demo: ["Knob animations"]
        }
    }

    private static func deviceControls(_ page: DevicePage, knob: Bool) -> [LocalizedStringResource] {
        switch page {
        case .hardware(.status):
            knob ? ["Set Up Knob", "Pairing", "Firmware update", "Last check-in", "Diagnostics", "Wi-Fi",
                    "Address", "USB", "Crash dumps", "Forget Knob", "Home page preview"] :
                ["Live display", "Address", "Firmware", "Wi-Fi", "Battery", "Humidity", "Temperature",
                 "Discover Clocks", "Restart Clock", "Open Web UI", "Uptime"]
        case .hardware(.health):
            ["Live stats", "Diagnostics", "Wi-Fi", "Memory", "Uptime"]
        case .hardware(.display):
            knob ? ["Brightness", "Brightness source", "Minimum brightness", "Brightness at startup", "Rotation",
                    "Quiet Hours", "Quiet brightness", "Calm bot", "Dim after", "Dim level", "Turn off after",
                    "Room sensors", "Room moments", "Wake when someone comes near", "Idle"] :
                ["Brightness", "Automatic brightness", "Text color", "Uppercase text", "Scrolling", "Scroll speed",
                 "Block button navigation"]
        case .hardware(.timeDate):
            ["24-hour time", "Clock style", "Colon", "Leading zero", "Month names", "Order", "Separator",
             "Show AM/PM", "Show seconds", "Show weekday bar", "Start on Monday", "Year"]
        case .hardware(.buttons): ["Clock buttons control Pomodoro", "Last press"]
        case .hardware(.sensors): ["Temperature offset", "Humidity offset", "Reset to Firmware Defaults"]
        case .hardware(.sounds):
            ["Master volume", "Buzzer volume", "Play Test Chime", "Focus melody", "Focus phase ends",
             "Agent needs attention", "5-hour limit resets", "Meeting popup", "Severe weather", "Reminder due",
             "Repeat until dismissed", "Apple Reminders"]
        case .hardware(.behavior):
            ["Change Wi-Fi", "Name", "Rotate Token", "Factory Reset", "USB", "Check Ember every", "Advanced",
             "Diagnostics", "Live stats every", "Send stats every", "Fast display link"]
        case .apps:
            knob ? ["Home page", "Swipe up or down to change pages", "Controls", "AppleScript", "Shortcut name",
                    "Direction", "Run on", "Key"] :
                ["Switch apps automatically", "Time per app", "Transition length", "Overlay", "Built-in Apps",
                 "Temperature unit", "App Colors", "Celsius", "Fahrenheit"]
        case .app(let app):
            appControls(app, knob: knob) + (knob ? ["Show on the knob", "Position", "Home page"] : [])
        }
    }

    private static func appControls(_ app: AppID, knob: Bool) -> [LocalizedStringResource] {
        switch app {
        case .agents:
            ["Activity card", "Activity trail", "Bottom bar", "Context glass", "Per-model usage", "Source card",
             "Usage cards", "Show on Clock"]
        case .bot:
            ["Bot gets sleepy after", "Hold demo mood for", "Show the host's name", "Animate the outline while working",
             "Show the weather every"]
        case .day: ["Work hours"]
        case .focus: ["Pomodoro", "Focus color", "Break color"]
        case .weather:
            knob ? ["Faces", "Temperature", "Rain now", "Rain forecast", "Wind", "Next days", "Sun", "Air"] :
                ["Air quality", "Current conditions", "Hourly forecast", "Moon phase at night", "Native animated icon",
                 "Rain and snow overlay", "Sunrise and sunset", "Hours ahead", "Native icons in popups"]
        case .calendar: ["Show tile from", "Meeting popup", "Keep on screen until dismissed", "Reminders", "Icon ID", "Native icon"]
        case .nowplaying: ["Music", "Dim after"]
        case .controls: []
        case .print: knob ? ["Print moments"] : ["Show on the clock", "Notify when a print is done", "Notify when the printer needs you"]
        }
    }
}
