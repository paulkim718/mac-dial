
import Foundation
import AppKit
import Carbon

/// Drives Lightroom's edit sliders with the Surface Dial.
///
/// Works in both Lightroom (the cloud/App Store version) and Lightroom Classic, using the
/// behaviour both share: with the pointer hovering over a slider, Up/Down arrow nudges it
/// (Shift = bigger steps, Option = smaller steps).
///
/// Dial mapping:
///   Turn               -> nudge the slider under the pointer (Up / Down arrow)
///   Turn fast          -> bigger steps (Shift + arrow), if "Fast spin = large steps" is on
///   Hold + turn        -> move the pointer to the slider above / below
///   Click (no turn)    -> toggle Before/After view (\)
///
/// When Lightroom is not the frontmost app, the dial falls back to normal scrolling,
/// so you can leave the app in this mode all the time.
class LightroomController: Controller
{
    /// Coarse (Shift) steps when the dial is spun quickly.
    var accelerationEnabled = true

    /// Fine (Option) steps for every normal turn.
    var fineSteps = false

    /// Vertical distance between two sliders in Lightroom's edit panel, in points.
    /// Override with: defaults write com.andreasjhkarlsson.MacDial lightroomRowSpacing 22
    var rowSpacing: CGFloat {
        let v = UserDefaults.standard.double(forKey: "lightroomRowSpacing")
        return v > 0 ? CGFloat(v) : 38
    }

    /// Steps within `velocityWindow` that count as "spinning fast".
    var fastStepThreshold = 10
    private let velocityWindow: TimeInterval = 0.2

    private let fallback = ScrollController()
    private var buttonDown = false
    private var rotatedWhileDown = false
    private var forwardedDownToFallback = false
    private var recentSteps: [(time: TimeInterval, steps: Int)] = []

    private static let lightroomBundlePrefixes = [
        "com.adobe.lightroomclassic",   // Lightroom Classic (e.g. com.adobe.LightroomClassicCC7)
        "com.adobe.mas.lightroom",      // Lightroom from the Mac App Store (com.adobe.mas.lightroomCC)
        "com.adobe.lightroom",          // Lightroom from Creative Cloud, older versions
    ]

    static var lightroomIsFrontmost: Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased() else { return false }
        return lightroomBundlePrefixes.contains { id.hasPrefix($0) }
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
            // Hold + turn: hop the pointer to the next slider (clockwise = down the panel).
            rotatedWhileDown = true
            movePointer(dy: CGFloat(max(-3, min(3, steps))) * rowSpacing)
            return
        }

        let large = accelerationEnabled && isSpinningFast(adding: steps)
        var flags: CGEventFlags = []
        if large { flags.insert(.maskShift) }
        else if fineSteps { flags.insert(.maskAlternate) }

        let key = CGKeyCode(steps > 0 ? kVK_UpArrow : kVK_DownArrow)
        for _ in 0..<min(abs(steps), 20) {
            Keys.tap(keyCode: key, flags: flags.union([.maskNumericPad, .maskSecondaryFn]))
        }
    }

    // MARK: Helpers

    private func movePointer(dy: CGFloat) {
        guard let current = CGEvent(source: nil)?.location else { return }  // top-left origin
        let target = CGPoint(x: current.x, y: current.y + dy)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                mouseCursorPosition: target, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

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
        tap(keyCode: code, flags: shift ? .maskShift : [])
    }

    static func tap(keyCode code: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .privateState)  // ignore physically held modifiers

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
