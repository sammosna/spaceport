import Cocoa
import ApplicationServices

/// Numero di finestra di un elemento AX (API privata, usata anche da yabai e AltTab)
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ number: UnsafeMutablePointer<UInt32>) -> AXError

/// 辅助功能（Accessibility）API：用来摆放任意 App 的窗口、点"新建窗口"菜单
enum AX {
    static func isTrusted(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        attribute(element, kAXChildrenAttribute) ?? []
    }

    /// App 的普通窗口（不含最小化的）
    static func windows(pid: pid_t) -> [AXUIElement] {
        let app = AXUIElementCreateApplication(pid)
        let all: [AXUIElement] = attribute(app, kAXWindowsAttribute) ?? []
        return all.filter { w in
            let role: String? = attribute(w, kAXRoleAttribute)
            let minimized: Bool = attribute(w, kAXMinimizedAttribute) ?? false
            return role == (kAXWindowRole as String) && !minimized
        }
    }

    /// Posizione e dimensioni sullo schermo, con origine in alto a sinistra
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position: AXValue = attribute(element, kAXPositionAttribute),
              let extent: AXValue = attribute(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(extent, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func child(_ element: AXUIElement, identifier: String) -> AXUIElement? {
        children(element).first { child in
            let id: String? = attribute(child, kAXIdentifierAttribute)
            return id == identifier
        }
    }

    struct WindowInfo {
        let title: String
        /// File o cartella mostrati nella finestra (per il Finder è la cartella)
        let document: String?
    }

    /// Titolo e documento di ogni finestra, per numero. nil se l'app non risponde o manca il permesso.
    static func windowInfo(pid: pid_t) -> [Int: WindowInfo]? {
        guard isTrusted(prompt: false) else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        if result == .cannotComplete { return nil }
        guard result == .success, let windows = value as? [AXUIElement] else { return [:] }

        var info: [Int: WindowInfo] = [:]
        for window in windows {
            var number: UInt32 = 0
            guard _AXUIElementGetWindow(window, &number) == .success else { continue }
            var document: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, kAXDocumentAttribute as CFString, &document) == .cannotComplete { return nil }
            info[Int(number)] = WindowInfo(title: attribute(window, kAXTitleAttribute) ?? "",
                                           document: (document as? String).flatMap(filePath))
        }
        return info
    }

    static func filePath(_ url: String) -> String? {
        guard let url = URL(string: url), url.isFileURL else { return nil }
        return url.path
    }

    static func minimizedWindowNumbers(pid: pid_t) -> Set<Int> {
        let all: [AXUIElement] = attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) ?? []
        var numbers = Set<Int>()
        for window in all where (attribute(window, kAXMinimizedAttribute) ?? false) {
            var number: UInt32 = 0
            if _AXUIElementGetWindow(window, &number) == .success { numbers.insert(Int(number)) }
        }
        return numbers
    }

    static func setFrame(_ window: AXUIElement, _ rect: CGRect) {
        var origin = rect.origin
        var size = rect.size
        guard let pos = AXValueCreate(.cgPoint, &origin), let sz = AXValueCreate(.cgSize, &size) else { return }
        // 先挪再改大小再挪一次：避免窗口被屏幕边缘挡住导致尺寸不对
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sz)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pos)
    }

    static func raise(_ window: AXUIElement) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    /// Cerca nei menu "Nuova finestra" e la preme, senza portare l'app in primo piano.
    /// Cerca il titolo e non ⌘N: in molte app ⌘N crea un elemento, una nota o un messaggio.
    @discardableResult
    static func pressNewWindowMenuItem(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        guard let menuBar: AXUIElement = attribute(app, kAXMenuBarAttribute) else { return false }
        for barItem in children(menuBar).dropFirst() { // salta il menu Apple
            for menu in children(barItem) {
                for item in children(menu) {
                    let title: String = attribute(item, kAXTitleAttribute) ?? ""
                    let enabled: Bool = attribute(item, kAXEnabledAttribute) ?? false
                    if enabled, isNewWindowTitle(title), children(item).isEmpty {
                        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
                    }
                }
            }
        }
        return false
    }
}

/// "Nuova finestra", "Nuova finestra Finder", "New Window", "New Finder Window", "Nouvelle fenêtre"
func isNewWindowTitle(_ title: String) -> Bool {
    let t = title.lowercased()
    if ["privat", "incognito", "privée"].contains(where: { t.contains($0) }) { return false }
    return t.hasPrefix("nuova finestra") || t.hasPrefix("nouvelle fenêtre")
        || t.range(of: "^new (\\w+ )?window$", options: .regularExpression) != nil
}
