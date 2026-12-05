import AppKit

final class MainWindowController: NSWindowController, NSWindowDelegate {

    // MARK: - Serviços
    private let layerCount = 8
    private let audio = MultiSamplerEngine(layerCount: 8)
    private let midi = MIDIManager()
    private let mapStore = MIDIMapStore()
    private let workQueue = DispatchQueue(label: "br.com.exemplo.sf2player.work", qos: .userInitiated)

    // MARK: - Estado
    private var state = PerformanceState.empty(layerCount: 8)
    private var selected = 0
    private var parsedFiles: [Int: SF2File] = [:]
    private var loadedKeys = [String](repeating: "", count: 8)
    private var loadTokens = [Int](repeating: 0, count: 8)
    private var currentMemory = 1
    private var isShutDown = false
    private var learnMode = false
    private var armedTarget: MapTarget?
    private var lastMapped: [String: Double] = [:]

    // MARK: - Interface: topo
    private var memoryButtons: [ToggleButton] = []
    private let saveButton = ToggleButton(title: "Salvar")
    private let learnButton = ToggleButton(title: "MIDI LEARN")
    private let clearMapButton = ToggleButton(title: "Limpar MIDI")
    private let bluetoothButton = ToggleButton(title: "Bluetooth…")

    // MARK: - Interface: mixer
    private var strips: [ChannelStripView] = []
    private let masterFader = FaderView()
    private let gainKnob = KnobView()
    private let masterValueLabel = Theme.label("80%", size: 10)
    private let gainValueLabel = Theme.label("+0.0 dB", size: 10)
    private let panicButton = ToggleButton(title: "PANIC")

    // MARK: - Interface: painel da camada selecionada
    private let detailTitle = Theme.label("CAMADA 1", size: 10, bold: true, color: Theme.cyan)
    private let loadButton = ToggleButton(title: "Carregar .sf2…")
    private let fileLabel = Theme.label("nenhum arquivo", size: 11, color: Theme.textDim)
    private let presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let lowLabel = Theme.label("C-1", size: 12, bold: true)
    private let highLabel = Theme.label("G9", size: 12, bold: true)
    private let lowStepper = NSStepper()
    private let highStepper = NSStepper()
    private let channelPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let transposeLabel = Theme.label("0 st", size: 12, bold: true)
    private let transposeStepper = NSStepper()
    private let reverbTypePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let registersButton = ToggleButton(title: "Pad 4 registros")

    // MARK: - Interface: knobs do som (Cutoff, Release, Compressor, Reverb, Sustain, Low, Mid, High)
    private var soundKnobs: [KnobView] = []
    private var soundValueLabels: [NSTextField] = []
    private let linkAllButton = ToggleButton(title: "TODAS")
    private let pitchPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let testPitchButton = ToggleButton(title: "Testar afinação")
    private var pitchTestRunner: PitchTestRunner?
    private var testRunning = false
    private var reportWindow: NSWindow?
    private var reportText = ""
    private let testEQButton = ToggleButton(title: "Testar EQ")
    private var eqTestRunner: EQTestRunner?
    private let velocityLabel = Theme.label("100", size: 11, bold: true)
    private let velocityStepper = NSStepper()
    private let gearButton = IconButton(kind: .gear, size: 30)
    private let perfLabel = Theme.label("", size: 11, color: Theme.textDim)
    private let monitor = PerformanceMonitor()
    private var settingsController: SettingsWindowController?

    // MARK: - Interface: rodapé
    private let keyboard = PianoKeyboardView()
    private let octaveDownButton = ToggleButton(title: "Oitava −")
    private let octaveUpButton = ToggleButton(title: "Oitava +")
    private let octaveLabel = Theme.label("", size: 11, color: Theme.textDim)
    private let midiLabel = Theme.label("MIDI: procurando controladores…", size: 11, color: Theme.textDim)
    private let statusLabel = Theme.label("Escolha uma camada e carregue um arquivo .sf2.", size: 11, color: Theme.textDim)

    // MARK: - Inicialização

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Céu na Terra"
        window.minSize = NSSize(width: 1080, height: 700)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = BackgroundView()
        window.center()
        super.init(window: window)
        window.delegate = self

        buildUI()
        wireEvents()
        startServices()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    func focusKeyboard() {
        window?.makeFirstResponder(keyboard)
    }

    func shutdown() {
        if isShutDown { return }
        isShutDown = true
        PerformanceStore.save(state, key: "session.last")
        monitor.stop()
        midi.stop()
        audio.stop()
    }

    func windowWillClose(_ notification: Notification) {
        shutdown()
    }

    // MARK: - Helpers de layout

    private func vstack(_ views: [NSView], spacing: CGFloat = 4,
                        alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = alignment
        stack.spacing = spacing
        return stack
    }

