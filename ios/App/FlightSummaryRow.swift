import SwiftUI

struct FlightStop {
    var code: String
    var city: String?
    var time: Date?
    var timeZone: TimeZone
    var color: Color
}

struct FlightSummaryRow<Trailing: View>: View {
    let airlineCode: String
    let ident: String
    let origin: FlightStop
    let destination: FlightStop
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                AirlineMark(code: airlineCode, size: 18)
                Text(ident).foregroundStyle(Palette.inkSecondary)
                Spacer(minLength: 8)
                trailing
            }
            .font(.subheadline)
            Text("route.from_to \(Text(origin.city ?? origin.code).fontWeight(.semibold)) \(Text(destination.city ?? destination.code).fontWeight(.semibold))")
                .font(.title3)
                .lineLimit(2)
            HStack(spacing: 18) {
                stop(origin, symbol: "arrow.up.right.circle.fill")
                stop(destination, symbol: "arrow.down.right.circle.fill")
            }
            .font(.subheadline)
        }
        .padding(.vertical, 6)
    }

    private func stop(_ stop: FlightStop, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(stop.color)
            Text(stop.code).foregroundStyle(Palette.inkSecondary)
            if let time = stop.time {
                Text(localTime(time, in: stop.timeZone))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(stop.color)
            }
        }
    }
}
