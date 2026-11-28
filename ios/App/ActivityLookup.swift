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

    static func load(_ url: URL) async -> Page? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue(Locale.preferredLanguages.prefix(3).joined(separator: ", "), forHTTPHeaderField: "Accept-Language")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200
        else { return nil }
        return Page(url: http.url ?? url, html: String(decoding: data.prefix(2_000_000), as: UTF8.self))
    }
}

nonisolated enum LinkMetadata {
    struct Result: Sendable {
        var title: String?
        var image: Data?
    }

    static func load(_ url: URL) async -> Result {
        let provider = LPMetadataProvider()
        provider.timeout = 10
        let result: Result = await withCheckedContinuation { continuation in
            let handler: @Sendable (LPLinkMetadata?, (any Error)?) -> Void = { metadata, _ in
                let title = metadata?.title
                guard let imageProvider = metadata?.imageProvider else {
                    continuation.resume(returning: Result(title: title))
                    return
                }
                _ = imageProvider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    let image = data.flatMap { UIImage(data: $0) }.flatMap { StayPhoto.uploadJPEG($0) }
                    continuation.resume(returning: Result(title: title, image: image))
                }
            }
            provider.startFetchingMetadata(for: url, completionHandler: handler)
        }
        withExtendedLifetime(provider) {}
        return result
    }
}

nonisolated enum PlaceSearch {
    struct Match: Sendable {
        var address: String?
        var city: String?
        var countryCode: String?
        var latitude: Double
        var longitude: Double
        var timeZone: String?
    }

    static func first(_ query: String, near center: CLLocationCoordinate2D?) async -> Match? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = [.pointOfInterest, .address]
        if let center {
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 200_000, longitudinalMeters: 200_000)
        }
        let search = MKLocalSearch(request: request)
        let match: Match? = await withCheckedContinuation { continuation in
            let handler: @Sendable (MKLocalSearch.Response?, (any Error)?) -> Void = { response, _ in
                continuation.resume(returning: response?.mapItems.first.map { item in
                    let placemark = item.placemark
                    return Match(
                        address: placemark.title,
                        city: placemark.locality,
                        countryCode: placemark.isoCountryCode,
                        latitude: placemark.coordinate.latitude,
                        longitude: placemark.coordinate.longitude,
                        timeZone: item.timeZone?.identifier
                    )
                })
            }
            search.start(completionHandler: handler)
        }
        withExtendedLifetime(search) {}
        return match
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