    private func hstack(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private func column(_ caption: String, _ content: NSView) -> NSStackView {
        let title = Theme.label(caption.uppercased(), size: 9, bold: true, color: Theme.textDim)
        return vstack([title, content], spacing: 4)
    }

    private func fixWidth(_ view: NSView, _ width: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func configure(stepper: NSStepper, min: Int, max: Int, action: Selector) {
        stepper.minValue = Double(min)
        stepper.maxValue = Double(max)
        stepper.increment = 1
        stepper.valueWraps = false
        stepper.target = self
        stepper.action = action
        stepper.refusesFirstResponder = true
    }

    // MARK: - Construção da interface

    private func buildUI() {
        guard let content = window?.contentView else { return }

        // ---------- Barra superior ----------
        let titleLabel = Theme.label("Céu na Terra", size: 24, bold: true, color: Theme.cyan)
        let subtitle = Theme.label("Pads e SoundFonts ao vivo", size: 11, color: Theme.textDim)
        let titleStack = vstack([titleLabel, subtitle], spacing: 0)
        var titleViews: [NSView] = [titleStack]
        if let logo = appLogoView() { titleViews.insert(logo, at: 0) }
        let titleRow = hstack(titleViews, spacing: 10)

        gearButton.onClick = { [weak self] in self?.showSettings() }
        gearButton.toolTip = "Configurações de áudio"

        learnButton.isToggle = true
        learnButton.onColor = Theme.warn
        learnButton.onTextColor = Theme.dark
        learnButton.preferredSize = NSSize(width: 104, height: 26)
        learnButton.onToggle = { [weak self] on in self?.setLearnMode(on) }
        clearMapButton.preferredSize = NSSize(width: 90, height: 26)
        clearMapButton.onClick = { [weak self] in self?.confirmClearMappings() }
        bluetoothButton.preferredSize = NSSize(width: 92, height: 26)
        bluetoothButton.onClick = { [weak self] in self?.showBluetoothMIDI() }
        let midiRow = hstack([learnButton, clearMapButton, bluetoothButton], spacing: 6)

        var memoryViews: [NSView] = [Theme.label("MEMÓRIA", size: 10, bold: true, color: Theme.textDim)]
        for n in 1...4 {
            let button = ToggleButton(title: "\(n)")
            button.preferredSize = NSSize(width: 34, height: 26)
            button.fontSize = 12
            button.onClick = { [weak self] in self?.recallMemory(n) }
            memoryButtons.append(button)
            memoryViews.append(button)
        }
        saveButton.preferredSize = NSSize(width: 70, height: 26)
        saveButton.onClick = { [weak self] in self?.saveMemory() }
        memoryViews.append(saveButton)
        let memoryRow = hstack(memoryViews, spacing: 6)

        let topSpacer = NSView()
        topSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        let topBar = hstack([titleRow, topSpacer, midiRow, memoryRow, gearButton], spacing: 18)

        // ---------- Mixer: 8 camadas + master ----------
        for index in 0..<layerCount {
            let strip = ChannelStripView(index: index)
            strip.onSelect = { [weak self] i in self?.selectLayer(i) }
            strip.onVolume = { [weak self] i, v in self?.layerVolumeChanged(i, v) }
            strip.onPan = { [weak self] i, p in self?.layerPanChanged(i, p) }
            strip.onReverb = { [weak self] i, v in self?.layerReverbChanged(i, v) }
            strip.onMute = { [weak self] i, on in self?.layerMuteChanged(i, on) }
            strip.onSolo = { [weak self] i, on in self?.layerSoloChanged(i, on) }
            strip.onLearn = { [weak self] target in self?.handleLearnClick(target) }
            strips.append(strip)
        }
        strips[0].isSelected = true

        let masterPanel = makeMasterPanel()
        var stripViews: [NSView] = strips
        stripViews.append(masterPanel)
        let stripsRow = NSStackView(views: stripViews)
        stripsRow.orientation = .horizontal
        stripsRow.distribution = .fillEqually
        stripsRow.spacing = 8
        for view in stripViews {
            view.heightAnchor.constraint(equalTo: stripsRow.heightAnchor).isActive = true
        }

        // ---------- Painel da camada selecionada ----------
        let detail = PanelView()
        detail.fillColor = Theme.panelMid
        detail.cornerRadius = 10

        fixWidth(fileLabel, 130)
        loadButton.preferredSize = NSSize(width: 130, height: 26)
        let soundColumn = vstack([detailTitle, loadButton, fileLabel], spacing: 4)

        fixWidth(presetPopup, 210)
        presetPopup.addItem(withTitle: "(carregue um arquivo .sf2)")
        presetPopup.isEnabled = false
        let presetColumn = column("Timbre", presetPopup)

        configure(stepper: lowStepper, min: 0, max: 127, action: #selector(lowChanged(_:)))
        configure(stepper: highStepper, min: 0, max: 127, action: #selector(highChanged(_:)))
        fixWidth(lowLabel, 34)
        fixWidth(highLabel, 34)
        let rangeRow = hstack([Theme.label("de", size: 11, color: Theme.textDim), lowLabel, lowStepper,
                               Theme.label("até", size: 11, color: Theme.textDim), highLabel, highStepper], spacing: 4)
        let rangeColumn = column("Teclas", rangeRow)

        channelPopup.addItems(withTitles: ["Omni"] + (1...16).map { "Canal \($0)" })
        channelPopup.target = self
        channelPopup.action = #selector(channelChanged(_:))
        channelPopup.refusesFirstResponder = true
        fixWidth(channelPopup, 86)
        let channelColumn = column("Canal MIDI", channelPopup)

        configure(stepper: transposeStepper, min: -36, max: 36, action: #selector(transposeChanged(_:)))
        fixWidth(transposeLabel, 44)
        let transposeColumn = column("Transposição", hstack([transposeLabel, transposeStepper], spacing: 4))

        reverbTypePopup.addItems(withTitles: ["Sala pequena", "Sala média", "Sala grande", "Hall médio",
                                              "Hall grande", "Placa", "Catedral"])
        reverbTypePopup.target = self
        reverbTypePopup.action = #selector(reverbTypeChanged(_:))
        reverbTypePopup.refusesFirstResponder = true
        fixWidth(reverbTypePopup, 112)
        let reverbColumn = column("Tipo de reverb", reverbTypePopup)

        registersButton.preferredSize = NSSize(width: 140, height: 26)
        registersButton.onColor = Theme.accent
        registersButton.onClick = { [weak self] in self?.applyFourRegisters() }
        let shortcutColumn = column("Atalho", registersButton)

        let detailRow = NSStackView(views: [soundColumn, presetColumn, rangeColumn, channelColumn,
                                            transposeColumn, reverbColumn, shortcutColumn])
        detailRow.orientation = .horizontal
        detailRow.alignment = .top
        detailRow.spacing = 14

        let knobsRow = makeSoundKnobsRow()
        let detailStack = vstack([detailRow, knobsRow], spacing: 10)
        detailStack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        detailStack.translatesAutoresizingMaskIntoConstraints = false
        detail.addSubview(detailStack)
        NSLayoutConstraint.activate([
            detailStack.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            detailStack.topAnchor.constraint(equalTo: detail.topAnchor),
            detailStack.bottomAnchor.constraint(equalTo: detail.bottomAnchor)
        ])

        // ---------- Rodapé ----------
        octaveDownButton.preferredSize = NSSize(width: 74, height: 22)
        octaveUpButton.preferredSize = NSSize(width: 74, height: 22)
        octaveDownButton.fontSize = 10
        octaveUpButton.fontSize = 10
        octaveDownButton.onClick = { [weak self] in self?.shiftOctave(by: -12) }
        octaveUpButton.onClick = { [weak self] in self?.shiftOctave(by: 12) }
        fixWidth(octaveLabel, 70)
        octaveLabel.alignment = .center
        updateOctaveLabel()

        midiLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        statusLabel.alignment = .right
        statusLabel.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        configure(stepper: velocityStepper, min: 20, max: 127, action: #selector(velocityChanged(_:)))
        velocityStepper.integerValue = 100
        fixWidth(velocityLabel, 28)
        let velocityGroup = hstack([Theme.label("Velocity", size: 11, color: Theme.textDim), velocityLabel, velocityStepper], spacing: 4)
        perfLabel.setContentCompressionResistancePriority(NSLayoutConstraint.Priority(rawValue: 900), for: .horizontal)
        let bottomRow = hstack([velocityGroup, octaveDownButton, octaveLabel, octaveUpButton, midiLabel, statusLabel, perfLabel], spacing: 10)

        // ---------- Montagem ----------
        let rows: [NSView] = [topBar, stripsRow, detail, keyboard, bottomRow]
        let root = NSStackView(views: rows)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
        for row in rows {
            row.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
        stripsRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        stripsRow.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .vertical)
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        keyboard.heightAnchor.constraint(equalToConstant: 90).isActive = true
    }

    private func makeMasterPanel() -> PanelView {
        let panel = PanelView()
        panel.fillColor = Theme.panelMid

        let title = Theme.label("MASTER", size: 16, bold: true, color: Theme.cyan)
        title.alignment = .center
        let spacerLine = Theme.label(" ", size: 9, bold: true, color: Theme.textDim)
        spacerLine.alignment = .center
        let gainCaption = Theme.label("GANHO", size: 9, bold: true, color: Theme.textDim)
        gainCaption.alignment = .center

        gainKnob.isBipolar = false
        gainKnob.value = 0
        gainKnob.defaultValue = 0
        gainKnob.translatesAutoresizingMaskIntoConstraints = false
        gainKnob.widthAnchor.constraint(equalToConstant: 32).isActive = true
        gainKnob.heightAnchor.constraint(equalToConstant: 32).isActive = true
        gainKnob.onLearnClick = { [weak self] in self?.handleLearnClick(.masterGain) }

        masterFader.defaultValue = 0.8
        masterFader.translatesAutoresizingMaskIntoConstraints = false
        masterFader.widthAnchor.constraint(equalToConstant: 56).isActive = true
        masterFader.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
        masterFader.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .vertical)
        masterFader.onLearnClick = { [weak self] in self?.handleLearnClick(.masterVolume) }

        masterValueLabel.alignment = .center
        gainValueLabel.alignment = .center

        panicButton.preferredSize = NSSize(width: 84, height: 24)
        panicButton.idleColor = Theme.danger
        panicButton.textColor = NSColor.white
        panicButton.onClick = { [weak self] in self?.panicAction(nil) }

        let knobColumn = vstack([gainCaption, gainKnob], spacing: 2, alignment: .centerX)
        let stack = vstack([title, spacerLine, knobColumn, masterFader, masterValueLabel, gainValueLabel, panicButton],
                           spacing: 5, alignment: .centerX)
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            stack.topAnchor.constraint(equalTo: panel.topAnchor),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        ])
        return panel
    }

    // MARK: - Knobs do som

    private func makeSoundKnobsRow() -> NSStackView {
        var columns: [NSView] = []
        for param in SoundParam.allCases {
            let knob = KnobView()
            knob.isBipolar = param.isBipolar
            knob.defaultValue = param.defaultValue
            knob.value = param.defaultValue
            knob.translatesAutoresizingMaskIntoConstraints = false
            knob.widthAnchor.constraint(equalToConstant: 34).isActive = true
            knob.heightAnchor.constraint(equalToConstant: 34).isActive = true

            let caption = Theme.label(param.title.uppercased(), size: 9, bold: true, color: Theme.textDim)
            caption.alignment = .center
            let valueLabel = Theme.label(param.displayText(param.defaultValue), size: 9, color: Theme.text)
            valueLabel.alignment = .center
            fixWidth(caption, 64)
            fixWidth(valueLabel, 64)

            knob.onChange = { [weak self] value in self?.soundKnobChanged(param, value) }
            knob.onLearnClick = { [weak self] in self?.handleLearnClick(.sound(param.rawValue)) }

            soundKnobs.append(knob)
            soundValueLabels.append(valueLabel)
            columns.append(vstack([caption, knob, valueLabel], spacing: 3, alignment: .centerX))
        }

        linkAllButton.isToggle = true
        linkAllButton.preferredSize = NSSize(width: 70, height: 26)
        linkAllButton.onColor = Theme.cyan
        linkAllButton.onTextColor = Theme.dark
        columns.append(column("Todas as camadas", linkAllButton))

        pitchPopup.addItems(withTitles: ["−2 oitavas", "−1 oitava", "Normal", "+1 oitava", "+2 oitavas"])
        pitchPopup.selectItem(at: 2)
        pitchPopup.target = self
        pitchPopup.action = #selector(pitchChanged(_:))
        pitchPopup.refusesFirstResponder = true
        fixWidth(pitchPopup, 108)
        columns.append(column("Altura do áudio", pitchPopup))

        testPitchButton.preferredSize = NSSize(width: 124, height: 26)
        testPitchButton.onClick = { [weak self] in self?.runPitchTest() }
        testEQButton.preferredSize = NSSize(width: 124, height: 26)
        testEQButton.onClick = { [weak self] in self?.runEQTest() }
        columns.append(column("Diagnóstico", vstack([testPitchButton, testEQButton], spacing: 4)))

        let row = NSStackView(views: columns)
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 10
        return row
    }

    private func soundKnobChanged(_ param: SoundParam, _ value: Double) {
        setSoundParam(param, value: value, applyToAll: linkAllButton.isOn)
    }

    private func setSoundParam(_ param: SoundParam, value: Double, applyToAll: Bool) {
        let indices: [Int] = applyToAll ? Array(0..<layerCount) : [selected]
        for index in indices {
            state.layers[index].set(param, value)
            pushSoundParams(index)
            strips[index].update(from: state.layers[index])
        }
        refreshSoundKnobs()
    }

    private func refreshSoundKnobs() {
        let layer = state.layers[selected]
        for param in SoundParam.allCases {
            let value = layer.value(param)
            soundKnobs[param.rawValue].value = value
            soundValueLabels[param.rawValue].stringValue = param.displayText(value)
        }
    }

    private func pushSoundParams(_ index: Int) {
        let layer = state.layers[index]
        audio.setEQ(low: Float(layer.eqLow), mid: Float(layer.eqMid), high: Float(layer.eqHigh),
                    cutoff: Float(layer.cutoff), layer: index)
        audio.setCompressor(Float(layer.compressor), layer: index)
        audio.setEnvelope(release: Float(SoundParam.releaseSeconds(layer.release)),
                          sustain: Float(layer.sustain), layer: index)
        audio.setReverb(Float(layer.reverb), layer: index)
        audio.setPitchShift(semitones: layer.pitchShift, layer: index)
    }

    private static let pitchValues = [-24, -12, 0, 12, 24]

    @objc private func pitchChanged(_ sender: NSPopUpButton) {
        let offset = max(0, min(4, sender.indexOfSelectedItem))
        let semitones = MainWindowController.pitchValues[offset]
        let indices: [Int] = linkAllButton.isOn ? Array(0..<layerCount) : [selected]
        for index in indices {
            state.layers[index].pitchShift = semitones
            audio.setPitchShift(semitones: semitones, layer: index)
        }
    }

    // MARK: - Memória dos SoundFonts

    /// Soma do tamanho dos arquivos .sf2 das camadas (cada camada guarda a própria cópia na memória).
    private func soundMemoryBytes() -> UInt64 {
        var total: UInt64 = 0
        for layer in state.layers {
            guard let path = layer.sf2Path,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let size = attributes[.size] as? NSNumber else { continue }
            total += size.uint64Value
        }
        return total
    }

    private func soundSummary() -> String {
        let total = Double(soundMemoryBytes()) / 1_073_741_824
        return total > 0 ? String(format: "SF2 %.1f GB", total) : ""
    }

    private func warnIfMemoryHeavy() {
        let total = soundMemoryBytes()
        let physical = ProcessInfo.processInfo.physicalMemory
        if total > physical / 2 {
            let gb = Double(total) / 1_073_741_824
            let ram = Double(physical) / 1_073_741_824
            setStatus(String(format: "Atenção: os SoundFonts somam %.1f GB e este Mac tem %.0f GB de RAM. Isso causa atraso e falhas. Use menos camadas ou arquivos menores.", gb, ram))
        }
    }

    // MARK: - Configurações (engrenagem) e logo

    @objc func openSettings(_ sender: Any?) {
        showSettings()
    }

    private func showSettings() {
        if settingsController == nil {
            settingsController = SettingsWindowController(audio: audio)
        }
        settingsController?.refreshFromSystem()
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
    }

    /// Plugou ou removeu uma placa de áudio (ou mudou a padrão).
    private func audioDevicesChanged() {
        settingsController?.refreshFromSystem()
        let desired = AudioSettingsStore.load()
        var target = AudioDevices.defaultOutputID()
        if let uid = desired.deviceUID, let found = AudioDevices.deviceID(forUID: uid) { target = found }
        if let current = audio.outputDeviceID, current != target {
            let result = audio.applyOutputSettings(desired)
            setStatus(result.message.isEmpty ? "Placa de áudio alterada." : result.message)
        }
    }

    private func appLogoView() -> NSView? {
        guard let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
              let image = NSImage(contentsOfFile: path) else { return nil }
        let view = NSImageView(image: image)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: 44).isActive = true
        view.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return view
    }

    @objc private func velocityChanged(_ sender: NSStepper) {
        let value = sender.integerValue
        keyboard.fixedVelocity = value
        velocityLabel.stringValue = "\(value)"
    }

    // MARK: - Teste do EQ (diagnóstico)

    private func runEQTest() {
        guard !testRunning else { return }
        let index = selected
        let layer = state.layers[index]
        guard layer.sf2Path != nil else {
            setStatus("Carregue um .sf2 na camada selecionada antes de testar o EQ.")
            return
        }
        guard !layer.muted else {
            setStatus("A camada está em MUTE. Desligue o mute para testar o EQ.")
            return
        }
        guard state.masterVolume > 0.05 else {
            setStatus("O volume master está zerado. Aumente-o para testar o EQ.")
            return
        }
        try? audio.start()
        testRunning = true
        keyboard.releaseAll()
        audio.panic()
        keyboard.clearVisual()
        setStatus("Testando EQ… leva cerca de 20 s. Não toque no teclado.")

        let note = 48
        let runner = EQTestRunner(
            audio: audio,
            layerIndex: index,
            note: note,
            cases: EQTestReport.cases,
            progress: { [weak self] text in self?.setStatus(text) },
            completion: { [weak self] results in
                guard let self = self else { return }
                self.testRunning = false
                self.eqTestRunner = nil
                self.pushSoundParams(index)   // restaura o EQ real da camada
                let report = EQTestReport.make(layerNumber: index + 1,
                                               presetName: layer.presetName,
                                               note: note,
                                               results: results)
                self.setStatus("Teste do EQ concluído.")
                self.showReport(report, title: "Relatório do EQ")
            })
        eqTestRunner = runner
        runner.start()
    }

    // MARK: - Teste de afinação (diagnóstico)

    private func runPitchTest() {
        guard !testRunning else { return }
        let index = selected
        let layer = state.layers[index]
        guard let path = layer.sf2Path else {
            setStatus("Carregue um .sf2 na camada selecionada antes de testar a afinação.")
            return
        }
        guard !layer.muted else {
            setStatus("A camada está em MUTE. Desligue o mute para testar a afinação.")
            return
        }
        guard state.masterVolume > 0.05 else {
            setStatus("O volume master está zerado. Aumente-o para testar a afinação.")
            return
        }
        try? audio.start()
        testRunning = true
        keyboard.releaseAll()
        audio.panic()
        keyboard.clearVisual()
        setStatus("Testando afinação… leva cerca de 1 minuto. Não toque no teclado.")

        let url = URL(fileURLWithPath: path)
        let bank = layer.bank
        let program = layer.program
        workQueue.async { [weak self] in
            let inspection = try? SF2Inspector.inspect(url: url, bank: bank, program: program)
            let normalized = try? SF2Normalizer.prepare(url: url)
            DispatchQueue.main.async {
                guard let self = self else { return }
                var normalizerNote = "Normalizador: este SF2 não precisou de correção (nomes de sample únicos e sem deslocamentos de endereço)."
                if let n = normalized, n.patchedZones > 0 || n.renamedSamples > 0 {
                    normalizerNote = "Normalizador: \(n.patchedZones) zonas com deslocamento de endereço convertidas e \(n.renamedSamples) samples com nome repetido renomeados (cópia em cache: \(n.url.lastPathComponent))."
                }
                var plan: [PitchTestItem] = []
                for note in [24, 36] { plan.append((note: note, velocity: 100)) }
                for note in 48...71 { plan.append((note: note, velocity: 100)) }   // C3 a B4: todas as teclas
                for note in [72, 84, 96] { plan.append((note: note, velocity: 100)) }
                for item in [(36, 40), (60, 40), (60, 127), (72, 40), (72, 127)] { plan.append((note: item.0, velocity: item.1)) }
                let runner = PitchTestRunner(
                    audio: self.audio,
                    layerIndex: index,
                    plan: plan,
                    progress: { [weak self] text in self?.setStatus(text) },
                    completion: { [weak self] results in
                        guard let self = self else { return }
                        self.testRunning = false
                        self.pitchTestRunner = nil
                        let report = PitchTestReport.make(fileName: (path as NSString).lastPathComponent,
                                                          layerNumber: index + 1,
                                                          layer: layer,
                                                          inspection: inspection,
                                                          results: results,
                                                          notes: [normalizerNote])
                        self.setStatus("Teste de afinação concluído.")
                        self.showReport(report)
                    })
                self.pitchTestRunner = runner
                runner.start()
            }
        }
    }

    private func showReport(_ text: String, title: String = "Relatório de afinação") {
        reportText = text
        let frame = NSRect(x: 0, y: 0, width: 860, height: 620)
        let window = NSWindow(contentRect: frame,
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 520, height: 320)

        let container = NSView(frame: frame)
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 48, width: frame.width, height: frame.height - 48)
        scroll.autoresizingMask = [.width, .height]
        if let textView = scroll.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.font = NSFont.userFixedPitchFont(ofSize: 11)
            textView.string = text
        }
        let copyButton = NSButton(title: "Copiar relatório", target: self, action: #selector(copyReport))
        copyButton.frame = NSRect(x: 14, y: 10, width: 160, height: 28)
        copyButton.autoresizingMask = [.maxXMargin, .maxYMargin]

        container.addSubview(scroll)
        container.addSubview(copyButton)
        window.contentView = container
        window.center()
        reportWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func copyReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(reportText, forType: .string)
        setStatus("Relatório copiado. Cole na conversa.")
    }

    // MARK: - Ligações (eventos)

    private func wireEvents() {
        loadButton.onClick = { [weak self] in self?.openSoundFont(nil) }

        presetPopup.target = self
        presetPopup.action = #selector(presetChanged(_:))
        presetPopup.refusesFirstResponder = true

        masterFader.onChange = { [weak self] value in
            guard let self = self else { return }
            self.state.masterVolume = value
            self.audio.setMasterVolume(Float(value))
            self.updateMasterLabels()
        }
        gainKnob.onChange = { [weak self] value in
            guard let self = self else { return }
            self.state.masterGainDB = value * 9
            self.audio.setMasterGain(Float(self.state.masterGainDB))
            self.updateMasterLabels()
        }

        // Teclado virtual → áudio (canal 0 = ignora filtro de canal)
        keyboard.onNoteOn = { [weak self] note, velocity in
            self?.audio.noteOn(channel: 0, note: note, velocity: velocity)
        }
        keyboard.onNoteOff = { [weak self] note in
            self?.audio.noteOff(channel: 0, note: note)
        }

        // MIDI físico/Bluetooth → áudio
        midi.onNoteOn = { [weak self] channel, note, velocity in
            self?.audio.noteOn(channel: channel, note: note, velocity: velocity)
            DispatchQueue.main.async { self?.keyboard.setNote(Int(note), active: true) }
        }
        midi.onNoteOff = { [weak self] channel, note in
            self?.audio.noteOff(channel: channel, note: note)
            DispatchQueue.main.async { self?.keyboard.setNote(Int(note), active: false) }
        }
        midi.onControlChange = { [weak self] channel, controller, value in
            guard let self = self else { return }
            let cc = Int(controller)

            // 1) Modo MIDI Learn: o próximo CC vira o mapeamento do controle armado.
            if self.mapStore.isLearning {
                DispatchQueue.main.async { self.learnReceived(channel: channel, controller: cc) }
                return
            }
            // 2) CC mapeado: move o fader/knob/botão da tela.
            if let target = self.mapStore.target(channel: channel, controller: cc) {
                let normalized = Double(value) / 127.0
                DispatchQueue.main.async { self.applyMapped(target, normalized: normalized) }
                return
            }
            // 3) Qualquer outro CC (ex.: pedal sustain) vai para os sons.
            if controller == 0 || controller == 32 || controller == 7 || controller == 10 { return }
            self.audio.controlChange(channel: channel, controller: controller, value: value)
        }
        midi.onPitchBend = { [weak self] channel, value in
            self?.audio.pitchBend(channel: channel, value: value)
        }
        midi.onDevicesChanged = { [weak self] names in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if names.isEmpty {
                    self.midiLabel.stringValue = "MIDI: nenhum controlador detectado (USB ou Bluetooth)"
                } else {
                    self.midiLabel.stringValue = "MIDI: " + names.joined(separator: ", ")
                }
            }
        }
    }

