import SwiftUI

struct SeatEditorView: View {
    let flight: Flight
    var isAddingFlight = false
    let onSaved: (Flight) -> Void
    let onClose: () -> Void
    @Environment(FlightStore.self) private var store
    @State private var seatsText: String
    @State private var group: String
    @State private var checkedBags: Bool?
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(flight: Flight, isAddingFlight: Bool = false, onSaved: @escaping (Flight) -> Void, onClose: @escaping () -> Void) {
        self.flight = flight
        self.isAddingFlight = isAddingFlight
        self.onSaved = onSaved
        self.onClose = onClose
        _seatsText = State(initialValue: (flight.seats ?? []).joined(separator: " "))
        _group = State(initialValue: flight.boardingGroup ?? "")
        _checkedBags = State(initialValue: flight.checkedBags)
    }

    private var seats: [String]? {
        let tokens = seatsText.uppercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        let valid = tokens.allSatisfy { $0.wholeMatch(of: #/[0-9]{1,3}[A-Z]/#) != nil }
        return valid && tokens.count <= 9 ? tokens : nil
    }

    var body: some View {
        Form {
            if isAddingFlight, let p = flight.presentation {
                Section {
                    FlightSummaryRow(
                        airlineCode: p.airlineCode,
                        ident: p.attributes.ident,
                        origin: FlightStop(code: p.attributes.originIata, city: flight.snapshot?.origin?.city, time: p.departure.display, timeZone: p.departure.timeZone, color: Palette.accent),
                        destination: FlightStop(code: p.attributes.destinationIata, city: flight.snapshot?.destination?.city, time: p.arrival.display, timeZone: p.arrival.timeZone, color: Palette.accent, dayOffset: p.arrivalDayOffset)
                    ) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.positive)
                    }
                }
            }
            Section {
                TextField("seats.placeholder", text: $seatsText)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.title3.weight(.semibold))
            } header: {
                Text(LocalizedStringKey(isAddingFlight ? "trip.seat_question" : "detail.my_seat"))
            } footer: {
                Text(LocalizedStringKey(seats == nil ? "seats.invalid" : "seats.footer"))
                    .foregroundStyle(seats == nil ? Palette.critical : Palette.inkSecondary)
            }
            Section("seats.group") {
                TextField("seats.group_placeholder", text: $group)
                    .autocorrectionDisabled()
            }
            Section {
                Picker("bags.question", selection: $checkedBags) {
                    Text("bags.yes").tag(Bool?.some(true))
                    Text("bags.no").tag(Bool?.some(false))
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } header: {
                Text("bags.question")
            } footer: {
                Text("bags.footer")
            }
            if let errorMessage {
                Section {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
                }
            }
        }
        .navigationTitle(LocalizedStringKey(isAddingFlight ? "trip.title" : "seats.title"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isAddingFlight)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(LocalizedStringKey(isAddingFlight ? "action.skip" : "action.cancel"), action: onClose)
            }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView()
                } else {
                    Button(LocalizedStringKey(isAddingFlight ? "action.done" : "action.save")) { Task { await save() } }
                        .disabled(seats == nil)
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
            let updated = try await client.updateTravelDetails(
                flightId: flight.id,
                seats: seats,
                boardingGroup: trimmed.isEmpty ? nil : trimmed,
                checkedBags: checkedBags
            )
            onSaved(updated)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
