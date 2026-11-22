import ActivityKit
import SwiftUI
import WidgetKit

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { context in
            LockScreenView(flight: FlightPresentation(attributes: context.attributes, state: context.state), isStale: context.isStale)
        } dynamicIsland: { context in
            let flight = FlightPresentation(attributes: context.attributes, state: context.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AirportTime(code: flight.attributes.originIata, times: flight.departure, alignment: .leading)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AirportTime(code: flight.attributes.destinationIata, times: flight.arrival, alignment: .trailing)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text(flight.attributes.ident).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(flight.status).font(.subheadline.weight(.semibold)).foregroundStyle(flight.tone.color)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        RouteLine(flight: flight)
                        GateRow(flight: flight)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: flight.isArrivalPhase ? "airplane.arrival" : "airplane.departure")
                    Text(flight.gate ?? flight.attributes.ident)
                        .fontWeight(.semibold)
                        .foregroundStyle(flight.gateChanged ? .orange : .primary)
                }
            } compactTrailing: {
                CompactTime(flight: flight)
            } minimal: {
                if let gate = flight.gate {
                    Text(gate).font(.caption2.weight(.bold)).minimumScaleFactor(0.6)
                } else {
                    Image(systemName: "airplane")
                }
            }
        }
    }
}

private struct LockScreenView: View {
    let flight: FlightPresentation
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(flight.attributes.ident).font(.headline)
                Spacer()
                Text(flight.status)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(flight.tone.color)
            }
            HStack(alignment: .center, spacing: 12) {
                AirportTime(code: flight.attributes.originIata, times: flight.departure, alignment: .leading)
                RouteLine(flight: flight)
                AirportTime(code: flight.attributes.destinationIata, times: flight.arrival, alignment: .trailing)
            }
            GateRow(flight: flight)
            if let minutes = flight.forecastMinutes {
                Label("activity.forecast \(minutes)", systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if isStale {
                Label("activity.stale", systemImage: "exclamationmark.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }
}

private struct AirportTime: View {
    let code: String
    let times: FlightPresentation.Times
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(code).font(.title2.weight(.bold)).fontDesign(.rounded)
            if let display = times.display {
                Text(localTime(display, in: times.timeZone))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(times.isLate ? .orange : .primary)
            }
            if times.isLate, let scheduled = times.scheduled {
                Text(localTime(scheduled, in: times.timeZone))
                    .font(.caption)
                    .monospacedDigit()
                    .strikethrough()
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct RouteLine: View {
    let flight: FlightPresentation

    var body: some View {
        if let interval = flight.flightInterval, !flight.hasLanded {
            ProgressView(timerInterval: interval, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(.primary)
        } else {
            HStack(spacing: 6) {
                Capsule().frame(height: 2)
                Image(systemName: "airplane").font(.caption)
                Capsule().frame(height: 2)
            }
            .foregroundStyle(flight.hasLanded ? .primary : .tertiary)
        }
    }
}

private struct GateRow: View {
    let flight: FlightPresentation

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 20) {
            InfoValue(label: "label.gate", value: flight.gate, prominent: true, highlighted: flight.gateChanged)
            InfoValue(label: "label.terminal", value: flight.terminal)
            if let belt = flight.state.baggageClaim, flight.isArrivalPhase {
                InfoValue(label: "label.baggage_claim", value: belt)
            }
            Spacer(minLength: 0)
            if flight.gateChanged {
                Label("label.gate_changed", systemImage: "arrow.left.arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct InfoValue: View {
    let label: LocalizedStringKey
    let value: String?
    var prominent = false
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value ?? "–")
                .font(prominent ? .title.weight(.bold) : .title3.weight(.semibold))
                .fontDesign(.rounded)
                .foregroundStyle(highlighted ? .orange : .primary)
                .contentTransition(.numericText())
        }
    }
}

private struct CompactTime: View {
    let flight: FlightPresentation

    var body: some View {
        let times = flight.isArrivalPhase ? flight.arrival : flight.departure
        if let display = times.display {
            Text(localTime(display, in: times.timeZone))
                .monospacedDigit()
                .foregroundStyle(times.isLate && flight.tone == .normal ? .orange : flight.tone.color)
        } else {
            Text(flight.status).foregroundStyle(flight.tone.color)
        }
    }
}
