import AppKit

/// Same behavior as the app "No drag release delay" 0.13: whenever a trackpad frame has no fingers on it,
/// the left mouse button is released where the pointer is, so a drag ends at once.
enum DragRelease {
    private typealias Callback = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
    private static let lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static var device: UnsafeMutableRawPointer?
    static var enabled = false
    /// Replaced in tests, so nothing is clicked.
    static var post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }

    @discardableResult static func start() -> Bool {
        if device != nil { return true }
        guard let create = dlsym(lib, "MTDeviceCreateDefault"), let register = dlsym(lib, "MTRegisterContactFrameCallback"), let begin = dlsym(lib, "MTDeviceStart"),
              let d = unsafeBitCast(create, to: (@convention(c) () -> UnsafeMutableRawPointer?).self)() else { return false }
        device = d
        unsafeBitCast(register, to: (@convention(c) (UnsafeMutableRawPointer, Callback) -> Void).self)(d) { _, list, fingers, time, _ in DragRelease.frame(fingers: fingers); GestureReader.frame(list, fingers, time); return 0 }
        _ = unsafeBitCast(begin, to: (@convention(c) (UnsafeMutableRawPointer, Int32) -> Int32).self)(d, 0)
        return true
    }
    static var isRunning: Bool {
        guard let device, let f = dlsym(lib, "MTDeviceIsRunning") else { return false }
        return unsafeBitCast(f, to: (@convention(c) (UnsafeMutableRawPointer) -> Bool).self)(device)
    }
    static func frame(fingers: Int32) {
        guard fingers == 0, enabled, let here = CGEvent(source: nil)?.location,
              let e = CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .leftMouseUp, mouseCursorPosition: here, mouseButton: .left) else { return }
        post(e)
    }
}

/// Same behavior as the app cmdX 1.6.0: in Finder, Command-X marks files (it copies them) and the next Command-V moves them.
final class CutAndMove {
    static let shared = CutAndMove()
    static let marker: Int64 = 0x636D6458          // "cmdX", the same mark the original puts on its own keys
    var enabled = false
    // Replaced in tests.
    var finderIsFront: () -> Bool = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" }
    var changeCount: () -> Int = { NSPasteboard.general.changeCount }
    var post: (CGEvent) -> Void = { $0.post(tap: .cgAnnotatedSessionEventTap) }
    /// The clipboard's change count once Finder has copied the marked files.
    private var cut: Int?
    private var tap: CFMachPort?

    /// Has its own thread, so a busy keyboard never holds up typing. Fails until Accessibility access is granted.
    func start() {
        guard tap == nil else { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.flagsChanged.rawValue)
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            CutAndMove.shared.handle(type, event) ? Unmanaged.passUnretained(event) : nil
        }, userInfo: nil) else { return }
        tap = t
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            CFRunLoopRun()
        }
        thread.name = "cut and move"; thread.qualityOfService = .userInteractive; thread.start()
    }

    /// Returns false if the key must not reach Finder.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return false }
        guard enabled, type == .keyDown, e.getIntegerValueField(.eventSourceUserData) != Self.marker,
              // Shift is allowed, as in the original.
              e.flags.intersection([.maskCommand, .maskControl, .maskAlternate]) == .maskCommand else { return true }
        let key = e.getIntegerValueField(.keyboardEventKeycode)
        guard [7, 8, 9].contains(key), finderIsFront() else { return true }
        switch key {
        case 7:                                     // X: copy instead, and remember that copy
            cut = changeCount() + 1
            send(8, .maskCommand)
            return false
        case 8:                                     // C: an ordinary copy, so the next paste copies
            cut = nil
            return true
        default:                                    // V: move, but only if nothing else was copied since
            guard let expected = cut else { return true }
            cut = nil
            guard expected == changeCount() else { return true }
            send(9, [.maskCommand, .maskAlternate])
            return false
        }
    }
    private func send(_ key: CGKeyCode, _ flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return }
        for e in [down, up] { e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: Self.marker) }
        post(down); post(up)
    }
}

/// Starts both only in the running app, never in tests and tools.
enum Extras {
    private static var active = false
    static var allowed = true
    static func start() {
        guard allowed else { return }
        active = true; apply()
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { _ in apply() }
    }
    /// Also called when Accessibility access has been granted.
    static func apply() {
        guard active else { return }
        DragRelease.enabled = Settings.shared[.dragRelease]
        GestureReader.wanted = Settings.shared.showGesture
        if DragRelease.enabled || GestureReader.wanted != .none { DragRelease.start() }
        RemoteDictation.shared.enabled = Settings.shared[.remoteDictation]
        RemoteDictation.shared.start(); RemoteDictation.shared.update()
        CutAndMove.shared.enabled = Settings.shared[.cutAndMove]
        if CutAndMove.shared.enabled { CutAndMove.shared.start() }
    }
}
