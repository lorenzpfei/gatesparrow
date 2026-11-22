import ActivityKit
import SwiftUI

struct FlightDetailView: View {
    let flightId: Int
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var flight: Flight?
    @State private var errorMessage: String?
    @State private var isConfirmingDelete = false

    var body: some View {
        List {
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
            if let flight, let p = flight.presentation {
                headline(p)
                if let minutes = p.forecastMinutes {
                    forecast(minutes)
                }
                departureSection(flight, p)
                arrivalSection(flight, p)
                liveActivitySection(flight)
                aircraftSection(flight)
                eventsSection(flight)
            } else if let flight {
                Section {
                    Text("detail.pending \(flight.date)").foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .navigationTitle(flight?.attributes?.ident ?? flight?.ident ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let flight {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        AirlineMark(code: airlineDesignator(of: flight.attributes?.ident ?? flight.ident))
                        Text(flight.attributes?.ident ?? flight.ident).font(.headline)
                    }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("action.delete", systemImage: "trash") { isConfirmingDelete = true }
            }
        }
        .confirmationDialog("detail.delete.confirm", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("action.delete", role: .destructive) {
                guard let flight else { return }
                Task {
                    await store.delete(flight)
                    dismiss()
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            flight = try await store.client?.flight(id: flightId)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func headline(_ p: FlightPresentation) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let countdown = p.countdown {
                    Text(countdown.label).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                    CountdownText(target: countdown.target, fontSize: 40)
                }
                StatusPill(flight: p)
            }
            .padding(.vertical, 4)
        }
    }

    private func forecast(_ minutes: Int) -> some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "clock.badge.questionmark").foregroundStyle(Palette.inkSecondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("detail.forecast \(minutes)").font(.headline)
                    Text("detail.forecast.footer").font(.subheadline).foregroundStyle(Palette.inkSecondary)
                }
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.inkSecondary, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
    }

    private func departureSection(_ flight: Flight, _ p: FlightPresentation) -> some View {
        Section {
            StationView(
                symbol: "airplane.departure",
                code: p.attributes.originIata,
                airport: flight.snapshot?.origin,
                times: p.departure,
                isActual: p.state.actualOut != nil,
                cancelled: p.isCancelled,
                terminal: p.state.terminalOrigin,
                gate: p.state.gateOrigin,
                sign: p.isArrivalPhase ? nil : p.sign
            )
        } header: {
            Text("detail.departure")
        } footer: {
            if let out = p.departure.scheduled, let arrival = p.arrival.scheduled, arrival > out {
                Text("detail.flight_time \(Date.ComponentsFormatStyle(style: .abbreviated, fields: [.hour, .minute]).format(out..<arrival))")
            }
        }
    }

    private func arrivalSection(_ flight: Flight, _ p: FlightPresentation) -> some View {
        Section {
            StationView(
                symbol: "airplane.arrival",
                code: p.attributes.destinationIata,
                airport: flight.snapshot?.destination,
                times: p.arrival,
                isActual: p.state.actualIn != nil,
                cancelled: p.isCancelled,
                terminal: p.state.terminalDestination,
                gate: p.state.gateDestination,
                sign: p.isArrivalPhase && !p.hasLanded ? p.sign : nil
            )
            if let belt = p.state.baggageClaim {
                HStack {
                    Text("label.baggage_belt")
                    Spacer()
                    SignView(sign: .init(value: belt, kind: .baggageBelt, changed: false))
                }
            }
        } header: {
            Text("detail.arrival")
        }
    }

    private func liveActivitySection(_ flight: Flight) -> some View {
        Section {
            if store.hasLocalLiveActivity(for: flight) {
                Button("detail.live_activity.end", systemImage: "stop.circle") {
                    Task {
                        await store.endLiveActivity(for: flight)
                        await load()
                    }
                }
            } else {
                Button("detail.live_activity.start", systemImage: "play.circle") {
                    do {
                        try store.startLiveActivity(for: flight)
                        Task { await load() }
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .disabled(flight.archived || !ActivityAuthorizationInfo().areActivitiesEnabled)
            }
        } footer: {
            Text("detail.live_activity.footer")
        }
    }

    @ViewBuilder
    private func aircraftSection(_ flight: Flight) -> some View {
        if let snapshot = flight.snapshot, snapshot.aircraftType != nil || snapshot.registration != nil {
            Section("detail.aircraft") {
                if let type = snapshot.aircraftType { LabeledContent("detail.aircraft_type", value: type) }
                if let registration = snapshot.registration { LabeledContent("detail.registration", value: registration) }
            }
        }
    }

    @ViewBuilder
    private func eventsSection(_ flight: Flight) -> some View {
        let events = (flight.events ?? []).filter { EventDescription.title(for: $0.type) != nil }
        if !events.isEmpty {
            Section("detail.events") {
                ForEach(events) { event in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: EventDescription.symbol(for: event.type))
                            .foregroundStyle(Palette.inkSecondary)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(EventDescription.title(for: event.type)!)
                                .fontWeight(event.alert ? .semibold : .regular)
                            if let change = EventDescription.change(event) {
                                Text(change).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                            }
                        }
                        Spacer()
                        Text(event.createdAt, format: .dateTime.hour().minute())
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(Palette.inkSecondary)
                    }
                }
            }
        }
    }
}

