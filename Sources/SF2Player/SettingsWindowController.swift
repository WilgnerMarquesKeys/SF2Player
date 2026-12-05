import AppKit
import CoreAudio

/// Janela de Configurações (engrenagem): placa de áudio, motor de bits e latência.
final class SettingsWindowController: NSWindowController {

    private let audio: MultiSamplerEngine
    private var settings: AudioSettings
    private var devices: [AudioDeviceInfo] = []
    private var rateOptions: [Double] = []
    private var bitOptions: [Int] = []
    private var isReloading = false

    private static let bufferOptions = [32, 64, 128, 256, 512, 1024]

    private let devicePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let refreshButton = ToggleButton(title: "Detectar placas")
    private let deviceStatus = Theme.label("", size: 11, color: Theme.textDim)
    private let ratePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let bitsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let formatStatus = Theme.label("", size: 11, color: Theme.textDim)
    private let bufferPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let latencyTitle = Theme.label("", size: 15, bold: true, color: Theme.cyan)
    private let latencyDetail = Theme.label("", size: 11, color: Theme.textDim)
    private let applyStatus = Theme.label("", size: 11, color: Theme.textDim)
    private let lowButton = ToggleButton(title: "Mínima (64)")
    private let balancedButton = ToggleButton(title: "Equilibrada (256)")
    private let stableButton = ToggleButton(title: "Estável (512)")
    private let resetButton = ToggleButton(title: "Restaurar padrão")

    init(audio: MultiSamplerEngine) {
        self.audio = audio
        self.settings = AudioSettingsStore.load()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 690),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "Configurações"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = BackgroundView()
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        buildUI()
        reloadDevices()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    // MARK: - Interface

    private func vstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private func hstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private func labeledRow(_ title: String, _ control: NSView) -> NSStackView {
        let label = Theme.label(title, size: 12, color: Theme.text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: 190).isActive = true
        return hstack([label, control], spacing: 10)
    }

    private func makeSection(icon: IconKind, title: String, rows: [NSView]) -> PanelView {
        let panel = PanelView()
        panel.fillColor = Theme.panelMid
        panel.cornerRadius = 12

        let header = hstack([IconView(kind: icon, color: Theme.cyan, size: 22),
                             Theme.label(title, size: 12, bold: true, color: Theme.cyan)], spacing: 8)
        var views: [NSView] = [header]
        views.append(contentsOf: rows)
        let stack = vstack(views, spacing: 10)
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 14, right: 16)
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

