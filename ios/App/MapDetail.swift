import Foundation

nonisolated enum MapDetail {
    struct Shape: Sendable {
        let points: [SIMD3<Double>]
        let center: SIMD3<Double>
        let spread: Double

        init(deltas: [Int]) {
            var x = 0, y = 0
            points = stride(from: 0, to: deltas.count - 1, by: 2).map {
                x += deltas[$0]
                y += deltas[$0 + 1]
                return MapDetail.vector(x, y)
            }
            let sum = points.reduce(SIMD3<Double>(), +)
            let center = sum / max((sum * sum).sum().squareRoot(), 1e-9)
            self.center = center
            spread = acos(max(-1, points.reduce(1) { min($0, ($1 * center).sum()) }))
        }
    }

    struct Lake: Sendable {
        let zoom: Double
        let labelZoom: Double?
        let name: String?
        let rings: [Shape]
    }

    struct River: Sendable {
        let zoom: Double
        let lines: [Shape]
    }

    struct City: Sendable {
        let zoom: Double
        let name: String
        let point: SIMD3<Double>
    }

    struct Contents: Sendable {
        let land: [Shape]
        let lakes: [Lake]
        let rivers: [River]
        let cities: [City]
    }

    static let contents: Contents? = {
        struct Raw: Decodable {
            struct Lake: Decodable { let zoom: Double, label: Double?, en: String?, de: String?, rings: [[Int]] }
            struct River: Decodable { let zoom: Double, lines: [[Int]] }
            struct City: Decodable { let zoom: Double, at: [Int], en: String, de: String? }
            let land: [[Int]], lakes: [Lake], rivers: [River], cities: [City]
        }
        guard let url = Bundle.main.url(forResource: "map-detail", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(Raw.self, from: data)
        else { return nil }
        let isGerman = Bundle.main.preferredLocalizations.first == "de"
        return Contents(
            land: raw.land.map(Shape.init),
            lakes: raw.lakes.map { Lake(zoom: $0.zoom, labelZoom: $0.label, name: isGerman ? $0.de ?? $0.en : $0.en, rings: $0.rings.map(Shape.init)) },
            rivers: raw.rivers.map { River(zoom: $0.zoom, lines: $0.lines.map(Shape.init)) },
            cities: raw.cities.map { City(zoom: $0.zoom, name: isGerman ? $0.de ?? $0.en : $0.en, point: vector($0.at[0], $0.at[1])) }
        )
    }()

    private static func vector(_ x: Int, _ y: Int) -> SIMD3<Double> {
        let lon = Double(x) * .pi / 18000, lat = Double(y) * .pi / 18000
        return [cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat)]
    }
}
