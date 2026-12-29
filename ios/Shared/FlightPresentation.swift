import Foundation
import SwiftUI

nonisolated struct FlightPresentation {
    enum Tone {
        case positive, warning

        var color: Color {
            switch self {
            case .positive: Palette.positive
            case .warning: Palette.warning
            }
        }
    }

    struct Times {
        var scheduled: Date?
        var expected: Date?
        var timeZone: TimeZone

        var display: Date? { expected ?? scheduled }

        var isLate: Bool {
            guard let scheduled, let expected else { return false }
            return expected.timeIntervalSince(scheduled) >= 5 * 60
        }

        var lateMinutes: Int? {
            guard isLate, let scheduled, let expected else { return nil }
            return Int(expected.timeIntervalSince(scheduled) / 60)
        }

        var tone: Tone { isLate ? .warning : .positive }
    }

    struct Sign {
        enum Kind { case departureGate, arrivalGate, baggageBelt, exit }

        var value: String
        var kind: Kind
        var changed: Bool
    }

    struct Countdown {
        var target: Date
        var label: LocalizedStringResource
        var symbol: String
        var tone: Tone
    }

    let attributes: FlightActivityAttributes
    var state: FlightActivityAttributes.ContentState
    var isAssumed = false

    private static func date(_ seconds: Int?) -> Date? {
        seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    var isCancelled: Bool { state.status == "cancelled" }

    var isArrivalPhase: Bool {
        state.actualOff != nil || ["airborne", "landed", "at_gate", "done"].contains(state.status)
    }

    var hasLeftGate: Bool { state.actualOut != nil || state.actualOff != nil || state.status == "departed" || isArrivalPhase }

    var hasLanded: Bool { ["landed", "at_gate", "done"].contains(state.status) }

    var isDelayed: Bool { state.delayMinutes >= 15 }

    var gate: String? { isArrivalPhase ? state.gateDestination : state.gateOrigin }
    var terminal: String? { isArrivalPhase ? state.terminalDestination : state.terminalOrigin }
    var gateChanged: Bool { !isArrivalPhase && state.gateOriginChanged }
    var previousGate: String? { gateChanged ? state.gateOriginPrevious : nil }
    var isAtGatePhase: Bool { ["gate_open", "boarding", "gate_closed"].contains(state.status) }

    var boardingAt: Date? { hasLeftGate ? nil : Self.date(state.boardingAt) }

    private var isDelayExpected: Bool { state.delayExpected == true && !isDelayed }

    var isLateBeforeDeparture: Bool { (isDelayed || isDelayExpected) && !hasLeftGate && !isCancelled }

    private var estimatedBoardingStatus: LocalizedStringResource? {
        guard state.boardingEstimated, let out = departure.display else { return nil }
        if state.status == "gate_closed" {
            return "status.gate_closes_around \(localTime(out.addingTimeInterval(-15 * 60), in: departure.timeZone))"
        }
        return "status.boarding_around \(localTime(out.addingTimeInterval(-30 * 60), in: departure.timeZone))"
    }

    var sign: Sign? {
        if isCancelled { return nil }
        if hasLanded {
            if state.checkedBags == false { return state.arrivalExit.map { Sign(value: $0, kind: .exit, changed: false) } }
            return state.baggageClaim.map { Sign(value: $0, kind: .baggageBelt, changed: false) }
        }
        return gate.map { Sign(value: $0, kind: isArrivalPhase ? .arrivalGate : .departureGate, changed: gateChanged) }
    }

    var departure: Times {
        Times(
            scheduled: Self.date(state.scheduledOut),
            expected: Self.date(state.actualOut ?? state.estimatedOut),
            timeZone: TimeZone(identifier: attributes.originTimeZone) ?? .current
        )
    }

    var arrival: Times {
        Times(
            scheduled: Self.date(state.scheduledIn),
            expected: Self.date(state.actualIn ?? state.estimatedIn ?? state.estimatedOn),
            timeZone: TimeZone(identifier: attributes.destinationTimeZone) ?? .current
        )
    }

    var arrivalDayOffset: Int {
        guard let out = departure.display, let landing = arrival.display else { return 0 }
        return dayOffset(from: out, in: departure.timeZone, to: landing, in: arrival.timeZone)
    }

    var flightInterval: ClosedRange<Date>? {
        guard let off = Self.date(state.actualOff), let on = Self.date(state.estimatedOn) ?? arrival.display?.addingTimeInterval(-10 * 60), on > off else { return nil }
        return off...on
    }

    var expectedFlight: ClosedRange<Date>? {
        if let flightInterval { return flightInterval }
        guard !isCancelled, let takeoff = departure.display?.addingTimeInterval(15 * 60),
              let landing = Self.date(state.estimatedOn) ?? arrival.display?.addingTimeInterval(-10 * 60), landing > takeoff
        else { return nil }
        return takeoff...landing
    }

    func isTravelTime(at now: Date) -> Bool {
        guard !isCancelled, let out = departure.display, let gateArrival = arrival.display else { return false }
        return now >= out.addingTimeInterval(-3 * 3600) && now <= gateArrival.addingTimeInterval(6 * 3600)
    }

    func isLiveActivityDue(at now: Date) -> Bool {
        guard !isCancelled, !hasLanded, let out = departure.display, let gateArrival = arrival.display else { return false }
        return now >= out.addingTimeInterval(-4 * 3600) && now <= gateArrival
    }

    // Offline on board no update ever reports the takeoff. While data still arrives, the flight stays on the ground.
    func assumingTakeoff(at now: Date, dataFrom: Date? = nil) -> FlightPresentation {
        guard state.actualOff == nil, !isCancelled, !hasLanded, state.status != "diverted",
              let out = departure.display, let landing = Self.date(state.estimatedOn) ?? arrival.display?.addingTimeInterval(-10 * 60)
        else { return self }
        let leftGate = max(out, dataFrom ?? out)
        let takeoff = leftGate.addingTimeInterval(15 * 60)
        let lateness = leftGate.timeIntervalSince(out)
        let lateLanding = landing.addingTimeInterval(lateness)
        guard now >= takeoff, lateLanding > takeoff, now < lateLanding.addingTimeInterval(3 * 3600) else { return self }
        var assumed = self
        assumed.state.status = "airborne"
        assumed.state.boardingEstimated = false
        assumed.state.actualOff = Int(takeoff.timeIntervalSince1970)
        assumed.state.estimatedOn = Int(lateLanding.timeIntervalSince1970)
        assumed.state.estimatedIn = arrival.display.map { Int($0.addingTimeInterval(lateness).timeIntervalSince1970) }
        assumed.isAssumed = true
        return assumed
    }

    func staleDate(at now: Date) -> Date? {
        guard state.actualOff == nil, let out = departure.display else { return nil }
        return max(out, now).addingTimeInterval(16 * 60)
    }

    func progress(at now: Date) -> Double? {
        guard !isCancelled, !hasLanded, let interval = flightInterval else { return nil }
        return min(1, max(0, now.timeIntervalSince(interval.lowerBound) / interval.upperBound.timeIntervalSince(interval.lowerBound)))
    }

    var countdown: Countdown? {
        if isCancelled || hasLanded { return nil }
        let tone: Tone = isDelayed ? .warning : .positive
        if hasLeftGate {
            guard let target = arrival.display else { return nil }
            return Countdown(target: target, label: "countdown.landing", symbol: "airplane.arrival", tone: tone)
        }
        guard let target = Self.date(state.estimatedOut ?? state.scheduledOut) else { return nil }
        return Countdown(target: target, label: "countdown.departure", symbol: isDelayed ? "clock.badge.exclamationmark" : "airplane.departure", tone: tone)
    }

    var forecastMinutes: Int? {
        guard let minutes = state.predictedDelayMinutes, minutes > max(state.delayMinutes, 0) else { return nil }
        return minutes
    }

    var airlineCode: String { airlineDesignator(of: attributes.ident) }

    var status: LocalizedStringResource {
        switch state.status {
        case "cancelled": "status.cancelled"
        case "diverted": "status.diverted"
        case "departed": "status.departed"
        case "airborne": "status.airborne"
        case "landed": "status.landed"
        case "at_gate", "done": "status.at_gate"
        case "gate_open": "status.gate_open"
        case "boarding": estimatedBoardingStatus ?? "status.boarding"
        case "gate_closed": estimatedBoardingStatus ?? "status.gate_closed"
        case _ where boardingAt != nil: "status.boarding_at \(localTime(boardingAt ?? .now, in: departure.timeZone))"
        case _ where isDelayed: "status.delayed \(state.delayMinutes)"
        case _ where isDelayExpected: "status.delay_expected"
        case "boarding_window": estimatedBoardingStatus ?? "status.on_time"
        default: "status.on_time"
        }
    }

    var note: LocalizedStringResource? {
        if isCancelled { return "alert.cancelled.body" }
        if hasLanded { return state.baggageDelivering && sign?.kind == .baggageBelt ? "label.baggage_arriving" : nil }
        return state.status == "airborne" ? nil : status
    }

    var isNoteWarning: Bool {
        state.status == "diverted" || (isDelayed || isDelayExpected) && !hasLeftGate && !isAtGatePhase && !isCancelled
    }
}

nonisolated func airlineDesignator(of ident: String) -> String {
    let characters = Array(ident.uppercased())
    if characters.count >= 3, characters[0...2].allSatisfy(\.isLetter) {
        return String(characters[0...2])
    }
    return String(characters.prefix(2))
}

nonisolated func shortDuration(from start: Date, to end: Date) -> String {
    Date.ComponentsFormatStyle(style: .narrow, locale: Locale(identifier: "en"), fields: [.hour, .minute]).format(start..<max(start, end))
}

nonisolated func dayOffset(from start: Date, in startZone: TimeZone, to end: Date, in endZone: TimeZone) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = startZone
    let first = calendar.dateComponents([.year, .month, .day], from: start)
    calendar.timeZone = endZone
    let second = calendar.dateComponents([.year, .month, .day], from: end)
    calendar.timeZone = .gmt
    guard let a = calendar.date(from: first), let b = calendar.date(from: second) else { return 0 }
    return calendar.dateComponents([.day], from: a, to: b).day ?? 0
}

nonisolated func localDateTime(_ date: Date, in timeZone: TimeZone) -> String {
    var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
    style.timeZone = timeZone
    return date.formatted(style)
}

nonisolated func localTime(_ date: Date, in timeZone: TimeZone) -> String {
    var style = Date.FormatStyle(date: .omitted, time: .shortened)
    style.timeZone = timeZone
    return date.formatted(style)
}

nonisolated func localDay(_ date: Date, in timeZone: TimeZone) -> String {
    var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
    style.timeZone = timeZone
    return date.formatted(style)
}
