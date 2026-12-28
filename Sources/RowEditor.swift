import AppKit

/// The row of editing keys: which there are, how they are stored, and where they go.
struct RowKey: Equatable {
    var id: String?                 // one of `library`; nil for a shortcut of one's own
    var label: String, name: String, size: CGFloat = 12
    var presses: [(key: Int, modifiers: CGEventFlags)]
    var color = ""
    static func == (a: RowKey, b: RowKey) -> Bool { NSDictionary(dictionary: ["k": a.stored]).isEqual(to: ["k": b.stored]) }

    static let library: [RowKey] = [
        RowKey(id: "cut", label: "✂︎", name: "Cut", size: 20, presses: [(7, .maskCommand)], color: "pink"),
        RowKey(id: "copy", label: "©", name: "Copy", size: 18, presses: [(8, .maskCommand)], color: "yellow"),
        RowKey(id: "paste", label: "℗", name: "Paste", size: 22, presses: [(9, .maskCommand)], color: "green"),
        RowKey(id: "pastePlain", label: "🅿️", name: "Paste without formatting", size: 14, presses: [(9, [.maskCommand, .maskShift])]),
        RowKey(id: "undo", label: "↺", name: "Undo", size: 20, presses: [(6, .maskCommand)]),
        RowKey(id: "redo", label: "↻", name: "Redo", size: 20, presses: [(6, [.maskCommand, .maskShift])]),
        RowKey(id: "all", label: "All", name: "Select all", size: 13, presses: [(0, .maskCommand)]),
        RowKey(id: "duplicate", label: "Dup", name: "Duplicate (copy and paste)", presses: [(8, .maskCommand), (9, .maskCommand)], color: "purple"),
        RowKey(id: "spotlight", label: "✴️", name: "Spotlight", size: 14, presses: [(49, .maskCommand)]),
        RowKey(id: "previousApp", label: "🔄", name: "Previous app", size: 14, presses: [(48, .maskCommand)]),
        RowKey(id: "hide", label: "❎", name: "Hide app", size: 14, presses: [(4, .maskCommand)]),
        RowKey(id: "deleteWord", label: PanelStore.deleteWord, name: "Delete word", size: 19, presses: [(51, .maskAlternate)]),
        RowKey(id: "delete", label: "Del", name: "Forward delete", size: 15, presses: [(117, .maskSecondaryFn)]),
        RowKey(id: "save", label: "Save", name: "Save", presses: [(1, .maskCommand)]),
        RowKey(id: "find", label: "Find", name: "Find", presses: [(3, .maskCommand)]),
        RowKey(id: "newTab", label: "Tab+", name: "New tab", presses: [(17, .maskCommand)]),
        RowKey(id: "close", label: "Close", name: "Close window or tab", presses: [(13, .maskCommand)]),
    ]
    static let standard = library.prefix(13).map { $0 }
    static let most = 16
    static let colors: [(name: String, rgb: (CGFloat, CGFloat, CGFloat))] = [("pink", (0.978, 0.302, 0.462)), ("yellow", (0.946, 0.718, 0.035)), ("green", (0.136, 0.734, 0.165)),
                                                                            ("purple", (0.548, 0.183, 0.741)), ("blue", (0.10, 0.42, 0.90)), ("red", (0.85, 0.16, 0.13))]
    static let modifiers: [(name: String, sign: String, modifier: Modifier)] = [("control", "⌃", .control), ("option", "⌥", .option), ("shift", "⇧", .shift), ("command", "⌘", .command)]

