import SwiftUI

struct FlightListView: View {
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false
    @State private var isEditingSettings = false
    @State private var didLoad = false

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
                .task {
                    guard !didLoad else { return }
                    didLoad = true
                    await store.refresh()
                }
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
                    .buttonStyle(.prominent)
            }
        } else if store.flights.isEmpty && !store.hasLoaded {
            ProgressView()
        } else if store.flights.isEmpty {
            ContentUnavailableView {
                Label("list.empty.title", systemImage: "airplane")
            } description: {
                Text(store.errorMessage ?? String(localized: "list.empty.description"))
            } actions: {
                Button("add.title") { isAdding = true }
                    .buttonStyle(.prominent)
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
                            FlightCard(flight: presentation)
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

    var body: some View {
        if let p = flight.presentation {
            FlightSummaryRow(
                airlineCode: p.airlineCode,
                ident: p.attributes.ident,
                origin: stop(p.attributes.originIata, flight.snapshot?.origin?.city, p.departure, p),
                destination: stop(p.attributes.destinationIata, flight.snapshot?.destination?.city, p.arrival, p)
            ) {
                trailing(p)
            }
        } else {
            HStack(spacing: 12) {
                AirlineMark(code: airlineDesignator(of: flight.ident), size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(flight.ident).font(.headline)
                    Text("list.pending \(flight.date)")
                        .font(.subheadline)
                        .foregroundStyle(Palette.inkSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
        }
    }

    private func stop(_ code: String, _ city: String?, _ times: FlightPresentation.Times, _ p: FlightPresentation) -> FlightStop {
        .init(code: code, city: city, time: times.display, timeZone: times.timeZone, color: p.isCancelled ? Palette.inkSecondary : times.tone.color)
    }

    @ViewBuilder
    private func trailing(_ p: FlightPresentation) -> some View {
        if let countdown = p.countdown, !p.isAtGatePhase, countdown.target.timeIntervalSinceNow < 24 * 3600 {
            HStack(spacing: 4) {
                Text(countdown.label).foregroundStyle(Palette.inkSecondary)
                CountdownText(target: countdown.target, fontSize: 15).foregroundStyle(countdown.tone.color)
            }
        } else if p.countdown == nil || p.isAtGatePhase {
            HStack(spacing: 3) {
                Image(systemName: p.statusSymbol)
                Text(p.shortStatus)
            }
            .fontWeight(.semibold)
            .foregroundStyle(p.tone.color)
        } else if let time = p.departure.display {
            Text(localDay(time, in: p.departure.timeZone)).foregroundStyle(Palette.inkSecondary)
        }
    }
}
