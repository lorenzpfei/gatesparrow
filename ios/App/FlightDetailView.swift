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
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if let flight, let p = flight.presentation {
                header(flight, p)
                legSection("detail.departure", airport: flight.snapshot?.origin, code: p.attributes.originIata, times: p.departure,
                           actualLabel: p.state.actualOut != nil ? "detail.actual" : nil,
                           gate: p.state.gateOrigin, terminal: p.state.terminalOrigin, gateChanged: p.state.gateOriginChanged, belt: nil)
                legSection("detail.arrival", airport: flight.snapshot?.destination, code: p.attributes.destinationIata, times: p.arrival,
                           actualLabel: p.state.actualIn != nil ? "detail.actual" : nil,
                           gate: p.state.gateDestination, terminal: p.state.terminalDestination, gateChanged: false, belt: p.state.baggageClaim)
                if let minutes = p.forecastMinutes {
                    Section {
                        Label("detail.forecast \(minutes)", systemImage: "clock.badge.exclamationmark")
                    } footer: {
                        Text("detail.forecast.footer")
                    }
                }
                liveActivitySection(flight)
                aircraftSection(flight)
                eventsSection(flight)
            } else if let flight {
                Section {
                    Text("detail.pending \(flight.date)").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(flight?.attributes?.ident ?? flight?.ident ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("action.delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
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

    private func header(_ flight: Flight, _ p: FlightPresentation) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(p.attributes.originIata) – \(p.attributes.destinationIata)")
                    .font(.largeTitle.weight(.bold))
                    .fontDesign(.rounded)
                Text(p.status)
                    .font(.headline)
                    .foregroundStyle(p.tone.color)
                if let text = flight.snapshot?.statusText {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func legSection(_ title: LocalizedStringKey, airport: Flight.Airport?, code: String, times: FlightPresentation.Times,
                            actualLabel: LocalizedStringKey?, gate: String?, terminal: String?, gateChanged: Bool, belt: String?) -> some View {
        Section {
            if let name = airport?.name ?? airport?.city {
                LabeledContent(code, value: name)
            }
            if let scheduled = times.scheduled {
                LabeledContent("detail.scheduled") { timeText(scheduled, times.timeZone) }
            }
            if let expected = times.expected, expected != times.scheduled {
                LabeledContent(actualLabel ?? "detail.expected") {
                    timeText(expected, times.timeZone).foregroundStyle(times.isLate ? .orange : .primary)
                }
            }
            LabeledContent("label.gate") {
                HStack(spacing: 6) {
                    if gateChanged {
                        Image(systemName: "arrow.left.arrow.right").foregroundStyle(.orange)
                    }
                    Text(gate ?? "–").font(.title3.weight(.bold)).fontDesign(.rounded)
                        .foregroundStyle(gateChanged ? .orange : .primary)
                }
            }
            LabeledContent("label.terminal", value: terminal ?? "–")
            if let belt {
                LabeledContent("label.baggage_claim", value: belt)
            }
        } header: {
            Text(title)
        }
    }

    private func timeText(_ date: Date, _ timeZone: TimeZone) -> some View {
        Text(localTime(date, in: timeZone)).monospacedDigit()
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
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(EventDescription.title(for: event.type)!)
                                .fontWeight(event.alert ? .semibold : .regular)
                            if let change = EventDescription.change(event) {
                                Text(change).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(event.createdAt, format: .dateTime.hour().minute())
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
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
