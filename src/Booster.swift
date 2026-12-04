import AppKit
import Metal
import QuartzCore
import os

let log = Logger(subsystem: "io.github.abstrekt.brighter", category: "app")

/// How the extra brightness is produced.
enum BoostMethod: String {
    /// A 1-point EDR window switches the display into EDR mode (backlight goes up,
    /// normal content is mapped down), then the display's gamma table is scaled up
    /// so normal content uses the extra range.
    case gamma
    /// A full-screen, click-through EDR window draws a value above 1.0 with a
    /// multiply blend, so everything under it is multiplied by that value.
    case overlay
}

/// Applies or removes the boost on every EDR-capable screen.
final class Booster {
    /// Hard ceiling for the level. The XDR panel sustains about 2x its normal
    /// full-screen brightness (1000 vs 500 nits per Apple's spec sheet).
    /// The level is treated as a multiplier of light. Apple's spec for the XDR
    /// MacBook Pro is 500 nits for everyday content and 1000 nits sustained
    /// full-screen, so 2.0x is the most the panel can hold across the screen.
    static let hardCap: Double = 2.0

    private(set) var level: Double = 1.0   // 1.0 = off
    var method: BoostMethod = .gamma {
        didSet { if oldValue != method { let l = level; apply(1.0); apply(l) } }
    }

    private var windows: [CGDirectDisplayID: NSWindow] = [:]
    private var layers: [CGDirectDisplayID: CAMetalLayer] = [:]
    private var appliedTables: [CGDirectDisplayID: Float] = [:]
    /// When the EDR windows went up. macOS raises the reported headroom about a
    /// second after EDR content appears, so it is ignored before that.
    private var edrSince: Date?
    private var screenSignature: [String] = []
    private let device = MTLCreateSystemDefaultDevice()
    private lazy var queue = device?.makeCommandQueue()

    var isOn: Bool { level > 1.0001 }

    /// True once a screen turned out unable to go brighter (no EDR screen, or
    /// no headroom at full brightness, as on SDR MacBook Air panels). The keys
    /// then pass through to macOS. Cleared when screens change.
    private(set) var unsupported = false
    var onUnsupported: (() -> Void)?

    /// Highest level the screens allow right now: the hard cap, lowered if the
    /// live EDR headroom (only known while EDR content is up) is smaller.
    var maxLevel: Double {
        var cap = Self.hardCap
        guard let since = edrSince, Date().timeIntervalSince(since) > 1.5 else { return cap }
        for screen in edrScreens() where windows[displayID(screen)] != nil {
            let headroom = Double(screen.maximumExtendedDynamicRangeColorComponentValue)
            if headroom > 1.0 { cap = min(cap, headroom) }
        }
        return cap
    }

    func apply(_ newLevel: Double) {
        let target = max(1.0, min(newLevel, Self.hardCap))
        if target <= 1.0001 {
            level = 1.0
            tearDown()
            return
        }
        guard !edrScreens().isEmpty else {
            log.notice("no EDR-capable screen; boost unavailable")
            level = 1.0
            unsupported = true
            return
        }
        level = min(target, maxLevel)
        ensureWindows()
        redraw()
        applyGamma()
        log.notice("boost level \(self.level, format: .fixed(precision: 2)) method \(self.method.rawValue, privacy: .public)")
    }

    /// Re-applies the gamma table if something (sleep, display change, another
    /// app) reset it.
    func refresh() {
        guard isOn else { return }
        if let since = edrSince, Date().timeIntervalSince(since) > 1.5, maxLevel < 1.05 {
            log.notice("screen reports no EDR headroom at this brightness; boost unavailable")
            tearDown()
            level = 1.0
            unsupported = true
            onUnsupported?()
            return
        }
        if level > maxLevel + 0.001 { apply(level); return }
        let ids = Set(edrScreens().map(displayID))
        if ids != Set(windows.keys) { rebuild(); return }
        guard method == .gamma else { return }
        for id in ids {
            var r = [Float](repeating: 0, count: 256), g = r, b = r
            var count: UInt32 = 0
            CGGetDisplayTransferByTable(id, 256, &r, &g, &b, &count)
            if count == 0 || abs(r[Int(count) - 1] - (appliedTables[id] ?? 0)) > 0.01 {
                log.notice("gamma table was reset on display \(id); reapplying")
                applyGamma()
                return
            }
        }
    }

