import AppKit
import LeftCore

/// Draws the menubar title. An image (not SwiftUI text) because the menubar tints text itself
/// and would drop the yellow/red; the drawing handler runs per appearance, so light and dark both read.
enum TitleImage {
    private static let height: CGFloat = 22

    static func make(_ label: TitleLabel) -> NSImage {
        switch label.content {
        case .text(let lines): text(lines)
        case .bars(let bars, let perColumn): barsImage(bars, perColumn: perColumn)
        }
    }

    private static func color(_ severity: Severity) -> NSColor {
        switch severity {
        case .ok: .labelColor
        case .warn: .systemYellow
        case .crit: .systemRed
        }
    }

    private static func text(_ lines: [[TitleLabel.Run]]) -> NSImage {
        let stacked = lines.count > 1
        let font = NSFont.monospacedDigitSystemFont(ofSize: stacked ? 9.5 : 13, weight: stacked ? .semibold : .medium)
        let logoSize: CGFloat = stacked ? 9.5 : 12

        func tint(_ run: TitleLabel.Run) -> NSColor { run.tint.map { NSColor(hex: $0) } ?? color(run.severity) }
        func attributed(_ run: TitleLabel.Run, coloured: Bool) -> NSAttributedString {
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            if coloured { attributes[.foregroundColor] = tint(run) }
            return NSAttributedString(string: run.text, attributes: attributes)
        }
        func width(_ run: TitleLabel.Run) -> CGFloat {
            run.logo == nil ? attributed(run, coloured: false).size().width : logoSize + 2
        }
        let textWidth = ceil(lines.map { $0.reduce(0) { $0 + width($1) } }.max() ?? 0) + 2
        let image = NSImage(size: NSSize(width: max(textWidth, 4), height: height), flipped: false) { _ in
            let lineHeight = font.ascender - font.descender
            let total = lineHeight * CGFloat(lines.count)
            var y = (height + total) / 2 - lineHeight
            for line in lines {
                var x: CGFloat = 1
                for run in line {
                    if let kind = run.logo, let logo = logoImage(kind, color: tint(run)) {
                        logo.draw(in: NSRect(x: x, y: y + (lineHeight - logoSize) / 2 - font.descender * 0.3, width: logoSize, height: logoSize))
                    } else {
                        attributed(run, coloured: true).draw(at: NSPoint(x: x, y: y))
                    }
                    x += width(run)
                }
                y -= lineHeight
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    /// The provider's logo filled with one colour. Drawn per call so a dynamic colour resolves for the current appearance.
    private static func logoImage(_ kind: ProviderKind, color: NSColor) -> NSImage? {
        guard let source = NSImage(named: "logo-\(kind.rawValue)") else { return nil }
        return NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
            source.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    /// Bars stack in columns of up to `perColumn`; past that, columns are balanced (5 at 3 → 3 + 2).
    /// With no room for keys, each bar is filled with its account colour; yellow and red (quota going unused) still win.
    private static func barsImage(_ bars: [TitleLabel.Bar], perColumn: Int) -> NSImage {
        let perColumn = min(max(perColumn, 1), 4)
        let columns = max(1, (bars.count + perColumn - 1) / perColumn)
        let rows = max(1, (bars.count + columns - 1) / columns)
        let (barHeight, gap): (CGFloat, CGFloat) = switch rows {
        case 1: (5, 0)
        case 2: (4.5, 3)
        case 3: (4, 2.5)
        default: (3, 2)
        }
        let barWidth: CGFloat = 26, columnGap: CGFloat = 5
        let width = CGFloat(columns) * barWidth + CGFloat(columns - 1) * columnGap + 2
        let stackHeight = CGFloat(rows) * barHeight + CGFloat(rows - 1) * gap
        let image = NSImage(size: NSSize(width: width, height: height), flipped: true) { _ in
            for (index, bar) in bars.enumerated() {
                let column = index / rows, row = index % rows
                let track = NSRect(
                    x: 1 + CGFloat(column) * (barWidth + columnGap),
                    y: (height - stackHeight) / 2 + CGFloat(row) * (barHeight + gap),
                    width: barWidth, height: barHeight)
                let radius = barHeight / 2
                NSColor.labelColor.withAlphaComponent(0.22).setFill()
                NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()
                var fill = track
                fill.size.width = max(barHeight, track.width * min(max(bar.fraction, 0), 1))
                let tint = bar.tint.map { NSColor(hex: $0) } ?? .labelColor
                (bar.severity == .ok ? tint : color(bar.severity)).setFill()
                NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
