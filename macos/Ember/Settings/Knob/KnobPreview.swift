import SwiftUI
import EmberKit

struct KnobPreview<Face: View>: View {
    let title: LocalizedStringKey
    let caption: Text
    let enabled: Bool
    var maxSide: CGFloat = KnobPreviewSizes.page
    @ViewBuilder let face: Face

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(title).font(.callout.weight(.semibold))
                if !enabled {
                    Text("Off").font(.callout).foregroundStyle(.secondary)
                }
            }
            KnobScreen(on: enabled) { face }
                .frame(maxWidth: maxSide, maxHeight: maxSide)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            caption.font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(enabled ? caption : Text("Off. \(caption)"))
        .accessibilityAddTraits(.isImage)
    }
}

enum KnobPreviewSizes {
    static let page: CGFloat = 240
    static let overview: CGFloat = 120
}

@MainActor
struct KnobPreviewData {
    let env: AppEnvironment
    let brightnessLevel: Int?
    let lastMood: KnobMood
    let nowPlaying: KnobNowPlayingFeed?
    let reportedFace: KnobWeatherFaceID?
    let weatherFace: KnobFace
    var weatherSince: Date?
    var windowVisible = true

    var settings: KnobSettings { env.knob.settings.draft }
    var mood: KnobMood { liveMood ?? lastMood }

    var liveMood: KnobMood? {
        guard case .loaded(let snap, _) = env.live.snapshot else { return nil }
        return KnobMood(sessions: snap.sessions, maxChars: KnobTheme.standard.bot.host.maxChars)
    }
    var theme: KnobTheme { settings.previewTheme(for: env.knob.knob) }
    var pomodoro: PomoState? { env.live.pomodoro.value }
    var pomodoroFetchedAt: Date? { env.live.lastFetched(.pomodoroState) }
    var weather: WeatherState? { env.live.weather.value }
    var printer: PrinterState? { env.live.printer.value }
    var printLink: KnobPrintFace.Link {
        switch env.live.printer {
        case .loaded: .fed
        case .loading: .connecting
        case .failed: .offline
        }
    }

    var pomodoroNote: String? {
        let p = env.settings.pomodoro
        return p.isLoaded && !p.draft.enabled ? "POMODORO OFF" : nil
    }

    var brightness: Double {
        let b = settings.brightness
        let level = b.followEmber ? (brightnessLevel ?? b.level) : b.level
        return Double(max(level, b.floor)) / 255
    }

    func isOn(_ page: String) -> Bool { settings.pages.first { $0.id == page }?.on ?? false }

    @ViewBuilder
    func face(_ page: String, animated: Bool) -> some View {
        switch page {
        case "bot":
            KnobBotLive(mood: mood, sleepAfter: Double(settings.bot.sleepyAfterS),
                        sourceLabel: settings.bot.sourceLabel ?? true, workingRing: settings.bot.workingRing ?? true,
                        animated: animated, brightness: brightness)
        case "pomodoro":
            KnobPomoLive(state: pomodoro, fetchedAt: pomodoroFetchedAt, note: pomodoroNote, animated: animated,
                         theme: theme, brightness: brightness)
        case "weather":
            KnobWeatherLive(face: weatherFace, since: weatherSince, animated: animated, windowVisible: windowVisible,
                            theme: theme, brightness: brightness)
        case "nowplaying":
            KnobNowPlayingLive(state: nowPlaying?.state, offline: nowPlaying?.failed ?? false, offset: nowPlaying?.serverOffset ?? 0,
                               pictures: nowPlaying?.pictures ?? .init(),
                               animated: animated, brightness: brightness)
        case "print":
            KnobPrintLive(state: printer, link: printLink, animated: animated, windowVisible: windowVisible, theme: theme, brightness: brightness)
        default:
            Circle().fill(.black)
        }
    }

    func caption(_ page: String) -> Text {
        switch page {
        case "bot": botCaption
        case "pomodoro": pomodoroCaption
        case "weather": weatherCaption
        case "nowplaying": nowPlayingCaption
        case "print": printCaption
        default: Text(verbatim: "")
        }
    }

    private var botCaption: Text {
        let m = mood
        let host = m.lead
        switch m.mood {
        case .waiting:
            return host.isEmpty ? Text("Waiting: an agent needs you.")
                : Text("Waiting: an agent on \(host) needs you.",
                       comment: "Knob bot preview: the host whose agent is waiting (\"DT-MBP\").")
        case .error:
            return host.isEmpty ? Text("Error: an agent hit a problem.")
                : Text("Error: an agent on \(host) hit a problem.",
                       comment: "Knob bot preview: the host whose agent failed (\"DT-MBP\").")
        case .working: return Text("Working: an agent is running.")
        case .done: return Text("Done: an agent finished.")
        case .idle, .sleepy: return Text("Idle: no agent is working.")
        }
    }

