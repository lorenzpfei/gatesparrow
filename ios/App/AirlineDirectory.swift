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

    private static let index: [(airline: Airline, code: String, name: String, words: [Substring])] = all.map {
        let name = folded($0.name)
        return ($0, folded($0.iata), name, name.split(separator: " "))
    }

    private static let names: [String: String] = Dictionary(all.map { ($0.iata, $0.name) }, uniquingKeysWith: { first, _ in first })

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    static func name(for iata: String) -> String? {
        names[iata]
    }

    static func suggestions(for query: String, limit: Int = 6) -> [Airline] {
        let needle = folded(query.trimmingCharacters(in: .whitespaces))
        guard needle.count >= 2, !needle.contains(where: \.isNumber) else { return [] }
        var result: [Airline] = []
        var seen = Set<String>()
        let passes: [((airline: Airline, code: String, name: String, words: [Substring])) -> Bool] = [
            { $0.code == needle },
            { $0.name.hasPrefix(needle) },
            { $0.words.contains { $0.hasPrefix(needle) } },
        ]
        for matches in passes {
            for entry in index where matches(entry) && seen.insert(entry.airline.id).inserted {
                result.append(entry.airline)
                if result.count == limit { return result }
            }
        }
        return result
    }
}
