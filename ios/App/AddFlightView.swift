import SwiftUI

struct AddFlightView: View {
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var ident = ""
    @State private var date = Date.now
    @State private var candidates: [FlightCandidate] = []
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private var normalizedIdent: String {
        ident.uppercased().filter { $0.isLetter || $0.isNumber }
    }

    private var dateString: String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("add.ident.placeholder", text: $ident)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.weight(.semibold))
                    DatePicker("add.date", selection: $date, displayedComponents: .date)
                } footer: {
                    Text("add.footer")
                }

                if !candidates.isEmpty {
                    Section("add.candidates") {
                        ForEach(candidates) { candidate in
                            Button { Task { await submit(faFlightId: candidate.faFlightId) } } label: {
                                CandidateRow(candidate: candidate)
                            }
                            .tint(.primary)
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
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
                    if isSubmitting {
                        ProgressView()
                    } else {
                        Button("action.add") { Task { await submit() } }
                            .disabled(normalizedIdent.count < 3)
                    }
                }
            }
            .onChange(of: ident) { candidates = [] }
            .onChange(of: date) { candidates = [] }
        }
    }

    private func submit(faFlightId: String? = nil) async {
        guard let client = store.client else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            switch try await client.addFlight(ident: normalizedIdent, date: dateString, faFlightId: faFlightId) {
            case .added:
                await store.refresh()
                dismiss()
            case .choose(let options):
                candidates = options
                errorMessage = nil
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct CandidateRow: View {
    let candidate: FlightCandidate

    var body: some View {
        HStack {
            Text(candidate.ident).font(.headline)
            Text("\(candidate.origin ?? "?") – \(candidate.destination ?? "?")")
            Spacer()
            if let out = candidate.scheduledOut {
                Text(out, format: .dateTime.hour().minute()).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}
