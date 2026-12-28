import AppKit
import IOKit.hidsystem

/// Sends keystrokes to the frontmost app and keeps the on-screen modifier keys' state.
final class Output {
    static let shared = Output()
    static let marker: Int64 = 0x4B424431          // tags events we generate for suggestions and modifiers
    enum Latch { case off, latched, locked }

    private(set) var latches: [Modifier: Latch] = [:]
    private(set) var capsLock = false
    var onChange: () -> Void = {}
    /// Replaced in tests, so nothing is typed into the user's apps.
    var sink: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var isTest = false
    private let source = CGEventSource(stateID: .privateState)
    private var tap: CFMachPort?
    var ignoresPoint: (CGPoint) -> Bool = { _ in false }

    /// Everything that applies to the next key: on-screen modifiers and those held down elsewhere.
    var flags: CGEventFlags { latches.reduce(into: heldFlags) { if $1.value != .off { $0.formUnion($1.key.flags) } } }

    // MARK: Modifiers held on a physical keyboard, or by another program such as Apple's keyboard
    private(set) var held: Set<Modifier> = []
    /// Replaced in tests.
    var systemFlags: () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) }
    /// Counts only while macOS also says the key is down, so a missed release can never turn letters into shortcuts.
    /// fn is left out: macOS reports it for arrow and function keys as well.
    private var heldFlags: CGEventFlags {
        guard !held.isEmpty else { return [] }
        let now = systemFlags()
        return held.reduce(into: []) { if now.contains($1.mask) { $0.formUnion($1.flags) } }
    }
    /// A physical fn key only shows the function keys and makes them F1 to F12. It never reaches other keys.
    private(set) var fnHeld = false
    var fnOn: Bool { fnHeld || state(.fn) != .off }
    func modifiersChanged(_ e: CGEvent) {
        if e.getIntegerValueField(.eventSourceUserData) == Self.marker { return }
        if e.getIntegerValueField(.keyboardEventKeycode) == 63, fnHeld != e.flags.contains(.maskSecondaryFn) { fnHeld.toggle(); onChange() }
        setHeld(Set(Modifier.allCases.filter { $0 != .fn && e.flags.contains($0.mask) && state($0) != .locked }))
    }
    func forgetReleasedModifiers() {
        guard !held.isEmpty || fnHeld else { return }
        let now = systemFlags()
        if fnHeld, !now.contains(.maskSecondaryFn) { fnHeld = false; onChange() }
        setHeld(held.filter { now.contains($0.mask) })
    }
    private func setHeld(_ new: Set<Modifier>) { if new != held { held = new; onChange() } }

    func state(_ m: Modifier) -> Latch { latches[m] ?? .off }

    private var fnLocks: Bool { let s = Settings.shared; return s[.showFunctionKeys] || !s[.compactTitle] || !s[.showSuggestions] }
    /// Same cycle as the built-in keyboard: once = next key only, twice = locked, three times = off.
    func press(_ m: Modifier) {
        switch state(m) {
        case .off: latches[m] = .latched
        // With the function keys hidden, a second fn goes straight to the brightness, media and volume keys.
        case .latched where m == .fn && !fnLocks: latches[m] = .off
        case .latched: latches[m] = .locked; if m != .fn { postModifier(m, down: true) }
        case .locked: latches[m] = .off; if m != .fn { postModifier(m, down: false) }
        }
        updateTap(); onChange()
    }
    func clearLatched() {
        guard latches.values.contains(.latched) else { return }
        for (m, s) in latches where s == .latched { latches[m] = .off }
        updateTap(); onChange()
    }
    /// Never leave a modifier stuck down when quitting or hiding.
    func releaseAll() {
        for (m, s) in latches { if s == .locked && m != .fn { postModifier(m, down: false) }; latches[m] = .off }
        updateTap(); onChange()
    }

    private func postModifier(_ m: Modifier, down: Bool, held: CGEventFlags? = nil) {
        guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(m.macKeyCode), keyDown: down) else { return }
        e.type = .flagsChanged
        e.flags = held ?? lockedFlags
        e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
        sink(e)
    }
    private var lockedFlags: CGEventFlags { latches.reduce(into: []) { if $1.value == .locked { $0.formUnion($1.key.flags) } } }

    /// The marks a real keyboard sends with arrow, navigation, function and keypad keys. All other keys have none.
    static func marks(_ mac: Int) -> CGEventFlags {
        switch mac {
        case 123...126: return [.maskNumericPad, .maskSecondaryFn]
        case 114, 115, 116, 117, 119, 121,
             130, 131, 160, 176, 177, 178,         // Mission Control, Spotlight, Dictation and Do Not Disturb do nothing without it
             122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90: return .maskSecondaryFn
        case 65, 67, 69, 71, 75, 76, 78, 81...89, 91, 92: return .maskNumericPad
        default: return []
        }
    }
    /// Press and release a key, bracketed by real modifier events (the app switcher needs those to close).
    func tapKey(mac: Int, flags extra: CGEventFlags, autorepeat: Bool = false, marked: Bool = false) {
        // Keys held elsewhere are down already. They do not belong in our own corrections: Command-delete would erase the line.
        let elsewhere = marked ? [] : heldFlags
        var held = lockedFlags.union(elsewhere)
        let toHold = Modifier.allCases.filter { $0 != .fn && extra.contains($0.mask) && !elsewhere.contains($0.mask) && state($0) != .locked }
        for m in toHold { held.formUnion(m.flags); postModifier(m, down: true, held: held) }
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(mac), keyDown: down) else { continue }
            // Never taken from the event itself: a new event inherits marks from earlier ones, and an inherited fn turns letters into shortcuts.
            var f = Self.marks(mac)
            f.formUnion(held)
            if extra.contains(.maskSecondaryFn) { f.insert(.maskSecondaryFn) }
            if capsLock { f.insert(.maskAlphaShift) }
            e.flags = f
            e.setIntegerValueField(.keyboardEventKeyboardType, value: Int64(KeyboardLayout.shared.hardwareID))
            if autorepeat && down { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            if marked { e.setIntegerValueField(.eventSourceUserData, value: Self.marker) }
            sink(e)
        }
        for m in toHold.reversed() {
            held.subtract(m.flags); held.formUnion(lockedFlags); held.formUnion(elsewhere)
            postModifier(m, down: false, held: held)
        }
    }

    func insert(_ text: String) {
        if RemoteText.isFront() { return RemoteText.strokes(text).flatMap(RemoteText.events).forEach(sink) }
        // Small pieces: some apps drop long strings attached to one event.
        var units = Array(text.utf16)
        while !units.isEmpty {
            var n = min(16, units.count)
            if n < units.count, UTF16.isLeadSurrogate(units[n - 1]) { n -= 1 }
            let part = Array(units[..<n]); units.removeFirst(n)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: part.count, unicodeString: part)
                e.setIntegerValueField(.eventSourceUserData, value: Self.marker)
                sink(e)
            }
        }
    }
    func deleteBackward(_ count: Int) { for _ in 0..<count { tapKey(mac: 51, flags: [], marked: true) } }

    func perform(_ a: KeyMap.System) {
        switch a {
        case .keyCode(let c): tapKey(mac: c, flags: [])
        case .media(let type):
            if isTest { SystemControls.events(type).forEach(sink) } else { SystemControls.press(type) }
        }
    }

    // MARK: Caps Lock (kept in step with the physical key)
    private func withHID(_ body: (io_connect_t) -> Void) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        var connect: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else { return }
        defer { IOServiceClose(connect) }
        body(connect)
    }
    func refreshCapsLock() {
        guard !isTest else { return }
        let on = NSEvent.modifierFlags.contains(.capsLock)
        if on != capsLock { capsLock = on; onChange() }
    }
    func toggleCapsLock() {
        capsLock.toggle()
        if !isTest { withHID { _ = IOHIDSetModifierLockState($0, Int32(kIOHIDCapsLockState), capsLock) } }
        onChange()
    }

    // MARK: Modifiers for physical clicks and keys
    /// While a modifier is latched, add it to the next real click, so Command-click and Shift-click work.
    /// The tap exists only while it is needed.
    private func updateTap() {
        guard !isTest else { return }
        let wanted = latches.values.contains { $0 != .off }
        if wanted, tap == nil {
            let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp]
            let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                    callback: { _, type, event, _ in Output.shared.handleTap(type, event); return Unmanaged.passUnretained(event) }, userInfo: nil)
            if let tap {
                CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
            }
        } else if !wanted, let t = tap {
            CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t); tap = nil
        }
    }
    private func handleTap(_ type: CGEventType, _ e: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return }
        if e.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) { return }
        let isMouse = ![.keyDown, .keyUp].contains(type)
        if isMouse && ignoresPoint(e.location) { return }
        e.flags.formUnion(flags)
        if [.leftMouseUp, .rightMouseUp, .keyUp].contains(type) { DispatchQueue.main.async { self.clearLatched() } }
    }
}
