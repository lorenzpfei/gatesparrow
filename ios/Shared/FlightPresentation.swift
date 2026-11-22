import Foundation
import SwiftUI

nonisolated struct FlightPresentation {
    enum Tone {
        case normal, warning, critical

        var color: Color {
            switch self {
            case .normal: .primary
            case .warning: .orange
            case .critical: .red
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
    }

    let attributes: FlightActivityAttributes
    let state: FlightActivityAttributes.ContentState

    private static func date(_ seconds: Int?) -> Date? {
        seconds.map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }

    var isArrivalPhase: Bool {
        state.actualOff != nil || ["airborne", "landed", "at_gate", "done"].contains(state.status)
    }

    var gate: String? { isArrivalPhase ? state.gateDestination : state.gateOrigin }
    var terminal: String? { isArrivalPhase ? state.terminalDestination : state.terminalOrigin }
    var gateChanged: Bool { !isArrivalPhase && state.gateOriginChanged }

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

    var flightInterval: ClosedRange<Date>? {
        guard let off = Self.date(state.actualOff), let on = Self.date(state.estimatedOn), on > off else { return nil }
        return off...on
    }

    var hasLanded: Bool { ["landed", "at_gate", "done"].contains(state.status) }

    var isDelayed: Bool { state.delayMinutes >= 15 }

    var forecastMinutes: Int? {
        guard let minutes = state.predictedDelayMinutes, minutes > max(state.delayMinutes, 0) else { return nil }
        return minutes
    }

    var status: LocalizedStringResource {
        switch state.status {
        case "cancelled": "status.cancelled"
        case "diverted": "status.diverted"
        case "departed": "status.departed"
        case "airborne": "status.airborne"
        case "landed": "status.landed"
        case "at_gate", "done": "status.at_gate"
        case _ where isDelayed: "status.delayed \(state.delayMinutes)"
        case "boarding_window": "status.boarding_window"
        default: "status.on_time"
        }
    }

    var tone: Tone {
        switch state.status {
        case "cancelled": .critical
        case "diverted": .warning
        case "scheduled", "boarding_window": isDelayed ? .warning : .normal
        default: .normal
        }
    }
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
