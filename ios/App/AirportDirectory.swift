import Foundation

struct AirportInfo: Decodable, Identifiable, Hashable {
    var iata: String
    var icao: String?
    var name: String
    var city: String
    var country: String
    var cc: String?
    var lat: Double?
    var lon: Double?

    var id: String { iata }

    var place: Place? {
        guard let lat, let lon else { return nil }
        return Place(latitude: lat, longitude: lon)
    }

    var flagImageName: String? {
        cc.map { "flag-\($0.lowercased())" }
    }
}

enum AirportDirectory {
    private struct Entry {
        let airport: AirportInfo
        let code: String
        let city: String
        let words: [Substring]
    }

    private static let all: [AirportInfo] = {
        guard let url = Bundle.main.url(forResource: "airports", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode([AirportInfo].self, from: data)) ?? []
    }()

    private static let index: [Entry] = all.map {
        Entry(airport: $0, code: folded($0.iata), city: folded($0.city), words: folded($0.name).split(separator: " "))
    }

    private static let byCode: [String: AirportInfo] = Dictionary(all.map { ($0.iata, $0) }, uniquingKeysWith: { first, _ in first })

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func airport(_ iata: String) -> AirportInfo? {
        byCode[iata]
    }

    static func suggestions(for query: String, limit: Int = 6) -> [AirportInfo] {
        let needle = folded(query.trimmingCharacters(in: .whitespaces))
        guard needle.count >= 2, !needle.contains(where: \.isNumber) else { return [] }
        var result: [AirportInfo] = []
        var seen = Set<String>()
        let passes: [(Entry) -> Bool] = [
            { $0.code == needle },
            { $0.city.hasPrefix(needle) },
            { $0.words.contains { $0.hasPrefix(needle) } },
        ]
        for matches in passes {
            for entry in index where matches(entry) && seen.insert(entry.airport.iata).inserted {
                result.append(entry.airport)
                if result.count == limit { return result }
            }
        }
        return result
    }
}
