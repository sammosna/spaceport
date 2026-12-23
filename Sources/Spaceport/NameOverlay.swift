import Cocoa

/// Etichetta con il nome dello spazio, sovrapposta al centro della barra dei menu.
/// Ogni spazio ha la propria: appartiene allo spazio, quindi scorre via insieme a lui appena inizia
/// la transizione (macOS non avvisa quando una transizione comincia, solo quando finisce).
/// Un clic sul nome apre il popover per cambiarlo. Se lo spazio è diverso dal salvataggio c'è anche
/// un pallino: cliccandolo si aggiorna il salvataggio.
final class NameOverlay {
    struct Content: Equatable {
        let name: String
        let changed: Bool
        var color: String?
    }

    private struct Entry {
        let space: String
        var screen: NSScreen
        let panel: Panel
        var shown: Content?
        var shownFrame: CGRect?
    }

    /// Testo per uno spazio; nil se non va mostrato
    var content: (String) -> Content? = { _ in nil }
    var onUpdate: (String, NSScreen) -> Void = { _, _ in }
    var onEdit: (String, NSView) -> Void = { _, _ in }

    private final class Pill: NSView {
        var onUpdate: (() -> Void)?
        var onEdit: (() -> Void)?
        /// Larghezza della zona del pallino, a sinistra; 0 se non c'è
        var dotWidth: CGFloat = 0
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            if convert(event.locationInWindow, from: nil).x < dotWidth { onUpdate?() } else { onEdit?() }
        }
        // I clic sul testo devono arrivare qui
        override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
        // Senza questo macOS può spostare la finestra sotto la barra dei menu
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private var entries: [String: Entry] = [:]
    /// Trasparenti mentre Mission Control è aperto. Restano nei loro spazi, così tornano subito.
    var isConcealed = false {
        didSet {
            guard isConcealed != oldValue else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = isConcealed ? 0.12 : 0.2
                entries.values.forEach { $0.panel.animator().alphaValue = isConcealed ? 0 : 1 }
            }
        }
    }

    /// current: spazi visibili ora. existing: tutti gli spazi. settled: la transizione è finita di sicuro.
    func refresh(current: [(space: String, screen: NSScreen)], existing: Set<String>, settled: Bool) {
        var visible: [String: (space: String, screen: NSScreen)] = [:]
        for (i, item) in current.enumerated() { visible["\(item.space)#\(i)"] = item }

        for (id, entry) in entries {
            // Eliminando uno spazio, macOS sposta le sue finestre in un altro: qui tolgo l'etichetta orfana
            var remove = !existing.contains(entry.space) || content(entry.space) == nil
            // Con un solo monitor posso verificare che ogni etichetta sia davvero nel suo spazio
            if settled, NSScreen.screens.count == 1, !current.isEmpty,
               entry.panel.isOnActiveSpace != (visible[id] != nil) { remove = true }
            if remove {
                entry.panel.orderOut(nil)
                entries[id] = nil
            }
        }
        for (id, item) in visible where content(item.space) != nil {
            if entries[id] == nil {
                // Una finestra nuova nasce nello spazio visibile, e lì resta
                entries[id] = Entry(space: item.space, screen: item.screen, panel: makePanel())
            }
            entries[id]?.screen = item.screen
        }
        // Aggiorno anche le etichette degli altri spazi, così sono già giuste quando ci torni
        for id in Array(entries.keys) {
            guard var entry = entries[id], let new = content(entry.space) else { continue }
            let isNew = entry.shown == nil
            if entry.shown != new || entry.shownFrame != entry.screen.frame {
                update(entry, new)
                entry.shown = new
                entry.shownFrame = entry.screen.frame
                entries[id] = entry
            }
            if isNew { entry.panel.orderFrontRegardless() }
        }
    }

    func hide() {
        entries.values.forEach { $0.panel.orderOut(nil) }
        entries.removeAll()
    }

    private func makePanel() -> Panel {
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                          backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.stationary, .ignoresCycle] // senza canJoinAllSpaces: resta nel suo spazio
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.alphaValue = isConcealed ? 0 : 1
        return panel
    }

    private func update(_ entry: Entry, _ content: Content) {
        let (panel, screen, space) = (entry.panel, entry.screen, entry.space)
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let text = NSMutableAttributedString(string: "")
        var dotWidth: CGFloat = 0
        if content.changed {
            text.append(NSAttributedString(string: "●  ", attributes: [.font: font, .foregroundColor: SpaceColor.dot(on: content.color)]))
            dotWidth = 10 + text.size().width
        }
        text.append(NSAttributedString(string: content.name, attributes: [.font: font, .foregroundColor: SpaceColor.text(on: content.color)]))
        let label = NSTextField(labelWithAttributedString: text)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()

        let barHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
        let textWidth = min(label.frame.width, 280)
        let size = NSSize(width: textWidth + 20, height: 18)
        label.frame = NSRect(x: 10, y: (size.height - label.frame.height) / 2,
                             width: textWidth, height: label.frame.height)

        // Riuso la stessa vista: il popover è agganciato qui e si chiuderebbe se la sostituissi
        let background = panel.contentView as? Pill ?? Pill(frame: NSRect(origin: .zero, size: size))
        background.subviews.forEach { $0.removeFromSuperview() }
        background.wantsLayer = true
        background.layer?.backgroundColor = SpaceColor.background(content.color).cgColor
        background.layer?.cornerRadius = size.height / 2
        background.addSubview(label)
        background.dotWidth = dotWidth
        background.onUpdate = { [weak self] in self?.onUpdate(space, screen) }
        background.onEdit = { [weak self, weak background] in
            if let background { self?.onEdit(space, background) }
        }
        if panel.contentView !== background { panel.contentView = background }
        panel.setFrame(NSRect(x: (screen.frame.midX - size.width / 2).rounded(),
                              y: (screen.frame.maxY - barHeight / 2 - size.height / 2).rounded(),
                              width: size.width, height: size.height), display: true)
    }
}
