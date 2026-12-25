import CoreLocation
import SwiftUI
import UIKit

struct Stay: Decodable, Identifiable, Hashable {
    var id: Int
    var ownerId: Int?
    var shared: Bool?
    var name: String
    var url: String?
    var provider: String?
    var address: String?
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var checkIn: String
    var checkOut: String
    var checkInTime: String?
    var checkOutTime: String?
    var directions: String?
    var checkInNotes: String?
    var hasImage: Bool

    var checkInDate: Date? { StayDay.date(checkIn) }
    var checkOutDate: Date? { StayDay.date(checkOut) }

    var nights: Int {
        guard let start = checkInDate, let end = checkOutDate else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0)
    }

    var isPast: Bool { checkOut < StayDay.string(.now) }

    var imageKey: String { "stay_\(id)" }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct StayPreview: Decodable {
    var provider: String
    var url: String
    var name: String?
    var city: String?
    var address: String?
    var latitude: Double?
    var longitude: Double?
    var checkIn: String?
    var checkOut: String?
    var imageUrl: String?
}

struct StayDraft: Encodable {
    var name: String
    var url: String?
    var provider: String?
    var address: String?
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var checkIn: String
    var checkOut: String
    var checkInTime: String?
    var checkOutTime: String?
    var directions: String?
    var checkInNotes: String?
    var imageUrl: String?
    var imageBase64: String?
    var tripId: Int?
}

enum StayDay {
    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func string(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    static func time(_ text: String?) -> Date? {
        guard let parts = text?.split(separator: ":").compactMap({ Int($0) }), parts.count == 2 else { return nil }
        return Calendar.current.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: parts[0], minute: parts[1]))
    }

    static func timeString(_ date: Date?) -> String? {
        guard let date else { return nil }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func range(_ stay: Stay) -> String {
        guard let start = stay.checkInDate, let end = stay.checkOutDate else { return stay.checkIn }
        return (start..<end).formatted(.interval.day().month(.abbreviated))
    }
}

enum StayLinks {
    static func firstURL(in text: String) -> URL? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, range: range)?.url
    }

    static func isStayLink(_ text: String) -> Bool {
        guard let host = firstURL(in: text)?.host()?.lowercased() else { return false }
        return host == "abnb.me" || host.contains("airbnb.") || host == "booking.com" || host.hasSuffix(".booking.com")
    }

    static func dates(in url: URL) -> (checkIn: Date, checkOut: Date)? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (names: [String]) in items.first { names.contains($0.name) }?.value.flatMap(StayDay.date) }
        guard let checkIn = value(["checkin", "check_in"]), let checkOut = value(["checkout", "check_out"]) else { return nil }
        return (checkIn, checkOut)
    }

    static func bookingHotelPage(in url: URL) -> (url: URL, slugName: String)? {
        guard url.host()?.hasSuffix("booking.com") == true,
              let match = url.path().firstMatch(of: #/^(?:/app_link)?(/hotel/[a-z]{2}/([^./]+)[^/]*\.html)$/#),
              let page = URL(string: "https://www.booking.com\(match.1)")
        else { return nil }
        let slug = match.2.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return (page, slug)
    }
}

nonisolated enum StayPhoto {
    static func download(_ url: URL) async -> Data? {
        guard let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let image = UIImage(data: result.0)
        else { return nil }
        return uploadJPEG(image)
    }

    static func uploadJPEG(_ image: UIImage) -> Data? {
        let longest = max(image.size.width, image.size.height)
        let scale = min(1, 1200 / max(longest, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.75)
    }
}

nonisolated struct StayPlace: Sendable {
    var latitude: Double?
    var longitude: Double?
    var city: String?
    var postalCode: String?
    var countryCode: String?
    var timeZone: String?
}

nonisolated enum StayGeocoder {
    static func place(address: String?, latitude: Double?, longitude: Double?) async -> StayPlace? {
        let geocoder = CLGeocoder()
        return await withCheckedContinuation { continuation in
            let handler: @Sendable ([CLPlacemark]?, (any Error)?) -> Void = { placemarks, _ in
                let placemark = placemarks?.first
                continuation.resume(returning: placemark.map {
                    StayPlace(latitude: $0.location?.coordinate.latitude, longitude: $0.location?.coordinate.longitude, city: $0.locality, postalCode: $0.postalCode, countryCode: $0.isoCountryCode, timeZone: $0.timeZone?.identifier)
                })
            }
            if let address, !address.isEmpty {
                geocoder.geocodeAddressString(address, completionHandler: handler)
            } else if let latitude, let longitude {
                geocoder.reverseGeocodeLocation(CLLocation(latitude: latitude, longitude: longitude), completionHandler: handler)
            } else {
                continuation.resume(returning: nil)
            }
        }
    }
}

@MainActor
final class ImageCache {
    static let shared = ImageCache()
    private var images: [String: UIImage] = [:]

    func cached(_ key: String) -> UIImage? {
        if let image = images[key] { return image }
        guard let data = OfflineCache.read("\(key).jpg"), let image = UIImage(data: data) else { return nil }
        images[key] = image
        return image
    }

    func load(_ key: String, fetch: () async throws -> Data) async -> UIImage? {
        if let image = cached(key) { return image }
        guard let data = try? await fetch(), let image = UIImage(data: data) else { return nil }
        images[key] = image
        OfflineCache.write(data, "\(key).jpg")
        return image
    }

    func forget(_ key: String) {
        images[key] = nil
        OfflineCache.remove("\(key).jpg")
    }
}

struct CachedImage: View {
    let key: String
    let isAvailable: Bool
    var symbol = "photo"
    let fetch: (APIClient) async throws -> Data
    @Environment(FlightStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Palette.accentSoft)
            .overlay {
                if let image = image ?? ImageCache.shared.cached(key) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: symbol).foregroundStyle(Palette.inkSecondary)
                }
            }
            .clipped()
            .task(id: key) {
                guard isAvailable, let client = store.client else { return }
                image = await ImageCache.shared.load(key) { try await fetch(client) }
            }
    }
}

