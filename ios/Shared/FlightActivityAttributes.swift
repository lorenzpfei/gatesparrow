import ActivityKit
import Foundation

nonisolated struct FlightActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var status: String
        var boardingEstimated: Bool
        var boardingAt: Int?
        var gateOrigin: String?
        var gateOriginChanged: Bool
        var gateOriginPrevious: String?
        var terminalOrigin: String?
        var gateDestination: String?
        var terminalDestination: String?
        var baggageClaim: String?
        var baggageDelivering: Bool
        var arrivalExit: String?
        var checkedBags: Bool?
        var scheduledOut: Int?
        var estimatedOut: Int?
        var actualOut: Int?
        var actualOff: Int?
        var estimatedOn: Int?
        var scheduledIn: Int?
        var estimatedIn: Int?
        var actualIn: Int?
        var delayMinutes: Int
        var predictedDelayMinutes: Int?
        var delayExpected: Bool?
        var progress: Double?
        var seats: String?
        var boardingGroup: String?
    }

    var ident: String
    var originIata: String
    var destinationIata: String
    var originTimeZone: String
    var destinationTimeZone: String
    var flightId: Int
}
