import SwiftUI

struct Daylight {
    struct Stretch {
        var isLight: Bool
        var start: Date
        var end: Date
    }

    let flight: ClosedRange<Date>
    let origin: String
    let timeZone: TimeZone
    let stretches: [Stretch]

    // From cruising altitude the horizon lies about 3 degrees lower, so the sun rises earlier and sets later than on the ground.
    private static let horizon = -4 * Double.pi / 180

    init(from start: GeoPoint, to end: GeoPoint, flight: ClosedRange<Date>, origin: String, timeZone: TimeZone) {
        self.flight = flight
        self.origin = origin
        self.timeZone = timeZone
        let duration = flight.upperBound.timeIntervalSince(flight.lowerBound)
        var stretches: [Stretch] = []
        for minute in 0...max(1, Int(duration / 60)) {
            let date = min(flight.upperBound, flight.lowerBound.addingTimeInterval(Double(minute) * 60))
            let position = start.interpolated(to: end, date.timeIntervalSince(flight.lowerBound) / duration)
            let isLight = asin((position.vector * Sun.overheadPoint(at: date).vector).sum()) > Self.horizon
            if stretches.last?.isLight != isLight {
                stretches.append(Stretch(isLight: isLight, start: date, end: date))
            }
            stretches[stretches.count - 1].end = date
        }
        self.stretches = stretches
    }

    init?(flight: Flight) {
        guard let presentation = flight.presentation, let interval = presentation.expectedFlight, let origin = flight.airportCodes.first,
              let route = GlobeData(flights: [flight], stays: [], visited: []).routes.first
        else { return nil }
        let isForward = origin == route.from
        self.init(from: isForward ? route.fromPoint : route.toPoint, to: isForward ? route.toPoint : route.fromPoint, flight: interval, origin: presentation.attributes.originIata, timeZone: presentation.departure.timeZone)
    }

    func isLight(at date: Date) -> Bool {
        (stretches.last { $0.start <= date } ?? stretches[0]).isLight
    }

    func summary(at now: Date) -> LocalizedStringResource? {
        guard now < flight.upperBound else { return nil }
        guard let next = stretches.dropFirst().first(where: { $0.start > now }) else {
            return isLight(at: now) ? "daylight.stays_light" : "daylight.stays_dark"
        }
        if now < flight.lowerBound {
            let duration = shortDuration(from: flight.lowerBound, to: next.start)
            return next.isLight ? "daylight.light_after \(duration)" : "daylight.dark_after \(duration)"
        }
        let duration = shortDuration(from: now, to: next.start)
        return next.isLight ? "daylight.light_in \(duration)" : "daylight.dark_in \(duration)"
    }
}

struct DaylightScrubber: View {
    let daylight: Daylight
    @Binding var date: Date?

    private var flight: ClosedRange<Date> { daylight.flight }
    private var duration: TimeInterval { flight.upperBound.timeIntervalSince(flight.lowerBound) }
    private var shown: Date { date ?? min(flight.upperBound, max(flight.lowerBound, .now)) }

    var body: some View {
        let isLight = daylight.isLight(at: shown)
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: isLight ? "sun.max.fill" : "moon.fill")
                    .foregroundStyle(isLight ? Palette.daylight : Palette.darkness)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(Text(localTime(shown, in: daylight.timeZone)).fontWeight(.semibold)) \(Text(daylight.origin).foregroundStyle(Palette.inkSecondary))")
                    Text(verbatim: "\(String(localized: isLight ? "daylight.light" : "daylight.dark")) · \(String(localized: "daylight.after \(shortDuration(from: flight.lowerBound, to: shown))"))")
                        .font(.footnote)
                        .foregroundStyle(Palette.inkSecondary)
                }
                .monospacedDigit()
                Spacer(minLength: 8)
                Button("daylight.now") { date = nil }
                    .fontWeight(.semibold)
                    .foregroundStyle(Palette.accent)
                    .opacity(date == nil ? 0 : 1)
                    .disabled(date == nil)
            }
            .font(.subheadline)
            .lineLimit(1)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(daylight.stretches, id: \.start) { stretch in
                        Rectangle()
                            .fill(stretch.isLight ? Palette.daylight : Palette.darkness)
                            .frame(width: geometry.size.width * stretch.end.timeIntervalSince(stretch.start) / duration)
                    }
                }
            }
            .frame(height: 4)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            Slider(value: Binding(
                get: { shown.timeIntervalSince(flight.lowerBound) / duration },
                set: { date = flight.lowerBound.addingTimeInterval($0 * duration) }
            ))
            .tint(Palette.accent)
            .accessibilityLabel(Text("daylight.slider"))
            .accessibilityValue(Text(verbatim: "\(localTime(shown, in: daylight.timeZone)) \(daylight.origin)"))
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}
