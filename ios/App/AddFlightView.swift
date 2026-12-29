import SwiftUI

enum AddStep: Hashable {
    case calendar
    case trip
    case stay
}

struct AddFlightView: View {
    private enum Stage { case start, origin, destination, date, routeResults }
    private enum Chip { case origin, destination, date }

    var tripId: Int?
    var canFollow = false
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var ident = ""
    @State private var date = Date.now
    @State private var lookup: FlightLookup?
    @State private var isSearching = false
    @State private var addingId: String?
    @State private var errorMessage: String?
    @State private var addedFlight: Flight?
    @State private var path: [AddStep] = []
    @State private var routeMode = false
    @State private var origin: AirportInfo?
    @State private var destination: AirportInfo?
    @State private var routeDate: Date?
    @State private var routeLookup: FlightLookup?
    @State private var showsDatePicker = false
    @State private var suggestions: [Airline] = []
    @State private var airportSuggestions: [AirportInfo] = []
    @State private var isFollowing = false
    @State private var travelerName = ""
    @FocusState private var identFocused: Bool

    private var stage: Stage {
        if origin == nil { return routeMode ? .origin : .start }
        if destination == nil { return .destination }
        return routeDate == nil ? .date : .routeResults
    }

    private var normalizedIdent: String {
        ident.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    private var canSearch: Bool {
        normalizedIdent.count >= 3 && normalizedIdent.contains(where: \.isNumber)
    }

    private var dateString: String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }


    private var recentAirlines: [Airline] {
        var seen = Set<String>()
        return store.flights
            .map { airlineDesignator(of: $0.attributes?.ident ?? $0.ident) }
            .filter { seen.insert($0).inserted }
            .compactMap { code in AirlineDirectory.name(for: code).map { Airline(iata: code, name: $0) } }
    }

    private var recentAirports: [AirportInfo] {
        var seen = Set<String>([origin?.iata].compactMap { $0 })
        return store.flights
            .flatMap { [$0.attributes?.originIata, $0.attributes?.destinationIata].compactMap { $0 } }
            .filter { seen.insert($0).inserted }
            .compactMap(AirportDirectory.airport)
    }

    private var subtitle: LocalizedStringKey {
        switch stage {
        case .start: "add.subtitle"
        case .origin: "route.origin_prompt"
        case .destination: "route.destination_prompt"
        case .date: "route.date_prompt"
        case .routeResults: "route.results_prompt"
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                header
                List {
                    switch stage {
                    case .start: startContent
                    case .origin, .destination: airportContent
                    case .date: dateContent
                    case .routeResults: routeResultsContent
                    }
                    if let errorMessage {
                        Section {
                            Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
                        }
                    }
                }
                .listStyle(.plain)
                .scrollDismissesKeyboard(.interactively)
            }
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: ident) {
                lookup = nil
                suggestions = stage == .start ? AirlineDirectory.suggestions(for: ident) : []
                airportSuggestions = AirportDirectory.suggestions(for: ident, limit: stage == .start ? 4 : 8)
            }
            .onChange(of: date) { lookup = nil }
            .onAppear { identFocused = true }
            .navigationDestination(for: AddStep.self) { step in
                switch step {
                case .calendar:
                    CalendarImportView(tripId: tripId)
                case .stay:
                    AddStayView(tripId: tripId, onDone: finish)
                case .trip:
                    if let addedFlight {
                        SeatEditorView(flight: addedFlight, isAddingFlight: true, onSaved: { _ in finish() }, onClose: finish)
                            .toolbar(.visible, for: .navigationBar)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("add.title").font(.title.weight(.bold))
                    Text(subtitle).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 12)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .background(Color(.secondarySystemBackground), in: Circle())
                }
                .tint(.primary)
                .accessibilityLabel(Text("action.close"))
            }
            HStack(spacing: 8) {
                if let origin { chip(.origin, text: origin.iata) }
                if let destination { chip(.destination, text: destination.iata) }
                if let routeDate { chip(.date, text: routeDate.formatted(.dateTime.day().month(.abbreviated))) }
                if [.start, .origin, .destination].contains(stage) {
                    searchField
                } else {
                    Spacer(minLength: 0)
                }
            }
            .font(.body)
            .frame(height: 44)
            if stage == .start {
                HStack {
                    Label("add.date", systemImage: "calendar").foregroundStyle(Palette.inkSecondary)
                    Spacer()
                    DatePicker("add.date", selection: $date, displayedComponents: .date).labelsHidden()
                }
            }
            if canFollow, stage == .start || stage == .routeResults {
                Picker("follow.who", selection: $isFollowing) {
                    Text("follow.me").tag(false)
                    Text("follow.someone").tag(true)
                }
                .pickerStyle(.segmented)
                if isFollowing {
                    TextField("follow.name_optional", text: $travelerName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 14)
                        .frame(height: 44)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Text("follow.footer").font(.footnote).foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            if stage == .start {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.inkSecondary)
            }
            TextField(LocalizedStringKey(stage == .start ? "add.ident.placeholder" : "route.airport_placeholder"), text: $ident)
                .textInputAutocapitalization(stage == .start ? .characters : .words)
                .autocorrectionDisabled()
                .submitLabel(stage == .start ? .search : .next)
                .focused($identFocused)
                .onSubmit(submit)
            if !ident.isEmpty {
                Button {
                    ident = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.inkSecondary)
                }
                .accessibilityLabel(Text("action.clear"))
            }
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func chip(_ chip: Chip, text: String) -> some View {
        Button {
            reset(from: chip)
        } label: {
            Text(verbatim: text)
                .fontWeight(.semibold)
                .padding(.horizontal, 16)
                .frame(maxHeight: .infinity)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .tint(.primary)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(Text("a11y.remove \(text)"))
    }

    @ViewBuilder
    private var startContent: some View {
        if canSearch && lookup == nil {
            Section {
                Button {
                    Task { await search() }
                } label: {
                    HStack(spacing: 12) {
                        iconCircle("airplane")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("add.search_for \(normalizedIdent)").font(.body)
                            Text(date, format: .dateTime.weekday(.wide).day().month(.wide)).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                        }
                        Spacer()
                        if isSearching { ProgressView() }
                    }
                    .padding(.vertical, 2)
                }
                .tint(.primary)
                .disabled(isSearching)
            }
        }
        if !suggestions.isEmpty {
            Section("add.airlines") {
                ForEach(suggestions) { airlineRow($0) }
            }
        }
        if !airportSuggestions.isEmpty {
            Section("add.airports") {
                ForEach(airportSuggestions) { airportButton($0, isFirst: false) }
            }
        }
        if ident.isEmpty {
            if !recentAirlines.isEmpty {
                Section("add.recent") {
                    ForEach(recentAirlines) { airlineRow($0) }
                }
            }
            Section("add.more") {
                Button {
                    routeMode = true
                    identFocused = true
                } label: {
                    moreRow("add.by_route", symbol: "point.topleft.down.to.point.bottomright.curvepath")
                }
                .tint(.primary)
                if !isFollowing {
                    NavigationLink(value: AddStep.calendar) {
                        moreRow("add.from_calendar", symbol: "calendar.badge.plus")
                    }
                    NavigationLink(value: AddStep.stay) {
                        moreRow("add.stay", symbol: "bed.double")
                    }
                }
            }
        }
        if let lookup {
            results(lookup)
        }
    }

