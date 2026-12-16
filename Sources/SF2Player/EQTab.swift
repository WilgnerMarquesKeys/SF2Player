import AppKit

/// Gráfico da resposta em frequência com 8 pontos arrastáveis.
final class EQGraphView: NSView {
    var bands: [EQBandState] = EQBandState.defaults() { didSet { needsDisplay = true } }
    var selected = 3 { didSet { needsDisplay = true } }
    var toneLow = 0.0 { didSet { needsDisplay = true } }
    var toneMid = 0.0 { didSet { needsDisplay = true } }
    var toneHigh = 0.0 { didSet { needsDisplay = true } }
    var cutoff = 1.0 { didSet { needsDisplay = true } }

    var onSelect: ((Int) -> Void)?
    var onBandMoved: ((Int, Double, Double) -> Void)?
    var onQChanged: ((Int, Double) -> Void)?
    var onReset: ((Int) -> Void)?

    private var dragging: Int?

    override var acceptsFirstResponder: Bool { return false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { return true }

    private var plot: NSRect {
        return NSRect(x: 40, y: 22, width: max(10, bounds.width - 54), height: max(10, bounds.height - 34))
    }

    private func xPosition(_ frequency: Double) -> CGFloat {
        return plot.minX + CGFloat(EQMath.position(forFrequency: frequency)) * plot.width
    }

    private func yPosition(_ gain: Double) -> CGFloat {
        return plot.midY + CGFloat(max(-12, min(12, gain)) / 12.0) * (plot.height / 2)
    }

    private func nodePoint(_ band: EQBandState) -> NSPoint {
        return NSPoint(x: xPosition(band.frequency), y: yPosition(band.gain))
    }

    override func draw(_ dirtyRect: NSRect) {
        let area = plot
        Theme.rgb(0x07121F).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()

        let labelAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 9),
            .foregroundColor: Stage.dim
        ]

        // linhas verticais (frequência)
        let gridFrequencies: [Double] = [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000]
        let gridNames: [Double: String] = [20: "20", 100: "100", 1000: "1k", 10000: "10k", 20000: "20k"]
        for f in gridFrequencies {
            let x = xPosition(f)
            let line = NSBezierPath()
            line.move(to: NSPoint(x: x, y: area.minY))
            line.line(to: NSPoint(x: x, y: area.maxY))
            line.lineWidth = 1
            Stage.panelLine.setStroke()
            line.stroke()
            if let name = gridNames[f] {
                (name as NSString).draw(at: NSPoint(x: x - 8, y: 6), withAttributes: labelAttributes)
            }
        }
        // linhas horizontais (dB)
        for db in [-12, -6, 0, 6, 12] {
            let y = yPosition(Double(db))
            let line = NSBezierPath()
            line.move(to: NSPoint(x: area.minX, y: y))
            line.line(to: NSPoint(x: area.maxX, y: y))
            line.lineWidth = db == 0 ? 1.5 : 1
            (db == 0 ? Theme.rgb(0x35557F) : Stage.panelLine).setStroke()
            line.stroke()
            let text = db > 0 ? "+\(db)" : "\(db)"
            (text as NSString).draw(at: NSPoint(x: 8, y: y - 6), withAttributes: labelAttributes)
        }

        // curva de resposta
        let curve = NSBezierPath()
        let steps = 300
        for i in 0...steps {
            let position = Double(i) / Double(steps)
            let frequency = EQMath.frequency(forPosition: position)
            let db = EQMath.totalResponse(bands: bands, low: toneLow, mid: toneMid, high: toneHigh,
                                          cutoff: cutoff, at: frequency)
            let point = NSPoint(x: area.minX + CGFloat(position) * area.width, y: yPosition(db))
            if i == 0 { curve.move(to: point) } else { curve.line(to: point) }
        }
        curve.lineWidth = 2
        Stage.accent.setStroke()
        curve.stroke()

