import CoreLocation
import LinkPresentation
import MapKit
import SwiftUI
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

    static func isMap(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return host == "maps.apple.com" || host == "consent.google.com" || host == "maps.app.goo.gl"
            || (host.contains("google.") && (host.hasPrefix("maps.") || url.path().hasPrefix("/maps")))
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
            PlaceSearch.place(postalCode: postalCode, city: city, countryCode: countryCode, fits: address)
        }
    }

    static func place(postalCode: String?, city: String?, countryCode: String?, fits address: String) -> Bool {
        let named = countries(in: address)
        if let countryCode, !named.isEmpty, !named.contains(countryCode.uppercased()) { return false }
        let codes = address.matches(of: #/\b\d{5}\b/#).map { String($0.output) }
        guard !codes.isEmpty else { return true }
        if let postalCode, codes.contains(postalCode.filter(\.isNumber)) { return true }
        return city.map { !$0.isEmpty && address.localizedStandardContains($0) } ?? false
    }

    private static func countries(in address: String) -> Set<String> {
        guard let last = address.split(whereSeparator: { $0 == "," || $0.isNewline }).last?.trimmingCharacters(in: .whitespaces), !last.isEmpty else { return [] }
        let locales = ["en", "de", "es", "fr", "it", "pt"].map(Locale.init(identifier:)) + [.current]
        return Set(Locale.Region.isoRegions.map(\.identifier).filter { code in
            locales.contains { $0.localizedString(forRegionCode: code)?.compare(last, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        })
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

struct FarPlace: Equatable {
    let distance: String
    let anchor: String

    private init?(_ place: Place, from anchors: [(name: String, place: Place)], beyond limit: CLLocationDistance) {
        guard let nearest = anchors.map({ (name: $0.name, distance: $0.place.distance(to: place)) }).min(by: { $0.distance < $1.distance }), nearest.distance > limit else { return nil }
        distance = Measurement(value: nearest.distance / 1000, unit: UnitLength.kilometers)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.significantDigits(2))))
        anchor = nearest.name
    }

    static func activity(at place: Place, on day: String?, in contents: TripContents) -> FarPlace? {
        let stays = contents.stays.filter { stay in day.map { stay.checkIn <= $0 && $0 <= stay.checkOut } ?? true }
        let flights = contents.flights.filter { flight in day.map { flight.date == $0 } ?? true }
        let anchors = stays.compactMap { stay in Place(stay.coordinate).map { (name: stay.city ?? stay.name, place: $0) } }
            + flights.flatMap { [airport($0.presentation?.attributes.originIata), airport($0.presentation?.attributes.destinationIata)] }.compactMap { $0 }
        return FarPlace(place, from: anchors, beyond: 100_000)
    }

    static func stay(at place: Place, checkIn: Date, after flights: [Flight]) -> FarPlace? {
        guard let earliest = Calendar.current.date(byAdding: .day, value: -2, to: checkIn) else { return nil }
        let days = StayDay.string(earliest)...StayDay.string(checkIn)
        let arrival = flights.filter { days.contains($0.date) }
            .max { ($0.presentation?.departure.display ?? .distantPast) < ($1.presentation?.departure.display ?? .distantPast) }
        return FarPlace(place, from: [airport(arrival?.presentation?.attributes.destinationIata)].compactMap { $0 }, beyond: 300_000)
    }

    private static func airport(_ iata: String?) -> (name: String, place: Place)? {
        guard let airport = iata.flatMap(AirportDirectory.airport), let place = airport.place else { return nil }
        return (airport.city, place)
    }
}

extension View {
    func farPlaceConfirmation(_ farPlace: Binding<FarPlace?>, onSave: @escaping () -> Void) -> some View {
        alert("location.far.title", isPresented: Binding(get: { farPlace.wrappedValue != nil }, set: { if !$0 { farPlace.wrappedValue = nil } }), presenting: farPlace.wrappedValue) { _ in
            Button("location.far.save", action: onSave)
            Button("location.far.edit", role: .cancel) {}
        } message: { place in
            Text("location.far.message \(place.distance) \(place.anchor)")
        }
    }
}
