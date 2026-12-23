// Spaceport — macOS 桌面(Space)布局工具
//
// · 把当前桌面的窗口布局（App、位置、浏览器标签页、终端目录）存成模板
// · 在任意桌面一键套用模板
// · 切换到一个新建的桌面时，自动套用默认模板
// · 给桌面起名字，显示在菜单栏上
//
// 编译: 见 install.sh（需要 Xcode Command Line Tools）

import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = TemplateStore.shared
    /// 已经"见过"的桌面。切换到一个没见过的桌面 = 新桌面
    private var seenSpaces = Set<UInt64>()
    private var paused = false
    private var statusItem: NSStatusItem?
    private let overlay = NameOverlay()
    /// Spazi diversi dal loro salvataggio
    private var changedSpaces = Set<String>()
    /// Conferma mostrata per un attimo dopo l'aggiornamento
    private var confirmedSpace: String?
    private var checkTimer: Timer?
    private var emptyTimer: Timer?
    private var emptySpaces = EmptySpaceTracker()
    private let missionControl = MissionControl()
    private let manager = ManagerWindow()
    private let tagPopover = TagPopover()
    private let switcher = SpaceSwitcher()
    private var server: ControlServer?
    /// Ultimo spazio in cui ti sei fermato e quello prima, per tornare indietro da Raycast
    private var settledSpace: String?
    private var previousSpace: String?
    private var pauseChecksUntil = Date.distantPast
    private var overlayHidden: Bool {
        get { UserDefaults.standard.bool(forKey: "overlayHidden") }
        set { UserDefaults.standard.set(newValue, forKey: "overlayHidden") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        seenSpaces = Spaces.userSpaces()
        seenSpaces.insert(Spaces.active())
        log("Spaceport avviato: \(seenSpaces.count) spazi, salvataggi in \(store.fileURL.path)")

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(spaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        // 在两块显示器之间切换焦点时，当前桌面也会变
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(updateStatusTitle),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(updateStatusTitle),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        setUpStatusItem()
        setUpOverlay()
        updateStatusTitle()
        missionControl.nameForSpace = { [weak self] in self?.store.spaceName(forKey: $0) }
        missionControl.colorForSpace = { [weak self] in self?.store.spaceColor(forKey: $0) }
        setUpManager()
        setUpServer()
        missionControl.onChange = { [weak self] open in
            if open { self?.tagPopover.close() }
            self?.overlay.isConcealed = open
        }
        if !AX.isTrusted(prompt: true) {
            log("Per i nomi in Mission Control serve il permesso Accessibilità")
        }
        missionControl.observeIfNeeded()
        let timer = Timer.scheduledTimer(withTimeInterval: Config.checkInterval, repeats: true) { [weak self] _ in
            self?.checkForChanges()
        }
        timer.tolerance = 1
        checkTimer = timer
        let empty = Timer.scheduledTimer(withTimeInterval: Config.emptyCheckInterval, repeats: true) { [weak self] _ in
            self?.missionControl.observeIfNeeded()
            self?.forgetEmptySpaces()
        }
        empty.tolerance = 0.2
        emptyTimer = empty
    }

    // MARK: - 新桌面检测

    @objc private func spaceDidChange() {
        updateStatusTitle()
        // 防抖：切换动画期间可能连续触发多次
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(checkActiveSpace), object: nil)
        perform(#selector(checkActiveSpace), with: nil, afterDelay: Config.settleDelay)
    }

    // MARK: - Modifiche rispetto al salvataggio

    private func currentSpaces() -> [(key: String, screen: NSScreen)] {
        Spaces.currentSpacePerDisplay().compactMap { current in
            let only = NSScreen.screens.count == 1 ? NSScreen.screens.first : nil
            guard let screen = current.screen ?? only else { return nil }
            return (Spaces.persistentKey(for: current.spaceID), screen)
        }
    }

    private func isCurrent(_ key: String) -> Bool {
        currentSpaces().contains { $0.key == key }
    }

    /// Uno spazio in cui hai chiuso tutto torna senza nome, come se non l'avessi mai usato
    private func forgetEmptySpaces() {
        guard !Restore.isBusy, !missionControl.isOpen, WindowState.sessionIsActive else { return }
        let spaces = currentSpaces()
        emptySpaces.keepReadings(of: Set(spaces.map(\.key)))
        for (key, screen) in spaces {
            let windows = WindowList.onCurrentSpace(on: screen)
            guard emptySpaces.allClosed(space: key, windows: windows, stillThere: WindowState.anyStillThere),
                  isCurrent(key), store.isTagged(key) else { continue }
            log("Spazio «\(store.spaceName(forKey: key) ?? key)» svuotato: tolgo il nome, il salvataggio resta")
            store.forgetSpace(key)
            changedSpaces.remove(key)
            updateStatusTitle()
        }
    }

    private func checkForChanges() {
        guard !Restore.isBusy, !missionControl.isOpen, Date() >= pauseChecksUntil else { return }
        // Nessun controllo se il Mac è inattivo da due minuti
        if let anyInput = CGEventType(rawValue: ~0),
           CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput) > 120 { return }

        var changed = changedSpaces
        for (key, screen) in currentSpaces() {
            guard let saved = store.linkedTemplate(forKey: key) else { changed.remove(key); continue }
            guard let now = Capture.currentSpace(on: screen) else { continue }
            guard now.complete else {
                pauseChecksUntil = Date().addingTimeInterval(60) // app occupata o permesso mancante
                continue
            }
            guard isCurrent(key) else { continue } // hai cambiato spazio durante la lettura
            // Uno spazio vuoto non è una modifica da salvare: probabilmente hai chiuso il progetto
            if now.windows.isEmpty || saved.hasSameContent(as: now.windows) {
                changed.remove(key)
            } else {
                changed.insert(key)
            }
        }
        if changed != changedSpaces {
            changedSpaces = changed
            updateStatusTitle()
        }
    }

    /// Aggiorna il salvataggio collegato allo spazio con quello che c'è ora
    private func updateSaved(key: String, screen: NSScreen) {
        if let error = tryUpdateSaved(key: key, screen: screen) {
            showMessage(L("未更新", "Non ho aggiornato il salvataggio"), info: error)
        }
    }

    /// Restituisce l'errore, oppure nil se è andata bene
    private func tryUpdateSaved(key: String, screen: NSScreen) -> String? {
        guard !Restore.isBusy else { return "È in corso un ripristino." }
        guard isCurrent(key) else { return "Hai cambiato spazio." }
        guard let saved = store.linkedTemplate(forKey: key) else { return "Questo spazio non ha un salvataggio." }
        guard let now = Capture.currentSpace(on: screen), isCurrent(key), !now.windows.isEmpty else {
            return "Non ci sono finestre da salvare."
        }
        guard now.complete else { return Self.incompleteError }
        store.update(named: saved.name, windows: now.windows)
        store.link(saved.name, toKey: key)
        log("Aggiornato «\(saved.name)»: \(now.windows.count) finestre")
        changedSpaces.remove(key)
        confirmedSpace = key
        updateStatusTitle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.confirmedSpace = nil
            self?.updateStatusTitle()
        }
        return nil
    }

    private static let incompleteError = "Un'app non ha risposto. Il salvataggio precedente è intatto. Riprova, oppure controlla che Spaceport sia attivo in Privacy e sicurezza → Accessibilità e Automazione."

    @objc private func updateFromMenu() {
        let mouse = Geometry.screenUnderMouse()
        guard let current = currentSpaces().first(where: { $0.screen.frame == mouse?.frame }) else { return }
        updateSaved(key: current.key, screen: current.screen)
    }

    @objc private func undoUpdate(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        store.undoUpdate(named: name)
        log("Annullato l'ultimo aggiornamento di «\(name)»")
        checkForChanges()
    }

    @objc private func checkActiveSpace() {
        updateOverlay(settled: true)
        rememberSpace()
        defer { checkForChanges() }
        seenSpaces.formIntersection(Spaces.userSpaces()) // 删掉的桌面不再记着

        // 多显示器时每块屏幕各有当前桌面，逐个看有没有没见过的
        let newSpaces = Spaces.currentSpacePerDisplay().filter { !seenSpaces.contains($0.spaceID) }
        newSpaces.forEach { seenSpaces.insert($0.spaceID) }
        guard let target = newSpaces.first, !paused, !Restore.isBusy else { return }

        store.reload()
        guard let template = store.newSpaceTemplate else { return }
        let screen = target.screen ?? Geometry.screenUnderMouse()
        if Config.requireEmptySpace && !WindowList.currentSpaceIsEmpty(on: screen) {
            log("Il nuovo spazio \(target.spaceID) contiene già finestre, lo salto")
            return
        }
        log("Nuovo spazio \(target.spaceID) (\(screen?.localizedName ?? "monitor sconosciuto"))")
        Restore.apply(template, on: screen)
    }

    // MARK: - 菜单栏

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: "Spaceport") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "⧉"
        }
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self // 每次打开时重建，模板列表总是最新的
        menu.autoenablesItems = false
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        store.reload()
        menu.removeAllItems()
        let names = store.templates.map(\.name)

        let currentName = spaceName(on: Geometry.screenUnderMouse())
        let header = NSMenuItem(title: L("当前桌面：\(currentName ?? "未命名")", "Spazio: \(currentName ?? "senza nome")"), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(item(L("重命名当前桌面…", "Rinomina questo spazio…"), #selector(renameCurrentSpace)))
        if currentName != nil, let key = spaceKey(on: Geometry.screenUnderMouse()) {
            menu.addItem(submenu(L("颜色", "Colore"), colorMenu(selected: store.spaceColor(forKey: key)), enabled: true))
        }
        menu.addItem(item(L("管理桌面…", "Gestisci spazi…"), #selector(openManager)))
        menu.addItem(.separator())

        menu.addItem(item(L("保存当前桌面为模板…", "Salva questo spazio…"), #selector(saveCurrentSpace)))

        if let key = spaceKey(on: Geometry.screenUnderMouse()), let saved = store.linkedTemplate(forKey: key) {
            menu.addItem(item(L("更新「\(saved.name)」", "Aggiorna «\(saved.name)»"), #selector(updateFromMenu)))
            if store.canUndoUpdate(named: saved.name) {
                menu.addItem(item(L("撤销上次更新", "Annulla l'ultimo aggiornamento"), #selector(undoUpdate(_:)), represented: saved.name))
            }
        }

        // 套用
        let applyMenu = NSMenu()
        for name in names {
            applyMenu.addItem(item(name, #selector(applyTemplate(_:)), represented: name))
        }
        menu.addItem(submenu(L("套用到当前桌面", "Ripristina qui"), applyMenu, enabled: !names.isEmpty))

        // 新桌面默认模板
        let defaultMenu = NSMenu()
        for name in names {
            let i = item(name, #selector(chooseNewSpaceTemplate(_:)), represented: name)
            i.state = store.newSpaceTemplateName == name ? .on : .off
            defaultMenu.addItem(i)
        }
        defaultMenu.addItem(.separator())
        let none = item(L("不自动套用", "Nessuno"), #selector(chooseNewSpaceTemplate(_:)))
        none.state = store.newSpaceTemplate == nil ? .on : .off
        defaultMenu.addItem(none)
        menu.addItem(submenu(L("新桌面自动套用", "Apri nei nuovi spazi"), defaultMenu, enabled: true))

        // 删除
        let deleteMenu = NSMenu()
        for name in names {
            deleteMenu.addItem(item(name, #selector(deleteTemplate(_:)), represented: name))
        }
        menu.addItem(submenu(L("删除模板", "Elimina salvataggio"), deleteMenu, enabled: !names.isEmpty))

        menu.addItem(.separator())
        let overlayItem = item(L("在菜单栏中央显示名字", "Mostra il nome al centro della barra"), #selector(toggleOverlay))
        overlayItem.state = overlayHidden ? .off : .on
        menu.addItem(overlayItem)
        menu.addItem(item(paused ? L("恢复自动套用", "Riprendi apertura automatica") : L("暂停自动套用", "Sospendi apertura automatica"), #selector(togglePause)))
        menu.addItem(item(L("打开模板文件夹", "Apri la cartella dei salvataggi"), #selector(openTemplateFolder)))
        menu.addItem(.separator())
        menu.addItem(item(L("关于 Spaceport \(Config.version)", "Informazioni su Spaceport \(Config.version)"), #selector(openHomepage)))
        menu.addItem(item(L("退出 Spaceport", "Esci da Spaceport"), #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, represented: String? = nil, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = self
        i.representedObject = represented
        return i
    }

    private func submenu(_ title: String, _ sub: NSMenu, enabled: Bool) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        i.submenu = sub
        i.isEnabled = enabled
        return i
    }

    // MARK: - 桌面名字

    private func spaceKey(on screen: NSScreen?) -> String? {
        Spaces.currentSpace(on: screen).map(Spaces.persistentKey(for:))
    }

    private func spaceName(on screen: NSScreen?) -> String? {
        spaceKey(on: screen).flatMap(store.spaceName(forKey:))
    }

    /// 菜单栏图标旁边显示当前桌面的名字
    @objc private func updateStatusTitle() {
        updateOverlay()
        manager.refreshIfNeeded()
        guard let button = statusItem?.button else { return }
        // Con l'etichetta al centro basta l'icona: la barra dei menu è già piena
        let mark = spaceKey(on: nil).map(changedSpaces.contains) == true ? "● " : ""
        let name = overlayHidden ? spaceName(on: nil).map { mark + $0 } : nil
        if button.image == nil {
            button.title = name.map { "⧉ \($0)" } ?? "⧉"
        } else {
            button.title = name.map { " \($0)" } ?? ""
            button.imagePosition = name == nil ? .imageOnly : .imageLeading
        }
    }

    private func updateOverlay(settled: Bool = false) {
        guard !overlayHidden else { return overlay.hide() }
        var current: [(space: String, screen: NSScreen)] = []
        for item in Spaces.currentSpacePerDisplay() {
            let key = Spaces.persistentKey(for: item.spaceID)
            let screens = item.screen.map { [$0] } ?? NSScreen.screens
            current += screens.map { (space: key, screen: $0) }
        }
        overlay.refresh(current: current, existing: Spaces.allKeys(), settled: settled)
    }

    private func setUpOverlay() {
        overlay.content = { [weak self] key in
            guard let self, let name = self.store.spaceName(forKey: key) else { return nil }
            return NameOverlay.Content(name: self.confirmedSpace == key ? L("已更新", "✓ Aggiornato") : name,
                                       changed: self.changedSpaces.contains(key),
                                       color: self.store.spaceColor(forKey: key))
        }
        overlay.onEdit = { [weak self] key, anchor in
            DispatchQueue.main.async {
                guard let self, let name = self.store.spaceName(forKey: key) else { return }
                self.tagPopover.toggle(space: key, name: name, color: self.store.spaceColor(forKey: key), from: anchor)
            }
        }
        tagPopover.onRename = { [weak self] key, name in
            self?.store.setSpaceName(name, forKey: key)
            self?.updateStatusTitle()
        }
        tagPopover.onRecolor = { [weak self] key, hex in
            self?.store.setSpaceColor(hex, forKey: key)
            self?.updateStatusTitle()
        }
        overlay.onUpdate = { [weak self] key, screen in
            DispatchQueue.main.async { self?.updateSaved(key: key, screen: screen) }
        }
    }

    // MARK: - Raycast

    private func setUpServer() {
        switcher.pressInMissionControl = { [weak self] in self?.missionControl.press(space: $0) ?? false }
        rememberSpace()
        let server = ControlServer(path: store.folderURL.appendingPathComponent("spaceport.sock").path) { [weak self] request, reply in
            guard let self else { return reply(.failure("Spaceport si sta chiudendo")) }
            guard request.detached == true else { return self.handle(request, reply: reply) }
            reply(ControlResponse())
            // Il tempo di chiudere la finestra di Raycast
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self.handle(request) { response in
                    // L'estensione potrebbe non esserci più: gli avvisi li mostra l'app
                    if let error = response.error {
                        log("Raycast, \(request.action): \(error)")
                        self.showMessage("Spaceport", info: error)
                    } else if request.action == "restore", let message = response.message {
                        self.showMessage("Ripristino incompleto", info: message)
                    }
                }
            }
        }
        if !server.start() { log("Canale per Raycast non disponibile") }
        self.server = server
    }

    private func rememberSpace() {
        guard let screen = Geometry.screenUnderMouse(), let key = Spaces.currentKey(on: screen), key != settledSpace else { return }
        previousSpace = settledSpace
        settledSpace = key
    }

    private func handle(_ request: ControlRequest, reply: @escaping (ControlResponse) -> Void) {
        store.reload()
        func done(_ message: String? = nil) {
            updateStatusTitle()
            reply(ControlResponse(message: message))
        }
        let name = request.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if request.action != "list" { log("Raycast: \(request.action)") }

        switch request.action {
        case "list":
            reply(listResponse())

        case "switch", "previous":
            guard let key = request.action == "switch" ? request.key : previousSpace else {
                return reply(.failure("Nessuno spazio precedente"))
            }
            switcher.go(to: key) { error in
                reply(error.map { .failure($0) } ?? ControlResponse(message: self.store.spaceName(forKey: key)))
            }

        case "renameSpace":
            guard let key = request.key, let name, Spaces.allKeys().contains(key) else { return reply(.failure("Lo spazio non esiste più")) }
            store.setSpaceName(name.isEmpty ? nil : name, forKey: key)
            done()

        case "colorSpace":
            guard let key = request.key, Spaces.allKeys().contains(key) else { return reply(.failure("Lo spazio non esiste più")) }
            if let color = request.color, SpaceColor.components(color) == nil { return reply(.failure("Colore non valido")) }
            store.setSpaceColor(request.color, forKey: key)
            done()

        case "save":
            save(name: name, overwrite: request.overwrite ?? false, reply: reply)

        case "restore":
            guard !Restore.isBusy else { return reply(.failure("È già in corso un ripristino")) }
            guard let name, let skipped = performRestore(named: name) else { return reply(.failure("Il salvataggio non esiste più")) }
            done(skipped.isEmpty ? nil : "Da spostare a mano: " + skipped.joined(separator: ", "))

        case "renameSave":
            guard let old = request.name, let new = request.newName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  store.renameTemplate(old, to: new) else { return reply(.failure("Nome vuoto o già usato")) }
            done()

        case "deleteSave":
            guard let name = request.name, store.template(named: name) != nil else { return reply(.failure("Il salvataggio non esiste più")) }
            store.delete(named: name)
            done()

        default:
            reply(.failure("Azione sconosciuta: aggiorna Spaceport"))
        }
    }

    /// Senza nome aggiorna il salvataggio dello spazio, o usa il nome dello spazio
    private func save(name: String?, overwrite: Bool, reply: (ControlResponse) -> Void) {
        guard !Restore.isBusy else { return reply(.failure("È in corso un ripristino")) }
        guard let screen = Geometry.screenUnderMouse(), let key = spaceKey(on: screen) else {
            return reply(.failure("Questo spazio non si può salvare"))
        }
        let linked = store.linkedTemplate(forKey: key)?.name
        guard let target = (name.flatMap { $0.isEmpty ? nil : $0 }) ?? linked ?? store.spaceName(forKey: key) else {
            return reply(.failure("Lo spazio non ha un nome: scrivine uno", code: "nameRequired"))
        }
        if target != linked, store.template(named: target) != nil, !overwrite {
            return reply(.failure("Esiste già un salvataggio «\(target)»", code: "exists"))
        }
        guard let now = Capture.currentSpace(on: screen), !now.windows.isEmpty, spaceKey(on: screen) == key else {
            return reply(.failure("Non ci sono finestre da salvare"))
        }
        guard now.complete else { return reply(.failure(Self.incompleteError)) }
        storeSave(name: target, windows: now.windows, on: screen)
        reply(ControlResponse(message: target))
    }

    private func listResponse() -> ControlResponse {
        ControlResponse(
            spaces: Spaces.numbered().map { space in
                ControlResponse.Space(key: space.key, number: space.number, isCurrent: space.isCurrent,
                                      isPrevious: space.key == previousSpace && !space.isCurrent,
                                      name: store.spaceName(forKey: space.key), color: store.spaceColor(forKey: space.key),
                                      saved: store.linkedTemplate(forKey: space.key)?.name,
                                      changed: changedSpaces.contains(space.key))
            },
            saves: store.templates.map {
                ControlResponse.Save(name: $0.name, summary: ManagerWindow.summary($0.windows), color: $0.color)
            },
            palette: SpaceColor.palette.map { ControlResponse.PaletteColor(name: $0.name, hex: $0.hex) })
    }

    // MARK: - Gestione spazi

    private func setUpManager() {
        ManagerWindow.installEditMenu()
        manager.data = { [weak self] in
            guard let self else { return ManagerWindow.Data(spaces: [], saves: []) }
            return ManagerWindow.Data(
                spaces: Spaces.numbered().map { space in
                    ManagerWindow.SpaceRow(key: space.key, number: space.number, isCurrent: space.isCurrent,
                                           name: self.store.spaceName(forKey: space.key),
                                           color: self.store.spaceColor(forKey: space.key),
                                           saved: self.store.linkedTemplate(forKey: space.key)?.name,
                                           changed: self.changedSpaces.contains(space.key))
                },
                saves: self.store.templates.map {
                    ManagerWindow.SaveRow(name: $0.name, summary: ManagerWindow.summary($0.windows))
                })
        }
        manager.renameSpace = { [weak self] key, name in
            self?.store.setSpaceName(name.isEmpty ? nil : name, forKey: key)
            self?.updateStatusTitle()
        }
        manager.recolorSpace = { [weak self] key, hex in
            self?.store.setSpaceColor(hex, forKey: key)
            self?.updateOverlay()
        }
        manager.renameSave = { [weak self] old, new in self?.store.renameTemplate(old, to: new) ?? false }
        manager.restoreSave = { [weak self] in self?.restore(named: $0) }
        manager.deleteSave = { [weak self] in self?.confirmDelete($0) }
    }

    @objc private func openManager() {
        store.reload()
        manager.show()
    }

    @objc private func chooseColor(_ sender: NSMenuItem) {
        guard let key = spaceKey(on: Geometry.screenUnderMouse()) else { return }
        store.setSpaceColor(sender.representedObject as? String, forKey: key)
        updateStatusTitle()
    }

    private func colorMenu(selected: String?) -> NSMenu {
        let menu = NSMenu()
        let system = item(L("系统颜色", "Colore di sistema"), #selector(chooseColor(_:)))
        system.image = SpaceColor.swatch(nil)
        system.state = selected == nil ? .on : .off
        menu.addItem(system)
        for color in SpaceColor.palette {
            let i = item(color.name, #selector(chooseColor(_:)), represented: color.hex)
            i.image = SpaceColor.swatch(color.hex)
            i.state = selected == color.hex ? .on : .off
            menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(item(L("其他…", "Altro colore…"), #selector(openManager)))
        return menu
    }

    @objc private func toggleOverlay() {
        overlayHidden.toggle()
        updateStatusTitle()
    }

    /// 套用模板时，如果这个桌面还没名字，就用模板名
    private func nameSpaceIfUnnamed(on screen: NSScreen?, as name: String) {
        guard let key = spaceKey(on: screen), store.spaceName(forKey: key) == nil else { return }
        store.setSpaceName(name, forKey: key)
        updateStatusTitle()
    }

    @objc private func renameCurrentSpace() {
        // 鼠标所在的显示器（你点菜单栏的那块）上的当前桌面
        let screen = Geometry.screenUnderMouse()
        guard let key = spaceKey(on: screen) else { return }
        guard let input = askForText(
            title: L("重命名当前桌面", "Rinomina questo spazio"),
            info: L("名字会显示在菜单栏图标旁边。留空并确定可清除名字。",
                    "Il nome compare nella barra dei menu. Lascia vuoto per toglierlo."),
            defaultValue: store.spaceName(forKey: key) ?? "",
            placeholder: L("桌面名字", "Nome dello spazio"),
            button: L("确定", "OK"),
            allowEmpty: true
        ) else { return }
        store.setSpaceName(input.isEmpty ? nil : input, forKey: key)
        updateStatusTitle()
        log(input.isEmpty ? "Nome dello spazio tolto" : "Spazio rinominato «\(input)»")
    }

    // MARK: - 动作

    @objc private func saveCurrentSpace() {
        // 先拍快照，再弹窗（否则弹窗本身会被拍进去）
        guard let captured = Capture.currentSpace() else { return }
        let (screen, windows) = (captured.screen, captured.windows)
        guard !windows.isEmpty else {
            showMessage(L("「\(screen.localizedName)」上的当前桌面没有可以保存的窗口",
                          "Nessuna finestra da salvare in questo spazio (\(screen.localizedName))."))
            return
        }

        let warning = captured.complete ? "" : L("", "\n\nAttenzione: un'app non ha risposto, mancano link, cartelle o documenti.")
        let summary = windows.reversed().map { w -> String in
            var line = "• \(w.appName)"
            if let urls = w.urls, !urls.isEmpty { line += L("（\(urls.count) 个标签页）", " (\(urls.count) pannelli)") }
            for tab in w.terminalTabs ?? [TerminalTab(directory: w.directory)] {
                let path = tab.directory.map { ($0 as NSString).abbreviatingWithTildeInPath }
                let detail = [path, tab.ssh].compactMap { $0 }.joined(separator: " → ")
                if !detail.isEmpty { line += "\n     \(detail)" }
            }
            for path in w.targets { line += "\n     \((path as NSString).abbreviatingWithTildeInPath)" }
            return line
        }.joined(separator: "\n")

        guard let name = askForName(
            info: L("将保存显示器「\(screen.localizedName)」上的 \(windows.count) 个窗口：\n\(summary)\n\n同名模板会被覆盖。",
                    "Finestre da salvare: \(windows.count)\n\(summary)\n\nUn salvataggio con lo stesso nome viene sostituito.\(warning)"),
            defaultName: spaceName(on: screen) ?? L("布局 \(store.templates.count + 1)", "Progetto \(store.templates.count + 1)")
        ) else { return }

        storeSave(name: name, windows: windows, on: screen)
    }

    private func storeSave(name: String, windows: [WindowEntry], on screen: NSScreen) {
        let color = spaceKey(on: screen).flatMap(store.spaceColor(forKey:)) ?? store.template(named: name)?.color
        if store.template(named: name) != nil {
            store.update(named: name, windows: windows) // tiene la versione precedente per l'annullamento
        } else {
            store.upsert(Template(name: name, windows: windows, color: color))
        }
        nameSpaceIfUnnamed(on: screen, as: name)
        if let key = spaceKey(on: screen) {
            store.link(name, toKey: key)
            store.setSpaceColor(color, forKey: key)
            changedSpaces.remove(key)
            updateStatusTitle()
        }
        log("Salvato «\(name)»: \(windows.count) finestre")
    }

    @objc private func applyTemplate(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { restore(named: name) }
    }

    private func restore(named name: String) {
        let skipped = performRestore(named: name) ?? []
        if !skipped.isEmpty {
            showMessage(L("未能在此桌面打开：", "Non ho potuto aprire qui: ") + skipped.joined(separator: ", "),
                        info: L("", "Le app a finestra singola già aperte in un altro spazio vanno spostate a mano da Mission Control. Se manca un permesso, controlla Privacy e sicurezza → Accessibilità e Automazione."))
        }
    }

    /// Restituisce le app non aperte; nil se il salvataggio non esiste
    private func performRestore(named name: String) -> [String]? {
        guard let template = store.template(named: name) else { return nil }
        let screen = Geometry.screenUnderMouse()
        let skipped = Restore.apply(template, on: screen)
        // Se lo spazio appartiene già a un altro progetto, il collegamento resta quello
        if let key = spaceKey(on: screen), store.linkedTemplate(forKey: key) == nil {
            store.link(template.name, toKey: key)
        }
        // Uno spazio senza nome prende anche il colore del salvataggio
        if let key = spaceKey(on: screen), store.spaceName(forKey: key) == nil {
            store.setSpaceColor(template.color, forKey: key)
        }
        nameSpaceIfUnnamed(on: screen, as: template.name)
        updateStatusTitle()
        return skipped
    }

    @objc private func chooseNewSpaceTemplate(_ sender: NSMenuItem) {
        store.setNewSpaceTemplate(sender.representedObject as? String)
    }

    @objc private func deleteTemplate(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { confirmDelete(name) }
    }

    private func confirmDelete(_ name: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L("删除模板「\(name)」？", "Eliminare il salvataggio «\(name)»?")
        alert.informativeText = L("删除后无法恢复。", "Non si può annullare.")
        alert.addButton(withTitle: L("删除", "Elimina"))
        alert.addButton(withTitle: L("取消", "Annulla"))
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn {
            store.delete(named: name)
        }
    }

    @objc private func togglePause() {
        paused.toggle()
        log(paused ? "Apertura automatica sospesa" : "Apertura automatica ripresa")
    }

    @objc private func openTemplateFolder() {
        NSWorkspace.shared.open(store.folderURL)
    }

    @objc private func openHomepage() {
        if let url = URL(string: Config.homepage) { NSWorkspace.shared.open(url) }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 弹窗

    private func askForName(info: String, defaultName: String) -> String? {
        askForText(title: L("保存当前桌面为模板", "Salva questo spazio"), info: info,
                   defaultValue: defaultName, placeholder: L("模板名称", "Nome del salvataggio"),
                   button: L("保存", "Salva"), allowEmpty: false)
    }

    /// 弹一个带输入框的对话框；取消返回 nil
    private func askForText(title: String, info: String, defaultValue: String,
                            placeholder: String, button: String, allowEmpty: Bool) -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: L("取消", "Annulla"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty && !allowEmpty ? nil : text
    }

    private func showMessage(_ text: String, info: String = "") {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = text
        alert.informativeText = info
        alert.runModal()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // 不显示 Dock 图标，只有菜单栏图标
app.run()
