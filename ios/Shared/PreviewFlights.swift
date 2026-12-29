#if DEBUG
import Foundation

nonisolated enum PreviewFlights {
    private static func at(_ minutes: Double) -> Int {
        Int(Date.now.addingTimeInterval(minutes * 60).timeIntervalSince1970)
    }

    static func attributes(_ ident: String, _ origin: String, _ destination: String, _ originZone: String = "Europe/Berlin", _ destinationZone: String = "Europe/Berlin") -> FlightActivityAttributes {
        FlightActivityAttributes(ident: ident, originIata: origin, destinationIata: destination, originTimeZone: originZone, destinationTimeZone: destinationZone, flightId: 1)
    }

    static func state(
        _ status: String,
        out: Double,
        inMinutes: Double,
        delay: Int = 0,
        boardingEstimated: Bool = false,
        boardingAt: Double? = nil,
        airborne: Bool = false,
        landed: Bool = false,
        gate: String? = "A26",
        previousGate: String? = nil,
        arrivalGate: String? = "B20",
        belt: String? = nil,
        delivering: Bool = false,
        exit: String? = nil,
        checkedBags: Bool? = nil,
        forecast: Int? = nil,
        delayExpected: Bool = false,
        seats: String? = nil,
        group: String? = nil
    ) -> FlightActivityAttributes.ContentState {
        FlightActivityAttributes.ContentState(
            status: status,
            boardingEstimated: boardingEstimated,
            boardingAt: boardingAt.map(at),
            gateOrigin: gate,
            gateOriginChanged: previousGate != nil,
            gateOriginPrevious: previousGate,
            terminalOrigin: "1",
            gateDestination: arrivalGate,
            terminalDestination: "1",
            baggageClaim: belt,
            baggageDelivering: delivering,
            arrivalExit: exit,
            checkedBags: checkedBags,
            scheduledOut: at(out - Double(delay)),
            estimatedOut: at(out),
            actualOut: airborne || landed ? at(out) : nil,
            actualOff: airborne || landed ? at(out + 12) : nil,
            estimatedOn: at(inMinutes - 8),
            scheduledIn: at(inMinutes - Double(delay)),
            estimatedIn: at(inMinutes),
            actualIn: landed ? at(inMinutes) : nil,
            delayMinutes: delay,
            predictedDelayMinutes: forecast,
            delayExpected: delayExpected,
            progress: airborne ? 0.4 : nil,
            seats: seats,
            boardingGroup: group
        )
    }

    static let demo = FlightPresentation(
        attributes: attributes("LH498", "FRA", "MEX", "Europe/Berlin", "America/Mexico_City"),
        state: state("airborne", out: -240, inMinutes: 606, delay: 17, airborne: true, gate: "Z58", arrivalGate: "G26")
    )

    static let worstCase: [FlightPresentation] = [
        FlightPresentation(
            attributes: attributes("LH1144", "FRA", "BIO"),
            state: state("gate_closed", out: 4, inMinutes: 134, delay: 125, boardingEstimated: true, gate: "B45A", previousGate: "A1",
                         seats: "12A 12B 12C 12D 12E 12F", group: "Priority Boarding")
        ),
        FlightPresentation(
            attributes: attributes("AM6", "MEX", "FRA", "America/Mexico_City", "Europe/Berlin"),
            state: state("airborne", out: -60, inMinutes: 650, airborne: true, gate: "79", arrivalGate: nil, forecast: 45, seats: "34K")
        ),
        FlightPresentation(
            attributes: attributes("4Y1234", "FRA", "SJD", "Europe/Berlin", "America/Mazatlan"),
            state: state("cancelled", out: 180, inMinutes: 900, gate: nil)
        ),
        FlightPresentation(
            attributes: attributes("XQ971", "ADB", "FRA", "Europe/Istanbul", "Europe/Berlin"),
            state: state("landed", out: -200, inMinutes: -5, landed: true, belt: "11/12/13", delivering: true, exit: "B1", checkedBags: true, group: "3")
        ),
        FlightPresentation(
            attributes: attributes("EN395", "LUX", "FRA"),
            state: state("at_gate", out: -90, inMinutes: -2, landed: true, belt: "11", exit: "B1", checkedBags: false)
        ),
        FlightPresentation(
            attributes: attributes("UA59", "FRA", "SFO", "Europe/Berlin", "America/Los_Angeles"),
            state: state("gate_open", out: 38, inMinutes: 700, delay: 5, gate: "Z20", seats: "1A")
        ),
    ]
}
#endif
