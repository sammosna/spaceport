import Cocoa

/// Capisce quando uno spazio che aveva finestre ne rimane senza.
/// Serve la stessa lettura due volte di fila, perché durante una transizione l'elenco mescola due spazi.
struct EmptySpaceTracker {
    private var lastWindows: [String: [ScreenWindow]] = [:]
    private var readings: [String: (empty: Bool, count: Int)] = [:]

    /// Vero se tutte le finestre dello spazio sono state chiuse.
    /// stillThere: le ultime finestre viste esistono ancora (minimizzate o nascoste)?
    mutating func allClosed(space: String, windows: [ScreenWindow], stillThere: ([ScreenWindow]) -> Bool) -> Bool {
        let empty = windows.isEmpty
        let count = readings[space].map { $0.empty == empty ? $0.count + 1 : 1 } ?? 1
        readings[space] = (empty, count)
        guard count >= 2 else { return false }
        guard empty else {
            lastWindows[space] = windows
            return false
        }
        // Uno spazio appena nominato e ancora vuoto non ha mai avuto finestre: tiene il nome
        guard let last = lastWindows[space], !stillThere(last) else { return false }
        lastWindows[space] = nil
        return true
    }

    /// Dimentica le letture degli spazi non visibili, che andranno rifatte da capo
    mutating func keepReadings(of spaces: Set<String>) {
        readings = readings.filter { spaces.contains($0.key) }
    }
}

enum WindowState {
    /// Vero se almeno una finestra non è stata chiusa, ma minimizzata, nascosta o scostata per mostrare la scrivania
    static func anyStillThere(_ windows: [ScreenWindow]) -> Bool {
        let numbers = Set(windows.map(\.number))
        let pushedAside = WindowList.onCurrentSpace().contains { w in
            numbers.contains(w.number)
                && Geometry.screen(containing: CGPoint(x: w.bounds.midX, y: w.bounds.midY)) == nil
        }
        if pushedAside { return true }
        return Set(windows.map(\.pid)).contains { pid in
            guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
            return app.isHidden || !AX.minimizedWindowNumbers(pid: pid).isDisjoint(with: numbers)
        }
    }

    /// Con lo schermo bloccato l'elenco delle finestre non è affidabile
    static var sessionIsActive: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let locked = (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
        let onConsole = (session["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue ?? true
        return onConsole && !locked
    }
}
