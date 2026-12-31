import SwiftUI
import CoreLocation
import EmberKit

struct WeatherSourcePane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var locating = false
    @State private var locateError: LocalizedStringKey?

    private var model: ServerConfigModel<WeatherConfig> { env.settings.weather }

    private var weatherRequirement: SettingsInfoRequirement {
        !model.isLoaded ? .loading : .weatherOn
    }

    var body: some View {
        @Bindable var model = model
        let c = model.draft
        Form {
            LoadStateSection(isLoaded: model.isLoaded, error: model.loadError,
                             offMessage: "Weather is off on the server, or the server is too old.",
                             retry: { await model.load() })

            Group {
                Section {
                    Toggle("Enable weather", isOn: $model.draft.enabled)
                } footer: {
                    Text("The server fetches conditions from a free provider. Open-Meteo and MET Norway need no key.")
                }

                Group {
                    locationSection(model)
                    alertsSection(model)
                }
                .disabled(!c.enabled)
            }
            .disabled(!model.isLoaded)

            ShownOnSection(source: .weather)
        }
        .formStyle(.grouped)
        .autosaves(model)
        .onDisappear { locateError = nil }
        .reloads {
            env.location.refreshAuthorization()
            await model.load()
            if model.isLoaded, model.draft.latitude == 0, model.draft.longitude == 0 {
                await locate(quietly: true)
            }
        }
    }

    private func locationSection(_ model: ServerConfigModel<WeatherConfig>) -> some View {
        @Bindable var model = model
        return Section {
            InfoRow("Provider", info: .weatherProvider, requirement: weatherRequirement) { label in
                Picker(selection: $model.draft.provider) {
                    sourceOptions(WeatherSources.providers, current: model.draft.provider,
                                  available: model.draft.providersAvailable)
                } label: { label }
            }
            keyHints(model.draft)
            if model.draft.provider == WeatherSources.openMeteo {
                Picker("Model", selection: $model.draft.openMeteoModel) {
                    sourceOptions(WeatherSources.openMeteoModels, current: model.draft.openMeteoModel)
                }
            }
            sourceDetails(model.draft)
            TextField("Name", text: $model.draft.locationName, prompt: Text("Shown in popups"))
            LabeledContent("Coordinates") {
                HStack(spacing: 4) {
                    TextField("Latitude", value: $model.draft.latitude,
                              format: .number.precision(.fractionLength(0...4)), prompt: Text(verbatim: "52.37"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                    Text(verbatim: "°").accessibilityHidden(true)
                    TextField("Longitude", value: $model.draft.longitude,
                              format: .number.precision(.fractionLength(0...4)), prompt: Text(verbatim: "4.90"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 90)
                    Text(verbatim: "°").accessibilityHidden(true)
                }
            }
            LabeledContent {
                Button("Use Current Location") { Task { await locate() } }
                    .disabled(locating)
            } label: {
                locationAccess
            }
            Picker("Units", selection: $model.draft.units) {
                Text("Metric (°C)").tag("metric")
                Text("Imperial (°F)").tag("imperial")
            }
        } header: {
            Text("Location")
        } footer: {
            let badCoordinates = abs(model.draft.latitude) > 90 || abs(model.draft.longitude) > 180
            if badCoordinates || locateError != nil || model.saveError != nil {
                locationFooter(model)
            }
        }
    }

    @ViewBuilder private func sourceOptions(_ options: [WeatherSourceOption], current: String,
                                            available: [String]? = nil) -> some View {
        ForEach(options) { option in
            Text(verbatim: option.name).tag(option.id)
                .disabled(option.id != current && !WeatherSources.isAvailable(option.id, in: available))
        }
        if !options.contains(where: { $0.id == current }) {
            Text(verbatim: current).tag(current)
        }
    }

    @ViewBuilder private func keyHints(_ c: WeatherConfig) -> some View {
        if c.providersAvailable != nil, let current = WeatherSources.provider(c.provider), let env = current.keyEnv,
           !WeatherSources.isAvailable(current.id, in: c.providersAvailable) {
            Label {
                Text("\(current.name) needs \(env) on the server, so there is no weather until it is set. Pick another provider to get weather now.",
                     comment: "Weather provider note: the chosen provider (e.g. Tomorrow.io), then the environment variable that holds its API key")
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .font(.callout)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(WeatherSources.providers.filter {
            c.providersAvailable != nil && $0.keyEnv != nil && $0.id != c.provider
                && !WeatherSources.isAvailable($0.id, in: c.providersAvailable)
        }) { option in
            Label {
                Text("To use \(option.name), set \(option.keyEnv ?? "") on the server and restart it.",
                     comment: "Weather provider hint: a provider name, then the environment variable that holds its API key")
            } icon: {
                Image(systemName: "key")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func sourceDetails(_ c: WeatherConfig) -> some View {
        let provider = WeatherSources.provider(c.provider)
        let model = c.provider == WeatherSources.openMeteo ? WeatherSources.openMeteoModel(c.openMeteoModel) : nil
        if provider != nil || model != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let provider { Text(provider.detail) }
                if let model { Text(model.detail) }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func locationFooter(_ model: ServerConfigModel<WeatherConfig>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if abs(model.draft.latitude) > 90 || abs(model.draft.longitude) > 180 {
                Label("Latitude runs from −90 to 90 and longitude from −180 to 180.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
            }
            if let locateError {
                Label(locateError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Button("Open Location Settings…") { openLocationSettings() }
            }
            SaveErrorFooter(error: model.saveError)
        }
    }

    @ViewBuilder private var locationAccess: some View {
        switch env.location.authStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            Label("Location access on", systemImage: "location.fill").foregroundStyle(.secondary)
        case .denied, .restricted:
            Label("Location access off", systemImage: "location.slash").foregroundStyle(.secondary)
        default:
            Label("Location access not set", systemImage: "location").foregroundStyle(.secondary)
        }
    }

    private func alertsSection(_ model: ServerConfigModel<WeatherConfig>) -> some View {
        @Bindable var model = model
        let c = model.draft
        return Section {
            StepperRow(title: "Refresh every", value: $model.draft.refreshMinutes,
                       range: (5...60).including(c.refreshMinutes), step: 5) { Text("\($0) min") }
            InfoToggle("Severe weather alert", isOn: $model.draft.severeAlert, info: .weatherSevereAlert,
                       requirement: weatherRequirement)
            StepperRow(title: "Air quality alert from", value: $model.draft.airPopupThreshold,
                       range: 0...200, step: 10) { n in n == 0 ? Text("Off") : Text("AQI \(n)") }
        } header: {
            Text("Updates and Alerts")
        } footer: {
            Text("European AQI: up to 20 good, 40 fair, 60 moderate, 80 poor, 100 very poor, above that extreme. The alert pops up once as the AQI crosses the level.")
        }
    }

    private func locate(quietly: Bool = false) async {
        locating = true
        locateError = nil
        defer { locating = false }
        do {
            let fix = try await env.location.current()
            if quietly, model.draft.latitude != 0 || model.draft.longitude != 0 { return }
            model.draft.latitude = (fix.latitude * 10000).rounded() / 10000
            model.draft.longitude = (fix.longitude * 10000).rounded() / 10000
            if let name = fix.name, !quietly || model.draft.locationName.isEmpty { model.draft.locationName = name }
        } catch where quietly {
            return
        } catch LocationService.LocationError.denied {
            locateError = "Location is off for Ember. Turn it on in System Settings › Privacy & Security › Location Services."
        } catch LocationService.LocationError.authorizationUnavailable {
            locateError = "macOS didn't ask for location access. Turn it on for Ember in System Settings › Privacy & Security › Location Services."
        } catch {
            locateError = "Couldn't find your location. Enter the coordinates instead."
        }
    }

    private func openLocationSettings() {
        openSystemSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    }
}

struct ClockWeatherAppPane: View {
    @Environment(AppEnvironment.self) private var env
    @State private var preview = PreviewModel()
    @AppStorage("weatherFold.icons") private var iconsExpanded = false

    private var model: ClockAppLens<ClockConfig.Weather> { env.clockWeather }

    private var weatherRequirement: SettingsInfoRequirement {
        !model.isLoaded ? .loading : .weatherOn
    }

    private var tileRequirement: SettingsInfoRequirement {
        !model.isLoaded ? .loading : (model.draft.enabled ? .currentConditionsOn : .weatherOn)
    }

    var body: some View {
        let model = model
        let draft = model.binding
        let c = model.draft
        Form {
            SourceLinkSection(source: .weather, isOff: model.isLoaded && !c.enabled)

            Section {
                VStack(alignment: .leading, spacing: 14) {
                    PanelPreview(title: "Current conditions",
                                 caption: "Condition icon, temperature and a strip for the next ^[\(c.forecastHours) hour](inflect: true), blue for cold to red for warm.",
                                 enabled: c.enabled && c.rotateInApps, frame: frame("weather"))
                    PanelPreview(title: "Hourly forecast",
                                 caption: "Bars whose height and color follow the temperature.",
                                 enabled: c.enabled && c.forecastTile, frame: frame("forecast"))
                    PanelPreview(title: "Air quality",
                                 caption: "European AQI in its scale color, with the next 24 hours below.",
                                 enabled: c.enabled && c.airTile, frame: frame("air"))
                }
                .settingsPreviewRow()
            } footer: {
                Text("Animated icons and rain or snow overlays appear on the clock only.")
            }

            LoadStateSection(isLoaded: model.isLoaded, error: model.loadError,
                             offMessage: "Weather is off on the server, or the server is too old.",
                             retry: { await model.load() })

            Group {
                tilesSection(draft, saveError: model.saveError)
                popupsSection(draft)
                if c.useNativeIcons || c.tileNativeIcons {
                    Section(isExpanded: $iconsExpanded) {
                        ForEach(Self.iconConditions, id: \.key) { row in
                            TextField(row.label, text: iconBinding(row.key), prompt: Text(verbatim: row.placeholder))
                        }
                        Text("IDs from the LaMetric icon gallery. Leave one empty to use Ember's default.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } header: {
                        Text("Native Icon IDs")
                    }
                }
            }
            .disabled(!model.isLoaded || !c.enabled)
        }
        .formStyle(.grouped)
        .autosaves(model)
        .previews(previewDraft, into: preview) { try await env.preview.fetchWeatherPreview($0) }
        .reloads { await model.load() }
    }

    private func tilesSection(_ draft: Binding<WeatherConfig>, saveError: FeedError?) -> some View {
        let c = draft.wrappedValue
        return Section {
            Toggle("Current conditions", isOn: draft.rotateInApps)
            Group {
                InfoToggle("Native animated icon", isOn: draft.tileNativeIcons, info: .weatherNativeTileIcon,
                           requirement: tileRequirement)
                InfoToggle("Moon phase at night", isOn: draft.moonPhase, info: .weatherMoonPhase, requirement: tileRequirement)
                InfoToggle("Rain and snow overlay", isOn: draft.overlay, info: .weatherOverlay, requirement: tileRequirement)
            }
            .disabled(!c.rotateInApps)
            Toggle("Hourly forecast", isOn: draft.forecastTile)
            StepperRow(title: "Hours ahead", value: draft.forecastHours,
                       range: 1...24) { Text("\($0) h") }
                .disabled(!c.rotateInApps && !c.forecastTile)
            Toggle("Air quality", isOn: draft.airTile)
        } header: {
            Text("Tiles")
        } footer: {
            SaveErrorFooter(error: saveError)
        }
    }

    private func popupsSection(_ draft: Binding<WeatherConfig>) -> some View {
        Section {
            Toggle("When conditions change", isOn: draft.popupOnChange)
            Toggle("Sunrise and sunset", isOn: draft.sunPopups)
            StepperRow(title: "Every", value: draft.popupIntervalMinutes,
                       range: (0...360).including(draft.wrappedValue.popupIntervalMinutes), step: 30,
                       info: .weatherPopupInterval, requirement: weatherRequirement) { m in
                m == 0 ? Text("Off") : Text(verbatim: DurationText.minutes(m))
            }
            StepperRow(title: "Show for", value: draft.popupDurationSeconds,
                       range: (5...120).including(draft.wrappedValue.popupDurationSeconds), step: 5) { Text("\($0) s") }
            InfoToggle("Native icons in popups", isOn: draft.useNativeIcons, info: .weatherNativePopupIcons,
                       requirement: weatherRequirement)
        } header: {
            Text("Popups")
        } footer: {
            Text("Severe weather and air quality alerts are set in Sources › Weather; the severe weather sound in Clock › Sounds.")
        }
    }

    static let iconConditions: [(key: String, label: LocalizedStringKey, placeholder: String)] = [
        ("clear", "Clear", "1338"),
        ("clouds", "Clouds", "2286"),
        ("fog", "Fog", "17056"),
        ("rain", "Rain", "72"),
        ("snow", "Snow", "2289"),
        ("storm", "Storm", "11428"),
    ]

    private func iconBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { model.draft.iconIds[key] ?? "" },
            set: { v in
                let t = v.trimmingCharacters(in: .whitespaces)
                var d = model.draft
                d.iconIds[key] = t.isEmpty ? nil : t
                model.draft = d
            })
    }

    private func frame(_ card: String) -> CardFrame? { preview.frame(card) }

    private var previewDraft: WeatherPreviewDraft {
        var draft = WeatherPreviewDraft(model.draft)
        draft.rotateInApps = true
        draft.forecastTile = true
        draft.airTile = true
        return draft
    }
}