    static func own(label: String, key: Int, modifiers: CGEventFlags, color: String) -> RowKey {
        RowKey(id: nil, label: label, name: label, presses: [(key, modifiers)], color: color)
    }
    /// A library key is stored by its name, any other as a small table.
    var stored: Any {
        if let id { return id }
        let m = Self.modifiers.filter { presses[0].modifiers.contains($0.modifier.mask) }.map(\.name).joined(separator: " ")
        return ["label": label, "key": presses[0].key, "modifiers": m, "color": color] as [String: Any]
    }
    init?(stored: Any) {
        if let s = stored as? String { guard let k = Self.library.first(where: { $0.id == s }) else { return nil }; self = k; return }
        guard let d = stored as? [String: Any], let l = d["label"] as? String, !l.isEmpty, let k = (d["key"] as? NSNumber)?.intValue ?? (d["key"] as? String).flatMap({ Int($0) }), (0..<128).contains(k) else { return nil }
        let names = (d["modifiers"] as? String ?? "").split(separator: " ").map(String.init)
        self = .own(label: String(l.prefix(12)), key: k, modifiers: Self.modifiers.filter { names.contains($0.name) }.reduce(into: []) { $0.formUnion($1.modifier.mask) }, color: d["color"] as? String ?? "")
    }
    init(id: String?, label: String, name: String, size: CGFloat = 12, presses: [(Int, CGEventFlags)], color: String = "") {
        self.id = id; self.label = label; self.name = name; self.size = size; self.presses = presses.map { (key: $0.0, modifiers: $0.1) }; self.color = color
    }
    var key: Key {
        let c = Self.colors.first { $0.name == color }.flatMap { NSColor(calibratedRed: $0.rgb.0, green: $0.rgb.1, blue: $0.rgb.2, alpha: 1).usingColorSpace(.sRGB) }
        return Key(rect: .zero, fontSize: size, text: label, color: c, action: .macro(presses.enumerated().map { KeyPress(macKeyCode: $1.key, modifiers: $1.modifiers, delay: $0 == 0 ? 0 : 0.5) }), name: name)
    }
    /// Del is used the most, so it is as wide as the backspace key below it. The others share the rest.
    static func layOut(_ row: [RowKey], width: CGFloat, height: CGFloat) -> [Key] {
        let wide = CGFloat(row.filter { $0.id == "delete" }.count) * 58, others = row.filter { $0.id != "delete" }.count
        let pitch = others > 0 ? (width - wide) / CGFloat(others) : 0
        var x: CGFloat = 0
        return row.enumerated().map { i, r in
            var k = r.key, w = r.id == "delete" ? 58 : min(pitch, 80)
            if i == row.count - 1, abs(x + w - width) < 0.01 { w = width - x }       // no rounding gap at the end
            k.rect = NSRect(x: x, y: 0, width: w, height: height); x += w
            return k
        }
    }
    /// Every key that can be part of a shortcut, named as on the current layout.
    static var choices: [(name: String, key: Int)] {
        let special = [("Space", 49), ("Return", 36), ("Tab", 48), ("Escape", 53), ("Delete", 51), ("Forward Delete", 117), ("Left Arrow", 123), ("Right Arrow", 124), ("Up Arrow", 126), ("Down Arrow", 125),
                       ("Home", 115), ("End", 119), ("Page Up", 116), ("Page Down", 121)] + zip(1...12, [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]).map { ("F\($0)", $1) }
        let typed = (0...50).filter { ![36, 48, 49].contains($0) }.compactMap { k -> (String, Int)? in
            let t = KeyboardLayout.shared.translate(mac: k, flags: []).text.uppercased(); return t.count == 1 && t != " " && t.unicodeScalars.first!.value > 32 ? (t, k) : nil
        }.sorted { a, b in (a.0.first!.isLetter ? 0 : 1, a.0) < (b.0.first!.isLetter ? 0 : 1, b.0) }
        return typed + special
    }
    var shortcut: String {
        presses.map { p in Self.modifiers.filter { p.modifiers.contains($0.modifier.mask) }.map(\.sign).joined() + (Self.choices.first { $0.key == p.key }?.name ?? "key \(p.key)") }.joined(separator: ", ")
    }
}

/// Changes the row by clicking only: pick a key, then move or remove it, or add another. Everything shows on the keyboard at once.
final class RowEditor: NSObject {
    private(set) var window: NSWindow?
    private let settings: Settings
    init(settings: Settings = .shared) { self.settings = settings }
    private(set) var selected = 0
    private var before: [[RowKey]] = []
    private let rowView = NSStackView(), info = NSTextField(labelWithString: ""), library = NSPopUpButton(), keyMenu = NSPopUpButton(), colorMenu = NSPopUpButton()
    private let labelField = NSTextField(), problem = NSTextField(labelWithString: "")
    private var checks: [NSButton] = [], left, right, remove, undoButton, addButton, ownButton: NSButton!

