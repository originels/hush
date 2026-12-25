import SwiftUI

/// Black, white and greys (docs/DESIGN.md).
enum HushTheme {
    static let window = Color.black
    static let line = Color.white.opacity(0.08)
    static let text = Color(hex: "#F5F6F8")
    static let body = Color(hex: "#E1E3E6")
    static let secondary = Color(hex: "#8E939C")
    static let muted = Color(hex: "#6B7079")
    static let sidebarIdle = Color(hex: "#9CA3AF")
    static let onPrimary = Color(hex: "#0A0B0E")
    /// Selection, and what is active: white. What is written on it is in `onPrimary`.
    static let accent = Color(hex: "#F5F6F8")
    /// A switch that is on: its knob is white.
    static let switched = Color(hex: "#8E939C")
    static let amber = Color(hex: "#F59E0B")
    static let red = Color(hex: "#FF453A")
    static let green = Color(hex: "#34D399")

    static let grid = Color.white.opacity(0.04)
    /// The outline of what floats, as on the sidebar.
    static let edge = Color.white.opacity(0.26)
    /// The corners of what floats and cannot be a capsule: cards, panels, menus.
    static let corner: CGFloat = 18
}

extension View {
    /// The sidebar's look: black, a light outline, a capsule or very round corners.
    func floating<S: InsettableShape>(_ shape: S) -> some View {
        background(shape.fill(HushTheme.window)).overlay(shape.strokeBorder(HushTheme.edge, lineWidth: 1).allowsHitTesting(false))
    }

    func floatingPanel() -> some View { floating(RoundedRectangle(cornerRadius: HushTheme.corner, style: .continuous)) }
}

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255,
                  opacity: 1)
    }
}

enum HushMotion {
    static let snap = Animation.spring(response: 0.25, dampingFraction: 0.85)
    static let slide = Animation.spring(response: 0.35, dampingFraction: 0.86)
}
