import CoreLocation
import LinkPresentation
import SwiftUI
import UIKit

struct Stay: Decodable, Identifiable, Hashable {
    var id: Int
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
    var hasImage: Bool

    var checkInDate: Date? { StayDay.date(checkIn) }
    var checkOutDate: Date? { StayDay.date(checkOut) }

    var nights: Int {
        guard let start = checkInDate, let end = checkOutDate else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0)
    }

    var isPast: Bool { checkOut < StayDay.string(.now) }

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
    var imageUrl: String?
    var imageBase64: String?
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

    static func redirects(from url: URL) async -> [URL] {
        let recorder = RedirectRecorder()
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        let final = try? await URLSession.shared.data(for: request, delegate: recorder).1.url
        return [url] + recorder.urls + [final].compactMap { $0 }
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

nonisolated final class RedirectRecorder: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URL] = []

    var urls: [URL] { lock.withLock { recorded } }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        if let url = request.url { lock.withLock { recorded.append(url) } }
        return request
    }
}

nonisolated enum DeviceLinkPreview {
    static func fetch(_ url: URL) async -> (title: String?, image: Data?) {
        let provider = LPMetadataProvider()
        provider.timeout = 12
        return await withCheckedContinuation { continuation in
            provider.startFetchingMetadata(for: url) { metadata, _ in
                let title = metadata?.title
                guard let item = metadata?.imageProvider, item.canLoadObject(ofClass: UIImage.self) else {
                    continuation.resume(returning: (title, nil))
                    return
                }
                item.loadObject(ofClass: UIImage.self) { object, _ in
                    continuation.resume(returning: (title, (object as? UIImage).flatMap(uploadJPEG)))
                }
            }
        }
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
    var countryCode: String?
}

nonisolated enum StayGeocoder {
    static func place(address: String?, latitude: Double?, longitude: Double?) async -> StayPlace? {
        let geocoder = CLGeocoder()
        return await withCheckedContinuation { continuation in
            let handler: @Sendable ([CLPlacemark]?, (any Error)?) -> Void = { placemarks, _ in
                let placemark = placemarks?.first
                continuation.resume(returning: placemark.map {
                    StayPlace(latitude: $0.location?.coordinate.latitude, longitude: $0.location?.coordinate.longitude, city: $0.locality, countryCode: $0.isoCountryCode)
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
final class StayImageCache {
    static let shared = StayImageCache()
    private var images: [Int: UIImage] = [:]

    func cached(_ id: Int) -> UIImage? { images[id] }

    func load(_ stay: Stay, client: APIClient) async -> UIImage? {
        if let image = images[stay.id] { return image }
        guard stay.hasImage, let data = try? await client.stayImage(id: stay.id), let image = UIImage(data: data) else { return nil }
        images[stay.id] = image
        return image
    }

    func forget(_ id: Int) { images[id] = nil }
}

struct StayImage: View {
    let stay: Stay
    @Environment(FlightStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Palette.accentSoft)
            .overlay {
                if let image = image ?? StayImageCache.shared.cached(stay.id) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "bed.double.fill").foregroundStyle(Palette.inkSecondary)
                }
            }
            .clipped()
            .task(id: stay.id) {
                guard let client = store.client else { return }
                image = await StayImageCache.shared.load(stay, client: client)
            }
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
                HStack(spacing: 4) {
                    Image(systemName: "bed.double.fill")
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
