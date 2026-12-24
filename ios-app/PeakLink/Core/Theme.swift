import SwiftUI

enum PeakLinkTheme {
    static let bgPrimary = Color(hex: 0x0B0F19)
    static let bgSurface = Color(hex: 0x111827)
    static let bgElevated = Color(hex: 0x1E293B)
    static let textPrimary = Color(hex: 0xE2E8F0)
    static let textSecondary = Color(hex: 0x94A3B8)
    static let accentGreen = Color(hex: 0x22C55E)
    static let accentOrange = Color(hex: 0xF59E0B)
    static let accentBlue = Color(hex: 0x38BDF8)
    static let accentRed = Color(hex: 0xEF4444)
    static let accentPurple = Color(hex: 0xA855F7)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}
