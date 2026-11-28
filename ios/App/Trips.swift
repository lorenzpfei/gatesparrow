import CoreLocation
import SwiftUI

struct Trip: Decodable, Identifiable, Hashable {
    var id: Int
    var name: String?
    var startDate: String
    var endDate: String
    var auto: Bool

    var displayName: String { name ?? String(localized: "trip.untitled") }
    var start: Date? { StayDay.date(startDate) }
    var end: Date? { StayDay.date(endDate) }

    var range: String {
        guard let start, let end, end > start else { return startDate }
        return (start..<end).formatted(.interval.day().month(.abbreviated))
    }
}

struct TripDraft: Encodable {
    var name: String
    var startDate: String
    var endDate: String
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

struct Activity: Decodable, Identifiable, Hashable {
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

struct IdeasRoute: Hashable {
    let tripId: Int
}

struct ActivityPreview: Decodable {
    var url: String
    var name: String?
    var address: String?
    var city: String?
    var latitude: Double?
    var longitude: Double?
    var imageUrl: String?
    var date: String?
    var startTime: String?
    var durationMinutes: Int?
    var openingHours: [OpeningHours]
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
    let activities: [Activity]
    let ideas: [Activity]

    var timeZone: TimeZone {
        flights.first?.presentation?.arrival.timeZone ?? .current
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

    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

enum TimelineEntry {
    case flight(Flight, FlightPresentation)
    case checkIn(Stay)
    case checkOut(Stay)
    case activity(Activity)
}

struct TimelineItem: Identifiable {
    let id: String
    let entry: TimelineEntry
    let day: String
    let start: Date
    let end: Date
    let timeZone: TimeZone
}

struct GapTarget: Identifiable, Hashable {
    let day: String
    let time: String
    var id: String { "\(day) \(time)" }
}

enum GapLead {
    case free, departure, checkOut
}

enum TimelineRow: Identifiable {
    case startsIn(days: Int)
    case header(day: String, isToday: Bool)
    case item(TimelineItem, muted: Bool)
    case gap(id: String, day: String, from: Date, to: Date, lead: GapLead, remaining: Bool, target: GapTarget)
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
        case .gap(let id, _, _, _, _, _, _): id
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
        case .header(let day, _), .gap(_, let day, _, _, _, _, _), .morning(let day, _, _), .evening(let day, _, _), .freeDay(let day, _), .overlap(_, let day, _), .now(let day, _):
            day
        case .item(let item, _): item.day
        }
    }
}

struct TripTimeline {
    let contents: TripContents
    let rows: [TimelineRow]
    let todayInTrip: Bool

    init(contents: TripContents, now: Date) {
        self.contents = contents
        let zone = contents.timeZone
        let trip = contents.trip
        let items = Self.items(contents, zone: zone)
        let today = TripClock.day(now, in: zone)
        todayInTrip = trip.startDate <= today && today <= trip.endDate
        let days = Set(TripClock.days(from: trip.startDate, to: trip.endDate) + items.map(\.day)).sorted()

        var rows: [TimelineRow] = []
        if today < trip.startDate, let start = StayDay.date(trip.startDate), let todayDate = StayDay.date(today) {
            rows.append(.startsIn(days: Calendar.current.dateComponents([.day], from: todayDate, to: start).day ?? 0))
        }
        for day in days {
            var dayRows: [TimelineRow] = [.header(day: day, isToday: day == today)]
            let dayItems = items.filter { $0.day == day }
            if dayItems.isEmpty {
                dayRows.append(.freeDay(day: day, target: GapTarget(day: day, time: "10:00")))
            } else {
                let first = dayItems[0]
                if TripClock.hour(first.start, in: zone) >= 11, day != items.first?.day {
                    dayRows.append(.morning(day: day, until: first.start, target: GapTarget(day: day, time: "09:00")))
                }
                var cursor = first.end
                dayRows.append(.item(first, muted: first.end < now))
                for item in dayItems.dropFirst() {
                    let delta = item.start.timeIntervalSince(cursor)
                    if delta >= 30 * 60 {
                        dayRows.append(.gap(id: "gap-\(item.id)", day: day, from: cursor, to: item.start, lead: Self.lead(item), remaining: false, target: GapTarget(day: day, time: Self.rounded(cursor, zone))))
                    } else if delta <= -60 {
                        dayRows.append(.overlap(id: "overlap-\(item.id)", day: day, seconds: min(-delta, item.end.timeIntervalSince(item.start))))
                    }
                    dayRows.append(.item(item, muted: item.end < now))
                    cursor = max(cursor, item.end)
                }
                if TripClock.day(cursor, in: zone) == day, TripClock.hour(cursor, in: zone) < 21, day != items.last?.day {
                    dayRows.append(.evening(day: day, from: cursor, target: GapTarget(day: day, time: Self.rounded(cursor, zone))))
                }
            }
            if day == today { dayRows = Self.placeNow(now, in: dayRows, day: day) }
            rows += dayRows
        }
        self.rows = rows
    }

