import ActivityKit
import Foundation
import Observation

@Observable
final class FlightStore {
    private(set) var settings = SettingsKeychain.load()
    private(set) var flights: [Flight] = []
    private(set) var pastFlights: [Flight] = []
    private(set) var stays: [Stay] = []
    var pendingStayLink: PendingStayLink?
    private(set) var hasLoaded = false
    private(set) var hasLoadedPast = false
    var errorMessage: String?

    private var pushToStartToken: String?
    private var deviceToken: String?
    private var activityTokens: [String: (flightId: Int, token: String)] = [:]
    private var observedActivities: Set<String> = []

    var client: APIClient? { APIClient(settings: settings) }

    func updateSettings(_ settings: BackendSettings) {
        SettingsKeychain.save(settings)
        self.settings = settings
        Task {
            await syncTokens()
            await refresh()
        }
    }

    func refresh() async {
        guard let client else { return }
        do {
            async let loadedStays = client.stays()
            flights = try await client.flights()
            stays = try await loadedStays
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoaded = true
        let codes = Set(flights.map { airlineDesignator(of: $0.attributes?.ident ?? $0.ident) })
        if await AirlineLogoLoader.loadMissing(codes) {
            // Logos live on disk, so reassigning is what makes the list redraw with them.
            flights = flights
        }
    }

    func refreshPast() async {
        guard let client else { return }
        do {
            pastFlights = try await client.pastFlights()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        hasLoadedPast = true
        _ = await AirlineLogoLoader.loadMissing(Set(pastFlights.map { airlineDesignator(of: $0.attributes?.ident ?? $0.ident) }))
    }

    func refreshStays() async {
        guard let client else { return }
        do {
            stays = try await client.stays()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ stay: Stay) async {
        do {
            try await client?.deleteStay(id: stay.id)
            stays.removeAll { $0.id == stay.id }
            StayImageCache.shared.forget(stay.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func takeSharedStayLink() {
        let defaults = UserDefaults(suiteName: SharedStayLink.appGroup)
        guard let link = defaults?.string(forKey: SharedStayLink.key) else { return }
        defaults?.removeObject(forKey: SharedStayLink.key)
        pendingStayLink = PendingStayLink(link: link)
    }

    func delete(_ flight: Flight) async {
        for activity in Activity<FlightActivityAttributes>.activities where activity.attributes.flightId == flight.id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        do {
            try await client?.deleteFlight(id: flight.id)
            flights.removeAll { $0.id == flight.id }
            pastFlights.removeAll { $0.id == flight.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func startLiveActivity(for flight: Flight) throws {
        guard let attributes = flight.attributes, let state = flight.contentState else { return }
        let activity = try Activity.request(attributes: attributes, content: ActivityContent(state: state, staleDate: nil), pushType: .token)
        observe(activity)
    }

    func endLiveActivity(for flight: Flight) async {
        for activity in Activity<FlightActivityAttributes>.activities where activity.attributes.flightId == flight.id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        try? await client?.endLiveActivity(flightId: flight.id)
    }

    func hasLocalLiveActivity(for flight: Flight) -> Bool {
        Activity<FlightActivityAttributes>.activities.contains { $0.attributes.flightId == flight.id && $0.activityState == .active }
    }

    func observeLiveActivities() {
        Task {
            for await data in Activity<FlightActivityAttributes>.pushToStartTokenUpdates {
                pushToStartToken = data.hexString
                await syncTokens()
            }
        }
        Task {
            for await activity in Activity<FlightActivityAttributes>.activityUpdates {
                observe(activity)
            }
        }
        Activity<FlightActivityAttributes>.activities.forEach(observe)
    }

    func didRegister(deviceToken data: Data) {
        deviceToken = data.hexString
        Task { await syncTokens() }
    }

    private func observe(_ activity: Activity<FlightActivityAttributes>) {
        guard observedActivities.insert(activity.id).inserted else { return }
        let flightId = activity.attributes.flightId
        Task {
            for await data in activity.pushTokenUpdates {
                activityTokens[activity.id] = (flightId, data.hexString)
                await syncTokens()
            }
        }
        Task {
            for await state in activity.activityStateUpdates where state == .dismissed || state == .ended {
                activityTokens[activity.id] = nil
                try? await client?.endLiveActivity(flightId: flightId)
                break
            }
        }
    }

    private func syncTokens() async {
        guard let client else { return }
        do {
            if let pushToStartToken { try await client.registerPushToStartToken(pushToStartToken) }
            if let deviceToken { try await client.registerDeviceToken(deviceToken) }
            for (activityId, entry) in activityTokens {
                try await client.registerLiveActivity(flightId: entry.flightId, activityId: activityId, pushToken: entry.token)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PendingStayLink: Identifiable {
    let id = UUID()
    let link: String
}
