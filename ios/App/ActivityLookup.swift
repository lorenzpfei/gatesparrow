import CoreLocation
import LinkPresentation
import MapKit
import UIKit
import UniformTypeIdentifiers

nonisolated enum ActivityPage {
    struct Page: Sendable {
        var url: URL
        var html: String
    }

    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let limit = 2_000_000

    static func load(_ url: URL) async -> Page? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue(Locale.preferredLanguages.prefix(3).joined(separator: ", "), forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200
        else { return nil }
        return Page(url: http.url ?? url, html: decode(data.prefix(limit), charset: http.textEncodingName))
    }

    static func decode(_ data: Data, charset: String?) -> String {
        let declared = charset ?? declaredCharset(in: data)
        if let encoding = declared.flatMap(encoding(named:)), encoding != .utf8,
           let text = String(data: data, encoding: encoding) {
            return text
        }
        let text = String(decoding: data, as: UTF8.self)
        if declared == nil, text.dropLast(4).contains("\u{FFFD}"), let latin = String(data: data, encoding: .windowsCP1252) { return latin }
        return text
    }

    private static func declaredCharset(in data: Data) -> String? {
        let head = String(decoding: data.prefix(4096), as: UTF8.self)
        return head.firstMatch(of: #/(?i)<meta[^>]+charset\s*=\s*["']?([A-Za-z0-9_:.\-]+)/#).map { String($0.1) }
    }

    private static func encoding(named name: String) -> String.Encoding? {
        let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard encoding != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
    }
}

@MainActor
enum LinkMetadata {
    struct Result: Sendable {
        var title: String?
        var image: Data?
    }

    static func load(_ url: URL) async -> Result {
        let provider = LPMetadataProvider()
        provider.timeout = 10
        guard let metadata = try? await provider.startFetchingMetadata(for: url) else { return Result() }
        guard let imageProvider = metadata.imageProvider else { return Result(title: metadata.title) }
        let image = await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            _ = imageProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data.flatMap { UIImage(data: $0) }.flatMap { StayPhoto.uploadJPEG($0) })
            }
        }
        return Result(title: metadata.title, image: image)
    }
}

nonisolated enum PlaceSearch {
    struct Match: Sendable {
        var address: String?
        var city: String?
        var postalCode: String?
        var countryCode: String?
        var latitude: Double
        var longitude: Double
        var timeZone: String?

        func distance(to point: CLLocationCoordinate2D) -> CLLocationDistance {
            CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
        }

        func fits(_ address: String) -> Bool {
            PlaceSearch.place(postalCode: postalCode, city: city, fits: address)
        }
    }

    static func place(postalCode: String?, city: String?, fits address: String) -> Bool {
        let codes = address.matches(of: #/\b\d{5}\b/#).map { String($0.output) }
        guard !codes.isEmpty else { return true }
        if let postalCode, codes.contains(postalCode.filter(\.isNumber)) { return true }
        return city.map { !$0.isEmpty && address.localizedStandardContains($0) } ?? false
    }

    static func first(_ query: String, near center: CLLocationCoordinate2D?, within radius: CLLocationDistance = 300_000, orUpTo limit: CLLocationDistance = 2_000_000) async -> Match? {
        let matches = await search(query, near: center, types: [.pointOfInterest, .address])
        guard let center else { return matches.first }
        let inside = { (candidates: [Match], distance: CLLocationDistance) in candidates.first { $0.distance(to: center) <= distance } }
        if let match = inside(matches, radius) { return match }
        if let match = inside(await search(query, near: center, types: [.pointOfInterest]), radius) { return match }
        return inside(matches, max(radius, limit))
    }

    private static func search(_ query: String, near center: CLLocationCoordinate2D?, types: MKLocalSearch.ResultType) async -> [Match] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = types
        if let center {
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 200_000, longitudinalMeters: 200_000)
        }
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems.map { item in
            let placemark = item.placemark
            return Match(
                address: placemark.title,
                city: placemark.locality,
                postalCode: placemark.postalCode,
                countryCode: placemark.isoCountryCode,
                latitude: placemark.coordinate.latitude,
                longitude: placemark.coordinate.longitude,
                timeZone: item.timeZone?.identifier
            )
        }
    }
}

extension TripContents {
    func searchCenter(on date: Date) -> CLLocationCoordinate2D? {
        let day = StayDay.string(date)
        let located = stays.filter { $0.latitude != nil && $0.longitude != nil }
        guard let stay = located.first(where: { $0.checkIn <= day && day < $0.checkOut }) ?? located.first,
              let latitude = stay.latitude, let longitude = stay.longitude
        else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
