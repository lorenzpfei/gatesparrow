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
    @State private var gate: String
    private let initialGate: String
    private let canEditGate: Bool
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
        initialGate = flight.contentState?.gateOrigin ?? ""
        _gate = State(initialValue: initialGate)
        canEditGate = flight.contentState != nil && flight.source?.provider != "schedule" && flight.presentation?.hasLeftGate == false
    }

    private var seats: [String]? {
        let tokens = seatsText.uppercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
        let valid = tokens.allSatisfy { $0.wholeMatch(of: #/[0-9]{1,3}[A-Z]/#) != nil }
        return valid && tokens.count <= 9 ? tokens : nil
    }

    private var trimmedGate: String { gate.trimmingCharacters(in: .whitespaces).uppercased() }

    private var isGateValid: Bool { trimmedGate == initialGate || trimmedGate.isEmpty || trimmedGate.wholeMatch(of: #/[0-9A-Z]{1,6}/#) != nil }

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
            if canEditGate, !isAddingFlight {
                Section {
                    TextField("gate.placeholder", text: $gate)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.weight(.semibold))
                } header: {
                    Text("label.gate")
                } footer: {
                    Text(LocalizedStringKey(isGateValid ? "gate.manual_footer" : "gate.invalid"))
                        .foregroundStyle(isGateValid ? Palette.inkSecondary : Palette.critical)
                }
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
                        .disabled(seats == nil || !isGateValid)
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
            var updated = try await client.updateTravelDetails(
                flightId: flight.id,
                seats: seats,
                boardingGroup: trimmed.isEmpty ? nil : trimmed,
                checkedBags: checkedBags
            )
            if trimmedGate != initialGate {
                updated = try await client.setGate(flightId: flight.id, gate: trimmedGate.isEmpty ? nil : trimmedGate)
            }
            onSaved(updated)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
