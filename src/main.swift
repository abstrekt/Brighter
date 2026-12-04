import AppKit

/// Brighter: no menu bar item and no window, the app lives on the brightness keys.
/// At 100% system brightness, brightness-up keeps going into the boost;
/// brightness-down takes the boost back to off before macOS dims the screen.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let booster = Booster()
    private let keys = KeyTap()
    private let hud = HUD()
    private var timer: Timer?
    private var signalSources: [DispatchSourceSignal] = []

    /// One key press moves the level by a tenth of its range.
    private var step: Double { (Booster.hardCap - 1.0) / 10 }

    func applicationDidFinishLaunching(_ notification: Notification) {
        keys.onPress = { [weak self] key, fine in self?.handleKey(key, fine: fine) ?? false }
        booster.onUnsupported = { [weak self] in
            self?.hud.show(boost: 0, heading: "Brighter", text: "Not supported")
        }
        if keys.start() {
            hud.show(boost: 0, heading: "Brighter", text: "Ready")
        } else {
            // macOS's own dialog; it adds Brighter to the Accessibility list.
            // The user turns the switch on, then the 1 s timer starts the tap.
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.booster.screensChanged()
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.booster.rebuild()
        }

        // Restore normal brightness on `pkill Brighter`, Ctrl-C and logout.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in self?.booster.tearDown(); exit(0) }
            src.resume()
            signalSources.append(src)
        }

        // Optional launch arguments, for testing:
        //   open Brighter.app --args --level 1.5 --method overlay
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--method"), i + 1 < args.count,
           let m = BoostMethod(rawValue: args[i + 1]) { booster.method = m }
        if let i = args.firstIndex(of: "--level"), i + 1 < args.count,
           let l = Double(args[i + 1]) { setLevel(l, showHUD: false) }
    }

    /// Opening the app again while it runs quits it (there is no menu to quit from).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        hud.show(boost: 0, heading: "Brighter", text: "Quit")
        booster.tearDown()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { NSApp.terminate(nil) }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        booster.tearDown()
    }

    // MARK: - Brightness keys

    /// With brightness control available, the app takes every brightness key
    /// press and sets the brightness itself, so only its own pop-up ever shows:
    /// up past 100% becomes boost, down removes the boost before dimming.
    /// Without it (or on a screen that can't boost), macOS handles the keys
    /// except the ones that change the boost.
    private func handleKey(_ key: KeyTap.Key, fine: Bool) -> Bool {
        guard SystemBrightness.canSet, !booster.unsupported, let current = SystemBrightness.read() else {
            return handleBoostOnly(key)
        }
        let unit: Float = fine ? 1.0 / 64 : 1.0 / 16     // macOS's own key steps
        let notch = (current / unit).rounded()
        switch key {
        case .up:
            if current < 0.999 {
                setSystemBrightness(min(1, (notch + 1) * unit))
            } else {
                setLevel(booster.level + step, showHUD: true)
                if booster.unsupported { return false }     // found out just now
            }
        case .down:
            if booster.isOn {
                setLevel(booster.level - step, showHUD: true)
            } else {
                setSystemBrightness(max(0, (notch - 1) * unit))
            }
        }
        return true
    }

    /// Fallback when brightness can't be set: only the boost presses are taken.
    private func handleBoostOnly(_ key: KeyTap.Key) -> Bool {
        switch key {
        case .up:
            guard SystemBrightness.isAtMax(), !booster.unsupported else { return false }
            setLevel(booster.level + step, showHUD: true)
            return !booster.unsupported
        case .down:
            guard booster.isOn else { return false }
            setLevel(booster.level - step, showHUD: true)
            return true
        }
    }

    private var rampGeneration = 0

    /// Moves system brightness to `target` in a few small steps (about 0.1 s),
    /// like macOS's own fade, and shows the pop-up at the target.
    private func setSystemBrightness(_ target: Float) {
        rampGeneration += 1
        let generation = rampGeneration
        let start = SystemBrightness.read() ?? target
        let frames = 6
        for i in 1...frames {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16 * i)) { [weak self] in
                guard self?.rampGeneration == generation else { return }
                SystemBrightness.set(start + (target - start) * Float(i) / Float(frames))
            }
        }
        hud.show(normal: Double(target), boost: 0, text: "")
        // Fill in the nits once the ramp has reached the target.
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(16 * frames + 30)) { [weak self] in
            guard let self, self.rampGeneration == generation, let n = SystemBrightness.estimatedNits() else { return }
            self.hud.updateText(String(format: "≈%.0f nits", n))
        }
    }

    private func setLevel(_ value: Double, showHUD: Bool) {
        let snapped = (value / step).rounded() * step   // keep 1.0 reachable exactly
        booster.apply(snapped)
        guard showHUD else { return }
        let fraction = (booster.level - 1.0) / (Booster.hardCap - 1.0)
        let base = SystemBrightness.estimatedNits() ?? 500
        let text = booster.isOn
            ? String(format: "%.1f× · ≈%.0f nits", booster.level, base * booster.level)
            : String(format: "≈%.0f nits", base)
        hud.show(normal: 1, boost: fraction, text: text)
    }

    // MARK: - Periodic check

    private var lastLoggedBrightness: Float = -2

    private func tick() {
        // Logged only. The boost doesn't turn itself off when brightness dips:
        // auto-brightness dips it on its own, which switched the boost off
        // right after the user turned it on.
        if let b = SystemBrightness.read(), abs(b - lastLoggedBrightness) > 0.0005 {
            log.notice("system brightness \(b, format: .fixed(precision: 4))")
            lastLoggedBrightness = b
        }
        booster.refresh()
        // Shows "Ready" the moment the Accessibility switch is turned on.
        if !keys.isRunning, keys.start() { hud.show(boost: 0, heading: "Brighter", text: "Ready") }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
