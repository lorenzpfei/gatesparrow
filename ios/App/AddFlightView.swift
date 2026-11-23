import SwiftUI

enum AddStep: Hashable {
    case calendar
    case trip
}

struct AddFlightView: View {
    private enum Stage { case start, origin, destination, date, routeResults }
    private enum Chip { case origin, destination, date }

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

    private var suggestions: [Airline] {
        AirlineDirectory.suggestions(for: ident)
    }

    private var airportSuggestions: [AirportInfo] {
        AirportDirectory.suggestions(for: ident, limit: stage == .start ? 4 : 8)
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
            .onChange(of: ident) { lookup = nil }
            .onChange(of: date) { lookup = nil }
            .onAppear { identFocused = true }
            .navigationDestination(for: AddStep.self) { step in
                switch step {
                case .calendar:
                    CalendarImportView()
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
                    Text("add.title").font(.largeTitle.weight(.bold))
                    Text(subtitle).font(.title3).foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 12)
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.semibold))
                        .frame(width: 44, height: 44)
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
            .font(.title3)
            .frame(height: 52)
            if stage == .start {
                HStack {
                    Label("add.date", systemImage: "calendar").foregroundStyle(Palette.inkSecondary)
                    Spacer()
                    DatePicker("add.date", selection: $date, displayedComponents: .date).labelsHidden()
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
                    HStack(spacing: 14) {
                        iconCircle("airplane")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("add.search_for \(normalizedIdent)").font(.title3)
                            Text(date, format: .dateTime.weekday(.wide).day().month(.wide)).foregroundStyle(Palette.inkSecondary)
                        }
                        Spacer()
                        if isSearching { ProgressView() }
                    }
                    .padding(.vertical, 4)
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
                NavigationLink(value: AddStep.calendar) {
                    moreRow("add.from_calendar", symbol: "calendar.badge.plus")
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
                HStack(spacing: 14) {
                    iconCircle(offset == 0 ? "calendar" : "calendar.badge.clock")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(["route.today", "route.tomorrow", "route.day_after"][offset])).font(.title3)
                        Text(day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated)).foregroundStyle(Palette.inkSecondary)
                    }
                    Spacer()
                    if offset == 0 { ReturnBadge() }
                }
                .padding(.vertical, 4)
            }
            .tint(.primary)
        }
        Button {
            showsDatePicker.toggle()
        } label: {
            HStack(spacing: 14) {
                iconCircle("calendar.day.timeline.left")
                Text("route.other_date").font(.title3)
            }
            .padding(.vertical, 4)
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
                Section("add.results") {
                    ForEach(routeLookup.candidates) { candidate in
                        CandidateRow(candidate: candidate, isAdding: addingId == candidate.faFlightId) {
                            Task { await add(candidate) }
                        }
                    }
                }
            } else {
                Text(LocalizedStringKey(routeLookup.searchableAt != nil ? "route.too_early" : "route.none"))
                    .foregroundStyle(Palette.inkSecondary)
            }
        }
    }

    private func iconCircle(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title3)
            .frame(width: 40, height: 40)
            .background(Palette.accentSoft, in: Circle())
    }

    private func moreRow(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 14) {
            iconCircle(symbol)
            Text(title).font(.title3)
        }
        .padding(.vertical, 4)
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
            HStack(spacing: 14) {
                AirlineMark(code: airline.iata, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(airline.name).font(.title3)
                    Text(airline.iata).foregroundStyle(Palette.inkSecondary)
                }
            }
            .padding(.vertical, 4)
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
            Section("add.results") {
                ForEach(lookup.candidates) { candidate in
                    CandidateRow(candidate: candidate, isAdding: addingId == candidate.faFlightId) {
                        Task { await add(candidate) }
                    }
                }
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
            let result = try await client.addFlight(ident: ident, date: date, faFlightId: faFlightId)
            await store.refresh()
            guard case .added(let flight) = result else { return dismiss() }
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

    private var arrivalDayOffset: Int {
        guard let out = candidate.scheduledOut, let arrival = candidate.scheduledIn else { return 0 }
        return dayOffset(from: out, in: zone(candidate.originTimeZone), to: arrival, in: zone(candidate.destinationTimeZone))
    }

    private func stop(_ code: String?, _ city: String?, _ time: Date?, _ zone: String?, dayOffset: Int = 0) -> FlightStop {
        .init(code: code ?? "?", city: city, time: time, timeZone: self.zone(zone), color: Palette.accent, dayOffset: dayOffset)
    }

    var body: some View {
        Button(action: onAdd) {
            FlightSummaryRow(
                airlineCode: airlineDesignator(of: candidate.ident),
                ident: candidate.ident,
                origin: stop(candidate.origin, candidate.originCity, candidate.scheduledOut, candidate.originTimeZone),
                destination: stop(candidate.destination, candidate.destinationCity, candidate.scheduledIn, candidate.destinationTimeZone, dayOffset: arrivalDayOffset)
            ) {
                if isAdding {
                    ProgressView()
                } else {
                    Label("action.add", systemImage: "plus.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.title3)
                        .foregroundStyle(Palette.accent)
                }
            }
        }
        .tint(.primary)
        .disabled(isAdding)
    }
}
