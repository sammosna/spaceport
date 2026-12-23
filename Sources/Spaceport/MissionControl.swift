import Cocoa

/// Segue l'apertura di Mission Control e mostra i nomi sotto agli spazi nella barra in alto.
/// Il Dock notifica apertura e chiusura tramite Accessibilità (come fa yabai), e da lì si leggono
/// anche le posizioni reali dei pulsanti, sia con la barra compatta sia con le miniature.
final class MissionControl {
    var nameForSpace: (String) -> String? = { _ in nil }
    var colorForSpace: (String) -> String? = { _ in nil }
    /// Vero quando l'etichetta dello spazio va nascosta
    var onChange: (Bool) -> Void = { _ in }
    private(set) var isOpen = false
    private let signals = MissionControlSignals()
    private var concealed = false
    private var watchTimer: Timer?

    private var observer: AXObserver?
    private var dock: AXUIElement?
    private var dockPID: pid_t = 0
    private var timer: Timer?
    private var sawBar = false
    private var missedReadings = 0
    private var panels: [NSPanel] = []
    private var shown: [Label] = []
    private var readiness = BarReadiness()

    struct Button: Equatable {
        let name: String?
        /// Origine in alto a sinistra
        let frame: CGRect
        var color: String?
    }

    struct Label: Equatable {
        let name: String
        /// Centro orizzontale, bordo superiore e larghezza massima dell'etichetta
        let midX: CGFloat
        let top: CGFloat
        let maxWidth: CGFloat
        var color: String?
    }

    // MARK: Apertura e chiusura

    /// Da richiamare ogni tanto: si aggancia quando arriva il permesso o se il Dock si riavvia
    func observeIfNeeded() {
        guard AX.isTrusted(prompt: false),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              app.processIdentifier != dockPID else { return }
        let pid = app.processIdentifier
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.25)

        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, context in
            guard let context else { return }
            let me = Unmanaged<MissionControl>.fromOpaque(context).takeUnretainedValue()
            if (notification as String) == "AXExposeExit" {
                me.close()
            } else {
                me.open()
                me.readiness.announce()
            }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in ["AXExposeShowAllWindows", "AXExposeShowFrontWindows", "AXExposeExit"] {
            let result = AXObserverAddNotification(created, element, name as CFString, context)
            if result != .success { log("Mission Control: notifica \(name) non disponibile") }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        dock = element
        dockPID = pid
        signals.onStart = { [weak self] in self?.animationStarted() }
        signals.start()
        log("Mission Control: collegato al Dock")
    }

    private func setConcealed(_ value: Bool) {
        guard value != concealed else { return }
        concealed = value
        onChange(value)
    }

