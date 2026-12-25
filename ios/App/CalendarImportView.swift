import EventKit
import SwiftUI

struct CalendarFlight: Identifiable, Hashable {
    var ident: String
    var day: String
    var start: Date
    var title: String

    var id: String { "\(ident)-\(day)" }
}

enum CalendarFlightScanner {
    private static let pattern = #/\b([A-Z0-9]{2})[ ]?(\d{1,4})\b/#

    static func flights(in events: [EKEvent]) -> [CalendarFlight] {
        var seen = Set<String>()
        return events.flatMap { event -> [CalendarFlight] in
            let text = [event.title, event.location, event.notes].compactMap { $0 }.joined(separator: " ")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = event.timeZone ?? .current
            let parts = calendar.dateComponents([.year, .month, .day], from: event.startDate)
            let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
            return text.matches(of: pattern).compactMap { match in
                let airline = String(match.output.1)
                guard airline.contains(where: \.isLetter), AirlineDirectory.name(for: airline) != nil else { return nil }
                let ident = airline + String(match.output.2)
                return CalendarFlight(ident: ident, day: day, start: event.startDate, title: event.title ?? "")
            }
        }
        .filter { seen.insert($0.id).inserted }
        .sorted { $0.start < $1.start }
    }
}

struct CalendarImportView: View {
    private enum Phase { case loading, denied, loaded([CalendarFlight]) }

    var tripId: Int?
    @Environment(FlightStore.self) private var store
    @State private var phase = Phase.loading
    @State private var added = Set<String>()
    @State private var addingId: String?
    @State private var errorMessage: String?

    private func isTracked(_ flight: CalendarFlight) -> Bool {
        added.contains(flight.id) || store.flights.contains { $0.ident == flight.ident && $0.date == flight.day }
    }

    var body: some View {
        List {
            switch phase {
            case .loading:
                ProgressView().frame(maxWidth: .infinity)
            case .denied:
                Text("calendar.denied").foregroundStyle(Palette.inkSecondary)
            case .loaded(let flights) where flights.isEmpty:
                Text("calendar.none").foregroundStyle(Palette.inkSecondary)
            case .loaded(let flights):
                Section {
                    ForEach(flights) { row($0) }
                } footer: {
                    Text("calendar.footer")
                }
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(Palette.critical)
            }
        }
        .listStyle(.plain)
        .navigationTitle("calendar.title")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { await load() }
    }

    private func row(_ flight: CalendarFlight) -> some View {
        HStack(spacing: 14) {
            AirlineMark(code: airlineDesignator(of: flight.ident), size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: flight.ident).font(.body.weight(.semibold))
                Text(flight.start, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(Palette.inkSecondary)
                if !flight.title.isEmpty {
                    Text(verbatim: flight.title).font(.footnote).foregroundStyle(Palette.inkSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if isTracked(flight) {
                Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Palette.positive)
                    .accessibilityLabel(Text("calendar.added"))
            } else if addingId == flight.id {
                ProgressView()
            } else {
                Button {
                    Task { await add(flight) }
                } label: {
                    Label("action.add", systemImage: "plus.circle.fill").labelStyle(.iconOnly).font(.title3)
                }
                .tint(Palette.accent)
                .disabled(addingId != nil)
            }
        }
        .padding(.vertical, 2)
    }

    private func load() async {
        let eventStore = EKEventStore()
        guard (try? await eventStore.requestFullAccessToEvents()) == true else {
            phase = .denied
            return
        }
        let start = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
        let end = Calendar.current.date(byAdding: .day, value: 365, to: .now) ?? .now
        let events = eventStore.events(matching: eventStore.predicateForEvents(withStart: start, end: end, calendars: nil))
        phase = .loaded(CalendarFlightScanner.flights(in: events))
    }

    private func add(_ flight: CalendarFlight) async {
        guard let client = store.client else { return }
        addingId = flight.id
        defer { addingId = nil }
        do {
            switch try await client.addFlight(ident: flight.ident, date: flight.day, tripId: tripId) {
            case .added:
                added.insert(flight.id)
                errorMessage = nil
                await store.refresh()
            case .choose:
                errorMessage = String(localized: "calendar.ambiguous \(flight.ident)")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
