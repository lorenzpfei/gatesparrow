import CoreLocation
import SwiftUI

struct Trip: Decodable, Identifiable, Hashable {
    var id: Int
    var ownerId: Int?
    var shared: Bool?
    var name: String?
    var startDate: String
    var endDate: String
    var auto: Bool
    var excludedFlightIds: [Int]?
    var excludedStayIds: [Int]?
    var emoji: String?
    var hasImage: Bool?

    var displayName: String { name ?? String(localized: "trip.untitled") }
    var imageKey: String { "trip_\(id)" }
    var isShared: Bool { shared == true }

    func includes(ownerId: Int?, shared: Bool?) -> Bool {
        isShared ? ownerId == self.ownerId : shared != true
    }

    var start: Date? { StayDay.date(startDate) }
    var end: Date? { StayDay.date(endDate) }

    var range: String {
        guard let start, let end, end > start else { return startDate }
        return (start..<end).formatted(.interval.day().month(.abbreviated))
    }
}

struct TripShare: Decodable, Identifiable {
    var id: Int
    var label: String?
    var createdAt: Date
    var lastSeenAt: Date?
    var url: String?
}

struct JoinLink: Equatable {
    let server: String
    let token: String

    init?(_ url: URL) {
        guard url.scheme == "gatesparrow", url.host() == "join",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let server = items.first(where: { $0.name == "server" })?.value, server.hasPrefix("https://"),
              let token = items.first(where: { $0.name == "token" })?.value, !token.isEmpty
        else { return nil }
        self.server = server
        self.token = token
    }
}

struct TripDraft: Encodable {
    var name: String
    var startDate: String
    var endDate: String
    var excludedFlightIds: [Int]
    var excludedStayIds: [Int]
    var emoji: String?
    var imageBase64: String?
    var removeImage: Bool
}

struct OpeningHours: Codable, Hashable {
    var days: [Int]
    var opens: String
    var closes: String

    var dayLabel: String {
        let symbols = Calendar.current.shortWeekdaySymbols
        let symbol = { (day: Int) in symbols[day % 7] }
        var runs: [[Int]] = []
        for day in days.sorted() {
            if let last = runs.last?.last, last + 1 == day {
                runs[runs.count - 1].append(day)
            } else {
                runs.append([day])
            }
        }
        return runs.map { run in
            run.count > 2 ? "\(symbol(run[0]))–\(symbol(run[run.count - 1]))" : run.map(symbol).joined(separator: ", ")
        }
        .joined(separator: ", ")
    }
}

struct TripActivity: Decodable, Identifiable, Hashable {
    var id: Int
    var tripId: Int
    var name: String
    var url: String?
    var address: String?
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var timeZone: String?
    var date: String?
    var startTime: String?
    var durationMinutes: Int
    var openingHours: [OpeningHours]
    var notes: String?
    var hasImage: Bool

    var isIdea: Bool { date == nil }
    var imageKey: String { "activity_\(id)" }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct ActivityRoute: Hashable {
    let id: Int
}

struct TripRoute: Hashable {
    let id: Int
}

struct ActivitySession: Decodable, Hashable {
    var date: String
    var startTime: String?
    var durationMinutes: Int?
    var address: String?
    var city: String?
}

struct ActivityPreview: Decodable {
    var url: String
    var name: String?
    var address: String?
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var imageUrl: String?
    var imageUrls: [String]?
    var date: String?
    var startTime: String?
    var durationMinutes: Int?
    var openingHours: [OpeningHours]
    var sessions: [ActivitySession]?
}

struct ActivityDraft: Encodable {
    var tripId: Int
    var name: String
    var url: String?
    var address: String?
    var city: String?
    var countryCode: String?
    var latitude: Double?
    var longitude: Double?
    var timeZone: String?
    var date: String?
    var startTime: String?
    var durationMinutes: Int
    var openingHours: [OpeningHours]
    var notes: String?
    var imageUrl: String?
    var imageBase64: String?
}

struct TripContents {
    let trip: Trip
    let flights: [Flight]
    let stays: [Stay]
    let activities: [TripActivity]
    let ideas: [TripActivity]

    func timeZone(at date: Date) -> TimeZone {
        timeZone { departure in departure.display.map { $0 <= date } ?? false }
    }

