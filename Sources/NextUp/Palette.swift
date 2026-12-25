import SwiftUI

extension Color {
    nonisolated init(hex: UInt32, _ opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: opacity)
    }
}

/// Yellow is your side and white is theirs. In dark mode yellow becomes bronze.
struct Palette {
    struct Side { var head, tab, field: Color }
    var base, ink2, sec2, line2: Color
    /// While an agent has stopped, and while none has.
    var strong, pale: Side
    var ink, sec, line, edge, button, buttonInk: Color
    /// The bars of a day, on the agents' side.
    var work, wait, waitEdge: Color

    static let light = Palette(
        base: Color(hex: 0xFBFBF8), ink2: Color(hex: 0x1D1C18), sec2: Color(hex: 0x63615A), line2: Color(hex: 0xE2E1DA),
        strong: Side(head: Color(hex: 0xF0C02C), tab: Color(hex: 0xE6B31C), field: Color(hex: 0xFFDB57)),
        pale: Side(head: Color(hex: 0xF2E3AC), tab: Color(hex: 0xE8D590), field: Color(hex: 0xFFF3C6)),
        ink: Color(hex: 0x1D1A10), sec: Color(hex: 0x5A4A0C), line: Color(hex: 0x1D1A10, 0.17), edge: Color(hex: 0x1D1A10, 0.45),
        button: Color(hex: 0x1D1A10), buttonInk: Color(hex: 0xFFF3C9),
        work: Color(hex: 0x1D1C18), wait: Color(hex: 0xFFDB57), waitEdge: Color(hex: 0xE0AE12))

    static let dark = Palette(
        base: Color(hex: 0x222220), ink2: Color(hex: 0xF0EEE6), sec2: Color(hex: 0xA8A598), line2: Color(hex: 0x3A3A36),
        strong: Side(head: Color(hex: 0x33250A), tab: Color(hex: 0x402F0D), field: Color(hex: 0x573F10)),
        pale: Side(head: Color(hex: 0x28251E), tab: Color(hex: 0x343026), field: Color(hex: 0x3D382B)),
        ink: Color(hex: 0xFFF1CC), sec: Color(hex: 0xE6CB8C), line: Color(hex: 0xFFF1CC, 0.17), edge: Color(hex: 0xFFF1CC, 0.45),
        button: Color(hex: 0xFFDB57), buttonInk: Color(hex: 0x1D1A10),
        work: Color(hex: 0xD9D6CB), wait: Color(hex: 0xFFDB57), waitEdge: Color(hex: 0xB98F1E))
}
