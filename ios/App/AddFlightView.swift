import SwiftUI

enum AddStep: Hashable {
    case route(AirportInfo?)
    case calendar
    case trip
}

struct AddFlightView: View {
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
    @FocusState private var identFocused: Bool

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
        AirportDirectory.suggestions(for: ident, limit: 4)
    }

    private var recentAirlines: [Airline] {
        var seen = Set<String>()
        return store.flights
            .map { airlineDesignator(of: $0.attributes?.ident ?? $0.ident) }
            .filter { seen.insert($0).inserted }
            .compactMap { code in AirlineDirectory.name(for: code).map { Airline(iata: code, name: $0) } }
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                header
                List {
                    content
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
                case .route(let origin):
                    RouteSearchView(initialOrigin: origin, addingId: addingId) { candidate in
                        Task { await add(candidate) }
                    }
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
                    Text("add.subtitle").font(.title3).foregroundStyle(Palette.inkSecondary)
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
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.inkSecondary)
                TextField("add.ident.placeholder", text: $ident)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .focused($identFocused)
                    .onSubmit { Task { await search() } }
                if !ident.isEmpty {
                    Button {
                        ident = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.inkSecondary)
                    }
                    .accessibilityLabel(Text("action.clear"))
                }
            }
            .font(.title3)
            .padding(.horizontal, 14)
            .frame(height: 52)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            HStack {
                Label("add.date", systemImage: "calendar").foregroundStyle(Palette.inkSecondary)
                Spacer()
                DatePicker("add.date", selection: $date, displayedComponents: .date).labelsHidden()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var content: some View {
        if canSearch && lookup == nil {
            Section {
                Button {
                    Task { await search() }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "airplane")
                            .font(.title3)
                            .frame(width: 40, height: 40)
                            .background(Palette.accentSoft, in: Circle())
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
                ForEach(airportSuggestions) { airport in
                    NavigationLink(value: AddStep.route(airport)) { AirportRow(airport: airport) }
                }
            }
        }
        if ident.isEmpty {
            if !recentAirlines.isEmpty {
                Section("add.recent") {
                    ForEach(recentAirlines) { airlineRow($0) }
                }
            }
            Section("add.more") {
                NavigationLink(value: AddStep.route(nil)) {
                    moreRow("add.by_route", symbol: "point.topleft.down.to.point.bottomright.curvepath")
                }
                NavigationLink(value: AddStep.calendar) {
                    moreRow("add.from_calendar", symbol: "calendar.badge.plus")
                }
            }
        }
        if let lookup {
            results(lookup)
        }
        if let errorMessage {
            Section {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
    }

    private func moreRow(_ title: LocalizedStringKey, symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Palette.accentSoft, in: Circle())
            Text(title).font(.title3)
        }
        .padding(.vertical, 4)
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