    private var pomodoroCaption: Text {
        if pomodoroNote != nil { return Text("The Pomodoro is off in Ember.") }
        guard let s = pomodoro else { return Text("No Pomodoro data from Ember.") }
        let f = KnobPomoFace(state: s, fetchedAt: pomodoroFetchedAt, now: .now, theme: KnobTheme.standard.pomodoro)
        let phase = s.phase == "focus" ? Text("Focus") : s.phase == "long_break" ? Text("Long break") : Text("Break")
        switch f.mode {
        case .idle: return Text("Idle. Push the knob to start a focus round.")
        case .running:
            return Text("\(phase), \(f.time) left.",
                        comment: "Knob Pomodoro preview: phase and time left (\"Focus, 12:20 left.\").")
        case .paused:
            return Text("\(phase) paused, \(f.time) left.",
                        comment: "Knob Pomodoro preview: phase and time left while paused (\"Focus paused, 12:20 left.\").")
        case .parked:
            return Text("\(phase) is next. Push the knob to start it.",
                        comment: "Knob Pomodoro preview: the phase waiting to start (\"Break is next…\").")
        }
    }

    private func weatherFaceName(_ f: KnobWeatherFaceID) -> Text { knobWeatherFaceTitle(f.rawValue) }

    private var nowPlayingCaption: Text {
        guard let s = nowPlaying?.state else {
            return nowPlaying?.failed == true ? Text("No music data from Ember.") : Text("Reading what's playing…")
        }
        guard s.isActive else { return Text("Nothing playing.") }
        let what = Text(verbatim: [s.title, s.artist].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - "))
        return s.state == "paused"
            ? Text("Paused: \(what)", comment: "Knob now-playing preview: the paused track (\"Paused: Song - Artist\").")
            : Text("Playing: \(what)", comment: "Knob now-playing preview: the playing track (\"Playing: Song - Artist\").")
    }

    private var printCaption: Text {
        let link = printLink
        if link == .connecting { return Text("No printer data from Ember yet.") }
        if link == .offline && printer == nil { return Text("No printer data from Ember.") }
        let block = KnobPrintBlock(state: printer)
        let f = KnobPrintFace(block: block, now: .now, link: link, theme: theme)
        let p = block?.progress ?? 0
        let state: Text = switch f.look {
        case .none:
            printer?.enabled == true ? Text("Printer off.") : Text("Printer off: the printer isn't set up in Ember.")
        case .offline: Text("Printer off.")
        case .idle: block?.phase == .idle ? Text("Ready: the printer is on and idle.") : Text("Idle.")
        case .heating: Text("Heating up for a print.")
        case .progress where block?.phase == .preparing: Text("Preparing the print.")
        case .progress where block?.endsAt == nil: Text("Printing.")
        case .progress:
            Text("Printing, \(p)% done.", comment: "Knob 3D printer preview: the job's progress (\"Printing, 42% done.\").")
        case .finishing: Text("Finishing up.")
        case .paused: Text("Paused at \(p)%.", comment: "Knob 3D printer preview: the paused job's progress (\"Paused at 46%.\").")
        case .attention: Text("The printer needs you.")
        case .done: Text("Done: take the print out.")
        case .stopped: Text("Stopped at \(p)%.", comment: "Knob 3D printer preview: the stopped job's progress (\"Stopped at 46%.\").")
        case .error: Text("Printer error: see the printer.")
        }
        guard link == .offline else { return state }
        return Text("\(state) Ember is offline, so this is the last state it sent.",
                    comment: "Knob 3D printer preview while Ember can't be reached: the last printer state (\"Printer off.\", \"Printing, 42% done.\") and a note.")
    }

    private var weatherCaption: Text {
        guard case .weather(let temp) = weatherFace else {
            let name = weatherFace.weatherFace.map(weatherFaceName) ?? Text(verbatim: "")
            return reportedFace == nil
                ? Text("\(name): the face the knob's AUTO picks for this weather.",
                       comment: "Knob weather preview: the face drawn by the knob's AUTO rule (\"Wind: the face…\").")
                : Text("\(name): the face the knob shows.",
                       comment: "Knob weather preview: the face the knob reports on screen (\"Wind: the face the knob shows.\").")
        }
        switch temp.caption {
        case .noData:
            return Text("No weather from Ember yet.")
        case .stale(let sky, let temp):
            let (sky, temp) = (Text(verbatim: sky), Text(verbatim: temp))
            return Text("\(sky), \(temp). Out of date, so the knob shows the temperature in grey.",
                        comment: "Knob weather preview: the knob's sub-line (sky word or UV advice) and temperature (\"Rain, 14°\", \"Use sunscreen, 24°\") of a stale observation.")
        case .current(let sky, let temp) where reportedFace != nil:
            let (sky, temp) = (Text(verbatim: sky), Text(verbatim: temp))
            return Text("\(sky), \(temp). The face the knob shows.",
                        comment: "Knob weather preview: the Temperature face the knob reports on screen, its sub-line and temperature (\"Cloudy, 14°. The face the knob shows.\").")
        case .current(let sky, let temp):
            let (sky, temp) = (Text(verbatim: sky), Text(verbatim: temp))
            return Text("\(sky), \(temp).", comment: "Knob weather preview: the knob's sub-line (sky word or UV advice) and temperature (\"Rain, 14°.\", \"Use sunscreen, 24°.\").")
        }
    }
}

struct KnobAppPreviewSection: View {
    @Environment(AppEnvironment.self) private var env
    let page: String
    var isHome = false
    @State private var brightness: Int?
    @State private var lastMood = KnobMood(mood: .idle)
    @State private var nowPlaying: KnobNowPlayingFeed?
    @State private var shown: KnobShownFeed?
    @State private var weatherMemo = KnobWeatherMemo()
    @State private var weatherNow = Date()
    @State private var windowVisible = true

