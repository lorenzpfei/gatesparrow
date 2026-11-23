import SwiftUI

struct AirportRow: View {
    let airport: AirportInfo

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "building.2")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(airport.city).font(.title3)
                Text(verbatim: [airport.iata, airport.icao, airport.name].compactMap { $0 }.joined(separator: " · "))
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

struct RouteSearchView: View {
    enum End { case origin, destination }

    let initialOrigin: AirportInfo?
    let addingId: String?
    let onAdd: (FlightCandidate) -> Void
    @Environment(FlightStore.self) private var store
    @State private var origin: AirportInfo?
    @State private var destination: AirportInfo?
    @State private var editing: End?
    @State private var query = ""
    @State private var date = Date.now
    @State private var lookup: FlightLookup?
    @State private var isSearching = false
    @State private var errorMessage: String?
    @FocusState private var queryFocused: Bool

    private var suggestions: [AirportInfo] {
        AirportDirectory.suggestions(for: query)
    }

    private var dateString: String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    var body: some View {
        List {
            Section {
                endRow(.origin, airport: origin)
                endRow(.destination, airport: destination)
                if let editing {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Palette.inkSecondary)
                        TextField(LocalizedStringKey(editing == .origin ? "route.origin_placeholder" : "route.destination_placeholder"), text: $query)
                            .autocorrectionDisabled()
                            .focused($queryFocused)
                    }
                    .font(.title3)
                }
                HStack {
                    Label("add.date", systemImage: "calendar").foregroundStyle(Palette.inkSecondary)
                    Spacer()
                    DatePicker("add.date", selection: $date, displayedComponents: .date).labelsHidden()
                }
            }
            if editing != nil, !suggestions.isEmpty {
                Section("add.airports") {
                    ForEach(suggestions) { airport in
                        Button {
                            select(airport)
                        } label: {
                            AirportRow(airport: airport)
                        }
                        .tint(.primary)
                    }
                }
            }
            if let origin, let destination, editing == nil, lookup == nil {
                Section {
                    Button {
                        Task { await search(origin, destination) }
                    } label: {
                        HStack {
                            Label("route.search \(origin.iata) \(destination.iata)", systemImage: "magnifyingglass").font(.title3)
                            Spacer()
                            if isSearching { ProgressView() }
                        }
                    }
                    .disabled(isSearching)
                }
            }
            if let lookup {
                if !lookup.candidates.isEmpty {
                    Section("add.results") {
                        ForEach(lookup.candidates) { candidate in
                            CandidateRow(candidate: candidate, isAdding: addingId == candidate.faFlightId) { onAdd(candidate) }
                        }
                    }
                } else {
                    Section {
                        Text(LocalizedStringKey(lookup.searchableAt != nil ? "route.too_early" : "route.none")).foregroundStyle(Palette.inkSecondary)
                    }
                }
            }
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("route.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onChange(of: date) { lookup = nil }
        .onAppear {
            guard origin == nil else { return }
            origin = initialOrigin
            edit(initialOrigin == nil ? .origin : .destination)
        }
    }

    private func endRow(_ end: End, airport: AirportInfo?) -> some View {
        Button {
            edit(end)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: end == .origin ? "airplane.departure" : "airplane.arrival")
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(width: 24)
                Text(LocalizedStringKey(end == .origin ? "route.from" : "route.to")).foregroundStyle(Palette.inkSecondary)
                Spacer()
                if let airport {
                    Text(verbatim: "\(airport.city) · \(airport.iata)").fontWeight(.semibold)
                } else {
                    Text("route.choose").foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .tint(.primary)
    }

    private func edit(_ end: End) {
        editing = end
        query = ""
        lookup = nil
        queryFocused = true
    }

    private func select(_ airport: AirportInfo) {
        if editing == .origin { origin = airport } else { destination = airport }
        query = ""
        if origin == nil {
            edit(.origin)
        } else if destination == nil {
            edit(.destination)
        } else {
            editing = nil
            queryFocused = false
            if let origin, let destination { Task { await search(origin, destination) } }
        }
    }

    private func search(_ origin: AirportInfo, _ destination: AirportInfo) async {
        guard let client = store.client else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            let result = try await client.routeLookup(origin: origin.icao ?? origin.iata, destination: destination.icao ?? destination.iata, date: dateString)
            _ = await AirlineLogoLoader.loadMissing(Set(result.candidates.map { airlineDesignator(of: $0.ident) }))
            lookup = result
            errorMessage = nil
        } catch {
            lookup = nil
            errorMessage = error.localizedDescription
        }
    }
}
