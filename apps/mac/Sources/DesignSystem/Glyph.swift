import AppKit
import SwiftUI

/// The icon of a detail or a type: one of the system's, or the logo of a service (« logo:telegram »).
struct Glyph: View {
    static let logo = "logo:"

    let name: String
    let size: CGFloat
    var weight: Font.Weight = .regular

    init(_ name: String, size: CGFloat, weight: Font.Weight = .regular) {
        self.name = name
        self.size = size
        self.weight = weight
    }

    var body: some View {
        if let logo = Self.image(name) {
            // a long logo (« CANAL+ ») gets a little more width, or it would be too thin to read
            Image(nsImage: logo).renderingMode(.template).resizable().aspectRatio(contentMode: .fit)
                .frame(width: size * (logo.size.width > logo.size.height * 2 ? 1.6 : 1.2), height: size * 1.2)
        } else {
            Image(systemName: Self.system(name)).font(.system(size: size, weight: weight))
        }
    }

    /// A name the system knows, even when a logo's file is missing.
    static func system(_ name: String) -> String {
        guard name.hasPrefix(logo) else { return name }
        return "app.badge"
    }

    /// Every logo is a file of the app: showing one never asks the network for anything.
    private static let folder = Bundle.main.resourceURL?.appendingPathComponent("logos")
    @MainActor private static var known: [String: NSImage] = [:]

    @MainActor static func image(_ name: String) -> NSImage? {
        guard name.hasPrefix(logo) else { return nil }
        if let i = known[name] { return i }
        guard let url = folder?.appendingPathComponent(name.dropFirst(logo.count) + ".svg"), let i = NSImage(contentsOf: url), i.size.width > 0 else { return nil }
        // the system's menus draw it at its own size
        let k = 15 / max(i.size.width, i.size.height)
        i.size = NSSize(width: i.size.width * k, height: i.size.height * k)
        // one colour, the one around it, like the system's icons
        i.isTemplate = true
        known[name] = i
        return i
    }
}

/// A text with its glyph, for the system's own menus.
struct GlyphLabel: View {
    let text: String
    let symbol: String

    init(_ text: String, symbol: String) {
        self.text = text
        self.symbol = symbol
    }

    var body: some View {
        Label {
            Text(verbatim: text)
        } icon: {
            if let logo = Glyph.image(symbol) { Image(nsImage: logo) } else { Image(systemName: Glyph.system(symbol)) }
        }
    }
}
