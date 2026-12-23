import Cocoa

// MARK: - 数据模型（保存为 JSON，可以手动编辑）

/// 窗口在屏幕可用区域中的相对位置（0~1），换屏幕/分辨率也能用
struct RelRect: Codable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }

    init(absolute r: CGRect, in area: CGRect) {
        func norm(_ v: CGFloat) -> Double {
            (min(max(Double(v), 0), 1) * 10000).rounded() / 10000
        }
        x = norm((r.minX - area.minX) / area.width)
        y = norm((r.minY - area.minY) / area.height)
        w = norm(r.width / area.width)
        h = norm(r.height / area.height)
    }

    func absolute(in area: CGRect) -> CGRect {
        CGRect(x: area.minX + CGFloat(x) * area.width,
               y: area.minY + CGFloat(y) * area.height,
               width: CGFloat(w) * area.width,
               height: CGFloat(h) * area.height).integral
    }
}

struct WindowEntry: Codable {
    var bundleID: String
    var appName: String
    var frame: RelRect
    /// 浏览器：这个窗口的标签页网址
    var urls: [String]?
    /// 浏览器：当前选中的是第几个标签页（从 1 开始）
    var activeTab: Int?
    /// Terminal：工作目录
    var directory: String?
    /// iTerm2: i pannelli della finestra
    var terminalTabs: [TerminalTab]?
    /// Finder: la cartella. Altre app: il documento aperto nella finestra
    var document: String?
    /// Editor: le cartelle del progetto, al posto del singolo file
    var project: [String]?

    /// Quello che va riaperto nella finestra
    var targets: [String] { project ?? document.map { [$0] } ?? [] }
}

struct TerminalTab: Codable, Equatable {
    var directory: String?
    /// Connessione SSH aperta nel pannello, per esempio "ssh saturnone"
    var ssh: String?

    /// Comando da scrivere nella shell per tornare a questo punto (vale per fish, zsh e bash)
    var restoreCommand: String? {
        var parts: [String] = []
        if let directory { parts.append("cd \(shellQuote(directory))") }
        if directory != nil || ssh != nil { parts.append("clear") }
        if let ssh { parts.append(ssh) }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }
}

struct Template: Codable {
    var name: String
    /// 从最后面到最前面的顺序（恢复时按这个顺序打开，最后一个在最上层）
    var windows: [WindowEntry]
    /// Colore dello spazio, "#RRGGBB": torna quando ripristini
    var color: String?

    /// Vero se il contenuto è lo stesso: app, pannelli di Safari, cartelle e ssh.
    /// Posizione delle finestre e pannello selezionato non contano, altrimenti segnalerebbe di continuo.
    func hasSameContent(as other: [WindowEntry]) -> Bool {
        windows.map(\.contentSignature).sorted() == other.map(\.contentSignature).sorted()
    }
}

extension WindowEntry {
    var contentSignature: String {
        let tabs = (terminalTabs ?? []).map { "\($0.directory ?? "")\t\($0.ssh ?? "")" }
        return ([bundleID, directory ?? ""] + (urls ?? []) + tabs + targets).joined(separator: "\n")
    }
}

private struct StoreFile: Codable {
    var newSpaceTemplate: String?
    var templates: [Template]
    /// 桌面名字：桌面标识 → 名字
    var spaceNames: [String: String]?
    /// Salvataggio collegato a ogni spazio: identificativo dello spazio → nome del salvataggio
    var spaceTemplates: [String: String]?
    var spaceColors: [String: String]?
    /// Versione precedente all'ultimo aggiornamento, per poterlo annullare
    var previous: [String: Template]?
}

// MARK: - 存储

final class TemplateStore {
    static let shared = TemplateStore()

    let folderURL: URL
    let fileURL: URL
    private var file: StoreFile