    var body: some View {
        let reported = KnobShownFollow.reported(by: shown, seed: env.knob.devices)
        let drawn = weatherMemo.draw(reported, state: env.live.weather.value, now: weatherNow, at: .now)
        let data = KnobPreviewData(env: env, brightnessLevel: brightness, lastMood: lastMood,
                                   nowPlaying: nowPlaying, reportedFace: reported, weatherFace: drawn.face,
                                   weatherSince: (drawn.commit ?? weatherMemo).shownAt, windowVisible: windowVisible)
        Section {
            KnobPreview(title: knobPageTitle(page), caption: data.caption(page), enabled: data.isOn(page)) {
                data.face(page, animated: true)
            }
            .settingsPreviewRow()
        } footer: {
            if isHome {
                Text("Home page preview. The knob may be showing another page.")
            } else {
                Text("Drawn by Ember from the same data the knob shows.")
            }
        }
        .knobPreviewFeeds(page: page, brightness: $brightness, nowPlaying: $nowPlaying, shown: $shown,
                          weatherMemo: $weatherMemo, weatherNow: $weatherNow, windowVisible: $windowVisible)
        .onChange(of: drawn.commit, initial: true) { _, m in if let m, m != weatherMemo { weatherMemo = m } }
        .onChange(of: data.liveMood, initial: true) { _, m in if let m { lastMood = m } }
    }
}

struct KnobPagesPreviewSection: View {
    @Environment(AppEnvironment.self) private var env
    @State private var brightness: Int?
    @State private var lastMood = KnobMood(mood: .idle)
    @State private var nowPlaying: KnobNowPlayingFeed?
    @State private var shown: KnobShownFeed?
    @State private var weatherMemo = KnobWeatherMemo()
    @State private var weatherNow = Date()

