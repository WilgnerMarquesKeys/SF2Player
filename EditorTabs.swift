import AppKit

private func pad(_ stack: NSStackView, _ view: NSView, in panel: StagePanel) {
    stack.addArrangedSubview(view)
}

// MARK: - Aba 02: ENVELOPE

final class EnvelopeCurveView: NSView {
    var attack = 0.0 { didSet { needsDisplay = true } }      // s
    var decay = 1.5 { didSet { needsDisplay = true } }       // s
    var sustain = 1.0 { didSet { needsDisplay = true } }     // 0...1
    var releaseTime = 0.0 { didSet { needsDisplay = true } }  // s

    override func draw(_ dirtyRect: NSRect) {
        Theme.rgb(0x07121F).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        let area = bounds.insetBy(dx: 24, dy: 22)

        // escala "compacta" para as quatro fases caberem sempre
        let hold = 1.0
        let a = max(0.05, attack)
        let d = sustain < 0.999 ? max(0.05, decay) : 0.05
        let r = max(0.05, releaseTime)
        let total = a + d + hold + r
        func x(_ time: Double) -> CGFloat { return area.minX + CGFloat(time / total) * area.width }
        func y(_ level: Double) -> CGFloat { return area.minY + CGFloat(level) * area.height }

        Stage.panelLine.setStroke()
        let base = NSBezierPath()
        base.move(to: NSPoint(x: area.minX, y: area.minY))
        base.line(to: NSPoint(x: area.maxX, y: area.minY))
        base.lineWidth = 1
        base.stroke()

        let path = NSBezierPath()
        path.move(to: NSPoint(x: x(0), y: y(0)))
        path.line(to: NSPoint(x: x(a), y: y(1)))
        path.line(to: NSPoint(x: x(a + d), y: y(sustain)))
        path.line(to: NSPoint(x: x(a + d + hold), y: y(sustain)))
        path.line(to: NSPoint(x: x(total), y: y(0)))
        path.lineWidth = 2.5
        path.lineJoinStyle = .round
        Stage.accent.setStroke()
        path.stroke()

        let fill = path.copy() as? NSBezierPath ?? path
        fill.line(to: NSPoint(x: x(0), y: y(0)))
        fill.close()
        Stage.accent.withAlphaComponent(0.12).setFill()
        fill.fill()

        let labels = ["A", "D", "S", "R"]
        let positions = [x(a / 2), x(a + d / 2), x(a + d + hold / 2), x(a + d + hold + r / 2)]
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 10), .foregroundColor: Stage.dim]
        for (i, label) in labels.enumerated() {
            (label as NSString).draw(at: NSPoint(x: positions[i] - 3, y: 4), withAttributes: attributes)
        }
    }
}

final class EnvelopeTabView: EditorTabBase {
    private let curve = EnvelopeCurveView()
    private let attackKnob = KnobGroup(caption: "Attack", size: 62, defaultValue: 0)
    private let decayKnob = KnobGroup(caption: "Decay", size: 62, defaultValue: 0.43)
    private let sustainKnob = KnobGroup(caption: "Sustain", size: 62, defaultValue: 1)
    private let releaseKnob = KnobGroup(caption: "Release", size: 62, defaultValue: 0)

    init(host: TimbreEditorHost) {
        super.init(frame: .zero)
        self.host = host
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não é suportado") }

    private func seconds(_ s: Double) -> String {
        return s < 0.05 ? "Original" : String(format: "%.2f s", s)
    }

    private func build() {
        let panel = StagePanel(title: "ENVELOPE", subtitle: "Attack · Decay · Sustain · Release")
        panel.resetButton.onClick = { [weak self] in
            self?.change { state in
                state.setFX("attack", 0)
                state.setFX("decay", 0.43)
                state.sustain = 1
                state.release = 0
            }
            self?.reload()
        }
        curve.translatesAutoresizingMaskIntoConstraints = false
        curve.heightAnchor.constraint(equalToConstant: 210).isActive = true

        attackKnob.format = { [weak self] v in v < 0.01 ? "Imediato" : (self?.seconds(FXMap.attackSeconds(v)) ?? "") }
        decayKnob.format = { [weak self] v in self?.seconds(FXMap.decaySeconds(v)) ?? "" }
        sustainKnob.format = { v in String(format: "%.0f%%", v * 100) }
        releaseKnob.format = { v in SoundParam.release.displayText(v) }

        attackKnob.onChange = { [weak self] v in self?.change { $0.setFX("attack", v) }; self?.reload() }
        decayKnob.onChange = { [weak self] v in self?.change { $0.setFX("decay", v) }; self?.reload() }
        sustainKnob.onChange = { [weak self] v in self?.change { $0.sustain = v }; self?.reload() }
        releaseKnob.onChange = { [weak self] v in self?.change { $0.release = v }; self?.reload() }

        let knobs = NSStackView(views: [attackKnob, decayKnob, sustainKnob, releaseKnob])
        knobs.orientation = .horizontal
        knobs.distribution = .fillEqually
        knobs.spacing = 20
        let note = Theme.label("O envelope vale para a camada inteira: todas as notas tocadas juntas sobem e descem juntas.", size: 10, color: Stage.dim)

        panel.body.addArrangedSubview(curve)
        panel.body.addArrangedSubview(knobs)
        panel.body.addArrangedSubview(note)
        curve.widthAnchor.constraint(equalTo: panel.body.widthAnchor, constant: -28).isActive = true
        knobs.widthAnchor.constraint(equalTo: panel.body.widthAnchor, constant: -28).isActive = true

        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 18)
        ])
    }

    override func reload() {
        let state = current
        attackKnob.setValue(state.fx("attack"))
        decayKnob.setValue(state.fx("decay"))
        sustainKnob.setValue(state.sustain)
        releaseKnob.setValue(state.release)
        curve.attack = FXMap.attackSeconds(state.fx("attack"))
        curve.decay = FXMap.decaySeconds(state.fx("decay"))
        curve.sustain = state.sustain
        curve.releaseTime = SoundParam.releaseSeconds(state.release)
    }
}

