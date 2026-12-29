import SwiftUI

struct FlightListView: View {
    @Environment(FlightStore.self) private var store
    @State private var isAdding = false
    @State private var isEditingSettings = false
    @State private var didLoad = false

    private var flights: [Flight] {
        store.flights
            .filter { !$0.archived || $0.isFollowed }
            .sorted { ($0.archived ? 1 : 0, $0.sortDate, $0.id) < ($1.archived ? 1 : 0, $1.sortDate, $1.id) }
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("flights.title")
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
                .sheet(isPresented: $isAdding) { AddFlightView(canFollow: true) }
                .sheet(isPresented: $isEditingSettings) { SettingsView() }
        }
    }

    @ViewBuilder
    private var content: some View {
        let flights = flights
        if store.client == nil {
            ContentUnavailableView {
                Label("list.setup.title", systemImage: "server.rack")
            } description: {
                Text("list.setup.description")
            } actions: {
                Button("settings.title") { isEditingSettings = true }
                    .buttonStyle(.prominent)
            }
        } else if flights.isEmpty && !store.hasLoaded {
            ProgressView()
        } else if flights.isEmpty {
            ContentUnavailableView {
                Label("list.empty.title", systemImage: "airplane")
            } description: {
                Text(store.errorMessage ?? (store.isOffline ? String(localized: "offline.title") : String(localized: "list.empty.description")))
            } actions: {
                Button("add.title") { isAdding = true }
                    .buttonStyle(.prominent)
            }
        } else {
            let hero = flights.first { !$0.isFollowed && ($0.presentation?.departure.display?.timeIntervalSinceNow ?? .infinity) < 48 * 3600 }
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
                            FlightCard(flight: presentation, caption: store.tripName(for: hero))
                                .padding(.vertical, 6)
                        }
                        .deleteSwipe(hero, store: store)
                    }
                }
                let others = flights.filter { $0.id != hero?.id }
                if !others.isEmpty {
                    Section {
                        ForEach(others) { flight in
                            NavigationLink(value: flight.id) { FlightRow(flight: flight, tripName: store.tripName(for: flight)) }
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
            if flight.shared != true {
                Button("action.delete", systemImage: "trash", role: .destructive) {
                    Task { await store.delete(flight) }
                }
            }
        }
    }
}

struct FlightRow: View {
    let flight: Flight
    let tripName: String?

    var body: some View {
        HStack(spacing: 12) {
            if let name = flight.travelerName, flight.isFollowed {
                Text(verbatim: name.prefix(1).uppercased())
                    .font(.headline)
                    .frame(width: 38, height: 38)
                    .background(Palette.accentSoft, in: Circle())
                    .accessibilityHidden(true)
            } else {
                AirlineMark(code: airlineDesignator(of: flight.attributes?.ident ?? flight.ident), size: 38)
            }
            if let p = flight.presentation {
                TimelineView(.everyMinute) { context in
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            leading(p, now: context.date)
                            Spacer(minLength: 0)
                            FlightRowTime(flight: p, now: context.date, alignment: .trailing)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            leading(p, now: context.date)
                            FlightRowTime(flight: p, now: context.date, alignment: .leading)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: flight.travelerName ?? flight.ident).font(.headline)
                    Text("list.pending \(flight.date)").font(.footnote).foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func leading(_ p: FlightPresentation, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if flight.isFollowed {
                Text(verbatim: flight.travelerName ?? p.attributes.ident).font(.headline)
                if let progress = p.progress(at: now) {
                    FlightProgressLine(origin: p.attributes.originIata, destination: p.attributes.destinationIata, progress: progress)
                } else {
                    Text("route.from_to \(flight.snapshot?.origin?.city ?? p.attributes.originIata) \(flight.snapshot?.destination?.city ?? p.attributes.destinationIata)")
                        .font(.footnote)
                        .foregroundStyle(Palette.inkSecondary)
                }
            } else {
                HStack(spacing: 6) {
                    Text(verbatim: p.attributes.originIata)
                    Image(systemName: "airplane").font(.caption).foregroundStyle(Palette.inkSecondary).accessibilityHidden(true)
                    Text(verbatim: p.attributes.destinationIata)
                }
                .font(.headline)
                Text(verbatim: [p.attributes.ident, tripName].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Palette.inkSecondary)
            }
        }
        .lineLimit(1)
    }
}

private struct FlightProgressLine: View {
    let origin: String
    let destination: String
    let progress: Double

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: origin)
            GeometryReader { geometry in
                let plane: CGFloat = 16
                let done = (geometry.size.width - plane) * progress
                HStack(spacing: 0) {
                    Capsule().fill(Palette.accent).frame(width: max(0, done - 1), height: 2)
                    Image(systemName: "airplane").font(.caption2).foregroundStyle(Palette.accent).frame(width: plane + 1)
                    Capsule().fill(Color(.separator)).frame(height: 2)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(minWidth: 60, idealWidth: 80, maxWidth: 140)
            .frame(height: 14)
            Text(verbatim: destination)
        }
        .font(.footnote)
        .foregroundStyle(Palette.inkSecondary)
    }
}

private struct FlightRowTime: View {
    let flight: FlightPresentation
    let now: Date
    let alignment: HorizontalAlignment

    var body: some View {
        VStack(alignment: alignment, spacing: 3) {
            headline.font(.headline)
            detail.font(.footnote)
        }
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
    }

    private var times: FlightPresentation.Times { flight.hasLeftGate ? flight.arrival : flight.departure }

    @ViewBuilder
    private var headline: some View {
        if flight.isCancelled {
            Text("status.cancelled").foregroundStyle(Palette.critical)
        } else if flight.hasLanded {
            Text("status.landed").foregroundStyle(Palette.positive)
        } else if let time = times.display {
            HStack(spacing: 5) {
                Image(systemName: flight.hasLeftGate ? "airplane.arrival" : "airplane.departure").font(.footnote).accessibilityHidden(true)
                Text(localTime(time, in: times.timeZone))
            }
            .foregroundStyle(color)
        }
    }

    private var color: Color {
        if times.isLate { return Palette.warning }
        return flight.hasLeftGate ? Palette.positive : Palette.accent
    }

    @ViewBuilder
    private var detail: some View {
        if let time = times.display {
            if flight.hasLanded {
                Text(localTime(time, in: times.timeZone)).foregroundStyle(Palette.inkSecondary)
            } else if !flight.isCancelled, let late = times.lateMinutes, late >= 15 {
                Text(verbatim: "+\(String(localized: "event.minutes \(late)"))").foregroundStyle(Palette.warning)
            } else if flight.hasLeftGate {
                Text(verbatim: time.formatted(Date.RelativeFormatStyle(presentation: .numeric, unitsStyle: .abbreviated))).foregroundStyle(Palette.inkSecondary)
            } else {
                Text(localDay(time, in: times.timeZone)).foregroundStyle(Palette.inkSecondary)
            }
        }
    }
}
