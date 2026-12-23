import Cocoa

/// Riconosce il gesto verticale sul trackpad appena le dita si muovono, prima della notifica del Dock.
/// È solo in ascolto e riceve solo i gesti del Dock: niente tastiera, nessun evento bloccato o modificato.
final class MissionControlSignals {
    var onStart: () -> Void = {}
    /// Vero mentre le dita stanno facendo il gesto
    private(set) var isSwiping = false
    private(set) var lastSwipeEnd = Date.distantPast
    private var tap: CFMachPort?

    func start() {
        guard tap == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context {
                Unmanaged<MissionControlSignals>.fromOpaque(context).takeUnretainedValue().handle(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                eventsOfInterest: CGEventMask(1) << 30, callback: callback, userInfo: context)
        guard let tap else { return log("Mission Control: gesto del trackpad non disponibile. Prova Privacy e sicurezza → Monitoraggio input → Spaceport, poi riavvia l'app") }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            endSwipe()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        func field(_ number: UInt32) -> Int64 {
            CGEventField(rawValue: number).map { event.getIntegerValueField($0) } ?? 0
        }
        switch Self.swipe(hidType: field(110), motion: field(123), phase: field(132)) {
        case .began:
            isSwiping = true
            onStart()
        case .ended: endSwipe()
        case nil: break
        }
    }

    private func endSwipe() {
        isSwiping = false
        lastSwipeEnd = Date()
    }

    enum Swipe { case began, ended }

    /// Interpreta un evento del Dock; nil se non è un gesto verticale o se è a metà
    static func swipe(hidType: Int64, motion: Int64, phase: Int64) -> Swipe? {
        guard hidType == 23, motion == 2 else { return nil }
        switch phase {
        case 1: return .began
        case 4, 8: return .ended // finito o annullato
        default: return nil
        }
    }
}
