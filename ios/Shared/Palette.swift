import SwiftUI
import UIKit

nonisolated enum Palette {
    static let positive = dynamic(light: 0x157A3C, dark: 0x3DDC84)
    static let warning = dynamic(light: 0x9A5200, dark: 0xFFB020)
    static let critical = dynamic(light: 0xC0261A, dark: 0xFF6B5E)
    static let warningSoft = dynamic(light: 0xF3EAE0, dark: 0x45371E)
    static let accent = dynamic(light: 0x111318, dark: 0xFFFFFF)
    static let accentSoft = dynamic(light: 0xECEDF0, dark: 0x2C2C2F)
    static let inkSecondary = dynamic(light: 0x5A6070, dark: 0xA4ABBA)
    static let sign = dynamic(light: 0x0D1420, dark: 0xF2EFE6)
    static let signInk = dynamic(light: 0xFFFFFF, dark: 0x0D1420)
    static let signChanged = Color(uiColor: UIColor(hex: 0xFFB020))
    static let signChangedInk = Color(uiColor: UIColor(hex: 0x2A1800))
    static let night = Color(uiColor: UIColor(hex: 0x0D1420))
    static let globeOcean = dynamic(light: 0xC9DDF2, dark: 0x15304F)
    static let globeLand = dynamic(light: 0xF6F3EC, dark: 0x3A4658)
    static let globeVisited = dynamic(light: 0xF2A65A, dark: 0xE8964A)
    static let globeStay = dynamic(light: 0x0E8A82, dark: 0x3FD1C4)
    static let globeNight = dynamic(light: 0x22385F, dark: 0x000000)
    static let daylight = Color(uiColor: UIColor(hex: 0xFFB020))
    static let darkness = dynamic(light: 0x22385F, dark: 0x5B7FB8)
    static let globeSelected = dynamic(light: 0xC4501F, dark: 0xFF7A45)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

private extension UIColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
