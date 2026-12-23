import Cocoa

/// Popover dell'etichetta, su due righe: i colori e il nome dello spazio
final class TagPopover: NSObject, NSPopoverDelegate, NSTextFieldDelegate {
    var onRename: (String, String) -> Void = { _, _ in }
    var onRecolor: (String, String?) -> Void = { _, _ in }

    private var popover: NSPopover?
    private var space = ""
    private var color: String?
    private var originalName = ""
    private var cancelled = false
    private var dots: [ColorDot] = []
    private let field = NSTextField(frame: .zero)
    private var previousApp: NSRunningApplication?
    private var lastClose = Date.distantPast

    func toggle(space: String, name: String, color: String?, from anchor: NSView) {
        // Con il popover aperto, il clic sull'etichetta lo ha appena chiuso: non riaprirlo
        guard popover == nil, Date().timeIntervalSince(lastClose) > 0.25 else { return close() }
        self.space = space
        self.color = color
        originalName = name
        cancelled = false
        previousApp = NSWorkspace.shared.frontmostApplication

        let controller = NSViewController()
        controller.view = makeContent(name: name)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        self.popover = popover

        NSApp.activate(ignoringOtherApps: true) // serve per poter scrivere nel campo
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        controller.view.window?.makeKey()
        controller.view.window?.makeFirstResponder(field)
    }

    func close() {
        popover?.close()
    }

    private func makeContent(name: String) -> NSView {
        dots = SpaceColor.palette.map { entry in
            ColorDot(name: entry.name, hex: entry.hex) { [weak self] in self?.pick(entry.hex) }
        }
        updateDots()
        let row = NSStackView(views: dots)
        row.orientation = .horizontal
        row.spacing = 6

        field.stringValue = name
        field.placeholderString = L("桌面名字", "Nome dello spazio")
        field.font = .systemFont(ofSize: 13, weight: .regular)
        field.delegate = self
        field.setAccessibilityLabel(L("桌面名字", "Nome dello spazio"))

        let stack = NSStackView(views: [row, field])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        field.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        return padded(stack, horizontal: 16, vertical: 14)
    }

    /// Il colore si applica subito; cliccando quello già attivo si torna al colore di sistema
    private func pick(_ hex: String) {
        color = color == hex ? nil : hex
        updateDots()
        onRecolor(space, color)
    }

    private func updateDots() {
        dots.forEach { $0.isSelected = $0.hex == color }
    }

    // MARK: Nome

    /// Invio conferma e chiude, Esc chiude senza cambiare il nome
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            close()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            cancelled = true
            close()
            return true
        default:
            return false
        }
    }

    func popoverWillClose(_ notification: Notification) {
        guard popover != nil else { return }
        popover = nil
        lastClose = Date()
        // Durante la scrittura il testo aggiornato è nell'editor del campo
        let text = (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        if !cancelled, !text.isEmpty, text != originalName { onRename(space, text) }
        // Se non hai già cliccato su un'altra app, torno a quella di prima
        if NSApp.isActive { previousApp?.activate(options: []) }
        previousApp = nil
    }
}

private final class ColorDot: NSButton {
    private(set) var hex = ""
    private var onClick: (() -> Void)?
    var isSelected = false {
        didSet { image = SpaceColor.dotImage(hex, selected: isSelected) }
    }

    convenience init(name: String, hex: String, onClick: @escaping () -> Void) {
        self.init(frame: .zero)
        self.hex = hex
        self.onClick = onClick
        title = ""
        isBordered = false
        imagePosition = .imageOnly
        image = SpaceColor.dotImage(hex, selected: false)
        toolTip = name
        setAccessibilityLabel(name)
        target = self
        action = #selector(click)
        widthAnchor.constraint(equalToConstant: 20).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }

    @objc private func click() { onClick?() }
}

/// Margini con vincoli espliciti: quelli di NSStackView (edgeInsets) possono non contare nella misura
func padded(_ content: NSView, horizontal: CGFloat, vertical: CGFloat) -> NSView {
    let container = NSView(frame: .zero)
    content.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(content)
    NSLayoutConstraint.activate([
        content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: horizontal),
        content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -horizontal),
        content.topAnchor.constraint(equalTo: container.topAnchor, constant: vertical),
        content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -vertical),
    ])
    return container
}