        // pontos das bandas
        for (index, band) in bands.enumerated() {
            let center = nodePoint(band)
            let isSelected = (index == selected)
            let rect = NSRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18)
            let node = NSBezierPath(ovalIn: rect)
            (isSelected ? Stage.accent : Theme.rgb(0x0B1626)).setFill()
            node.fill()
            (band.enabled ? Stage.accent : Stage.dim).setStroke()
            node.lineWidth = 1.5
            node.stroke()
            let number = "\(index + 1)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 9),
                .foregroundColor: isSelected ? NSColor.black : NSColor.white
            ]
            let size = number.size(withAttributes: attributes)
            number.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        var best: Int? = nil
        var bestDistance: CGFloat = 16
        for (index, band) in bands.enumerated() {
            let center = nodePoint(band)
            let distance = hypot(center.x - point.x, center.y - point.y)
            if distance < bestDistance {
                bestDistance = distance
                best = index
            }
        }
        guard let index = best else { return }
        selected = index
        dragging = index
        onSelect?(index)
        if event.clickCount == 2 { onReset?(index) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let index = dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        let area = plot
        let position = Double((point.x - area.minX) / area.width)
        let frequency = EQMath.frequency(forPosition: position)
        let gain = max(-12, min(12, Double((point.y - area.midY) / (area.height / 2)) * 12))
        onBandMoved?(index, frequency, gain)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = nil
    }

    override func scrollWheel(with event: NSEvent) {
        guard selected >= 0, selected < bands.count else { return }
        let q = bands[selected].q * exp(Double(event.scrollingDeltaY) * 0.02)
        onQChanged?(selected, max(0.3, min(12, q)))
    }
}

/// Aba 01 — EQUALIZER (8 bandas paramétricas + passa-baixa).
final class EQTabView: EditorTabBase {

    private let graph = EQGraphView()
    private var gainLabels: [NSTextField] = []
    private var faders: [SLFader] = []
    private var onButtons: [SLButton] = []
    private var frequencyLabels: [NSTextField] = []
    private var columns: [NSView] = []
    private var selectedBand = 3

    private let bandPanel = StagePanel(title: "BANDA 04", subtitle: "Filtro paramétrico")
    private let typePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let frequencyKnob = KnobGroup(caption: "Frequência", size: 56, defaultValue: 0.5)
    private let qKnob = KnobGroup(caption: "Largura · Q", size: 56, defaultValue: 0.5)
    private let gainValue = Theme.label("+0.0 dB", size: 11, bold: true, color: Stage.accent)
    private let cutoffKnob = KnobGroup(caption: "Cutoff", size: 70, defaultValue: 1)

    private static func qToPosition(_ q: Double) -> Double {
        return log(max(0.3, min(12, q)) / 0.3) / log(40.0)
    }

    private static func positionToQ(_ p: Double) -> Double {
        return 0.3 * pow(40.0, max(0, min(1, p)))
    }

    private func frequencyText(_ f: Double) -> String {
        return f >= 1000 ? String(format: "%.1fk", f / 1000) : String(format: "%.0f", f)
    }