struct StayImage: View {
    let stay: Stay

    var body: some View {
        CachedImage(key: stay.imageKey, isAvailable: stay.hasImage, symbol: "bed.double.fill") { try await $0.stayImage(id: stay.id) }
    }
}

struct StayRow: View {
    let stay: Stay

    var body: some View {
        HStack(spacing: 12) {
            StayImage(stay: stay)
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(stay.name).font(.headline).lineLimit(2)
                if let city = stay.city {
                    Text(city).font(.subheadline).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                }
                HStack(spacing: 5) {
                    ProviderIcon(provider: stay.provider)
                    Text(verbatim: StayDay.range(stay))
                    Text("stay.nights \(stay.nights)")
                }
                .font(.subheadline)
                .foregroundStyle(Palette.inkSecondary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }
}

enum TripItem: Identifiable {
    case flight(Flight)
    case stay(Stay)

    var id: String {
        switch self {
        case .flight(let flight): "flight-\(flight.id)"
        case .stay(let stay): "stay-\(stay.id)"
        }
    }

    var day: String {
        switch self {
        case .flight(let flight): flight.date
        case .stay(let stay): stay.checkIn
        }
    }

    static func merged(flights: [Flight], stays: [Stay], descending: Bool = false) -> [TripItem] {
        (flights.map(TripItem.flight) + stays.map(TripItem.stay))
            .enumerated()
            .sorted { a, b in
                guard a.element.day != b.element.day else { return a.offset < b.offset }
                return descending ? a.element.day > b.element.day : a.element.day < b.element.day
            }
            .map(\.element)
    }
}

@MainActor
enum ProviderIcons {
    private static var images: [String: UIImage] = [:]
    private static let sources: [String: [String]] = [
        "airbnb": [
            "https://a0.muscache.com/airbnb/static/icons/apple-touch-icon-180x180-bcbe0e3960cd084eb8eaf1353cf3c730.png",
            "https://www.airbnb.com/favicon.ico",
        ],
        "booking": ["https://www.booking.com/apple-touch-icon.png"],
    ]

    private static func file(_ provider: String) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appending(path: "provider-\(provider).png")
    }

    static func cached(_ provider: String) -> UIImage? {
        if let image = images[provider] { return image }
        guard let file = file(provider), let image = UIImage(contentsOfFile: file.path(percentEncoded: false)) else { return nil }
        images[provider] = image
        return image
    }

    static func load(_ provider: String) async -> UIImage? {
        if let image = cached(provider) { return image }
        for source in sources[provider] ?? [] {
            guard let url = URL(string: source),
                  let result = try? await URLSession.shared.data(from: url),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: result.0)
            else { continue }
            images[provider] = image
            if let file = file(provider), let png = image.pngData() { try? png.write(to: file, options: .atomic) }
            return image
        }
        return nil
    }
}

struct ProviderIcon: View {
    let provider: String?
    var size: CGFloat = 16
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image ?? provider.flatMap(ProviderIcons.cached) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
                    .accessibilityLabel(Text(verbatim: provider == "airbnb" ? "Airbnb" : "Booking.com"))
            } else {
                Image(systemName: "bed.double.fill")
            }
        }
        .task(id: provider) {
            guard let provider, image == nil else { return }
            image = await ProviderIcons.load(provider)
        }
    }
}