    var body: some View {
        let reported = KnobShownFollow.reported(by: shown, seed: env.knob.devices)
        let drawn = weatherMemo.draw(reported, state: env.live.weather.value, now: weatherNow)
        let data = KnobPreviewData(env: env, brightnessLevel: brightness, lastMood: lastMood, nowPlaying: nowPlaying,
                                   reportedFace: reported, weatherFace: drawn.face)
        let s = data.settings
        Section {
            HStack(alignment: .top, spacing: 12) {
                ForEach(s.pagesShown(on: env.knob.knob)) { page in
                    KnobPreview(title: knobPageTitle(page.id),
                                caption: page.id == s.home ? Text("Home page") : Text(verbatim: ""),
                                enabled: page.on, maxSide: KnobPreviewSizes.overview) {
                        data.face(page.id, animated: false)
                    }
                    .frame(maxWidth: .infinity)
                    .draggable(KnobPageDrag(id: page.id))
                    .reorderDrop(KnobPageDrag.self) { drop in
                        env.knob.edit { $0.movePage(drop.id, to: page.id) }
                    }
                }
            }
            .settingsPreviewRow()
        }
        .knobPreviewFeeds(page: nil, brightness: $brightness, nowPlaying: $nowPlaying, shown: $shown,
                          weatherMemo: $weatherMemo, weatherNow: $weatherNow)
        .onChange(of: drawn.commit, initial: true) { _, m in if let m, m != weatherMemo { weatherMemo = m } }
        .onChange(of: data.liveMood, initial: true) { _, m in if let m { lastMood = m } }
    }
}

extension View {
    func knobPreviewFeeds(page: String?, brightness: Binding<Int?>, nowPlaying: Binding<KnobNowPlayingFeed?>,
                          shown: Binding<KnobShownFeed?>, weatherMemo: Binding<KnobWeatherMemo>,
                          weatherNow: Binding<Date>, windowVisible: Binding<Bool> = .constant(true)) -> some View {
        modifier(KnobPreviewFeeds(page: page, brightness: brightness, nowPlaying: nowPlaying, shown: shown,
                                  weatherMemo: weatherMemo, weatherNow: weatherNow, shownWindow: windowVisible))
    }
}

private struct KnobPreviewFeeds: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    let page: String?
    @Binding var brightness: Int?
    @Binding var nowPlaying: KnobNowPlayingFeed?
    @Binding var shown: KnobShownFeed?
    @Binding var weatherMemo: KnobWeatherMemo
    @Binding var weatherNow: Date
    @Binding var shownWindow: Bool
    @State private var nowPlayingSource: String?
    @Environment(\.windowVisible) private var windowVisible
    @Environment(\.controlActiveState) private var activeState

    private var visible: Bool { windowVisible && activeState != .inactive }

    private struct Level: Decodable { let level: Int }

    private var overviewNeedsNowPlaying: Bool {
        page == nil && env.knob.settings.draft.pages.contains { $0.id == "nowplaying" && $0.on }
    }

    private var showsPrint: Bool {
        page == "print" || (page == nil && env.knob.settings.draft.pagesShown(on: env.knob.knob).contains { $0.id == "print" })
    }

    private var showsWeather: Bool {
        page == "weather" || (page == nil && env.knob.settings.draft.pages.contains { $0.id == "weather" && $0.on })
    }

    func body(content: Content) -> some View {
        content
            .holdsLive(.weather, in: env.live, while: windowVisible && (page == nil || page == "weather"))
            .holdsLive(.print, in: env.live, while: showsPrint && visible)
            .taskWhileVisible(id: "\(env.connection.serverURL?.absoluteString ?? "")|\(page ?? "")|\(overviewNeedsNowPlaying)") {
                let overview = page == nil
                guard page == "nowplaying" || (overview && overviewNeedsNowPlaying) else { return }
                let source = "\(env.connection.serverURL?.absoluteString ?? "")|\(page ?? "")"
                let kept = source == nowPlayingSource ? nowPlaying : nil
                let feed = kept ?? KnobNowPlayingFeed(client: env.connection.client, thumbnail: overview)
                nowPlaying = feed
                nowPlayingSource = source
                let pusher = env.musicWatcher.pusher
                pusher.holdPreview()
                defer { pusher.releasePreview() }
                await feed.run()
            }
            .task(id: "\(env.connection.serverURL?.absoluteString ?? "")|\(showsWeather)") {
                shown?.setVisible(false)
                weatherMemo = KnobWeatherMemo()
                guard showsWeather else {
                    shown = nil
                    return
                }
                let knob = env.knob
                let feed = KnobShownFeed(client: env.connection.client, seed: knob.devices,
                                         onDevices: { knob.adopt(devices: $0, at: $1) })
                shown = feed
                weatherNow = .now
                feed.setVisible(visible)
            }
            .repeatsWhileVisible(every: .seconds(60), when: showsWeather, startsAfterWait: true) { weatherNow = .now }
            .onChange(of: visible) { _, v in
                shown?.setVisible(v)
                if v { weatherNow = .now }
            }
            .onChange(of: visible, initial: true) { _, v in shownWindow = v }
            .onDisappear {
                shown?.setVisible(false)
                weatherMemo = KnobWeatherMemo()
            }
            .repeatsWhileVisible(every: .seconds(60), when: env.knob.settings.draft.brightness.followEmber) {
                if let l: Level = try? await env.connection.client.get("/v1/display/brightness") {
                    brightness = l.level
                }
            }
    }
}