    /// L'animazione è appena cominciata: nascondo subito l'etichetta, poi verifico che si apra davvero
    private func animationStarted() {
        if isOpen { readiness.closingStarted() }
        guard !isOpen, watchTimer == nil else { return }
        setConcealed(true)
        let started = Date()
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.isOpen { return self.stopWatching() }
            if self.readBars() != nil {
                self.open()
            } else if Date().timeIntervalSince(started) > 0.5, !self.signals.isSwiping, !Self.dockCoversScreen() {
                // Gesto annullato: rimetto l'etichetta
                self.stopWatching()
                self.setConcealed(false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    private func stopWatching() {
        watchTimer?.invalidate()
        watchTimer = nil
    }

    /// Mentre Mission Control è visibile il Dock tiene una finestra al livello 18 (stesso controllo di yabai)
    private static func dockCoversScreen() -> Bool {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return info.contains {
            ($0[kCGWindowOwnerName as String] as? String) == "Dock"
                && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 18
        }
    }

    private func open() {
        guard !isOpen else { return }
        isOpen = true
        sawBar = false
        missedReadings = 0
        readiness = BarReadiness(opened: Date())
        stopWatching()
        setConcealed(true)
        // La barra si muove e si espande: seguo i pulsanti finché resta aperta
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func close() {
        stopWatching()
        isOpen = false
        timer?.invalidate()
        timer = nil
        show([])
        setConcealed(false)
    }

    private func tick() {
        guard let bars = readBars() else {
            // Se la barra c'era ed è sparita senza notifica, considero chiuso Mission Control
            missedReadings += 1
            // Una lettura saltata mentre il Dock è occupato non deve far lampeggiare i nomi
            if missedReadings > 5 { show([]) }
            if sawBar, missedReadings > 15 { close() }
            return
        }
        sawBar = true
        missedReadings = 0
        let labels = bars.flatMap { Self.layout($0.buttons, screen: $0.screen) }
        // Durante l'animazione il Dock dà già le posizioni finali: aspetto che la barra sia ferma
        let ready = readiness.isReady(labels, swiping: signals.isSwiping, lastSwipeEnd: signals.lastSwipeEnd)
        show(ready ? labels : [])
    }

    // MARK: Posizioni

    /// Pulsanti degli spazi per ogni monitor, con l'identificativo dello spazio; nil se Mission Control è chiuso
    private func spaceButtons() -> [(screen: NSScreen, items: [(element: AXUIElement, key: String)])]? {
        guard let dock, let root = AX.child(dock, identifier: "mc") else { return nil }
        var result: [(screen: NSScreen, items: [(element: AXUIElement, key: String)])] = []
        for display in AX.children(root) {
            guard let number: Int = AX.attribute(display, "AXDisplayID"),
                  let screen = NSScreen.screens.first(where: {
                      ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue == number
                  }),
                  let bar = AX.child(display, identifier: "mc.spaces"),
                  let list = AX.child(bar, identifier: "mc.spaces.list") else { continue }
            let elements = AX.children(list)
            let keys = Spaces.orderedKeys(on: screen)
            // Mentre crei o elimini uno spazio i due elenchi possono non coincidere: meglio nessun nome che uno sbagliato
            guard elements.count == keys.count else { continue }
            result.append((screen, zip(elements, keys).map { (element: $0, key: $1) }))
        }
        return result
    }

    func press(space key: String) -> Bool {
        guard let item = spaceButtons()?.flatMap(\.items).first(where: { $0.key == key }) else { return false }
        return AXUIElementPerformAction(item.element, kAXPressAction as CFString) == .success
    }

    private func readBars() -> [(buttons: [Button], screen: CGRect)]? {
        spaceButtons()?.map { screen, items in
            let buttons = items.compactMap { element, key in
                AX.frame(element).map { Button(name: nameForSpace(key), frame: $0, color: colorForSpace(key)) }
            }
            let f = screen.frame
            return (buttons, CGRect(x: f.minX, y: Geometry.primaryHeight - f.maxY, width: f.width, height: f.height))
        }
    }

    static func layout(_ buttons: [Button], screen: CGRect) -> [Label] {
        let sorted = buttons.sorted { $0.frame.midX < $1.frame.midX }
        return sorted.enumerated().compactMap { i, button in
            guard let name = button.name, button.frame.width > 0,
                  button.frame.midX > screen.minX, button.frame.midX < screen.maxX else { return nil }
            let neighbours = [i - 1, i + 1].filter(sorted.indices.contains).map { sorted[$0] }
            let spacing = neighbours.map { abs($0.frame.midX - button.frame.midX) }.min() ?? 280
            // Accanto a uno spazio senza nome c'è posto anche per un'etichetta più larga del pulsante
            let crowded = neighbours.contains { $0.name != nil }
            return Label(name: name, midX: button.frame.midX,
                         top: max(button.frame.maxY + 2, screen.minY + 32), // sotto la barra compatta
                         maxWidth: min(spacing * (crowded ? 1 : 1.8) - 6, 280),
                         color: button.color)
        }
    }

    // MARK: Disegno

    private func show(_ labels: [Label]) {
        guard labels != shown else { return }
        let appearing = shown.isEmpty
        shown = labels
        guard !labels.isEmpty else { return fadeOut() }

        while panels.count < labels.count { panels.append(makePanel()) }
        for (i, panel) in panels.enumerated() {
            if i < labels.count {
                draw(labels[i], in: panel)
                panel.alphaValue = appearing ? 0 : 1
                panel.orderFrontRegardless()
            } else {
                panel.orderOut(nil)
            }
        }
        if appearing { animate(to: 1, duration: 0.08) }
    }

    private func fadeOut() {
        animate(to: 0, duration: 0.06) { [weak self] in
            guard let self, self.shown.isEmpty else { return } // nel frattempo sono ricomparsi
            self.panels.forEach { $0.orderOut(nil) }
        }
    }

    private func animate(to alpha: CGFloat, duration: TimeInterval, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            panels.forEach { $0.animator().alphaValue = alpha }
        }, completionHandler: then)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.level = .screenSaver // sopra Mission Control
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true // il clic arriva allo spazio sotto
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        return panel
    }

    private func draw(_ content: Label, in panel: NSPanel) {
        let label = NSTextField(labelWithString: content.name)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = SpaceColor.text(on: content.color)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingTail
        label.sizeToFit()
        let textWidth = max(min(label.frame.width, content.maxWidth - 14), 10)
        let size = NSSize(width: textWidth + 14, height: 17)
        label.frame = NSRect(x: 7, y: (size.height - label.frame.height) / 2,
                             width: textWidth, height: label.frame.height)

        let background = NSView(frame: NSRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.backgroundColor = SpaceColor.background(content.color).cgColor
        background.layer?.cornerRadius = size.height / 2
        background.addSubview(label)
        panel.contentView = background
        panel.setFrame(NSRect(x: (content.midX - size.width / 2).rounded(),
                              y: (Geometry.primaryHeight - content.top - size.height).rounded(),
                              width: size.width, height: size.height), display: true)
    }
}

/// Decide quando la barra degli spazi è ferma e tutta visibile.
/// Una volta visibili, i nomi si nascondono solo se la barra cambia forma o inizia un gesto di chiusura.
struct BarReadiness {
    private let opened: Date
    /// Quando il Dock ha notificato l'apertura; nil se non è ancora arrivata
    private(set) var announced: Date?
    private var settled = false
    private var closing = false
    private var last: [MissionControl.Label] = []
    private var stableSince = Date.distantPast

    init(opened: Date = .distantPast) { self.opened = opened }

    mutating func announce(at now: Date = Date()) {
        if announced == nil { announced = now }
    }

    mutating func closingStarted() { closing = true }

    mutating func isReady(_ labels: [MissionControl.Label], swiping: Bool, lastSwipeEnd: Date, now: Date = Date()) -> Bool {
        if !Self.isClose(labels, last) { stableSince = now }
        last = labels
        let still = now.timeIntervalSince(stableSince) >= Config.barStillDelay

        if closing {
            // Se si chiude davvero arriva la notifica del Dock; altrimenti il gesto è stato annullato
            guard !swiping, now.timeIntervalSince(lastSwipeEnd) >= Config.barCancelDelay else { return false }
            closing = false
        }
        if !settled {
            let delay = Config.barSettleDelay
            // Basta la notifica del Dock, oppure il doppio dell'attesa dall'apertura se tarda
            let elapsed = announced.map { now.timeIntervalSince($0) >= delay } == true
                || now.timeIntervalSince(opened) >= delay * 2
            settled = !swiping && elapsed && still && now.timeIntervalSince(lastSwipeEnd) >= delay
        }
        return settled && still
    }

    /// Spostamenti di pochi punti si seguono senza nascondere i nomi
    private static func isClose(_ a: [MissionControl.Label], _ b: [MissionControl.Label]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy {
            $0.name == $1.name && abs($0.midX - $1.midX) < 4 && abs($0.top - $1.top) < 4
        }
    }
}
