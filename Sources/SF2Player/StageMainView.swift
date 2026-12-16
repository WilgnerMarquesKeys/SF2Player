import AppKit

/// Barra preta do set: "Set: nome" à esquerda e a tonalidade à direita.
final class SetBarView: NSView {
    let nameLabel = Theme.label("Set: Novo set", size: 22, bold: true, color: NSColor.white)
    let keyLabel = ClickableLabel(labelWithString: "C")
    var onKeyClick: (() -> Void)?

    init() {
        super.init(frame: .zero)
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        keyLabel.font = NSFont.boldSystemFont(ofSize: 20)
        keyLabel.textColor = NSColor.white
        keyLabel.alignment = .right
        keyLabel.toolTip = "Clique para escolher a tonalidade do set"
        keyLabel.translatesAutoresizingMaskIntoConstraints = false
        keyLabel.onClick = { [weak self] in self?.onKeyClick?() }
        addSubview(nameLabel)
        addSubview(keyLabel)
        NSLayoutConstraint.activate([
            nameLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: keyLabel.leadingAnchor, constant: -12),
            keyLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            keyLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            keyLabel.widthAnchor.constraint(equalToConstant: 44)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    override var intrinsicContentSize: NSSize { return NSSize(width: 610, height: 54) }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 16, yRadius: 16)
        Stage.black.setFill()
        path.fill()
        Stage.rim.withAlphaComponent(0.6).setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// Tela principal no estilo do StageLab.
final class StageMainView: NSView {

    // Topo
    let iconView = NSImageView()
    let gearButton = IconButton(kind: .gear, size: 34)
    let transposeValue = SLButton(title: "0", size: NSSize(width: 40, height: 24))
    let octaveValue = SLButton(title: "0", size: NSSize(width: 40, height: 24))
    var onTranspose: ((Int) -> Void)?
    var onOctave: ((Int) -> Void)?

    // Set
    let saveButton = SLButton(title: "Salvar", size: NSSize(width: 92, height: 26))
    let overwriteButton = SLButton(title: "Sobrescrever", size: NSSize(width: 104, height: 26))
    let setMinus = SLButton(title: "-", size: NSSize(width: 58, height: 26))
    let setPlus = SLButton(title: "+", size: NSSize(width: 58, height: 26))
    let setBar = SetBarView()
    private(set) var sceneButtons: [SLButton] = []
    private(set) var sceneLeds: [SLLed] = []
    var onScene: ((Int) -> Void)?

    // Camadas
    private(set) var columns: [StageColumnView] = []

    // Rodapé e teclado
    let footerStack = NSStackView()
    let keyboardHost = NSView()

    init(layerCount: Int) {
        super.init(frame: .zero)
        build(layerCount: layerCount)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    // MARK: - Montagem

    private func smallCaption(_ text: String) -> NSTextField {
        let label = Theme.label(text, size: 9, bold: true, color: Stage.dim)
        label.alignment = .center
        return label
    }

    private func stepperGroup(caption: String, value: SLButton, minus: SLButton, plus: SLButton) -> NSStackView {
        value.fontSize = 12
        let row = NSStackView(views: [minus, value, plus])
        row.orientation = .horizontal
        row.spacing = 6
        let group = NSStackView(views: [smallCaption(caption), row])
        group.orientation = .vertical
        group.alignment = .centerX
        group.spacing = 4
        return group
    }

    private func build(layerCount: Int) {
        // ---------- topo ----------
        if let path = Bundle.main.path(forResource: "AppIcon", ofType: "icns"), let image = NSImage(contentsOfFile: path) {
            iconView.image = image
        }
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.widthAnchor.constraint(equalToConstant: 46).isActive = true
        iconView.heightAnchor.constraint(equalToConstant: 46).isActive = true

        let transposeMinus = SLButton(title: "-", size: NSSize(width: 30, height: 24))
        let transposePlus = SLButton(title: "+", size: NSSize(width: 30, height: 24))
        transposeMinus.onClick = { [weak self] in self?.onTranspose?(-1) }
        transposePlus.onClick = { [weak self] in self?.onTranspose?(1) }
        let transposeGroup = stepperGroup(caption: "Transpose", value: transposeValue, minus: transposeMinus, plus: transposePlus)

        let octaveMinus = SLButton(title: "-", size: NSSize(width: 30, height: 24))
        let octavePlus = SLButton(title: "+", size: NSSize(width: 30, height: 24))
        octaveMinus.onClick = { [weak self] in self?.onOctave?(-1) }
        octavePlus.onClick = { [weak self] in self?.onOctave?(1) }
        let octaveGroup = stepperGroup(caption: "Oitava", value: octaveValue, minus: octaveMinus, plus: octavePlus)

        let iconColumn = NSStackView(views: [iconView, gearButton])
        iconColumn.orientation = .vertical
        iconColumn.alignment = .centerX
        iconColumn.spacing = 12
        let leftCluster = NSStackView(views: [iconColumn, transposeGroup])
        leftCluster.orientation = .horizontal
        leftCluster.alignment = .bottom
        leftCluster.spacing = 14

        let title = Theme.label("Céu na Terra", size: 46, bold: true, color: NSColor.white)
        let subtitle = Theme.label("Pads e SoundFonts ao vivo", size: 12, bold: true, color: Stage.dim)
        subtitle.alignment = .center
        title.alignment = .center
        let titleStack = NSStackView(views: [title, subtitle])
        titleStack.orientation = .vertical
        titleStack.alignment = .centerX
        titleStack.spacing = 0

        let topBar = NSView()
        for item in [leftCluster, titleStack, octaveGroup] as [NSView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            topBar.addSubview(item)
        }
        NSLayoutConstraint.activate([
            topBar.heightAnchor.constraint(equalToConstant: 112),
            leftCluster.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 8),
            leftCluster.bottomAnchor.constraint(equalTo: topBar.bottomAnchor),
            titleStack.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            titleStack.topAnchor.constraint(equalTo: topBar.topAnchor, constant: 14),
            octaveGroup.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -8),
            octaveGroup.bottomAnchor.constraint(equalTo: topBar.bottomAnchor)
        ])

        // ---------- set ----------
        let setCaption = smallCaption("Set")
        let setButtons = NSStackView(views: [setMinus, setPlus])
        setButtons.orientation = .horizontal
        setButtons.spacing = 6
        let setStepper = NSStackView(views: [setCaption, setButtons])
        setStepper.orientation = .vertical
        setStepper.alignment = .centerX
        setStepper.spacing = 3

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        let setRow = NSStackView(views: [saveButton, overwriteButton, spacer, setStepper])
        setRow.orientation = .horizontal
        setRow.alignment = .bottom
        setRow.spacing = 8

        // 4 variações do set, cada uma com um LED embaixo
        var sceneUnits: [NSView] = []
        for i in 0..<4 {
            let button = SLButton(title: "", size: NSSize(width: 62, height: 28))
            button.toolTip = "Variação \(i + 1) do set"
            button.onClick = { [weak self] in self?.onScene?(i) }
            let led = SLLed()
            let unit = NSStackView(views: [button, led])
            unit.orientation = .vertical
            unit.alignment = .centerX
            unit.spacing = 2
            sceneButtons.append(button)
            sceneLeds.append(led)
            sceneUnits.append(unit)
        }
        let scenesRow = NSStackView(views: sceneUnits)
        scenesRow.orientation = .horizontal
        scenesRow.spacing = 8

        setBar.translatesAutoresizingMaskIntoConstraints = false
        let setColumn = NSStackView(views: [setRow, setBar, scenesRow])
        setColumn.orientation = .vertical
        setColumn.alignment = .centerX
        setColumn.spacing = 8
        setRow.widthAnchor.constraint(equalTo: setBar.widthAnchor).isActive = true
        setBar.widthAnchor.constraint(equalToConstant: 610).isActive = true
        setBar.heightAnchor.constraint(equalToConstant: 54).isActive = true

        // ---------- camadas ----------
        for index in 0..<layerCount {
            columns.append(StageColumnView(index: index))
        }
        let columnsRow = NSStackView(views: columns)
        columnsRow.orientation = .horizontal
        columnsRow.distribution = .fillEqually
        columnsRow.alignment = .top
        columnsRow.spacing = 6
        for column in columns {
            column.heightAnchor.constraint(equalTo: columnsRow.heightAnchor).isActive = true
        }
        columnsRow.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .vertical)
        columnsRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 330).isActive = true