    private func fixWidth(_ view: NSView, _ width: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let titleRow = hstack([IconView(kind: .gear, color: Theme.silver, size: 26),
                               Theme.label("Configurações de áudio", size: 22, bold: true, color: Theme.text)], spacing: 10)

        // 1) Placa de áudio
        fixWidth(devicePopup, 420)
        refreshButton.preferredSize = NSSize(width: 120, height: 26)
        refreshButton.onClick = { [weak self] in
            self?.reloadDevices()
            self?.applyStatus.stringValue = "Placas detectadas novamente."
        }
        deviceStatus.lineBreakMode = .byTruncatingTail
        let deviceSection = makeSection(icon: .speaker, title: "RECONHECEDOR DE PLACA DE ÁUDIO", rows: [
            hstack([devicePopup, refreshButton], spacing: 10),
            deviceStatus
        ])

        // 2) Motor de bits
        fixWidth(ratePopup, 250)
        fixWidth(bitsPopup, 250)
        formatStatus.lineBreakMode = .byTruncatingTail
        let bitsSection = makeSection(icon: .chip, title: "MOTOR DE BITS E TAXA DE AMOSTRAGEM", rows: [
            labeledRow("Taxa de amostragem", ratePopup),
            labeledRow("Profundidade de bits da placa", bitsPopup),
            Theme.label("Processamento interno do app: ponto flutuante de 32 bits (fixo, máxima qualidade).",
                        size: 11, color: Theme.textDim),
            formatStatus
        ])

        // 3) Latência e delay
        fixWidth(bufferPopup, 250)
        for button in [lowButton, balancedButton, stableButton] { button.preferredSize = NSSize(width: 130, height: 28) }
        lowButton.onClick = { [weak self] in self?.chooseBuffer(64) }
        balancedButton.onClick = { [weak self] in self?.chooseBuffer(256) }
        stableButton.onClick = { [weak self] in self?.chooseBuffer(512) }
        latencyDetail.lineBreakMode = .byTruncatingTail
        let tip = Theme.label("Dica: quanto menor o buffer, menor o atraso entre apertar a tecla e ouvir o som. Se ouvir estalos, aumente.",
                              size: 11, color: Theme.textDim)
        tip.lineBreakMode = .byTruncatingTail
        let tip2 = Theme.label("Altura do áudio diferente de \"Normal\" e Compressor ligado acrescentam um pequeno atraso extra.",
                               size: 11, color: Theme.textDim)
        tip2.lineBreakMode = .byTruncatingTail
        let latencySection = makeSection(icon: .gauge, title: "LATÊNCIA E REMOÇÃO DE ATRASO (DELAY)", rows: [
            labeledRow("Tamanho do buffer", bufferPopup),
            latencyTitle,
            latencyDetail,
            hstack([lowButton, balancedButton, stableButton], spacing: 8),
            tip,
            tip2
        ])

        resetButton.preferredSize = NSSize(width: 140, height: 28)
        resetButton.onClick = { [weak self] in self?.resetToDefaults() }
        let footer = hstack([resetButton, applyStatus], spacing: 14)

        for popup in [devicePopup, ratePopup, bitsPopup, bufferPopup] {
            popup.target = self
        }
        devicePopup.action = #selector(deviceChanged(_:))
        ratePopup.action = #selector(rateChanged(_:))
        bitsPopup.action = #selector(bitsChanged(_:))
        bufferPopup.action = #selector(bufferChanged(_:))

        let sections: [NSView] = [titleRow, deviceSection, bitsSection, latencySection, footer]
        let root = vstack(sections, spacing: 14)
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 20)
        ])
        for section in [deviceSection, bitsSection, latencySection] {
            section.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
    }

    // MARK: - Carregar estado do sistema

    /// Chamado quando uma placa é plugada/removida.
    func refreshFromSystem() {
        reloadDevices()
    }

    private var activeDeviceID: AudioDeviceID {
        if let uid = settings.deviceUID, let id = AudioDevices.deviceID(forUID: uid) { return id }
        return AudioDevices.defaultOutputID()
    }

    private func uniqueTitles(_ titles: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for (index, title) in titles.enumerated() {
            var candidate = title
            if seen.contains(candidate) { candidate += " (\(index))" }
            seen.insert(candidate)
            result.append(candidate)
        }
        return result
    }

    private func reloadDevices() {
        isReloading = true
        devices = AudioDevices.outputDevices()
        let defaultID = AudioDevices.defaultOutputID()
        let defaultName = devices.first(where: { $0.id == defaultID })?.name ?? "—"

        var titles = ["Padrão do sistema (\(defaultName))"]
        for device in devices {
            let channels = device.outputChannels == 1 ? "1 canal" : "\(device.outputChannels) canais"
            titles.append("\(device.name) — \(device.transport), \(channels)")
        }
        devicePopup.removeAllItems()
        devicePopup.addItems(withTitles: uniqueTitles(titles))

        var selectedIndex = 0
        var missing = false
        if let uid = settings.deviceUID {
            if let index = devices.firstIndex(where: { $0.uid == uid }) {
                selectedIndex = index + 1
            } else {
                missing = true
            }
        }
        devicePopup.selectItem(at: selectedIndex)

        let activeName = devices.first(where: { $0.id == activeDeviceID })?.name ?? defaultName
        var status = "\(devices.count) placa(s) de saída detectada(s). Em uso: \(activeName)."
        if missing { status += " A placa escolhida está desconectada (usando a padrão)." }
        deviceStatus.stringValue = status
        isReloading = false
        reloadFormatControls()
    }

    private func reloadFormatControls() {
        isReloading = true
        let id = activeDeviceID
        let currentRate = AudioDevices.nominalRate(id)

        // Taxa de amostragem
        rateOptions = AudioDevices.availableRates(id)
        var rateTitles = ["Manter a da placa (\(formatRate(currentRate)))"]
        for rate in rateOptions { rateTitles.append(formatRate(rate)) }
        ratePopup.removeAllItems()
        ratePopup.addItems(withTitles: rateTitles)
        if let wanted = settings.sampleRate, let index = rateOptions.firstIndex(where: { abs($0 - wanted) < 0.5 }) {
            ratePopup.selectItem(at: index + 1)
        } else {
            ratePopup.selectItem(at: 0)
        }

        // Profundidade de bits
        bitOptions = AudioDevices.availableBitDepths(id, rate: currentRate)
        let currentBits = AudioDevices.currentBitDepth(id)
        var bitTitles = ["Manter a da placa (" + (currentBits.map { "\($0) bits" } ?? "desconhecido") + ")"]
        for bits in bitOptions { bitTitles.append("\(bits) bits") }
        bitsPopup.removeAllItems()
        bitsPopup.addItems(withTitles: bitTitles)
        if let wanted = settings.bitDepth, let index = bitOptions.firstIndex(of: wanted) {
            bitsPopup.selectItem(at: index + 1)
        } else {
            bitsPopup.selectItem(at: 0)
        }

        // Buffer
        bufferPopup.removeAllItems()
        var bufferTitles: [String] = []
        for frames in SettingsWindowController.bufferOptions {
            let ms = Double(frames) / max(1, currentRate) * 1000
            bufferTitles.append(String(format: "%d frames (%.1f ms)", frames, ms))
        }
        bufferPopup.addItems(withTitles: bufferTitles)
        let closest = SettingsWindowController.bufferOptions.enumerated().min(by: {
            abs($0.element - settings.bufferFrames) < abs($1.element - settings.bufferFrames)
        })?.offset ?? 3
        bufferPopup.selectItem(at: closest)

        isReloading = false
        updateStatusLabels()
    }

    private func formatRate(_ rate: Double) -> String {
        return String(format: "%.1f kHz", rate / 1000)
    }

    private func updateStatusLabels() {
        let snapshot = AudioDevices.snapshot(activeDeviceID)
        let bits = snapshot.bitDepth.map { "\($0) bits" } ?? "bits desconhecidos"
        formatStatus.stringValue = "Placa agora: \(formatRate(snapshot.sampleRate)) · \(bits) · buffer \(snapshot.bufferFrames) frames."

        latencyTitle.stringValue = String(format: "Latência estimada de saída: %.1f ms", snapshot.totalMs)
        latencyDetail.stringValue = String(format: "Buffer %.1f ms + placa/driver %.1f ms. %@",
                                           snapshot.bufferMs, snapshot.hardwareMs,
                                           snapshot.totalMs > 20 ? "Acima de 20 ms dá para perceber atraso ao tocar."
                                                                  : "Atraso baixo, bom para tocar ao vivo.")
    }

    // MARK: - Ações

    @objc private func deviceChanged(_ sender: NSPopUpButton) {
        guard !isReloading else { return }
        let index = sender.indexOfSelectedItem
        settings.deviceUID = index <= 0 ? nil : devices[index - 1].uid
        // outra placa: volta para "manter" taxa e bits dela
        settings.sampleRate = nil
        settings.bitDepth = nil
        apply()
    }

    @objc private func rateChanged(_ sender: NSPopUpButton) {
        guard !isReloading else { return }
        let index = sender.indexOfSelectedItem
        settings.sampleRate = index <= 0 ? nil : rateOptions[index - 1]
        apply()
    }

    @objc private func bitsChanged(_ sender: NSPopUpButton) {
        guard !isReloading else { return }
        let index = sender.indexOfSelectedItem
        settings.bitDepth = index <= 0 ? nil : bitOptions[index - 1]
        apply()
    }

    @objc private func bufferChanged(_ sender: NSPopUpButton) {
        guard !isReloading else { return }
        let index = max(0, min(SettingsWindowController.bufferOptions.count - 1, sender.indexOfSelectedItem))
        settings.bufferFrames = SettingsWindowController.bufferOptions[index]
        apply()
    }

    private func chooseBuffer(_ frames: Int) {
        settings.bufferFrames = frames
        apply()
    }

    private func resetToDefaults() {
        settings = AudioSettings()
        apply()
        reloadDevices()
    }

    private func apply() {
        AudioSettingsStore.save(settings)
        let result = audio.applyOutputSettings(settings)
        if result.message.isEmpty {
            applyStatus.stringValue = "Configuração aplicada."
        } else {
            applyStatus.stringValue = result.message
        }
        reloadFormatControls()
    }
}