    @ViewBuilder
    private var airportContent: some View {
        if ident.isEmpty {
            if !recentAirports.isEmpty {
                Section("add.recent") {
                    ForEach(recentAirports) { airportButton($0, isFirst: false) }
                }
            }
        } else {
            ForEach(Array(airportSuggestions.enumerated()), id: \.element.id) { index, airport in
                airportButton(airport, isFirst: index == 0)
            }
        }
    }

    @ViewBuilder
    private var dateContent: some View {
        let today = Calendar.current.startOfDay(for: .now)
        ForEach(0..<3, id: \.self) { offset in
            let day = Calendar.current.date(byAdding: .day, value: offset, to: today) ?? today
            Button {
                selectRouteDate(day)
            } label: {
                HStack(spacing: 12) {
                    iconCircle(offset == 0 ? "calendar" : "calendar.badge.clock")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(["route.today", "route.tomorrow", "route.day_after"][offset])).font(.body)
                        Text(day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated)).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                    }
                    Spacer()
                    if offset == 0 { ReturnBadge() }
                }
                .padding(.vertical, 2)
            }
            .tint(.primary)
        }
        Button {
            showsDatePicker.toggle()
        } label: {
            HStack(spacing: 12) {
                iconCircle("calendar.day.timeline.left")
                Text("route.other_date").font(.body)
            }
            .padding(.vertical, 2)
        }
        .tint(.primary)
        if showsDatePicker {
            DatePicker("add.date", selection: Binding(get: { date }, set: { selectRouteDate($0) }), displayedComponents: .date)
                .datePickerStyle(.graphical)
        }
    }

    @ViewBuilder
    private var routeResultsContent: some View {
        if isSearching {
            ProgressView().frame(maxWidth: .infinity)
        } else if let routeLookup {
            if !routeLookup.candidates.isEmpty {
                Section {
                    ForEach(routeLookup.candidates) { candidate in
                        CandidateRow(candidate: candidate, isAdding: addingId == candidate.faFlightId) {
                            Task { await add(candidate) }
                        }
                    }
                } header: {
                    Text("add.results")
                } footer: {
                    if routeLookup.searchableAt != nil { Text("add.schedule_footer") }
                }
            } else {
                Text(LocalizedStringKey(routeLookup.searchableAt != nil ? "route.too_early" : "route.none"))
                    .foregroundStyle(Palette.inkSecondary)
            }
        }
    }

    private func iconCircle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.body)
            .frame(width: 32, height: 32)
            .background(Palette.accentSoft, in: Circle())
    }

    private func moreRow(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 12) {
            iconCircle(symbol)
            Text(title).font(.body)
        }
        .padding(.vertical, 2)
    }

    private func airportButton(_ airport: AirportInfo, isFirst: Bool) -> some View {
        Button {
            selectAirport(airport)
        } label: {
            HStack {
                AirportRow(airport: airport, query: ident)
                Spacer(minLength: 8)
                if isFirst { ReturnBadge() }
            }
        }
        .tint(.primary)
    }

    private func airlineRow(_ airline: Airline) -> some View {
        Button {
            ident = airline.iata
            identFocused = true
        } label: {
            HStack(spacing: 12) {
                AirlineMark(code: airline.iata, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(airline.name).font(.body)
                    Text(airline.iata).font(.subheadline).foregroundStyle(Palette.inkSecondary)
                }
            }
            .padding(.vertical, 2)
        }
        .tint(.primary)
    }

    private func submit() {
        switch stage {
        case .start:
            if canSearch {
                Task { await search() }
            } else if let airport = airportSuggestions.first {
                selectAirport(airport)
            }
        case .origin, .destination:
            if let airport = airportSuggestions.first { selectAirport(airport) }
        case .date, .routeResults:
            break
        }
    }

    private func selectAirport(_ airport: AirportInfo) {
        ident = ""
        lookup = nil
        errorMessage = nil
        if origin == nil {
            routeMode = true
            origin = airport
            identFocused = true
        } else {
            destination = airport
            identFocused = false
        }
    }

    private func selectRouteDate(_ day: Date) {
        date = day
        routeDate = day
        showsDatePicker = false
        Task { await searchRoute() }
    }

    private func reset(from chip: Chip) {
        routeLookup = nil
        errorMessage = nil
        routeDate = nil
        if chip == .date { return }
        destination = nil
        if chip == .origin { origin = nil }
        identFocused = true
    }

    private func searchRoute() async {
        guard let client = store.client, let origin, let destination, let routeDate else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let day = routeDate.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
            let result = try await client.routeLookup(origin: origin.icao ?? origin.iata, destination: destination.icao ?? destination.iata, date: day)
            _ = await AirlineLogoLoader.loadMissing(Set(result.candidates.map { airlineDesignator(of: $0.ident) }))
            routeLookup = result
            errorMessage = nil
        } catch {
            routeLookup = nil
            errorMessage = error.localizedDescription
        }
    }

    @ViewBuilder
    private func results(_ lookup: FlightLookup) -> some View {
        if !lookup.candidates.isEmpty {
            Section {
                ForEach(lookup.candidates) { candidate in
                    CandidateRow(candidate: candidate, isAdding: addingId == candidate.faFlightId) {
                        Task { await add(candidate) }
                    }
                }
            } header: {
                Text("add.results")
            } footer: {
                if lookup.searchableAt != nil { Text("add.schedule_footer") }
            }
        } else if lookup.searchableAt != nil {
            Section {
                Text("add.too_early").foregroundStyle(Palette.inkSecondary)
                Button("add.add_anyway") { Task { await add(ident: normalizedIdent, date: dateString, faFlightId: nil) } }
                    .disabled(addingId != nil)
            }
        } else {
            Section {
                Text("error.flight_not_found").foregroundStyle(Palette.inkSecondary)
            }
        }
    }

    private func search() async {
        guard let client = store.client, normalizedIdent.count >= 3 else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let result = try await client.lookup(ident: normalizedIdent, date: dateString)
            _ = await AirlineLogoLoader.loadMissing(Set(result.candidates.map { airlineDesignator(of: $0.ident) }))
            lookup = result
            errorMessage = nil
            identFocused = false
        } catch {
            lookup = nil
            errorMessage = error.localizedDescription
        }
    }

    private func finish() {
        Task { await store.refresh() }
        dismiss()
    }

    private func add(_ candidate: FlightCandidate) async {
        let zone = candidate.originTimeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        let day = candidate.scheduledOut.map { $0.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day()) } ?? dateString
        await add(ident: candidate.ident, date: day, faFlightId: candidate.faFlightId)
    }

    private func add(ident: String, date: String, faFlightId: String?) async {
        guard let client = store.client else { return }
        addingId = faFlightId ?? ""
        defer { addingId = nil }
        do {
            let result = try await client.addFlight(ident: ident, date: date, faFlightId: faFlightId, tripId: tripId, following: isFollowing ? Following(name: travelerName.trimmingCharacters(in: .whitespaces).nilIfEmpty) : nil)
            await store.refresh()
            guard case .added(let flight) = result, !flight.isFollowed else { return dismiss() }
            addedFlight = flight
            path.append(.trip)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct CandidateRow: View {
    let candidate: FlightCandidate
    let isAdding: Bool
    let onAdd: () -> Void

    private func zone(_ identifier: String?) -> TimeZone {
        identifier.flatMap(TimeZone.init(identifier:)) ?? .current
    }

    private var departure: FlightPresentation.Times {
        .init(scheduled: candidate.scheduledOut, expected: candidate.expectedOut, timeZone: zone(candidate.originTimeZone))
    }

    private var arrival: FlightPresentation.Times {
        .init(scheduled: candidate.scheduledIn, expected: candidate.expectedIn, timeZone: zone(candidate.destinationTimeZone))
    }

    private var isCancelled: Bool { candidate.cancelled == true }
    private var hasArrived: Bool { candidate.arrived == true }
    private var hasDeparted: Bool { candidate.departed == true }

    private func stop(_ code: String?, _ city: String?, _ times: FlightPresentation.Times, dayOffset: Int = 0) -> FlightStop {
        let color = isCancelled ? Palette.critical : times.tone.color
        return .init(code: code ?? "?", city: city, time: times.display, timeZone: times.timeZone, color: color, dayOffset: dayOffset)
    }

    var body: some View {
        let departure = self.departure
        let arrival = self.arrival
        let offset = departure.display.flatMap { out in
            arrival.display.map { dayOffset(from: out, in: departure.timeZone, to: $0, in: arrival.timeZone) }
        } ?? 0
        Button(action: onAdd) {
            HStack(spacing: 12) {
                statusColumn(departure)
                    .frame(width: 72)
                FlightSummaryRow(
                    airlineCode: airlineDesignator(of: candidate.ident),
                    ident: candidate.ident,
                    origin: stop(candidate.origin, candidate.originCity, departure),
                    destination: stop(candidate.destination, candidate.destinationCity, arrival, dayOffset: offset)
                ) {
                    if isAdding {
                        ProgressView()
                    } else {
                        punctuality(departure: departure, arrival: arrival)
                    }
                }
            }
        }
        .tint(.primary)
        .disabled(isAdding)
    }

    @ViewBuilder
    private func statusColumn(_ departure: FlightPresentation.Times) -> some View {
        VStack(spacing: 4) {
            if isCancelled {
                statusIcon("xmark", tint: Palette.critical)
                statusLabel("candidate.cancelled")
            } else if hasArrived {
                statusIcon("checkmark", tint: Palette.inkSecondary)
                statusLabel("candidate.arrived")
            } else if hasDeparted {
                statusIcon("airplane", tint: Palette.inkSecondary)
                statusLabel("candidate.in_air")
            } else if let out = departure.display {
                let minutes = max(0, Int(out.timeIntervalSinceNow / 60))
                Text(verbatim: "\(minutes < 60 ? minutes : minutes < 2880 ? minutes / 60 : minutes / 1440)")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                unit(minutes)
                    .font(.caption.weight(.medium))
                    .textCase(.uppercase)
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private func unit(_ minutes: Int) -> Text {
        if minutes < 60 { return Text(LocalizedStringKey(minutes == 1 ? "candidate.minute" : "candidate.minutes")) }
        if minutes < 2880 { return Text(LocalizedStringKey(minutes / 60 == 1 ? "candidate.hour" : "candidate.hours")) }
        return Text(LocalizedStringKey(minutes / 1440 == 1 ? "candidate.day" : "candidate.days"))
    }

    private func statusIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(.title3.weight(.bold))
            .foregroundStyle(tint)
            .frame(width: 40, height: 40)
            .background(Palette.accentSoft, in: Circle())
    }

    private func statusLabel(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.caption.weight(.medium))
            .textCase(.uppercase)
            .foregroundStyle(Palette.inkSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private func punctuality(departure: FlightPresentation.Times, arrival: FlightPresentation.Times) -> some View {
        let reference = hasArrived ? arrival : departure
        let label: LocalizedStringKey = hasArrived ? "candidate.arrived_label" : hasDeparted ? "candidate.departed_label" : "candidate.departs_label"
        return HStack(spacing: 4) {
            if isCancelled {
                Text("status.cancelled").fontWeight(.semibold).foregroundStyle(Palette.critical)
            } else if candidate.planned == true {
                Text("candidate.planned").foregroundStyle(Palette.inkSecondary)
            } else {
                Text(label).foregroundStyle(Palette.inkSecondary)
                if let late = reference.lateMinutes {
                    Text("candidate.late \(late)").fontWeight(.semibold).foregroundStyle(reference.tone.color)
                } else {
                    Text("candidate.on_time").fontWeight(.semibold).foregroundStyle(Palette.positive)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}
