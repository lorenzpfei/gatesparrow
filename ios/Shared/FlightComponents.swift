import SwiftUI
import UIKit

nonisolated enum AirlineLogos {
    static let appGroup = "group.com.pfeitec.gatesparrow"

    static func fileURL(for code: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appending(path: "logos", directoryHint: .isDirectory)
            .appending(path: "\(code).png")
    }

    static func image(for code: String) -> UIImage? {
        guard let url = fileURL(for: code) else { return nil }
        return UIImage(contentsOfFile: url.path(percentEncoded: false))
    }
}

struct AirlineMark: View {
    let code: String
    var size: CGFloat = 20

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        Group {
            if let image = AirlineLogos.image(for: code) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.08)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.white)
            } else {
                Text(code)
                    .font(.system(size: size * 0.36, weight: .bold, design: .rounded))
                    .foregroundStyle(Palette.inkSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.accentSoft)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.black.opacity(0.1), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

struct SignView: View {
    enum Size { case compact, regular, large }

    let sign: FlightPresentation.Sign
    var size: Size = .regular
    var isOutlined = false

    private var symbol: String {
        if sign.changed { return "arrow.left.arrow.right" }
        switch sign.kind {
        case .departureGate: return "airplane.departure"
        case .arrivalGate: return "airplane.arrival"
        case .baggageBelt: return "suitcase.rolling.fill"
        case .exit: return "figure.walk.departure"
        }
    }

    private var valueSize: CGFloat {
        switch size {
        case .compact: 13
        case .regular: 17
        case .large: 22
        }
    }

    var body: some View {
        HStack(spacing: valueSize * 0.2) {
            Image(systemName: symbol).font(.system(size: valueSize * 0.65, weight: .bold))
            Text(sign.value)
                .font(.system(size: valueSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(isOutlined ? fill : sign.changed ? Palette.signChangedInk : Palette.signInk)
        .padding(.horizontal, valueSize * 0.4)
        .padding(.vertical, valueSize * 0.15)
        .background(isOutlined ? .clear : fill, in: shape)
        .overlay(shape.strokeBorder(fill, lineWidth: isOutlined ? 1.5 : 0))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
    }

    private var fill: Color { sign.changed ? Palette.signChanged : Palette.sign }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: valueSize * 0.4, style: .continuous) }

    private var accessibilityLabel: Text {
        switch sign.kind {
        case .baggageBelt: Text("a11y.baggage_belt \(sign.value)")
        case .exit: Text("a11y.exit \(sign.value)")
        case .departureGate, .arrivalGate: Text("a11y.gate \(sign.value)")
        }
    }
}

struct CountdownText: View {
    let target: Date
    var baseSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    init(target: Date, fontSize: CGFloat = 17) {
        self.target = target
        self.baseSize = fontSize
    }

    private var fontSize: CGFloat { baseSize * scale }

    private var isDaysAway: Bool { target.timeIntervalSinceNow >= 48 * 3600 }

    private var days: String {
        Date.ComponentsFormatStyle(style: .narrow, locale: Locale(identifier: "en"), fields: [.day]).format(Date.now..<max(target, .now))
    }

    private var width: CGFloat {
        let remaining = target.timeIntervalSinceNow
        let widest = isDaysAway ? days : remaining < 600 ? "0m" : remaining < 10 * 3600 ? "00m" : "00:00"
        let base = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: fontSize) } ?? base
        return ceil((widest as NSString).size(withAttributes: [.font: font]).width * 1.08) + 2
    }

    // Live Activities keep only system timer formats running; a components format freezes until the next push.
    private var text: Text {
        isDaysAway ? Text(verbatim: days) : Text(.currentDate, format: .timer(countingDownIn: Date.now..<max(target, .now), maxFieldCount: 2, maxPrecision: .seconds(60)))
    }

    var body: some View {
        text
            .textVariant(.sizeDependent)
            .environment(\.locale, Locale(identifier: "en"))
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
    }
}

