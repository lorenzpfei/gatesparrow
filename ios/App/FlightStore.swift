import ActivityKit
import Foundation
import Observation

@Observable
final class FlightStore {
    private(set) var settings = SettingsKeychain.load()
    private(set) var flights: [Flight] = []
    private(set) var pastFlights: [Flight] = []
    private(set) var stays: [Stay] = []
    private(set) var trips: [Trip] = []
    private(set) var activities: [TripActivity] = []
    var pendingStayLink: PendingStayLink?
    private(set) var tripTabEntries = 0
    private(set) var hasLoaded = false
    private(set) var hasLoadedPast = false
    private(set) var isOffline = false
    var errorMessage: String?

    private var pushToStartToken: String?
    private var deviceToken: String?
    private var activityTokens: [String: (flightId: Int, token: String)] = [:]
    private var observedActivities: Set<String> = []
    @ObservationIgnored private var caching: Task<Void, Never>?

    var client: APIClient? { APIClient(settings: settings) }

    init() {
        let cachedFlights: [Flight]? = APIClient.cached("flights")
        let cachedPast: [Flight]? = APIClient.cached("flights/past")
        flights = cachedFlights ?? []
        pastFlights = cachedPast ?? []
        stays = APIClient.cached("stays") ?? []
        trips = APIClient.cached("trips") ?? []
        activities = APIClient.cached("activities") ?? []
        hasLoaded = cachedFlights != nil
        hasLoadedPast = cachedPast != nil
    }

