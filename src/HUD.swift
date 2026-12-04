import AppKit

/// The boost pop-up, styled after macOS's own "Display" brightness panel
/// (glass panel under the menu bar, top-right, title plus a thin slider between
/// two sun icons). macOS's panel can't show the boost, so this one takes over
/// for the presses the app handles.
///
/// The slider is one combined range like BetterDisplay's: the first part is
/// normal brightness (always full while boosting), the rest is the boost.
final class HUD {
    // Measured from a screenshot of the native panel, in points.
    private static let size = NSSize(width: 288, height: 62)
    private static let gapBelowMenuBar: CGFloat = 11
    private static let rightMargin: CGFloat = 26
    /// Share of the bar that stands for normal brightness: macOS's 16 key steps
    /// out of 16 + the boost's 10.
    static let normalShare = 16.0 / 26.0

    private let panel: NSPanel
    private let title = NSTextField(labelWithString: "Display")
    private let detail = NSTextField(labelWithString: "")
    fileprivate var detailLabel: NSTextField { detail }
    private let bar = CombinedBar()
    private var hideWork: DispatchWorkItem?

    init() {
        let size = Self.size
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.alphaValue = 0

        let content = NSView(frame: NSRect(origin: .zero, size: size))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.frame = NSRect(x: 16, y: 34, width: 110, height: 18)
        detail.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .right
        detail.frame = NSRect(x: size.width - 16 - 150, y: 34, width: 150, height: 18)

        let small = NSImageView(frame: NSRect(x: 14, y: 10, width: 14, height: 14))
        small.image = NSImage(systemSymbolName: "sun.min.fill", accessibilityDescription: nil)
        small.contentTintColor = .labelColor
        let large = NSImageView(frame: NSRect(x: size.width - 14 - 18, y: 8, width: 18, height: 18))
        large.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)
        large.contentTintColor = .labelColor
        bar.frame = NSRect(x: 36, y: 10, width: size.width - 36 - 38, height: 14)
        for v in [title, detail, small, large, bar] { content.addSubview(v) }

        panel.contentView = Self.glass(wrapping: content, size: size)
    }

    /// Liquid Glass on macOS 26 and later, a blurred HUD material before that.
    private static func glass(wrapping content: NSView, size: NSSize) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
            glass.cornerRadius = 22
            glass.contentView = content
            return glass
        }
        let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 22
        blur.layer?.masksToBounds = true
        blur.addSubview(content)
        return blur
    }

    /// - Parameters:
    ///   - normal: system brightness, 0...1.
    ///   - boost: 0 = no boost, 1 = boost at its cap.
    ///   - heading: the panel title.
    ///   - text: small right-aligned text, such as "Boost 1.5×".
    func show(normal: Double = 1, boost: Double, heading: String = "Display", text: String) {
        bar.normal = normal
        bar.boost = boost
        title.stringValue = heading
        detail.stringValue = text
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let screen {
            let top = screen.visibleFrame.maxY   // bottom edge of the menu bar
            panel.setFrameOrigin(NSPoint(x: screen.frame.maxX - Self.rightMargin - Self.size.width,
                                         y: top - Self.gapBelowMenuBar - Self.size.height))
        }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                self?.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if self?.panel.alphaValue == 0 { self?.panel.orderOut(nil) }
            })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }
}

extension HUD {
    /// Changes only the small right-hand text while the pop-up is showing.
    func updateText(_ text: String) { detailLabel.stringValue = text }
}

/// Thin track like the native slider. White fill up to the normal-brightness
/// share, then a warm fill for the boost, and a white pill thumb at the end.
private final class CombinedBar: NSView {
    var normal: Double = 1 { didSet { needsDisplay = true } }
    var boost: Double = 0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let trackHeight: CGFloat = 4
        let track = NSRect(x: 0, y: bounds.midY - trackHeight / 2, width: bounds.width, height: trackHeight)
        let r = trackHeight / 2
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        NSBezierPath(roundedRect: track, xRadius: r, yRadius: r).fill()

        let boosting = boost > 0
        let normalEnd = track.width * HUD.normalShare * (boosting ? 1 : max(0, min(1, normal)))
        let fraction = boosting ? HUD.normalShare + (1 - HUD.normalShare) * min(1, boost) : normalEnd / track.width
        let end = track.width * fraction

        NSColor.white.setFill()
        if normalEnd > 0 {
            NSBezierPath(roundedRect: NSRect(x: track.minX, y: track.minY, width: normalEnd, height: trackHeight),
                         xRadius: r, yRadius: r).fill()
        }
        if end > normalEnd {
            NSColor.systemYellow.setFill()
            NSBezierPath(roundedRect: NSRect(x: normalEnd - r, y: track.minY, width: end - normalEnd + r,
                                             height: trackHeight), xRadius: r, yRadius: r).fill()
        }
        // Thumb: a white pill, as on the native slider.
        let thumb = NSRect(x: min(max(0, end - 11), bounds.width - 22), y: bounds.midY - 6, width: 22, height: 12)
        NSColor.white.setFill()
        NSBezierPath(roundedRect: thumb, xRadius: 6, yRadius: 6).fill()
    }
}
