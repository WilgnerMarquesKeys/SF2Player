import AppKit

/// Janela "Pedal de sustain": mostra se o pedal está sendo reconhecido e permite aprender/inverter.
final class PedalWindowController: NSWindowController {

    private let config: PedalConfig
    var onLearn: (() -> Void)?
    var onInvertChanged: (() -> Void)?

    private let stateLabel = Theme.label("Pedal solto ○", size: 24, bold: true, color: Theme.textDim)
    private let controlLabel = Theme.label("", size: 12, color: Theme.text)
    private let lastLabel = Theme.label("", size: 12, color: Theme.textDim)
    private let learnButton = ToggleButton(title: "Aprender pedal")
    private let invertButton = ToggleButton(title: "Inverter polaridade")

    init(config: PedalConfig) {
        self.config = config
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 360),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "Pedal de sustain"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = BackgroundView()
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        buildUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let title = Theme.label("Pedal de sustain", size: 22, bold: true, color: Theme.text)

        learnButton.preferredSize = NSSize(width: 140, height: 28)
        learnButton.onColor = Theme.warn
        learnButton.onTextColor = Theme.dark
        learnButton.onClick = { [weak self] in self?.onLearn?() }

        invertButton.preferredSize = NSSize(width: 160, height: 28)
        invertButton.isToggle = true
        invertButton.onColor = Theme.cyan
        invertButton.onTextColor = Theme.dark
        invertButton.onToggle = { [weak self] on in
            self?.config.inverted = on
            self?.onInvertChanged?()
        }

        let buttons = NSStackView(views: [learnButton, invertButton])
        buttons.orientation = .horizontal
        buttons.spacing = 10

        let help1 = Theme.label("1. Pise o pedal: o estado acima deve mudar para PISADO.", size: 12, color: Theme.text)
        let help2 = Theme.label("2. Se nada mudar, clique em Aprender pedal e pise de novo.", size: 12, color: Theme.text)
        let help3 = Theme.label("3. Se o som sustentar quando você SOLTA o pedal, ligue Inverter polaridade.", size: 12, color: Theme.text)
        let help4 = Theme.label("O sustain vale para as 8 camadas ao mesmo tempo.", size: 11, color: Theme.textDim)

        let panel = PanelView()
        panel.fillColor = Theme.panelMid
        panel.cornerRadius = 12
        let inner = NSStackView(views: [stateLabel, controlLabel, lastLabel])
        inner.orientation = .vertical
        inner.alignment = .leading
        inner.spacing = 8
        inner.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        inner.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            inner.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            inner.topAnchor.constraint(equalTo: panel.topAnchor),
            inner.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        ])

        let rows: [NSView] = [title, panel, buttons, help1, help2, help3, help4]
        let root = NSStackView(views: rows)
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 22)
        ])
        panel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    func update(down: Bool, learning: Bool, lastMessage: String) {
        if learning {
            stateLabel.stringValue = "Pise o pedal agora…"
            stateLabel.textColor = Theme.warn
        } else if down {
            stateLabel.stringValue = "Pedal PISADO ●"
            stateLabel.textColor = Theme.cyan
        } else {
            stateLabel.stringValue = "Pedal solto ○"
            stateLabel.textColor = Theme.textDim
        }
        controlLabel.stringValue = "Controle usado: CC \(config.controller)" + (config.inverted ? " (polaridade invertida)" : "")
        lastLabel.stringValue = "Última mensagem MIDI recebida: \(lastMessage)"
        invertButton.isOn = config.inverted
    }
}
