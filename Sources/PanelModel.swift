import AppKit
import Carbon.HIToolbox

struct KeyPress { var macKeyCode: Int; var modifiers: CGEventFlags; var delay: Double = 0 }

enum KeyAction {
    case key(usb: Int)                 // an ordinary keyboard key; follows the active keyboard layout
    case macro([KeyPress])             // a custom button that sends one or more shortcuts
    case panelList
    case suggestion(String)
    case typeClipboard                 // types the copied text into a remote desktop window
    case undo                          // takes back the last suggestion
    case unsupported(String)
}

struct Key {
    var rect: NSRect                   // unscaled panel coordinates, top-left origin
    var hasNotch = false               // the ISO return key
    var fontSize: CGFloat = 22
    var text: String?
    var color: NSColor?
    var action: KeyAction
    var name: String?                  // read aloud, if the text on the key is only a sign
    var isSuggestion: Bool { switch action { case .suggestion, .undo, .typeClipboard: return true; default: return false } }
}

struct Panel {
    var id: String, name: String, size: NSSize, hardwareID: Int, keys: [Key]
}

/// The standard keyboard, and the panels made in Apple's Panel Editor, which can be chosen from the menu and stay editable there.
enum PanelStore {
    static var userConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.AssistiveControl/dwellControlUserPanels1.ascconfig/Contents/Resources/PanelDefinitions.plist")
    }

    static func load(from url: URL = userConfigURL) -> [Panel] {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let panels = root["Panels"] as? [String: [String: Any]] else { return [] }
        return panels.values
            .sorted { ($0["DisplayOrder"] as? Int ?? 0) < ($1["DisplayOrder"] as? Int ?? 0) }
            .compactMap(parse).filter { !$0.keys.isEmpty }
    }

    static func parse(_ p: [String: Any]) -> Panel? {
        guard let id = p["ID"] as? String else { return nil }
        var keys: [Key] = []
        func walk(_ objects: [[String: Any]], _ origin: NSPoint) {
            for o in objects {
                let r = NSRectFromString(o["Rect"] as? String ?? "").offsetBy(dx: origin.x, dy: origin.y)
                if let children = o["PanelObjects"] as? [[String: Any]] { walk(children, r.origin); continue }
                guard o["PanelObjectType"] as? String == "Button" else { continue }
                var key = Key(rect: r, action: action(o["Actions"] as? [[String: Any]] ?? []))
                key.hasNotch = o["ExtraRect"] != nil
                key.fontSize = CGFloat((o["FontSize"] as? NSNumber)?.doubleValue ?? 22)
                key.text = o["DisplayText"] as? String
                if let c = (o["DisplayColor"] as? String)?.split(separator: " ").compactMap({ Double($0) }), c.count == 4 {
                    key.color = NSColor(calibratedRed: c[0], green: c[1], blue: c[2], alpha: c[3]).usingColorSpace(.sRGB)
                }
                keys.append(key)
            }
        }
        walk(p["PanelObjects"] as? [[String: Any]] ?? [], .zero)
        let bounds = keys.reduce(NSRect.zero) { $0.union($1.rect) }
        let size = (p["Rect"] as? String).map { NSRectFromString($0).size } ?? .zero
        return Panel(id: id, name: p["Name"] as? String ?? "Keyboard",
                     size: NSSize(width: max(size.width, bounds.maxX), height: max(size.height, bounds.maxY)),
                     hardwareID: p["KeyboardHWID"] as? Int ?? 44, keys: keys)
    }

    private static func action(_ actions: [[String: Any]]) -> KeyAction {
        var presses: [KeyPress] = []
        for a in actions {
            let type = a["ActionType"] as? String ?? ""
            guard type == "ActionPerformKeyMacro",
                  let events = (a["ActionParam"] as? [String: Any])?["Events"] as? [[String: Any]] else { return .unsupported(type) }
            var last = 0.0
            for e in events {
                guard e["ActionType"] as? String == "ActionPressKeyCode", let q = e["ActionParam"] as? [String: Any] else {
                    return .unsupported(e["ActionType"] as? String ?? type)
                }
                let mods = CGEventFlags(rawValue: (q["Modifiers"] as? NSNumber)?.uint64Value ?? 0).intersection(.keyboardModifiers)
                let usb = (q["USBKeyCode"] as? NSNumber)?.intValue
                if events.count == 1, actions.count == 1, let usb, mods.isEmpty { return .key(usb: usb) }
                guard let code = (q["MacKeyCode"] as? NSNumber)?.intValue ?? usb.flatMap({ KeyMap.usbToMac[$0] }) else { return .unsupported(type) }
                let offset = (e["ActionRecordedOffset"] as? NSNumber)?.doubleValue ?? 0
                presses.append(KeyPress(macKeyCode: code, modifiers: mods, delay: presses.isEmpty ? 0 : min(0.5, max(0.03, offset - last))))
                last = offset
            }
        }
        return presses.isEmpty ? .unsupported("Empty") : .macro(presses)
    }

    /// Apple's standard ISO keyboard.
    static let standard: Panel = {
        var keys: [Key] = []
        func row(_ y: CGFloat, _ x0: CGFloat, _ items: [(Int, CGFloat)]) {
            var x = x0
            for (usb, w) in items { keys.append(Key(rect: NSRect(x: x, y: y, width: w, height: 37), action: .key(usb: usb))); x += w + 2 }
        }
        row(0, 0, [100, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 45, 46].map { ($0, 38) } + [(42, 58)])
        row(40, 0, [(43, 58)] + [20, 26, 8, 21, 23, 28, 24, 12, 18, 19, 47, 48].map { ($0, 38) })
        row(80, 0, [(57, 68)] + [4, 22, 7, 9, 10, 11, 13, 14, 15, 51, 52, 49].map { ($0, 38) })
        keys.append(Key(rect: NSRect(x: 540, y: 40, width: 38, height: 77), hasNotch: true, action: .key(usb: 40)))
        row(120, 0, [(225, 48)] + [53, 29, 27, 6, 25, 5, 17, 16, 54, 55, 56].map { ($0, 38) } + [(229, 88)])
        row(160, 0, [(232, 38), (224, 38), (226, 38), (227, 48), (44, 198), (231, 48), (230, 38)])
        for (usb, x, y) in [(82, 500, 160), (80, 460, 180), (81, 500, 180), (79, 540, 180)] {
            keys.append(Key(rect: NSRect(x: x, y: y, width: 38, height: 17), fontSize: 8, action: .key(usb: usb)))
        }
        return Panel(id: "builtin.standard", name: "Keyboard", size: NSSize(width: 578, height: 197), hardwareID: 44, keys: keys)
    }()

    /// The American shape: a flat Return key, and a long left Shift key instead of the key next to it.
    static let american: Panel = {
        var p = standard; p.hardwareID = 40
        func key(_ usb: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> Key { Key(rect: NSRect(x: x, y: y, width: w, height: 37), action: .key(usb: usb)) }
        p.keys.removeAll { if case .key(let usb) = $0.action { return [100, 53, 49, 40, 225].contains(usb) }; return false }
        p.keys = [key(53, 0, 0, 38)] + p.keys + [key(49, 540, 40, 38), key(40, 510, 80, 68), key(225, 0, 120, 88)]
        return p
    }()
    /// The shape of the Mac's own keyboard, found once so that keys sent by this app cannot change the answer.
    private static let macIsISO = KBGetLayoutType(Int16(LMGetKbdType())) == UInt32(kKeyboardISO)
    static func isANSI(_ shape: String) -> Bool { shape == "ansi" || shape != "iso" && !macIsISO }

    static let deleteWord = "⌫W"
    static let editingRowHeight: CGFloat = 25
    /// The standard keyboard as it is set up in the settings: with the row of editing keys on top, and large arrow keys.
    static func configured(_ settings: Settings = .shared) -> Panel {
        var p = isANSI(settings.keyShape) ? american : standard
        if settings[.largeArrows] { p.keys = withLargeArrows(p.keys) }
        let row = settings.editingRow
        if settings[.editingKeys], !row.isEmpty {
            for i in p.keys.indices { p.keys[i].rect.origin.y += editingRowHeight }
            p.keys = RowKey.layOut(row, width: p.size.width, height: editingRowHeight) + p.keys
            p.size.height += editingRowHeight
        }
        return p
    }
    /// Full-height arrow keys, which are easier to hit. The right Shift, Command and Option keys make room for them.
    static func withLargeArrows(_ keys: [Key]) -> [Key] {
        let places: [Int: NSRect] = [82: NSRect(x: 490, y: 120, width: 35, height: 35), 229: NSRect(x: 525, y: 120, width: 50, height: 35),
                                     231: NSRect(x: 370, y: 160, width: 35, height: 35), 230: NSRect(x: 410, y: 160, width: 35, height: 35),
                                     80: NSRect(x: 450, y: 160, width: 35, height: 35), 81: NSRect(x: 490, y: 160, width: 35, height: 35), 79: NSRect(x: 530, y: 160, width: 40, height: 35)]
        return keys.map { k in var k = k; if case .key(let usb) = k.action, let r = places[usb] { k.rect = r }; return k }
    }

    static let functionRow: [Key] = {
        var keys: [Key] = []
        for i in 0..<13 {
            keys.append(Key(rect: NSRect(x: CGFloat(i) * 42, y: 0, width: 38, height: 37), fontSize: 14, action: .key(usb: i == 0 ? 41 : 57 + i)))
        }
        keys.append(Key(rect: NSRect(x: 546, y: 0, width: 32, height: 37), fontSize: 14, action: .panelList))
        return keys
    }()
}
