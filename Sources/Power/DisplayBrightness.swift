import CoreGraphics
import Foundation

protocol DisplayBrightness {
    func read() -> Float?
    func set(_ level: Float) -> Bool
}

final class MacBookBrightness: DisplayBrightness {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    /// Apple silicon exposes hardware brightness through this private system framework.
    /// Resolve it on demand so ordinary sessions also work if macOS removes the interface.
    private lazy var framework = CFBundleCreate(nil, URL(
        fileURLWithPath: "/System/Library/PrivateFrameworks/DisplayServices.framework"
    ) as CFURL)

    func read() -> Float? {
        guard let display = builtInDisplay(), let framework,
              let symbol = CFBundleGetFunctionPointerForName(framework, "DisplayServicesGetBrightness" as CFString)
        else { return nil }
        let getBrightness = unsafeBitCast(symbol, to: GetBrightness.self)
        var level: Float = 0
        guard getBrightness(display, &level) == 0, (0 ... 1).contains(level) else { return nil }
        return level
    }

    func set(_ level: Float) -> Bool {
        guard let display = builtInDisplay(), let framework,
              let symbol = CFBundleGetFunctionPointerForName(framework, "DisplayServicesSetBrightness" as CFString)
        else { return false }
        return unsafeBitCast(symbol, to: SetBrightness.self)(display, level) == 0
    }

    private func builtInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }
}
