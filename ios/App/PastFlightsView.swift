import SwiftUI

struct FlightStats {
    static let earthCircumferenceKm = 40_075.0
    static let moonDistanceKm = 384_400.0

    private(set) var flights = 0
    private(set) var distanceKm = 0.0
    private(set) var flightTime: TimeInterval = 0
    private(set) var airports = 0
    private(set) var countryCodes = Set<String>()
    private(set) var airlines = 0
    private(set) var longest: (route: String, km: Double)?
    private(set) var stays = 0
    private(set) var nights = 0

    var countries: Int { countryCodes.count }
    var earthLaps: Double { distanceKm / Self.earthCircumferenceKm }
    var moonShare: Double { distanceKm / Self.moonDistanceKm }

    init(_ all: [Flight], stays pastStays: [Stay] = []) {
        let flown = all.filter { $0.state != "cancelled" }
        flights = flown.count
        var airportCodes = Set<String>()
        var airlineCodes = Set<String>()
        for flight in flown {
            let snapshot = flight.snapshot
            let codes = [snapshot?.origin, snapshot?.destination].compactMap { $0?.iata ?? $0?.code }
            airportCodes.formUnion(codes)
            countryCodes.formUnion(codes.compactMap { AirportDirectory.airport($0)?.cc })
            airlineCodes.insert(airlineDesignator(of: snapshot?.identIata ?? flight.ident))
            if let km = flight.distanceKm {
                distanceKm += km
                if codes.count == 2, km > (longest?.km ?? 0) { longest = ("\(codes[0])–\(codes[1])", km) }
            }
            if let start = snapshot?.actualOut ?? snapshot?.actualOff ?? snapshot?.scheduledOut,
               let end = snapshot?.actualIn ?? snapshot?.actualOn ?? snapshot?.scheduledIn,
               end > start, end.timeIntervalSince(start) < 86_400 {
                flightTime += end.timeIntervalSince(start)
            }
        }
        countryCodes.formUnion(pastStays.compactMap(\.countryCode))
        stays = pastStays.count
        nights = pastStays.reduce(0) { $0 + $1.nights }
        airports = airportCodes.count
        airlines = airlineCodes.count
    }
}

private extension Flight {
    var year: Int? { Int(date.prefix(4)) }
}

private struct MonthGroup: Identifiable {
    var id: String
    var items: [TripItem]

    var title: String {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1])) else { return id }
        return date.formatted(.dateTime.month(.wide).year())
    }
}

struct PastFlightsView: View {
    @Environment(FlightStore.self) private var store
    @State private var year: Int?
    @State private var showsGlobe = false
    @State private var globeView: GeoPoint?
    @Namespace private var globeNamespace

    private var pastStays: [Stay] { store.stays.filter(\.isPast) }

    private var years: [Int] {
        Set(store.pastFlights.compactMap(\.year) + pastStays.compactMap { Int($0.checkIn.prefix(4)) }).sorted(by: >)
    }

    private var shown: [Flight] {
        guard let year else { return store.pastFlights }
        return store.pastFlights.filter { $0.year == year }
    }

    private var shownStays: [Stay] {
        guard let year else { return pastStays }
        return pastStays.filter { Int($0.checkIn.prefix(4)) == year }
    }

