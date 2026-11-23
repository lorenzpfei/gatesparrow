import Foundation

struct AirportInfo: Decodable, Identifiable, Hashable {
    var iata: String
    var icao: String?
    var name: String
    var city: String
    var country: String
    var cc: String?

    var id: String { iata }

    var flag: String? {
        guard let cc, cc.count == 2 else { return nil }
        let scalars = cc.uppercased().unicodeScalars.compactMap { Unicode.Scalar(127_397 + $0.value) }
        return String(String.UnicodeScalarView(scalars))
    }
}

enum AirportDirectory {
    private static let all: [AirportInfo] = {
        guard let url = Bundle.main.url(forResource: "airports", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode([AirportInfo].self, from: data)) ?? []
    }()

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func airport(_ iata: String) -> AirportInfo? {
        all.first { $0.iata == iata }
    }

    static func suggestions(for query: String, limit: Int = 6) -> [AirportInfo] {
        let needle = folded(query.trimmingCharacters(in: .whitespaces))
        guard needle.count >= 2, !needle.contains(where: \.isNumber) else { return [] }
        let code = all.filter { folded($0.iata) == needle }
        let city = all.filter { folded($0.city).hasPrefix(needle) }
        let name = all.filter { folded($0.name).split(separator: " ").contains { $0.hasPrefix(needle) } }
        var seen = Set<String>()
        return (code + city + name).filter { seen.insert($0.iata).inserted }.prefix(limit).map { $0 }
    }
}
