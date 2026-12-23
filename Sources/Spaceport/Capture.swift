import Cocoa

/// 把当前桌面拍成一个模板
enum Capture {
    struct Result {
        let screen: NSScreen
        let windows: [WindowEntry]
        /// Falso se un'app non ha risposto: i dati sono parziali e non devono sostituire un salvataggio
        let complete: Bool
    }

    /// Finestre dello spazio corrente su un monitor (se manca, quello del mouse)
    static func currentSpace(on target: NSScreen? = nil) -> Result? {
        guard let screen = target ?? Geometry.screenUnderMouse() else { return nil }
        let area = Geometry.usableArea(of: screen)
        let windows = WindowList.onCurrentSpace(on: screen)
        func numbers(_ id: String) -> [Int] { windows.filter { $0.bundleID == id }.map(\.number) }

        // nil = l'app non ha risposto
        var browserPools: [String: [BrowserWindow]] = [:]
        var complete = true
        for id in Set(windows.map(\.bundleID)) where Config.chromiumBrowsers.contains(id) {
            browserPools[id] = browserWindows(bundleID: id)
            if browserPools[id] == nil { complete = false }
        }
        var safariPool = safariWindows(numbers(Config.safariBundleID))
        var iTermPool = iTermWindows(numbers(Config.iTermBundleID))
        var terminalPool = terminalWindows(numbers(Config.terminalBundleID))
        if safariPool == nil || iTermPool == nil || terminalPool == nil { complete = false }

        // Finder e tutte le altre app: cartella o documento, tramite Accessibilità
        var infoByApp: [pid_t: [Int: AX.WindowInfo]] = [:]
        for w in windows where !Restore.isScriptable(w.bundleID) && infoByApp[w.pid] == nil {
            guard let info = AX.windowInfo(pid: w.pid) else {
                log("\(w.appName) non risponde ad Accessibilità")
                complete = false
                continue
            }
            infoByApp[w.pid] = info
        }

        var entries: [WindowEntry] = []
        // L'elenco va dalla finestra davanti a quella dietro; si salva al contrario
        for w in windows.reversed() {
            var entry = WindowEntry(bundleID: w.bundleID, appName: w.appName,
                                    frame: RelRect(absolute: w.bounds, in: area))
            // Se l'app ha risposto ma non conosce la finestra (impostazioni, suggerimenti), la ignoro
            switch w.bundleID {
            case Config.safariBundleID where safariPool != nil:
                guard let match = take(w.number, from: &safariPool!) else { continue }
                entry.urls = match.urls
                entry.activeTab = match.activeTab
            case Config.iTermBundleID where iTermPool != nil:
                guard let match = take(w.number, from: &iTermPool!) else { continue }
                entry.terminalTabs = match.ttys.map(terminalTab(onTTY:))
                entry.activeTab = match.activeTab
            case Config.terminalBundleID where terminalPool != nil:
                guard let match = take(w.number, from: &terminalPool!) else { continue }
                entry.directory = workingDirectory(in: processes(onTTY: match.tty))
            case _ where !Restore.isScriptable(w.bundleID):
                guard let info = infoByApp[w.pid]?[w.number] else { break }
                if Editors.isZed(w.bundleID) {
                    entry.project = Editors.zedProject(bundleID: w.bundleID, title: info.title, document: info.document)
                }
                if entry.project == nil { entry.document = info.document }
            default:
                if let match = takeClosest(to: w.bounds, from: &browserPools[w.bundleID, default: []]) {
                    entry.urls = match.urls
                    entry.activeTab = match.activeTab
                }
            }
            entries.append(entry)
        }
        return Result(screen: screen, windows: entries, complete: complete)
    }