struct CountdownBadge: View {
    let countdown: FlightPresentation.Countdown
    var fontSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let circle = fontSize * scale * 1.3
        HStack(spacing: 6) {
            Image(systemName: countdown.symbol)
                .font(.system(size: fontSize * scale * 0.62, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: circle, height: circle)
                .background(countdown.tone.color, in: Circle())
                .accessibilityLabel(Text(countdown.label))
            CountdownText(target: countdown.target, fontSize: fontSize)
                .foregroundStyle(countdown.tone.color)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CountdownLabel: View {
    let countdown: FlightPresentation.Countdown
    var fontSize: CGFloat = 18

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(countdown.label).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
            CountdownText(target: countdown.target, fontSize: fontSize)
        }
        .accessibilityElement(children: .combine)
    }
}

struct FlightNote: View {
    let flight: FlightPresentation

    private var text: Text? {
        if let note = flight.note { return Text(note) }
        guard flight.hasLanded else { return nil }
        let place = [
            flight.terminal.map { String(localized: "label.terminal_short \($0)") },
            flight.gate.map { "\(String(localized: "label.gate")) \($0)" },
        ].compactMap { $0 }
        return place.isEmpty ? nil : Text(verbatim: place.joined(separator: " · "))
    }

    var body: some View {
        text?
            .fontWeight(flight.isNoteWarning ? .semibold : .regular)
            .foregroundStyle(flight.isNoteWarning ? Palette.warning : Palette.inkSecondary)
    }
}

struct DayOffsetMark: View {
    let days: Int

    var body: some View {
        if days != 0 {
            Text(verbatim: days > 0 ? "+\(days)" : "\(days)")
                .font(.caption2.weight(.bold))
                .baselineOffset(6)
                .accessibilityLabel(Text("a11y.days_later \(days)"))
        }
    }
}

struct AirportTime: View {
    let code: String
    let times: FlightPresentation.Times
    let alignment: HorizontalAlignment
    var colored = true
    var cancelled = false
    var dayOffset = 0

    var body: some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(code).font(.system(size: 24, weight: .bold, design: .rounded))
            ViewThatFits(in: .horizontal) {
                timeRow(showsScheduled: true)
                timeRow(showsScheduled: false)
            }
            .lineLimit(1)
            .monospacedDigit()
        }
    }

    private func timeRow(showsScheduled: Bool) -> some View {
        HStack(spacing: 4) {
            if alignment == .trailing, showsScheduled { scheduledStruck }
            if let display = times.display {
                HStack(spacing: 1) {
                    Text(localTime(display, in: times.timeZone))
                        .font(.subheadline.weight(.semibold))
                        .strikethrough(cancelled)
                    DayOffsetMark(days: dayOffset)
                }
                .foregroundStyle(cancelled ? Palette.inkSecondary : colored ? times.tone.color : Palette.accent)
            }
            if alignment == .leading, showsScheduled { scheduledStruck }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var scheduledStruck: some View {
        if times.isLate, !cancelled, let scheduled = times.scheduled {
            Text(localTime(scheduled, in: times.timeZone))
                .font(.caption)
                .strikethrough()
                .foregroundStyle(Palette.inkSecondary)
        }
    }
}

nonisolated private struct DashedLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

struct RouteLine: View {
    let flight: FlightPresentation

    var body: some View {
        if let interval = flight.flightInterval, !flight.hasLanded {
            ProgressView(timerInterval: interval, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(Palette.accent)
            .accessibilityLabel(Text("a11y.progress"))
        } else if flight.hasLanded {
            Capsule().fill(Palette.accent).frame(height: 4)
        } else {
            HStack(spacing: 6) {
                DashedLine().stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5]))
                Image(systemName: "airplane").font(.caption)
                DashedLine().stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5]))
            }
            .frame(height: 12)
            .foregroundStyle(Palette.inkSecondary)
        }
    }
}

struct ForecastNote: View {
    let minutes: Int
    var calm = false