// MARK: - Aba 03: COMPRESSOR

final class CompressorTabView: EditorTabBase {
    private let onButton = SLButton(title: "ON", size: NSSize(width: 46, height: 22))
    private let thresholdKnob = KnobGroup(caption: "Limiar", size: 62, defaultValue: 0.5)
    private let headroomKnob = KnobGroup(caption: "Taxa (headroom)", size: 62, defaultValue: 0.3)
    private let attackKnob = KnobGroup(caption: "Ataque", size: 62, defaultValue: 0.1)
    private let releaseKnob = KnobGroup(caption: "Liberação", size: 62, defaultValue: 0.1)
    private let gainKnob = KnobGroup(caption: "Ganho", size: 62, defaultValue: 0.5)

    init(host: TimbreEditorHost) {
        super.init(frame: .zero)
        self.host = host
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não é suportado") }

    private func build() {
        let panel = StagePanel(title: "COMPRESSOR", subtitle: "Dinâmica do timbre")
        onButton.isToggle = true
        onButton.fontSize = 10
        onButton.cornerRadius = 6
        onButton.onToggle = { [weak self] on in
            self?.change { $0.setFX("comp.on", on ? 1 : 0) }
            self?.reload()
        }
        panel.accessory.addArrangedSubview(onButton)
        panel.resetButton.onClick = { [weak self] in
            self?.change { state in
                for key in ["comp.threshold", "comp.headroom", "comp.attack", "comp.release", "comp.gain"] {
                    state.setFX(key, LayerExtra.defaults[key] ?? 0.5)
                }
            }
            self?.reload()
        }

        thresholdKnob.format = { v in String(format: "%.0f dB", FXMap.compThreshold(v)) }
        headroomKnob.format = { v in String(format: "%.1f dB", FXMap.compHeadroom(v)) }
        attackKnob.format = { v in String(format: "%.1f ms", FXMap.compAttack(v) * 1000) }
        releaseKnob.format = { v in String(format: "%.0f ms", FXMap.compRelease(v) * 1000) }
        gainKnob.format = { v in String(format: "%+.1f dB", FXMap.compGain(v)) }

        let bindings: [(KnobGroup, String)] = [
            (thresholdKnob, "comp.threshold"), (headroomKnob, "comp.headroom"),
            (attackKnob, "comp.attack"), (releaseKnob, "comp.release"), (gainKnob, "comp.gain")
        ]
        for (knob, key) in bindings {
            knob.onChange = { [weak self] v in
                self?.change { $0.setFX(key, v) }
                self?.reload()
            }
        }
        let knobs = NSStackView(views: bindings.map { $0.0 })
        knobs.orientation = .horizontal
        knobs.distribution = .fillEqually
        knobs.spacing = 16
        let note = Theme.label("Com o ON desligado, o knob Compressor da tela principal continua valendo.", size: 10, color: Stage.dim)

        panel.body.addArrangedSubview(knobs)
        panel.body.addArrangedSubview(note)
        knobs.widthAnchor.constraint(equalTo: panel.body.widthAnchor, constant: -28).isActive = true

        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 18)
        ])
    }

    override func reload() {
        let state = current
        onButton.isOn = state.fx("comp.on") > 0.5
        thresholdKnob.setValue(state.fx("comp.threshold"))
        headroomKnob.setValue(state.fx("comp.headroom"))
        attackKnob.setValue(state.fx("comp.attack"))
        releaseKnob.setValue(state.fx("comp.release"))
        gainKnob.setValue(state.fx("comp.gain"))
    }
}

