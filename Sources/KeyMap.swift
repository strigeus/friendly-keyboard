import AppKit
import Carbon.HIToolbox

extension CGEventFlags {
    static let keyboardModifiers: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
}

enum Modifier: CaseIterable, Hashable {
    case shift, control, option, command, fn
    /// Device-independent flag plus the "left key" bit real keyboards send.
    var flags: CGEventFlags {
        switch self {
        case .shift: return CGEventFlags(rawValue: CGEventFlags.maskShift.rawValue | 0x2)
        case .control: return CGEventFlags(rawValue: CGEventFlags.maskControl.rawValue | 0x1)
        case .option: return CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x20)
        case .command: return CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x8)
        case .fn: return .maskSecondaryFn
        }
    }
    var mask: CGEventFlags {
        switch self {
        case .shift: return .maskShift
        case .control: return .maskControl
        case .option: return .maskAlternate
        case .command: return .maskCommand
        case .fn: return .maskSecondaryFn
        }
    }
    var macKeyCode: Int {
        switch self { case .shift: return 56; case .control: return 59; case .option: return 58; case .command: return 55; case .fn: return 63 }
    }
    static func from(usb: Int) -> Modifier? {
        switch usb {
        case 224, 228: return .control
        case 225, 229: return .shift
        case 226, 230: return .option
        case 227, 231: return .command
        case 232: return .fn
        default: return nil
        }
    }
}

enum KeyMap {
    static let capsLockUSB = 57
    static let usbToMac: [Int: Int] = {
        var m: [Int: Int] = [:]
        // a…z
        for (i, c) in [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6].enumerated() { m[4 + i] = c }
        // 1…0
        for (i, c) in [18, 19, 20, 21, 23, 22, 26, 28, 25, 29].enumerated() { m[30 + i] = c }
        m.merge([40: 36, 41: 53, 42: 51, 43: 48, 44: 49, 45: 27, 46: 24, 47: 33, 48: 30, 49: 42, 50: 42, 51: 41, 52: 39, 53: 50,
                 54: 43, 55: 47, 56: 44, 57: 57, 74: 115, 75: 116, 76: 117, 77: 119, 78: 121, 79: 124, 80: 123, 81: 125, 82: 126, 100: 10]) { $1 }
        // F1…F12
        for (i, c) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated() { m[58 + i] = c }
        // keypad
        m.merge([83: 71, 84: 75, 85: 67, 86: 78, 87: 69, 88: 76, 89: 83, 90: 84, 91: 85, 92: 86, 93: 87, 94: 88, 95: 89, 96: 91, 97: 92, 98: 82, 99: 65]) { $1 }
        return m
    }()

    /// Glyphs for keys that do not produce characters.
    static let symbols: [Int: String] = [40: "⏎", 42: "⌫", 43: "⇥", 57: "⇪", 76: "⌦", 224: "⌃", 225: "⇧", 226: "⌥", 227: "⌘", 228: "⌃", 229: "⇧",
                                         230: "⌥", 231: "⌘", 232: "fn", 41: "esc", 79: "▶", 80: "◀", 81: "▼", 82: "▲", 44: " "]
    static let spokenNames: [Int: String] = [40: "Return", 41: "Escape", 42: "Delete", 43: "Tab", 44: "Space", 57: "Caps Lock", 76: "Forward Delete", 79: "Right Arrow",
                                            80: "Left Arrow", 81: "Down Arrow", 82: "Up Arrow", 224: "Control", 225: "Shift", 226: "Option", 227: "Command",
                                            228: "Control", 229: "Shift", 230: "Option", 231: "Command", 232: "Function"]

    enum System { case keyCode(Int), media(Int) }
    /// What F1…F12 do when fn is not held: SF Symbol, spoken name, and the event to send.
    static let functionActions: [Int: (symbol: String, name: String, action: System)] = [
        58: ("sun.min", "Brightness Down", .media(3)), 59: ("sun.max", "Brightness Up", .media(2)),
        60: ("rectangle.3.group", "Mission Control", .keyCode(160)), 61: ("magnifyingglass", "Spotlight", .keyCode(177)),
        62: ("mic", "Dictation", .keyCode(176)), 63: ("moon", "Do Not Disturb", .keyCode(178)),
        64: ("backward", "Rewind", .media(20)), 65: ("playpause", "Play or Pause", .media(16)), 66: ("forward", "Fast Forward", .media(19)),
        67: ("speaker.slash", "Mute", .media(7)), 68: ("speaker.wave.1", "Volume Down", .media(1)), 69: ("speaker.wave.3", "Volume Up", .media(0)),
    ]
}

/// Translates key codes to characters using whatever keyboard layout is active, including custom ones.
final class KeyboardLayout {
    static let shared = KeyboardLayout()
    private var data: Data?
    private var cache: [String: (String, UInt32)] = [:]
    var hardwareID = 44 { didSet { cache.removeAll() } }

    init() { refresh() }
    func refresh() {
        cache.removeAll()
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return }
        data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
    }

    /// Returns the text produced and the dead-key state left behind (non-zero means the key is a dead key).
    func translate(mac: Int, flags: CGEventFlags, capsLock: Bool = false, deadState: UInt32 = 0) -> (text: String, dead: UInt32) {
        let id = "\(mac)/\(flags.intersection(.keyboardModifiers).rawValue)/\(capsLock)/\(deadState)"
        if let hit = cache[id] { return hit }
        guard let data else { return ("", 0) }
        var mods: UInt32 = 0
        if flags.contains(.maskShift) { mods |= UInt32(shiftKey >> 8) }
        if flags.contains(.maskAlternate) { mods |= UInt32(optionKey >> 8) }
        if flags.contains(.maskControl) { mods |= UInt32(controlKey >> 8) }
        if flags.contains(.maskCommand) { mods |= UInt32(cmdKey >> 8) }
        if capsLock { mods |= UInt32(alphaLock >> 8) }
        func run(_ start: UInt32, _ options: OptionBits) -> (String, UInt32) {
            var dead = start, length = 0
            var chars = [UniChar](repeating: 0, count: 8)
            _ = data.withUnsafeBytes { raw in
                UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(mac), UInt16(kUCKeyActionDown), mods,
                               UInt32(hardwareID), options, &dead, chars.count, &length, &chars)
            }
            return (String(utf16CodeUnits: chars, count: length), dead)
        }
        var (text, dead) = run(deadState, 0)
        if text.isEmpty && dead != 0 { text = run(0, OptionBits(kUCKeyTranslateNoDeadKeysMask)).0 }
        cache[id] = (text, dead)
        return (text, dead)
    }
}
