import CoreLocation
import Observation

@Observable
final class DeviceLocation {
    struct Position {
        var point: GeoPoint
        var course: Double?
    }

    private var latest: Position?
    private var measuredAt = Date.distantPast
    private var isStationary = false

    func position(at date: Date) -> Position? {
        isStationary || date.timeIntervalSince(measuredAt) < 5 * 60 ? latest : nil
    }

    func track() async {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        do {
            for try await update in CLLocationUpdate.liveUpdates(.airborne) {
                isStationary = update.stationary
                guard let location = update.location, location.horizontalAccuracy >= 0 else { continue }
                latest = Position(point: GeoPoint(location.coordinate), course: location.course >= 0 ? location.course * .pi / 180 : nil)
                measuredAt = location.timestamp
            }
        } catch {}
    }
}
