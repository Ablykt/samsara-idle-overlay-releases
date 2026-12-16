import AppKit
import OverlayCore

/// One active truck as shown in the menu bar.
struct TruckChip: Equatable {
    var label: String
    var time: String
    var isStop: Bool
    /// A colour from the time rules, or nil for the usual amber / blue.
    var color: ColorChoice?
}

/// Draws the menu bar item: a symbol, then one coloured chip per active truck
/// (amber for idling, blue for stopped, or the colour the time rules pick), longest first, then "+N" for the rest.
enum MenuBarChips {
    static let maxChips = 3

    /// The trucks to show, longest first, and how many more did not fit.
    static func chips(for snapshot: PresentationSnapshot, settings: AppSettings) -> (chips: [TruckChip], more: Int) {
        let idle = snapshot.activeRows.map { (duration: $0.duration, chip: TruckChip(label: shortName($0.vehicleName), time: "", isStop: false,
                                                                       color: settings.idleColorRules.color(for: $0.duration))) }
        let stops = snapshot.stopRows.map { (duration: $0.duration, chip: TruckChip(label: shortName($0.vehicleName), time: "", isStop: true,
                                                                     color: settings.stopColorRules.color(for: $0.duration))) }
        let all = (idle + stops).sorted { $0.duration > $1.duration }.map { entry -> TruckChip in
            var chip = entry.chip
            chip.time = DurationText.clock(entry.duration)
            return chip
        }
        return (Array(all.prefix(maxChips)), max(0, all.count - maxChips))
    }

    /// "P-421668 - Memo" becomes "P-421668", so chips stay short.
    static func shortName(_ name: String) -> String {
        for separator in [" - ", " – ", " — "] {
            if let range = name.range(of: separator) {
                let head = name[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                if !head.isEmpty { return head }
            }
        }
        return name
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private static let moreFont = NSFont.systemFont(ofSize: 12)
    private static let chipHeight: CGFloat = 17
    private static let chipPadding: CGFloat = 6
    private static let gap: CGFloat = 4
    private static let barHeight: CGFloat = 22

    /// Builds the image; colours are resolved when drawn, so it follows a light or dark menu bar.
    static func image(symbol: String, chips: [TruckChip], more: Int) -> NSImage {
        let texts = chips.map { "\($0.label) \($0.time)" }
        let widths = texts.map { ceil(($0 as NSString).size(withAttributes: [.font: font]).width) + chipPadding * 2 }
        let moreText = more > 0 ? "+\(more)" : nil
        let moreWidth = moreText.map { ceil(($0 as NSString).size(withAttributes: [.font: moreFont]).width) } ?? 0
        let symbolWidth: CGFloat = 18
        var width = symbolWidth
        for w in widths { width += gap + w }
        if moreText != nil { width += gap + moreWidth }

        let image = NSImage(size: NSSize(width: width, height: barHeight), flipped: false) { _ in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            drawSymbol(symbol, in: NSRect(x: 0, y: 0, width: symbolWidth, height: barHeight))
            var x = symbolWidth
            for (index, chip) in chips.enumerated() {
                x += gap
                let rect = NSRect(x: x, y: (barHeight - chipHeight) / 2, width: widths[index], height: chipHeight)
                let colors = chip.color.map { (fill: $0.pillFill(dark: dark), text: $0.pillText(dark: dark)) }
                    ?? palette(isStop: chip.isStop, dark: dark)
                colors.fill.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colors.text]
                let size = (texts[index] as NSString).size(withAttributes: attrs)
                (texts[index] as NSString).draw(at: NSPoint(x: rect.minX + chipPadding, y: rect.midY - size.height / 2), withAttributes: attrs)
                x += widths[index]
            }
            if let moreText {
                x += gap
                let attrs: [NSAttributedString.Key: Any] = [.font: moreFont, .foregroundColor: NSColor.secondaryLabelColor]
                let size = (moreText as NSString).size(withAttributes: attrs)
                (moreText as NSString).draw(at: NSPoint(x: x, y: (barHeight - size.height) / 2), withAttributes: attrs)
            }
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = accessibilityText(chips: chips, more: more)
        return image
    }

    static func accessibilityText(chips: [TruckChip], more: Int) -> String {
        var parts = chips.map { "\($0.label) \($0.isStop ? "stopped" : "idling") \($0.time)" }
        if more > 0 { parts.append("\(more) more") }
        return parts.joined(separator: ", ")
    }

    private static func drawSymbol(_ name: String, in rect: NSRect) {
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return }
        let size = symbol.size
        symbol.draw(in: NSRect(x: rect.minX + (rect.width - size.width) / 2, y: rect.minY + (rect.height - size.height) / 2,
                               width: size.width, height: size.height))
    }

    /// The overlay's pill colours: light pairs on a light menu bar, dark pairs on a dark one.
    private static func palette(isStop: Bool, dark: Bool) -> (fill: NSColor, text: NSColor) {
        switch (isStop, dark) {
        case (false, false): return (rgb(0xFAEEDA), rgb(0x633806))
        case (false, true): return (rgb(0x633806), rgb(0xFAC775))
        case (true, false): return (rgb(0xE3EEFF), rgb(0x0B3D91))
        case (true, true): return (rgb(0x123F80), rgb(0xCFE0FF))
        }
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
