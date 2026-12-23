import Cocoa

/// Finestra "Gestione spazi": nomi, colori e salvataggi in un unico posto
final class ManagerWindow: NSObject, NSWindowDelegate {
    struct SpaceRow: Equatable {
        let key: String
        let number: Int
        let isCurrent: Bool
        let name: String?
        let color: String?
        let saved: String?
        let changed: Bool
    }

    struct SaveRow: Equatable {
        let name: String
        let summary: String
    }

    struct Data: Equatable {
        var spaces: [SpaceRow]
        var saves: [SaveRow]
    }

    /// Dati e azioni li fornisce l'app
    var data: () -> Data = { Data(spaces: [], saves: []) }
    var renameSpace: (String, String) -> Void = { _, _ in }
    var recolorSpace: (String, String?) -> Void = { _, _ in }
    var renameSave: (String, String) -> Bool = { _, _ in false }
    var restoreSave: (String) -> Void = { _ in }
    var deleteSave: (String) -> Void = { _ in }

    private var window: NSWindow?
    private var shown: Data?

    func show() {
        let isNew = window == nil
        let window = self.window ?? makeWindow()
        self.window = window
        rebuild()
        if isNew { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil) // senza, si aprirebbe con il primo nome selezionato
    }

    /// Ricostruisce il contenuto solo se è cambiato, e mai mentre stai scrivendo
    func refreshIfNeeded() {
        guard let window, window.isVisible, !isTyping(in: window), data() != shown else { return }
        rebuild()
    }

    /// Vero se in un campo c'è testo non ancora confermato
    private func isTyping(in window: NSWindow) -> Bool {
        // Passando da AnyObject: un cast diretto dal protocollo per il compilatore fallisce sempre
        guard let editor = window.firstResponder as? NSTextView,
              let owner = editor.delegate as AnyObject?,
              let field = owner as? ActionTextField else { return false }
        return editor.string != field.committed
    }