    init(host: TimbreEditorHost) {
        super.init(frame: .zero)
        self.host = host
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    // MARK: - Montagem

    private func build() {
        // ---------- painel do gráfico ----------
        let eqPanel = StagePanel(title: "8 BAND PARAMETRIC EQ", subtitle: "Resposta de frequência")
        eqPanel.resetButton.onClick = { [weak self] in self?.resetAllBands() }

        graph.translatesAutoresizingMaskIntoConstraints = false
        graph.heightAnchor.constraint(equalToConstant: 250).isActive = true
        graph.onSelect = { [weak self] index in self?.selectBand(index) }
        graph.onBandMoved = { [weak self] index, frequency, gain in
            self?.change { state in
                var list = state.eqBandList
                list[index].frequency = frequency
                list[index].gain = gain
                state.eqBandList = list
            }
            self?.reload()
        }
        graph.onQChanged = { [weak self] index, q in
            self?.change { state in
                var list = state.eqBandList
                list[index].q = q
                state.eqBandList = list
            }
            self?.reload()
        }
        graph.onReset = { [weak self] index in self?.resetBand(index) }

        let hint = Theme.label("Arraste os pontos para ajustar as bandas. Role o mouse sobre o gráfico para mudar o Q.", size: 10, color: Stage.dim)
        let range = Theme.label("±12 dB", size: 10, color: Stage.dim)
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        let hintRow = NSStackView(views: [hint, spacer, range])
        hintRow.orientation = .horizontal

        // ---------- faixas das 8 bandas ----------
        var columnViews: [NSView] = []
        for index in 0..<8 {
            let number = Theme.label(String(format: "%02d", index + 1), size: 9, bold: true, color: Stage.dim)
            let gainLabel = Theme.label("+0.0", size: 11, bold: true, color: NSColor.white)
            let fader = SLFader()
            fader.showsMeter = false
            fader.defaultValue = 0.5
            fader.value = 0.5
            fader.translatesAutoresizingMaskIntoConstraints = false
            fader.widthAnchor.constraint(equalToConstant: 40).isActive = true
            fader.heightAnchor.constraint(equalToConstant: 100).isActive = true
            let onButton = SLButton(title: "ON", size: NSSize(width: 40, height: 22))
            onButton.isToggle = true
            onButton.fontSize = 10
            onButton.cornerRadius = 6
            let frequencyLabel = Theme.label("", size: 9, bold: true, color: Stage.dim)

            for label in [number, gainLabel, frequencyLabel] { label.alignment = .center }

            fader.onChange = { [weak self] value in
                self?.selectBand(index)
                self?.change { state in
                    var list = state.eqBandList
                    list[index].gain = (value - 0.5) * 24
                    state.eqBandList = list
                }
                self?.reload()
            }
            onButton.onToggle = { [weak self] on in
                self?.selectBand(index)
                self?.change { state in
                    var list = state.eqBandList
                    list[index].enabled = on
                    state.eqBandList = list
                }
                self?.reload()
            }

            let column = NSStackView(views: [number, gainLabel, fader, onButton, frequencyLabel])
            column.orientation = .vertical
            column.alignment = .centerX
            column.spacing = 5
            column.edgeInsets = NSEdgeInsets(top: 6, left: 4, bottom: 6, right: 4)
            column.wantsLayer = true
            column.layer?.cornerRadius = 6

            gainLabels.append(gainLabel)
            faders.append(fader)
            onButtons.append(onButton)
            frequencyLabels.append(frequencyLabel)
            columns.append(column)
            columnViews.append(column)
        }
        let strip = NSStackView(views: columnViews)
        strip.orientation = .horizontal
        strip.distribution = .fillEqually
        strip.spacing = 4

        eqPanel.body.addArrangedSubview(graph)
        eqPanel.body.addArrangedSubview(hintRow)
        eqPanel.body.addArrangedSubview(strip)
        graph.widthAnchor.constraint(equalTo: eqPanel.body.widthAnchor, constant: -28).isActive = true
        hintRow.widthAnchor.constraint(equalTo: eqPanel.body.widthAnchor, constant: -28).isActive = true
        strip.widthAnchor.constraint(equalTo: eqPanel.body.widthAnchor, constant: -28).isActive = true

        // ---------- painel da banda selecionada ----------
        typePopup.addItems(withTitles: ["Sino", "Prateleira grave", "Prateleira aguda", "Passa-altas", "Notch"])
        typePopup.target = self
        typePopup.action = #selector(typeChanged(_:))
        typePopup.translatesAutoresizingMaskIntoConstraints = false
        typePopup.widthAnchor.constraint(equalToConstant: 200).isActive = true

        frequencyKnob.format = { [weak self] v in
            self?.frequencyText(EQMath.frequency(forPosition: v)).appending(" Hz") ?? ""
        }
        qKnob.format = { v in String(format: "%.2f", EQTabView.positionToQ(v)) }
        frequencyKnob.onChange = { [weak self] value in
            guard let self = self else { return }
            let frequency = EQMath.frequency(forPosition: value)
            let index = self.selectedBand
            self.change { state in
                var list = state.eqBandList
                list[index].frequency = frequency
                state.eqBandList = list
            }
            self.reload()
        }
        qKnob.onChange = { [weak self] value in
            guard let self = self else { return }
            let index = self.selectedBand
            let q = EQTabView.positionToQ(value)
            self.change { state in
                var list = state.eqBandList
                list[index].q = q
                state.eqBandList = list
            }
            self.reload()
        }
        let knobsRow = NSStackView(views: [frequencyKnob, qKnob])
        knobsRow.orientation = .horizontal
        knobsRow.spacing = 14
        let gainCaption = Theme.label("GANHO", size: 9, bold: true, color: Stage.dim)
        let gainSpacer = NSView()
        gainSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        let gainRow = NSStackView(views: [gainCaption, gainSpacer, gainValue])
        gainRow.orientation = .horizontal
        bandPanel.body.addArrangedSubview(typePopup)
        bandPanel.body.addArrangedSubview(knobsRow)
        bandPanel.body.addArrangedSubview(gainRow)
        gainRow.widthAnchor.constraint(equalTo: bandPanel.body.widthAnchor, constant: -28).isActive = true
        bandPanel.resetButton.onClick = { [weak self] in
            guard let self = self else { return }
            self.resetBand(self.selectedBand)
        }

        // ---------- painel do passa-baixa ----------
        let lowPassPanel = StagePanel(title: "LOW PASS", subtitle: "Corte de agudos")
        cutoffKnob.format = { v in SoundParam.cutoff.displayText(v) }
        cutoffKnob.onChange = { [weak self] value in
            self?.change { $0.cutoff = value }
            self?.reload()
        }
        let note = Theme.label("O filtro atua sobre este timbre.", size: 10, color: Stage.dim)
        lowPassPanel.body.addArrangedSubview(cutoffKnob)
        lowPassPanel.body.addArrangedSubview(note)
        lowPassPanel.resetButton.onClick = { [weak self] in
            self?.change { $0.cutoff = 1.0 }
            self?.reload()
        }

        let rightColumn = NSStackView(views: [bandPanel, lowPassPanel])
        rightColumn.orientation = .vertical
        rightColumn.alignment = .leading
        rightColumn.spacing = 12
        for panel in [bandPanel, lowPassPanel] {
            panel.translatesAutoresizingMaskIntoConstraints = false
            panel.widthAnchor.constraint(equalToConstant: 270).isActive = true
        }

        let root = NSStackView(views: [eqPanel, rightColumn])
        root.orientation = .horizontal
        root.alignment = .top
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 18)
        ])
    }

    // MARK: - Ações

    @objc private func typeChanged(_ sender: NSPopUpButton) {
        let index = selectedBand
        let type = sender.indexOfSelectedItem
        change { state in
            var list = state.eqBandList
            list[index].type = type
            state.eqBandList = list
        }
        reload()
    }

    private func selectBand(_ index: Int) {
        guard index >= 0, index < 8 else { return }
        selectedBand = index
        reload()
    }

    private func resetBand(_ index: Int) {
        guard index >= 0, index < 8 else { return }
        change { state in
            var list = state.eqBandList
            list[index] = EQBandState.defaults()[index]
            state.eqBandList = list
        }
        reload()
    }

    private func resetAllBands() {
        change { $0.eqBandList = EQBandState.defaults() }
        reload()
    }

    // MARK: - Atualização

    override func reload() {
        let state = current
        let list = state.eqBandList
        let band = list[selectedBand]

        graph.bands = list
        graph.selected = selectedBand
        graph.toneLow = SoundParam.gainDB(state.eqLow)
        graph.toneMid = SoundParam.gainDB(state.eqMid)
        graph.toneHigh = SoundParam.gainDB(state.eqHigh)
        graph.cutoff = state.cutoff

        for index in 0..<8 {
            let item = list[index]
            faders[index].value = (item.gain + 12) / 24
            faders[index].isDimmed = !item.enabled
            gainLabels[index].stringValue = String(format: "%+.1f", item.gain)
            onButtons[index].isOn = item.enabled
            frequencyLabels[index].stringValue = frequencyText(item.frequency)
            columns[index].layer?.backgroundColor = (index == selectedBand)
                ? Theme.rgb(0x14304F).cgColor
                : NSColor.clear.cgColor
        }

        bandPanel.titleLabel.stringValue = String(format: "BANDA %02d", selectedBand + 1)
        typePopup.selectItem(at: max(0, min(4, band.type)))
        frequencyKnob.setValue(EQMath.position(forFrequency: band.frequency))
        qKnob.setValue(EQTabView.qToPosition(band.q))
        gainValue.stringValue = String(format: "%+.1f dB", band.gain)
        cutoffKnob.setValue(state.cutoff)
    }
}
