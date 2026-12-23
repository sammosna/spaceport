import Cocoa

/// 在当前桌面上套用一个模板
enum Restore {
    private(set) static var isBusy = false

    /// screen 为 nil 时套用到鼠标所在的显示器
    /// Restituisce i nomi delle app che non è riuscito ad aprire qui
    @discardableResult
    static func apply(_ template: Template, on targetScreen: NSScreen? = nil) -> [String] {
        guard !isBusy else { return [] }
        var skipped: [String] = []
        isBusy = true
        defer { isBusy = false }

        guard let screen = targetScreen ?? Geometry.screenUnderMouse() else { return [] }
        let area = Geometry.usableArea(of: screen)
        log("Ripristino «\(template.name)»: \(template.windows.count) finestre")

        // 普通 App 需要辅助功能权限；浏览器和 Terminal 用 AppleScript，不需要
        let needsAX = template.windows.contains { !isScriptable($0.bundleID) }
        let axOK = !needsAX || AX.isTrusted(prompt: true)
        if !axOK {
            log("Manca il permesso: Impostazioni di Sistema → Privacy e sicurezza → Accessibilità → Spaceport")
        }

        for entry in template.windows {
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.bundleID) != nil else {
                log("\(entry.appName) non è installata, la salto")
                skipped.append(entry.appName)
                continue
            }
            let rect = entry.frame.absolute(in: area)
            if Config.chromiumBrowsers.contains(entry.bundleID) {
                openBrowserWindow(entry, rect)
            } else if entry.bundleID == Config.terminalBundleID {
                openTerminalWindow(entry, rect)
            } else if entry.bundleID == Config.safariBundleID {
                if runAppleScript(safariScript(entry, rect)) == nil { skipped.append(entry.appName) }
            } else if entry.bundleID == Config.iTermBundleID {
                if runAppleScript(iTermScript(entry, rect)) == nil { skipped.append(entry.appName) }
            } else if !axOK || !openAppWindow(entry, rect, on: screen) {
                skipped.append(entry.appName)
            }
        }

