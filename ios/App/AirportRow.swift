import SwiftUI

struct AirportRow: View {
    let airport: AirportInfo
    var query = ""

    private func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        let needle = query.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty, let range = result.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) {
            result[range].inlinePresentationIntent = .stronglyEmphasized
            result[range].foregroundColor = Palette.accent
        }
        return result
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "building.2")
                .font(.title3)
                .frame(width: 40, height: 40)
                .background(Palette.accentSoft, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(highlighted(airport.name)).font(.title3).lineLimit(2)
                Text(highlighted([airport.iata, airport.icao, airport.city].compactMap { $0 }.joined(separator: " · ")))
                    .foregroundStyle(Palette.inkSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
    }
}

struct ReturnBadge: View {
    var body: some View {
        Image(systemName: "return")
            .font(.body.weight(.medium))
            .foregroundStyle(Palette.inkSecondary)
            .frame(width: 44, height: 30)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.inkSecondary.opacity(0.5), lineWidth: 1))
            .accessibilityHidden(true)
    }
}
