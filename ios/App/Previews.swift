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
                PresentationRow(flight: flight, originCity: AirportDirectory.airport(flight.attributes.originIata)?.city,
                                destinationCity: AirportDirectory.airport(flight.attributes.destinationIata)?.city)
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