        // 模板里最后一个窗口在最上层，把它的 App 切到前台
        if let last = template.windows.last,
           let app = NSRunningApplication.runningApplications(withBundleIdentifier: last.bundleID).first {
            app.activate(options: [])
        }
        log("Ripristino «\(template.name)» completato")
        return skipped
    }

    private static func isScriptable(_ bundleID: String) -> Bool {
        Config.chromiumBrowsers.contains(bundleID)
            || [Config.terminalBundleID, Config.safariBundleID, Config.iTermBundleID].contains(bundleID)
    }

    // MARK: 浏览器：新窗口 + 标签页

    private static func openBrowserWindow(_ entry: WindowEntry, _ rect: CGRect) {
        let urls = entry.urls ?? []
        var tabs = ""
        if let first = urls.first {
            tabs += "set URL of active tab of w to \(appleScriptString(first))\n"
            for url in urls.dropFirst() {
                tabs += "make new tab at end of tabs of w with properties {URL:\(appleScriptString(url))}\n"
            }
            if let active = entry.activeTab, active >= 1, active <= urls.count {
                tabs += "set active tab index of w to \(active)\n"
            }
        }
        let id = entry.bundleID
        runAppleScript("""
        set wasRunning to application id "\(id)" is running
        tell application id "\(id)"
            if wasRunning then
                set w to make new window
            else
                activate
                repeat 80 times
                    if (count of windows) > 0 then exit repeat
                    delay 0.1
                end repeat
                set w to window 1
            end if
            delay 0.3
            \(tabs)
            set bounds of w to \(Geometry.appleScriptBounds(rect))
        end tell
        """)
    }

    // MARK: Safari

    static func safariScript(_ entry: WindowEntry, _ rect: CGRect) -> String {
        let urls = entry.urls ?? []
        let properties = urls.first.map { " with properties {URL:\(appleScriptString($0))}" } ?? ""
        var tabs = ""
        for url in urls.dropFirst() {
            tabs += "tell w to make new tab at end of tabs with properties {URL:\(appleScriptString(url))}\n"
        }
        if let active = entry.activeTab, urls.count > 1, active >= 1, active <= urls.count {
            tabs += "set current tab of w to tab \(active) of w\n"
        }
        // Cerco la finestra nuova per id: "window 1" potrebbe essere quella di un altro spazio
        return """
        tell application id "\(Config.safariBundleID)"
            launch
            set oldIDs to id of every window
            make new document\(properties)
            set newID to missing value
            repeat 50 times
                repeat with x in (get id of every window)
                    if oldIDs does not contain (x as integer) then set newID to (x as integer)
                end repeat
                if newID is not missing value then exit repeat
                delay 0.1
            end repeat
            if newID is missing value then error "Safari non ha aperto una nuova finestra"
            set w to window id newID
            \(tabs)
            set bounds of w to \(Geometry.appleScriptBounds(rect))
        end tell
        """
    }

    // MARK: iTerm2

    static func iTermScript(_ entry: WindowEntry, _ rect: CGRect) -> String {
        let commands = (entry.terminalTabs ?? []).map(\.restoreCommand)
        func write(_ command: String?, to session: String) -> String {
            command.map { "tell current session of \(session) to write text \(appleScriptString($0))\n" } ?? ""
        }
        var body = write(commands.first ?? nil, to: "w")
        for command in commands.dropFirst() {
            body += "tell w to set t to (create tab with default profile)\n"
            body += write(command, to: "t")
        }
        if let active = entry.activeTab, commands.count > 1, active >= 1, active <= commands.count {
            body += "tell tab \(active) of w to select\n"
        }
        return """
        set wasRunning to application id "\(Config.iTermBundleID)" is running
        tell application id "\(Config.iTermBundleID)"
            if wasRunning then
                set w to (create window with default profile)
            else
                activate
                repeat 30 times
                    if (count of windows) > 0 then exit repeat
                    delay 0.1
                end repeat
                if (count of windows) is 0 then
                    set w to (create window with default profile)
                else
                    set w to current window
                end if
            end if
            delay 0.3
            \(body)
            set bounds of w to \(Geometry.appleScriptBounds(rect))
        end tell
        """
    }

    // MARK: Terminal：新窗口 + 工作目录

    private static func openTerminalWindow(_ entry: WindowEntry, _ rect: CGRect) {
        let command = entry.directory.map { "cd \(shellQuote($0)) && clear" }
        let firstWindowCommand = command.map { "do script \(appleScriptString($0)) in window 1" } ?? ""
        runAppleScript("""
        set wasRunning to application id "\(Config.terminalBundleID)" is running
        tell application id "\(Config.terminalBundleID)"
            if wasRunning then
                do script \(appleScriptString(command ?? ""))
            else
                activate
                repeat 80 times
                    if (count of windows) > 0 then exit repeat
                    delay 0.1
                end repeat
                \(firstWindowCommand)
            end if
            delay 0.2
            set bounds of window 1 to \(Geometry.appleScriptBounds(rect))
        end tell
        """)
    }

    // MARK: 其他 App：通过辅助功能 API

    private static func openAppWindow(_ entry: WindowEntry, _ rect: CGRect, on screen: NSScreen) -> Bool {
        var window: AXUIElement?

        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: entry.bundleID).first {
            // Già aperta: uso "Nuova finestra" e aspetto che compaia
            window = newWindow(pid: app.processIdentifier) {
                AX.pressNewWindowMenuItem(pid: app.processIdentifier)
            }
            // App a finestra singola già aperta in questo spazio: la rimetto solo in posizione
            if window == nil, WindowList.onCurrentSpace(on: screen).contains(where: { $0.pid == app.processIdentifier }) {
                window = AX.windows(pid: app.processIdentifier).first
            }
        } else {
            // 没运行：启动它，通常会在当前桌面打开第一个窗口
            _ = runProcess("/usr/bin/open", ["-b", entry.bundleID])
            var pid: pid_t = 0
            waitUntil(timeout: 10) {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: entry.bundleID).first {
                    pid = app.processIdentifier
                    return true
                }
                return false
            }
            guard pid != 0 else {
                log("\(entry.appName) non si è avviata in tempo, la salto")
                return false
            }
            waitUntil(timeout: 6) { !AX.windows(pid: pid).isEmpty }
            let app = AXUIElementCreateApplication(pid)
            window = AX.attribute(app, kAXMainWindowAttribute) ?? AX.windows(pid: pid).first
            if window == nil {
                window = newWindow(pid: pid) { AX.pressNewWindowMenuItem(pid: pid) }
            }
        }

        guard let window else {
            log("\(entry.appName) è già aperta e non ha il comando «Nuova finestra», la salto")
            return false
        }
        AX.setFrame(window, rect)
        AX.raise(window)
        return true
    }

    /// 执行 action，然后等一个之前没有的窗口出现
    private static func newWindow(pid: pid_t, action: () -> Bool) -> AXUIElement? {
        let before = AX.windows(pid: pid)
        guard action() else { return nil }
        var found: AXUIElement?
        waitUntil(timeout: 4) {
            found = AX.windows(pid: pid).first { w in !before.contains { CFEqual($0, w) } }
            return found != nil
        }
        return found
    }
}