        // ---------- rodapé e teclado ----------
        footerStack.orientation = .horizontal
        footerStack.alignment = .centerY
        footerStack.spacing = 10

        keyboardHost.isHidden = true
        keyboardHost.heightAnchor.constraint(equalToConstant: 96).isActive = true

        // ---------- montagem ----------
        let rows: [NSView] = [topBar, setColumn, columnsRow, keyboardHost, footerStack]
        let root = NSStackView(views: rows)
        root.orientation = .vertical
        root.alignment = .centerX
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            root.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            topBar.widthAnchor.constraint(equalTo: root.widthAnchor),
            columnsRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -240),
            keyboardHost.widthAnchor.constraint(equalTo: root.widthAnchor),
            footerStack.widthAnchor.constraint(equalTo: root.widthAnchor)
        ])
    }

    // MARK: - Atualização

    func setSetInfo(name: String, key: String) {
        setBar.nameLabel.stringValue = "Set: " + name
        setBar.keyLabel.stringValue = key
    }

    func setActiveScene(_ index: Int) {
        for (i, led) in sceneLeds.enumerated() { led.isOn = (i == index) }
    }

    func setTranspose(_ semitones: Int, octave: Int) {
        transposeValue.title = "\(semitones)"
        octaveValue.title = "\(octave)"
    }
}
