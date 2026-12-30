import AppKit

/// Feeds the generated key events into a private text view and checks the resulting text.
enum SelfTest {
    static var failures = 0
    static func check(_ name: String, _ got: String, _ want: String) {
        if got != want { failures += 1 }
        print("\(got == want ? "ok  " : "FAIL") \(name): \(got.debugDescription)\(got == want ? "" : " expected \(want.debugDescription)")")
    }
    static func run() {
        let out = Output.shared
        out.isTest = true
        var log: [String] = []
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        let win = NSWindow(contentRect: tv.frame, styleMask: [.titled], backing: .buffered, defer: true); win.contentView = tv; win.makeFirstResponder(tv)
        out.sink = { e in
            guard let n = NSEvent(cgEvent: e) else { return }
            if n.type == .flagsChanged { log.append("flags(\(n.keyCode):\(n.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue >> 17))"); return }
            guard n.type == .keyDown else { return }
            log.append("key(\(n.keyCode))")
            if n.keyCode == 51 { tv.deleteBackward(nil) }
            else if !n.modifierFlags.contains(.command), let c = n.characters, !c.isEmpty { tv.insertText(c, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
        let layout = KeyboardLayout.shared
        layout.hardwareID = Controller.currentPanel().hardwareID
        func tap(_ usb: Int) {
            if let m = Modifier.from(usb: usb) { return out.press(m) }
            out.tapKey(mac: KeyMap.usbToMac[usb]!, flags: out.flags); out.clearLatched()
        }
        func clear() { tv.string = ""; log = [] }

        // Every character key must type exactly what its label shows, plain and shifted.
        for shifted in [false, true] {
            var want = ""
            for k in Controller.currentPanel().keys {
                guard case .key(let usb) = k.action, KeyMap.symbols[usb] == nil, let mac = KeyMap.usbToMac[usb] else { continue }
                let t = layout.translate(mac: mac, flags: shifted ? .maskShift : [])
                if t.dead != 0 { continue }
                if shifted { tap(225) }
                want += t.text; tap(usb)
            }
            check(shifted ? "shifted keys match labels" : "keys match labels", tv.string, want); clear()
        }
        tap(225); tap(4); tap(4); check("shift applies to one key", tv.string, "Aa"); clear()
        tap(225); tap(225); tap(4); tap(4); check("shift twice locks", tv.string, "AA"); tap(225); clear()
        tap(4); check("shift third press unlocks", tv.string, "a"); clear()
        tap(227); tap(43); check("command-tab sends real modifier events", log.joined(separator: " "), "flags(55:8) key(48) flags(55:0)"); clear()
        out.releaseAll(); check("no modifier left on", "\(out.flags.rawValue)", "0")
        out.insert("hjälpmedel åäö 👍 är bra att ha"); check("insert text", tv.string, "hjälpmedel åäö 👍 är bra att ha"); clear()
        out.insert("tehh"); out.deleteBackward(4); out.insert("the"); check("replace typo", tv.string, "the"); clear()

        // The copy of cmdX. A key that is let through is written as itself, a swallowed one as what is sent instead.
        do {
            let c = CutAndMove(); c.enabled = true
            var count = 5, finder = true, log: [String] = []
            c.finderIsFront = { finder }; c.changeCount = { count }
            c.post = { log.append("\($0.type == .keyDown ? "down" : "up")\($0.getIntegerValueField(.keyboardEventKeycode)):\(String($0.flags.rawValue, radix: 16)):\(String($0.getIntegerValueField(.eventSourceUserData), radix: 16))") }
            func key(_ k: Int, _ f: CGEventFlags = .maskCommand, _ type: CGEventType = .keyDown, mark: Int64 = 0) -> String {
                let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(k), keyDown: type == .keyDown)!; e.flags = f
                e.setIntegerValueField(.eventSourceUserData, value: mark)
                log = []; return c.handle(type, e) ? (log.isEmpty ? "pass" : "both") : log.joined(separator: " ")
            }
            let copy = "down8:100000:636d6458 up8:100000:636d6458", move = "down9:180000:636d6458 up9:180000:636d6458"
            check("paste without cut is untouched", key(9), "pass")
            check("cut copies instead", key(7), copy); count += 1
            check("paste then moves", key(9), move)
            check("a second paste is untouched", key(9), "pass")
            _ = key(7); count += 2; check("no move if something else was copied", key(9) + " " + key(9), "pass pass")
            _ = key(7); count += 1; check("ordinary copy cancels the cut", key(8) + " " + key(9), "pass pass")
            check("cut works with shift", key(7, [.maskCommand, .maskShift]), copy)
            check("not with option, control or alone", [key(7, [.maskCommand, .maskAlternate]), key(7, [.maskCommand, .maskControl]), key(7, []), key(7, .maskCommand, .keyUp)].joined(separator: " "), "pass pass pass pass")
            check("its own keys are left alone", key(9, .maskCommand, mark: CutAndMove.marker), "pass")
            _ = key(7); count += 1; finder = false; check("other apps are untouched", key(7) + " " + key(9), "pass pass"); finder = true
            check("and the cut is still remembered", key(9), move)
            c.enabled = false; check("cut can be switched off", key(7), "pass")
        }
        // The copy of No drag release delay
        do {
            var ups: [CGEvent] = []; let keep = DragRelease.post; DragRelease.post = { ups.append($0) }
            DragRelease.enabled = true; for n in [1, 3, 2, 0, 1, 0] as [Int32] { DragRelease.frame(fingers: n) }
            check("release when the last finger lifts", "\(ups.count) \(ups.allSatisfy { $0.type == .leftMouseUp && $0.getIntegerValueField(.mouseEventButtonNumber) == 0 })", "2 true")
            DragRelease.enabled = false; DragRelease.frame(fingers: 0); check("release can be switched off", "\(ups.count)", "2"); DragRelease.post = keep
        }
        // Brightness, media and volume keys: what Apple's keyboard sends
        do {
            let keep = out.sink; var sent: [String] = []
            out.sink = { e in
                if e.type.rawValue == 14, let n = NSEvent(cgEvent: e) { sent.append("\(n.subtype.rawValue):\(String(n.data1, radix: 16))") }
                else if e.type == .keyDown { sent.append("\(e.getIntegerValueField(.keyboardEventKeycode))\(e.flags.contains(.maskSecondaryFn) ? "fn" : "")") }
            }
            for usb in 58...69 { out.perform(KeyMap.functionActions[usb]!.action) }
            out.sink = keep
            check("special keys match Apple's", sent.joined(separator: " "), "8:30a00 8:30b00 8:20a00 8:20b00 160fn 177fn 176fn 178fn 8:140a00 8:140b00 8:100a00 8:100b00 8:130a00 8:130b00 8:70a00 8:70b00 8:10a00 8:10b00 8:a00 8:b00")
        }
        check("fallback steps", [0, 1, 7].map { "\(SystemControls.target($0, $0 == 0 ? 0.99 : 0.5))" }.joined(separator: " "), "1.0 0.4375 1.0")

        // Whatever was pressed before, the next letter must be a plain letter and not a shortcut.
        let feed = out.sink; var last: CGEventFlags = [], wrong: [String] = []
        out.sink = { e in if e.type == .keyDown { last = e.flags } ; if e.type == .keyDown || e.type == .keyUp { e.postToPid(getpid()) } }
        let special: CGEventFlags = [.maskSecondaryFn, .maskCommand, .maskControl, .maskAlternate, .maskShift, .maskNumericPad]
        for before in KeyMap.usbToMac.keys.sorted() where Modifier.from(usb: before) == nil {
            for modifier in [nil, 224, 225, 226, 227] as [Int?] {
                if let modifier { tap(modifier) }
                tap(before)
                for letter in 4...29 { tap(letter); if !last.intersection(special).isEmpty { wrong.append("\(before)>\(letter)") } }
            }
        }
        check("letters stay letters after every other key", "\(wrong.count) \(wrong.prefix(3))", "0 []")
        tap(80); check("arrow keys are marked like real ones", "\(last.contains(.maskSecondaryFn) && last.contains(.maskNumericPad))", "true")
        out.sink = feed; clear()

        // Modifiers held on a physical keyboard
        var down: CGEventFlags = []
        out.systemFlags = { down }
        func physical(_ code: Int, _ f: CGEventFlags, marked: Bool = false) {
            down = f
            let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)!; e.type = .flagsChanged; e.flags = f
            e.setIntegerValueField(.eventSourceUserData, value: marked ? Output.marker : 0); out.modifiersChanged(e)
        }
        func letter() -> CGEventFlags { var f: CGEventFlags = []; let keep = out.sink; out.sink = { if $0.type == .keyDown { f = $0.flags } }; tap(4); out.sink = keep; return f.intersection(special) }
        let labels = KeyboardView(panel: Controller.currentPanel())
        let plainLabels = labels.labelTexts
        physical(56, .maskShift); check("held Shift shows capitals", "\(labels.labelTexts != plainLabels && labels.labelTexts.contains("A") && !labels.labelTexts.contains("a"))", "true")
        clear(); tap(4); check("held Shift types capitals without releasing it", tv.string + " " + log.joined(separator: " "), "A key(0)"); clear()
        physical(56, []); check("released Shift shows small letters", "\(labels.labelTexts == plainLabels)", "true")
        physical(58, .maskAlternate); check("held Option shows its characters", "\(labels.labelTexts != plainLabels)", "true"); physical(58, [])
        physical(55, .maskCommand); check("held Command gives shortcuts", "\(letter().contains(.maskCommand))", "true")
        var erased: CGEventFlags = []; let feed2 = out.sink; out.sink = { if $0.type == .keyDown { erased = $0.flags } }; out.deleteBackward(1); out.sink = feed2
        check("corrections ignore held keys", "\(erased.intersection(special).rawValue)", "0")
        down = []; check("a missed release cannot make shortcuts", "\(letter().rawValue)", "0")
        out.forgetReleasedModifiers(); check("and its highlight goes away", "\(out.held.isEmpty)", "true")
        physical(56, .maskShift, marked: true); check("our own modifier events are ignored", "\(out.held.isEmpty)", "true"); down = []
        physical(63, .maskSecondaryFn); check("fn is never picked up", "\(out.held.isEmpty) \(letter().rawValue)", "true 0"); physical(63, []); clear()

        // Custom panel buttons
        let macros = Controller.currentPanel().keys.compactMap { k -> String? in if case .macro(let p) = k.action { return p.map { "\($0.macKeyCode)/\($0.modifiers.rawValue >> 16)" }.joined(separator: ",") }; return nil }
        print("     custom buttons: \(macros.joined(separator: " "))")
        check("no unsupported buttons", "\(Controller.currentPanel().keys.filter { if case .unsupported = $0.action { return true }; return false }.count)", "0")

        // Mouse: click the middle of every key and the title bar buttons
        final class Probe: KeyboardViewDelegate {
            var pressed: [NSRect] = [], repeats = 0, other: [String] = [], words: [String] = []
            func keyPressed(_ key: Key, repeating: Bool) { if case .suggestion(let w) = key.action { words.append(w) }; if repeating { repeats += 1 } else { pressed.append(key.rect) } }
            func closePressed() { other.append("close") }
            func minimizePressed() { other.append("minimize") }
            func optionsPressed(from rect: NSRect) { other.append("options") }
            func panelListPressed(from rect: NSRect) { other.append("panels") }
            func activity() {}
        }
        let probe = Probe(), view = KeyboardView(panel: Controller.currentPanel())
        view.suggestions = ["one", "two"]; view.delegate = probe
        let z = view.zoom
        view.frame = NSRect(origin: .zero, size: view.windowSize(zoom: z))
        let host = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true); host.contentView = view
        func mouse(_ x: CGFloat, _ y: CGFloat, hold: Double = 0) {       // top-left coordinates
            func event(_ t: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: view.bounds.height - y), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: event(.leftMouseDown))
            if hold > 0 { RunLoop.main.run(until: Date() + hold) }
            view.mouseUp(with: event(.leftMouseUp))
        }
        func center(_ k: Key) -> (CGFloat, CGFloat) { ((10 + k.rect.midX + (k.hasNotch ? 6 : 0)) * z, view.titleBar + k.rect.midY * z) }
        for k in view.keys { let c = center(k); mouse(c.0, c.1) }
        let expected = view.keys.filter { if case .panelList = $0.action { return false }; return true }.map(\.rect)
        check("every key can be clicked", "\(probe.pressed == expected)", "true")
        // The highlight must stay on the same key when the number of suggestions changes.
        var stayed = true
        for k in view.keys where !k.isSuggestion {
            view.suggestions = ["one", "two"]
            if case .panelList = k.action { continue }
            let c = center(k); mouse(c.0, c.1)
            for s in [["a"], ["b", "c", "d", "e"], []] { view.suggestions = s; if view.highlighted?.rect != k.rect { stayed = false } }
        }
        check("highlight stays on its key", "\(stayed)", "true")
        // Suggestions hold still under the mouse
        func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }
        func words() -> String { view.suggestions.joined(separator: " ") }
        func point(at word: String) -> (CGFloat, CGFloat)? { view.keys.first { $0.text == word }.map(center) }
        func move(_ p: (CGFloat, CGFloat)) { view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: p.0, y: view.bounds.height - p.1), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
        wait(0.4); view.suggestions = ["hjälpa", "hjälp"]; wait(0.4)
        let letterA = center(view.keys.first { if case .key(4) = $0.action { return true }; return false }!)
        move(point(at: "hjälpa")!); view.offer(["hjärta", "hjälm"], typed: "hj", atOnce: false); check("words wait while pointed at", words(), "hjälpa hjälp")
        move(letterA); check("and change once the mouse leaves", words(), "hjärta hjälm")
        wait(0.4); move(point(at: "hjärta")!); view.offer(["Hon", "Han"], typed: "ho", atOnce: false); check("a word that no longer fits is replaced", words(), "Hon Han")
        move(letterA); wait(0.4); view.suggestions = ["first"]; wait(0.4); let aim = point(at: "first")!
        view.offer(["other"], typed: "", atOnce: false); probe.words = []; mouse(aim.0, aim.1); check("a word that changed just before the click", probe.words.joined(), "first")
        mouse(aim.0, aim.1); check("a shaky double click counts once", probe.words.joined(separator: " "), "first")
        wait(0.4); view.offer(["later"], typed: "", atOnce: false); wait(0.4); mouse(aim.0, aim.1); check("after a moment the new word counts", probe.words.last ?? "", "later")
        view.canUndo = true; check("undo is at the end of the bar", "\(view.keys.contains { if case .undo = $0.action { let r = view.screenRect($0.rect), o = view.titleButton(.options); if view.buttonsInRow || Settings.shared[.twoLines] { return $0.rect.maxX == view.contentSize.width }; return view.compact ? r.maxX <= o.minX && r.maxX > o.minX - 4 && abs(r.midY - o.midY) < 1 : $0.rect.maxX == view.contentSize.width }; return false })", "true"); view.canUndo = false
        wait(0.4)
        // Letters next to each other
        let nearby = Controller.neighbors(Controller.currentPanel())
        check("neighbors of k", String((nearby["k"] ?? "").sorted()), String("ijlmno".filter { (nearby["k"] ?? "").contains($0) }.sorted())); check("j and k are neighbors, a and k are not", "\(nearby["k"]?.contains("j") == true) \(nearby["k"]?.contains("a") == true)", "true false")
        let u = PersonalModel(); u.learn("hej", after: ["a", "b"]); u.unlearn("hej", after: ["a", "b"]); check("undo also forgets", "\(u.words.count + u.pairs.count + u.triples.count)", "0")

        view.suggestions = ["one", "two"]
        for b in view.titleButtons where b != .grip { let r = view.titleButton(b); mouse(r.midX, r.midY) }
        check("esc is always there", "\(!view.compact || view.keys.contains { if case .key(41) = $0.action { return true }; return false })", "true")
        // The hidden function keys show while fn is on
        if view.compact, !Settings.shared[.showFunctionKeys] {
            out.releaseAll(); view.modifiersChanged()
            func others() -> [NSRect] { view.keys.filter { if $0.isSuggestion { return false }; if case .key(let u) = $0.action, KeyMap.functionActions[u] != nil { return false }; return true }.map(\.rect) }
            func fnKeys() -> [Key] { view.keys.filter { if case .key(let u) = $0.action { return KeyMap.functionActions[u] != nil }; return false } }
            let places = others(), size = view.windowSize(zoom: view.zoom)
            check("function keys start hidden", "\(fnKeys().count)", "0")
            out.press(.fn); view.modifiersChanged()
            check("fn shows F1 to F12", view.labelTexts.filter { $0.count > 1 && $0.hasPrefix("F") && Int($0.dropFirst()) != nil }.joined(separator: " "), (1...12).map { "F\($0)" }.joined(separator: " "))
            check("nothing else moves", "\(others() == places) \(view.windowSize(zoom: view.zoom) == size)", "true true")
            let f5 = fnKeys()[4]; probe.pressed = []; mouse(center(f5).0, center(f5).1); check("F5 can be clicked", "\(probe.pressed == [f5.rect])", "true")
            let clear = !fnKeys().contains { k in view.keys.contains { $0.rect != k.rect && $0.rect.insetBy(dx: 0.5, dy: 0.5).intersects(k.rect) } || view.titleButtons.contains { view.titleButton($0).insetBy(dx: 0.5, dy: 0.5).intersects(view.screenRect(k.rect)) } }
            check("function keys overlap nothing", "\(clear)", "true")
            KeyboardView.lingerTime = 0.8; move((1, 1))
            out.press(.fn); view.modifiersChanged(); check("a second fn goes straight to volume and brightness", "\(out.state(.fn)) \(fnKeys().count) \(view.labelTexts.contains("F1"))", "off 12 false")
            out.press(.fn); view.modifiersChanged()
            out.clearLatched(); view.modifiersChanged(); check("after fn they stay as volume and brightness", "\(fnKeys().count) \(view.labelTexts.contains("F1"))", "12 false")
            probe.pressed = []; mouse(center(f5).0, center(f5).1); check("a shaky second click does nothing", "\(probe.pressed.count)", "0")
            move((1, 1)); wait(0.5); mouse(center(f5).0, center(f5).1); view.used(f5); move((1, 1)); check("a later click counts", "\(probe.pressed.count)", "1")
            wait(0.5); check("and starts the time again", "\(fnKeys().count)", "12")
            wait(0.6); check("then they go away", "\(fnKeys().count)", "0")
            out.press(.fn); view.modifiersChanged(); out.clearLatched(); view.modifiersChanged()
            view.used(view.keys.last { if case .key(4) = $0.action { return true }; return false }!); check("a letter brings the words back at once", "\(fnKeys().count)", "0")
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 63, keyDown: true)!; e.type = .flagsChanged; e.flags = .maskSecondaryFn
            out.modifiersChanged(e); view.modifiersChanged(); check("a physical fn shows them but reaches no letters", "\(fnKeys().count) \(out.flags.contains(.maskSecondaryFn))", "12 false")
            e.flags = []; out.modifiersChanged(e); view.modifiersChanged(); wait(1.0); check("until a while after it is let go", "\(fnKeys().count)", "0")
            wait(0.4)
        }
        do {
            func sent(_ keys: [Key]) -> String {
                keys.map { k -> String in guard case .macro(let p) = k.action else { return "?" }
                    return (k.text ?? "") + "=" + p.map { "\($0.macKeyCode):\(String($0.modifiers.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).rawValue, radix: 16))" }.joined(separator: "+") }.joined(separator: " ")
            }
            let all = "✂︎=7:100000 ©=8:100000 ℗=9:100000 🅿️=9:120000 ↺=6:100000 ↻=6:120000 All=0:100000 Dup=8:100000+9:100000 ✴️=49:100000 🔄=48:100000 ❎=4:100000 ⌫W=51:80000 Del=117:0"
            check("editing keys", sent(RowKey.layOut(RowKey.standard, width: 578, height: 25)), all)
            let mine = RowKey(stored: ["label": "X", "key": 6, "modifiers": "option shift", "color": "red"])!
            let long = RowKey.layOut(Array(RowKey.standard[..<8] + [mine] + RowKey.standard[8...]), width: 578, height: 25)
            check("a key of one's own goes where it is put", sent(long), all.replacingOccurrences(of: " ✴️", with: " X=6:a0000 ✴️"))
            check("broken keys are left out", "\(RowKey(stored: ["label": "X"]) == nil) \(RowKey(stored: ["label": "X", "key": 999]) == nil) \(RowKey(stored: "nonsense") == nil)", "true true true")
            check("keys are stored and read back", "\((RowKey.library + [mine]).allSatisfy { RowKey(stored: $0.stored) == $0 })", "true")
            check("shortcuts are named", RowKey.library[7].shortcut + " " + mine.shortcut, "⌘C, ⌘V ⌥⇧Z")
            // The editor, on settings of its own
            let suite = "io.github.friendly-keyboard.selftest.\(getpid())", store = UserDefaults(suiteName: suite)!
            store.removePersistentDomain(forName: suite)
            let own = Settings(defaults: store), editor = RowEditor(settings: own)
            func ids() -> String { own.editingRow.map { $0.id ?? $0.label }.joined(separator: " ") }
            let first = ids()
            editor.build(); editor.fillKeys(); editor.refresh()
            editor.select(2); editor.move(-1); check("editor moves a key", "\(own.editingRow[1].id ?? "") \(own.editingRow[2].id ?? "") \(editor.selected)", "paste copy 1")
            editor.removeSelected(); check("editor removes a key", "\(own.editingRow.count) \(own.editingRow[1].id ?? "")", "12 copy")
            editor.add(mine); check("editor adds a key after the chosen one", "\(own.editingRow.count) \(own.editingRow[2] == mine) \(editor.selected)", "13 true 2")
            editor.undo(); editor.undo(); editor.undo(); editor.undo(); check("editor undoes everything", "\(ids() == first)", "true")
            for _ in 0..<20 { editor.add(mine) }; check("the row has a limit", "\(own.editingRow.count)", "16")
            for _ in 0..<20 { editor.removeSelected() }; check("the row can be emptied", "\(own.editingRow.count)", "0")
            editor.restore(); check("the standard row comes back", "\(ids() == first)", "true")
            own.languages = ["en"]; own.toggleLanguage("en"); own.toggleLanguage("sv"); own.toggleLanguage("en")
            check("one language always stays on", own.languages.joined(separator: " "), "sv")
            store.removePersistentDomain(forName: suite)
            let us = PanelStore.american
            check("American keys overlap nothing", "\(us.keys.indices.filter { i in us.keys.indices.contains { $0 > i && us.keys[$0].rect.insetBy(dx: 0.5, dy: 0.5).intersects(us.keys[i].rect) } }.count) \(us.keys.count) \(us.keys.contains { $0.hasNotch })", "0 \(PanelStore.standard.keys.count - 1) false")
            check("American with large arrows too", "\({ let k = PanelStore.withLargeArrows(us.keys); return k.indices.filter { i in k.indices.contains { $0 > i && k[$0].rect.insetBy(dx: 0.5, dy: 0.5).intersects(k[i].rect) } }.count }())", "0")
            for large in [false, true] {
                let keys = large ? PanelStore.withLargeArrows(PanelStore.standard.keys) : PanelStore.standard.keys
                let hits = keys.indices.filter { i in keys.indices.contains { $0 > i && !keys[i].hasNotch && !keys[$0].hasNotch && keys[$0].rect.insetBy(dx: 0.5, dy: 0.5).intersects(keys[i].rect) } }
                check("keys overlap nothing\(large ? " with large arrows" : "")", "\(hits.count) \(keys.allSatisfy { $0.rect.maxX <= 578 && $0.rect.maxY <= 197 })", "0 true")
            }
            for r in [RowKey.layOut(RowKey.standard, width: 578, height: 25), long] {
                check("the row overlaps nothing and Del is widest", "\(zip(r, r.dropFirst()).allSatisfy { $0.0.rect.maxX <= $0.1.rect.minX + 0.01 }) \(r.last!.rect.maxX) \(r.dropLast().allSatisfy { $0.rect.width < r.last!.rect.width })", "true 578.0 true")
            }
            let t = TextTracker(); for ch in "jag vill ha hjälp" { t.keyDown(code: 0, characters: String(ch), flags: []) }
            t.keyDown(code: 51, characters: "", flags: .option); check("delete word is followed", t.buffer, "jag vill ha ")
        }
        check("drag handle is clear of everything else", "\(!view.compact || !view.keys.contains { k in view.titleButtons.contains { view.screenRect(k.rect).insetBy(dx: 0.5, dy: 0.5).intersects(view.titleButton($0)) } })", "true")
        check("panel list and title buttons", probe.other.joined(separator: " "), view.compact ? "options" : "panels close minimize options")
        let dots = view.titleButton(.options); probe.other = []; mouse(dots.midX, dots.midY, hold: 0.7); check("a slow click on ••• opens the menu too", probe.other.joined(separator: " "), "options")
        func rightClick(_ x: CGFloat, _ y: CGFloat) { view.rightMouseDown(with: NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: x, y: view.bounds.height - y), modifierFlags: [], timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
        probe.other = []; probe.pressed = []; rightClick(letterA.0, letterA.1); check("a right-click opens the menu and presses nothing", "\(probe.other) \(probe.pressed.count)", "[\"options\"] 0")
        if let ret = view.keys.first(where: { $0.hasNotch }), let near = view.keys.first(where: { $0.rect.maxX > ret.rect.minX && $0.rect.minX < ret.rect.minX && $0.rect.minY > ret.rect.minY && $0.rect.maxY <= ret.rect.maxY + 1 }) {
            func at(_ x: CGFloat) -> NSRect? { probe.pressed = []; mouse((10 + x) * z, view.titleBar + near.rect.midY * z); return probe.pressed.first }
            check("right edge of ' is return", "\(at(near.rect.maxX - 4) == ret.rect) \(at(near.rect.maxX - 12) == ret.rect) \(at(near.rect.maxX - 14.5) == near.rect)", "true true true")
        }
        let a = view.keys.first { if case .key(4) = $0.action { return true }; return false }!, c = center(a)
        let hold = NSEvent.keyRepeatDelay + NSEvent.keyRepeatInterval * 5 + 0.15
        if hold < 10 { probe.repeats = 0; mouse(c.0, c.1, hold: hold); let n = probe.repeats
            check("holding a key repeats", "\(n >= 3)", "true")
            RunLoop.main.run(until: Date() + 0.3); check("releasing stops repeating", "\(probe.repeats)", "\(n)") }

        // Bringing the keyboard back from the top left corner
        let screen = NSRect(x: 0, y: 0, width: 1728, height: 1117), second = NSRect(x: 1728, y: 200, width: 1920, height: 1080)
        var watcher = CornerWatcher()
        func dwell(_ p: NSPoint, _ from: Double, _ to: Double) -> [Double] {
            stride(from: from, through: to, by: 0.2).filter { watcher.update(mouse: p, screens: [screen, second], now: $0) }.map { ($0 * 10).rounded() / 10 }
        }
        check("corner needs a second", "\(dwell(NSPoint(x: 0, y: 1117), 0, 0.8))", "[]")
        check("corner fires once", "\(dwell(NSPoint(x: 0, y: 1117), 3, 9).count)", "1")
        _ = dwell(NSPoint(x: 500, y: 500), 10, 10)
        check("leaving the corner starts over", "\(dwell(NSPoint(x: 2, y: 1115), 11, 11.8))", "[]")
        _ = dwell(NSPoint(x: 500, y: 500), 15, 15)
        check("corner works on a second screen", "\(dwell(NSPoint(x: 1728, y: 1279), 20, 24).count)", "1")
        let kb = NSRect(x: 5000, y: -900, width: 416, height: 252)
        let back = NSRect(origin: Controller.origin(bringing: kb, into: screen), size: kb.size)
        check("lost keyboard returns fully", "\(Controller.visiblePart(back, screens: [screen]) > 0.999)", "true")

        // The minimized keyboard grows under the mouse and shrinks after it has left
        var hw = HoverWatcher(); hw.minimized()
        func grow(_ inside: Bool, _ from: Double, _ to: Double, busy: Bool = false) -> Bool { stride(from: from, through: to, by: 0.2).contains { hw.grows(inside: inside, busy: busy, now: $0) } }
        func shrink(_ inside: Bool, _ from: Double, _ to: Double, busy: Bool = false) -> Bool { stride(from: from, through: to, by: 0.2).contains { hw.shrinks(inside: inside, busy: busy, now: $0) } }
        check("a mouse left there does not open it", "\(grow(true, 0, 5))", "false")
        check("nor does passing over it or dragging", "\(grow(false, 5, 5) || grow(true, 5.2, 5.2) || grow(false, 5.4, 5.4) || grow(true, 5.6, 7, busy: true))", "false")
        check("resting on it opens it", "\(grow(false, 7.2, 7.2) || !grow(true, 7.4, 7.7))", "false")
        hw.opened(); check("opened from the corner it waits for the mouse", "\(shrink(false, 7.8, 7.9) || shrink(false, 7.9, 7.95))", "false")
        check("it stays while the mouse is there, just left or busy", "\(shrink(true, 8, 20) || shrink(false, 20.2, 23) || shrink(true, 23.2, 23.2) || shrink(false, 23.4, 26) || shrink(false, 26.2, 40, busy: true))", "false")
        check("it shrinks three seconds after", "\(shrink(false, 41, 44.2))", "true")
        hw.away = 10; hw.opened(); _ = shrink(true, 44.8, 44.8); check("the time can be chosen", "\(shrink(false, 45, 54.5)) \(shrink(false, 54.7, 55.5))", "false true"); hw.away = 3
        hw.opened(); check("without the mouse it stays open", "\(shrink(false, 60, 75))", "false")

        // The hotkey
        typealias Combo = HotKey.Combo
        check("hotkey name", "\(Combo.start.name) \(Combo(key: 96, modifiers: 0).name)", "⌃⌥K F5")
        check("a hotkey cannot take a plain letter", "\([Combo(key: 40, modifiers: 0), Combo(key: 40, modifiers: 512), Combo(key: 40, modifiers: 2048), Combo(key: 96, modifiers: 0)].map(\.isAllowed))", "[false, false, true, true]")
        do {
            let suite = "io.github.friendly-keyboard.selftest.hotkeys.\(getpid())", store = UserDefaults(suiteName: suite)!; store.removePersistentDomain(forName: suite)
            let own = Settings(defaults: store), r = HotKeyRecorder(settings: own); func now() -> String { own.hotKeys.map(\.name).joined(separator: " ") }
            let first = now(); r.start(1); r.take(Combo(key: 6, modifiers: 0)); let refused = !r.problem.isEmpty && r.recording == 1
            r.take(.start); let twice = !r.problem.isEmpty; r.take(Combo(key: 18, modifiers: 768))
            check("hotkeys are recorded", "\(first) \(refused) \(twice) \(now()) \(r.recording == nil)", "⌃⌥K true true ⌃⌥K ⇧⌘1 true")
            r.start(0); r.take(Combo(key: 40, modifiers: 256)); let changed = now(); r.start(0); r.take(Combo(key: 53, modifiers: 0)); let same = now() == changed
            r.remove(0); let one = now(); r.remove(0); check("recorded again, cancelled and removed", "\(changed) \(same) \(one) [\(now())]", "⌘K ⇧⌘1 true ⇧⌘1 []")
            store.removePersistentDomain(forName: suite)
        }

        // Trackpad gestures: fingers in a row that move by (dx, dy) and spread by a factor, lifted at the end
        func fingers(_ n: Int, _ dx: Double = 0, _ dy: Double = 0, spread k: Double = 1, time: Double = 0.2) -> [TrackpadGesture] {
            TrackpadGesture.allCases.filter { g in
                var w = GestureWatcher(), hits = 0
                func place(_ t: Double, _ c: Int) -> [GestureWatcher.Finger] { (0..<c).map { i in
                    let f = 1 + (k - 1) * t, off = Double(i) - Double(n - 1) / 2
                    return .init(id: Int32(i), x: 0.5 + dx * t + off * 0.12 * f, y: 0.5 + dy * t + (i % 2 == 0 ? 0.05 : -0.05) * f) } }
                for c in 1...n { if w.sees(place(0, c), at: 0.01 * Double(c), wanted: g) { hits += 1 } }          // they never land at once
                for i in 1...20 { if w.sees(place(Double(i) / 20, n), at: 0.05 + time * Double(i) / 20, wanted: g) { hits += 1 } }
                if n > 1, w.sees(place(1, n - 1), at: 0.06 + time, wanted: g) { hits += 1 }
                if w.sees([], at: 0.07 + time, wanted: g) { hits += 1 }
                if hits > 1 { check("a gesture counts once", "\(hits)", "1") }
                return hits == 1
            }
        }
        check("taps", "\((1...5).map { fingers($0).map(\.rawValue).joined() })", "[\"\", \"\", \"\", \"fourTap\", \"fiveTap\"]")
        check("resting fingers are no tap", "\(fingers(4, time: 1.5).count)", "0")
        check("three fingers up, down and sideways", "\([fingers(3, 0, 0.3), fingers(3, 0, -0.3), fingers(3, 0.3, 0), fingers(3, 0.02, 0.06)].map { $0.map(\.rawValue).joined() })", "[\"threeUp\", \"threeDown\", \"\", \"\"]")
        check("swipes with two or four fingers do nothing", "\(fingers(2, 0, 0.4).count + fingers(4, 0, 0.4).count + fingers(4, 0.4, 0).count)", "0")
        check("pinch and spread", "\([fingers(4, spread: 0.5), fingers(5, spread: 0.5), fingers(4, spread: 1.6), fingers(2, spread: 0.4)].map { $0.map(\.rawValue).joined() })", "[\"pinch\", \"pinch\", \"spread\", \"\"]")

        // Two-finger scrolling
        var sc = ScrollWatcher()
        func swipe(_ d: [CGFloat], glides: Bool = false, wheel: Bool = false) -> Int { d.enumerated().filter { sc.scrolls(by: $1, phase: wheel || glides ? [] : $0 == 0 ? .began : .changed, glides: glides) }.count }
        check("a scroll hides once; resting fingers, gliding and a mouse wheel do not", "\([swipe([1, 5, 9, 9, 40]), swipe([1, 1, 0, 1]), swipe([30, 30], glides: true), swipe([30, 30], wheel: true), swipe([20, 3])])", "[1, 0, 0, 0, 1]")

        // Settings open beside the keyboard, wherever it is
        let kbSize = NSSize(width: 467, height: 252), vis = NSRect(x: 0, y: 79, width: 1728, height: 1005)
        var isClear = true, small = false
        for x in stride(from: CGFloat(0), through: 1261, by: 97) { for y in stride(from: CGFloat(79), through: 832, by: 83) {
            let k = NSRect(origin: NSPoint(x: x, y: y), size: kbSize), f = NSWindow.frame(for: NSSize(width: 840, height: 640), least: SettingsWindow.least, beside: k, in: vis)
            isClear = isClear && !f.intersects(k) && vis.contains(f); small = small || f.width < 640 || f.height < 360
        } }
        check("settings are never under the keyboard", "\(isClear) \(small)", "true false")
        let tight = NSWindow.frame(for: NSSize(width: 840, height: 640), least: SettingsWindow.least, beside: NSRect(x: 300, y: 250, width: 467, height: 252), in: NSRect(x: 0, y: 0, width: 1024, height: 740))
        check("on a small screen they still fit", "\(NSRect(x: 0, y: 0, width: 1024, height: 740).contains(tight))", "true")

        // The small bar is faint, and goes away while the mouse is still
        var fd = BarFader(); fd.minimized(now: 0); let p1 = NSPoint(x: 5, y: 5), p2 = NSPoint(x: 9, y: 5)
        check("small bar is faint, gone when still, back on movement, clear when near", "\([fd.alpha(mouse: p1, near: false, now: 1), fd.alpha(mouse: p1, near: false, now: 3.9), fd.alpha(mouse: p1, near: false, now: 4.1), fd.alpha(mouse: p2, near: false, now: 9), fd.alpha(mouse: p1, near: true, now: 9.2)])", "[0.3, 0.3, 0.0, 0.3, 0.9]")

        // Menus stay between the Dock and the menu bar wherever the keyboard is
        let area = NSRect(x: 0, y: 90, width: 1728, height: 990), menu = NSSize(width: 300, height: 420)
        var clear = true
        for x in stride(from: CGFloat(0), through: 1700, by: 100) { for y in stride(from: CGFloat(0), through: 1060, by: 40) {
            let o = Controller.menuOrigin(size: menu, reach: 560, button: NSRect(x: x, y: y, width: 27, height: 27), visible: area)
            if o.y - 560 < area.minY || o.y > area.maxY || o.x < area.minX || o.x + menu.width > area.maxX { clear = false }
        } }
        check("menus stay clear of the Dock", "\(clear)", "true")
        check("menu opens below when there is room", "\(Controller.menuOrigin(size: menu, reach: 560, button: NSRect(x: 400, y: 900, width: 27, height: 27), visible: area))", "(400.0, 896.0)")

        // Tracking and learning
        let tracker = TextTracker(); var learned: [String] = []
        tracker.onWord = { w, h in learned.append(h.suffix(2).joined(separator: " ") + ">" + w) }
        for c in "Hej jag vill ha kaffx" { tracker.keyDown(code: 0, characters: String(c), flags: []) }
        tracker.keyDown(code: 51, characters: "", flags: []); tracker.keyDown(code: 0, characters: "e", flags: []); tracker.keyDown(code: 0, characters: ".", flags: [])
        check("words reported", learned.joined(separator: " "), ">Hej hej>jag hej jag>vill jag vill>ha vill ha>kaffe")
        // Each window keeps its language
        let lang = SuggestionEngine(model: PersonalModel())
        func inWindow(_ w: String, _ text: String) -> String { var c = TypingContext(text); c.window = w; return lang.findWindowLanguage(c)?.code ?? "both" }
        check("new window offers both languages", inWindow("a", ""), "both")
        check("Swedish window", inWindow("a", "Jag tycker att vi ska "), "sv")
        check("English window", inWindow("b", "I think that we should "), "en")
        check("windows remember their language", inWindow("a", "") + inWindow("b", "") + inWindow("c", ""), "svenboth")
        check("one foreign word changes nothing", inWindow("a", "Jag tycker att vi ska the "), "sv")
        check("a few words in the other language switch", inWindow("a", "Jag tycker att det är bra. But I think that we should have "), "en")
        check("and it is remembered", inWindow("a", ""), "en")
        check("languages of the Mac", Language.matching(["sv-SE", "pt-BR", "en-GB", "de-DE"], in: ["en", "en_GB", "sv", "de", "pt_BR", "pt_PT"]).joined(separator: " ") + " / " + Language.matching(["zh-Hans-CN"], in: ["en", "sv"]).joined(), "sv pt_BR en_GB / en")
        if Set(["de", "fr"]).isSubset(of: Set(Language.available)) {
            lang.languages = [.english, Language("de"), Language("fr")]
            check("other languages are told apart", inWindow("x", "Ich glaube, dass wir morgen nicht kommen können ") + " " + inWindow("y", "Je pense que nous allons partir demain matin ") + " " + inWindow("z", "I think that we should leave tomorrow "), "de fr en")
            // macOS fetches the words of a language when it is first used, and until then it knows none to offer.
            func offered() -> Bool {
                (NSSpellChecker.shared.completions(forPartialWordRange: NSRange(location: 0, length: 3), in: "Hau", language: "de", inSpellDocumentWithTag: 0) ?? []).contains { $0.lowercased() == "hause" }
            }
            for _ in 0..<20 where !offered() { RunLoop.main.run(until: Date() + 0.25) }
            if offered() { check("German words are completed", "\(lang.completions(TypingContext("Ich möchte morgen nach Hau")).contains { $0.lowercased() == "hause" })", "true") }
            else { print("skip German words are completed: macOS has no German words here yet") }
            lang.languages = [.english, .swedish]
        }
        check("counters in titles are ignored", "\(TextTracker.windowName("(3) Anna – Chat") == TextTracker.windowName("(12) Anna – Chat"))", "true")
        // The keyboard knows the text without asking the app again, until the cursor may have moved
        let k = TextTracker()
        k.keyDown(code: 0, characters: "a", flags: []); check("unknown text is not trusted", k.known ?? "-", "-")
        k.noteField("Hej du a", typed: "a"); k.keyDown(code: 0, characters: "b", flags: []); check("known text follows typing", k.known ?? "-", "Hej du ab")
        k.keyDown(code: 123, characters: "", flags: []); check("moving the cursor forgets it", k.known ?? "-", "-")
        let m = PersonalModel()
        for _ in 0..<3 { m.learn("sunflower", after: ["i", "use"]) }
        let e = SuggestionEngine(model: m)
        check("learned word completes", e.completions(TypingContext("I use sun")).first ?? "", "sunflower")
        check("capitals follow typing", e.completions(TypingContext("I use Sun")).first ?? "", "Sunflower")
        m.blocked.insert("sunflower"); check("blocked word is gone", "\(e.completions(TypingContext("I use sun")).contains("sunflower"))", "false")
        check("numbers are not learned", "\(PersonalModel.isLearnable("hunter2"))", "false")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("akp-test-\(getpid())/learned.json")
        m.save(url); check("learned words survive restart", "\(PersonalModel.load(url).words["sunflower"] ?? 0)", "3")
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        print(failures == 0 ? "All checks passed" : "\(failures) FAILED"); if failures > 0 { exit(1) }
    }
}
