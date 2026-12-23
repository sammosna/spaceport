import Cocoa

/// App che aprono una nuova finestra solo dal loro comando: con "open" aggiungerebbero il file a una già aperta
enum Editors {
    /// Comando dentro l'app e opzione per la nuova finestra
    private static let commands: [(bundlePrefix: String, path: String)] = [
        ("dev.zed.Zed", "Contents/MacOS/cli"),
        ("com.sublimetext.", "Contents/SharedSupport/bin/subl"),
        ("com.microsoft.VSCode", "Contents/Resources/app/bin/code"),
    ]

    static func command(for bundleID: String) -> String? {
        guard let match = commands.first(where: { bundleID.hasPrefix($0.bundlePrefix) }),
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let path = app.appendingPathComponent(match.path).path
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    // MARK: Progetti di Zed

    static func isZed(_ bundleID: String) -> Bool { bundleID.hasPrefix("dev.zed.Zed") }

    /// Cartelle del progetto aperto in una finestra di Zed, dal suo elenco dei progetti recenti
    static func zedProject(bundleID: String, title: String, document: String?) -> [String]? {
        let channel = ["dev.zed.Zed-Nightly": "nightly", "dev.zed.Zed-Preview": "preview", "dev.zed.Zed-Dev": "dev"][bundleID] ?? "stable"
        let database = NSHomeDirectory() + "/Library/Application Support/Zed/db/0-\(channel)/db.sqlite"
        guard FileManager.default.fileExists(atPath: database) else { return nil }
        let output = runProcess("/usr/bin/sqlite3", ["-readonly", "-json", database, zedQuery])
        return matchProject(parseZed(output), title: title, document: document)
    }

    static let zedQuery = "SELECT paths FROM workspaces WHERE paths <> '' AND remote_connection_id IS NULL ORDER BY timestamp DESC LIMIT 300"

    static func parseZed(_ json: String) -> [[String]] {
        struct Row: Decodable { let paths: String }
        let rows = (try? JSONDecoder().decode([Row].self, from: Data(json.utf8))) ?? []
        return rows.map { $0.paths.split(separator: "\n").map(String.init) }
    }

    /// projects va dal più recente. Il titolo inizia con il nome del progetto; il file aperto ne conferma la cartella.
    static func matchProject(_ projects: [[String]], title: String, document: String?) -> [String]? {
        func name(_ path: String) -> String { (path as NSString).lastPathComponent }
        let byTitle = projects.filter { paths in paths.contains { title == name($0) || title.hasPrefix(name($0) + " ") || title.hasPrefix(name($0) + ",") } }
        guard let document else { return byTitle.first }
        func contains(_ paths: [String]) -> Bool { paths.contains { document == $0 || document.hasPrefix($0 + "/") } }
        return byTitle.first(where: contains) ?? byTitle.first
            ?? projects.filter(contains).max { ($0.map(\.count).max() ?? 0) < ($1.map(\.count).max() ?? 0) }
    }
}