    private func startServices() {
        // aplica a placa, a taxa, os bits e o buffer salvos nas Configurações
        let applied = audio.applyOutputSettings(AudioSettingsStore.load())
        if !applied.message.isEmpty { setStatus(applied.message) }
        do {
            try audio.start()
        } catch {
            showError("Falha ao iniciar o áudio", detail: error.localizedDescription)
        }
        midi.start()
        AudioDevices.observeChanges { [weak self] in self?.audioDevicesChanged() }
        monitor.extraText = { [weak self] in self?.soundSummary() ?? "" }
        monitor.onUpdate = { [weak self] text, tip in
            self?.perfLabel.stringValue = text
            self?.perfLabel.toolTip = tip
        }
        monitor.start()

        updateMemoryButtons()
        if let last = PerformanceStore.load(key: "session.last") {
            applyState(last)
            setStatus("Última sessão restaurada.")
        } else {
            applyState(PerformanceState.empty(layerCount: layerCount))
        }
    }

    // MARK: - MIDI Learn

    private func learnState(for target: MapTarget) -> LearnState {
        guard learnMode else { return .off }
        if armedTarget == target { return .armed }
        return mapStore.binding(for: target) != nil ? .mapped : .available
    }

    private func refreshLearnVisuals() {
        for strip in strips {
            strip.applyLearnStates { target in self.learnState(for: target) }
        }
        masterFader.learnState = learnState(for: .masterVolume)
        gainKnob.learnState = learnState(for: .masterGain)
        for (offset, knob) in soundKnobs.enumerated() {
            knob.learnState = learnState(for: .sound(offset))
        }
    }

