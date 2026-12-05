import AppKit

/// Ícones desenhados em código (funcionam em qualquer macOS, sem arquivos de imagem).
enum IconKind {
    case gear
    case speaker
    case chip
    case gauge
}

enum IconPainter {
    static func draw(_ kind: IconKind, in rect: NSRect, color: NSColor) {
        let w = rect.width
        let h = rect.height
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius = min(w, h) / 2
        color.setStroke()
        color.setFill()

        switch kind {
        case .gear:
            // anel + 8 dentes
            let ring = NSBezierPath(ovalIn: NSRect(x: center.x - radius * 0.52, y: center.y - radius * 0.52,
                                                   width: radius * 1.04, height: radius * 1.04))
            ring.lineWidth = radius * 0.26
            ring.stroke()
            for i in 0..<8 {
                let angle = CGFloat(i) * CGFloat.pi / 4
                let tooth = NSBezierPath()
                tooth.move(to: NSPoint(x: center.x + cos(angle) * radius * 0.62, y: center.y + sin(angle) * radius * 0.62))
                tooth.line(to: NSPoint(x: center.x + cos(angle) * radius * 0.95, y: center.y + sin(angle) * radius * 0.95))
                tooth.lineWidth = radius * 0.30
                tooth.lineCapStyle = .butt
                tooth.stroke()
            }

        case .speaker:
            let body = NSBezierPath()
            body.move(to: NSPoint(x: rect.minX + w * 0.08, y: rect.minY + h * 0.38))
            body.line(to: NSPoint(x: rect.minX + w * 0.30, y: rect.minY + h * 0.38))
            body.line(to: NSPoint(x: rect.minX + w * 0.55, y: rect.minY + h * 0.16))
            body.line(to: NSPoint(x: rect.minX + w * 0.55, y: rect.minY + h * 0.84))
            body.line(to: NSPoint(x: rect.minX + w * 0.30, y: rect.minY + h * 0.62))
            body.line(to: NSPoint(x: rect.minX + w * 0.08, y: rect.minY + h * 0.62))
            body.close()
            body.fill()
            let origin = NSPoint(x: rect.minX + w * 0.55, y: center.y)
            for factor in [CGFloat(0.20), CGFloat(0.36)] {
                let wave = NSBezierPath()
                wave.appendArc(withCenter: origin, radius: w * factor, startAngle: -45, endAngle: 45)
                wave.lineWidth = h * 0.09
                wave.lineCapStyle = .round
                wave.stroke()
            }

        case .chip:
            let body = NSRect(x: rect.minX + w * 0.26, y: rect.minY + h * 0.26, width: w * 0.48, height: h * 0.48)
            let outline = NSBezierPath(roundedRect: body, xRadius: w * 0.06, yRadius: w * 0.06)
            outline.lineWidth = w * 0.08
            outline.stroke()
            NSBezierPath(rect: body.insetBy(dx: w * 0.14, dy: h * 0.14)).fill()
            for i in 0..<3 {
                let t = 0.34 + CGFloat(i) * 0.16
                let pins = NSBezierPath()
                pins.move(to: NSPoint(x: rect.minX + w * t, y: rect.minY + h * 0.06))
                pins.line(to: NSPoint(x: rect.minX + w * t, y: rect.minY + h * 0.24))
                pins.move(to: NSPoint(x: rect.minX + w * t, y: rect.minY + h * 0.76))
                pins.line(to: NSPoint(x: rect.minX + w * t, y: rect.minY + h * 0.94))
                pins.move(to: NSPoint(x: rect.minX + w * 0.06, y: rect.minY + h * t))
                pins.line(to: NSPoint(x: rect.minX + w * 0.24, y: rect.minY + h * t))
                pins.move(to: NSPoint(x: rect.minX + w * 0.76, y: rect.minY + h * t))
                pins.line(to: NSPoint(x: rect.minX + w * 0.94, y: rect.minY + h * t))
                pins.lineWidth = w * 0.07
                pins.lineCapStyle = .round
                pins.stroke()
            }

        case .gauge:
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: center.x, y: center.y - h * 0.08), radius: radius * 0.78,
                          startAngle: 200, endAngle: -20, clockwise: true)
            arc.lineWidth = radius * 0.22
            arc.lineCapStyle = .round
            arc.stroke()
            let needleAngle = CGFloat.pi / 3
            let needle = NSBezierPath()
            let pivot = NSPoint(x: center.x, y: center.y - h * 0.08)
            needle.move(to: pivot)
            needle.line(to: NSPoint(x: pivot.x + cos(needleAngle) * radius * 0.62, y: pivot.y + sin(needleAngle) * radius * 0.62))
            needle.lineWidth = radius * 0.20
            needle.lineCapStyle = .round
            needle.stroke()
            NSBezierPath(ovalIn: NSRect(x: pivot.x - radius * 0.14, y: pivot.y - radius * 0.14,
                                        width: radius * 0.28, height: radius * 0.28)).fill()
        }
    }
}

/// Ícone simples (só desenho).
final class IconView: NSView {
    var kind: IconKind { didSet { needsDisplay = true } }
    var color: NSColor { didSet { needsDisplay = true } }

    init(kind: IconKind, color: NSColor = Theme.silver, size: CGFloat = 22) {
        self.kind = kind
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    override func draw(_ dirtyRect: NSRect) {
        IconPainter.draw(kind, in: bounds.insetBy(dx: 1, dy: 1), color: color)
    }
}

/// Botão de ícone (ex.: a engrenagem de configurações no topo).
final class IconButton: NSView {
    var kind: IconKind { didSet { needsDisplay = true } }
    var onClick: (() -> Void)?
    private var pressed = false { didSet { needsDisplay = true } }
    private let side: CGFloat

    init(kind: IconKind, size: CGFloat = 30) {
        self.kind = kind
        self.side = size
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    override var intrinsicContentSize: NSSize { return NSSize(width: side, height: side) }
    override var acceptsFirstResponder: Bool { return false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    override func draw(_ dirtyRect: NSRect) {
        if pressed {
            Theme.panelLight.setFill()
            NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
        }
        IconPainter.draw(kind, in: bounds.insetBy(dx: 4, dy: 4), color: pressed ? Theme.cyan : Theme.silver)
    }

    override func mouseDown(with event: NSEvent) {
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onClick?() }
    }
}
