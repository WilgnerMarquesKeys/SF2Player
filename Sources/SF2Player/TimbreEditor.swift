import AppKit

/// Editor de timbre: uma janela com 6 abas (EQ, Envelope, Compressor, FX, Reverb e Geral) para cada camada.
final class TimbreEditorWindowController: NSWindowController, NSWindowDelegate {

    private weak var host: TimbreEditorHost?
    private(set) var layerIndex: Int
    private var currentTab = 0

    private let titleLabel = Theme.label("", size: 28, bold: true, color: NSColor.white)
    private let channelPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let footerLeft = Theme.label("", size: 9, bold: true, color: Stage.dim)
    private var tabButtons: [SLButton] = []
    private var tabViews: [EditorTabBase] = []
    private let content = NSView()

    private static let tabNames = ["01  EQUALIZER", "02  ENVELOPE", "03  COMPRESSOR", "04  FX", "05  REVERB", "06  GERAL"]

    init(host: TimbreEditorHost, layerIndex: Int) {
        self.host = host
        self.layerIndex = layerIndex
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Editor de timbre"
        window.minSize = NSSize(width: 1100, height: 660)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        let background = StageBackgroundView()
        background.startColor = Stage.editorTop
        background.endColor = Stage.editorBottom
        window.contentView = background
        window.center()
        super.init(window: window)
        window.delegate = self
        build()
        select(tab: 0)
        refresh()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    // MARK: - Montagem

    private func build() {
        guard let root = window?.contentView else { return }

        // ---------- cabeçalho ----------
        let back = SLButton(title: "‹", size: NSSize(width: 44, height: 44))
        back.fontSize = 24
        back.cornerRadius = 10
        back.onClick = { [weak self] in self?.window?.close() }

        let breadcrumb = Theme.label("CÉU NA TERRA  /  EDITOR DE TIMBRE", size: 10, bold: true, color: Stage.accent)
        let titles = NSStackView(views: [breadcrumb, titleLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2

        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)

        channelPopup.addItems(withTitles: (1...8).map { String(format: "%02d", $0) })
        channelPopup.target = self
        channelPopup.action = #selector(channelChanged(_:))
        channelPopup.translatesAutoresizingMaskIntoConstraints = false
        channelPopup.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let channelColumn = NSStackView(views: [Theme.label("CANAL", size: 9, bold: true, color: Stage.dim), channelPopup])
        channelColumn.orientation = .vertical
        channelColumn.alignment = .trailing
        channelColumn.spacing = 3

        let header = NSStackView(views: [back, titles, spacer, channelColumn])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 14
        header.edgeInsets = NSEdgeInsets(top: 12, left: 20, bottom: 12, right: 24)

        // ---------- abas ----------
        for (index, name) in TimbreEditorWindowController.tabNames.enumerated() {
            let button = SLButton(title: name, size: NSSize(width: 100, height: 34))
            button.fontSize = 11
            button.cornerRadius = 4
            button.onClick = { [weak self] in self?.select(tab: index) }
            tabButtons.append(button)
        }
        let tabBar = NSStackView(views: tabButtons)
        tabBar.orientation = .horizontal
        tabBar.distribution = .fillEqually
        tabBar.spacing = 2

        // ---------- conteúdo ----------
        guard let host = host else { return }
        tabViews = [
            EQTabView(host: host),
            EnvelopeTabView(host: host),
            CompressorTabView(host: host),
            FXTabView(host: host),
            ReverbTabView(host: host),
            GeneralTabView(host: host)
        ]
        content.translatesAutoresizingMaskIntoConstraints = false
        for tab in tabViews {
            tab.layerIndex = layerIndex
            tab.translatesAutoresizingMaskIntoConstraints = false
            tab.isHidden = true
            content.addSubview(tab)
            NSLayoutConstraint.activate([
                tab.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                tab.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                tab.topAnchor.constraint(equalTo: content.topAnchor),
                tab.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }

        // ---------- rodapé ----------
        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        let footerRight = Theme.label("CONTROLES DO TIMBRE", size: 9, bold: true, color: Stage.dim)
        let footer = NSStackView(views: [footerLeft, footerSpacer, footerRight])
        footer.orientation = .horizontal
        footer.edgeInsets = NSEdgeInsets(top: 6, left: 20, bottom: 8, right: 24)

        let column = NSStackView(views: [header, tabBar, content, footer])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            column.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            column.topAnchor.constraint(equalTo: root.topAnchor),
            column.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            header.widthAnchor.constraint(equalTo: column.widthAnchor),
            tabBar.widthAnchor.constraint(equalTo: column.widthAnchor),
            content.widthAnchor.constraint(equalTo: column.widthAnchor),
            footer.widthAnchor.constraint(equalTo: column.widthAnchor)
        ])
        content.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .vertical)
    }

    // MARK: - Navegação

    private func select(tab index: Int) {
        guard index >= 0, index < tabViews.count else { return }
        currentTab = index
        for (i, button) in tabButtons.enumerated() { button.isOn = (i == index) }
        for (i, view) in tabViews.enumerated() { view.isHidden = (i != index) }
        tabViews[index].reload()
    }

    @objc private func channelChanged(_ sender: NSPopUpButton) {
        let index = max(0, min(7, sender.indexOfSelectedItem))
        show(layer: index)
    }

    /// Troca a camada que está sendo editada.
    func show(layer index: Int) {
        layerIndex = index
        host?.editorSelectLayer(index)
        for tab in tabViews { tab.layerIndex = index }
        refresh()
    }

    /// Atualiza título e controles da aba atual (chamado quando o estado muda por fora).
    func refresh() {
        guard let host = host else { return }
        let state = host.editorLayer(layerIndex)
        if let title = state.title, !title.isEmpty {
            titleLabel.stringValue = title
        } else if state.sf2Path == nil {
            titleLabel.stringValue = "Camada vazia"
        } else {
            titleLabel.stringValue = state.presetName
        }
        channelPopup.selectItem(at: layerIndex)
        footerLeft.stringValue = String(format: "CH %02d  /  EQ  /  DYNAMICS  /  FX  /  SPACE", layerIndex + 1)
        if currentTab < tabViews.count { tabViews[currentTab].reload() }
    }

    func windowWillClose(_ notification: Notification) {
        host?.editorClosed()
    }
}