    private var months: [MonthGroup] {
        var groups: [MonthGroup] = []
        for item in TripItem.merged(flights: shown, stays: shownStays, descending: true) {
            let key = String(item.day.prefix(7))
            if groups.last?.id == key {
                groups[groups.count - 1].items.append(item)
            } else {
                groups.append(MonthGroup(id: key, items: [item]))
            }
        }
        return groups
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("past.title")
                .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
                .navigationDestination(for: StayRoute.self) { StayDetailView(stayId: $0.id) }
                .toolbar {
                    if years.count > 1 {
                        ToolbarItem(placement: .primaryAction) {
                            Picker("past.year", selection: $year) {
                                Text("past.all_years").tag(Int?.none)
                                ForEach(years, id: \.self) { Text(verbatim: String($0)).tag(Int?.some($0)) }
                            }
                            .pickerStyle(.menu)
                        }
                    }
                }
                .refreshable { await store.refreshPast() }
                .task { await store.refreshPast() }
                .globeFullScreen(isPresented: $showsGlobe, namespace: globeNamespace, view: globeView) {
                    GlobeData(flights: shown, stays: shownStays, visited: FlightStats(shown, stays: shownStays).countryCodes)
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.client == nil || (store.pastFlights.isEmpty && pastStays.isEmpty && store.hasLoadedPast) {
            ContentUnavailableView("past.empty.title", systemImage: "clock.arrow.circlepath", description: Text("past.empty.description"))
        } else if store.pastFlights.isEmpty && pastStays.isEmpty {
            ProgressView()
        } else {
            let stats = FlightStats(shown, stays: shownStays)
            List {
                if store.isOffline {
                    OfflineNotice(since: APIClient.cachedAt("flights/past"))
                }
                Section {
                    let globe = GlobeData(flights: shown, stays: shownStays, visited: stats.countryCodes)
                    if !globe.stops.isEmpty {
                        GlobePreview(data: globe, namespace: globeNamespace, view: $globeView) { showsGlobe = true }
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                    DistanceSummary(stats: stats)
                        .listRowBackground(Color.clear)
                }
                Section("past.overview") {
                    LabeledContent("past.flights") { Text(stats.flights, format: .number) }
                    LabeledContent("past.time_on_board") {
                        Text(Duration.seconds(stats.flightTime), format: .units(allowed: [.hours, .minutes], width: .abbreviated))
                    }
                    LabeledContent("past.airports") { Text(stats.airports, format: .number) }
                    LabeledContent("past.countries") { Text(stats.countries, format: .number) }
                    LabeledContent("past.airlines") { Text(stats.airlines, format: .number) }
                    if let longest = stats.longest {
                        LabeledContent("past.longest") {
                            Text(verbatim: "\(longest.route), \(distance(longest.km))")
                        }
                    }
                    if stats.stays > 0 {
                        LabeledContent("past.stays") { Text(stats.stays, format: .number) }
                        LabeledContent("past.nights") { Text(stats.nights, format: .number) }
                    }
                }
                ForEach(months) { month in
                    Section(month.title) {
                        ForEach(month.items) { item in
                            switch item {
                            case .flight(let flight):
                                NavigationLink(value: flight.id) { PastFlightRow(flight: flight) }
                                    .swipeActions {
                                        if flight.shared != true {
                                            Button("action.delete", systemImage: "trash", role: .destructive) {
                                                Task { await store.delete(flight) }
                                            }
                                        }
                                    }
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

func distance(_ km: Double) -> String {
    Measurement(value: km, unit: UnitLength.kilometers)
        .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
}

private struct DistanceSummary: View {
    let stats: FlightStats

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: distance(stats.distanceKm))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(comparison)
                .font(.subheadline)
                .foregroundStyle(Palette.inkSecondary)
        }
        .padding(.vertical, 4)
    }

    private var comparison: LocalizedStringKey {
        if stats.moonShare >= 1 {
            return "past.moon_trips \(stats.moonShare.formatted(.number.precision(.fractionLength(1))))"
        }
        if stats.earthLaps >= 1 {
            return "past.earth \(stats.earthLaps.formatted(.number.precision(.fractionLength(1))))"
        }
        return "past.earth_share \(stats.earthLaps.formatted(.percent.precision(.fractionLength(0))))"
    }
}

struct PastFlightRow: View {
    let flight: Flight

    var body: some View {
        if let p = flight.presentation {
            FlightSummaryRow(
                airlineCode: p.airlineCode,
                ident: p.attributes.ident,
                origin: stop(p.attributes.originIata, flight.snapshot?.origin?.city, p.departure),
                destination: stop(p.attributes.destinationIata, flight.snapshot?.destination?.city, p.arrival, dayOffset: p.arrivalDayOffset)
            ) {
                if p.isCancelled {
                    Text("status.cancelled").fontWeight(.semibold).foregroundStyle(Palette.critical).fixedSize()
                } else if let time = p.departure.display {
                    Text(localDay(time, in: p.departure.timeZone)).foregroundStyle(Palette.inkSecondary).fixedSize()
                }
            }
        } else {
            Text(verbatim: "\(flight.ident), \(flight.date)")
        }
    }

    private func stop(_ code: String, _ city: String?, _ times: FlightPresentation.Times, dayOffset: Int = 0) -> FlightStop {
        .init(code: code, city: city, time: times.display, timeZone: times.timeZone, color: Palette.inkSecondary, dayOffset: dayOffset)
    }
}
