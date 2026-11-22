import SwiftUI

struct FlightListView: View {
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false
    @State private var isEditingSettings = false

    private var hero: Flight? {
        store.flights.first { !$0.archived && $0.presentation != nil }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("list.title")
                .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("settings.title", systemImage: "gearshape") { isEditingSettings = true }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("add.title", systemImage: "plus") { isAdding = true }
                            .disabled(store.client == nil)
                    }
                }
                .refreshable { await store.refresh() }
                .task { await store.refresh() }
                .sheet(isPresented: $isAdding) { AddFlightView() }
                .sheet(isPresented: $isEditingSettings) { SettingsView() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.client == nil {
            ContentUnavailableView {
                Label("list.setup.title", systemImage: "server.rack")
            } description: {
                Text("list.setup.description")
            } actions: {
                Button("settings.title") { isEditingSettings = true }
                    .buttonStyle(.borderedProminent)
            }
        } else if store.flights.isEmpty && !store.isLoading {
            ContentUnavailableView {
                Label("list.empty.title", systemImage: "airplane")
            } description: {
                Text(store.errorMessage ?? String(localized: "list.empty.description"))
            } actions: {
                Button("add.title") { isAdding = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List {
                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.inkSecondary)
                }
                if let hero, let presentation = hero.presentation {
                    Section {
                        NavigationLink(value: hero.id) {
                            VStack(alignment: .leading, spacing: 10) {
                                FlightCard(flight: presentation)
                                if hero.liveActivityActive {
                                    Label("list.live_activity_running", systemImage: "dot.radiowaves.left.and.right")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Palette.positive)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .deleteSwipe(hero, store: store)
                    }
                }
                let others = store.flights.filter { $0.id != hero?.id }
                if !others.isEmpty {
                    Section("list.section.upcoming") {
                        ForEach(others) { flight in
                            NavigationLink(value: flight.id) { FlightRow(flight: flight) }
                                .deleteSwipe(flight, store: store)
                        }
                    }
                }
            }
        }
    }
}

private extension View {
    func deleteSwipe(_ flight: Flight, store: FlightStore) -> some View {
        swipeActions {
            Button("action.delete", systemImage: "trash", role: .destructive) {
                Task { await store.delete(flight) }
            }
        }
    }
}

private struct FlightRow: View {
    let flight: Flight

    private var title: String {
        let origin = flight.snapshot?.origin?.city ?? flight.attributes?.originIata ?? "?"
        let destination = flight.snapshot?.destination?.city ?? flight.attributes?.destinationIata ?? "?"
        return "\(origin) – \(destination)"
    }

    var body: some View {
        HStack(spacing: 12) {
            AirlineMark(code: airlineDesignator(of: flight.attributes?.ident ?? flight.ident), size: 40)
            if let p = flight.presentation {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(p.attributes.ident)
                        if let time = p.departure.display {
                            Text(verbatim: "·")
                            Text(localDay(time, in: p.departure.timeZone))
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    if let time = p.departure.display {
                        Text(localTime(time, in: p.departure.timeZone))
                            .font(.headline)
                            .monospacedDigit()
                    }
                    HStack(spacing: 3) {
                        Image(systemName: p.statusSymbol)
                        Text(p.shortStatus)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.tone.color)
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(flight.ident).font(.headline)
                    Text("list.pending \(flight.date)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 2)
    }
}