    var scrollTarget: String? {
        todayInTrip ? "now" : rows.first?.id
    }

    private static func lead(_ item: TimelineItem) -> GapLead {
        switch item.entry {
        case .flight: .departure
        case .checkOut: .checkOut
        default: .free
        }
    }

    private static func rounded(_ date: Date, _ zone: TimeZone) -> String {
        let quarter: TimeInterval = 15 * 60
        return TripClock.time(Date(timeIntervalSince1970: (date.timeIntervalSince1970 / quarter).rounded(.up) * quarter), in: zone)
    }

    private static func placeNow(_ now: Date, in rows: [TimelineRow], day: String) -> [TimelineRow] {
        var result = rows
        for (index, row) in rows.enumerated() {
            switch row {
            case .gap(let id, let day, let from, let to, let lead, _, let target) where from <= now && now < to:
                result[index] = .gap(id: id, day: day, from: now, to: to, lead: lead, remaining: true, target: target)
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

    private static func items(_ contents: TripContents, zone: TimeZone) -> [TimelineItem] {
        var items: [TimelineItem] = []
        for flight in contents.flights {
            guard let p = flight.presentation, let start = p.departure.display else { continue }
            let end = p.arrival.display ?? start
            items.append(TimelineItem(id: "flight-\(flight.id)", entry: .flight(flight, p), day: TripClock.day(start, in: p.departure.timeZone), start: start, end: max(end, start), timeZone: p.departure.timeZone))
        }
        for stay in contents.stays {
            if stay.checkIn >= contents.trip.startDate, let start = TripClock.moment(stay.checkIn, stay.checkInTime ?? "15:00", in: zone) {
                items.append(TimelineItem(id: "check-in-\(stay.id)", entry: .checkIn(stay), day: stay.checkIn, start: start, end: start, timeZone: zone))
            }
            if stay.checkOut <= contents.trip.endDate, let start = TripClock.moment(stay.checkOut, stay.checkOutTime ?? "11:00", in: zone) {
                items.append(TimelineItem(id: "check-out-\(stay.id)", entry: .checkOut(stay), day: stay.checkOut, start: start, end: start, timeZone: zone))
            }
        }
        for activity in contents.activities {
            let activityZone = activity.timeZone.flatMap(TimeZone.init(identifier:)) ?? zone
            guard let day = activity.date, let start = TripClock.moment(day, activity.startTime ?? "09:00", in: activityZone) else { continue }
            items.append(TimelineItem(id: "activity-\(activity.id)", entry: .activity(activity), day: day, start: start, end: start.addingTimeInterval(TimeInterval(activity.durationMinutes * 60)), timeZone: activityZone))
        }
        return items.sorted { $0.start == $1.start ? $0.id < $1.id : $0.start < $1.start }
    }
}