// MARK: - Aba 04: FX

final class FXTabView: EditorTabBase {
    private var onButtons: [String: SLButton] = [:]
    private var knobs: [String: KnobGroup] = [:]

    init(host: TimbreEditorHost) {
        super.init(frame: .zero)
        self.host = host
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não é suportado") }

    private func makePanel(title: String, subtitle: String, onKey: String,
                           knobSpecs: [(String, String, (Double) -> String)]) -> StagePanel {
        let panel = StagePanel(title: title, subtitle: subtitle)
        let button = SLButton(title: "ON", size: NSSize(width: 46, height: 22))
        button.isToggle = true
        button.fontSize = 10
        button.cornerRadius = 6
        button.onToggle = { [weak self] on in
            self?.change { $0.setFX(onKey, on ? 1 : 0) }
            self?.reload()
        }
        onButtons[onKey] = button
        panel.accessory.addArrangedSubview(button)

        var views: [NSView] = []
        for spec in knobSpecs {
            let key = spec.1
            let group = KnobGroup(caption: spec.0, size: 56, defaultValue: LayerExtra.defaults[key] ?? 0.5)
            group.format = spec.2
            group.onChange = { [weak self] value in
                self?.change { $0.setFX(key, value) }
                self?.reload()
            }
            knobs[key] = group
            views.append(group)
        }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.distribution = .fillEqually
        row.spacing = 12
        panel.body.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: panel.body.widthAnchor, constant: -28).isActive = true

        let keysToReset = knobSpecs.map { $0.1 }
        panel.resetButton.onClick = { [weak self] in
            self?.change { state in
                state.setFX(onKey, 0)
                for key in keysToReset { state.setFX(key, LayerExtra.defaults[key] ?? 0.5) }
            }
            self?.reload()
        }
        return panel
    }

    private func percent(_ v: Double) -> String { return String(format: "%.0f%%", v * 100) }

    private func build() {
        let delay = makePanel(title: "DELAY", subtitle: "Eco", onKey: "delay.on", knobSpecs: [
            ("Tempo", "delay.time", { String(format: "%.0f ms", FXMap.delayTime($0) * 1000) }),
            ("Repetições", "delay.feedback", { String(format: "%.0f%%", FXMap.delayFeedback($0)) }),
            ("Mix", "delay.mix", { String(format: "%.0f%%", $0 * 100) })
        ])
        let drive = makePanel(title: "DRIVE", subtitle: "Saturação", onKey: "drive.on", knobSpecs: [
            ("Quantidade", "drive.amount", { String(format: "%+.0f dB", FXMap.driveGain($0)) }),
            ("Mix", "drive.mix", { String(format: "%.0f%%", $0 * 100) })
        ])
        let tremolo = makePanel(title: "TREMOLO", subtitle: "Variação de volume", onKey: "trem.on", knobSpecs: [
            ("Velocidade", "trem.rate", { String(format: "%.1f Hz", FXMap.lfoRate($0)) }),
            ("Profundidade", "trem.depth", { String(format: "%.0f%%", $0 * 100) })
        ])
        let autopan = makePanel(title: "AUTO-PAN", subtitle: "Vai e volta entre os lados", onKey: "pan.on", knobSpecs: [
            ("Velocidade", "pan.rate", { String(format: "%.1f Hz", FXMap.lfoRate($0)) }),
            ("Profundidade", "pan.depth", { String(format: "%.0f%%", $0 * 100) })
        ])

        let topRow = NSStackView(views: [delay, drive])
        let bottomRow = NSStackView(views: [tremolo, autopan])
        for row in [topRow, bottomRow] {
            row.orientation = .horizontal
            row.distribution = .fillEqually
            row.spacing = 14
        }
        let root = NSStackView(views: [topRow, bottomRow])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            topRow.widthAnchor.constraint(equalTo: root.widthAnchor),
            bottomRow.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
    }

    override func reload() {
        let state = current
        for (key, button) in onButtons { button.isOn = state.fx(key) > 0.5 }
        for (key, group) in knobs { group.setValue(state.fx(key)) }
    }
}

// MARK: - Aba 05: REVERB

final class ReverbTabView: EditorTabBase {
    private let typePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let mixKnob = KnobGroup(caption: "Mix", size: 70, defaultValue: 0)