private struct StationView: View {
    let symbol: String
    let code: String
    let airport: Flight.Airport?
    let times: FlightPresentation.Times
    let isActual: Bool
    let cancelled: Bool
    let terminal: String?
    let gate: String?
    let sign: FlightPresentation.Sign?

    private var timeLabel: LocalizedStringKey {
        if isActual { return "detail.actual" }
        return times.isLate ? "detail.expected" : "detail.scheduled"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(Palette.inkSecondary)
                Text(code).fontWeight(.bold)
                if let name = airport?.city ?? airport?.name {
                    Text(name).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                }
            }
            .font(.subheadline)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let display = times.display {
                            Text(localTime(display, in: times.timeZone))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .strikethrough(cancelled)
                        }
                        if times.isLate, !cancelled, let scheduled = times.scheduled {
                            Text(localTime(scheduled, in: times.timeZone))
                                .font(.subheadline)
                                .strikethrough()
                                .foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    .monospacedDigit()
                    HStack(spacing: 4) {
                        if let late = times.lateMinutes, !cancelled {
                            HStack(spacing: 2) {
                                Image(systemName: "clock")
                                Text("status.delay_short \(late)")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.warning)
                        }
                        Text(timeLabel)
                        if let terminal {
                            Text(verbatim: "·")
                            Text("label.terminal")
                            Text(terminal)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if let sign {
                        SignView(sign: sign, size: .large)
                    } else {
                        Text(gate ?? "–")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                    }
                    Text(LocalizedStringKey(sign?.changed == true ? "label.gate_changed" : "label.gate"))
                        .font(.caption)
                        .foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private enum EventDescription {
    static func title(for type: String) -> LocalizedStringResource? {
        switch type {
        case "gate_origin_changed": "event.gate_origin"
        case "gate_destination_changed": "event.gate_destination"
        case "terminal_origin_changed": "event.terminal_origin"
        case "terminal_destination_changed": "event.terminal_destination"
        case "baggage_claim_set": "event.baggage_claim"
        case "delay_changed": "event.delay"
        case "predicted_delay_changed": "event.forecast"
        case "cancelled": "status.cancelled"
        case "diverted": "status.diverted"
        default: nil
        }
    }

    static func symbol(for type: String) -> String {
        switch type {
        case "gate_origin_changed", "gate_destination_changed": "arrow.left.arrow.right"
        case "terminal_origin_changed", "terminal_destination_changed": "building.2"
        case "baggage_claim_set": "suitcase.rolling.fill"
        case "delay_changed": "clock"
        case "predicted_delay_changed": "clock.badge.questionmark"
        case "cancelled": "xmark.circle"
        default: "arrow.triangle.branch"
        }
    }

    static func change(_ event: FlightEvent) -> String? {
        if event.type == "delay_changed" || event.type == "predicted_delay_changed" {
            guard case .number(let minutes) = event.newValue else { return String(localized: "event.forecast.none") }
            return String(localized: "event.minutes \(Int(minutes))")
        }
        switch (event.oldValue.text, event.newValue.text) {
        case (let old?, let new?): return "\(old) → \(new)"
        case (nil, let new?): return new
        default: return nil
        }
    }
}
