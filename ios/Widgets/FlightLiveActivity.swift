import ActivityKit
import SwiftUI
import WidgetKit

struct FlightLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { context in
            ActivityContentView(flight: presentation(context), isStale: context.isStale)
                .environment(\.colorScheme, .dark)
                .activityBackgroundTint(Palette.night)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let flight = presentation(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    AirportTime(code: flight.attributes.originIata, times: flight.departure, alignment: .leading, cancelled: flight.isCancelled)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    AirportTime(code: flight.attributes.destinationIata, times: flight.arrival, alignment: .trailing, cancelled: flight.isCancelled, dayOffset: flight.arrivalDayOffset)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            AirlineMark(code: flight.airlineCode, size: 16)
                            Text(flight.attributes.ident).font(.caption.weight(.semibold))
                        }
                        StatusPill(flight: flight, compact: true)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        if flight.flightInterval != nil, !flight.hasLanded {
                            RouteLine(flight: flight)
                        }
                        FlightFooter(flight: flight, signSize: .large)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                CompactLeading(flight: flight)
            } compactTrailing: {
                CompactTrailing(flight: flight)
            } minimal: {
                MinimalView(flight: flight)
            }
            .keylineTint(Palette.accent)
        }
        .supplementalActivityFamilies([.small])
    }

    private func presentation(_ context: ActivityViewContext<FlightActivityAttributes>) -> FlightPresentation {
        let flight = FlightPresentation(attributes: context.attributes, state: context.state)
        return context.isStale ? flight.assumingTakeoff(at: .now) : flight
    }
}

private struct ActivityContentView: View {
    @Environment(\.activityFamily) private var family
    let flight: FlightPresentation
    let isStale: Bool

    var body: some View {
        switch family {
        case .small:
            WatchView(flight: flight)
        default:
            FlightCard(flight: flight, isStale: isStale)
                .padding(16)
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }
}

private struct WatchView: View {
    let flight: FlightPresentation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                AirlineMark(code: flight.airlineCode, size: 14)
                Text(flight.attributes.ident).font(.caption2.weight(.semibold))
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    Image(systemName: flight.statusSymbol)
                    Text(flight.shortStatus)
                }
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(flight.tone.color)
            }
            HStack(alignment: .center) {
                if let countdown = flight.countdown {
                    CountdownText(target: countdown.target, fontSize: 22).foregroundStyle(countdown.tone.color)
                } else {
                    Text(flight.status).font(.headline).foregroundStyle(flight.tone.color)
                }
                Spacer(minLength: 4)
                if let sign = flight.sign {
                    SignView(sign: sign, size: .compact)
                }
            }
            if flight.flightInterval != nil, !flight.hasLanded {
                RouteLine(flight: flight)
            }
        }
        .padding(10)
    }
}

private struct CompactLeading: View {
    let flight: FlightPresentation

    var body: some View {
        if let countdown = flight.countdown {
            CountdownBadge(countdown: countdown, fontSize: 15)
        } else if flight.isCancelled {
            HStack(spacing: 3) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.critical)
                Text(flight.attributes.ident).fontWeight(.semibold)
            }
        } else {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.positive)
                Text(flight.attributes.destinationIata).fontWeight(.semibold)
            }
        }
    }
}

private struct CompactTrailing: View {
    let flight: FlightPresentation

    var body: some View {
        let times = flight.isArrivalPhase ? flight.arrival : flight.departure
        if let sign = flight.sign {
            SignView(sign: sign, size: .compact)
        } else if let display = times.display {
            Text(localTime(display, in: times.timeZone))
                .fontWeight(.semibold)
                .monospacedDigit()
                .strikethrough(flight.isCancelled)
                .foregroundStyle(flight.isCancelled ? Palette.inkSecondary : Palette.accent)
        }
    }
}

private struct MinimalView: View {
    let flight: FlightPresentation

    var body: some View {
        if flight.isCancelled {
            Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.critical)
        } else if let interval = flight.flightInterval, !flight.hasLanded {
            ProgressView(timerInterval: interval, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                Image(systemName: "airplane").font(.system(size: 9, weight: .bold))
            }
            .progressViewStyle(.circular)
            .tint(Palette.accent)
        } else if let sign = flight.sign {
            Text(sign.value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.6)
                .foregroundStyle(sign.changed ? Palette.warning : Palette.accent)
        } else {
            Image(systemName: "airplane")
        }
    }
}

#if DEBUG
#Preview("Lock screen", as: .content, using: PreviewFlights.worstCase[0].attributes) {
    FlightLiveActivity()
} contentStates: {
    PreviewFlights.demo.state
    PreviewFlights.worstCase[0].state
    PreviewFlights.worstCase[1].state
    PreviewFlights.worstCase[3].state
    PreviewFlights.worstCase[4].state
}

#Preview("Island compact", as: .dynamicIsland(.compact), using: PreviewFlights.worstCase[0].attributes) {
    FlightLiveActivity()
} contentStates: {
    PreviewFlights.demo.state
    PreviewFlights.worstCase[0].state
    PreviewFlights.worstCase[3].state
}

#Preview("Island expanded", as: .dynamicIsland(.expanded), using: PreviewFlights.worstCase[0].attributes) {
    FlightLiveActivity()
} contentStates: {
    PreviewFlights.demo.state
    PreviewFlights.worstCase[0].state
    PreviewFlights.worstCase[1].state
}
#endif
