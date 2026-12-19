import AppKit

@MainActor
enum ShotUI {
    static func drawThirds(in rect: CGRect) {
        NSColor.white.withAlphaComponent(0.7).setStroke()
        for n in 1...2 {
            let path = NSBezierPath()
            let x = rect.minX + rect.width * CGFloat(n) / 3, y = rect.minY + rect.height * CGFloat(n) / 3
            path.move(to: CGPoint(x: x,y: rect.minY)); path.line(to: CGPoint(x: x,y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX,y: y)); path.line(to: CGPoint(x: rect.maxX,y: y)); path.stroke()
        }
    }

    static func panel() -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 16
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        view.layer?.borderWidth = 0.5
        view.layer?.borderColor = NSColor(white: 0.5, alpha: 0.36).cgColor
        return view
    }

    static func heading(_ title: String, symbol: String) -> NSStackView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.contentTintColor = .controlAccentColor
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        let row = NSStackView(views: [icon, label])
        row.spacing = 8
        return row
    }

    static func divider(width: CGFloat) -> NSBox {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: width).isActive = true
        return line
    }

    static func icon(_ name: String, on button: NSButton) {
        button.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.symbolConfiguration = .init(pointSize: 12, weight: .medium)
    }
}

// Standard button tracking, focus and accessibility with a persistent primary
// action, including on non-key panels and inactive window toolbars.
@MainActor
final class PrimaryButton: NSButton {
    var tint: NSColor = .controlAccentColor
    override func draw(_ dirtyRect: NSRect) {
        let fill = isEnabled ? tint : NSColor.disabledControlTextColor
        let padding = min(6, max(0, (bounds.height - 24) / 2))
        let surface = NSBezierPath(roundedRect: bounds.insetBy(dx: padding, dy: padding), xRadius: 7, yRadius: 7)
        fill.setFill()
        surface.fill()
        if isHighlighted { NSColor.black.withAlphaComponent(0.16).setFill(); surface.fill() }
        let ink: NSColor = (fill.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.85 &&
            (fill.usingColorSpace(.deviceRGB)?.greenComponent ?? 0) > 0.68 ? .black : .white
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: ink]
        let size = title.size(withAttributes: attributes)
        let offset: CGFloat = image == nil ? 0 : 17
        let left = (bounds.width - size.width - offset) / 2
        if let image {
            let symbol = image.withSymbolConfiguration(.init(paletteColors: [ink])) ?? image
            symbol.draw(in: CGRect(x: left, y: bounds.midY - 6.5, width: 13, height: 13), from: .zero,
                        operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        title.draw(at: CGPoint(x: left + offset, y: (bounds.midY - size.height / 2).rounded()), withAttributes: attributes)
    }
}
