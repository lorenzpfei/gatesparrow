import SwiftUI

struct FlightListView: View {
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false
    @State private var isEditingSettings = false
    @State private var didLoad = false

    private var hero: Flight? {
        store.flights.first { flight in
            guard !flight.archived, let departure = flight.presentation?.departure.display else { return false }
            return departure.timeIntervalSinceNow < 48 * 3600
        }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("list.title")
                .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
                .navigationDestination(for: StayRoute.self) { StayDetailView(stayId: $0.id) }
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
        } else if store.flights.isEmpty && store.stays.isEmpty && !store.hasLoaded {
            ProgressView()
        } else if store.flights.isEmpty && store.stays.isEmpty {
            ContentUnavailableView {
                Label("list.empty.title", systemImage: "airplane")
            } description: {
                Text(store.errorMessage ?? (store.isOffline ? String(localized: "offline.title") : String(localized: "list.empty.description")))
            } actions: {
                Button("add.title") { isAdding = true }
                    .buttonStyle(.prominent)
            }
        } else {
            List {
                if store.isOffline {
                    OfflineNotice(since: APIClient.cachedAt("flights"))
                }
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
                let stays = store.stays.filter { !$0.isPast }
                if !others.isEmpty || !stays.isEmpty {
                    Section("list.section.upcoming") {
                        ForEach(TripItem.merged(flights: others, stays: stays)) { item in
                            switch item {
                            case .flight(let flight):
                                NavigationLink(value: flight.id) { FlightRow(flight: flight) }
                                    .deleteSwipe(flight, store: store)
                            case .stay(let stay):
                                NavigationLink(value: StayRoute(id: stay.id)) { StayRow(stay: stay) }
                                    .swipeActions {
                                        if stay.shared != true {
                                            Button("action.delete", systemImage: "trash", role: .destructive) {
                                                Task { await store.delete(stay) }
                                            }
                                        }
                                    }
                            }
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
            if flight.shared != true {
                Button("action.delete", systemImage: "trash", role: .destructive) {
                    Task { await store.delete(flight) }
                }
            }
        }
    }
}

private struct FlightRow: View {
    let flight: Flight

    var body: some View {
        if let p = flight.presentation {
            PresentationRow(flight: p, originCity: flight.snapshot?.origin?.city, destinationCity: flight.snapshot?.destination?.city)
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
}

struct PresentationRow: View {
    let flight: FlightPresentation
    let originCity: String?
    let destinationCity: String?

    var body: some View {
        FlightSummaryRow(
            airlineCode: flight.airlineCode,
            ident: flight.attributes.ident,
            origin: stop(flight.attributes.originIata, originCity, flight.departure),
            destination: stop(flight.attributes.destinationIata, destinationCity, flight.arrival, dayOffset: flight.arrivalDayOffset)
        ) {
            trailing
        }
    }

    private func stop(_ code: String, _ city: String?, _ times: FlightPresentation.Times, dayOffset: Int = 0) -> FlightStop {
        .init(code: code, city: city, time: times.display, timeZone: times.timeZone, color: flight.isCancelled ? Palette.inkSecondary : times.tone.color, dayOffset: dayOffset)
    }

    @ViewBuilder
    private var trailing: some View {
        if let countdown = flight.countdown, !flight.isAtGatePhase, countdown.target.timeIntervalSinceNow < 24 * 3600 {
            CountdownBadge(countdown: countdown, fontSize: 15)
        } else if flight.countdown == nil || flight.isAtGatePhase {
            HStack(spacing: 3) {
                Image(systemName: flight.statusSymbol)
                Text(flight.shortStatus)
            }
            .fontWeight(.semibold)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(flight.tone.color)
        } else if let time = flight.departure.display {
            Text(localDay(time, in: flight.departure.timeZone)).foregroundStyle(Palette.inkSecondary).fixedSize()
        }
    }
}
