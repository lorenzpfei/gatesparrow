import Foundation

nonisolated struct APIError: Error, LocalizedError {
    var status: Int
    var code: String?

    var errorDescription: String? {
        switch (status, code) {
        case (401, _): String(localized: "error.unauthorized")
        case (_, "flight_not_found"): String(localized: "error.flight_not_found")
        case (_, "flight_too_old"): String(localized: "error.flight_too_old")
        case (_, "budget_exhausted"): String(localized: "error.budget_exhausted")
        case (_, "invite_used"): String(localized: "error.invite_used")
        case (_, "invite_invalid"): String(localized: "error.invite_invalid")
        case (_, "aeroapi_not_configured"): String(localized: "error.aeroapi_not_configured")
        default: String(localized: "error.http \(status)")
        }
    }
}

enum AddFlightResult {
    case added(Flight)
    case choose([FlightCandidate])
}

struct APIClient {
    let baseURL: URL
    let token: String

    init?(settings: BackendSettings?) {
        guard let settings, settings.isComplete, let url = settings.url else { return nil }
        baseURL = url
        token = settings.token
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            return try Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value)
        }
        return decoder
    }()

    private func send(_ method: String, _ path: String, query: String? = nil, body: (any Encodable)? = nil) async throws -> (Data, Int) {
        var url = baseURL.appending(path: path)
        if let query, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.percentEncodedQuery = query
            url = components.url ?? url
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<400).contains(status) else {
            let code = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw APIError(status: status, code: code)
        }
        return (data, status)
    }

    static func cacheName(_ path: String) -> String {
        path.replacing("/", with: "_") + ".json"
    }

    static func cached<T: Decodable>(_ path: String) -> T? {
        OfflineCache.read(cacheName(path)).flatMap { try? decoder.decode(T.self, from: $0) }
    }

    static func cachedAt(_ path: String) -> Date? {
        OfflineCache.modified(cacheName(path))
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let data = try await send("GET", path).0
        let value = try Self.decoder.decode(T.self, from: data)
        OfflineCache.write(data, Self.cacheName(path))
        return value
    }

    func flights() async throws -> [Flight] {
        try await get("flights")
    }

    func pastFlights() async throws -> [Flight] {
        try await get("flights/past")
    }

    func flight(id: Int) async throws -> Flight {
        try await get("flights/\(id)")
    }

    func lookup(ident: String, date: String) async throws -> FlightLookup {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "ident", value: ident), URLQueryItem(name: "date", value: date)]
        return try Self.decoder.decode(FlightLookup.self, from: await send("GET", "flights/lookup", query: components.percentEncodedQuery).0)
    }

    func routeLookup(origin: String, destination: String, date: String) async throws -> FlightLookup {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "origin", value: origin), URLQueryItem(name: "destination", value: destination), URLQueryItem(name: "date", value: date)]
        return try Self.decoder.decode(FlightLookup.self, from: await send("GET", "routes/lookup", query: components.percentEncodedQuery).0)
    }

    func addFlight(ident: String, date: String, faFlightId: String? = nil, tripId: Int? = nil, following: Following? = nil) async throws -> AddFlightResult {
        struct Body: Encodable {
            var ident: String
            var date: String
            var faFlightId: String?
            var tripId: Int?
            var following: Following?
        }
        let body = Body(ident: ident, date: date, faFlightId: faFlightId, tripId: tripId, following: following)
        let (data, status) = try await send("POST", "flights", body: body)
        if status == 300 {
            struct Candidates: Decodable { var candidates: [FlightCandidate] }
            return .choose(try Self.decoder.decode(Candidates.self, from: data).candidates)
        }
        return .added(try Self.decoder.decode(Flight.self, from: data))
    }

    func stays() async throws -> [Stay] {
        try await get("stays")
    }

    func previewStay(url: String) async throws -> StayPreview {
        try Self.decoder.decode(StayPreview.self, from: await send("POST", "stays/preview", body: ["url": url]).0)
    }

    func addStay(_ draft: StayDraft) async throws -> Stay {
        try Self.decoder.decode(Stay.self, from: await send("POST", "stays", body: draft).0)
    }

    func updateStay(id: Int, _ draft: StayDraft) async throws -> Stay {
        try Self.decoder.decode(Stay.self, from: await send("PATCH", "stays/\(id)", body: draft).0)
    }

    func deleteStay(id: Int) async throws {
        _ = try await send("DELETE", "stays/\(id)")
    }

    func stayImage(id: Int) async throws -> Data {
        try await send("GET", "stays/\(id)/image").0
    }

    func trips() async throws -> [Trip] {
        try await get("trips")
    }

    func addTrip(_ draft: TripDraft) async throws -> Trip {
        try Self.decoder.decode(Trip.self, from: await send("POST", "trips", body: draft).0)
    }

    func updateTrip(id: Int, _ draft: TripDraft) async throws -> Trip {
        try Self.decoder.decode(Trip.self, from: await send("PATCH", "trips/\(id)", body: draft).0)
    }

    func deleteTrip(id: Int) async throws {
        _ = try await send("DELETE", "trips/\(id)")
    }

    func acceptShare(token: String) async throws {
        _ = try await send("POST", "shares/accept", body: ["token": token])
    }

    func shares(tripId: Int) async throws -> [TripShare] {
        try Self.decoder.decode([TripShare].self, from: await send("GET", "trips/\(tripId)/shares").0)
    }

    func createShare(tripId: Int, label: String?) async throws -> TripShare {
        struct Body: Encodable { var label: String? }
        return try Self.decoder.decode(TripShare.self, from: await send("POST", "trips/\(tripId)/shares", body: Body(label: label)).0)
    }

    func revokeShare(id: Int) async throws {
        _ = try await send("DELETE", "shares/\(id)")
    }

    func tripImage(id: Int) async throws -> Data {
        try await send("GET", "trips/\(id)/image").0
    }

    func activities() async throws -> [TripActivity] {
        try await get("activities")
    }

    func previewActivity(url: String, html: String?) async throws -> ActivityPreview {
        var body = ["url": url]
        body["html"] = html
        return try Self.decoder.decode(ActivityPreview.self, from: await send("POST", "activities/preview", body: body).0)
    }

    func addActivity(_ draft: ActivityDraft) async throws -> TripActivity {
        try Self.decoder.decode(TripActivity.self, from: await send("POST", "activities", body: draft).0)
    }

    func updateActivity(id: Int, _ draft: ActivityDraft) async throws -> TripActivity {
        try Self.decoder.decode(TripActivity.self, from: await send("PATCH", "activities/\(id)", body: draft).0)
    }

    func deleteActivity(id: Int) async throws {
        _ = try await send("DELETE", "activities/\(id)")
    }

    func activityImage(id: Int) async throws -> Data {
        try await send("GET", "activities/\(id)/image").0
    }

    func deleteFlight(id: Int) async throws {
        _ = try await send("DELETE", "flights/\(id)")
    }

    func registerPushToStartToken(_ token: String) async throws {
        _ = try await send("POST", "devices/push-to-start-token", body: ["token": token] as [String: String])
    }

    func registerDeviceToken(_ token: String) async throws {
        _ = try await send("POST", "devices/device-token", body: ["token": token] as [String: String])
    }

    func registerLiveActivity(flightId: Int, activityId: String, pushToken: String) async throws {
        _ = try await send("POST", "flights/\(flightId)/live-activity", body: ["activityId": activityId, "pushToken": pushToken] as [String: String])
    }

    func updateTravelDetails(flightId: Int, seats: [String], boardingGroup: String?, checkedBags: Bool?) async throws -> Flight {
        struct Body: Encodable {
            var seats: [String]
            var boardingGroup: String?
            var checkedBags: Bool?
        }
        let body = Body(seats: seats, boardingGroup: boardingGroup, checkedBags: checkedBags)
        return try Self.decoder.decode(Flight.self, from: await send("PATCH", "flights/\(flightId)", body: body).0)
    }

    func setFollowing(flightId: Int, name: String?, pickup: Bool) async throws -> Flight {
        try Self.decoder.decode(Flight.self, from: await send("PUT", "flights/\(flightId)/following", body: Following(name: name, pickup: pickup)).0)
    }

    func setGate(flightId: Int, gate: String?) async throws -> Flight {
        struct Body: Encodable {
            var gate: String?

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(gate, forKey: .gate)
            }

            private enum CodingKeys: CodingKey { case gate }
        }
        return try Self.decoder.decode(Flight.self, from: await send("PUT", "flights/\(flightId)/gate", body: Body(gate: gate)).0)
    }

    func setBoarding(flightId: Int, at date: Date?) async throws -> Flight {
        struct Body: Encodable {
            var boardingAt: String?

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(boardingAt, forKey: .boardingAt)
            }

            private enum CodingKeys: CodingKey { case boardingAt }
        }
        return try Self.decoder.decode(Flight.self, from: await send("PUT", "flights/\(flightId)/boarding", body: Body(boardingAt: date?.ISO8601Format())).0)
    }

    func endLiveActivity(flightId: Int, activityId: String) async throws {
        _ = try await send("POST", "flights/\(flightId)/live-activity/end", body: ["activityId": activityId] as [String: String])
    }
}

struct Following: Encodable {
    var name: String?
    var pickup: Bool?

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(pickup, forKey: .pickup)
    }

    private enum CodingKeys: CodingKey { case name, pickup }
}

extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
