import CoreGraphics
import Foundation

/// Reads and sets the built-in display's user brightness (0...1).
/// macOS has no public API for this, so it uses the private DisplayServices
/// framework, loaded at run time. If it is missing, `read` returns nil and the
/// app treats brightness as unknown (keys then pass through untouched).
enum SystemBrightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let handle: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)

    private static let getFn: GetFn? = {
        guard let handle, let sym = dlsym(handle, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetFn.self)
    }()

    private static let setFn: SetFn? = {
        guard let handle, let sym = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
        return unsafeBitCast(sym, to: SetFn.self)
    }()

    /// True when the app can both read and set brightness, so it can handle the
    /// keys itself and macOS's own pop-up never shows.
    static var canSet: Bool { getFn != nil && setFn != nil && builtInID() != nil }

    private static func builtInID() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 })
    }

    /// Brightness of the first built-in display, or nil if it can't be read.
    static func read() -> Float? {
        guard let fn = getFn, let id = builtInID() else { return nil }
        var value: Float = -1
        guard fn(id, &value) == 0, value >= 0 else { return nil }
        return value
    }

    private static let linearFn: GetFn? = {
        guard let handle, let sym = dlsym(handle, "DisplayServicesGetLinearBrightness") else { return nil }
        return unsafeBitCast(sym, to: GetFn.self)
    }()

    /// Estimated light output in nits, or nil if unknown. macOS doesn't report
    /// nits, so this scales its linear brightness: on a 14-inch M1 Pro, linear
    /// brightness is 0.80 at 100%, where Apple's spec says 500 nits.
    static func estimatedNits() -> Double? {
        guard let fn = linearFn, let id = builtInID() else { return nil }
        var value: Float = -1
        guard fn(id, &value) == 0, value >= 0 else { return nil }
        return Double(value) * 625
    }

    @discardableResult
    static func set(_ value: Float) -> Bool {
        guard let fn = setFn, let id = builtInID() else { return false }
        return fn(id, max(0, min(1, value))) == 0
    }

    static func isAtMax() -> Bool {
        guard let b = read() else { return false }
        return b >= 0.999
    }
}