    var templates: [Template] { file.templates }
    var newSpaceTemplateName: String? { file.newSpaceTemplate }
    var newSpaceTemplate: Template? {
        guard let name = file.newSpaceTemplate else { return nil }
        return template(named: name)
    }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folderURL = support.appendingPathComponent("Spaceport", isDirectory: true)
        fileURL = folderURL.appendingPathComponent("templates.json")
        file = StoreFile(newSpaceTemplate: nil, templates: [])
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            reload()
        } else {
            save()
        }
    }

    /// 重新读取文件（你手动改了 templates.json 之后，打开菜单时会自动读到）
    func reload() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            file = try JSONDecoder().decode(StoreFile.self, from: data)
        } catch {
            log("templates.json non è valido: ne ho fatto una copia e continuo con i modelli precedenti: \(error)")
            let backup = folderURL.appendingPathComponent("templates.broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
    }

    func template(named name: String) -> Template? {
        file.templates.first { $0.name == name }
    }

    func upsert(_ template: Template) {
        if let i = file.templates.firstIndex(where: { $0.name == template.name }) {
            file.templates[i] = template
        } else {
            file.templates.append(template)
        }
        save()
    }

    func delete(named name: String) {
        file.templates.removeAll { $0.name == name }
        if file.newSpaceTemplate == name { file.newSpaceTemplate = nil }
        file.spaceTemplates = file.spaceTemplates?.filter { $0.value != name }
        file.previous?[name] = nil
        save()
    }

    /// Salvataggio collegato allo spazio; se manca il collegamento, quello con lo stesso nome dello spazio
    func linkedTemplate(forKey key: String) -> Template? {
        if let name = file.spaceTemplates?[key], let linked = template(named: name) { return linked }
        return spaceName(forKey: key).flatMap(template(named:))
    }

    func link(_ name: String, toKey key: String) {
        var links = file.spaceTemplates ?? [:]
        links[key] = name
        file.spaceTemplates = links
        save()
    }

    /// Toglie nome e collegamento allo spazio. Il salvataggio resta.
    func forgetSpace(_ key: String) {
        file.spaceNames?[key] = nil
        file.spaceTemplates?[key] = nil
        file.spaceColors?[key] = nil
        save()
    }

    func isTagged(_ key: String) -> Bool {
        file.spaceNames?[key] != nil || file.spaceTemplates?[key] != nil
    }

    /// Sostituisce le finestre di un salvataggio e tiene da parte la versione precedente
    func update(named name: String, windows: [WindowEntry]) {
        guard let old = template(named: name) else { return }
        var previous = file.previous ?? [:]
        previous[name] = old
        file.previous = previous
        upsert(Template(name: name, windows: windows, color: old.color))
    }

    func canUndoUpdate(named name: String) -> Bool { file.previous?[name] != nil }

    func undoUpdate(named name: String) {
        guard var old = file.previous?[name] else { return }
        old.color = template(named: name)?.color // l'annullamento riguarda le finestre, non il colore
        file.previous?[name] = nil
        upsert(old)
    }

    func setNewSpaceTemplate(_ name: String?) {
        file.newSpaceTemplate = name
        save()
    }

    func spaceName(forKey key: String) -> String? {
        file.spaceNames?[key]
    }

    func setSpaceName(_ name: String?, forKey key: String) {
        var names = file.spaceNames ?? [:]
        names[key] = name
        file.spaceNames = names.isEmpty ? nil : names
        save()
    }

    func spaceColor(forKey key: String) -> String? {
        file.spaceColors?[key]
    }

    /// Cambia il colore dello spazio e del suo salvataggio. nil = colore di sistema.
    func setSpaceColor(_ hex: String?, forKey key: String) {
        var colors = file.spaceColors ?? [:]
        colors[key] = hex
        file.spaceColors = colors
        if let linked = linkedTemplate(forKey: key),
           let i = file.templates.firstIndex(where: { $0.name == linked.name }) {
            file.templates[i].color = hex
        }
        save()
    }

    /// Rinomina un salvataggio mantenendo i collegamenti. Falso se il nome è vuoto o già usato.
    func renameTemplate(_ old: String, to new: String) -> Bool {
        guard !new.isEmpty, template(named: new) == nil,
              let i = file.templates.firstIndex(where: { $0.name == old }) else { return false }
        // Rendo espliciti i collegamenti che si basavano solo sul nome
        var links = file.spaceTemplates ?? [:]
        for (key, name) in file.spaceNames ?? [:] where name == old && links[key] == nil { links[key] = old }
        file.spaceTemplates = links.mapValues { $0 == old ? new : $0 }
        file.templates[i].name = new
        if file.newSpaceTemplate == old { file.newSpaceTemplate = new }
        if var previous = file.previous?[old] {
            previous.name = new
            file.previous?[old] = nil
            file.previous?[new] = previous
        }
        save()
        return true
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        do {
            try encoder.encode(file).write(to: fileURL, options: .atomic)
        } catch {
            log("Salvataggio non riuscito: \(error)")
        }
    }
}
