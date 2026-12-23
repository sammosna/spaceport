import Cocoa

/// Passa a uno spazio. Prima prova con lo swipe del Dock, quasi istantaneo (tecnica di InstantSpaceSwitcher, MIT);
/// se non arriva a destinazione apre Mission Control e preme il pulsante dello spazio, come Hammerspoon.
final class SpaceSwitcher {
    /// Preme lo spazio in Mission Control; falso se non lo trova
    var pressInMissionControl: (String) -> Bool = { _ in false }

    /// Di quanti spazi spostarsi: positivo verso destra. nil se uno dei due non è in elenco.
    static func steps(from current: String?, to target: String, in keys: [String]) -> Int? {
        guard let current, let a = keys.firstIndex(of: current), let b = keys.firstIndex(of: target) else { return nil }
        return b - a
    }

    /// Chiama completion con nil se è andata bene, altrimenti con l'errore
    func go(to key: String, completion: @escaping (String?) -> Void) {
        guard let screen = NSScreen.screens.first(where: { Spaces.orderedKeys(on: $0).contains(key) }) else {
            return completion("Lo spazio non esiste più")
        }
        func arrived() -> Bool { Spaces.currentKey(on: screen) == key }
        if arrived() { return completion(nil) }
        guard AX.isTrusted(prompt: false) else {
            return completion("Manca il permesso: Privacy e sicurezza → Accessibilità → Spaceport")
        }

        let useMissionControl = { [weak self] in
            guard let self else { return completion("Spaceport si sta chiudendo") }
            log("Cambio spazio: lo swipe non è arrivato, uso Mission Control")
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
            var pressed = false
            // Attesa iniziale: i pulsanti vanno premuti ad animazione finita
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                Self.poll(every: 0.1, timeout: 3, until: {
                    if !pressed { pressed = self.pressInMissionControl(key) }
                    return arrived()
                }, then: { completion($0 ? nil : "Non sono riuscito a cambiare spazio") })
            }
        }

        // Lo swipe agisce sul monitor con il puntatore
        let keys = Spaces.orderedKeys(on: screen)
        guard Geometry.screenUnderMouse()?.frame == screen.frame,
              let steps = Self.steps(from: Spaces.currentKey(on: screen), to: key, in: keys),
              Self.postSwipes(steps) else { return useMissionControl() }
        log("Cambio spazio: \(steps) passi con lo swipe")
        Self.poll(every: 0.05, timeout: 1, until: arrived) { ok in
            guard ok else { return useMissionControl() }
            completion(nil)
            // Solo diagnosi: macOS può riportare indietro se riattiva un'app dell'altro spazio
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                log(arrived() ? "Cambio spazio: riuscito" : "Cambio spazio: arrivato, poi macOS ha cambiato di nuovo spazio")
            }
        }
    }

    private static func poll(every interval: TimeInterval, timeout: TimeInterval,
                             until condition: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func check() {
            if condition() { return then(true) }
            if Date() >= deadline { return then(false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: check)
        }
        check()
    }

    private static func postSwipes(_ steps: Int) -> Bool {
        let sign: Double = steps > 0 ? 1 : -1
        let count = abs(steps)
        let velocity = 2000 * Double(count) * sign
        for _ in 0..<count {
            for phase: Int64 in [1, 2, 4] { // iniziato, in corso, finito
                guard let event = CGEvent(source: nil) else { return false }
                func set(_ field: UInt32, _ value: Int64) {
                    if let f = CGEventField(rawValue: field) { event.setIntegerValueField(f, value: value) }
                }
                func set(_ field: UInt32, _ value: Double) {
                    if let f = CGEventField(rawValue: field) { event.setDoubleValueField(f, value: value) }
                }
                set(55, Int64(30))  // evento del Dock
                set(110, Int64(23)) // swipe
                set(132, phase)
                set(124, 0.000016 * sign) // avanzamento quasi nullo: niente da animare
                set(123, Int64(1)) // orizzontale
                set(129, velocity)
                set(130, velocity)
                event.post(tap: .cgSessionEventTap)
            }
        }
        return true
    }
}