    /// Interroga solo le finestre indicate. Un errore interrompe tutto, così non si salvano dati a metà.
    private static func windowScript(_ bundleID: String, _ numbers: [Int], line: String) -> String? {
        guard !numbers.isEmpty else { return "" }
        return runAppleScript("""
        set sep to character id 9
        set nl to character id 10
        set out to ""
        with timeout of 5 seconds
            tell application id "\(bundleID)"
                set knownIDs to id of every window
                repeat with n in {\(numbers.map(String.init).joined(separator: ", "))}
                    set windowID to n as integer
                    if knownIDs contains windowID then
                        set w to window id windowID
                        \(line)
                        set out to out & ln & nl
                    end if
                end repeat
            end tell
        end timeout
        return out
        """)
    }

    // MARK: 浏览器

    struct BrowserWindow: HasBounds {
        let bounds: CGRect
        let activeTab: Int
        let urls: [String]
    }

    private static func browserWindows(bundleID: String) -> [BrowserWindow]? {
        // 注意：浏览器词典里有 "tab" 这个类，所以分隔符用 character id 9 而不是 tab
        let script = """
        set sep to character id 9
        set nl to character id 10
        set out to ""
        tell application id "\(bundleID)"
            repeat with w in windows
                set b to bounds of w
                set ln to ((item 1 of b) as text) & "," & ((item 2 of b) as text) & "," & ((item 3 of b) as text) & "," & ((item 4 of b) as text)
                set ln to ln & sep & ((active tab index of w) as text)
                repeat with t in tabs of w
                    set ln to ln & sep & (URL of t)
                end repeat
                set out to out & ln & nl
            end repeat
        end tell
        return out
        """
        guard let output = runAppleScript(script) else { return nil }
        return output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let bounds = parseBounds(parts[0]) else { return nil }
            return BrowserWindow(bounds: bounds, activeTab: Int(parts[1]) ?? 1,
                                 urls: Array(parts.dropFirst(2)).filter { !$0.isEmpty })
        }
    }

    // MARK: Safari

    struct SafariWindow: HasWindowNumber {
        let number: Int
        let activeTab: Int?
        let urls: [String]
    }

    private static func safariWindows(_ numbers: [Int]) -> [SafariWindow]? {
        windowScript(Config.safariBundleID, numbers, line: """
        set ln to (windowID as text) & sep & ((index of current tab of w) as text)
        repeat with u in (get URL of every tab of w)
            set u to contents of u
            if u is missing value then set u to ""
            set ln to ln & sep & u
        end repeat
        """).map(parseSafari)
    }

    static func parseSafari(_ output: String) -> [SafariWindow] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let number = Int(parts[0]) else { return nil }
            let all = Array(parts.dropFirst(2))
            // I pannelli vuoti (pagina iniziale) non si salvano, quindi l'indice va ricalcolato
            var active: Int?
            if let i = Int(parts[1]), i >= 1, i <= all.count, !all[i - 1].isEmpty {
                active = all.prefix(i).filter { !$0.isEmpty }.count
            }
            return SafariWindow(number: number, activeTab: active, urls: all.filter { !$0.isEmpty })
        }
    }

    // MARK: iTerm2

    struct ITermWindow: HasWindowNumber {
        let number: Int
        let activeTab: Int?
        let ttys: [String]
    }

    private static func iTermWindows(_ numbers: [Int]) -> [ITermWindow]? {
        windowScript(Config.iTermBundleID, numbers, line: """
        set ln to (windowID as text) & sep & (tty of current session of w)
        repeat with t in tabs of w
            set ln to ln & sep & (tty of current session of t)
        end repeat
        """).map(parseITerm)
    }

    static func parseITerm(_ output: String) -> [ITermWindow] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3, let number = Int(parts[0]) else { return nil }
            let ttys = Array(parts.dropFirst(2))
            return ITermWindow(number: number, activeTab: ttys.firstIndex(of: parts[1]).map { $0 + 1 }, ttys: ttys)
        }
    }

    private static func terminalTab(onTTY tty: String) -> TerminalTab {
        let list = processes(onTTY: tty)
        var ssh: String?
        if let pid = sshPID(in: list) {
            ssh = safeSSHCommand(runProcess("/bin/ps", ["-ww", "-p", pid, "-o", "args="]))
        }
        return TerminalTab(directory: workingDirectory(in: list), ssh: ssh)
    }

    // MARK: Terminal

    struct TerminalWindow: HasWindowNumber {
        let number: Int
        let tty: String
    }

    private static func terminalWindows(_ numbers: [Int]) -> [TerminalWindow]? {
        windowScript(Config.terminalBundleID, numbers, line: """
        set ln to (windowID as text) & sep & (tty of selected tab of w)
        """).map { output in
            output.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t").map(String.init)
                guard parts.count == 2, let number = Int(parts[0]) else { return nil }
                return TerminalWindow(number: number, tty: parts[1])
            }
        }
    }

    // MARK: Processi di un terminale

    struct TTYProcess: Equatable {
        let pid: String
        let parent: String
        let name: String
    }

    private static let shells: Set<String> = ["zsh", "bash", "fish", "sh", "tcsh", "csh", "ksh", "dash", "nu"]

    private static func processes(onTTY tty: String) -> [TTYProcess] {
        let name = tty.replacingOccurrences(of: "/dev/", with: "")
        return parseProcesses(runProcess("/bin/ps", ["-t", name, "-o", "pid=,ppid=,comm="]))
    }

    static func parseProcesses(_ output: String) -> [TTYProcess] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 3 else { return nil }
            let name = (parts[2].trimmingCharacters(in: .whitespaces) as NSString).lastPathComponent
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            return TTYProcess(pid: parts[0], parent: parts[1], name: name)
        }
    }

    /// La shell principale del pannello, non quelle temporanee avviate da pnpm, script e simili
    static func mainShellPID(in list: [TTYProcess]) -> String? {
        let others = Set(list.filter { $0.name != "login" }.map(\.pid))
        return list.first { shells.contains($0.name) && !others.contains($0.parent) }?.pid
    }

    private static func workingDirectory(in list: [TTYProcess]) -> String? {
        guard let pid = mainShellPID(in: list) else { return nil }
        let output = runProcess("/usr/sbin/lsof", ["-a", "-p", pid, "-d", "cwd", "-Fn"])
        return output.split(separator: "\n").first { $0.hasPrefix("n") }.map { String($0.dropFirst()) }
    }

    /// Solo ssh lanciato a mano da una shell (non quello che usa git, per esempio)
    static func sshPID(in list: [TTYProcess]) -> String? {
        let shellPIDs = Set(list.filter { shells.contains($0.name) }.map(\.pid))
        return list.last { $0.name == "ssh" && shellPIDs.contains($0.parent) }?.pid
    }

    /// ps perde le virgolette: salvo il comando solo se non contiene caratteri che la shell interpreterebbe
    static func safeSSHCommand(_ args: String) -> String? {
        let command = args.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = "^[A-Za-z0-9 @._:/=,+%-]+$"
        guard !command.isEmpty, command.range(of: allowed, options: .regularExpression) != nil else { return nil }
        return command
    }

    // MARK: 工具

    private static func parseBounds(_ s: String) -> CGRect? {
        let n = s.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard n.count == 4 else { return nil }
        return CGRect(x: n[0], y: n[1], width: n[2] - n[0], height: n[3] - n[1])
    }

    /// 从候选里取出和目标位置最接近的一个（并移出候选）
    private static func takeClosest<T: HasBounds>(to target: CGRect, from pool: inout [T]) -> T? {
        guard let best = pool.indices.min(by: {
            Geometry.distance(pool[$0].bounds, target) < Geometry.distance(pool[$1].bounds, target)
        }), Geometry.distance(pool[best].bounds, target) < 80 else { return nil }
        return pool.remove(at: best)
    }

    /// Abbina per numero di finestra: è esatto anche con finestre identiche in spazi diversi
    static func take<T: HasWindowNumber>(_ number: Int, from pool: inout [T]) -> T? {
        pool.firstIndex { $0.number == number }.map { pool.remove(at: $0) }
    }
}

protocol HasWindowNumber {
    var number: Int { get }
}

protocol HasBounds {
    var bounds: CGRect { get }
}