    init(host: TimbreEditorHost) {
        super.init(frame: .zero)
        self.host = host
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não é suportado") }

    private func build() {
        let panel = StagePanel(title: "REVERB", subtitle: "Ambiente do timbre")
        typePopup.addItems(withTitles: ["Sala pequena", "Sala média", "Sala grande", "Hall médio", "Hall grande", "Placa", "Catedral"])
        typePopup.target = self
        typePopup.action = #selector(typeChanged(_:))
        typePopup.translatesAutoresizingMaskIntoConstraints = false
        typePopup.widthAnchor.constraint(equalToConstant: 220).isActive = true
        mixKnob.onChange = { [weak self] v in
            self?.change { $0.reverb = v }
            self?.reload()
        }
        panel.resetButton.onClick = { [weak self] in
            self?.change { state in
                state.reverb = 0
                state.reverbType = 4
            }
            self?.reload()
        }
        let typeCaption = Theme.label("TIPO DE AMBIENTE", size: 9, bold: true, color: Stage.dim)
        panel.body.addArrangedSubview(typeCaption)
        panel.body.addArrangedSubview(typePopup)
        panel.body.addArrangedSubview(mixKnob)
        panel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            panel.widthAnchor.constraint(equalToConstant: 420)
        ])
    }

    @objc private func typeChanged(_ sender: NSPopUpButton) {
        let type = sender.indexOfSelectedItem
        change { $0.reverbType = type }
    }

    override func reload() {
        let state = current
        typePopup.selectItem(at: max(0, min(6, state.reverbType ?? 4)))
        mixKnob.setValue(state.reverb)
    }
}

// MARK: - Aba 06: GERAL

final class GeneralTabView: EditorTabBase, NSTextFieldDelegate {
    private let nameField = NSTextField()
    private let macroPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let hostSlot = NSView()
    private weak var attachedPanel: NSView?

    init(host: TimbreEditorHost) {
        super.init(frame: .zero)
        self.host = host
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) não é suportado") }

    private func build() {
        let panel = StagePanel(title: "TELA PRINCIPAL", subtitle: "Como este timbre aparece na tela principal", showsReset: false)
        nameField.placeholderString = "Nome na tela principal"
        nameField.delegate = self
        nameField.translatesAutoresizingMaskIntoConstraints = false
        nameField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        macroPopup.addItems(withTitles: SoundParam.allCases.map { $0.title })
        macroPopup.target = self
        macroPopup.action = #selector(macroChanged(_:))
        macroPopup.translatesAutoresizingMaskIntoConstraints = false
        macroPopup.widthAnchor.constraint(equalToConstant: 180).isActive = true

        let nameColumn = NSStackView(views: [Theme.label("NOME", size: 9, bold: true, color: Stage.dim), nameField])
        nameColumn.orientation = .vertical
        nameColumn.alignment = .leading
        nameColumn.spacing = 4
        let macroColumn = NSStackView(views: [Theme.label("KNOB DA TELA PRINCIPAL CONTROLA", size: 9, bold: true, color: Stage.dim), macroPopup])
        macroColumn.orientation = .vertical
        macroColumn.alignment = .leading
        macroColumn.spacing = 4
        let row = NSStackView(views: [nameColumn, macroColumn])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 24
        panel.body.addArrangedSubview(row)

        panel.translatesAutoresizingMaskIntoConstraints = false
        hostSlot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(panel)
        addSubview(hostSlot)
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            panel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            hostSlot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            hostSlot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            hostSlot.topAnchor.constraint(equalTo: panel.bottomAnchor, constant: 14),
            hostSlot.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10)
        ])
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        let text = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        change { $0.title = text.isEmpty ? nil : text }
    }

    @objc private func macroChanged(_ sender: NSPopUpButton) {
        let raw = sender.indexOfSelectedItem
        change { $0.extra.macroParam = raw }
    }

    override func reload() {
        let state = current
        nameField.stringValue = state.title ?? ""
        macroPopup.selectItem(at: state.macroParam(forLayer: layerIndex).rawValue)

        // o painel de SoundFont/teclas/canal/etc. vem da janela principal
        guard let panel = host?.editorGeneralPanel() else { return }
        if panel.superview !== hostSlot {
            panel.removeFromSuperview()
            panel.translatesAutoresizingMaskIntoConstraints = false
            hostSlot.addSubview(panel)
            NSLayoutConstraint.activate([
                panel.leadingAnchor.constraint(equalTo: hostSlot.leadingAnchor),
                panel.trailingAnchor.constraint(equalTo: hostSlot.trailingAnchor),
                panel.topAnchor.constraint(equalTo: hostSlot.topAnchor),
                panel.bottomAnchor.constraint(equalTo: hostSlot.bottomAnchor)
            ])
        }
        attachedPanel = panel
    }
}
