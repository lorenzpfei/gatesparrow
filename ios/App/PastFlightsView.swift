import SwiftUI

struct FlightStats {
    static let earthCircumferenceKm = 40_075.0
    static let moonDistanceKm = 384_400.0

    private(set) var flights = 0
    private(set) var distanceKm = 0.0
    private(set) var flightTime: TimeInterval = 0
    private(set) var airports = 0
    private(set) var countries = 0
    private(set) var airlines = 0
    private(set) var longest: (route: String, km: Double)?

    var earthLaps: Double { distanceKm / Self.earthCircumferenceKm }
    var moonShare: Double { distanceKm / Self.moonDistanceKm }

    init(_ all: [Flight]) {
        let flown = all.filter { $0.state != "cancelled" }
        flights = flown.count
        var airportCodes = Set<String>()
        var countryCodes = Set<String>()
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
        airports = airportCodes.count
        countries = countryCodes.count
        airlines = airlineCodes.count
    }
}

private extension Flight {
    var year: Int? { Int(date.prefix(4)) }
}

private struct MonthGroup: Identifiable {
    var id: String
    var flights: [Flight]

    var title: String {
        let parts = id.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1])) else { return id }
        return date.formatted(.dateTime.month(.wide).year())
    }
}

struct PastFlightsView: View {
    @Environment(FlightStore.self) private var store
    @State private var year: Int?

    private var years: [Int] {
        Set(store.pastFlights.compactMap(\.year)).sorted(by: >)
    }

    private var shown: [Flight] {
        guard let year else { return store.pastFlights }
        return store.pastFlights.filter { $0.year == year }
    }

    private var months: [MonthGroup] {
        var groups: [MonthGroup] = []
        for flight in shown {
            let key = String(flight.date.prefix(7))
            if groups.last?.id == key {
                groups[groups.count - 1].flights.append(flight)
            } else {
                groups.append(MonthGroup(id: key, flights: [flight]))
            }
        }
        return groups
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("past.title")
                .navigationDestination(for: Int.self) { FlightDetailView(flightId: $0) }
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
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.client == nil || (store.pastFlights.isEmpty && store.hasLoadedPast) {
            ContentUnavailableView("past.empty.title", systemImage: "clock.arrow.circlepath", description: Text("past.empty.description"))
        } else if store.pastFlights.isEmpty {
            ProgressView()
        } else {
            let stats = FlightStats(shown)
            List {
                Section {
                    DistanceSummary(stats: stats)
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
                }
                ForEach(months) { month in
                    Section(month.title) {
                        ForEach(month.flights) { flight in
                            NavigationLink(value: flight.id) { PastFlightRow(flight: flight) }
                                .swipeActions {
                                    Button("action.delete", systemImage: "trash", role: .destructive) {
                                        Task { await store.delete(flight) }
                                    }
                                }
                        }
                    }
                }
            }
        }
    }
}

private func distance(_ km: Double) -> String {
    Measurement(value: km, unit: UnitLength.kilometers)
        .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0))))
}

private struct DistanceSummary: View {
    let stats: FlightStats

    private var lap: Int { Int(stats.earthLaps) + 1 }
    private var lapProgress: Double { stats.earthLaps - Double(lap - 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: distance(stats.distanceKm))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text("past.earth \(stats.earthLaps.formatted(.number.precision(.fractionLength(stats.earthLaps < 1 ? 2 : 1))))")
                    .font(.headline)
                Text(moonLine)
                    .font(.subheadline)
                    .foregroundStyle(Palette.inkSecondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: lapProgress)
                    .tint(Palette.accent)
                HStack {
                    Text("past.lap \(lap)")
                    Spacer()
                    Text(lapProgress, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(Palette.inkSecondary)
            }
        }
        .padding(.vertical, 6)
    }

    private var moonLine: LocalizedStringKey {
        stats.moonShare < 1
            ? "past.moon_share \(stats.moonShare.formatted(.percent.precision(.fractionLength(stats.moonShare < 0.01 ? 1 : 0))))"
            : "past.moon_trips \(stats.moonShare.formatted(.number.precision(.fractionLength(1))))"
    }
}

private struct PastFlightRow: View {
    let flight: Flight

    var body: some View {
        if let p = flight.presentation {
            FlightSummaryRow(
                airlineCode: p.airlineCode,
                ident: p.attributes.ident,
                origin: stop(p.attributes.originIata, flight.snapshot?.origin?.city, p.departure, cancelled: p.isCancelled),
                destination: stop(p.attributes.destinationIata, flight.snapshot?.destination?.city, p.arrival, cancelled: p.isCancelled, dayOffset: p.arrivalDayOffset)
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

    private func stop(_ code: String, _ city: String?, _ times: FlightPresentation.Times, cancelled: Bool, dayOffset: Int = 0) -> FlightStop {
        .init(code: code, city: city, time: times.display, timeZone: times.timeZone, color: cancelled ? Palette.inkSecondary : .primary, dayOffset: dayOffset)
    }
}