    func updateSettings(_ settings: BackendSettings) {
        SettingsKeychain.save(settings)
        if settings.url != self.settings?.url || settings.token != self.settings?.token {
            Task {
                for activity in Activity<FlightActivityAttributes>.activities {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
            activityTokens = [:]
            OfflineCache.clear()
            flights = []
            pastFlights = []
            stays = []
            trips = []
            activities = []
            hasLoaded = false
            hasLoadedPast = false
        }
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
            async let loadedPast = client.pastFlights()
            async let loadedTrips = client.trips()
            async let loadedActivities = client.activities()
            flights = try await client.flights()
            stays = try await loadedStays
            pastFlights = try await loadedPast
            trips = try await loadedTrips
            activities = try await loadedActivities
            hasLoadedPast = true
            succeeded()
            cacheDetails(client: client)
        } catch {
            failed(error)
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
            succeeded()
            cacheDetails(client: client)
        } catch {
            failed(error)
        }
        hasLoadedPast = true
        _ = await AirlineLogoLoader.loadMissing(Set(pastFlights.map { airlineDesignator(of: $0.attributes?.ident ?? $0.ident) }))
    }

    func refreshStays() async {
        guard let client else { return }
        do {
            stays = try await client.stays()
        } catch {
            failed(error)
        }
    }

    func refreshTrips() async {
        guard let client else { return }
        do {
            async let loadedActivities = client.activities()
            trips = try await client.trips()
            activities = try await loadedActivities
        } catch {
            failed(error)
        }
    }

    func delete(_ trip: Trip) async {
        do {
            try await client?.deleteTrip(id: trip.id)
            trips.removeAll { $0.id == trip.id }
            activities.removeAll { $0.tripId == trip.id }
            Task { await refresh() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func delete(_ activity: TripActivity) async {
        do {
            try await client?.deleteActivity(id: activity.id)
            activities.removeAll { $0.id == activity.id }
            ImageCache.shared.forget(activity.imageKey)
            Task { await refreshTrips() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func connect(_ link: JoinLink) {
        updateSettings(BackendSettings(baseURL: link.server, token: link.token))
    }

    enum JoinOutcome {
        case joined, belongsToOtherAccount
    }

    func join(_ link: JoinLink) async throws -> JoinOutcome {
        guard let client, let settings, settings.token != link.token else {
            connect(link)
            return .joined
        }
        guard settings.url?.host() == URL(string: link.server)?.host() else { return .belongsToOtherAccount }
        do {
            try await client.acceptShare(token: link.token)
        } catch let error as APIError where error.code == "account_link" {
            return .belongsToOtherAccount
        }
        await refresh()
        return .joined
    }

    var currentTrip: Trip? {
        let today = StayDay.string(.now)
        return trips.first { $0.startDate <= today && today <= $0.endDate }
            ?? trips.filter { $0.startDate > today }.min { $0.startDate < $1.startDate }
    }

    func enterTripTab() { tripTabEntries += 1 }

    func tripName(for flight: Flight) -> String? {
        guard !flight.isFollowed else { return nil }
        return trips.first { trip in
            trip.startDate <= flight.date && flight.date <= trip.endDate && trip.includes(ownerId: flight.ownerId, shared: flight.shared) && trip.excludedFlightIds?.contains(flight.id) != true
        }?.displayName
    }

    func contents(of trip: Trip, includingExcluded: Bool = false) -> TripContents {
        var seen = Set<Int>()
        let excludedFlights = includingExcluded ? [] : Set(trip.excludedFlightIds ?? [])
        let excludedStays = includingExcluded ? [] : Set(trip.excludedStayIds ?? [])
        let tripFlights = (flights + pastFlights)
            .filter { !$0.isFollowed && seen.insert($0.id).inserted && trip.startDate <= $0.date && $0.date <= trip.endDate && $0.state != "cancelled" && trip.includes(ownerId: $0.ownerId, shared: $0.shared) && !excludedFlights.contains($0.id) }
            .sorted { ($0.presentation?.departure.display ?? .distantFuture) < ($1.presentation?.departure.display ?? .distantFuture) }
        let tripActivities = activities.filter { $0.tripId == trip.id }
        return TripContents(
            trip: trip,
            flights: tripFlights,
            stays: stays.filter { $0.checkIn <= trip.endDate && $0.checkOut >= trip.startDate && trip.includes(ownerId: $0.ownerId, shared: $0.shared) && !excludedStays.contains($0.id) }.sorted { $0.checkIn < $1.checkIn },
            activities: tripActivities.filter { !$0.isIdea },
            ideas: tripActivities.filter(\.isIdea)
        )
    }

    private func succeeded() {
        errorMessage = nil
        isOffline = false
    }

    private func failed(_ error: any Error) {
        if error is URLError {
            isOffline = true
        } else {
            errorMessage = error.localizedDescription
        }
    }

    private func cacheDetails(client: APIClient) {
        caching?.cancel()
        let flightIds = flights.map(\.id) + pastFlights.map(\.id).filter { APIClient.cachedAt("flights/\($0)") == nil }
        let stays = self.stays
        let activities = self.activities
        let trips = self.trips
        caching = Task {
            for trip in trips where trip.hasImage == true && !Task.isCancelled {
                _ = await ImageCache.shared.load(trip.imageKey) { try await client.tripImage(id: trip.id) }
            }
            for activity in activities where activity.hasImage && !Task.isCancelled {
                _ = await ImageCache.shared.load(activity.imageKey) { try await client.activityImage(id: activity.id) }
            }
            for stay in stays where stay.hasImage && !Task.isCancelled {
                _ = await ImageCache.shared.load(stay.imageKey) { try await client.stayImage(id: stay.id) }
            }
            for id in flightIds where !Task.isCancelled {
                guard let flight = try? await client.flight(id: id) else { continue }
                if let registration = flight.snapshot?.registration {
                    _ = await AircraftPhotoLoader.photo(for: registration)
                }
            }
        }
    }

    func delete(_ stay: Stay) async {
        do {
            try await client?.deleteStay(id: stay.id)
            stays.removeAll { $0.id == stay.id }
            ImageCache.shared.forget(stay.imageKey)
            Task { await refreshStays() }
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
            OfflineCache.remove(APIClient.cacheName("flights/\(flight.id)"))
            Task {
                await refresh()
                await refreshPast()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func startLiveActivity(for flight: Flight) throws {
        guard let presentation = flight.presentation else { return }
        let activity = try Activity.request(attributes: presentation.attributes, content: ActivityContent(state: presentation.state, staleDate: presentation.staleDate(at: .now)), pushType: .token)
        endDuplicates(of: activity)
        observe(activity)
    }

    func startDueLiveActivities() {
        for flight in flights where !flight.isFollowed && !hasLocalLiveActivity(for: flight) && !startedActivityFlightIds.contains(flight.id) {
            guard flight.presentation?.isLiveActivityDue(at: .now) == true else { continue }
            try? startLiveActivity(for: flight)
        }
    }

    private var startedActivityFlightIds: [Int] {
        get { UserDefaults.standard.array(forKey: "startedActivityFlightIds") as? [Int] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "startedActivityFlightIds") }
    }

    private func markStarted(_ activity: Activity<FlightActivityAttributes>) {
        let flightId = activity.attributes.flightId
        let presentation = FlightPresentation(attributes: activity.attributes, state: activity.content.state)
        guard presentation.isLiveActivityDue(at: .now), !startedActivityFlightIds.contains(flightId) else { return }
        startedActivityFlightIds.append(flightId)
    }

    func updateLiveActivities() async {
        for activity in Activity<FlightActivityAttributes>.activities where activity.activityState == .active || activity.activityState == .stale {
            let flight = flights.first { $0.id == activity.attributes.flightId }
            let shown = FlightPresentation(attributes: activity.attributes, state: activity.content.state)
            // Offline the activity can be newer than the stored flight, because pushes reach it without the app.
            let current = (isOffline ? nil : flight?.presentation) ?? shown.assumingTakeoff(at: .now, dataFrom: flight?.source?.updatedAt)
            guard current.state != shown.state else { continue }
            await activity.update(ActivityContent(state: current.state, staleDate: current.isAssumed ? .now : current.staleDate(at: .now)))
        }
    }

    func endLiveActivity(for flight: Flight) async {
        for activity in Activity<FlightActivityAttributes>.activities where activity.attributes.flightId == flight.id {
            await activity.end(nil, dismissalPolicy: .immediate)
            try? await client?.endLiveActivity(flightId: flight.id, activityId: activity.id)
        }
    }

    func hasLocalLiveActivity(for flight: Flight) -> Bool {
        Activity<FlightActivityAttributes>.activities.contains { $0.attributes.flightId == flight.id && ($0.activityState == .active || $0.activityState == .stale) }
    }

    private func endDuplicates(of activity: Activity<FlightActivityAttributes>) {
        let id = activity.id
        let flightId = activity.attributes.flightId
        Task {
            for other in Activity<FlightActivityAttributes>.activities where other.id != id && other.attributes.flightId == flightId {
                await other.end(nil, dismissalPolicy: .immediate)
            }
        }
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
                endDuplicates(of: activity)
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
        markStarted(activity)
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
                markStarted(activity)
                try? await client?.endLiveActivity(flightId: flightId, activityId: activity.id)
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
