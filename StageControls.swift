import AppKit

/// Cores e controles no estilo do StageLab: botões e knobs pretos sobre degradê azul.
enum Stage {
    static let black = Theme.rgb(0x050507)
    static let raised = Theme.rgb(0x1B1E25)
    static let rim = Theme.rgb(0x353A45)
    static let caption = Theme.rgb(0xE6EFF8)
    static let dim = Theme.rgb(0x8FA9C6)
    static let green = Theme.rgb(0x58E36A)
    static let amber = Theme.rgb(0xF5B21B)
    static let accent = Theme.rgb(0x5EC2FF)
    static let mainTopLeft = Theme.rgb(0x1F5DA8)
    static let mainBottomRight = Theme.rgb(0x0A2650)
    static let editorTop = Theme.rgb(0x0B2140)
    static let editorBottom = Theme.rgb(0x15427F)
    static let panel = Theme.rgb(0x0B1626)
    static let panelLine = Theme.rgb(0x1E3350)
}

/// Fundo com degradê diagonal.
final class StageBackgroundView: NSView {
    var startColor: NSColor = Stage.mainTopLeft { didSet { needsDisplay = true } }
    var endColor: NSColor = Stage.mainBottomRight { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: startColor, ending: endColor)?.draw(in: bounds, angle: -45)
    }
}

/// Texto clicável (nome do timbre, tonalidade do set...).
final class ClickableLabel: NSTextField {
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

// MARK: - Botão preto

final class SLButton: NSView {
    var title: String { didSet { needsDisplay = true } }
    var isOn = false { didSet { needsDisplay = true } }
    var isToggle = false
    var fontSize: CGFloat = 11 { didSet { needsDisplay = true } }
    var cornerRadius: CGFloat = 8 { didSet { needsDisplay = true } }
    var onColor: NSColor = Stage.accent { didSet { needsDisplay = true } }
    var textColor: NSColor = NSColor.white { didSet { needsDisplay = true } }
    var fixedSize: NSSize { didSet { invalidateIntrinsicContentSize() } }
    var onClick: (() -> Void)?
    var onToggle: ((Bool) -> Void)?
    var learnState: LearnState = .off { didSet { if learnState != oldValue { needsDisplay = true } } }
    var onLearnClick: (() -> Void)?

    private var pressed = false { didSet { needsDisplay = true } }

    init(title: String, size: NSSize = NSSize(width: 80, height: 28)) {
        self.title = title
        self.fixedSize = size
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    override var intrinsicContentSize: NSSize { return fixedSize }
    override var acceptsFirstResponder: Bool { return false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    override func draw(_ dirtyRect: NSRect) {
        var fill = isOn ? onColor : Stage.black
        if pressed { fill = fill.blended(withFraction: 0.25, of: NSColor.white) ?? fill }
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: cornerRadius, yRadius: cornerRadius)
        fill.setFill()
        path.fill()
        Stage.rim.withAlphaComponent(0.55).setStroke()
        path.lineWidth = 1
        path.stroke()

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: fontSize),
            .foregroundColor: isOn ? NSColor.black : textColor
        ]
        let text = title as NSString
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
        drawLearnOutline(learnState, in: bounds, cornerRadius: cornerRadius)
    }

    override func mouseDown(with event: NSEvent) {
        if learnState != .off {
            onLearnClick?()
            return
        }
        pressed = true
    }

