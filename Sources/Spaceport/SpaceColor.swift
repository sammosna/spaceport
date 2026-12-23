import Cocoa

/// Colori degli spazi, salvati come "#RRGGBB". Senza colore si usa quello di sistema.
enum SpaceColor {
    static let palette: [(name: String, hex: String)] = [
        ("Blu", "#0A6CFF"), ("Turchese", "#0E8F9C"), ("Verde", "#2E9E4F"), ("Giallo", "#F2C230"),
        ("Arancione", "#EE7A1B"), ("Rosso", "#D93A3A"), ("Rosa", "#D9468F"), ("Viola", "#8250DF"),
        ("Grigio", "#6B7280"),
    ]

    static func components(_ hex: String) -> (r: Double, g: Double, b: Double)? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (Double((value >> 16) & 255) / 255, Double((value >> 8) & 255) / 255, Double(value & 255) / 255)
    }

    static func hex(r: Double, g: Double, b: Double) -> String {
        func byte(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }

    static func hex(of color: NSColor) -> String? {
        color.usingColorSpace(.sRGB).map {
            hex(r: Double($0.redComponent), g: Double($0.greenComponent), b: Double($0.blueComponent))
        }
    }

    static func background(_ hex: String?) -> NSColor {
        guard let c = hex.flatMap(components) else { return .controlAccentColor }
        return NSColor(srgbRed: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: 1)
    }

    static func text(on hex: String?) -> NSColor { usesDarkText(hex) ? .black : .white }

    /// Il pallino giallo si perde sugli sfondi chiari: lì prende il colore del testo
    static func dot(on hex: String?) -> NSColor {
        guard let hex, let c = components(hex) else { return .systemYellow }
        return contrast(luminance(c), luminance((1, 0.8, 0))) >= 2 ? .systemYellow : text(on: hex)
    }

    static func usesDarkText(_ hex: String?) -> Bool {
        guard let c = hex.flatMap(components) else { return false }
        return contrast(luminance(c), 1) < 2.6 // sotto questa soglia il bianco non si legge
    }

    static func swatch(_ hex: String?) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            background(hex).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    /// Pallino del popover; quello attivo ha un anello intorno
    static func dotImage(_ hex: String, selected: Bool) -> NSImage {
        NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            background(hex).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: selected ? 4 : 2, dy: selected ? 4 : 2)).fill()
            if selected {
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
                ring.lineWidth = 1.5
                NSColor.labelColor.setStroke()
                ring.stroke()
            }
            return true
        }
    }

    private static func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    private static func contrast(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
