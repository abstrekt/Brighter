import AppKit
import ApplicationServices

/// Watches the brightness keys with a Quartz event tap and lets a handler decide,
/// per press, whether to swallow the key (so macOS ignores it) or pass it on.
/// An active tap needs the Accessibility permission.
final class KeyTap {
    enum Key { case up, down }

    /// Return true to swallow the press. Called on the main thread for key-down
    /// and key-repeat only; the matching key-up is swallowed with its key-down.
    /// `fine` is true when Option and Shift are held (quarter-size steps, as in macOS).
    var onPress: ((Key, Bool) -> Bool)?

    private var tap: CFMachPort?
    private var swallowing: Set<Int> = []
    private var lastTrusted: Bool?

    // Key codes from IOKit's ev_keymap.h (NX_KEYTYPE_BRIGHTNESS_UP / _DOWN).
    private static let brightnessUp = 2
    private static let brightnessDown = 3
    // NX_SYSDEFINED event type and the "aux control button" subtype.
    private static let systemDefinedType: CGEventType = CGEventType(rawValue: 14)!
    private static let auxControlSubtype: Int16 = 8

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Creates the tap. Returns false if the app isn't trusted yet.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let trusted = Self.isTrusted
        if trusted != lastTrusted {
            log.notice("accessibility trusted=\(trusted) listenAccess=\(CGPreflightListenEventAccess())")
            lastTrusted = trusted
        }
        guard trusted else { return false }
        let mask = CGEventMask(1) << CGEventMask(Self.systemDefinedType.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: keyTapCallback, userInfo: refcon) else {
            log.error("CGEvent.tapCreate failed")
            return false
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        log.notice("brightness key tap started")
        return true
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            log.notice("event tap was disabled (\(type.rawValue)); re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == Self.systemDefinedType,
              let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == Self.auxControlSubtype else {
            return Unmanaged.passUnretained(event)
        }
        // data1 layout (ev_keymap.h): key code in the high 16 bits, then the key
        // state (0xA = down, 0xB = up) and a repeat flag in the low bit.
        let data1 = ns.data1
        let code = (data1 & 0xFFFF_0000) >> 16
        let state = (data1 & 0xFF00) >> 8
        let isRepeat = (data1 & 0x1) != 0
        guard code == Self.brightnessUp || code == Self.brightnessDown else {
            log.notice("other aux key code=\(code) state=\(String(state, radix: 16), privacy: .public)")
            return Unmanaged.passUnretained(event)
        }
        let isDown = state == 0xA
        var swallow = false
        if isDown {
            let fine = ns.modifierFlags.contains([.option, .shift])
            swallow = onPress?(code == Self.brightnessUp ? .up : .down, fine) ?? false
            if swallow { swallowing.insert(code) } else { swallowing.remove(code) }
        } else {
            swallow = swallowing.remove(code) != nil
        }
        let brightness = SystemBrightness.read() ?? -1
        log.notice("brightness key code=\(code) state=\(String(state, radix: 16), privacy: .public) repeat=\(isRepeat) swallow=\(swallow) systemBrightness=\(brightness, format: .fixed(precision: 4))")
        return swallow ? nil : Unmanaged.passUnretained(event)
    }
}

private func keyTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                            refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<KeyTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type, event: event)
}