    override func mouseUp(with event: NSEvent) {
        if learnState != .off { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        guard inside else { return }
        if isToggle {
            isOn = !isOn
            onToggle?(isOn)
        } else {
            onClick?()
        }
    }
}

// MARK: - Knob preto

final class SLKnob: NSView {
    var value: Double = 0.5 { didSet { if value != oldValue { needsDisplay = true } } }
    var defaultValue: Double = 0.5
    var isDimmed = false { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    var learnState: LearnState = .off { didSet { if learnState != oldValue { needsDisplay = true } } }
    var onLearnClick: (() -> Void)?

    private var dragStartY: CGFloat = 0
    private var dragStartValue: Double = 0

    override var acceptsFirstResponder: Bool { return false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    override func draw(_ dirtyRect: NSRect) {
        let side = min(bounds.width, bounds.height)
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = side / 2 - 2
        let rect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let body = NSBezierPath(ovalIn: rect)
        NSGradient(starting: Theme.rgb(0x30343C), ending: Stage.black)?.draw(in: body, angle: -90)
        Stage.rim.setStroke()
        body.lineWidth = 1.5
        body.stroke()

        let angle = CGFloat(225.0 - value * 270.0) * CGFloat.pi / 180
        let pointer = NSBezierPath()
        pointer.move(to: NSPoint(x: center.x + cos(angle) * radius * 0.18, y: center.y + sin(angle) * radius * 0.18))
        pointer.line(to: NSPoint(x: center.x + cos(angle) * radius * 0.82, y: center.y + sin(angle) * radius * 0.82))
        pointer.lineWidth = 2.6
        pointer.lineCapStyle = .round
        (isDimmed ? Stage.dim : NSColor.white).setStroke()
        pointer.stroke()

        drawLearnOutline(learnState, in: bounds, cornerRadius: side / 2)
    }

    override func mouseDown(with event: NSEvent) {
        if learnState != .off {
            onLearnClick?()
            return
        }
        if event.clickCount == 2 {
            value = defaultValue
            onChange?(defaultValue)
            return
        }
        dragStartY = event.locationInWindow.y
        dragStartValue = value
    }

    override func mouseDragged(with event: NSEvent) {
        if learnState != .off { return }
        let delta = Double(event.locationInWindow.y - dragStartY) / 150.0
        let newValue = min(1, max(0, dragStartValue + delta))
        value = newValue
        onChange?(newValue)
    }

    override func scrollWheel(with event: NSEvent) {
        if learnState != .off { return }
        let newValue = min(1, max(0, value + Double(event.scrollingDeltaY) / 200.0))
        value = newValue
        onChange?(newValue)
    }
}

// MARK: - Fader preto com medidor

final class SLFader: NSView {
    var value: Double = 0.8 { didSet { if value != oldValue { needsDisplay = true } } }
    var defaultValue: Double = 0.8
    var level: Float = 0 { didSet { if abs(level - oldValue) > 0.004 { needsDisplay = true } } }
    var isDimmed = false { didSet { needsDisplay = true } }
    var showsMeter = true { didSet { needsDisplay = true } }
    var onChange: ((Double) -> Void)?
    var learnState: LearnState = .off { didSet { if learnState != oldValue { needsDisplay = true } } }
    var onLearnClick: (() -> Void)?

    private let trackWidth: CGFloat = 24
    private let meterWidth: CGFloat = 5
    private let gap: CGFloat = 5
    private let thumbHeight: CGFloat = 16

    override var acceptsFirstResponder: Bool { return false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    private var trackRect: NSRect {
        let total = showsMeter ? (trackWidth + gap + meterWidth) : trackWidth
        return NSRect(x: (bounds.width - total) / 2, y: 0, width: trackWidth, height: bounds.height)
    }

    private var travelLow: CGFloat { return thumbHeight / 2 + 3 }
    private var travelHigh: CGFloat { return bounds.height - thumbHeight / 2 - 3 }

    override func draw(_ dirtyRect: NSRect) {
        let track = trackRect
        let trackPath = NSBezierPath(roundedRect: track, xRadius: 8, yRadius: 8)
        Stage.black.setFill()
        trackPath.fill()
        Stage.rim.withAlphaComponent(0.5).setStroke()
        trackPath.lineWidth = 1
        trackPath.stroke()

        // medidor verde
        if showsMeter {
            let meter = NSRect(x: track.maxX + gap, y: 0, width: meterWidth, height: bounds.height)
            let meterPath = NSBezierPath(roundedRect: meter, xRadius: 2.5, yRadius: 2.5)
            Stage.black.setFill()
            meterPath.fill()
            let filled = max(0, min(1, CGFloat(level))) * meter.height
            if filled > 1 {
                let fill = NSRect(x: meter.minX, y: meter.minY, width: meter.width, height: filled)
                Stage.green.setFill()
                NSBezierPath(roundedRect: fill, xRadius: 2.5, yRadius: 2.5).fill()
            }
        }

        // botão branco
        let y = travelLow + CGFloat(value) * (travelHigh - travelLow)
        let thumb = NSRect(x: track.minX + 2, y: y - thumbHeight / 2, width: trackWidth - 4, height: thumbHeight)
        let thumbPath = NSBezierPath(roundedRect: thumb, xRadius: 6, yRadius: 6)
        let top = isDimmed ? Theme.rgb(0x8A929C) : NSColor.white
        let bottom = isDimmed ? Theme.rgb(0x59616B) : Theme.rgb(0xC9D3DE)
        NSGradient(starting: top, ending: bottom)?.draw(in: thumbPath, angle: -90)

        drawLearnOutline(learnState, in: track.insetBy(dx: -3, dy: 0), cornerRadius: 8)
    }

    private func update(from event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let span = max(1, travelHigh - travelLow)
        let clamped = min(1, max(0, Double((point.y - travelLow) / span)))
        value = clamped
        onChange?(clamped)
    }

    override func mouseDown(with event: NSEvent) {
        if learnState != .off {
            onLearnClick?()
            return
        }
        if event.clickCount == 2 {
            value = defaultValue
            onChange?(defaultValue)
            return
        }
        update(from: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if learnState != .off { return }
        update(from: event)
    }
}

// MARK: - Botão liga/desliga e LED

final class SLPowerButton: NSView {
    var isOn = true { didSet { needsDisplay = true } }
    var onToggle: ((Bool) -> Void)?
    var learnState: LearnState = .off { didSet { if learnState != oldValue { needsDisplay = true } } }
    var onLearnClick: (() -> Void)?

    override var intrinsicContentSize: NSSize { return NSSize(width: 26, height: 26) }
    override var acceptsFirstResponder: Bool { return false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        Stage.black.setFill()
        path.fill()
        Stage.rim.withAlphaComponent(0.7).setStroke()
        path.lineWidth = 1
        path.stroke()

        let color = isOn ? Stage.amber : Theme.rgb(0x5A5F69)
        color.setStroke()
        let center = NSPoint(x: bounds.midX, y: bounds.midY - 0.5)
        let radius = min(bounds.width, bounds.height) * 0.26
        let arc = NSBezierPath()
        arc.appendArc(withCenter: center, radius: radius, startAngle: 120, endAngle: 60)
        arc.lineWidth = 2
        arc.lineCapStyle = .round
        arc.stroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: center.x, y: center.y + radius * 0.1))
        line.line(to: NSPoint(x: center.x, y: center.y + radius * 1.15))
        line.lineWidth = 2
        line.lineCapStyle = .round
        line.stroke()
        drawLearnOutline(learnState, in: bounds, cornerRadius: 7)
    }

    override func mouseDown(with event: NSEvent) {
        if learnState != .off { onLearnClick?() }
    }

    override func mouseUp(with event: NSEvent) {
        if learnState != .off { return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            isOn = !isOn
            onToggle?(isOn)
        }
    }
}

final class SLLed: NSView {
    var isOn = false { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { return NSSize(width: 12, height: 12) }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 2, dy: 2)
        let path = NSBezierPath(ovalIn: rect)
        (isOn ? Stage.green : Theme.rgb(0x1A1D23)).setFill()
        path.fill()
        Stage.rim.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

// MARK: - Knob com legenda e valor (usado no editor de timbre)

final class KnobGroup: NSView {
    let knob = SLKnob()
    private let captionLabel: NSTextField
    private let valueLabel = Theme.label("", size: 11, bold: true, color: Stage.accent)
    var format: (Double) -> String = KnobGroup.defaultFormat { didSet { refresh() } }
    var onChange: ((Double) -> Void)?

    private static func defaultFormat(_ value: Double) -> String {
        return String(format: "%.0f%%", value * 100)
    }

    init(caption: String, size: CGFloat = 54, defaultValue: Double = 0.5) {
        captionLabel = Theme.label(caption.uppercased(), size: 9, bold: true, color: Stage.dim)
        super.init(frame: .zero)
        captionLabel.alignment = .center
        valueLabel.alignment = .center
        knob.defaultValue = defaultValue
        knob.translatesAutoresizingMaskIntoConstraints = false
        knob.widthAnchor.constraint(equalToConstant: size).isActive = true
        knob.heightAnchor.constraint(equalToConstant: size).isActive = true
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.widthAnchor.constraint(equalToConstant: max(70, size + 16)).isActive = true
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        captionLabel.widthAnchor.constraint(equalToConstant: max(70, size + 16)).isActive = true

        let stack = NSStackView(views: [captionLabel, knob, valueLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        knob.onChange = { [weak self] value in
            guard let self = self else { return }
            self.refresh()
            self.onChange?(value)
        }
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    func setValue(_ value: Double) {
        knob.value = value
        refresh()
    }

    private func refresh() {
        valueLabel.stringValue = format(knob.value)
    }
}

// MARK: - Interface comum das colunas de camada

protocol LayerStripUI: AnyObject {
    var isSelected: Bool { get set }
    func update(from layer: LayerState)
    func applyLearnStates(_ provider: (MapTarget) -> LearnState)
    func setMeter(_ level: Float)
}

extension ChannelStripView: LayerStripUI {
    func setMeter(_ level: Float) {}
}

// MARK: - Coluna da tela principal (knob + power + fader + nome)

final class StageColumnView: NSView, LayerStripUI {
    let index: Int
    var onSelect: ((Int) -> Void)?
    var onMacro: ((Int, Double) -> Void)?
    var onPower: ((Int, Bool) -> Void)?
    var onVolume: ((Int, Double) -> Void)?
    var onOpenEditor: ((Int) -> Void)?
    var onLearn: ((MapTarget) -> Void)?

    var isSelected = false {
        didSet { nameLabel.textColor = isSelected ? Stage.accent : NSColor.white }
    }

    private let knob = SLKnob()
    private let captionLabel = Theme.label("", size: 10, bold: true, color: Stage.caption)
    private let power = SLPowerButton()
    private let fader = SLFader()
    private let nameLabel = ClickableLabel(labelWithString: "Vazio")
    private var shownLevel: Float = 0

    init(index: Int) {
        self.index = index
        super.init(frame: .zero)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    private func build() {
        captionLabel.alignment = .center
        captionLabel.lineBreakMode = .byTruncatingTail

        knob.translatesAutoresizingMaskIntoConstraints = false
        knob.widthAnchor.constraint(equalToConstant: 48).isActive = true
        knob.heightAnchor.constraint(equalToConstant: 48).isActive = true

        power.translatesAutoresizingMaskIntoConstraints = false
        power.widthAnchor.constraint(equalToConstant: 26).isActive = true
        power.heightAnchor.constraint(equalToConstant: 26).isActive = true

        fader.translatesAutoresizingMaskIntoConstraints = false
        fader.widthAnchor.constraint(equalToConstant: 48).isActive = true
        fader.heightAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        fader.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .vertical)

        nameLabel.font = NSFont.boldSystemFont(ofSize: 10)
        nameLabel.textColor = NSColor.white
        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.maximumNumberOfLines = 2
        nameLabel.toolTip = "Clique para abrir o editor deste timbre"
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.widthAnchor.constraint(equalToConstant: 100).isActive = true
        nameLabel.heightAnchor.constraint(equalToConstant: 30).isActive = true
        captionLabel.translatesAutoresizingMaskIntoConstraints = false
        captionLabel.widthAnchor.constraint(equalToConstant: 100).isActive = true

        let stack = NSStackView(views: [knob, captionLabel, power, fader, nameLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        knob.onChange = { [weak self] value in
            guard let self = self else { return }
            self.onSelect?(self.index)
            self.onMacro?(self.index, value)
        }
        power.onToggle = { [weak self] on in
            guard let self = self else { return }
            self.onSelect?(self.index)
            self.onPower?(self.index, on)
        }
        fader.onChange = { [weak self] value in
            guard let self = self else { return }
            self.onSelect?(self.index)
            self.onVolume?(self.index, value)
        }
        nameLabel.onClick = { [weak self] in
            guard let self = self else { return }
            self.onSelect?(self.index)
            self.onOpenEditor?(self.index)
        }
        knob.onLearnClick = { [weak self] in self?.learnClicked(.macro(self?.index ?? 0)) }
        power.onLearnClick = { [weak self] in self?.learnClicked(.mute(self?.index ?? 0)) }
        fader.onLearnClick = { [weak self] in self?.learnClicked(.volume(self?.index ?? 0)) }
    }

    private func learnClicked(_ target: MapTarget) {
        onSelect?(index)
        onLearn?(target)
    }

    override func mouseDown(with event: NSEvent) {
        onSelect?(index)
    }

    func update(from layer: LayerState) {
        let param = layer.macroParam(forLayer: index)
        captionLabel.stringValue = param.title
        knob.defaultValue = param.defaultValue
        knob.value = layer.value(param)
        knob.isDimmed = layer.muted
        power.isOn = !layer.muted
        fader.value = layer.volume
        fader.isDimmed = layer.muted
        if let title = layer.title, !title.isEmpty {
            nameLabel.stringValue = title
        } else if layer.sf2Path == nil {
            nameLabel.stringValue = "Vazio"
        } else {
            nameLabel.stringValue = layer.presetName
        }
    }

    func applyLearnStates(_ provider: (MapTarget) -> LearnState) {
        knob.learnState = provider(.macro(index))
        power.learnState = provider(.mute(index))
        fader.learnState = provider(.volume(index))
    }

    func setMeter(_ level: Float) {
        // sobe rápido, desce devagar
        shownLevel = max(level, shownLevel * 0.82)
        fader.level = min(1, shownLevel * 1.8)
    }
}
