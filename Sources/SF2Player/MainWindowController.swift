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
    private var strips: [ChannelStripView] = []                 // colunas antigas (não aparecem mais)
    private var stageView: StageMainView?
    private var stageColumns: [StageColumnView] = []
    private var layerUIs: [LayerStripUI] {
        return stageColumns.isEmpty ? strips.map { $0 as LayerStripUI } : stageColumns.map { $0 as LayerStripUI }
    }
    private var detailPanelView: PanelView?
    private var masterPanelView: PanelView?
    private var legacyRoot: NSView?
    private var editorController: TimbreEditorWindowController?
    private var globalWindow: NSWindow?
    private var stageLearnButton: SLButton?
    private var meterTimer: Timer?
    private var currentSet = SetFile.new()
    private var globalSemitones = 0
    private var globalOctaves = 0
    private var menuHolder: [MenuAction] = []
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
    private let pedalConfig = PedalConfig()
    private var pedalDown = false
    private var pedalLearning = false
    private var lastMidiMessage = "—"
    private let pedalLabel = Theme.label("Pedal ○ solto", size: 11, color: Theme.textDim)
    private let pedalButton = ToggleButton(title: "Pedal…")
    private var pedalController: PedalWindowController?
    private let testLayersButton = ToggleButton(title: "Testar camadas")
    private var layerTestRunner: LayerTestRunner?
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 760),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Céu na Terra"
        window.minSize = NSSize(width: 1120, height: 660)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = StageBackgroundView()
        window.center()
        super.init(window: window)
        window.delegate = self

        buildUI()
        buildStageUI()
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
        meterTimer?.invalidate()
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
        pedalButton.preferredSize = NSSize(width: 70, height: 26)
        pedalButton.onClick = { [weak self] in self?.showPedalWindow() }
        let midiRow = hstack([learnButton, clearMapButton, bluetoothButton, pedalButton], spacing: 6)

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
        layerUIs[0].isSelected = true

        let masterPanel = makeMasterPanel()
        masterPanelView = masterPanel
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
        detailPanelView = detail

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
        let bottomRow = hstack([velocityGroup, octaveDownButton, octaveLabel, octaveUpButton, midiLabel, pedalLabel, statusLabel, perfLabel], spacing: 10)

        // ---------- Montagem ----------
        let rows: [NSView] = [topBar, stripsRow, detail, keyboard, bottomRow]
        let root = NSStackView(views: rows)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        legacyRoot = root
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
        testLayersButton.onClick = { [weak self] in self?.runLayerTest() }
        for button in [testPitchButton, testEQButton, testLayersButton] {
            button.preferredSize = NSSize(width: 124, height: 22)
        }
        columns.append(column("Diagnóstico", vstack([testPitchButton, testEQButton, testLayersButton], spacing: 3)))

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
            layerUIs[index].update(from: state.layers[index])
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

    // MARK: - Pedal de sustain

    private func showPedalWindow() {
        if pedalController == nil {
            let controller = PedalWindowController(config: pedalConfig)
            controller.onLearn = { [weak self] in self?.beginPedalLearning() }
            controller.onInvertChanged = { [weak self] in self?.refreshPedalWindow() }
            pedalController = controller
        }
        refreshPedalWindow()
        pedalController?.showWindow(nil)
        pedalController?.window?.makeKeyAndOrderFront(nil)
    }

    private func beginPedalLearning() {
        pedalLearning = true
        refreshPedalWindow()
        setStatus("Pise o pedal agora para o app aprender qual controle ele envia.")
    }

    private func pedalLearned(controller: Int) {
        guard pedalLearning else { return }
        pedalLearning = false
        pedalConfig.controller = controller
        refreshPedalWindow()
        setStatus("Pedal aprendido: CC \(controller). Pise e solte para conferir.")
    }

    private func pedalStateChanged(_ down: Bool) {
        pedalDown = down
        pedalLabel.stringValue = down ? "Pedal ● pisado" : "Pedal ○ solto"
        pedalLabel.textColor = down ? Theme.cyan : Theme.textDim
        refreshPedalWindow()
    }

    private func refreshPedalWindow() {
        pedalController?.update(down: pedalDown, learning: pedalLearning, lastMessage: lastMidiMessage)
    }

    // MARK: - Teste das camadas (diagnóstico)

    private func runLayerTest() {
        guard !testRunning else { return }
        guard state.masterVolume > 0.05 else {
            setStatus("O volume master está zerado. Aumente-o para testar as camadas.")
            return
        }
        var loaded: [(index: Int, name: String)] = []
        for (index, layer) in state.layers.enumerated() where audio.hasSound(layer: index) {
            loaded.append((index: index, name: layer.presetName))
        }
        guard !loaded.isEmpty else {
            setStatus("Nenhuma camada tem som carregado ainda. Espere aparecer \"pronta\" na barra de baixo.")
            return
        }
        try? audio.start()
        testRunning = true
        keyboard.releaseAll()
        audio.panic()
        keyboard.clearVisual()
        setStatus("Testando as camadas… leva cerca de \(loaded.count * 6 + 4) s. Não toque no teclado.")

        let layerStates = state.layers
        let runner = LayerTestRunner(
            audio: audio,
            layers: loaded,
            progress: { [weak self] text in self?.setStatus(text) },
            completion: { [weak self] results, chord in
                guard let self = self else { return }
                self.testRunning = false
                self.layerTestRunner = nil
                let report = LayerTestReport.make(results: results, chord: chord, states: layerStates)
                self.setStatus("Teste das camadas concluído.")
                self.showReport(report, title: "Relatório das camadas")
            })
        layerTestRunner = runner
        runner.start()
    }


    // MARK: - Tela principal estilo StageLab

    /// Remove as restrições de layout que ligavam uma peça ao layout antigo (antes de mudá-la de lugar).
    private func detachFromLegacyLayout(_ view: NSView) {
        var ancestor = view.superview
        while let current = ancestor {
            for constraint in current.constraints where constraint.firstItem === view || constraint.secondItem === view {
                constraint.isActive = false
            }
            ancestor = current.superview
        }
    }

    private func buildStageUI() {
        guard let content = window?.contentView else { return }

        // peças do layout antigo que continuam em uso: reaproveitadas em outros lugares
        for view in [keyboard, statusLabel, midiLabel, pedalLabel, perfLabel] as [NSView] { detachFromLegacyLayout(view) }
        if let panel = detailPanelView { detachFromLegacyLayout(panel) }
        if let panel = masterPanelView { detachFromLegacyLayout(panel) }
        legacyRoot?.removeFromSuperview()

        let stage = StageMainView(layerCount: layerCount)
        stage.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stage)
        NSLayoutConstraint.activate([
            stage.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stage.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stage.topAnchor.constraint(equalTo: content.topAnchor),
            stage.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])
        stageView = stage
        stageColumns = stage.columns

        for column in stage.columns {
            column.onSelect = { [weak self] index in self?.selectLayer(index) }
            column.onMacro = { [weak self] index, value in self?.macroChanged(index, value) }
            column.onPower = { [weak self] index, on in self?.powerChanged(index, on) }
            column.onVolume = { [weak self] index, value in
                self?.layerVolumeChanged(index, value)
                self?.editorController?.refresh()
            }
            column.onOpenEditor = { [weak self] index in self?.openEditor(layer: index) }
            column.onLearn = { [weak self] target in self?.handleLearnClick(target) }
        }
        stage.columns[0].isSelected = true

        stage.gearButton.onClick = { [weak self] in self?.showGearMenu() }
        stage.gearButton.toolTip = "Configurações"
        stage.onTranspose = { [weak self] delta in self?.changeTranspose(by: delta) }
        stage.onOctave = { [weak self] delta in self?.changeOctave(by: delta) }
        stage.saveButton.onClick = { [weak self] in self?.saveSetAs() }
        stage.overwriteButton.onClick = { [weak self] in self?.overwriteSet() }
        stage.setMinus.onClick = { [weak self] in self?.stepSet(-1) }
        stage.setPlus.onClick = { [weak self] in self?.stepSet(1) }
        stage.onScene = { [weak self] index in self?.selectScene(index) }
        stage.setBar.onKeyClick = { [weak self] in self?.chooseSetKey() }

        // teclado virtual numa gaveta (escondida por padrão)
        keyboard.removeFromSuperview()
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        stage.keyboardHost.addSubview(keyboard)
        NSLayoutConstraint.activate([
            keyboard.leadingAnchor.constraint(equalTo: stage.keyboardHost.leadingAnchor),
            keyboard.trailingAnchor.constraint(equalTo: stage.keyboardHost.trailingAnchor),
            keyboard.topAnchor.constraint(equalTo: stage.keyboardHost.topAnchor, constant: 3)
        ])

        // rodapé: botões pequenos + avisos
        let keyboardToggle = SLButton(title: "Teclado", size: NSSize(width: 74, height: 24))
        keyboardToggle.isToggle = true
        keyboardToggle.onToggle = { [weak self] on in
            self?.stageView?.keyboardHost.isHidden = !on
            if on { self?.focusKeyboard() }
        }
        let learnToggle = SLButton(title: "MIDI Learn", size: NSSize(width: 84, height: 24))
        learnToggle.isToggle = true
        learnToggle.onColor = Stage.amber
        learnToggle.onToggle = { [weak self] on in self?.setLearnMode(on) }
        stageLearnButton = learnToggle
        let panicStage = SLButton(title: "Panic", size: NSSize(width: 60, height: 24))
        panicStage.textColor = Theme.rgb(0xFF8A8A)
        panicStage.onClick = { [weak self] in self?.panicAction(nil) }
        for button in [keyboardToggle, learnToggle, panicStage] {
            button.fontSize = 10
            button.cornerRadius = 6
            stage.footerStack.addArrangedSubview(button)
        }
        for label in [statusLabel, midiLabel, pedalLabel, perfLabel] {
            label.textColor = Stage.dim
            stage.footerStack.addArrangedSubview(label)
        }
        stage.setTranspose(0, octave: 0)
    }

    private func startMeterTimer() {
        let timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            for (index, column) in self.stageColumns.enumerated() {
                column.setMeter(self.audio.layerPeak(index))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    /// Knob da tela principal: controla o parâmetro escolhido para a camada.
    private func macroChanged(_ index: Int, _ value: Double) {
        guard index >= 0, index < layerCount else { return }
        let param = state.layers[index].macroParam(forLayer: index)
        state.layers[index].set(param, value)
        pushSoundParams(index)
        layerUIs[index].update(from: state.layers[index])
        if index == selected { refreshSoundKnobs() }
        editorController?.refresh()
    }

    /// Botão de energia: ligado = camada soando (o contrário de "muda").
    private func powerChanged(_ index: Int, _ on: Bool) {
        layerMuteChanged(index, !on)
        layerUIs[index].update(from: state.layers[index])
    }

    /// Empurra para o motor o que o editor de timbre controla (EQ de 8 bandas, envelope, compressor e efeitos).
    private func pushExtras(_ index: Int) {
        let layer = state.layers[index]
        audio.setEQBands(layer.eqBandList, layer: index)
        audio.setEnvelopeShape(attack: Float(FXMap.attackSeconds(layer.fx("attack"))),
                               decay: Float(FXMap.decaySeconds(layer.fx("decay"))), layer: index)
        audio.setCompressorEditor(on: layer.fx("comp.on") > 0.5,
                                  threshold: Float(FXMap.compThreshold(layer.fx("comp.threshold"))),
                                  headroom: Float(FXMap.compHeadroom(layer.fx("comp.headroom"))),
                                  attack: Float(FXMap.compAttack(layer.fx("comp.attack"))),
                                  release: Float(FXMap.compRelease(layer.fx("comp.release"))),
                                  gain: Float(FXMap.compGain(layer.fx("comp.gain"))),
                                  layer: index)
        audio.setDelay(on: layer.fx("delay.on") > 0.5,
                       time: Float(FXMap.delayTime(layer.fx("delay.time"))),
                       feedback: Float(FXMap.delayFeedback(layer.fx("delay.feedback"))),
                       mix: Float(layer.fx("delay.mix") * 100), layer: index)
        audio.setDrive(on: layer.fx("drive.on") > 0.5,
                       preGain: Float(FXMap.driveGain(layer.fx("drive.amount"))),
                       mix: Float(layer.fx("drive.mix") * 100), layer: index)
        audio.setTremolo(on: layer.fx("trem.on") > 0.5,
                         rate: Float(FXMap.lfoRate(layer.fx("trem.rate"))),
                         depth: Float(layer.fx("trem.depth")), layer: index)
        audio.setAutoPan(on: layer.fx("pan.on") > 0.5,
                         rate: Float(FXMap.lfoRate(layer.fx("pan.rate"))),
                         depth: Float(layer.fx("pan.depth")), layer: index)
    }

    // MARK: - Editor de timbre

    private func openEditor(layer index: Int) {
        selectLayer(index)
        if let editor = editorController {
            editor.show(layer: index)
        } else {
            editorController = TimbreEditorWindowController(host: self, layerIndex: index)
        }
        editorController?.showWindow(nil)
        editorController?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Transpose e oitava (tela principal)

    private func changeTranspose(by delta: Int) {
        globalSemitones = max(-12, min(12, globalSemitones + delta))
        applyGlobalTranspose()
    }

    private func changeOctave(by delta: Int) {
        globalOctaves = max(-3, min(3, globalOctaves + delta))
        applyGlobalTranspose()
    }

    private func resetTranspose() {
        globalSemitones = 0
        globalOctaves = 0
        applyGlobalTranspose()
    }

    private func applyGlobalTranspose() {
        keyboard.releaseAll()
        keyboard.clearVisual()
        audio.setGlobalTranspose(globalSemitones + 12 * globalOctaves)
        stageView?.setTranspose(globalSemitones, octave: globalOctaves)
        state.globalTranspose = globalSemitones
        state.globalOctave = globalOctaves
    }

    // MARK: - Sets

    private func updateStageSetInfo() {
        stageView?.setSetInfo(name: currentSet.name, key: currentSet.key)
        stageView?.setActiveScene(currentSet.active)
    }

    private func promptText(title: String, message: String, initial: String, button: String,
                            completion: @escaping (String) -> Void) {
        guard let window = window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "Cancelar")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { completion(text) }
        }
    }

    private func writeCurrentSet(message: String) {
        while currentSet.variations.count < 4 { currentSet.variations.append(nil) }
        currentSet.active = max(0, min(3, currentSet.active))
        currentSet.variations[currentSet.active] = state
        do {
            try SetStore.save(currentSet)
            UserDefaults.standard.set(currentSet.name, forKey: "set.last")
            setStatus(message)
        } catch {
            showError("Não foi possível salvar o set", detail: error.localizedDescription)
        }
        updateStageSetInfo()
    }

    private func saveSetAs() {
        promptText(title: "Salvar set", message: "Dê um nome para este set (ex.: Set Igreja).",
                   initial: currentSet.name, button: "Salvar") { [weak self] name in
            guard let self = self else { return }
            self.currentSet.name = name
            self.writeCurrentSet(message: "Set “\(name)” salvo.")
        }
    }

    private func overwriteSet() {
        if SetStore.exists(currentSet.name) {
            writeCurrentSet(message: "Set “\(currentSet.name)” sobrescrito (variação \(currentSet.active + 1)).")
        } else {
            saveSetAs()
        }
    }

    private func openSet(named name: String) {
        guard let loaded = SetStore.load(name) else {
            setStatus("Não foi possível abrir o set “\(name)”.")
            return
        }
        currentSet = loaded
        UserDefaults.standard.set(name, forKey: "set.last")
        let slot = loaded.variations.indices.contains(loaded.active) ? loaded.variations[loaded.active] : nil
        if let target = slot ?? loaded.variations.compactMap({ $0 }).first {
            keyboard.releaseAll()
            audio.panic()
            keyboard.clearVisual()
            applyState(target)
        }
        updateStageSetInfo()
        setStatus("Set “\(name)” aberto.")
    }

    private func stepSet(_ delta: Int) {
        let names = SetStore.names()
        guard !names.isEmpty else {
            setStatus("Nenhum set salvo ainda. Use Salvar para criar o primeiro.")
            return
        }
        let current = names.firstIndex(of: currentSet.name) ?? (delta > 0 ? -1 : names.count)
        let next = ((current + delta) % names.count + names.count) % names.count
        openSet(named: names[next])
    }

    private func newSet() {
        currentSet = SetFile.new()
        updateStageSetInfo()
        setStatus("Novo set. O som atual foi mantido; use Salvar para guardar.")
    }

    private func deleteCurrentSet() {
        guard let window = window, SetStore.exists(currentSet.name) else {
            setStatus("O set atual ainda não foi salvo.")
            return
        }
        let alert = NSAlert()
        alert.messageText = "Apagar o set “\(currentSet.name)”?"
        alert.informativeText = "Isso remove o arquivo do set e as 4 variações dele. Não dá para desfazer."
        alert.addButton(withTitle: "Apagar")
        alert.addButton(withTitle: "Cancelar")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self = self else { return }
            SetStore.delete(self.currentSet.name)
            self.currentSet = SetFile.new()
            self.updateStageSetInfo()
            self.setStatus("Set apagado.")
        }
    }

    private func selectScene(_ index: Int) {
        guard index >= 0, index < 4 else { return }
        while currentSet.variations.count < 4 { currentSet.variations.append(nil) }
        // guarda o que está na tela na variação que estava ativa (só em memória; Sobrescrever grava no arquivo)
        currentSet.variations[currentSet.active] = state
        currentSet.active = index
        if let target = currentSet.variations[index] {
            keyboard.releaseAll()
            audio.panic()
            keyboard.clearVisual()
            applyState(target)
            setStatus("Variação \(index + 1) carregada.")
        } else {
            setStatus("Variação \(index + 1) vazia: monte o som e use Sobrescrever para guardá-lo aqui.")
        }
        stageView?.setActiveScene(index)
    }

    private func chooseSetKey() {
        guard let stage = stageView else { return }
        let menu = NSMenu(title: "Tonalidade")
        menu.appearance = NSAppearance(named: .darkAqua)
        for key in ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"] {
            let item = menuItem(key) { [weak self] in
                self?.currentSet.key = key
                self?.updateStageSetInfo()
            }
            item.state = (key == currentSet.key) ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: stage.setBar.keyLabel.bounds.height), in: stage.setBar.keyLabel)
    }

    // MARK: - Menu da engrenagem

    private func menuItem(_ title: String, key: String = "", _ action: @escaping () -> Void) -> NSMenuItem {
        let holder = MenuAction(action)
        menuHolder.append(holder)
        let item = NSMenuItem(title: title, action: #selector(runMenuAction(_:)), keyEquivalent: key)
        item.target = self
        item.representedObject = holder
        return item
    }

    @objc private func runMenuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? MenuAction)?.run()
    }

    private func addSubmenu(_ title: String, to menu: NSMenu, _ build: (NSMenu) -> Void) {
        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false
        submenu.appearance = NSAppearance(named: .darkAqua)
        build(submenu)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        menu.addItem(item)
    }

    private func showGearMenu() {
        guard let stage = stageView else { return }
        menuHolder.removeAll()
        let menu = NSMenu(title: "Céu na Terra")
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)

        addSubmenu("Global", to: menu) { global in
            global.addItem(menuItem("Volume master e ganho…") { [weak self] in self?.showGlobalWindow() })
            global.addItem(menuItem("Zerar transposição e oitava") { [weak self] in self?.resetTranspose() })
            global.addItem(menuItem("Panic (silenciar tudo)") { [weak self] in self?.panicAction(nil) })
        }
        addSubmenu("Áudio e MIDI", to: menu) { sub in
            sub.addItem(menuItem("Placa de áudio, bits e latência…") { [weak self] in self?.showSettings() })
            sub.addItem(menuItem("MIDI Learn (ligar/desligar)") { [weak self] in
                guard let self = self else { return }
                self.setLearnMode(!self.learnMode)
            })
            sub.addItem(menuItem("Limpar mapeamentos MIDI…") { [weak self] in self?.confirmClearMappings() })
            sub.addItem(menuItem("Teclado Bluetooth MIDI…") { [weak self] in self?.showBluetoothMIDI() })
            sub.addItem(menuItem("Pedal de sustain…") { [weak self] in self?.showPedalWindow() })
        }
        addSubmenu("Samples", to: menu) { sub in
            self.addSubmenu("Carregar SoundFont na camada", to: sub) { layers in
                for index in 0..<self.layerCount {
                    layers.addItem(self.menuItem("Camada \(index + 1)") { [weak self] in
                        self?.selectLayer(index)
                        self?.openSoundFont(nil)
                    })
                }
            }
            sub.addItem(menuItem("Memória usada pelos SoundFonts…") { [weak self] in
                guard let self = self else { return }
                let gb = Double(self.soundMemoryBytes()) / 1_073_741_824
                let ram = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
                self.showReport(String(format: "Os SoundFonts das camadas somam %.2f GB.\nEste Mac tem %.0f GB de RAM.\n\nCada camada guarda a própria cópia do SoundFont na memória. Se a soma passar de metade da RAM, o som pode atrasar.", gb, ram),
                                title: "Memória dos samples")
            })
        }
        addSubmenu("Sets", to: menu) { sub in
            sub.addItem(menuItem("Novo set") { [weak self] in self?.newSet() })
            sub.addItem(menuItem("Salvar set…") { [weak self] in self?.saveSetAs() })
            sub.addItem(menuItem("Sobrescrever set") { [weak self] in self?.overwriteSet() })
            sub.addItem(NSMenuItem.separator())
            self.addSubmenu("Abrir", to: sub) { list in
                let names = SetStore.names()
                if names.isEmpty {
                    let empty = NSMenuItem(title: "(nenhum set salvo)", action: nil, keyEquivalent: "")
                    empty.isEnabled = false
                    list.addItem(empty)
                }
                for name in names {
                    list.addItem(self.menuItem(name) { [weak self] in self?.openSet(named: name) })
                }
            }
            sub.addItem(menuItem("Apagar set atual…") { [weak self] in self?.deleteCurrentSet() })
        }
        addSubmenu("Diagnóstico", to: menu) { sub in
            sub.addItem(menuItem("Testar afinação") { [weak self] in self?.runPitchTest() })
            sub.addItem(menuItem("Testar EQ") { [weak self] in self?.runEQTest() })
            sub.addItem(menuItem("Testar camadas") { [weak self] in self?.runLayerTest() })
        }
        menu.addItem(NSMenuItem.separator())
        menu.addItem(menuItem("Guia do Céu na Terra") { [weak self] in self?.showGuide() })
        let videos = NSMenuItem(title: "Videoaulas (em breve)", action: nil, keyEquivalent: "")
        videos.isEnabled = false
        menu.addItem(videos)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: stage.gearButton.bounds.height), in: stage.gearButton)
    }

    private func showGlobalWindow() {
        if globalWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 230, height: 430),
                                  styleMask: [.titled, .closable],
                                  backing: .buffered,
                                  defer: false)
            window.title = "Global"
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = BackgroundView()
            window.isReleasedWhenClosed = false
            if let panel = masterPanelView, let content = window.contentView {
                panel.removeFromSuperview()
                panel.translatesAutoresizingMaskIntoConstraints = false
                content.addSubview(panel)
                NSLayoutConstraint.activate([
                    panel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
                    panel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
                    panel.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
                    panel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16)
                ])
            }
            window.center()
            globalWindow = window
        }
        globalWindow?.makeKeyAndOrderFront(nil)
    }

    private func showGuide() {
        let text = """
        GUIA DO CÉU NA TERRA

        TELA PRINCIPAL
        • Cada coluna é um timbre (até 8). O knob de cima controla o parâmetro escrito embaixo dele (Cutoff, Release, Compressor, Reverb, Sustain, Low, Mid ou High).
        • O botão de energia liga e desliga o timbre. O fader é o volume e a barra verde mostra o nível.
        • Clique no nome do timbre para abrir o Editor de timbre.
        • Transpose e Oitava mudam todos os timbres de uma vez.

        SETS
        • Salvar cria um set novo; Sobrescrever atualiza o set atual.
        • Set − e Set + passam de um set salvo para o outro.
        • Os 4 botões abaixo da barra do set são as variações do set (o LED mostra a ativa).
        • Clique na letra à direita da barra para escolher a tonalidade.

        EDITOR DE TIMBRE
        • EQUALIZER: 8 bandas. Arraste os pontos no gráfico; role o mouse para mudar o Q.
        • ENVELOPE: attack, decay, sustain e release (valem para a camada inteira).
        • COMPRESSOR, FX e REVERB: efeitos individuais por timbre.
        • GERAL: SoundFont, timbre, faixa de teclas, canal MIDI, transposição e nome.

        MIDI
        • Ligue MIDI Learn no rodapé, clique num knob, fader ou botão e mexa no controle do teclado.
        • Pedal de sustain: menu da engrenagem > Áudio e MIDI > Pedal de sustain.
        • Teclado do computador: botão Teclado no rodapé (A W S E D F T G Y H U J K O L P).
        """
        showReport(text, title: "Guia do Céu na Terra")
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

    /// Antes de testar: a camada precisa estar carregada, com volume e sem ser silenciada por solo/mute.
    private func testPreflight(_ index: Int) -> Bool {
        let layer = state.layers[index]
        guard audio.hasSound(layer: index) else {
            setStatus("A camada \(index + 1) ainda está carregando ou não tem som. Espere aparecer \"pronta\" na barra de baixo.")
            return false
        }
        guard layer.volume > 0.05 else {
            setStatus("O fader da camada \(index + 1) está em zero. Suba o volume dela para testar.")
            return false
        }
        let otherSolo = state.layers.enumerated().contains { $0.offset != index && $0.element.soloed }
        if otherSolo && !layer.soloed {
            setStatus("Há outra camada com SOLO ligado, o que silencia esta. Desligue o S e repita.")
            return false
        }
        return true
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
        guard testPreflight(index) else { return }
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
        guard testPreflight(index) else { return }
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

            // 0) Aprendendo qual controle é o pedal de sustain
            if self.pedalLearning {
                DispatchQueue.main.async { self.pedalLearned(controller: cc) }
                return
            }

            // 1) Modo MIDI Learn: o próximo CC vira o mapeamento do controle armado.
            if self.mapStore.isLearning {
                DispatchQueue.main.async { self.learnReceived(channel: channel, controller: cc) }
                return
            }
            // 1b) Pedal de sustain: o app controla o sustain (vale para as 8 camadas ao mesmo tempo)
            if cc == self.pedalConfig.controller {
                var down = value >= 64
                if self.pedalConfig.inverted { down = !down }
                self.audio.setSustain(down)
                DispatchQueue.main.async { self.pedalStateChanged(down) }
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
        midi.onMessage = { [weak self] text in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.lastMidiMessage = text
                self.midiLabel.toolTip = "Última mensagem MIDI: " + text
                if self.pedalController?.window?.isVisible == true { self.refreshPedalWindow() }
            }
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

        if let last = UserDefaults.standard.string(forKey: "set.last"), let saved = SetStore.load(last) {
            currentSet = saved
        }
        updateStageSetInfo()
        startMeterTimer()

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
        for strip in layerUIs {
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
        stageLearnButton?.isOn = on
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
            layerUIs[i].update(from: state.layers[i])
        case .pan(let i):
            guard i >= 0, i < layerCount else { return }
            state.layers[i].pan = v * 2 - 1
            audio.setPan(Float(v * 2 - 1), layer: i)
            layerUIs[i].update(from: state.layers[i])
        case .reverb(let i):
            guard i >= 0, i < layerCount else { return }
            state.layers[i].reverb = v
            audio.setReverb(Float(v), layer: i)
            layerUIs[i].update(from: state.layers[i])
        case .mute(let i):
            guard i >= 0, i < layerCount else { return }
            if risingEdge(target, v) {
                let on = !state.layers[i].muted
                state.layers[i].muted = on
                audio.setMute(on, layer: i)
                layerUIs[i].update(from: state.layers[i])
            }
        case .solo(let i):
            guard i >= 0, i < layerCount else { return }
            if risingEdge(target, v) {
                let on = !state.layers[i].soloed
                state.layers[i].soloed = on
                audio.setSolo(on, layer: i)
                layerUIs[i].update(from: state.layers[i])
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
        case .macro(let i):
            guard i >= 0, i < layerCount else { return }
            macroChanged(i, v)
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
            layerUIs[index].update(from: state.layers[index])
            loadSoundIfNeeded(index)
        }
        masterFader.value = state.masterVolume
        gainKnob.value = state.masterGainDB / 9
        audio.setMasterVolume(Float(state.masterVolume))
        audio.setMasterGain(Float(state.masterGainDB))
        updateMasterLabels()
        globalSemitones = state.globalTranspose ?? 0
        globalOctaves = state.globalOctave ?? 0
        audio.setGlobalTranspose(globalSemitones + 12 * globalOctaves)
        stageView?.setTranspose(globalSemitones, octave: globalOctaves)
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
        pushExtras(index)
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
            layerUIs[i].update(from: layer)
            loadSoundIfNeeded(i)
        }
        refreshDetail()
        setStatus("Pad em 4 registros nas camadas 1–4. Use MIDI LEARN para mapear os 4 faders.")
    }

    // MARK: - Seleção de camada e painel de detalhes

    private func selectLayer(_ index: Int) {
        guard index != selected, index >= 0, index < layerCount else { return }
        selected = index
        for (offset, strip) in layerUIs.enumerated() {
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
        editorController?.refresh()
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
        layerUIs[selected].update(from: state.layers[selected])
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
        layerUIs[index].update(from: state.layers[index])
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


/// Guarda a ação de um item de menu.
final class MenuAction: NSObject {
    let run: () -> Void

    init(_ run: @escaping () -> Void) {
        self.run = run
    }
}

// MARK: - O editor de timbre pede estas coisas à janela principal

extension MainWindowController: TimbreEditorHost {
    func editorLayer(_ index: Int) -> LayerState {
        guard index >= 0, index < state.layers.count else { return LayerState() }
        return state.layers[index]
    }

    func editorChange(_ index: Int, _ change: (inout LayerState) -> Void) {
        guard index >= 0, index < layerCount else { return }
        change(&state.layers[index])
        pushLayerToEngine(index)
        layerUIs[index].update(from: state.layers[index])
        if index == selected { refreshSoundKnobs() }
    }

    func editorSelectLayer(_ index: Int) {
        selectLayer(index)
    }

    func editorGeneralPanel() -> NSView {
        return detailPanelView ?? NSView()
    }

    func editorClosed() {}
}
