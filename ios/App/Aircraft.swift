import Foundation
import SwiftUI
import UIKit

enum AircraftTypes {
    private static let names: [String: String] = {
        guard let url = Bundle.main.url(forResource: "aircraft-types", withExtension: "json"),
              let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    static func name(for code: String) -> String? { names[code] }
}

enum SeatPosition {
    case window, aisle, middle

    var label: LocalizedStringResource {
        switch self {
        case .window: "seat.window"
        case .aisle: "seat.aisle"
        case .middle: "seat.middle"
        }
    }

    static func of(_ seat: String, aircraftType: String?) -> SeatPosition? {
        guard let type = aircraftType, let letter = seat.last else { return nil }
        let threeAbreast = ["A31", "A32", "A19N", "A20N", "A21N", "B73", "B37M", "B38M", "B39M", "B3XM", "B75"]
        let twoThree = ["BCS1", "BCS3"]
        let twoAbreast = ["E17", "E19", "E29", "E75", "CRJ", "AT4", "AT7"]
        if threeAbreast.contains(where: { type.hasPrefix($0) }) {
            switch letter {
            case "A", "F": return .window
            case "C", "D": return .aisle
            case "B", "E": return .middle
            default: return nil
            }
        }
        if twoThree.contains(type) {
            switch letter {
            case "A", "F": return .window
            case "C", "D": return .aisle
            case "E": return .middle
            default: return nil
            }
        }
        if twoAbreast.contains(where: { type.hasPrefix($0) }) {
            switch letter {
            case "A", "F": return .window
            case "C", "D": return .aisle
            default: return nil
            }
        }
        return nil
    }
}

struct AircraftPhoto: Decodable {
    struct Image: Decodable {
        var src: URL
    }

    var thumbnailLarge: Image
    var link: URL
    var photographer: String
    var image: UIImage?

    enum CodingKeys: String, CodingKey {
        case thumbnailLarge = "thumbnail_large"
        case link, photographer
    }
}

enum AircraftPhotoLoader {
    private struct Response: Decodable { var photos: [AircraftPhoto] }
    private static var cache: [String: AircraftPhoto] = [:]

    static func photo(for registration: String) async -> AircraftPhoto? {
        if let cached = cache[registration] ?? stored(registration) {
            cache[registration] = cached
            return cached
        }
        guard let encoded = registration.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.planespotters.net/pub/photos/reg/\(encoded)")
        else { return nil }
        var request = URLRequest(url: url)
        request.setValue("GateSparrow/1.0 (+https://github.com/lorenzpfei)", forHTTPHeaderField: "User-Agent")
        guard let result = try? await URLSession.shared.data(for: request),
              var photo = try? JSONDecoder().decode(Response.self, from: result.0).photos.first,
              let imageData = try? await URLSession.shared.data(from: photo.thumbnailLarge.src).0,
              let image = UIImage(data: imageData)
        else { return nil }
        photo.image = image
        OfflineCache.write(result.0, "aircraft_\(registration).json")
        OfflineCache.write(imageData, "aircraft_\(registration).jpg")
        cache[registration] = photo
        return photo
    }

    private static func stored(_ registration: String) -> AircraftPhoto? {
        guard let json = OfflineCache.read("aircraft_\(registration).json"),
              var photo = try? JSONDecoder().decode(Response.self, from: json).photos.first,
              let imageData = OfflineCache.read("aircraft_\(registration).jpg"),
              let image = UIImage(data: imageData)
        else { return nil }
        photo.image = image
        return photo
    }
}
