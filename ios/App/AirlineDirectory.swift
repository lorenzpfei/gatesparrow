import Foundation

struct Airline: Decodable, Identifiable {
    var iata: String
    var name: String

    var id: String { "\(iata)-\(name)" }
}

enum AirlineDirectory {
    private static let all: [Airline] = {
        guard let url = Bundle.main.url(forResource: "airlines", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [] }
        return (try? JSONDecoder().decode([Airline].self, from: data)) ?? []
    }()

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func name(for iata: String) -> String? {
        all.first { $0.iata == iata }?.name
    }

    static func suggestions(for query: String, limit: Int = 6) -> [Airline] {
        let needle = folded(query.trimmingCharacters(in: .whitespaces))
        guard needle.count >= 2, !needle.contains(where: \.isNumber) else { return [] }
        let code = all.filter { folded($0.iata) == needle }
        let prefix = all.filter { folded($0.name).hasPrefix(needle) }
        let word = all.filter { folded($0.name).split(separator: " ").contains { $0.hasPrefix(needle) } }
        var seen = Set<String>()
        return (code + prefix + word).filter { seen.insert($0.id).inserted }.prefix(limit).map { $0 }
    }
}
