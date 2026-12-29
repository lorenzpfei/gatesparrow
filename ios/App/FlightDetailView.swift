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

    init(flightId: Int) {
        self.flightId = flightId
        _flight = State(initialValue: APIClient.cached("flights/\(flightId)"))
    }

    var body: some View {
        let map = flight.flatMap(routeMap)
        ScrollView {
            VStack(spacing: 16) {
                map
                VStack(alignment: .leading, spacing: 12) {
                    if isOffline {
                        OfflineNotice(since: APIClient.cachedAt("flights/\(flightId)")).font(.footnote)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Palette.critical)
                    }
                    if let flight {
                        if let p = flight.presentation {
                            headline(flight, p)
                            JourneyCard(flight: flight, p: p, daylight: daylight(for: flight), editGate: flight.isFollowed ? nil : { isEditingSeats = true })
                            if p.isLateBeforeDeparture, let legs = flight.aircraftLegs, !legs.isEmpty {
                                AircraftLegsCard(legs: legs, p: p)
                            }
                        } else {
                            Text("detail.pending \(flight.date)").foregroundStyle(Palette.inkSecondary)
                        }
                        if flight.isFollowed {
                            FollowingCard(flight: flight, onSaved: { self.flight = $0 }, onError: { errorMessage = $0 })
                        } else {
                            travelCard(flight)
                        }
                        moreCard(flight)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
        .ignoresSafeArea(edges: map == nil ? [] : .top)
        .background(Color(.systemGroupedBackground))
        .navigationTitle(flight?.attributes?.ident ?? flight?.ident ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            ToolbarItem(placement: .primaryAction) {
                Menu("action.more", systemImage: "ellipsis") {
                    if let flight { liveActivityButton(flight) }
                    Button("action.delete", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
                }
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
        .globeFullScreen(isPresented: $showsRoute, view: routeView, route: RouteGlobe(radius: routeRadius, location: flight.flatMap(location), showsNight: flight?.archived == false, daylight: flight.flatMap(daylight)) { date in
            flight.flatMap { progress(of: $0, at: date) }
        }) {
            GlobeData(flights: flight.map { [$0] } ?? [], stays: [], visited: [])
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func routeMap(_ flight: Flight) -> FlightRouteMap? {
        FlightRouteMap(flight: flight, location: location(for: flight), progress: { progress(of: flight, at: $0) }, open: { view, radius in
            routeView = view
            routeRadius = radius
            showsRoute = true
        })
    }

    private func daylight(for flight: Flight) -> Daylight? {
        flight.archived ? nil : Daylight(flight: flight)
    }

    private func progress(of flight: Flight, at date: Date) -> Double? {
        flight.presentation?.progress(at: date)
    }

    private func location(for flight: Flight) -> DeviceLocation? {
        !flight.isFollowed && flight.presentation?.isTravelTime(at: .now) == true ? deviceLocation : nil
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

    private func headline(_ flight: Flight, _ p: FlightPresentation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                AirlineMark(code: p.airlineCode, size: 18)
                Text(verbatim: [flight.isFollowed ? flight.travelerName : nil, [AirlineDirectory.name(for: p.airlineCode), p.attributes.ident].compactMap { $0 }.joined(separator: " ")].compactMap { $0 }.joined(separator: " · "))
            }
            .font(.subheadline)
            .foregroundStyle(Palette.inkSecondary)
            Text("route.from_to \(flight.snapshot?.origin?.city ?? p.attributes.originIata) \(flight.snapshot?.destination?.city ?? p.attributes.destinationIata)")
                .font(.title3.weight(.semibold))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { status(p) }
                VStack(alignment: .leading, spacing: 2) { status(p) }
            }
            if let minutes = p.forecastMinutes {
                ForecastNote(minutes: minutes, calm: true).padding(.top, 3)
            }
        }
    }

    @ViewBuilder
    private func status(_ p: FlightPresentation) -> some View {
        if let countdown = p.countdown {
            CountdownLabel(countdown: countdown, fontSize: 15)
        } else {
            Text(p.status).font(.subheadline.weight(.semibold)).foregroundStyle(p.isCancelled ? Palette.critical : Palette.accent)
        }
        if !p.hasLanded || p.note != nil {
            FlightNote(flight: p).font(.subheadline)
        }
    }

    @ViewBuilder
    private func liveActivityButton(_ flight: Flight) -> some View {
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
    }

    private func travelCard(_ flight: Flight) -> some View {
        let seats = flight.seats ?? []
        return Button { isEditingSeats = true } label: {
            VStack(spacing: 0) {
                if seats.isEmpty && flight.boardingGroup == nil && flight.checkedBags == nil {
                    DetailRow(title: Text("detail.seats_add"), showsChevron: true) { EmptyView() }
                } else {
                    DetailRow(title: Text("detail.my_seat"), showsChevron: true) {
                        value(seats.isEmpty ? nil : Text(verbatim: seats.joined(separator: " ")))
                        if seats.count == 1, let position = SeatPosition.of(seats[0], aircraftType: flight.snapshot?.aircraftType) {
                            Text(position.label).foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    Divider()
                    DetailRow(title: Text("seats.group")) { value(flight.boardingGroup.map { Text(verbatim: $0) }) }
                    Divider()
                    DetailRow(title: Text("detail.bags")) {
                        value(flight.checkedBags.map { Text(LocalizedStringKey($0 ? "detail.bags_checked" : "bags.carry_on_only")) })
                    }
                }
            }
            .detailCard()
        }
        .buttonStyle(.plain)
    }

    private func value(_ text: Text?) -> some View {
        (text ?? Text("label.not_available"))
            .fontWeight(text == nil ? .regular : .semibold)
            .foregroundStyle(text == nil ? Palette.inkSecondary : Palette.accent)
    }

    @ViewBuilder
    private func moreCard(_ flight: Flight) -> some View {
        let latest = HistoryEntry.entries(for: flight).first
        let type = flight.snapshot?.aircraftType.map { AircraftTypes.name(for: $0) ?? $0 }
        let hasAircraft = type != nil || flight.snapshot?.registration != nil || photo != nil
        if hasAircraft || latest != nil {
            VStack(spacing: 0) {
                if hasAircraft {
                    NavigationLink {
                        AircraftView(flight: flight, photo: photo)
                    } label: {
                        HStack(spacing: 12) {
                            if let image = photo?.image {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 64, height: 44)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                if let type { Text(verbatim: type).fontWeight(.semibold) } else { Text("detail.aircraft").fontWeight(.semibold) }
                                if let registration = flight.snapshot?.registration {
                                    Text(verbatim: registration).font(.footnote).foregroundStyle(Palette.inkSecondary)
                                }
                                if let photo {
                                    Text("detail.photo_credit \(photo.photographer)").font(.caption2).foregroundStyle(Palette.inkSecondary)
                                }
                            }
                            Spacer(minLength: 8)
                            RowChevron()
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                }
                if hasAircraft, latest != nil { Divider() }
                if let latest {
                    NavigationLink {
                        HistoryView(flight: flight)
                    } label: {
                        DetailRow(title: Text("detail.events"), showsChevron: true) {
                            Text("\(Text(latest.title)), \(Text(latest.date, format: .dateTime.hour().minute()))")
                                .font(.subheadline)
                                .foregroundStyle(Palette.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .detailCard()
        }
    }
}

private extension View {
    func detailCard() -> some View {
        padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct RowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

private struct DetailRow<Value: View>: View {
    let title: Text
    var showsChevron = false
    @ViewBuilder let value: Value

    var body: some View {
        HStack(spacing: 6) {
            title
            Spacer(minLength: 12)
            value
            if showsChevron { RowChevron() }
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }
}

private struct JourneyCard: View {
    let flight: Flight
    let p: FlightPresentation
    let daylight: Daylight?
    let editGate: (() -> Void)?
    @ScaledMetric(relativeTo: .body) private var timeWidth: CGFloat = 58

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { editGate?() } label: {
                stop(times: p.departure, isReached: p.hasLeftGate, city: flight.snapshot?.origin?.city ?? p.attributes.originIata, details: departureDetails, sign: departureSign)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(editGate != nil && !p.hasLeftGate && !p.isCancelled)
            HStack(spacing: 12) {
                Color.clear.frame(width: timeWidth, height: 1)
                Rectangle().fill(Color(.separator)).frame(width: 1.5).frame(width: 9)
                if let duration {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("detail.flight_time \(duration)")
                        if let daylight, let summary = daylight.summary(at: .now) {
                            Label { Text(summary) } icon: { Image(systemName: daylight.isLight(at: .now) ? "sun.max.fill" : "moon.fill") }
                                .labelStyle(.titleAndIcon)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.vertical, 12)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 28)
            stop(times: p.arrival, isReached: p.hasLanded, city: flight.snapshot?.destination?.city ?? p.attributes.destinationIata, details: arrivalDetails, sign: p.hasLanded ? p.sign : nil, dayOffset: p.arrivalDayOffset)
        }
        .padding(.vertical, 14)
        .detailCard()
    }

    private func stop(times: FlightPresentation.Times, isReached: Bool, city: String, details: Text?, sign: FlightPresentation.Sign?, dayOffset: Int = 0) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                if let display = times.display {
                    HStack(spacing: 1) {
                        Text(localTime(display, in: times.timeZone)).fontWeight(.semibold).strikethrough(p.isCancelled)
                        DayOffsetMark(days: dayOffset)
                    }
                    .foregroundStyle(p.isCancelled ? Palette.inkSecondary : times.tone.color)
                }
                if times.isLate, !p.isCancelled, let scheduled = times.scheduled {
                    Text(localTime(scheduled, in: times.timeZone)).font(.caption).strikethrough().foregroundStyle(Palette.inkSecondary)
                }
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: timeWidth, alignment: .leading)
            Circle()
                .strokeBorder(isReached ? Palette.accent : Palette.inkSecondary, lineWidth: 2)
                .background(Circle().fill(isReached ? Palette.accent : .clear))
                .frame(width: 9, height: 9)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: city).fontWeight(.semibold)
                details?.font(.footnote).foregroundStyle(Palette.inkSecondary)
            }
            Spacer(minLength: 0)
            if let sign { SignView(sign: sign) }
        }
        .accessibilityElement(children: .combine)
    }

    private var duration: String? {
        guard let out = p.departure.display, let landing = p.arrival.display, landing > out else { return nil }
        return Date.ComponentsFormatStyle(style: .abbreviated, fields: [.hour, .minute]).format(out..<landing)
    }

    private var departureSign: FlightPresentation.Sign? {
        guard !p.hasLeftGate, !p.isCancelled else { return nil }
        return p.state.gateOrigin.map { .init(value: $0, kind: .departureGate, changed: p.gateChanged) }
    }

    private var departureDetails: Text? {
        if departureSign != nil, let previous = p.previousGate {
            return Text("\(Text("label.gate_changed")) \(Text(previous).strikethrough())")
        }
        return joined([terminal(p.state.terminalOrigin), departureSign == nil ? gate(p.state.gateOrigin) : nil])
    }

    private var arrivalDetails: Text? {
        let shown = p.hasLanded ? p.sign?.kind : nil
        let belt = shown == .baggageBelt ? nil : p.state.baggageClaim.map { "\(String(localized: "label.baggage_belt")) \($0)" }
        let exit = shown == .exit ? nil : p.state.arrivalExit.map { "\(String(localized: "label.exit")) \($0)" }
        return joined([terminal(p.state.terminalDestination), gate(p.state.gateDestination), belt, exit])
    }

    private func terminal(_ value: String?) -> String? { value.map { "\(String(localized: "label.terminal")) \($0)" } }

    private func gate(_ value: String?) -> String { "\(String(localized: "label.gate")) \(value ?? String(localized: "label.not_available"))" }

    private func joined(_ parts: [String?]) -> Text? {
        let known = parts.compactMap { $0 }
        return known.isEmpty ? nil : Text(verbatim: known.joined(separator: " · "))
    }
}

private struct FollowingCard: View {
    let flight: Flight
    let onSaved: (Flight) -> Void
    let onError: (String) -> Void
    @Environment(FlightStore.self) private var store
    @State private var name: String
    @State private var pickup: Bool
    @FocusState private var isEditingName: Bool

    init(flight: Flight, onSaved: @escaping (Flight) -> Void, onError: @escaping (String) -> Void) {
        self.flight = flight
        self.onSaved = onSaved
        self.onError = onError
        _name = State(initialValue: flight.travelerName ?? "")
        _pickup = State(initialValue: flight.pickup == true)
    }

    private var canPickUp: Bool {
        guard let p = flight.presentation else { return !flight.archived }
        return !flight.archived && !p.hasLanded && !p.isCancelled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("follow.name")
                TextField("follow.name_optional", text: $name)
                    .multilineTextAlignment(.trailing)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused($isEditingName)
            }
            .frame(minHeight: 46)
            if canPickUp {
                Divider()
                Toggle(isOn: $pickup) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("follow.pickup")
                        Text("follow.pickup_footer").font(.footnote).foregroundStyle(Palette.inkSecondary)
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .detailCard()
        .onChange(of: isEditingName) { _, isEditing in
            if !isEditing, trimmedName != flight.travelerName { save() }
        }
        .onChange(of: pickup) { _, value in
            if value != (flight.pickup == true) { save() }
        }
    }

    private var trimmedName: String? { name.trimmingCharacters(in: .whitespaces).nilIfEmpty }

    private func save() {
        guard let client = store.client else { return }
        Task {
            do {
                onSaved(try await client.setFollowing(flightId: flight.id, name: trimmedName, pickup: pickup))
                await store.refresh()
            } catch {
                pickup = flight.pickup == true
                onError(error.localizedDescription)
            }
        }
    }
}

private struct AircraftLegsCard: View {
    let legs: [AircraftLeg]
    let p: FlightPresentation

    private static let minimumTurnaround: TimeInterval = 35 * 60

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let last = legs.last {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: causesDelay(last) ? "clock.badge.exclamationmark" : "airplane.arrival")
                        .frame(width: 22)
                        .accessibilityHidden(true)
                    explanation(last)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(causesDelay(last) ? Palette.warning : Palette.accent)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .background { Rectangle().fill(causesDelay(last) ? Palette.warningSoft : Palette.accentSoft) }
                .padding(.horizontal, -14)
            }
            VStack(alignment: .leading, spacing: 12) {
                ForEach(legs, id: \.self) { leg in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: symbol(leg.status))
                            .foregroundStyle(leg.status == .waiting ? Palette.inkSecondary : Palette.accent)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("route.from_to \(leg.originCity) \(leg.destinationCity)")
                                .fontWeight(leg.status == .airborne ? .semibold : .regular)
                            Text("\(Text(verbatim: leg.ident)) · \(progress(leg))")
                                .font(.footnote)
                                .foregroundStyle(Palette.inkSecondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 14)
        }
        .monospacedDigit()
        .detailCard()
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func causesDelay(_ leg: AircraftLeg) -> Bool {
        guard leg.status != .landed, let scheduled = p.departure.scheduled else { return false }
        return leg.in > scheduled.addingTimeInterval(-Self.minimumTurnaround)
    }

    private func explanation(_ leg: AircraftLeg) -> Text {
        if leg.status == .landed { return Text("aircraft.arrived \(leg.arrival)") }
        guard causesDelay(leg) else { return Text("aircraft.arrives \(leg.destinationCity) \(leg.arrival)") }
        guard p.isDelayed else { return Text("aircraft.reason_expected \(leg.arrival)") }
        return Text("aircraft.reason \(String(localized: "event.minutes \(p.state.delayMinutes)")) \(leg.arrival)")
    }

    private func progress(_ leg: AircraftLeg) -> Text {
        switch leg.status {
        case .waiting: Text("aircraft.leg_waiting \(leg.departure)")
        case .airborne: Text("aircraft.leg_airborne \(leg.arrival)")
        case .landed: Text("aircraft.leg_landed \(leg.arrival)")
        }
    }

    private func symbol(_ status: AircraftLeg.Status) -> String {
        switch status {
        case .waiting: "clock"
        case .airborne: "airplane"
        case .landed: "checkmark.circle.fill"
        }
    }
}

private struct AircraftView: View {
    let flight: Flight
    let photo: AircraftPhoto?

    var body: some View {
        List { aircraftSection(flight) }
            .navigationTitle("detail.aircraft")
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func aircraftSection(_ flight: Flight) -> some View {
        let operatedBy = operatedBy(flight)
        if let snapshot = flight.snapshot, snapshot.aircraftType != nil || snapshot.registration != nil || photo != nil || operatedBy != nil {
            Section {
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
}

private struct HistoryView: View {
    let flight: Flight

    var body: some View {
        List { eventsSection(flight) }
            .navigationTitle("detail.events")
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func sourceNote(_ flight: Flight, _ p: FlightPresentation) -> some View {
        if flight.source?.provider == "schedule" {
            Text("detail.source.schedule")
        } else if let source = flight.source, let updated = source.updatedAt {
            let time = updated.formatted(date: .omitted, time: .shortened)
            if source.provider == "manual" {
                Text("detail.source.manual")
            } else if source.provider == "airport" {
                Text("detail.source.airport \(flight.snapshot?.origin?.city ?? p.attributes.originIata) \(time)")
            } else {
                Text("detail.source.flightaware \(time)")
            }
        }
        if p.boardingAt != nil {
            Text("detail.source.boarding_manual")
        }
        if p.state.boardingEstimated {
            Text("detail.source.boarding_estimated")
        }
    }

    @ViewBuilder
    private func eventsSection(_ flight: Flight) -> some View {
        let entries = HistoryEntry.entries(for: flight)
        if !entries.isEmpty {
            Section {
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
            } footer: {
                if let p = flight.presentation {
                    VStack(alignment: .leading, spacing: 4) { sourceNote(flight, p) }
                }
            }
        }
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
