import SwiftUI

struct AddFlightView: View {
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var ident = ""
    @State private var date = Date.now
    @State private var lookup: FlightLookup?
    @State private var isSearching = false
    @State private var addingId: String?
    @State private var errorMessage: String?
    @State private var fittedHeight: CGFloat = 320
    @State private var detent = PresentationDetent.height(320)
    @State private var addedFlight: Flight?
    @State private var showsTripDetails = false
    @FocusState private var identFocused: Bool

    private var normalizedIdent: String {
        ident.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    private var dateString: String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    private var suggestions: [Airline] {
        AirlineDirectory.suggestions(for: ident)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("add.ident.placeholder", text: $ident)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.weight(.semibold))
                        .focused($identFocused)
                        .onSubmit { Task { await search() } }
                    DatePicker("add.date", selection: $date, displayedComponents: .date)
                } footer: {
                    Text("add.footer")
                }

                if !suggestions.isEmpty {
                    Section("add.airlines") {
                        ForEach(suggestions) { airline in
                            Button {
                                ident = airline.iata
                            } label: {
                                HStack(spacing: 12) {
                                    AirlineMark(code: airline.iata, size: 28)
                                    Text(airline.name)
                                    Spacer()
                                    Text(airline.iata).foregroundStyle(Palette.inkSecondary)
                                }
                            }
                            .tint(.primary)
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
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height + $0.contentInsets.top } action: { _, height in
                fit(to: height)
            }
            .navigationTitle("add.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("action.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSearching {
                        ProgressView()
                    } else {
                        Button("add.search") { Task { await search() } }
                            .disabled(normalizedIdent.count < 3 || !normalizedIdent.contains(where: \.isNumber))
                    }
                }
            }
            .onChange(of: ident) { lookup = nil }
            .onChange(of: date) { lookup = nil }
            .onAppear { identFocused = true }
            .navigationDestination(isPresented: $showsTripDetails) {
                if let addedFlight {
                    SeatEditorView(flight: addedFlight, isAddingFlight: true, onSaved: { _ in finish() }, onClose: finish)
                }
            }
        }
        .presentationDetents([.height(fittedHeight), .large], selection: $detent)
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func results(_ lookup: FlightLookup) -> some View {
        if !lookup.candidates.isEmpty {
            Section("add.results") {
                ForEach(lookup.candidates) { candidate in
                    CandidateRow(candidate: candidate, isAdding: addingId == candidate.faFlightId) {
                        Task { await add(faFlightId: candidate.faFlightId) }
                    }
                }
            }
        } else if lookup.searchableAt != nil {
            Section {
                Text("add.too_early").foregroundStyle(Palette.inkSecondary)
                Button("add.add_anyway") { Task { await add(faFlightId: nil) } }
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

    private func fit(to contentHeight: CGFloat) {
        let height = (contentHeight + 16).rounded()
        guard abs(height - fittedHeight) > 1 else { return }
        let isFitted = detent != .large
        fittedHeight = height
        if isFitted { detent = .height(height) }
    }

    private func finish() {
        Task { await store.refresh() }
        dismiss()
    }

    private func add(faFlightId: String?) async {
        guard let client = store.client else { return }
        addingId = faFlightId ?? ""
        defer { addingId = nil }
        do {
            let result = try await client.addFlight(ident: normalizedIdent, date: dateString, faFlightId: faFlightId)
            await store.refresh()
            guard case .added(let flight) = result else { return dismiss() }
            addedFlight = flight
            detent = .large
            showsTripDetails = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct CandidateRow: View {
    let candidate: FlightCandidate
    let isAdding: Bool
    let onAdd: () -> Void

    private func stop(_ code: String?, _ city: String?, _ time: Date?, _ zone: String?) -> FlightStop {
        .init(code: code ?? "?", city: city, time: time, timeZone: zone.flatMap(TimeZone.init(identifier:)) ?? .current, color: Palette.accent)
    }

    var body: some View {
        Button(action: onAdd) {
            FlightSummaryRow(
                airlineCode: airlineDesignator(of: candidate.ident),
                ident: candidate.ident,
                origin: stop(candidate.origin, candidate.originCity, candidate.scheduledOut, candidate.originTimeZone),
                destination: stop(candidate.destination, candidate.destinationCity, candidate.scheduledIn, candidate.destinationTimeZone)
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
