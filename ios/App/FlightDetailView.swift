import ActivityKit
import SwiftUI

struct FlightDetailView: View {
    let flightId: Int
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var flight: Flight?
    @State private var errorMessage: String?
    @State private var isConfirmingDelete = false
    @State private var isEditingSeats = false
    @State private var photo: AircraftPhoto?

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
                seatsSection(flight)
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
        .sheet(isPresented: $isEditingSeats) {
            if let flight {
                SeatEditorView(flight: flight) { updated in self.flight = updated }
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        do {
            flight = try await store.client?.flight(id: flightId)
            errorMessage = nil
            if photo == nil, let registration = flight?.snapshot?.registration {
                photo = await AircraftPhotoLoader.photo(for: registration)
            }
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

    private func seatsSection(_ flight: Flight) -> some View {
        Section("detail.my_seat") {
            ForEach(flight.seats ?? [], id: \.self) { seat in
                HStack(spacing: 10) {
                    Image(systemName: "carseat.right.fill").foregroundStyle(Palette.inkSecondary)
                    Text(seat).font(.system(.title3, design: .rounded).weight(.bold))
                    if let position = SeatPosition.of(seat, aircraftType: flight.snapshot?.aircraftType) {
                        Text(position.label).foregroundStyle(Palette.inkSecondary)
                    }
                }
            }
            if let group = flight.boardingGroup {
                LabeledContent("seats.group") {
                    Text(group).font(.system(.body, design: .rounded).weight(.bold)).foregroundStyle(Palette.accent)
                }
            }
            Button(LocalizedStringKey((flight.seats ?? []).isEmpty && flight.boardingGroup == nil ? "detail.seats_add" : "detail.seats_edit"), systemImage: "pencil") {
                isEditingSeats = true
            }
        }
    }

    @ViewBuilder
    private func aircraftSection(_ flight: Flight) -> some View {
        if let snapshot = flight.snapshot, snapshot.aircraftType != nil || snapshot.registration != nil || photo != nil {
            Section("detail.aircraft") {
                if let photo {
                    VStack(alignment: .leading, spacing: 6) {
                        AsyncImage(url: photo.thumbnailLarge.src) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Palette.accentSoft
                        }
                        .frame(height: 190)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        Link(destination: photo.link) {
                            Text("detail.photo_credit \(photo.photographer)")
                        }
                        .font(.caption)
                        .foregroundStyle(Palette.inkSecondary)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                    }
                    .listRowInsets(EdgeInsets())
                }
                if let type = snapshot.aircraftType {
                    LabeledContent("detail.aircraft_type", value: AircraftTypes.name(for: type).map { "\($0) · \(type)" } ?? type)
                }
                if let registration = snapshot.registration {
                    LabeledContent("detail.registration", value: registration)
                }
                if let cabin = cabinSummary(snapshot) {
                    LabeledContent("detail.cabin_seats", value: cabin)
                }
                if let miles = snapshot.routeDistanceMiles {
                    LabeledContent("detail.distance", value: Measurement(value: miles, unit: UnitLength.miles).formatted(.measurement(width: .abbreviated, usage: .road)))
                }
                if let feet = snapshot.filedAltitudeFeet {
                    LabeledContent("detail.cruise_altitude", value: altitude(feet))
                }
                if let knots = snapshot.filedAirspeedKnots {
                    LabeledContent("detail.cruise_speed", value: speed(knots))
                }
            }
        }
    }

    private var usesImperial: Bool { Locale.current.measurementSystem == .us }

    private func altitude(_ feet: Double) -> String {
        let value = Measurement(value: feet, unit: UnitLength.feet).converted(to: usesImperial ? .feet : .meters)
        let rounded = Measurement(value: (value.value / 100).rounded() * 100, unit: value.unit)
        return rounded.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private func speed(_ knots: Double) -> String {
        let value = Measurement(value: knots, unit: UnitSpeed.knots).converted(to: usesImperial ? .milesPerHour : .kilometersPerHour)
        return value.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    private func cabinSummary(_ snapshot: Flight.Snapshot) -> String? {
        let parts = [
            snapshot.seatsFirst.map { String(localized: "cabin.first \($0)") },
            snapshot.seatsBusiness.map { String(localized: "cabin.business \($0)") },
            snapshot.seatsCoach.map { String(localized: "cabin.economy \($0)") },
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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
