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
        }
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
        } catch {
            lookup = nil
            errorMessage = error.localizedDescription
        }
    }

    private func add(faFlightId: String?) async {
        guard let client = store.client else { return }
        addingId = faFlightId ?? ""
        defer { addingId = nil }
        do {
            _ = try await client.addFlight(ident: normalizedIdent, date: dateString, faFlightId: faFlightId)
            await store.refresh()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct CandidateRow: View {
    let candidate: FlightCandidate
    let isAdding: Bool
    let onAdd: () -> Void

    private var route: String {
        "\(candidate.originCity ?? candidate.origin ?? "?") – \(candidate.destinationCity ?? candidate.destination ?? "?")"
    }

    private var times: String? {
        guard let out = candidate.scheduledOut else { return nil }
        let originZone = candidate.originTimeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        let departure = localTime(out, in: originZone)
        guard let arrival = candidate.scheduledIn else { return departure }
        let destinationZone = candidate.destinationTimeZone.flatMap(TimeZone.init(identifier:)) ?? .current
        return "\(departure) – \(localTime(arrival, in: destinationZone))"
    }

    var body: some View {
        HStack(spacing: 12) {
            AirlineMark(code: airlineDesignator(of: candidate.ident), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(route).font(.headline).lineLimit(1)
                HStack(spacing: 4) {
                    Text(candidate.ident)
                    if let times {
                        Text(verbatim: "·")
                        Text(times).monospacedDigit()
                    }
                }
                .font(.subheadline)
                .foregroundStyle(Palette.inkSecondary)
            }
            Spacer(minLength: 8)
            if isAdding {
                ProgressView()
            } else {
                Button("action.add", action: onAdd)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }
}