    func timeZone(on day: String, beforeFlights: Bool = false) -> TimeZone {
        timeZone { departure in
            guard let departureDay = departure.display.map({ TripClock.day($0, in: departure.timeZone) }) else { return false }
            return beforeFlights ? departureDay < day : departureDay <= day
        }
    }

    private func timeZone(afterFlightsWhere hasDeparted: (FlightPresentation.Times) -> Bool) -> TimeZone {
        let presentations = flights.compactMap(\.presentation)
        return presentations.last { hasDeparted($0.departure) }?.arrival.timeZone ?? presentations.first?.departure.timeZone ?? .current
    }

    var summary: String {
        var parts: [String] = []
        if !flights.isEmpty { parts.append(String(localized: "trip.flights \(flights.count)")) }
        let nights = stays.reduce(0) { $0 + $1.nights }
        if nights > 0 { parts.append(String(localized: "stay.nights \(nights)")) }
        if !activities.isEmpty { parts.append(String(localized: "trip.activities \(activities.count)")) }
        return parts.joined(separator: " · ")
    }
}

enum TripClock {
    static func moment(_ day: String, _ time: String?, in zone: TimeZone) -> Date? {
        let dayParts = day.split(separator: "-").compactMap { Int($0) }
        let timeParts = (time ?? "00:00").split(separator: ":").compactMap { Int($0) }
        guard dayParts.count == 3, timeParts.count == 2 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: dayParts[0], month: dayParts[1], day: dayParts[2], hour: timeParts[0], minute: timeParts[1]))
    }

    static func day(_ date: Date, in zone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: zone).year().month().day())
    }

    static func time(_ date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func hour(_ date: Date, in zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.component(.hour, from: date)
    }

    static func days(from start: String, to end: String) -> [String] {
        guard var day = StayDay.date(start), let last = StayDay.date(end) else { return [start] }
        var days: [String] = []
        while day <= last {
            days.append(StayDay.string(day))
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }

    static func roundedUp(_ date: Date) -> Date {
        let quarter: TimeInterval = 15 * 60
        return Date(timeIntervalSince1970: (date.timeIntervalSince1970 / quarter).rounded(.up) * quarter)
    }

    static func weekday(_ day: String) -> Int? {
        StayDay.date(day).map { (Calendar.current.component(.weekday, from: $0) + 5) % 7 + 1 }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

enum TimelineEntry {
    case flight(Flight, FlightPresentation)
    case checkIn(Stay)
    case checkOut(Stay)
    case activity(TripActivity)
}

struct TimelineItem: Identifiable {
    let id: String
    let entry: TimelineEntry
    let day: String
    let start: Date
    let end: Date
    let timeZone: TimeZone
    let endTimeZone: TimeZone
    let startPlace: Place?
    let endPlace: Place?

    var blocksTime: Bool {
        switch entry {
        case .checkIn, .checkOut: false
        case .flight, .activity: true
        }
    }
}

struct GapTarget: Identifiable, Hashable {
    let day: String
    let from: Date
    let to: Date
    let before: Place?
    let after: Place?
    let timeZone: TimeZone

    var id: String { "\(day) \(from.timeIntervalSince1970)" }
    var time: String { TripClock.time(TripClock.roundedUp(from), in: timeZone) }
}

enum GapLead {
    case free, departure
}

enum TimelineRow: Identifiable {
    case startsIn(days: Int)
    case header(day: String, isToday: Bool)
    case item(TimelineItem, muted: Bool)
    case gap(id: String, day: String, from: Date, to: Date, lead: GapLead, remaining: Bool, travel: TravelEstimate?, target: GapTarget)
    case tight(id: String, day: String, available: TimeInterval, travel: TravelEstimate)
    case morning(day: String, until: Date, target: GapTarget)
    case evening(day: String, from: Date, target: GapTarget)
    case freeDay(day: String, target: GapTarget)
    case overlap(id: String, day: String, seconds: TimeInterval)
    case now(day: String, date: Date)

    var id: String {
        switch self {
        case .startsIn: "starts-in"
        case .header(let day, _): "day-\(day)"
        case .item(let item, _): item.id
        case .gap(let id, _, _, _, _, _, _, _): id
        case .tight(let id, _, _, _): id
        case .morning(let day, _, _): "morning-\(day)"
        case .evening(let day, _, _): "evening-\(day)"
        case .freeDay(let day, _): "free-\(day)"
        case .overlap(let id, _, _): id
        case .now: "now"
        }
    }

    var day: String? {
        switch self {
        case .startsIn: nil
        case .header(let day, _), .gap(_, let day, _, _, _, _, _, _), .tight(_, let day, _, _), .morning(let day, _, _), .evening(let day, _, _),
             .freeDay(let day, _), .overlap(_, let day, _), .now(let day, _):
            day
        case .item(let item, _): item.day
        }
    }
}

struct TripTimeline {
    let contents: TripContents
    let rows: [TimelineRow]
    let legs: [TravelLeg]
    let todayInTrip: Bool

    init(contents: TripContents, now: Date, travel: (TravelLeg) -> TravelEstimate?) {
        self.contents = contents
        let trip = contents.trip
        let items = Self.items(contents)
        let today = TripClock.day(now, in: contents.timeZone(at: now))
        todayInTrip = trip.startDate <= today && today <= trip.endDate
        let days = Set(TripClock.days(from: trip.startDate, to: trip.endDate) + items.map(\.day)).sorted()
        let wakeUp = { (day: String) in contents.stays.first { $0.checkIn < day && day <= $0.checkOut }.flatMap { Place($0.coordinate) } }
        let sleep = { (day: String) in contents.stays.first { $0.checkIn <= day && day < $0.checkOut }.flatMap { Place($0.coordinate) } }
        let at = { (day: String, time: String, zone: TimeZone) in TripClock.moment(day, time, in: zone) ?? now }

        let firstBlockingDay = items.first(where: \.blocksTime)?.day
        let lastBlockingDay = items.last(where: \.blocksTime)?.day
        var rows: [TimelineRow] = []
        var legs: [TravelLeg] = []
        if today < trip.startDate, let start = StayDay.date(trip.startDate), let todayDate = StayDay.date(today) {
            rows.append(.startsIn(days: Calendar.current.dateComponents([.day], from: todayDate, to: start).day ?? 0))
        }
        for day in days {
            var dayRows: [TimelineRow] = [.header(day: day, isToday: day == today)]
            let dayItems = items.filter { $0.day == day }
            if !dayItems.contains(where: \.blocksTime) {
                dayRows += dayItems.map { .item($0, muted: $0.end < now) }
                let zone = contents.timeZone(on: day)
                let target = GapTarget(day: day, from: at(day, "09:00", zone), to: at(day, "21:00", zone), before: wakeUp(day) ?? sleep(day), after: sleep(day) ?? wakeUp(day), timeZone: zone)
                dayRows.append(.freeDay(day: day, target: target))
            } else {
                var cursor: Date?
                var previous: TimelineItem?
                for item in dayItems {
                    guard item.blocksTime else {
                        dayRows.append(.item(item, muted: item.end < now))
                        continue
                    }
                    if let cursor, let previous {
                        let delta = item.start.timeIntervalSince(cursor)
                        let leg = previous.endPlace.flatMap { from in item.startPlace.map { TravelLeg(from: from, to: $0) } }
                        if let leg { legs.append(leg) }
                        let estimate = leg.flatMap(travel)
                        if delta >= 30 * 60 {
                            let target = GapTarget(day: day, from: cursor, to: item.start, before: previous.endPlace, after: item.startPlace, timeZone: previous.endTimeZone)
                            dayRows.append(.gap(id: "gap-\(item.id)", day: day, from: cursor, to: item.start, lead: Self.lead(item), remaining: false, travel: estimate, target: target))
                        } else if delta <= -60 {
                            dayRows.append(.overlap(id: "overlap-\(item.id)", day: day, seconds: min(-delta, item.end.timeIntervalSince(item.start))))
                        } else if let estimate, estimate.seconds > max(delta, 0) + 60 {
                            dayRows.append(.tight(id: "tight-\(item.id)", day: day, available: max(delta, 0), travel: estimate))
                        }
                    } else if TripClock.hour(item.start, in: item.timeZone) >= 11, day != firstBlockingDay {
                        let target = GapTarget(day: day, from: at(day, "09:00", item.timeZone), to: item.start, before: wakeUp(day), after: item.startPlace, timeZone: item.timeZone)
                        dayRows.append(.morning(day: day, until: item.start, target: target))
                    }
                    dayRows.append(.item(item, muted: item.end < now))
                    if cursor.map({ item.end >= $0 }) ?? true {
                        cursor = item.end
                        previous = item
                    }
                }
                if let cursor, let previous, case let zone = previous.endTimeZone, TripClock.day(cursor, in: zone) == day, TripClock.hour(cursor, in: zone) < 21, day != lastBlockingDay {
                    let target = GapTarget(day: day, from: cursor, to: max(cursor, at(day, "22:00", zone)), before: previous.endPlace, after: sleep(day), timeZone: zone)
                    dayRows.append(.evening(day: day, from: cursor, target: target))
                }
            }
            if day == today { dayRows = Self.placeNow(now, in: dayRows, day: day) }
            rows += dayRows
        }
        self.rows = rows
        self.legs = legs
    }

    var scrollTarget: String? {
        todayInTrip ? "now" : rows.first?.id
    }

    private static func lead(_ item: TimelineItem) -> GapLead {
        switch item.entry {
        case .flight: .departure
        default: .free
        }
    }

    private static func placeNow(_ now: Date, in rows: [TimelineRow], day: String) -> [TimelineRow] {
        var result = rows
        for (index, row) in rows.enumerated() {
            switch row {
            case .gap(let id, let day, let from, let to, let lead, _, let travel, let target) where from <= now && now < to:
                result[index] = .gap(id: id, day: day, from: now, to: to, lead: lead, remaining: true, travel: travel, target: target)
                result.insert(.now(day: day, date: now), at: index)
                return result
            case .item(let item, _) where item.start > now:
                result.insert(.now(day: day, date: now), at: index)
                return result
            case .morning(_, let until, _) where now < until:
                result.insert(.now(day: day, date: now), at: index)
                return result
            default:
                continue
            }
        }
        result.append(.now(day: day, date: now))
        return result
    }

    private static func items(_ contents: TripContents) -> [TimelineItem] {
        var items: [TimelineItem] = []
        for flight in contents.flights {
            guard let p = flight.presentation, let start = p.departure.display else { continue }
            let end = p.arrival.display ?? start
            items.append(TimelineItem(
                id: "flight-\(flight.id)", entry: .flight(flight, p), day: TripClock.day(start, in: p.departure.timeZone), start: start, end: max(end, start),
                timeZone: p.departure.timeZone, endTimeZone: p.arrival.timeZone,
                startPlace: AirportDirectory.airport(p.attributes.originIata)?.place,
                endPlace: AirportDirectory.airport(p.attributes.destinationIata)?.place
            ))
        }
        for stay in contents.stays {
            let place = Place(stay.coordinate)
            let checkInZone = contents.timeZone(on: stay.checkIn)
            let checkOutZone = contents.timeZone(on: stay.checkOut, beforeFlights: true)
            if stay.checkIn >= contents.trip.startDate, let start = TripClock.moment(stay.checkIn, stay.checkInTime ?? "15:00", in: checkInZone) {
                items.append(TimelineItem(id: "check-in-\(stay.id)", entry: .checkIn(stay), day: stay.checkIn, start: start, end: start, timeZone: checkInZone, endTimeZone: checkInZone, startPlace: place, endPlace: place))
            }
            if stay.checkOut <= contents.trip.endDate, let start = TripClock.moment(stay.checkOut, stay.checkOutTime ?? "11:00", in: checkOutZone) {
                items.append(TimelineItem(id: "check-out-\(stay.id)", entry: .checkOut(stay), day: stay.checkOut, start: start, end: start, timeZone: checkOutZone, endTimeZone: checkOutZone, startPlace: place, endPlace: place))
            }
        }
        for activity in contents.activities {
            guard let day = activity.date else { continue }
            let zone = activity.timeZone.flatMap(TimeZone.init(identifier:)) ?? contents.timeZone(on: day)
            guard let start = TripClock.moment(day, activity.startTime ?? "09:00", in: zone) else { continue }
            let place = Place(activity.coordinate)
            items.append(TimelineItem(
                id: "activity-\(activity.id)", entry: .activity(activity), day: day, start: start,
                end: start.addingTimeInterval(TimeInterval(activity.durationMinutes * 60)), timeZone: zone, endTimeZone: zone, startPlace: place, endPlace: place
            ))
        }
        return items.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
    }
}