    func show() {
        if window == nil { build() }
        fillKeys(); refresh()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }
    // MARK: Changes
    private func change(_ row: [RowKey], select: Int) {
        guard row != settings.editingRow else { return }
        before.append(settings.editingRow); settings.editingRow = row
        if !settings[.editingKeys] { settings[.editingKeys] = true }
        selected = max(0, min(select, row.count - 1)); refresh()
    }
    func select(_ i: Int) { selected = i; refresh() }
    func move(_ by: Int) {
        var r = settings.editingRow; let to = selected + by
        guard r.indices.contains(selected), r.indices.contains(to) else { return }
        r.swapAt(selected, to); change(r, select: to)
    }
    func removeSelected() { var r = settings.editingRow; guard r.indices.contains(selected) else { return }; r.remove(at: selected); change(r, select: selected) }
    /// After the selected key, where it can be seen to appear.
    func add(_ k: RowKey) {
        var r = settings.editingRow
        guard r.count < RowKey.most else { return }
        let at = r.isEmpty ? 0 : min(selected + 1, r.count); r.insert(k, at: at); change(r, select: at)
    }
    func undo() { guard let r = before.popLast() else { return }; settings.editingRow = r; selected = min(selected, max(0, r.count - 1)); refresh() }
    func restore() { change(RowKey.standard, select: 0) }

    // MARK: Window
    private func big(_ b: NSButton) -> NSButton { b.controlSize = .large; b.font = .systemFont(ofSize: 15); return b }
    private func heading(_ t: String) -> NSTextField { let l = NSTextField(labelWithString: t); l.font = .systemFont(ofSize: 15, weight: .semibold); return l }
    private func line(_ v: [NSView]) -> NSStackView { let s = NSStackView(views: v); s.spacing = 10; return s }
    func build() {
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        rowView.spacing = 3; rowView.heightAnchor.constraint(equalToConstant: 44).isActive = true; info.font = .systemFont(ofSize: 14); problem.font = .systemFont(ofSize: 13); problem.textColor = .secondaryLabelColor
        left = big(ActionButton("◀ Move left") { [weak self] in self?.move(-1) }); right = big(ActionButton("Move right ▶") { [weak self] in self?.move(1) })
        remove = big(ActionButton("Remove") { [weak self] in self?.removeSelected() }); undoButton = big(ActionButton("Undo change") { [weak self] in self?.undo() })
        for v in [library, keyMenu, colorMenu] { v.controlSize = .large; v.font = .systemFont(ofSize: 15) }
        addButton = big(ActionButton("Add") { [weak self] in
            guard let self, let id = self.library.selectedItem?.representedObject as? String, let k = RowKey(stored: id) else { return }
            self.add(k)
        })
        labelField.placeholderString = "Label (optional)"; labelField.font = .systemFont(ofSize: 15); labelField.controlSize = .large
        labelField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        checks = RowKey.modifiers.map { m in let b = big(NSButton(checkboxWithTitle: "\(m.sign) \(m.name.capitalized)", target: nil, action: nil)); return b }
        colorMenu.addItems(withTitles: ["No color"] + RowKey.colors.map { $0.name.capitalized })
        ownButton = big(ActionButton("Add shortcut") { [weak self] in self?.addOwn() })
        stack.setViews([heading("Click a key to change it"), rowView, info, line([left, right, remove, undoButton]), separator(),
                        heading("Add a key"), line([library, addButton]), separator(),
                        heading("Add a shortcut of your own"), line(checks + [keyMenu]), line([labelField, colorMenu, ownButton]), problem, separator(),
                        line([big(ActionButton("Restore standard row") { [weak self] in self?.restore() }), big(ActionButton("Done") { [weak self] in self?.window?.close() })])], in: .leading)
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        stack.widthAnchor.constraint(equalToConstant: 788).isActive = true
        w.title = "Edit Keys"; w.isReleasedWhenClosed = false; w.contentView = stack
        window = w
    }
    private func separator() -> NSBox { let b = NSBox(); b.boxType = .separator; b.widthAnchor.constraint(equalToConstant: 740).isActive = true; return b }
    func fillKeys() {
        let was = keyMenu.selectedItem?.tag
        keyMenu.removeAllItems()
        for c in RowKey.choices { keyMenu.addItem(withTitle: c.name); keyMenu.lastItem?.tag = c.key }
        if let was { keyMenu.selectItem(withTag: was) }
    }
    private func addOwn() {
        guard let k = keyMenu.selectedItem else { return }
        let m = zip(checks, RowKey.modifiers).filter { $0.0.state == .on }.reduce(into: CGEventFlags()) { $0.formUnion($1.1.modifier.mask) }
        var own = RowKey.own(label: String(labelField.stringValue.trimmingCharacters(in: .whitespaces).prefix(12)), key: k.tag, modifiers: m, color: colorMenu.indexOfSelectedItem > 0 ? RowKey.colors[colorMenu.indexOfSelectedItem - 1].name : "")
        if own.label.isEmpty { own.label = own.shortcut; own.name = own.label }
        add(own); labelField.stringValue = ""
    }
    func refresh() {
        guard let window else { return }
        let row = settings.editingRow
        rowView.setViews(row.enumerated().map { i, k in
            let b = ActionButton(k.label) { [weak self] in self?.select(i) }
            b.setButtonType(.pushOnPushOff); b.bezelStyle = .regularSquare; b.state = i == selected ? .on : .off; b.font = .systemFont(ofSize: 15); b.toolTip = k.name; b.setAccessibilityLabel(k.name)
            b.lineBreakMode = .byTruncatingTail
            b.widthAnchor.constraint(equalToConstant: min(56, 740 / CGFloat(max(1, row.count)) - 3)).isActive = true; b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            return b
        }, in: .leading)
        let has = row.indices.contains(selected)
        info.stringValue = has ? "\(row[selected].name): \(row[selected].shortcut)" : "The row is empty."
        left.isEnabled = has && selected > 0; right.isEnabled = has && selected < row.count - 1; remove.isEnabled = has; undoButton.isEnabled = !before.isEmpty
        let was = library.selectedItem?.representedObject as? String
        library.removeAllItems()
        for k in RowKey.library where !row.contains(where: { $0.id == k.id }) {
            library.addItem(withTitle: k.label == k.name ? k.name : "\(k.label)   \(k.name)"); library.lastItem?.representedObject = k.id
            if k.id == was { library.select(library.lastItem) }
        }
        let room = row.count < RowKey.most
        addButton.isEnabled = room && library.numberOfItems > 0; ownButton.isEnabled = room
        problem.stringValue = room ? "Without a label, the key shows the shortcut itself." : "The row is full. Remove a key to add another."
        window.setContentSize(window.contentView!.fittingSize)
    }
}