    private func refreshSoon() {
        DispatchQueue.main.async { [weak self] in self?.refreshIfNeeded() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        refreshSoon()
    }

    func windowWillClose(_ notification: Notification) {
        if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L("管理桌面", "Gestione spazi")
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.delegate = self
        return window
    }

    // MARK: Contenuto

    private func rebuild() {
        guard let window else { return }
        let current = data()
        shown = current

        let stack = NSStackView(views: [])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10

        stack.addArrangedSubview(heading(L("桌面", "Spazi aperti")))
        stack.addArrangedSubview(grid(current.spaces.map(spaceViews)))
        let title = heading(L("已保存", "Salvataggi"))
        stack.addArrangedSubview(title)
        stack.setCustomSpacing(24, after: stack.arrangedSubviews[1])
        if current.saves.isEmpty {
            stack.addArrangedSubview(note(L("还没有保存", "Nessun salvataggio. Usa «Salva questo spazio…» dall'icona nella barra dei menu.")))
        } else {
            stack.addArrangedSubview(grid(current.saves.map(saveViews)))
        }

        let scroll = NSScrollView(frame: .zero)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let clip = TopClipView(frame: .zero)
        clip.drawsBackground = false
        scroll.contentView = clip
        let page = padded(stack, horizontal: 20, vertical: 20)
        page.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = page
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: clip.topAnchor),
            page.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
        ])

        let fitting = page.fittingSize
        let maxHeight = ((window.screen ?? NSScreen.main)?.visibleFrame.height ?? 700) * 0.8
        let size = NSSize(width: max(fitting.width, 480), height: min(fitting.height, maxHeight))
        let top = window.frame.maxY
        window.contentView = scroll
        window.setContentSize(size)
        // Crescendo o rimpicciolendo, la barra del titolo resta dov'è
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: top - window.frame.height))
    }

    private func grid(_ rows: [[NSView]]) -> NSGridView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.rowAlignment = .none
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }
        return grid
    }

    private func spaceViews(_ row: SpaceRow) -> [NSView] {
        let number = NSTextField(labelWithString: L("桌面 \(row.number)", "Scrivania \(row.number)"))
        number.font = .systemFont(ofSize: 13, weight: row.isCurrent ? .semibold : .regular)

        let well = ActionColorWell(frame: NSRect(x: 0, y: 0, width: 44, height: 24))
        if #available(macOS 13.0, *) { well.colorWellStyle = .minimal }
        well.color = SpaceColor.background(row.color)
        well.isEnabled = row.name != nil // senza nome non c'è etichetta da colorare
        well.setAccessibilityLabel(L("颜色", "Colore della scrivania \(row.number)"))
        well.onPick = { [weak self] color in
            guard let self, let hex = SpaceColor.hex(of: color) else { return }
            self.recolorSpace(row.key, hex)
            self.shown = self.data() // non ricostruire: chiuderebbe il selettore dei colori
        }
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        well.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let name = ActionTextField(row.name ?? "", placeholder: L("未命名", "Senza nome"), width: 190)
        name.onCommit = { [weak self] _, text in
            self?.renameSpace(row.key, text)
            self?.refreshSoon()
        }

        var status = L("", "Mai salvato")
        if let saved = row.saved {
            status = row.changed ? L("", "«\(saved)», da aggiornare") : L("", "Salvato in «\(saved)»")
        }
        if row.isCurrent { status = L("", "Sei qui · ") + status }
        return [number, well, name, note(status)]
    }

    private func saveViews(_ row: SaveRow) -> [NSView] {
        let name = ActionTextField(row.name, placeholder: "", width: 190)
        name.onCommit = { [weak self] field, text in
            guard let self else { return }
            if !self.renameSave(row.name, text) {
                NSSound.beep() // vuoto o già usato
                field.reset(to: row.name)
            }
            self.refreshSoon()
        }
        let restore = ActionButton(L("在此打开", "Ripristina qui")) { [weak self] in
            self?.window?.orderOut(nil) // altrimenti resta sopra le finestre ripristinate
            self?.restoreSave(row.name)
        }
        let delete = ActionButton(L("删除", "Elimina…")) { [weak self] in
            self?.deleteSave(row.name)
            self?.refreshSoon()
        }
        return [name, note(row.summary), restore, delete]
    }

    private func heading(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        return label
    }

    private func note(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12, weight: .regular)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        return label
    }

    /// "Safari (3 pannelli), iTerm2 (2)"
    static func summary(_ windows: [WindowEntry]) -> String {
        var order: [String] = []
        var windowCount: [String: Int] = [:]
        for w in windows.reversed() {
            if windowCount[w.appName] == nil { order.append(w.appName) }
            windowCount[w.appName, default: 0] += 1
        }
        return order.map { name in
            let count = windowCount[name] ?? 1
            return count > 1 ? "\(name) ×\(count)" : name
        }.joined(separator: ", ")
    }

    // MARK: Menu

    /// Un'app senza barra dei menu non ha ⌘C, ⌘V e ⌘W: servono per scrivere e chiudere la finestra
    static func installEditMenu() {
        let main = NSMenu()
        let edit = NSMenu(title: L("编辑", "Modifica"))
        edit.addItem(NSMenuItem(title: L("撤销", "Annulla"), action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: L("剪切", "Taglia"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: L("拷贝", "Copia"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: L("粘贴", "Incolla"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: L("全选", "Seleziona tutto"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        edit.addItem(NSMenuItem(title: L("关闭", "Chiudi"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        let holder = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }
}

// MARK: - Controlli con azione come closure

/// Il contenuto parte dall'alto anche quando si scorre
private final class TopClipView: NSClipView {
    override var isFlipped: Bool { true }
}

private final class ActionTextField: NSTextField {
    var onCommit: ((ActionTextField, String) -> Void)?
    /// Ultimo testo confermato
    private(set) var committed = ""

    convenience init(_ text: String, placeholder: String, width: CGFloat) {
        self.init(frame: .zero)
        reset(to: text)
        placeholderString = placeholder
        font = .systemFont(ofSize: 13, weight: .regular)
        cell?.sendsActionOnEndEditing = true
        target = self
        action = #selector(commit)
        widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    @objc private func commit() {
        let text = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // Invio e perdita del focus arrivano entrambi: conta solo il primo
        guard text != committed else { return }
        committed = text
        onCommit?(self, text)
    }

    func reset(to text: String) {
        committed = text
        stringValue = text
    }
}

private final class ActionButton: NSButton {
    private var onClick: (() -> Void)?

    convenience init(_ title: String, onClick: @escaping () -> Void) {
        self.init(frame: .zero)
        self.title = title
        self.onClick = onClick
        bezelStyle = .rounded
        target = self
        action = #selector(click)
    }

    @objc private func click() { onClick?() }
}

private final class ActionColorWell: NSColorWell {
    var onPick: ((NSColor) -> Void)? {
        didSet {
            target = self
            action = #selector(pick)
        }
    }

    @objc private func pick() { onPick?(color) }
}
