//
//  WeatherCitySearch.swift
//  Notchyard
//
//  City search for weather without location access, through Open-Meteo's geocoding API
//  (no account or key). Only the typed city name is sent.
//

import Defaults
import Foundation

/// Where the weather comes from: the Mac's location (asks for Location access) or a city the
/// user picks (no permission needed).
enum WeatherLocationSource: String, CaseIterable, Identifiable, Defaults.Serializable {
    case currentLocation
    case city

    var id: String { rawValue }

    var title: String {
        switch self {
        case .currentLocation: String(localized: "My location", comment: "Weather location source")
        case .city: String(localized: "A city I choose", comment: "Weather location source")
        }
    }
}

enum OpenMeteoGeocoding {
    private struct Response: Decodable {
        struct Result: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let admin1: String?
            let timezone: String?
        }

        let results: [Result]?
    }

    static func searchURL(for query: String, language: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: language),
            URLQueryItem(name: "format", value: "json"),
        ]
        return components?.url
    }

    /// Places in a geocoding response; an empty list when nothing matched.
    static func places(from data: Data) throws -> [CalendarPlace] {
        let response = try JSONDecoder().decode(Response.self, from: data)
        return (response.results ?? []).map { result in
            let detail = [result.admin1, result.country]
                .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0 != result.name }
                .joined(separator: ", ")
            return CalendarPlace(
                name: result.name,
                detail: detail,
                latitude: result.latitude,
                longitude: result.longitude,
                timeZoneIdentifier: result.timezone ?? ""
            )
        }
    }

    static func search(_ query: String) async throws -> [CalendarPlace] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        guard let url = searchURL(for: query, language: language) else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try places(from: data)
    }
}

extension Defaults.Keys {
    static let weatherLocationSource = Key<WeatherLocationSource>("weatherLocationSource", default: .currentLocation)
    /// The city picked for weather when the source is `.city`.
    static let weatherCity = Key<CalendarPlace?>("weatherCity", default: nil)
}
