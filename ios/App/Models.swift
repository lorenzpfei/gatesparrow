import Foundation

struct Flight: Decodable, Identifiable {
    struct Airport: Decodable {
        var iata: String?
        var code: String?
        var name: String?
        var city: String?
    }

    struct Snapshot: Decodable {
        var identIata: String?
        var operatorIata: String?
        var scheduledOut: Date?
        var scheduledIn: Date?
        var actualOut: Date?
        var actualOff: Date?
        var actualOn: Date?
        var actualIn: Date?
        var origin: Airport?
        var destination: Airport?
        var aircraftType: String?
        var registration: String?
        var statusText: String?
        var seatsFirst: Int?
        var seatsBusiness: Int?
        var seatsCoach: Int?
        var routeDistanceMiles: Double?
        var filedAirspeedKnots: Double?
        var filedAltitudeFeet: Double?
    }

    var id: Int
    var ownerId: Int?
    var shared: Bool?
    var ident: String
    var date: String
    var state: String
    var archived: Bool
    var snapshot: Snapshot?
    var attributes: FlightActivityAttributes?
    var contentState: FlightActivityAttributes.ContentState?
    var liveActivityActive: Bool
    var events: [FlightEvent]?
    var seats: [String]?
    var boardingGroup: String?
    var checkedBags: Bool?
    var distanceKm: Double?
    var source: DataSource?
    var aircraftLegs: [AircraftLeg]?
    var followed: Bool?
    var travelerName: String?
    var pickup: Bool?

    var isFollowed: Bool { followed == true }
    var sortDate: Date { presentation?.departure.display ?? StayDay.date(date) ?? .distantFuture }

    struct DataSource: Decodable {
        var provider: String
        var updatedAt: Date?
    }

    var presentation: FlightPresentation? {
        guard let attributes, let contentState else { return nil }
        return FlightPresentation(attributes: attributes, state: contentState).assumingTakeoff(at: .now, dataFrom: source?.updatedAt)
    }
}

struct AircraftLeg: Decodable, Hashable {
    enum Status: String, Decodable { case waiting, airborne, landed }

    var ident: String
    var originCity: String
    var destinationCity: String
    var originTimeZone: String
    var destinationTimeZone: String
    var status: Status
    var out: Date
    var `in`: Date

    var departure: String { localTime(out, in: TimeZone(identifier: originTimeZone) ?? .current) }
    var arrival: String { localTime(`in`, in: TimeZone(identifier: destinationTimeZone) ?? .current) }
}

struct FlightEvent: Decodable, Identifiable {
    var type: String
    var oldValue: JSONScalar
    var newValue: JSONScalar
    var alert: Bool
    var createdAt: Date

    var id: String { "\(type)-\(createdAt.timeIntervalSince1970)" }
}

enum JSONScalar: Decodable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }

    var text: String? {
        switch self {
        case .string(let value): value
        case .number(let value): value.formatted()
        case .bool, .null: nil
        }
    }
}

struct FlightCandidate: Decodable, Identifiable {
    var faFlightId: String
    var ident: String
    var origin: String?
    var destination: String?
    var originCity: String?
    var destinationCity: String?
    var originTimeZone: String?
    var destinationTimeZone: String?
    var scheduledOut: Date?
    var scheduledIn: Date?
    var expectedOut: Date?
    var expectedIn: Date?
    var cancelled: Bool?
    var departed: Bool?
    var arrived: Bool?
    var planned: Bool?

    var id: String { faFlightId }
}

struct FlightLookup: Decodable {
    var candidates: [FlightCandidate]
    var searchableAt: Date?
}
