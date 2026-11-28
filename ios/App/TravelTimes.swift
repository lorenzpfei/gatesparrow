import CoreLocation
import MapKit
import Observation
import SwiftUI

nonisolated struct Place: Hashable, Codable {
    var latitude: Double
    var longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init?(_ coordinate: CLLocationCoordinate2D?) {
        guard let coordinate else { return nil }
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    func distance(to other: Place) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

nonisolated enum TravelMode: String, Codable {
    case walking, transit, driving

    var symbol: String {
        switch self {
        case .walking: "figure.walk"
        case .transit: "tram"
        case .driving: "car"
        }
    }

    var transportType: MKDirectionsTransportType {
        switch self {
        case .walking: .walking
        case .transit: .transit
        case .driving: .automobile
        }
    }
}

nonisolated struct TravelEstimate: Codable, Hashable {
    var seconds: TimeInterval
    var mode: TravelMode
}

nonisolated struct TravelLeg: Hashable {
    let from: Place
    let to: Place
}

@MainActor
@Observable
final class TravelTimes {
    static let shared = TravelTimes()
    private static let file = "travel.json"
    private static let samePlaceMeters: CLLocationDistance = 80

    private var estimates: [String: TravelEstimate]
    @ObservationIgnored private var pending: Set<String> = []

    private init() {
        estimates = OfflineCache.read(Self.file).flatMap { try? JSONDecoder().decode([String: TravelEstimate].self, from: $0) } ?? [:]
    }

    private static func key(_ leg: TravelLeg) -> String {
        String(format: "%.4f,%.4f>%.4f,%.4f", leg.from.latitude, leg.from.longitude, leg.to.latitude, leg.to.longitude)
    }

    func estimate(_ leg: TravelLeg) -> TravelEstimate? {
        if leg.from.distance(to: leg.to) < Self.samePlaceMeters { return TravelEstimate(seconds: 0, mode: .walking) }
        return estimates[Self.key(leg)]
    }

    func request(_ legs: [TravelLeg]) async {
        for leg in legs {
            let key = Self.key(leg)
            guard estimates[key] == nil, !pending.contains(key), leg.from.distance(to: leg.to) >= Self.samePlaceMeters, !Task.isCancelled else { continue }
            pending.insert(key)
            defer { pending.remove(key) }
            guard let estimate = await Self.calculate(leg) else { continue }
            estimates[key] = estimate
            if let data = try? JSONEncoder().encode(estimates) { OfflineCache.write(data, Self.file) }
        }
    }

    private static func calculate(_ leg: TravelLeg) async -> TravelEstimate? {
        let distance = leg.from.distance(to: leg.to)
        let modes: [TravelMode] = distance < 1_500 ? [.walking] : distance < 40_000 ? [.transit, .driving] : [.driving]
        for mode in modes {
            if let seconds = await DirectionsETA.seconds(leg, mode: mode) {
                return TravelEstimate(seconds: seconds, mode: mode)
            }
        }
        return nil
    }
}

nonisolated enum DirectionsETA {
    static func seconds(_ leg: TravelLeg, mode: TravelMode) async -> TimeInterval? {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: leg.from.coordinate))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: leg.to.coordinate))
        request.transportType = mode.transportType
        let directions = MKDirections(request: request)
        return await withCheckedContinuation { continuation in
            let handler: @Sendable (MKDirections.ETAResponse?, (any Error)?) -> Void = { response, _ in
                continuation.resume(returning: response?.expectedTravelTime)
            }
            directions.calculateETA(completionHandler: handler)
        }
    }
}

struct TravelLabel: View {
    let estimate: TravelEstimate
    var isTight = false

    var body: some View {
        Label {
            Text(verbatim: TripClock.duration(estimate.seconds))
        } icon: {
            Image(systemName: estimate.mode.symbol)
        }
        .labelStyle(.titleAndIcon)
        .foregroundStyle(isTight ? Palette.warning : Palette.inkSecondary)
        .accessibilityLabel(Text("travel.accessibility \(TripClock.duration(estimate.seconds))"))
    }
}