    /// Rebuilds only if an EDR screen was added, removed or resized. macOS also
    /// posts screen-change notifications when EDR turns on, which need nothing.
    func screensChanged() {
        unsupported = false
        guard isOn else { return }
        let now = edrScreens().map { "\(displayID($0)) \($0.frame)" }.sorted()
        if now != screenSignature { rebuild() }
    }

    func rebuild() {
        let l = level
        tearDown()
        apply(l)
    }

    /// Removes every window and gives the displays back their normal colour settings.
    func tearDown() {
        for w in windows.values { w.orderOut(nil) }
        windows.removeAll()
        layers.removeAll()
        edrSince = nil
        baseTables.removeAll()
        if !appliedTables.isEmpty {
            CGDisplayRestoreColorSyncSettings()
            appliedTables.removeAll()
        }
    }

    // MARK: - Windows

    private func edrScreens() -> [NSScreen] {
        NSScreen.screens.filter { $0.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0 }
    }

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func ensureWindows() {
        guard let device else { return }
        for screen in edrScreens() {
            let id = displayID(screen)
            if windows[id] != nil { continue }
            // Gamma mode only needs EDR switched on: one point in the bottom-left
            // corner, which the panel's rounded corner hides.
            let frame = method == .overlay
                ? screen.frame
                : NSRect(x: screen.frame.minX, y: screen.frame.minY, width: 1, height: 1)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            window.sharingType = .none

            let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
            view.wantsLayer = true
            let layer = CAMetalLayer()
            layer.device = device
            layer.pixelFormat = .rgba16Float
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
            layer.isOpaque = false
            layer.frame = view.bounds
            layer.contentsScale = screen.backingScaleFactor
            layer.drawableSize = CGSize(width: max(1, frame.width * screen.backingScaleFactor),
                                        height: max(1, frame.height * screen.backingScaleFactor))
            if method == .overlay { layer.compositingFilter = "multiplyBlendMode" }
            view.layer?.addSublayer(layer)
            window.contentView = view
            window.setFrame(frame, display: false)
            window.orderFrontRegardless()
            windows[id] = window
            layers[id] = layer
            if edrSince == nil { edrSince = Date() }
        }
        screenSignature = edrScreens().map { "\(displayID($0)) \($0.frame)" }.sorted()
    }

    private func redraw() {
        guard let queue else { return }
        // Overlay: multiply in linear light by the level.
        // space, so both methods aim at the same brightness.
        let value = method == .overlay ? level : 2.0
        for layer in layers.values {
            guard let drawable = layer.nextDrawable(), let cb = queue.makeCommandBuffer() else { continue }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColor(red: value, green: value, blue: value, alpha: 1)
            cb.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
            cb.present(drawable)
            cb.commit()
        }
    }

    private func applyGamma() {
        guard method == .gamma else {
            if !appliedTables.isEmpty { CGDisplayRestoreColorSyncSettings(); appliedTables.removeAll() }
            return
        }
        // Scale the user's normal (ColorSync) table, read once per display while
        // nothing of ours is applied, so level changes don't flash.
        for id in windows.keys { _ = baseTable(id) }   // read all before setting any
        let scale = Float(level)
        for id in windows.keys {
            guard let base = baseTable(id) else { continue }
            var rs = base.r.map { $0 * scale }
            var gs = base.g.map { $0 * scale }
            var bs = base.b.map { $0 * scale }
            let err = CGSetDisplayTransferByTable(id, UInt32(rs.count), &rs, &gs, &bs)
            if err == .success { appliedTables[id] = rs[rs.count - 1] }
            else { log.error("CGSetDisplayTransferByTable failed on \(id): \(err.rawValue)") }
        }
    }

    private var baseTables: [CGDirectDisplayID: (r: [Float], g: [Float], b: [Float])] = [:]

    private func baseTable(_ id: CGDirectDisplayID) -> (r: [Float], g: [Float], b: [Float])? {
        if let cached = baseTables[id] { return cached }
        if !appliedTables.isEmpty { CGDisplayRestoreColorSyncSettings(); appliedTables.removeAll() }
        var r = [Float](repeating: 0, count: 256), g = r, b = r
        var count: UInt32 = 0
        CGGetDisplayTransferByTable(id, 256, &r, &g, &b, &count)
        let n = Int(count)
        guard n > 1 else { return nil }
        let table = (r: Array(r.prefix(n)), g: Array(g.prefix(n)), b: Array(b.prefix(n)))
        baseTables[id] = table
        return table
    }
}
