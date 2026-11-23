import SwiftUI

struct SeatEditorView: View {
    let flight: Flight
    let onSaved: (Flight) -> Void
    @Environment(FlightStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var seatsText: String
    @State private var group: String
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(flight: Flight, onSaved: @escaping (Flight) -> Void) {
        self.flight = flight
        self.onSaved = onSaved
        _seatsText = State(initialValue: (flight.seats ?? []).joined(separator: " "))
        _group = State(initialValue: flight.boardingGroup ?? "")
    }

    private var seats: [String]? {
        let tokens = seatsText.uppercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        let valid = tokens.allSatisfy { $0.wholeMatch(of: #/[0-9]{1,3}[A-Z]/#) != nil }
        return valid && tokens.count <= 9 ? tokens : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("seats.placeholder", text: $seatsText)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.weight(.semibold))
                } header: {
                    Text("detail.my_seat")
                } footer: {
                    Text(LocalizedStringKey(seats == nil ? "seats.invalid" : "seats.footer"))
                        .foregroundStyle(seats == nil ? Palette.critical : Palette.inkSecondary)
                }
                Section("seats.group") {
                    TextField("seats.group_placeholder", text: $group)
                        .autocorrectionDisabled()
                }
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
                    }
                }
            }
            .navigationTitle("seats.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("action.cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("action.save") { Task { await save() } }
                            .disabled(seats == nil)
                    }
                }
            }
        }
    }

    private func save() async {
        guard let client = store.client, let seats else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let trimmed = group.trimmingCharacters(in: .whitespaces)
            let updated = try await client.updateSeats(flightId: flight.id, seats: seats, boardingGroup: trimmed.isEmpty ? nil : trimmed)
            onSaved(updated)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
