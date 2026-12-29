//
//  WeatherSettingsView.swift
//  boringNotch
//
//  Weather settings from PR 1349, moved out of the old single-file SettingsView.
//

import Defaults
import SwiftUI

struct WeatherSettings: View {
    @ObservedObject private var weatherManager = WeatherManager.shared
    @Default(.showWeather) var showWeather: Bool
    @Default(.weatherLocationSource) private var source
    @Default(.weatherCity) private var city
    @State private var query = ""
    @State private var results: [CalendarPlace] = []
    @State private var searching = false
    @State private var searchError: String?

    var body: some View {
        Form {
            Section {
                Defaults.Toggle(key: .showWeather) {
                    Text("Show weather")
                }
                .settingsSearchAnchor(SearchKey.showWeather)
                Picker("Weather for", selection: $source) {
                    ForEach(WeatherLocationSource.allCases) { source in
                        Text(source.title).tag(source)
                    }
                }
                .settingsSearchAnchor(SearchKey.source)
                .disabled(!showWeather)
            } footer: {
                Text("Weather comes from Open-Meteo (no account needed). With “My location”, macOS asks for Location access when you turn weather on. With a city you choose, Notchyard never asks for your location; only the city's coordinates are sent.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
            }

            if source == .city {
                citySection
            } else {
                locationSection
            }

            if let weather = weatherManager.currentWeather {
                Section(header: Text("Current Weather")) {
                    HStack {
                        Text("Location")
                        Spacer()
                        Text(weather.location)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Temperature")
                        Spacer()
                        Text(weather.temperatureString)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Condition")
                        Spacer()
                        Text(weather.condition)
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Last Updated")
                        Spacer()
                        Text(weather.lastUpdated, style: .relative)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accentColor(.effectiveAccent)
        .navigationTitle("Weather")
        .onAppear {
            // Only reads the permission; asking happens when weather is turned on.
            weatherManager.refreshAuthorizationStatus()
        }
    }

    private var citySection: some View {
        Section(header: Text("City")) {
            if let city {
                HStack {
                    Label(city.displayName, systemImage: "mappin.and.ellipse")
                    Spacer()
                    Button("Clear") { self.city = nil }
                }
            }
            HStack {
                TextField("Search for a city", text: $query)
                    .onSubmit(search)
                    .settingsSearchAnchor(SearchKey.city)
                Button("Search", action: search)
                    .disabled(query.trimmingCharacters(in: .whitespaces).count < 2 || searching)
            }
            if searching {
                ProgressView().controlSize(.small)
            }
            if let searchError {
                Text(searchError).foregroundStyle(.red).font(.caption)
            }
            ForEach(results, id: \.displayName) { place in
                Button {
                    city = place
                    results = []
                    query = ""
                } label: {
                    HStack {
                        Text(place.name)
                        Text(place.detail).foregroundStyle(.secondary)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(!showWeather)
    }

    private var locationSection: some View {
        Section(header: Text("Location Access")) {
            switch weatherManager.locationAuthorizationStatus {
            case .notDetermined:
                Text("macOS asks for Location access when you turn on “Show weather”. You can choose a city instead.")
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.leading)
            case .denied, .restricted:
                Text("Location access is denied. Enable it in System Settings, or choose a city instead.")
                    .foregroundColor(.red)
                Button("Open Location Settings") {
                    if let settingsURL = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"
                    ) {
                        NSWorkspace.shared.open(settingsURL)
                    }
                }
            default:
                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("Location access granted")
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func search() {
        let text = query
        searching = true
        searchError = nil
        Task {
            do {
                let places = try await OpenMeteoGeocoding.search(text)
                results = places
                if places.isEmpty { searchError = String(localized: "No city found.") }
            } catch {
                searchError = error.localizedDescription
            }
            searching = false
        }
    }
}

extension WeatherSettings {
    enum SearchKey: String, SettingsSearchKey {
        case showWeather
        case source
        case city

        static let tab = SettingsTab.weather

        var definition: SettingsSearchDefinition<Self> {
            switch self {
            case .showWeather: .init("Show weather", section: "Weather")
            case .source: .init("Weather for", section: "Weather", keywords: ["location", "city"])
            case .city: .init("Search for a city", section: "City", keywords: ["location", "weather"])
            }
        }
    }
}
