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
    @State private var isOffline = false
    @State private var showsRoute = false
    @State private var routeView: GeoPoint?
    @State private var routeRadius = 0.0
    @State private var deviceLocation = DeviceLocation()
    @Namespace private var routeNamespace

    init(flightId: Int) {
        self.flightId = flightId
        _flight = State(initialValue: APIClient.cached("flights/\(flightId)"))
    }

    var body: some View {
        List {
            if isOffline {
                OfflineNotice(since: APIClient.cachedAt("flights/\(flightId)"))
            }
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
                if let map = FlightRouteMap(flight: flight, namespace: routeNamespace, location: location(for: flight), progress: { progress(of: flight, at: $0) }, open: { view, radius in
                    routeView = view
                    routeRadius = radius
                    showsRoute = true
                }) {
                    Section {
                        map.listRowInsets(EdgeInsets())
                    } header: {
                        Text("detail.route")
                    } footer: {
                        if location(for: flight)?.position(at: .now) != nil {
                            Text("route.position_gps")
                        } else if progress(of: flight, at: .now) != nil {
                            Text("route.position_estimated")
                        }
                    }
                }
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
                    let ident = flight.attributes?.ident ?? flight.ident
                    HStack(spacing: 6) {
                        AirlineMark(code: airlineDesignator(of: ident))
                        VStack(alignment: .leading, spacing: 0) {
                            Text(ident).font(.headline)
                            if let airline = AirlineDirectory.name(for: airlineDesignator(of: ident)) {
                                Text(airline).font(.caption).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                            }
                        }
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
        } message: {
            if flight?.shared == true { Text("shared.delete_message") }
        }
        .sheet(isPresented: $isEditingSeats) {
            if let flight {
                NavigationStack {
                    SeatEditorView(flight: flight, onSaved: { updated in
                        self.flight = updated
                        isEditingSeats = false
                    }, onClose: { isEditingSeats = false })
                }
            }
        }
        .globeFullScreen(isPresented: $showsRoute, namespace: routeNamespace, view: routeView, route: RouteGlobe(radius: routeRadius, location: flight.flatMap(location)) { date in
            flight.flatMap { progress(of: $0, at: date) }
        }) {
            GlobeData(flights: flight.map { [$0] } ?? [], stays: [], visited: [])
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func progress(of flight: Flight, at date: Date) -> Double? {
        flight.presentation?.progress(at: date)
    }

    private func location(for flight: Flight) -> DeviceLocation? {
        flight.presentation?.isTravelTime(at: .now) == true ? deviceLocation : nil
    }

    private func load() async {
        if flight == nil {
            flight = (store.flights + store.pastFlights).first { $0.id == flightId }
        }
        await loadPhoto()
        guard let client = store.client else { return }
        do {
            flight = try await client.flight(id: flightId)
            errorMessage = nil
            isOffline = false
        } catch is URLError where flight != nil {
            isOffline = true
        } catch {
            errorMessage = error.localizedDescription
        }
        await loadPhoto()
    }

    private func loadPhoto() async {
        guard photo == nil, let registration = flight?.snapshot?.registration else { return }
        photo = await AircraftPhotoLoader.photo(for: registration)
    }

    private func headline(_ p: FlightPresentation) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if let countdown = p.countdown {
                    Text(countdown.label).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                    CountdownText(target: countdown.target, fontSize: 40)
                } else {
                    Text(p.status).font(.title.weight(.bold)).foregroundStyle(p.isCancelled ? Palette.critical : Palette.accent)
                }
                FlightNote(flight: p).font(.subheadline)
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
                sign: p.state.gateOrigin.map { .init(value: $0, kind: .departureGate, changed: p.gateChanged) },
                previousGate: p.previousGate
            )
        } header: {
            Text("detail.departure")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let out = p.departure.scheduled, let arrival = p.arrival.scheduled, arrival > out {
                    Text("detail.flight_time \(Date.ComponentsFormatStyle(style: .abbreviated, fields: [.hour, .minute]).format(out..<arrival))")
                }
                sourceNote(flight, p)
            }
        }
    }

    @ViewBuilder
    private func sourceNote(_ flight: Flight, _ p: FlightPresentation) -> some View {
        if flight.source?.provider == "schedule" {
            Text("detail.source.schedule")
        } else if let source = flight.source, let updated = source.updatedAt {
            let time = updated.formatted(date: .omitted, time: .shortened)
            if source.provider == "airport" {
                Text("detail.source.airport \(flight.snapshot?.origin?.city ?? p.attributes.originIata) \(time)")
            } else {
                Text("detail.source.flightaware \(time)")
            }
        }
        if p.state.boardingEstimated {
            Text("detail.source.boarding_estimated")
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
                sign: p.state.gateDestination.map { .init(value: $0, kind: .arrivalGate, changed: false) },
                dayOffset: p.arrivalDayOffset
            )
            HStack {
                Text(LocalizedStringKey(p.state.baggageDelivering ? "label.baggage_arriving" : "label.baggage_belt"))
                Spacer()
                if let belt = p.state.baggageClaim {
                    SignView(sign: .init(value: belt, kind: .baggageBelt, changed: false))
                } else {
                    Text("label.not_known_yet").foregroundStyle(Palette.inkSecondary)
                }
            }
            if let exit = p.state.arrivalExit {
                HStack {
                    Text("label.exit")
                    Spacer()
                    SignView(sign: .init(value: exit, kind: .exit, changed: false))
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
            if let checked = flight.checkedBags {
                Label(LocalizedStringKey(checked ? "bags.checked" : "bags.carry_on_only"), systemImage: checked ? "suitcase.rolling.fill" : "backpack.fill")
            }
            let isEmpty = (flight.seats ?? []).isEmpty && flight.boardingGroup == nil && flight.checkedBags == nil
            Button(LocalizedStringKey(isEmpty ? "detail.seats_add" : "detail.seats_edit"), systemImage: "pencil") {
                isEditingSeats = true
            }
        }
    }

    @ViewBuilder
    private func aircraftSection(_ flight: Flight) -> some View {
        let operatedBy = operatedBy(flight)
        if let snapshot = flight.snapshot, snapshot.aircraftType != nil || snapshot.registration != nil || photo != nil || operatedBy != nil {
            Section("detail.aircraft") {
                if let photo, let image = photo.image {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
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
                if let operatedBy {
                    LabeledContent("detail.operated_by", value: operatedBy)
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

    private func operatedBy(_ flight: Flight) -> String? {
        guard let snapshot = flight.snapshot, let operating = snapshot.identIata, operating != flight.attributes?.ident else { return nil }
        guard let name = snapshot.operatorIata.flatMap(AirlineDirectory.name(for:)) else { return operating }
        return "\(name) · \(operating)"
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
        let entries = HistoryEntry.entries(for: flight)
        if !entries.isEmpty {
            Section("detail.events") {
                ForEach(entries) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: entry.symbol)
                            .foregroundStyle(entry.tint)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).fontWeight(entry.emphasized ? .semibold : .regular)
                            if entry.previous != nil || entry.detail != nil {
                                HStack(spacing: 4) {
                                    if let previous = entry.previous {
                                        Text(previous).strikethrough()
                                        Image(systemName: "arrow.right").font(.caption2)
                                    }
                                    if let detail = entry.detail {
                                        Text(detail).fontWeight(entry.previous == nil ? .regular : .semibold)
                                    }
                                }
                                .font(.subheadline)
                                .foregroundStyle(Palette.inkSecondary)
                            }
                        }
                        Spacer()
                        Text(entry.date, format: .dateTime.hour().minute())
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
    var previousGate: String? = nil
    var dayOffset = 0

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
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            DayOffsetMark(days: dayOffset)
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
                    HStack(spacing: 4) {
                        Text(LocalizedStringKey(sign?.changed == true ? "label.gate_changed" : "label.gate"))
                        if let previousGate {
                            Text(previousGate).strikethrough()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct HistoryEntry: Identifiable {
    var id: String
    var date: Date
    var symbol: String
    var title: LocalizedStringResource
    var previous: String?
    var detail: String?
    var tint: Color = Palette.inkSecondary
    var emphasized = false

    static func entries(for flight: Flight) -> [HistoryEntry] {
        var shownMinutes: [String: Int] = [:]
        var entries = (flight.events ?? []).reversed().compactMap { entry(for: $0, shownMinutes: &shownMinutes) }
        let milestones: [(Date?, String, LocalizedStringResource)] = [
            (flight.snapshot?.actualOut, "arrow.turn.up.right", "history.out"),
            (flight.snapshot?.actualOff, "airplane.departure", "history.off"),
            (flight.snapshot?.actualOn, "airplane.arrival", "history.on"),
            (flight.snapshot?.actualIn, "checkmark.circle", "history.in"),
        ]
        for (date, symbol, title) in milestones {
            if let date {
                entries.append(HistoryEntry(id: symbol, date: date, symbol: symbol, title: title, tint: Palette.accent, emphasized: true))
            }
        }
        return entries.sorted { $0.date > $1.date }
    }

    private static func minutes(_ value: JSONScalar) -> Int? {
        if case .number(let minutes) = value { return Int(minutes) }
        return nil
    }

    private static func entry(for event: FlightEvent, shownMinutes: inout [String: Int]) -> HistoryEntry? {
        let base = HistoryEntry(id: event.id, date: event.createdAt, symbol: "circle", title: "history.tracking_started")
        let old = event.oldValue.text
        let new = event.newValue.text
        switch event.type {
        case "tracking_started":
            return with(base) { $0.symbol = "eye" }
        case "gate_origin_changed", "gate_destination_changed":
            guard let new else { return nil }
            let departure = event.type == "gate_origin_changed"
            guard let old else {
                return with(base) {
                    $0.symbol = "signpost.right"
                    $0.title = departure ? "event.gate_origin" : "event.gate_destination"
                    $0.detail = new
                }
            }
            return with(base) {
                $0.symbol = "arrow.left.arrow.right"
                $0.title = departure ? "history.gate_origin_changed" : "history.gate_destination_changed"
                $0.previous = old
                $0.detail = new
                $0.tint = Palette.warning
                $0.emphasized = true
            }
        case "terminal_origin_changed", "terminal_destination_changed":
            guard let old, let new else { return nil }
            return with(base) {
                $0.symbol = "building.2"
                $0.title = event.type == "terminal_origin_changed" ? "event.terminal_origin" : "event.terminal_destination"
                $0.previous = old
                $0.detail = new
            }
        case "baggage_claim_set":
            guard let new else { return nil }
            return with(base) {
                $0.symbol = "suitcase.rolling.fill"
                $0.title = "event.baggage_claim"
                $0.previous = old
                $0.detail = new
                $0.tint = Palette.accent
                $0.emphasized = true
            }
        case "delay_changed", "predicted_delay_changed":
            let value = minutes(event.newValue)
            let baseline = shownMinutes[event.type] ?? minutes(event.oldValue) ?? 0
            guard abs((value ?? 0) - baseline) >= 5 else { return nil }
            shownMinutes[event.type] = value ?? 0
            let forecast = event.type == "predicted_delay_changed"
            let detail: String = switch value {
            case let minutes? where minutes > 0: String(localized: "event.minutes \(minutes)")
            case _ where forecast: String(localized: "event.forecast.none")
            default: String(localized: "status.on_time")
            }
            return with(base) {
                $0.symbol = forecast ? "clock.badge.questionmark" : "clock"
                $0.title = forecast ? "event.forecast" : "event.delay"
                $0.detail = detail
                $0.tint = !forecast && (value ?? 0) >= 15 ? Palette.warning : Palette.inkSecondary
            }
        case "cancelled":
            return with(base) {
                $0.symbol = "xmark.circle"
                $0.title = "status.cancelled"
                $0.tint = Palette.critical
                $0.emphasized = true
            }
        case "diverted":
            return with(base) {
                $0.symbol = "arrow.triangle.branch"
                $0.title = "status.diverted"
                $0.tint = Palette.warning
                $0.emphasized = true
            }
        default:
            return nil
        }
    }

    private static func with(_ entry: HistoryEntry, _ change: (inout HistoryEntry) -> Void) -> HistoryEntry {
        var copy = entry
        change(&copy)
        return copy
    }
}