/// Every language this Mac can check, as large checkboxes.
final class LanguageWindow: NSObject {
    private var window: NSWindow?, boxes: [(String, NSButton)] = []
    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.center(); window?.makeKeyAndOrderFront(nil)
    }
    private func refresh() { let l = Settings.shared.languages; for (c, b) in boxes { b.state = l.contains(c) ? .on : .off } }
    func build() {
        let chosen = Settings.shared.languages.map { Language($0) }
        let all = Language.offered + chosen.filter { !Language.offered.contains($0) }
        boxes = all.map { l in
            let b = ActionButton(checkbox: l.name) { [weak self] in Settings.shared.toggleLanguage(l.code); self?.refresh() }
            b.controlSize = .large; b.font = .systemFont(ofSize: 14); return (l.code, b)
        }
        let rows = (boxes.count + 2) / 3
        let columns = NSStackView(views: stride(from: 0, to: boxes.count, by: rows).map { i in
            let s = NSStackView(views: boxes[i..<min(i + rows, boxes.count)].map(\.1)); s.orientation = .vertical; s.alignment = .leading; s.spacing = 10; return s
        }); columns.alignment = .top; columns.spacing = 28
        let note = NSTextField(wrappingLabelWithString: "Choose the languages you write in. One to three work best. English and Swedish have built-in word lists; the others use the dictionaries of macOS and what the keyboard learns from you.")
        note.font = .systemFont(ofSize: 14); note.preferredMaxLayoutWidth = 560
        let stack = NSStackView(views: [note, columns]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 18
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 22, right: 24)
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        stack.widthAnchor.constraint(equalToConstant: 608).isActive = true
        w.title = "Suggestion Languages"; w.isReleasedWhenClosed = false; w.contentView = stack; w.setContentSize(stack.fittingSize)
        window = w
    }
    func prepare() { build(); refresh() }
    var picture: NSView? { window?.contentView }
}
