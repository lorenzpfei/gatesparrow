import SwiftUI
import UIKit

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
            AirportFlag(airport: airport)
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

struct AirportFlag: View {
    let airport: AirportInfo
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let name = airport.flagImageName, UIImage(named: name) != nil {
                Image(name)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            } else {
                Image(systemName: "building.2")
                    .font(.title3)
                    .frame(width: size, height: size)
                    .background(Palette.accentSoft)
            }
        }
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
        .accessibilityHidden(true)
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