    var body: some View {
        let color = calm ? Palette.inkSecondary : Palette.warning
        HStack(spacing: 4) {
            Image(systemName: "clock.badge.questionmark")
            Text("activity.forecast \(minutes)")
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .overlay(Capsule().strokeBorder(color, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
    }
}

struct FlightFooter: View {
    let flight: FlightPresentation
    var signSize: SignView.Size = .regular

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                if let countdown = flight.countdown {
                    CountdownLabel(countdown: countdown)
                } else {
                    Text(flight.status)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(flight.isCancelled ? Palette.critical : Palette.accent)
                }
                FlightNote(flight: flight)
                    .font(.footnote)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if let sign = flight.sign {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        caption(for: sign)
                        SignView(sign: sign, size: signSize)
                    }
                    SignView(sign: sign, size: signSize)
                }
            }
        }
    }

    @ViewBuilder
    private func caption(for sign: FlightPresentation.Sign) -> some View {
        Group {
            switch sign.kind {
            case .baggageBelt:
                Text("label.baggage_belt")
            case .exit:
                Text("label.exit")
            case .departureGate, .arrivalGate:
                if flight.gateChanged {
                    HStack(spacing: 4) {
                        Text("label.gate_changed").fontWeight(.semibold).foregroundStyle(Palette.warning)
                        if let previous = flight.previousGate { Text(previous).strikethrough() }
                    }
                } else {
                    HStack(spacing: 3) {
                        if let terminal = flight.terminal {
                            Text("label.terminal_short \(terminal)")
                            Text(verbatim: "·")
                        }
                        Text("label.gate")
                    }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(Palette.inkSecondary)
        .lineLimit(1)
        .fixedSize()
    }
}

struct SeatSummary: View {
    let state: FlightActivityAttributes.ContentState

    var body: some View {
        if state.seats != nil || state.boardingGroup != nil {
            let seats = state.seats?.split(separator: " ").map(String.init) ?? []
            ViewThatFits(in: .horizontal) {
                summary(seats: seats.isEmpty ? nil : seats.joined(separator: " "), group: state.boardingGroup)
                summary(seats: seats.count > 1 ? "\(seats[0]) +\(seats.count - 1)" : seats.first, group: state.boardingGroup)
                summary(seats: seats.count > 1 ? "\(seats[0]) +\(seats.count - 1)" : seats.first, group: nil)
                Image(systemName: "carseat.right.fill")
            }
            .font(.caption)
            .lineLimit(1)
            .foregroundStyle(Palette.inkSecondary)
        }
    }

    private func summary(seats: String?, group: String?) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "carseat.right.fill")
            if let seats { Text(verbatim: seats).fontWeight(.semibold) }
            if let group { Text("activity.boarding_group \(group)") }
        }
        .fixedSize()
    }
}

struct FlightCard: View {
    let flight: FlightPresentation
    var caption: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                AirlineMark(code: flight.airlineCode)
                Text(flight.attributes.ident).font(.subheadline.weight(.semibold)).fixedSize()
                Spacer(minLength: 8)
                if !flight.hasLeftGate, !flight.isCancelled, flight.state.seats != nil || flight.state.boardingGroup != nil {
                    SeatSummary(state: flight.state)
                } else if let caption {
                    Text(verbatim: caption).font(.caption).lineLimit(1).foregroundStyle(Palette.inkSecondary)
                }
            }
            HStack(alignment: .center, spacing: 10) {
                AirportTime(code: flight.attributes.originIata, times: flight.departure, alignment: .leading, cancelled: flight.isCancelled)
                RouteLine(flight: flight)
                AirportTime(code: flight.attributes.destinationIata, times: flight.arrival, alignment: .trailing, cancelled: flight.isCancelled, dayOffset: flight.arrivalDayOffset)
            }
            FlightFooter(flight: flight)
            if !flight.isAssumed, let minutes = flight.forecastMinutes {
                ForecastNote(minutes: minutes)
            }
        }
    }
}