    private func setLearnMode(_ on: Bool) {
        learnMode = on
        mapStore.isLearning = on
        armedTarget = nil
        refreshLearnVisuals()
        if on {
            setStatus("MIDI Learn ligado: clique num controle da tela e mexa no fader/knob do seu teclado.")
        } else {
            setStatus("MIDI Learn desligado.")
        }
    }

    private func handleLearnClick(_ target: MapTarget) {
        guard learnMode else { return }
        armedTarget = target
        refreshLearnVisuals()
        setStatus("Agora mexa no controle do teclado para mapear: \(target.title)")
    }

    private func learnReceived(channel: Int, controller: Int) {
        guard learnMode, let target = armedTarget else { return }
        mapStore.assign(target, channel: channel, controller: controller)
        armedTarget = nil
        refreshLearnVisuals()
        setStatus("Mapeado: \(target.title) ← CC \(controller) (canal \(channel)). Clique em outro controle para continuar.")
    }

    private func confirmClearMappings() {
        guard let window = window else { return }
        let alert = NSAlert()
        alert.messageText = "Apagar todos os mapeamentos MIDI?"
        alert.informativeText = "Os faders e knobs voltam a funcionar só com o mouse até você mapear de novo."
        alert.addButton(withTitle: "Apagar")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.mapStore.removeAll()
            self?.armedTarget = nil
            self?.refreshLearnVisuals()
            self?.setStatus("Mapeamentos MIDI apagados.")
        }
    }

    private func risingEdge(_ target: MapTarget, _ value: Double) -> Bool {
        let previous = lastMapped[target.key] ?? 0
        lastMapped[target.key] = value
        return previous < 0.5 && value >= 0.5
    }

    private func applyMapped(_ target: MapTarget, normalized v: Double) {
        switch target {
        case .volume(let i):
            guard i >= 0, i < layerCount else { return }
            state.layers[i].volume = v
            audio.setVolume(Float(v), layer: i)
            strips[i].update(from: state.layers[i])
        case .pan(let i):
            guard i >= 0, i < layerCount else { return }
            state.layers[i].pan = v * 2 - 1
            audio.setPan(Float(v * 2 - 1), layer: i)
            strips[i].update(from: state.layers[i])
        case .reverb(let i):
            guard i >= 0, i < layerCount else { return }
            state.layers[i].reverb = v
            audio.setReverb(Float(v), layer: i)
            strips[i].update(from: state.layers[i])
        case .mute(let i):
            guard i >= 0, i < layerCount else { return }
            if risingEdge(target, v) {
                let on = !state.layers[i].muted
                state.layers[i].muted = on
                audio.setMute(on, layer: i)
                strips[i].update(from: state.layers[i])
            }
        case .solo(let i):
            guard i >= 0, i < layerCount else { return }
            if risingEdge(target, v) {
                let on = !state.layers[i].soloed
                state.layers[i].soloed = on
                audio.setSolo(on, layer: i)
                strips[i].update(from: state.layers[i])
            }
        case .masterVolume:
            state.masterVolume = v
            masterFader.value = v
            audio.setMasterVolume(Float(v))
            updateMasterLabels()
        case .masterGain:
            state.masterGainDB = v * 9
            gainKnob.value = v
            audio.setMasterGain(Float(state.masterGainDB))
            updateMasterLabels()
        case .sound(let raw):
            guard let param = SoundParam(rawValue: raw) else { return }
            setSoundParam(param, value: v, applyToAll: linkAllButton.isOn)
        }
    }

    // MARK: - Bluetooth MIDI

    private func showBluetoothMIDI() {
        // No Mac, o pareamento de teclados Bluetooth MIDI é feito no app do sistema
        // "Configuração de Áudio e MIDI" (Audio MIDI Setup).
        let candidates = ["/System/Applications/Utilities/Audio MIDI Setup.app",
                          "/Applications/Utilities/Audio MIDI Setup.app"]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            setStatus("Na janela que abriu: menu Janela > Mostrar Estúdio MIDI, depois o ícone Bluetooth e Conectar.")
            return
        }
        setStatus("Abra o app Configuração de Áudio e MIDI (em Utilitários) para parear o teclado Bluetooth.")
    }

    // MARK: - Aplicar estado completo (memórias / sessão)

    private func applyState(_ newState: PerformanceState) {
        var fresh = newState
        while fresh.layers.count < layerCount { fresh.layers.append(LayerState()) }
        if fresh.layers.count > layerCount { fresh.layers = Array(fresh.layers.prefix(layerCount)) }
        state = fresh

        for index in 0..<layerCount {
            pushLayerToEngine(index)
            strips[index].update(from: state.layers[index])
            loadSoundIfNeeded(index)
        }
        masterFader.value = state.masterVolume
        gainKnob.value = state.masterGainDB / 9
        audio.setMasterVolume(Float(state.masterVolume))
        audio.setMasterGain(Float(state.masterGainDB))
        updateMasterLabels()
        refreshDetail()
    }

    private func pushLayerToEngine(_ index: Int) {
        let layer = state.layers[index]
        audio.configure(layer: index, low: layer.lowNote, high: layer.highNote,
                        channel: layer.channel, transpose: layer.transpose)
        audio.setVolume(Float(layer.volume), layer: index)
        audio.setPan(Float(layer.pan), layer: index)
        audio.setMute(layer.muted, layer: index)
        audio.setSolo(layer.soloed, layer: index)
        audio.setReverbType(layer.reverbType ?? 4, layer: index)
        pushSoundParams(index)
    }

    // MARK: - Memórias 1–4

    private func updateMemoryButtons() {
        for (offset, button) in memoryButtons.enumerated() {
            button.isOn = (offset + 1 == currentMemory)
        }
    }

    private func recallMemory(_ number: Int) {
        currentMemory = number
        updateMemoryButtons()
        if let saved = PerformanceStore.load(key: "memory.\(number)") {
            keyboard.releaseAll()
            audio.panic()
            keyboard.clearVisual()
            applyState(saved)
            setStatus("Memória \(number) carregada.")
        } else {
            setStatus("Memória \(number) está vazia. Monte o som e clique em Salvar.")
        }
    }

    private func saveMemory() {
        PerformanceStore.save(state, key: "memory.\(currentMemory)")
        setStatus("Performance salva na memória \(currentMemory).")
    }

    // MARK: - Pad em 4 registros (grave / médio-grave / médio / agudo)

    private func applyFourRegisters() {
        let source = state.layers[selected]
        guard source.sf2Path != nil else {
            setStatus("Carregue um .sf2 na camada selecionada e depois clique em Pad 4 registros.")
            return
        }
        let names = ["GRAVE", "MÉDIO-GRAVE", "MÉDIO", "AGUDO"]
        let shifts = [-12, 0, 12, 24]
        let volumes = [0.60, 0.80, 0.70, 0.50]

        for i in 0..<4 {
            var layer = source
            layer.title = names[i]
            layer.transpose = 0
            layer.pitchShift = shifts[i]
            layer.volume = volumes[i]
            layer.pan = 0
            layer.lowNote = 0
            layer.highNote = 127
            layer.muted = false
            layer.soloed = false
            state.layers[i] = layer
            pushLayerToEngine(i)
            strips[i].update(from: layer)
            loadSoundIfNeeded(i)
        }
        refreshDetail()
        setStatus("Pad em 4 registros nas camadas 1–4. Use MIDI LEARN para mapear os 4 faders.")
    }

    // MARK: - Seleção de camada e painel de detalhes

    private func selectLayer(_ index: Int) {
        guard index != selected, index >= 0, index < layerCount else { return }
        selected = index
        for (offset, strip) in strips.enumerated() {
            strip.isSelected = (offset == index)
        }
        refreshDetail()
    }

    private func refreshDetail() {
        let layer = state.layers[selected]
        detailTitle.stringValue = "CAMADA \(selected + 1)"
        if let path = layer.sf2Path {
            fileLabel.stringValue = (path as NSString).lastPathComponent
            fileLabel.toolTip = path
        } else {
            fileLabel.stringValue = "nenhum arquivo"
            fileLabel.toolTip = nil
        }
        rebuildPresetPopup()

        lowStepper.integerValue = layer.lowNote
        lowLabel.stringValue = Theme.noteName(layer.lowNote)
        highStepper.integerValue = layer.highNote
        highLabel.stringValue = Theme.noteName(layer.highNote)
        channelPopup.selectItem(at: max(0, min(16, layer.channel)))
        transposeStepper.integerValue = layer.transpose
        transposeLabel.stringValue = transposeText(layer.transpose)
        reverbTypePopup.selectItem(at: max(0, min(6, layer.reverbType ?? 4)))
        let pitchOffset = MainWindowController.pitchValues.firstIndex(of: layer.pitchShift) ?? 2
        pitchPopup.selectItem(at: pitchOffset)
        refreshSoundKnobs()
    }

    private func transposeText(_ value: Int) -> String {
        return value == 0 ? "0 st" : String(format: "%+d st", value)
    }

    private func rebuildPresetPopup() {
        presetPopup.removeAllItems()
        let layer = state.layers[selected]
        guard layer.sf2Path != nil, let file = parsedFiles[selected] else {
            presetPopup.addItem(withTitle: layer.sf2Path == nil ? "(carregue um arquivo .sf2)" : "(lendo arquivo…)")
            presetPopup.isEnabled = false
            return
        }
        var seen = Set<String>()
        var selectedIndex = 0
        for (offset, preset) in file.presets.enumerated() {
            var title = String(format: "[%03d:%03d]  %@", preset.bank, preset.program, preset.name)
            if seen.contains(title) { title += " (\(offset))" }   // addItem remove títulos repetidos
            seen.insert(title)
            presetPopup.addItem(withTitle: title)
            if preset.bank == layer.bank && preset.program == layer.program { selectedIndex = offset }
        }
        presetPopup.selectItem(at: selectedIndex)
        presetPopup.isEnabled = true
    }

    // MARK: - Ações do painel de detalhes

    @objc private func presetChanged(_ sender: NSPopUpButton) {
        guard let file = parsedFiles[selected] else { return }
        let offset = sender.indexOfSelectedItem
        guard offset >= 0, offset < file.presets.count else { return }
        let preset = file.presets[offset]
        state.layers[selected].bank = preset.bank
        state.layers[selected].program = preset.program
        state.layers[selected].presetName = preset.name
        strips[selected].update(from: state.layers[selected])
        loadSoundIfNeeded(selected)
    }

    @objc private func lowChanged(_ sender: NSStepper) {
        var value = sender.integerValue
        let high = state.layers[selected].highNote
        if value > high { value = high; sender.integerValue = value }
        state.layers[selected].lowNote = value
        lowLabel.stringValue = Theme.noteName(value)
        pushLayerToEngine(selected)
    }

    @objc private func highChanged(_ sender: NSStepper) {
        var value = sender.integerValue
        let low = state.layers[selected].lowNote
        if value < low { value = low; sender.integerValue = value }
        state.layers[selected].highNote = value
        highLabel.stringValue = Theme.noteName(value)
        pushLayerToEngine(selected)
    }

    @objc private func channelChanged(_ sender: NSPopUpButton) {
        state.layers[selected].channel = sender.indexOfSelectedItem
        pushLayerToEngine(selected)
    }

    @objc private func transposeChanged(_ sender: NSStepper) {
        let value = sender.integerValue
        state.layers[selected].transpose = value
        transposeLabel.stringValue = transposeText(value)
        pushLayerToEngine(selected)
    }

    @objc private func reverbTypeChanged(_ sender: NSPopUpButton) {
        let type = sender.indexOfSelectedItem
        state.layers[selected].reverbType = type
        audio.setReverbType(type, layer: selected)
    }

    // MARK: - Ações do mixer

    private func layerVolumeChanged(_ index: Int, _ value: Double) {
        state.layers[index].volume = value
        audio.setVolume(Float(value), layer: index)
    }

    private func layerPanChanged(_ index: Int, _ value: Double) {
        state.layers[index].pan = value
        audio.setPan(Float(value), layer: index)
    }

    private func layerReverbChanged(_ index: Int, _ value: Double) {
        state.layers[index].reverb = value
        audio.setReverb(Float(value), layer: index)
        if index == selected { refreshSoundKnobs() }
    }

    private func layerMuteChanged(_ index: Int, _ on: Bool) {
        state.layers[index].muted = on
        audio.setMute(on, layer: index)
    }

    private func layerSoloChanged(_ index: Int, _ on: Bool) {
        state.layers[index].soloed = on
        audio.setSolo(on, layer: index)
    }

    private func updateMasterLabels() {
        masterValueLabel.stringValue = "\(Int((state.masterVolume * 100).rounded()))%"
        gainValueLabel.stringValue = String(format: "+%.1f dB", state.masterGainDB)
    }

    @objc func panicAction(_ sender: Any?) {
        keyboard.releaseAll()
        audio.panic()
        keyboard.clearVisual()
        setStatus("Panic: todas as notas foram silenciadas.")
    }

    private func shiftOctave(by delta: Int) {
        let newFirst = keyboard.firstNote + delta
        guard newFirst >= 0, newFirst + keyboard.noteCount - 1 <= 127 else { return }
        keyboard.firstNote = newFirst
        updateOctaveLabel()
    }

    private func updateOctaveLabel() {
        let first = keyboard.firstNote / 12 - 1
        let last = (keyboard.firstNote + keyboard.noteCount - 1) / 12 - 1
        octaveLabel.stringValue = "C\(first) – C\(last)"
    }

    // MARK: - Carregar SoundFont na camada selecionada

    @objc func openSoundFont(_ sender: Any?) {
        guard let window = window else { return }
        let layerIndex = selected
        let panel = NSOpenPanel()
        panel.title = "Escolher SoundFont para a camada \(layerIndex + 1)"
        panel.message = "Selecione um arquivo SoundFont (.sf2)"
        panel.prompt = "Abrir"
        panel.allowedFileTypes = ["sf2", "SF2"]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.assignSoundFont(url, toLayer: layerIndex)
        }
    }

    /// Usado pelo Finder ("Abrir com...") e pelo menu: carrega na camada selecionada.
    func loadSoundFont(at url: URL) {
        assignSoundFont(url, toLayer: selected)
    }

    private func assignSoundFont(_ url: URL, toLayer index: Int) {
        setStatus("Lendo \(url.lastPathComponent)…")
        workQueue.async { [weak self] in
            do {
                let file = try SF2Parser.parse(url: url)
                DispatchQueue.main.async {
                    self?.didParse(file, url: url, layer: index)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.setStatus("Erro ao ler o arquivo.")
                    self?.showError("Não foi possível abrir o SoundFont", detail: error.localizedDescription)
                }
            }
        }
    }

    private func didParse(_ file: SF2File, url: URL, layer index: Int) {
        parsedFiles[index] = file
        let preset = file.presets.first(where: { $0.bank == 0 && $0.program == 0 }) ?? file.presets[0]
        state.layers[index].sf2Path = url.path
        state.layers[index].bank = preset.bank
        state.layers[index].program = preset.program
        state.layers[index].presetName = preset.name
        loadedKeys[index] = ""   // força o carregamento
        strips[index].update(from: state.layers[index])
        if index == selected { refreshDetail() }
        loadSoundIfNeeded(index)
    }

    private func loadSoundIfNeeded(_ index: Int) {
        let layer = state.layers[index]
        guard let path = layer.sf2Path else {
            loadedKeys[index] = ""
            audio.clearSound(layer: index)
            return
        }
        let key = "\(path)|\(layer.bank)|\(layer.program)"
        if loadedKeys[index] == key { return }
        loadedKeys[index] = key
        loadTokens[index] += 1
        let token = loadTokens[index]
        let url = URL(fileURLWithPath: path)
        let bank = layer.bank
        let program = layer.program
        let presetName = layer.presetName

        setStatus("Carregando camada \(index + 1)…")
        workQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let file = try SF2Parser.parse(url: url)
                try self.audio.start()
                let prepared = (try? SF2Normalizer.prepare(url: url))
                    ?? SF2Normalizer.Result(url: url, patchedZones: 0, createdSamples: 0, usedCache: false)
                try self.audio.loadInstrument(layer: index, url: prepared.url, bank: bank, program: program)
                DispatchQueue.main.async {
                    guard token == self.loadTokens[index] else { return }
                    self.parsedFiles[index] = file
                    if index == self.selected { self.refreshDetail() }
                    let fixed = prepared.patchedZones > 0 || prepared.renamedSamples > 0
                    let fixNote = fixed ? " (SF2 corrigido: \(prepared.patchedZones) zonas, \(prepared.renamedSamples) nomes de sample)" : ""
                    self.setStatus("Camada \(index + 1) pronta: \(presetName)\(fixNote)")
                    self.warnIfMemoryHeavy()
                }
            } catch {
                DispatchQueue.main.async {
                    guard token == self.loadTokens[index] else { return }
                    self.loadedKeys[index] = ""
                    if FileManager.default.fileExists(atPath: path) {
                        self.setStatus("Erro ao carregar a camada \(index + 1).")
                        self.showError("Não foi possível carregar a camada \(index + 1)",
                                       detail: error.localizedDescription)
                    } else {
                        self.setStatus("Arquivo não encontrado na camada \(index + 1): \((path as NSString).lastPathComponent)")
                    }
                }
            }
        }
    }

    // MARK: - Auxiliares

    private func setStatus(_ text: String) {
        statusLabel.stringValue = text
    }

    private func showError(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        if let window = window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }
}
