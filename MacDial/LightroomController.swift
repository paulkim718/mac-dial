
import Foundation
import AppKit
import Carbon

/// Drives Lightroom Classic's Develop sliders with the Surface Dial.
///
/// Lightroom Classic has built-in keys for this:
///   `.` / `,`  select next / previous setting in the Basic panel
///   `+` / `-`  increase / decrease the selected setting
///   Shift + `+` / `-`  same, in larger increments
///
/// Dial mapping:
///   Turn               -> adjust the selected setting (+ / -)
///   Turn fast          -> adjust in large increments (Shift + / -), if acceleration is on
///   Hold + turn        -> move to the next / previous setting (. / ,)
///   Click (no turn)    -> toggle Before/After view (\)
///
/// When Lightroom is not the frontmost app, the dial falls back to normal scrolling,
/// so you can leave the app in this mode all the time.
class LightroomController: Controller
{
    /// Turn on/off coarse (Shift) increments when the dial is spun quickly.
    var accelerationEnabled = true

    /// Steps within `velocityWindow` that count as "spinning fast".
    var fastStepThreshold = 10
    private let velocityWindow: TimeInterval = 0.2

    private let fallback = ScrollController()
    private var buttonDown = false
    private var rotatedWhileDown = false
    private var forwardedDownToFallback = false
    private var recentSteps: [(time: TimeInterval, steps: Int)] = []

    private static let lightroomBundlePrefixes = [
        "com.adobe.LightroomClassic",   // Lightroom Classic (e.g. com.adobe.LightroomClassicCC7)
        "com.adobe.Lightroom",          // older Lightroom versions
    ]

    static var lightroomIsFrontmost: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return false }
        return lightroomBundlePrefixes.contains { id.lowercased().hasPrefix($0.lowercased()) }
    }

    // MARK: Controller

    func onDown() {
        buttonDown = true
        rotatedWhileDown = false
        forwardedDownToFallback = !LightroomController.lightroomIsFrontmost
        if forwardedDownToFallback {
            fallback.onDown()
        }
    }

    func onUp() {
        defer { buttonDown = false }

        if forwardedDownToFallback {
            fallback.onUp()
            return
        }
        if !rotatedWhileDown {
            Keys.tap("\\")  // Before/After toggle
        }
    }

    func onRotate(_ rotation: Dial.Rotation, _ scrollDirection: Int) {
        guard LightroomController.lightroomIsFrontmost else {
            fallback.onRotate(rotation, scrollDirection)
            return
        }

        var steps: Int
        switch rotation {
        case .Clockwise(let d): steps = d
        case .CounterClockwise(let d): steps = -d
        }
        if steps == 0 { return }

        if buttonDown {
            // Hold + turn: pick a different setting.
            rotatedWhileDown = true
            let key = steps > 0 ? "." : ","
            for _ in 0..<min(abs(steps), 3) {   // never skip more than a few settings at once
                Keys.tap(key)
            }
            return
        }

        let large = accelerationEnabled && isSpinningFast(adding: steps)
        let increase = steps > 0
        for _ in 0..<min(abs(steps), 20) {
            Keys.tap(increase ? "+" : "-", shift: large)
        }
    }

    // MARK: Velocity

    private func isSpinningFast(adding steps: Int) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        recentSteps.append((now, abs(steps)))
        recentSteps.removeAll { now - $0.time > velocityWindow }
        let total = recentSteps.reduce(0) { $0 + $1.steps }
        return total >= fastStepThreshold
    }
}

/// Posts key presses, looking keys up by character in the *current* keyboard
/// layout so it works on non-US layouts too (e.g. "+" is its own key on German layouts).
enum Keys
{
    private static var cache: [String: CGKeyCode] = [:]
    private static var observer: NSObjectProtocol?
    private static let lock = NSLock()   // tap() runs on the HID thread, layout changes arrive elsewhere

    // US-layout fallbacks if lookup fails.
    private static let usFallback: [String: CGKeyCode] = [
        "+": CGKeyCode(kVK_ANSI_Equal),
        "=": CGKeyCode(kVK_ANSI_Equal),
        "-": CGKeyCode(kVK_ANSI_Minus),
        ".": CGKeyCode(kVK_ANSI_Period),
        ",": CGKeyCode(kVK_ANSI_Comma),
        "\\": CGKeyCode(kVK_ANSI_Backslash),
    ]

    static func tap(_ character: String, shift: Bool = false) {
        guard let code = keyCode(for: character) else { return }
        let source = CGEventSource(stateID: .privateState)  // ignore physically held modifiers
        let flags: CGEventFlags = shift ? .maskShift : []

        if let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true) {
            down.flags = flags
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) {
            up.flags = flags
            up.post(tap: .cghidEventTap)
        }
    }

    static func keyCode(for character: String) -> CGKeyCode? {
        lock.lock(); defer { lock.unlock() }
        startObservingLayoutChanges()
        if let code = cache[character] { return code }

        var code = lookup(character)
        // On US layouts "+" is Shift+"=", and Lightroom accepts the unshifted "=" key for "+".
        if code == nil && character == "+" { code = lookup("=") }
        if code == nil { code = usFallback[character] }

        if let code = code { cache[character] = code }
        return code
    }

    private static func startObservingLayoutChanges() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main) { _ in
            lock.lock(); cache.removeAll(); lock.unlock()
        }
    }

    /// Finds the key that produces `character` with no modifiers in the current layout.
    private static func lookup(_ character: String) -> CGKeyCode? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data

        return data.withUnsafeBytes { raw -> CGKeyCode? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else {
                return nil
            }
            for code in 0..<128 {
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 4)
                var length = 0
                let status = UCKeyTranslate(layout,
                                            UInt16(code),
                                            UInt16(kUCKeyActionDisplay),
                                            0,
                                            UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                            &deadKeyState,
                                            chars.count,
                                            &length,
                                            &chars)
                if status == noErr && length > 0 &&
                    String(utf16CodeUnits: chars, count: length) == character {
                    return CGKeyCode(code)
                }
            }
            return nil
        }
    }
}
