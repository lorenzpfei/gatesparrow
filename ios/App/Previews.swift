#if DEBUG
import SwiftUI

private struct CardsPreview: View {
    let flights: [FlightPresentation]

    var body: some View {
        List {
            ForEach(Array(flights.enumerated()), id: \.offset) { _, flight in
                Section {
                    FlightCard(flight: flight).padding(.vertical, 6)
                }
            }
        }
    }
}

private struct RowsPreview: View {
    let flights: [FlightPresentation]

    var body: some View {
        List {
            ForEach(Array(flights.enumerated()), id: \.offset) { _, flight in
                FlightSummaryRow(airlineCode: flight.airlineCode, ident: flight.attributes.ident,
                                 origin: FlightStop(code: flight.attributes.originIata, city: AirportDirectory.airport(flight.attributes.originIata)?.city, time: flight.departure.display, timeZone: flight.departure.timeZone, color: flight.departure.tone.color),
                                 destination: FlightStop(code: flight.attributes.destinationIata, city: AirportDirectory.airport(flight.attributes.destinationIata)?.city, time: flight.arrival.display, timeZone: flight.arrival.timeZone, color: flight.arrival.tone.color)) { EmptyView() }
            }
        }
    }
}

#Preview("Card · Demo") {
    CardsPreview(flights: [PreviewFlights.demo])
}

#Preview("Card · Worst case") {
    CardsPreview(flights: PreviewFlights.worstCase)
        .environment(\.locale, Locale(identifier: "de_DE"))
}

#Preview("Card · Worst case, XXL text") {
    CardsPreview(flights: PreviewFlights.worstCase)
        .dynamicTypeSize(.accessibility2)
}

#Preview("Rows · Demo") {
    RowsPreview(flights: [PreviewFlights.demo])
}

#Preview("Rows · Worst case") {
    RowsPreview(flights: PreviewFlights.worstCase)
        .environment(\.locale, Locale(identifier: "de_DE"))
}

#Preview("Rows · Worst case, XXL text") {
    RowsPreview(flights: PreviewFlights.worstCase)
        .dynamicTypeSize(.accessibility2)
}
#endif
