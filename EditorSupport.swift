import AppKit

/// O que o editor de timbre precisa da janela principal.
protocol TimbreEditorHost: AnyObject {
    func editorLayer(_ index: Int) -> LayerState
    func editorChange(_ index: Int, _ change: (inout LayerState) -> Void)
    func editorSelectLayer(_ index: Int)
    func editorGeneralPanel() -> NSView
    func editorClosed()
}

/// Painel escuro com título (e botão opcional de "restaurar").
final class StagePanel: NSView {
    let titleLabel = Theme.label("", size: 11, bold: true, color: NSColor.white)
    let subtitleLabel = Theme.label("", size: 10, color: Stage.dim)
    let resetButton = SLButton(title: "↺", size: NSSize(width: 26, height: 22))
    let accessory = NSStackView()
    let body = NSStackView()

    init(title: String, subtitle: String, showsReset: Bool = true) {
        super.init(frame: .zero)
        titleLabel.stringValue = title
        subtitleLabel.stringValue = subtitle
        resetButton.fontSize = 13
        resetButton.cornerRadius = 6
        resetButton.toolTip = "Restaurar"
        resetButton.isHidden = !showsReset

        let titles = NSStackView(views: [titleLabel, subtitleLabel])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 1
        let spacer = NSView()
        spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(rawValue: 1), for: .horizontal)
        accessory.orientation = .horizontal
        accessory.spacing = 6
        let header = NSStackView(views: [titles, spacer, accessory, resetButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 8, right: 12)

        body.orientation = .vertical
        body.alignment = .leading
        body.spacing = 10
        body.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 14, right: 14)

        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Stage.panelLine.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let column = NSStackView(views: [header, line, body])
        column.orientation = .vertical
        column.alignment = .leading
        column.spacing = 0
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            header.widthAnchor.constraint(equalTo: column.widthAnchor),
            line.widthAnchor.constraint(equalTo: column.widthAnchor),
            body.widthAnchor.constraint(equalTo: column.widthAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) não é suportado")
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        Stage.panel.withAlphaComponent(0.92).setFill()
        path.fill()
        Stage.panelLine.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// Base das abas do editor: guarda a camada atual e aplica mudanças pelo host.
class EditorTabBase: NSView {
    weak var host: TimbreEditorHost?
    var layerIndex = 0

    var current: LayerState {
        return host?.editorLayer(layerIndex) ?? LayerState()
    }

    func change(_ mutate: (inout LayerState) -> Void) {
        host?.editorChange(layerIndex, mutate)
    }

    /// As abas sobrescrevem para atualizar os controles com o estado atual.
    func reload() {}
}
