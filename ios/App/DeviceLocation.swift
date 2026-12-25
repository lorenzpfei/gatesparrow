import CoreLocation
import Observation

@Observable
final class DeviceLocation {
    private var point: GeoPoint?
    private var measuredAt = Date.distantPast
    private var isStationary = false

    func position(at date: Date) -> GeoPoint? {
        isStationary || date.timeIntervalSince(measuredAt) < 5 * 60 ? point : nil
    }

    func track() async {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        do {
            for try await update in CLLocationUpdate.liveUpdates(.airborne) {
                isStationary = update.stationary
                guard let location = update.location, location.horizontalAccuracy >= 0 else { continue }
                point = GeoPoint(location.coordinate)
                measuredAt = location.timestamp
            }
        } catch {}
    }
}
