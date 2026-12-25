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
                    HStack(spacing: 4) {
                        AirlineMark(code: flight.airlineCode, size: 16)
                        Text(flight.attributes.ident).font(.caption.weight(.semibold))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        if flight.flightInterval != nil, !flight.hasLanded {
                            RouteLine(flight: flight)
                        }
                        FlightFooter(flight: flight, isStale: context.isStale, signSize: .large)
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
            WatchView(flight: flight, isStale: isStale)
        default:
            FlightCard(flight: flight, isStale: isStale)
                .padding(16)
                .dynamicTypeSize(...DynamicTypeSize.large)
        }
    }
}

private struct WatchView: View {
    let flight: FlightPresentation
    let isStale: Bool
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    private var isInFlight: Bool { flight.flightInterval != nil && !flight.hasLanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                leading.layoutPriority(flight.countdown == nil ? 0 : 1)
                Spacer(minLength: 0)
                trailing.layoutPriority(flight.countdown == nil ? 1 : 0)
            }
            if isInFlight, !isStale, !flight.isAssumed {
                RouteLine(flight: flight).padding(.vertical, 5)
            } else if !flight.isCancelled {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        note.fixedSize()
                        Spacer(minLength: 0)
                        if !flight.hasLeftGate, let seats = flight.state.seats {
                            Text(verbatim: seats).fontWeight(.semibold).foregroundStyle(Palette.inkSecondary).fixedSize()
                        }
                    }
                    note.minimumScaleFactor(0.7)
                }
                .font(.system(size: 12))
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(.large)
    }

    private var note: some View { FlightNote(flight: flight, isStale: isStale) }

    private func caption(_ text: Text) -> some View {
        text.font(.system(size: 12)).foregroundStyle(Palette.inkSecondary)
    }

    private var leading: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let countdown = flight.countdown {
                caption(Text(countdown.label))
                CountdownText(target: countdown.target, fontSize: 20)
            } else {
                caption(Text(verbatim: flight.attributes.ident))
                Text(flight.status)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(flight.isCancelled ? Palette.critical : Palette.accent)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if isInFlight, let landing = flight.arrival.display {
            VStack(alignment: .trailing, spacing: 0) {
                caption(Text(verbatim: flight.attributes.destinationIata))
                Text(localTime(landing, in: flight.arrival.timeZone))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(flight.arrival.tone.color)
            }
        } else if let sign = flight.sign {
            SignView(sign: sign, size: sign.value.count > 4 ? .compact : .regular, isOutlined: isLuminanceReduced)
        }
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
