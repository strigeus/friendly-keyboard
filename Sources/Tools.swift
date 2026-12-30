import AppKit
import SQLite3

/// Command-line modes used for checking the app without touching the user's windows.
func runTool(_ args: [String]) -> Bool {
    RemoteText.isFront = { false }          // the results must not depend on which app is in front
    app.setActivationPolicy(.prohibited)
    func option(_ n: String) -> String? { args.firstIndex(of: n).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    switch args[1] {
    case "--snapshot":
        // Volatile overrides: nothing is written to the user's settings.
        var over: [String: Any] = ["zoom": Double(option("--zoom") ?? "") ?? Double(Settings.shared.zoom), "keyTextScale": Double(option("--key") ?? "") ?? 1.0,
                                   "suggestionTextScale": Double(option("--sugg") ?? "") ?? 2.2, "darkTheme": !args.contains("--light"), "twoLines": args.contains("--two"), "compactTitle": args.contains("--compact")]
        if args.contains("--fresh") { over["panelID"] = ""; over["largeArrows"] = false; over["editingRow"] = RowKey.standard.map(\.stored) }      // as a new user sees it
        if let s = option("--shape") { over["keyShape"] = s }
        UserDefaults.standard.setVolatileDomain(over, forName: UserDefaults.argumentDomain); Settings.shared.reread()
        Output.shared.isTest = true; Output.shared.sink = { _ in }
        let v = KeyboardView(panel: Controller.currentPanel())
        KeyboardLayout.shared.hardwareID = v.panel.hardwareID
        v.suggestions = (option("--words") ?? "").split(separator: ",").map(String.init)
        if args.contains("--shift") { Output.shared.press(.shift) }
        if args.contains("--fn") { Output.shared.press(.fn); v.modifiersChanged() }
        v.canUndo = args.contains("--undo"); v.showsClipboard = args.contains("--clipboard")
        if args.contains("--held-shift") {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 56, keyDown: true)!; e.type = .flagsChanged; e.flags = .maskShift
            Output.shared.systemFlags = { .maskShift }; Output.shared.modifiersChanged(e)
        }
        if args.contains("--states") { Output.shared.press(.shift); Output.shared.press(.command); Output.shared.press(.command); Output.shared.press(.fn) }
        v.frame = NSRect(origin: .zero, size: v.windowSize(zoom: Settings.shared.zoom))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = v.bounds.size
        v.cacheDisplay(in: v.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
    case "--windows":
        // Draws the editor and the language window without showing them.
        func draw(_ v: NSView, _ name: String) {
            v.layoutSubtreeIfNeeded()
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[2] + "/" + name))
        }
        let e = RowEditor(); e.build(); e.fillKeys(); e.refresh(); draw(e.window!.contentView!, "editor.png")
        let bar = MiniView(restore: {}, entered: {}); bar.frame.size = MiniView.size; draw(bar, "bar.png")
        let c = Controller()
        for ok in [false, true] { let w = WelcomeWindow(controller: c); w.isTrusted = { ok }; w.build(); w.refresh(); draw(w.window!.contentView!, "welcome\(ok ? 2 : 1).png"); print(w.stateText) }
        let w = c.settingsWindow; w.build(); w.model.refresh()
        for p in SettingsPage.allCases {
            w.model.page = p
            RunLoop.main.run(until: Date() + 0.3); draw(w.window!.contentView!, "settings-\(p.rawValue).png")
        }
    case "--suggest":
        // Uses an empty personal model, so results do not depend on what has been learned.
        let engine = SuggestionEngine(model: PersonalModel())
        engine.warmUp(); RunLoop.main.run(until: Date() + 3)
        for text in args.dropFirst(2) {
            let c = TypingContext(text), t = Date()
            var out: [String]?
            if c.prefix.isEmpty { engine.nextWords(c) { out = $0 } } else { out = engine.completions(c) }
            while out == nil { RunLoop.main.run(until: Date() + 0.002) }
            print("«\(text)» \(Int(Date().timeIntervalSince(t) * 1000)) ms: \(out!.prefix(8).joined(separator: " · "))")
        }
    case "--lifecycle":
        // Presses close and minimize, and moves the keyboard away, then holds a pretend mouse in the corner.
        NSApplication.shared.setActivationPolicy(.accessory); Extras.allowed = false; KeyboardPanel.invisible = true
        let saved = Settings.shared.frameOrigin, delegate = AppDelegate()
        NSApplication.shared.delegate = delegate
        var c: Controller { delegate.controller }
        func run(_ s: Double) { RunLoop.main.run(until: Date() + s) }
        func corner(_ seconds: Double) { let f = NSScreen.screens[0].frame, t = ProcessInfo.processInfo.systemUptime
            c.watchCorner(mouse: NSPoint(x: f.midX, y: f.midY), now: t); for i in 0...Int(seconds * 5) { c.watchCorner(mouse: NSPoint(x: f.minX, y: f.maxY), now: t + Double(i) / 5) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            func say(_ n: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", n) }
            say("shown at start", c.window.isVisible)
            c.closePressed(); run(1.5); say("close hides and keeps running", !c.window.isVisible && NSApp.isRunning)
            corner(0.8); say("under a second does nothing", !c.window.isVisible)
            corner(3.2); run(0.2); say("corner shows it again", c.window.isVisible)
            say("no icon in the menu bar unless chosen", delegate.wantsStatusItem == Settings.shared[.menuBarIcon])
            c.closePressed(); run(0.2); say("an icon while hidden", delegate.wantsStatusItem); _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false); run(0.2); say("opening the app again shows it", c.window.isVisible)
            c.minimizePressed(); run(0.2); corner(3.2); run(0.2); say("corner restores minimized", c.window.isVisible)
            // Clicks in the settings window, which is see-through and behind everything, with settings of its own.
            let suite = "friendly-keyboard-test-\(getpid())", own = Settings(defaults: UserDefaults(suiteName: suite)!)
            let sw = SettingsWindow(controller: c, settings: own); sw.build(); let win = sw.window!; win.alphaValue = 0; win.ignoresMouseEvents = true; win.orderBack(nil); run(0.3)
            func click(_ x: CGFloat, _ y: CGFloat) {
                for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    win.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: win.contentView!.bounds.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                    run(0.1)
                }
            }
            let c1 = own[.cornerReveal]; click(300, 172); let c2 = own[.cornerReveal]; click(745, 172); let c3 = own[.cornerReveal]
            say("a settings row and its switch can be clicked (\(c1) \(c2) \(c3))", c1 != c2 && c1 == c3)
            click(100, 155); let shown = sw.model.page; let z = own.zoom; click(711, 169); win.orderOut(nil)
            say("settings pages and the size buttons work (\(shown.rawValue), \(Int(own.zoom * 100 - z * 100)))", shown == .appearance && abs(own.zoom - z - 0.1) < 0.001)
            UserDefaults.standard.removePersistentDomain(forName: suite)
            c.show(); c.scrolled(by: 30, phase: .began, glides: false); say("two-finger scrolling minimizes", !c.window.isVisible && c.mini!.isVisible); c.show()
            // A pretend mouse on the minimized keyboard, then away from it.
            let realMouse = c.mouse; var at = NSPoint(x: -9999, y: -9999); c.mouse = { (at, false) }
            c.window.setFrameOrigin(NSPoint(x: 300, y: 300)); let was = c.window.frame
            c.minimizePressed(); run(1); say("minimized stays small and gets faint", !c.window.isVisible && c.mini!.isVisible && abs(c.mini!.alphaValue - BarFader.faint) < 0.01)
            run(3); say("the small bar disappears while the mouse is still", c.mini!.isVisible && c.mini!.alphaValue < 0.01)
            func onBar() -> NSPoint { NSPoint(x: c.mini!.frame.midX, y: c.mini!.frame.midY) }
            at = onBar(); run(0.7); say("mouse on it opens it in place", c.window.isVisible && !c.mini!.isVisible && c.window.frame == was)
            let t0 = ProcessInfo.processInfo.systemUptime; c.view.ignoreClicks(in: c.mini!.frame, until: t0 + 0.6)
            say("a click meant for the bar presses nothing", c.view.ignores(at, now: t0) && !c.view.ignores(at, now: t0 + 1) && !c.view.ignores(NSPoint(x: was.maxX - 5, y: was.minY + 5), now: t0))
            at = NSPoint(x: -9999, y: -9999); run(c.settings.shrinkDelay - 0.8); say("still open just after the mouse left", c.window.isVisible)
            run(1.6); say("shrinks after the chosen time", !c.window.isVisible && c.mini!.isVisible)
            c.mini!.setFrameOrigin(NSPoint(x: 420, y: 560)); at = onBar(); run(0.7)
            say("opens where the bar was dragged", c.window.isVisible && c.window.frame.contains(at) && abs(c.window.frame.minX - 420) < 1)
            let post = c.output.sink; c.output.sink = { _ in }; c.output.press(.shift); at = NSPoint(x: -9999, y: -9999); run(c.settings.shrinkDelay + 0.8); say("stays while a modifier key is on", c.window.isVisible)
            c.output.releaseAll(); c.output.sink = post; c.show(); run(c.settings.shrinkDelay + 0.6); say("opened another way it stays", c.window.isVisible); c.mouse = realMouse
            c.window.setFrameOrigin(NSPoint(x: 9000, y: -4000)); run(0.2); corner(3.2); run(0.2)
            say("corner brings back from outside", Controller.visiblePart(c.window.frame, screens: [NSScreen.screens[0].frame]) > 0.98)
            // A suggestion clicked right after a letter must use that letter. Nothing is typed into other apps here.
            let real = c.output.sink; var deleted = 0, inserted = ""
            c.output.sink = { e in
                guard e.type == .keyDown else { return }
                if e.getIntegerValueField(.keyboardEventKeycode) == 51 { deleted += 1; return }
                var n = 0, u = [UniChar](repeating: 0, count: 64); e.keyboardGetUnicodeString(maxStringLength: 64, actualStringLength: &n, unicodeString: &u)
                inserted += String(utf16CodeUnits: u, count: n)
            }
            c.tracker.onWord = { _, _ in }          // these words must not be learned
            c.tracker.reset()
            for ch in "Kan du hjä" { c.tracker.keyDown(code: 0, characters: String(ch), flags: []) }
            c.keyPressed(Key(rect: .zero, fontSize: 1, text: "hjälpa", action: .suggestion("hjälpa")), repeating: false)
            say("quick click completes the word (deleted \(deleted), inserted \"\(inserted)\")", deleted == 0 && inserted.trimmingCharacters(in: .whitespaces) == "lpa")
            deleted = 0; inserted = ""; c.keyPressed(Key(rect: .zero, fontSize: 1, text: "", action: .undo), repeating: false)
            say("undo takes the word back (deleted \(deleted), text now \"\(c.tracker.buffer)\")", c.tracker.buffer == "Kan du hjä" && inserted.isEmpty && deleted > 0)
            c.tracker.takeBack(3, "hkä"); deleted = 0; inserted = ""
            c.keyPressed(Key(rect: .zero, fontSize: 1, text: "hjälpa", action: .suggestion("hjälpa")), repeating: false)
            let fixed = c.tracker.buffer; c.keyPressed(Key(rect: .zero, fontSize: 1, text: "", action: .undo), repeating: false)
            say("a corrected word, and undo (\"\(fixed)\", \"\(c.tracker.buffer)\")", fixed.hasPrefix("Kan du hjälpa") && c.tracker.buffer == "Kan du hkä" && inserted.hasSuffix("hkä"))
            deleted = 0; c.tracker.keyDown(code: 0, characters: "x", flags: []); c.keyPressed(Key(rect: .zero, fontSize: 1, text: "", action: .undo), repeating: false)
            say("undo is gone after typing", deleted == 0)
            // One suggestion after another needs no space key, and a space pressed anyway is not doubled.
            func word(_ w: String) { c.keyPressed(Key(rect: .zero, fontSize: 1, text: w, action: .suggestion(w)), repeating: false) }
            func key(_ usb: Int) { c.keyPressed(Key(rect: .zero, fontSize: 1, action: .key(usb: usb)), repeating: false) }
            c.tracker.reset(); for ch in "Kan du hjä" { c.tracker.keyDown(code: 0, characters: String(ch), flags: []) }
            deleted = 0; inserted = ""; word("hjälpa"); word("mig"); word("med")
            say("suggestions can be chained (\"\(inserted)\")", inserted == "lpa mig med " && deleted == 0 && c.tracker.buffer == "Kan du hjälpa mig med ")
            inserted = ""; key(44); say("a space after a suggestion is not doubled", inserted.isEmpty)
            key(44); say("a second one is typed", inserted == " ")
            word("det"); deleted = 0; key(55); say("a period removes the space", deleted == 1)
            c.tracker.reset(); for ch in "hej" { c.tracker.keyDown(code: 0, characters: String(ch), flags: []) }
            c.tracker.mouse(down: false, own: true); say("lifting the fingers keeps the text", c.tracker.buffer == "hej")
            c.tracker.mouse(down: true, own: false); say("a click elsewhere forgets it", c.tracker.buffer.isEmpty); c.tracker.mouse(down: false, own: true)
            // Dictations for a remote desktop window, with a pretend history file and nothing typed for real.
            let r = RemoteDictation.shared, frontCheck = RemoteText.isFront; var isRemote = false, typed = "", shifts = 0
            r.file = NSTemporaryDirectory() + "akp-history-\(getpid()).sqlite3"; r.pause = 200; r.modifiersHeld = { false }; r.inTextField = { false }; r.prepare = { c.dictated($0) }
            RemoteText.isFront = { isRemote }
            func read(_ e: CGEvent) {
                if e.type == .flagsChanged { shifts += 1; return }
                guard e.type == .keyDown else { return }
                let k = Int(e.getIntegerValueField(.keyboardEventKeycode))
                var n = 0, u = [UniChar](repeating: 0, count: 8); e.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &n, unicodeString: &u)
                typed += k == 36 ? "\n" : k == 0 && n > 0 && u[0] != 97 && u[0] != 65 ? String(utf16CodeUnits: u, count: n) : KeyboardLayout.shared.translate(mac: k, flags: e.flags).text
            }
            r.post = { e in _ = RemoteDictation.onMain { read(e) } }
            var h: OpaquePointer?; sqlite3_open(r.file, &h); sqlite3_exec(h, "PRAGMA journal_mode=WAL; CREATE TABLE history (id TEXT PRIMARY KEY, payload BLOB NOT NULL)", nil, nil, nil)
            func dictate(_ id: String, _ text: String, app: String = "Windows App", age: Double = 0) {
                let d = try! JSONSerialization.data(withJSONObject: ["id": id, "appName": app, "timestamp": Date().timeIntervalSinceReferenceDate - age, "processedText": text, "rawText": "x"])
                sqlite3_exec(h, "insert or replace into history values ('\(id)', x'\(d.map { String(format: "%02x", $0) }.joined())')", nil, nil, nil)
            }
            c.tracker.reset(); dictate("old", "Before."); isRemote = true; r.enabled = true; r.update(); run(0.5)
            say("earlier dictations are not typed", typed.isEmpty)
            let said = "Hej, åäö ÅÄÖ! Why “not” – it’s 100% @home?\nLine é 😀"
            dictate("a", said); run(1.2)
            say("a dictation is typed key by key (\"\(typed.replacingOccurrences(of: "\n", with: "⏎"))\")", typed == "Hej, åäö ÅÄÖ! Why \"not\" - it's 100% @home?\nLine é 😀" && shifts > 0)
            typed = ""; dictate("a", said); dictate("b", "Too old", age: 60); dictate("c", "Elsewhere", app: "Notes"); run(0.6)
            say("nothing twice, old or for another app", typed.isEmpty)
            c.tracker.reset(); c.tracker.takeBack(0, "Before.")          // a real click during the test may have cleared it
            dictate("d", "Next one."); run(0.6); say("the next one is kept apart (\"\(typed)\")", typed == " Next one.")
            c.tracker.reset(); c.tracker.takeBack(0, "Before.")
            typed = ""; r.modifiersHeld = { true }; dictate("e", "Held"); run(0.4); let early = typed; r.modifiersHeld = { false }; run(0.5)
            say("waits until modifier keys are released (\"\(early)\", \"\(typed)\")", early.isEmpty && typed == " Held")
            typed = ""; dictate("f", String(repeating: "long ", count: 400)); run(0.4); isRemote = false; r.update(); run(0.2); let cut = typed.count; run(0.4)
            say("stops when another app comes to the front (\(cut) typed)", cut > 0 && cut < 2000 && typed.count == cut)
            isRemote = true; typed = ""; c.output.sink = read; c.output.insert("Då så "); say("suggestions use real keys there", typed == "Då så ")
            // The clipboard key: there only in front of a remote desktop, types everything, and a second click stops it.
            func hasKey() -> Bool { c.view.keys.contains { if case .typeClipboard = $0.action { return true }; return false } }
            func clip() { c.keyPressed(Key(rect: .zero, fontSize: 1, action: .typeClipboard), repeating: false) }
            let words = Settings.shared[.showSuggestions], clipFront = r.onFront, clipTyping = r.onClipboard, realClip = r.clipboard
            r.onFront = { c.view.showsClipboard = $0 }; r.onClipboard = { c.view.isTypingClipboard = $0 }
            r.update(); say("clipboard key appears", hasKey() == words); isRemote = false; r.update(); say("clipboard key goes away", !hasKey()); isRemote = true; r.update()
            c.output.sink = { _ in }; typed = ""; r.clipboard = { ("C:\\Temp\\å.txt\nif (a) {\n\tb();\n}", false) }; c.tracker.reset(); clip(); run(0.5)
            say("clipboard is typed (\"\(typed.replacingOccurrences(of: "\n", with: "⏎"))\")", typed == "C:\\Temp\\å.txt\nif (a) {\n    b();\n}" && !r.isTypingClipboard)
            typed = ""; r.clipboard = { ("hemligt", true) }; clip(); run(0.3); say("clipboard passwords are typed but not remembered", typed == "hemligt" && c.tracker.buffer.isEmpty)
            typed = ""; r.clipboard = { (String(repeating: "long ", count: 2000), false) }; clip(); clip(); run(0.7); let going = r.isTypingClipboard; clip(); run(0.2); let end = typed.count; run(0.3)
            say("clipboard typing stops on a second click (\(end) typed)", going && end > 0 && end < 10000 && typed.count == end && !r.isTypingClipboard)
            r.onFront = clipFront; r.onClipboard = clipTyping; r.clipboard = realClip; c.view.showsClipboard = false
            r.enabled = false; RemoteText.isFront = frontCheck; run(0.2); sqlite3_close(h)
            for x in ["", "-wal", "-shm"] { unlink(r.file + x) }
            c.output.sink = real; c.tracker.reset()
            // Where the real menu would open with the keyboard at the bottom of the screen.
            let v = NSScreen.screens[0].visibleFrame
            c.window.setFrameOrigin(NSPoint(x: v.midX, y: v.minY)); run(0.2)
            let menu = c.optionsMenu(), spot = c.place(menu, from: NSRect(x: c.view.bounds.width - 28, y: 3, width: 27, height: 27)), bottom = spot.map { $0.origin.y - $0.reach } ?? -1
            say("menu is above the Dock (\(menu.numberOfItems) items, bottom \(bottom), Dock top \(v.minY))", bottom >= v.minY && menu.size.height > 80)
            if let saved { Settings.shared.frameOrigin = saved } else { UserDefaults.standard.removeObject(forKey: "origin") }
            c.engine.stop(); exit(0)
        }
        NSApplication.shared.run()
    case "--stress":
        // Types quickly while the engine works on its own thread, and records the longest wait on the main thread.
        let bg = BackgroundEngine(); bg.start(); bg.configure(languages: ["en", "sv"], emoji: false, phrases: true)
        RunLoop.main.run(until: Date() + 3)
        let text = "Kan du hjälpa mig med det här tehre I would like to change hjäplm the keyboard so that it feels quick "
        var answers = 0, waits: [Double] = [], last = DispatchTime.now().uptimeNanoseconds
        let beat = Timer(timeInterval: 0.002, repeats: true) { _ in let n = DispatchTime.now().uptimeNanoseconds; waits.append(Double(n - last) / 1e6 - 2); last = n }
        RunLoop.main.add(beat, forMode: .common)
        for n in 1...300 { let s = String(repeating: text, count: 3).prefix(n)
            bg.suggest(TypingContext(String(s)), limit: 12) { if !$0.isEmpty { answers += 1 } }
            RunLoop.main.run(until: Date() + 0.03) }
        RunLoop.main.run(until: Date() + 1); waits.sort()
        print("answers \(answers) of 300 letters; main thread wait: 99% \(String(format: "%.1f", waits[waits.count * 99 / 100])) ms, longest \(String(format: "%.1f", waits.last!)) ms")
        // The same questions one at a time on both threads must give the same answers.
        let direct = SuggestionEngine(model: PersonalModel.load()); direct.warmUp(); direct.allowsEmoji = false
        RunLoop.main.run(until: Date() + 2)
        var same = 0, asked = 0
        for n in stride(from: 6, through: 100, by: 3) {
            let c = TypingContext(String(text.prefix(n))); var x: [String]?, y: [String]?
            // One after the other: the spell checker's language is shared by the whole program.
            direct.simpleForTest(c) { x = $0 }
            var limit = Date() + 2; while x == nil, Date() < limit { RunLoop.main.run(until: Date() + 0.01) }
            RunLoop.main.run(until: Date() + 0.2)
            bg.suggestSimple(c) { y = $0 }
            limit = Date() + 2; while y == nil, Date() < limit { RunLoop.main.run(until: Date() + 0.01) }
            RunLoop.main.run(until: Date() + 0.2)
            asked += 1; if x != nil, x == y { same += 1 } else { print("differs at \(n): \(x ?? []) / \(y ?? [])") }
        }
        print("same answers on both threads: \(same) of \(asked)")
        direct.lm.stop(); bg.stop(); RunLoop.main.run(until: Date() + 0.3)
    case "--controls": SystemControls.report()
    case "--requests":                              // how long the part that must run on the main thread takes
        for l in ["en", "sv", "en", "sv"] {
            var ms: [Double] = []
            for i in 0..<25 {
                let t = ProcessInfo.processInfo.systemUptime, text = "Jag vill \(i) "
                NSSpellChecker.shared.setLanguage(l)
                NSSpellChecker.shared.requestCandidates(forSelectedRange: NSRange(location: text.utf16.count, length: 0), in: text, types: NSTextCheckingAllTypes, options: nil, inSpellDocumentWithTag: 0) { _, _ in }
                ms.append((ProcessInfo.processInfo.systemUptime - t) * 1000); RunLoop.main.run(until: Date() + 0.05)
            }
            print(l, String(format: "first %.2f ms, then median %.2f, worst %.2f", ms[0], ms.dropFirst().sorted()[12], ms.dropFirst().max()!))
        }
    case "--extras":
        print("trackpad opened:", DragRelease.start(), "running:", DragRelease.isRunning)      // switched off, so it releases nothing
    case "--perf":
        // Time on the main thread for the things that happen while typing, in milliseconds.
        func time(_ name: String, _ n: Int = 20, _ f: (Int) -> Void) {
            f(0); var all: [Double] = []
            for i in 0..<n { let t = DispatchTime.now().uptimeNanoseconds; f(i); all.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6) }
            all.sort(); print(String(format: "%-34@ median %6.2f  worst %6.2f", name as NSString, all[n / 2], all[n - 1]))
        }
        let v = KeyboardView(panel: Controller.currentPanel()); v.frame = NSRect(origin: .zero, size: v.windowSize(zoom: Settings.shared.zoom))
        v.suggestions = ["one", "two", "three", "four"]
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * 2), pixelsHigh: Int(v.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = v.bounds.size
        time("draw everything", args.contains("--long") ? 150 : 20) { _ in v.cacheDisplay(in: v.bounds, to: rep) }
        time("draw one key") { _ in v.cacheDisplay(in: NSRect(x: 60, y: 150, width: 27, height: 26), to: rep) }
        time("draw suggestions") { _ in v.cacheDisplay(in: NSRect(x: 0, y: 34, width: v.bounds.width, height: 26), to: rep) }
        time("new suggestions") { i in v.suggestions = i % 2 == 0 ? ["one", "two"] : ["three", "four", "five"] }
        time("find key under mouse") { i in v.probe(NSPoint(x: 20 + Double(i) * 19, y: 180)) }
        let e = SuggestionEngine(model: PersonalModel.load()); e.warmUp(); RunLoop.main.run(until: Date() + 3); e.lm.stop()
        let words = ["Kan du hj", "I am writ", "Det var myck", "we shoul", "jag vill hel", "the keybo", "something diffe", "en ny funk", "tehre", "hjäplm"]
        time("simple completions") { i in _ = e.completions(TypingContext(words[i % 10])) }
        time("spelling guesses") { i in _ = e.guesses(TypingContext(words[i % 10])) }
    case "--bench":
        // --bench cases.jsonl [--simple]: each line has "text" (up to the cursor), "prefix" and "answer"; prints one JSON line per case.
        let engine = SuggestionEngine(model: PersonalModel())
        engine.warmUp(); RunLoop.main.run(until: Date() + 3)
        engine.keepsWindowLanguage = !args.contains("--all-languages")
        let simple = args.contains("--simple"), limit = Date() + 60
        if simple { engine.lm.stop(); RunLoop.main.run(until: Date() + 0.5) } else { while !engine.lm.ready, Date() < limit { RunLoop.main.run(until: Date() + 0.05) }; if !engine.lm.ready { print("model not available"); exit(1) } }
        for line in try! String(contentsOfFile: args[2], encoding: .utf8).split(separator: "\n") {
            let j = try! JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any], t = Date()
            var out: [String]?
            var c = TypingContext((j["text"] as! String) + (j["prefix"] as! String)); c.window = j["window"] as? String ?? "\(j["i"]!)"
            engine.suggest(c, timeout: 5) { out = $0 }
            while out == nil { RunLoop.main.run(mode: .default, before: Date() + 0.002) }
            let d = try! JSONSerialization.data(withJSONObject: ["i": j["i"]!, "out": out!, "ms": Int(Date().timeIntervalSince(t) * 1000)])
            print(String(data: d, encoding: .utf8)!)
        }
        engine.lm.stop()
    case "--selftest": SelfTest.run()
    default: return false
    }
    return true
}
