import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// Fires once when the mouse has stayed in the top left corner of a screen for three seconds.
struct CornerWatcher {
    static let hold = 3.0, size: CGFloat = 6
    private var since: Double?, fired = false
    mutating func update(mouse: NSPoint, screens: [NSRect], now: Double) -> Bool {
        let inside = screens.contains { mouse.x >= $0.minX - 1 && mouse.x <= $0.minX + Self.size && mouse.y <= $0.maxY + 1 && mouse.y >= $0.maxY - Self.size }
        guard inside else { since = nil; fired = false; return false }
        guard let start = since else { since = now; return false }
        if !fired, now - start >= Self.hold { fired = true; return true }
        return false
    }
}

final class KeyboardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Controller: NSObject, KeyboardViewDelegate, NSWindowDelegate, NSMenuDelegate {
    let settings = Settings.shared, output = Output.shared, tracker = TextTracker()
    let engine = BackgroundEngine()
    let model = PersonalModel.load()        // the engine keeps its own copy for ranking; this one is saved to disk
    let view: KeyboardView
    let window: KeyboardPanel
    private var mini: KeyboardPanel?
    private(set) var openMenu: NSMenu?
    private var context = TypingContext("")
    private var refreshItem: DispatchWorkItem?, saveItem: DispatchWorkItem?
    private var corner = CornerWatcher()
    private struct Accepted { var inserted: String, removed: String, learned: [(String, [String])] }
    private var accepted: Accepted? { didSet { view.canUndo = accepted != nil } }
    private var learning: [(String, [String])] = [], showAtOnce = false
    private var fetchID = 0, askID = 0, asked: TypingContext?
    private var autoSpaceAdded = false
    private var acceptedWord: String?          // set after a suggestion without a trailing space: offer next words
    private var offersNextWord = false
    private var lastActivity = Date(), faded = false
    private var trusted = AXIsProcessTrusted()
    private lazy var settingsWindow = SettingsWindow(controller: self)

    override init() {
        view = KeyboardView(panel: Self.currentPanel())
        KeyboardLayout.shared.hardwareID = view.panel.hardwareID
        let size = view.windowSize(zoom: Settings.shared.zoom)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        let origin = Settings.shared.frameOrigin ?? NSPoint(x: screen.midX - size.width / 2, y: screen.minY + 40)
        window = KeyboardPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        super.init()
        for w in [window] { configure(w) }
        window.contentView = view
        window.delegate = self
        view.delegate = self
        engine.start()
        applySettings()
    }
    private func configure(_ w: NSPanel) {
        w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true
        w.hidesOnDeactivate = false; w.becomesKeyOnlyIfNeeded = true; w.isReleasedWhenClosed = false; w.animationBehavior = .none
    }

    static func currentPanel() -> Panel {
        let id = Settings.shared.panelID
        if !id.isEmpty, id != PanelStore.standard.id, let own = PanelStore.load().first(where: { $0.id == id }) { return own }
        return PanelStore.configured()
    }

    func start() {
        engine.onReady = { [weak self] in self?.scheduleRefresh() }
        output.onChange = { [weak self] in self?.view.modifiersChanged() }
        output.ignoresPoint = { [weak self] p in
            guard let self, let h = NSScreen.screens.first?.frame.height else { return false }
            return self.window.isVisible && self.window.frame.contains(NSPoint(x: p.x, y: h - p.y))
        }
        tracker.onChange = { [weak self] in self?.textChanged() }
        tracker.onWord = { [weak self] w, h in self?.learn(w, h) }
        tracker.start()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(settingsChanged), name: Settings.changed, object: nil)
        nc.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(layoutChanged), name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
        watchModifiers()
        output.refreshCapsLock()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        let corner = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.output.forgetReleasedModifiers()
            self?.watchCorner(mouse: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
        }
        corner.tolerance = 0.05
        RunLoop.main.add(corner, forMode: .common)
        screensChanged()
        show()
        updateNotice(); scheduleRefresh()
    }

    private var modifierMonitors: [Any] = []
    /// Like the key monitors, these only work once Accessibility access is granted, so they are set up again then.
    private func watchModifiers() {
        modifierMonitors.forEach(NSEvent.removeMonitor)
        func changed(_ e: NSEvent) { output.refreshCapsLock(); if let c = e.cgEvent { output.modifiersChanged(c) } }
        modifierMonitors = [NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: changed),
                            NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { changed($0); return $0 }].compactMap { $0 }
    }

    // MARK: Showing and hiding
    var isShown: Bool { window.isVisible || mini?.isVisible == true }
    func show() { mini?.orderOut(nil); view.cancelPress(); window.orderFrontRegardless(); activity() }
    func hide() { output.releaseAll(); view.cancelPress(); mini?.orderOut(nil); window.orderOut(nil) }
    func closePressed() { hide() }
    func minimizePressed() {
        output.releaseAll(); view.cancelPress()
        let f = window.frame
        let m = mini ?? KeyboardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        if mini == nil { configure(m); m.contentView = MiniView { [weak self] in self?.show() }; mini = m }
        m.setFrame(NSRect(x: f.minX, y: f.maxY - 34, width: 130, height: 34), display: true)
        window.orderOut(nil); m.orderFrontRegardless()
    }

    func watchCorner(mouse: NSPoint, now: Double) {
        guard settings[.cornerReveal] else { return }
        if corner.update(mouse: mouse, screens: NSScreen.screens.map(\.frame), now: now) { reveal(mouse: mouse) }
    }
    /// Part of the keyboard that can be seen, 0 to 1.
    static func visiblePart(_ f: NSRect, screens: [NSRect]) -> CGFloat {
        screens.reduce(0) { let i = $1.intersection(f); return $0 + (i.isNull ? 0 : i.width * i.height) } / max(1, f.width * f.height)
    }
    /// Brings the keyboard back onto the screen the mouse is on, if it is hidden, minimized, on another screen or partly outside.
    func reveal(mouse: NSPoint) {
        guard let s = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) }) ?? NSScreen.main else { return }
        if window.isVisible, window.isOnActiveSpace, Self.visiblePart(window.frame, screens: [s.frame]) > 0.98 { return activity() }
        window.setFrameOrigin(Self.origin(bringing: window.frame, into: s.visibleFrame))
        show()
        if settings[.showSuggestions] { scheduleRefresh() }
    }
    static func origin(bringing f: NSRect, into v: NSRect) -> NSPoint {
        guard visiblePart(f, screens: [v]) > 0 else { return NSPoint(x: v.midX - f.width / 2, y: v.minY + 40) }
        return NSPoint(x: max(v.minX, min(f.minX, v.maxX - f.width)), y: max(v.minY, min(f.minY, v.maxY - f.height)))
    }

    func activity() { lastActivity = Date(); if faded { faded = false; fade(to: settings.opacity) } }
    private func fade(to a: CGFloat) { NSAnimationContext.runAnimationGroup { $0.duration = 0.25; window.animator().alphaValue = a } }
    private func tick() {
        if settings[.fadeEnabled], !faded, window.isVisible, Date().timeIntervalSince(lastActivity) > settings.fadeDelay, !window.frame.contains(NSEvent.mouseLocation) {
            faded = true; fade(to: min(settings.opacity, settings.fadeOpacity))
        }
        let now = AXIsProcessTrusted()
        if now != trusted { trusted = now; if now { tracker.start(); watchModifiers(); Extras.apply() }; updateNotice(); scheduleRefresh() }
    }
    private func updateNotice() { view.notice = trusted ? nil : "Click here to allow typing: turn on Accessibility access" }

    // MARK: Typing
    func keyPressed(_ key: Key, repeating: Bool) {
        activity()
        defer { view.used(key) }
        switch key.action {
        case .suggestion(let s): s.isEmpty ? welcome.show() : accept(s)
        case .undo: undo()
        case .typeClipboard: output.releaseAll(); typeClipboard()
        case .macro(let presses):
            var delay = 0.0
            for p in presses {
                delay += p.delay
                if delay == 0 { output.tapKey(mac: p.macKeyCode, flags: p.modifiers.union(output.flags)) }
                else { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self.output.tapKey(mac: p.macKeyCode, flags: p.modifiers) } }
            }
            output.clearLatched()
        case .key(let usb): press(usb: usb, repeating: repeating)
        case .panelList, .unsupported: break
        }
    }
    private func press(usb: Int, repeating: Bool) {
        if let m = Modifier.from(usb: usb) { output.press(m); return }
        if usb == KeyMap.capsLockUSB { output.toggleCapsLock(); return }
        if let f = KeyMap.functionActions[usb], !output.fnOn { output.perform(f.action); output.clearLatched(); return }
        guard var mac = KeyMap.usbToMac[usb] else { return }
        catchUp()
        var flags = output.flags
        if flags.contains(.maskSecondaryFn), let alt = [51: 117, 123: 115, 124: 119, 125: 121, 126: 116][mac] { mac = alt }
        let plain = flags.intersection([.maskCommand, .maskControl]).isEmpty
        let t = KeyboardLayout.shared.translate(mac: mac, flags: flags, capsLock: output.capsLock, deadState: view.deadState)
        if plain, flags.isEmpty, settings[.autoCapitalize], t.text.first?.isLetter == true, context.startsSentence, context.prefix.isEmpty, !context.text.isEmpty || !tracker.buffer.isEmpty {
            flags.formUnion(Modifier.shift.flags)
        }
        if autoSpaceAdded {
            autoSpaceAdded = false
            let afterSpace = context.text.last.map { $0 == " " || $0 == "\u{a0}" } == true       // web pages may turn it into a no-break space
            // The space is there already, so one pressed out of habit is not typed again.
            if flags.isEmpty, t.text == " ", afterSpace { return }
            if plain, t.text.count == 1, ".,!?;:)".contains(t.text), afterSpace {
                output.deleteBackward(1); tracker.keyDown(code: 51, characters: "", flags: [])
            }
        }
        output.tapKey(mac: mac, flags: flags, autorepeat: repeating)
        view.deadState = plain && !KeyMap.symbols.keys.contains(usb) ? t.dead : 0
        output.clearLatched()
    }

    /// Types what was copied on this Mac, for a remote PC that does not share the clipboard. A second click stops it.
    private func typeClipboard() {
        let r = RemoteDictation.shared
        if r.isTypingClipboard { return r.stopClipboard() }
        guard let c = r.clipboard(), !c.text.isEmpty else { NSSound.beep(); return }
        accepted = nil; autoSpaceAdded = false; acceptedWord = nil; offersNextWord = false
        // A password is not kept as context for suggestions.
        if c.secret { tracker.reset() } else { tracker.takeBack(0, String(c.text.suffix(2000))) }
        r.typeClipboard(c.text)
    }
    /// A dictation that is about to be typed. It is kept apart from the text before it, and counts as context for suggestions.
    func dictated(_ text: String) -> String {
        let glued = tracker.buffer.last.map { !$0.isWhitespace } == true && text.first.map { $0.isLetter || $0.isNumber } == true
        let t = (glued ? " " : "") + text
        accepted = nil; autoSpaceAdded = false; acceptedWord = nil; offersNextWord = false
        tracker.takeBack(0, t)
        return t
    }
    private func accept(_ word: String) {
        catchUp()
        var lead = ""
        learning = []
        if offersNextWord {
            lead = " "
            // The previous suggestion is complete, so this one starts a new word.
            output.insert(" "); tracker.replaceTyped(in: context, deleting: 0, inserting: " ")
            context = TypingContext(tracker.buffer); offersNextWord = false
        }
        let prefix = context.prefix
        let typed = prefix.replacingOccurrences(of: "’", with: "'")
        let extends = word.hasPrefix(typed)
        let deleting = extends ? 0 : prefix.count
        var text = extends ? String(word.dropFirst(typed.count)) : word
        if settings[.autoSpace] { text += " " }
        output.deleteBackward(deleting)
        output.insert(text)
        output.clearLatched()
        view.deadState = 0
        tracker.replaceTyped(in: context, deleting: deleting, inserting: text)
        context = TypingContext(tracker.buffer)
        autoSpaceAdded = settings[.autoSpace]
        acceptedWord = settings[.autoSpace] ? nil : context.prefix
        accepted = Accepted(inserted: lead + text, removed: String(prefix.suffix(deleting)), learned: learning)
        showAtOnce = true
        scheduleRefresh(delay: 0.12)       // give the app time to show the new text
    }
    /// Takes back the last suggestion and what was learned from it. Only possible until something else is typed.
    private func undo() {
        guard let a = accepted, tracker.endsWith(a.inserted) else { accepted = nil; return }
        accepted = nil
        output.deleteBackward(a.inserted.count); output.insert(a.removed)
        for (w, h) in a.learned { model.unlearn(w, after: h); engine.unlearn(w, after: h) }
        autoSpaceAdded = false; acceptedWord = nil; offersNextWord = false; view.deadState = 0
        showAtOnce = true
        tracker.takeBack(a.inserted.count, a.removed)
        context = TypingContext(tracker.buffer)
        scheduleRefresh(delay: 0.12)
    }

    private func learn(_ word: String, _ history: [String]) {
        guard settings[.learn] else { return }
        learning.append((word, history))
        model.learn(word, after: history); engine.learn(word, after: history)
        saveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.model.saveInBackground() }
        saveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: item)
    }
    func forgetLearned() { saveItem?.cancel(); model.forget(); model.save(); engine.reload(); scheduleRefresh() }
    func saveNow() { engine.stop(); saveItem?.cancel(); if settings[.learn] { model.save() } }

    /// Learns vocabulary from text the user picks, for example old mails or documents.
    func learnFromFile() {
        NSApp.activate(ignoringOtherApps: true)
        let p = NSOpenPanel(); p.allowedContentTypes = [.text, .rtf]; p.allowsMultipleSelection = true
        p.message = "Choose text files you have written. Words and word order are learned on this Mac only."
        guard p.runModal() == .OK else { return }
        for u in p.urls {
            guard let s = try? NSAttributedString(url: u, options: [:], documentAttributes: nil).string else { continue }
            for line in s.split(whereSeparator: { ".!?\n\r".contains($0) }) {
                var history: [String] = []
                for w in line.split(whereSeparator: { !TypingContext.isWordCharacter($0) }) {
                    model.learn(String(w), after: history); history = Array((history + [w.lowercased()]).suffix(2))
                }
            }
        }
        model.save(); engine.reload(); scheduleRefresh()
    }

    // MARK: Suggestions
    private var wantsSuggestions: Bool { trusted && settings[.showSuggestions] && window.isVisible }
    private func textChanged() {
        if let a = accepted, !tracker.endsWith(a.inserted) { accepted = nil }
        if tracker.buffer.isEmpty { autoSpaceAdded = false }      // the cursor moved
        // What was typed here is known already, so the suggestions start at once; the text field is only checked afterwards.
        if wantsSuggestions, let text = tracker.known { ask(text); scheduleRefresh(delay: 0.12, again: false) } else { scheduleRefresh(again: false) }
    }
    /// `again`: ask even if the text is the same, because something else has changed.
    func scheduleRefresh(delay: Double = 0.04, again: Bool = true) {
        if again { asked = nil }
        fetchID += 1                    // an answer from the text field that is on its way is out of date
        refreshItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.refresh() }
        refreshItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
    private func refresh() {
        guard wantsSuggestions else { return }
        let id = fetchID
        tracker.fetch { [weak self] text in
            guard let self, id == self.fetchID else { return }
            guard let text else { self.context = TypingContext(""); self.asked = nil; self.askID += 1; self.view.suggestions = []; return }     // password field
            self.ask(text)
        }
    }
    private func ask(_ text: String) {
        let c = TypingContext(text)
        context = c
        offersNextWord = !c.prefix.isEmpty && c.prefix == acceptedWord
        if !offersNextWord { acceptedWord = nil }
        var q = offersNextWord ? TypingContext(c.full + " ") : c
        q.window = tracker.window
        guard q != asked else { return }
        asked = q; askID += 1
        let id = askID
        engine.suggest(q, limit: settings[.twoLines] ? 24 : 12) { [weak self] in
            guard let self, id == self.askID else { return }
            self.view.offer($0, typed: self.context.prefix, atOnce: self.showAtOnce); self.showAtOnce = false
        }
    }
    /// Letters typed a moment ago may not have reached `context` yet.
    private func catchUp() {
        let now = TypingContext(tracker.buffer)
        if !tracker.buffer.isEmpty, now.prefix != context.prefix { context = now; offersNextWord = false; acceptedWord = nil }
    }

    /// Which letters sit next to each other on this panel, to recognize a click that landed one key off.
    static func neighbors(_ panel: Panel) -> [String: String] {
        let letters: [(String, NSRect)] = panel.keys.compactMap { k in
            guard case .key(let usb) = k.action, KeyMap.symbols[usb] == nil, let mac = KeyMap.usbToMac[usb] else { return nil }
            let t = KeyboardLayout.shared.translate(mac: mac, flags: []).text
            return t.count == 1 && t.first!.isLetter ? (t.lowercased(), k.rect) : nil
        }
        return Dictionary(letters.map { a in (a.0, letters.filter { $0.0 != a.0 && $0.1.insetBy(dx: -4, dy: -4).intersects(a.1) }.map(\.0).joined()) }, uniquingKeysWith: { a, _ in a })
    }

    // MARK: Settings
    func applySettings() {
        engine.setNeighbors(settings[.nearMisses] ? Self.neighbors(view.panel) : [:])
        window.alphaValue = settings.opacity; faded = false; lastActivity = Date()
        engine.configure(languages: settings.languages, emoji: settings[.emoji], phrases: settings[.phrases], windowLanguage: settings[.windowLanguage])
        view.rebuild()
        resize()
    }
    private func resize() {
        let size = view.windowSize(zoom: settings.zoom), f = window.frame
        guard f.size != size else { return }
        // The top edge stays where it is, unless the keyboard would grow out of the screen.
        var y = f.maxY - size.height
        if let s = window.screen?.frame, f.minY >= s.minY { y = max(s.minY, y) }
        window.setFrame(NSRect(x: f.minX, y: y, width: size.width, height: size.height), display: true)
    }
    @objc private func settingsChanged(_ n: Notification) {
        if let k = n.object as? String, ["panelID", "editingKeys", "largeArrows", "editingRow", "keyShape"].contains(k) { view.panel = Self.currentPanel(); KeyboardLayout.shared.hardwareID = view.panel.hardwareID }
        applySettings(); scheduleRefresh()
    }
    func reloadPanel() { view.panel = Self.currentPanel(); applySettings() }
    @objc private func layoutChanged() { KeyboardLayout.shared.refresh(); engine.setNeighbors(settings[.nearMisses] ? Self.neighbors(view.panel) : [:]); view.deadState = 0; view.needsDisplay = true }
    /// Keeps the whole keyboard reachable: on a screen, and not past its edges.
    @objc private func screensChanged() {
        let f = window.frame
        func overlap(_ s: NSScreen) -> CGFloat { let i = s.frame.intersection(f); return i.width * i.height }
        guard let s = NSScreen.screens.max(by: { overlap($0) < overlap($1) }) else { return }
        guard overlap(s) > 0 else {
            let v = s.visibleFrame
            return window.setFrameOrigin(NSPoint(x: v.midX - f.width / 2, y: v.minY + 40))
        }
        let o = NSPoint(x: max(s.frame.minX, min(f.minX, s.frame.maxX - f.width)), y: max(s.frame.minY, min(f.minY, s.frame.maxY - f.height)))
        if o != f.origin { window.setFrameOrigin(o) }
    }
    func windowDidMove(_ n: Notification) { settings.frameOrigin = window.frame.origin }
    func windowWillResize(_ sender: NSWindow, to size: NSSize) -> NSSize {
        let f = sender.frame
        var z = size.width / (view.contentSize.width + 20)
        if abs(size.width - f.width) < abs(size.height - f.height) {
            let h = view.contentSize.height + KeyboardView.padding
            z = (size.height - KeyboardView.titleHeight) / h
            if view.compact { z = size.height / (h + view.titleBar(1)) } else if z > 1 { z = size.height / (h + KeyboardView.titleHeight) }
        }
        return view.windowSize(zoom: min(4, max(0.36, z)))
    }
    func windowDidResize(_ n: Notification) {
        let z = window.frame.width / (view.contentSize.width + 20)
        if window.inLiveResize, abs(z - settings.zoom) > 0.0001 { settings.zoom = z }
    }

    func askForAccess() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    private(set) lazy var welcome = WelcomeWindow(controller: self)
    private(set) lazy var languageWindow = LanguageWindow()
    private(set) lazy var rowEditor = RowEditor()
    func openSettings() { settingsWindow.show() }

    // MARK: Menus
    func optionsPressed(from r: NSRect) { open(optionsMenu(), from: r) }
    func panelListPressed(from r: NSRect) { open(panelsMenu(), from: r) }

    private func open(_ m: NSMenu, from r: NSRect) {
        let button = window.convertToScreen(view.convert(r, to: nil))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: button.midX, y: button.midY)) }) ?? window.screen else { return }
        // How far down the menu reaches, counting each submenu opening beside its item.
        var reach = m.size.height
        let row = m.size.height / CGFloat(max(1, m.numberOfItems))
        for (i, item) in m.items.enumerated() { if let sub = item.submenu { reach = max(reach, CGFloat(i) * row + sub.size.height) } }
        openMenu = m; defer { openMenu = nil }
        m.popUp(positioning: nil, at: Self.menuOrigin(size: m.size, reach: reach, button: button, visible: screen.visibleFrame), in: nil)
    }
    /// Top left corner for a menu so that it and its submenus stay clear of the Dock and the menu bar.
    static func menuOrigin(size: NSSize, reach: CGFloat, button: NSRect, visible v: NSRect) -> NSPoint {
        let gap: CGFloat = 4
        var x = button.minX, top = button.minY - gap
        if top - reach < v.minY + gap {
            top = min(v.maxY - gap, v.minY + gap + reach)
            // It no longer fits below the button, so it opens beside it instead of on top of it.
            if top > button.minY { x = button.maxX + gap + size.width <= v.maxX ? button.maxX + gap : button.minX - gap - size.width }
        }
        return NSPoint(x: max(v.minX + gap, min(x, v.maxX - size.width - gap)), y: top)
    }

    private func panelsMenu() -> NSMenu {
        let m = NSMenu()
        for p in [PanelStore.standard] + PanelStore.load() { m.add(p.name, on: p.id == view.panel.id) { [weak self] in self?.settings.panelID = p.id } }
        m.addItem(.separator())
        m.add("Reload Panels") { [weak self] in self?.reloadPanel() }
        return m
    }
    func optionsMenu() -> NSMenu {
        let s = settings, m = NSMenu()
        m.add("Close") { [weak self] in self?.hide() }
        m.add("Minimize") { [weak self] in self?.minimizePressed() }
        m.sub("Custom Panels", panelsMenu())
        m.addItem(.separator())
        func percentages(_ title: String, _ values: [Int], _ current: CGFloat, _ set: @escaping (CGFloat) -> Void) {
            let sub = NSMenu()
            for v in values { sub.add("\(v)%", on: Int((current * 100).rounded()) == v) { set(CGFloat(v) / 100) } }
            m.sub(title, sub)
        }
        percentages("Zoom", [50, 60, 70, 80, 90, 100, 125, 150, 175, 200, 250], s.zoom) { s.zoom = $0 }
        percentages("Key Text Size", [70, 80, 90, 100, 110, 120, 130, 140, 150, 175, 200], s.keyTextScale) { s.keyTextScale = $0 }
        percentages("Suggestion Text Size", [100, 125, 150, 175, 200, 225, 250, 300], s.suggestionTextScale) { s.suggestionTextScale = $0 }
        m.addItem(.separator())
        let look = NSMenu()
        look.add("Light on Dark", on: s[.darkTheme]) { s[.darkTheme] = true }
        look.add("Dark on Light", on: !s[.darkTheme]) { s[.darkTheme] = false }
        m.sub("Appearance", look)
        percentages("Opacity", [30, 40, 50, 60, 70, 80, 90, 100], s.opacity) { s.opacity = $0 }
        func toggle(_ menu: NSMenu, _ title: String, _ f: Settings.Flag) { menu.add(title, on: s[f]) { s[f].toggle() } }
        toggle(m, "Fade after \(Int(s.fadeDelay)) s of inactivity", .fadeEnabled)
        toggle(m, "Show When Mouse Is in Top Left Corner", .cornerReveal)
        let mac = NSMenu(); toggle(mac, "End Trackpad Drags at Once", .dragRelease); toggle(mac, "Move Files in Finder with ⌘X and ⌘V", .cutAndMove); toggle(mac, "Type FluidVoice Dictations into Windows App", .remoteDictation); toggle(mac, "Clipboard Key in Windows App", .clipboardKey)
        m.sub("Mac Extras", mac)
        m.addItem(.separator())
        let bars = NSMenu(); toggle(bars, "Typing Suggestions", .showSuggestions); toggle(bars, "Two Lines of Suggestions", .twoLines); toggle(bars, "Editing Keys", .editingKeys); toggle(bars, "Large Arrow Keys", .largeArrows); toggle(bars, "Function Keys", .showFunctionKeys); toggle(bars, "Merge Title Bar with Suggestions", .compactTitle)
        m.sub("Toolbars", bars)
        let shape = NSMenu()
        for (t, v) in [("Same as This Mac", ""), ("European (Tall Return Key)", "iso"), ("American (Flat Return Key)", "ansi")] { shape.add(t, on: s.keyShape == v) { s.keyShape = v } }
        m.sub("Keyboard Shape", shape)
        let typing = NSMenu()
        toggle(typing, "Capitalize First Letter", .autoCapitalize); toggle(typing, "Insert / Remove Spaces", .autoSpace)
        typing.addItem(.separator())
        // The chosen languages and those of this Mac; all the others are in the window.
        let mine = Language.matching(Locale.preferredLanguages, in: Language.available)
        for code in s.languages + mine.filter({ !s.languages.contains($0) }) { typing.add("Suggest \(Language(code).name)", on: s.languages.contains(code)) { s.toggleLanguage(code) } }
        typing.add("More Languages…") { [weak self] in self?.languageWindow.show() }
        toggle(typing, "Keep to the Language of Each Window", .windowLanguage); toggle(typing, "Correct Clicks on Neighboring Keys", .nearMisses); toggle(typing, "Suggest Emoji", .emoji); toggle(typing, "Suggest Phrases When Very Certain", .phrases)
        m.sub("Typing", typing)
        let learned = NSMenu()
        toggle(learned, "Learn from My Typing", .learn)
        learned.add("Learn from Text Files…") { [weak self] in self?.learnFromFile() }
        let never = NSMenu()
        for w in view.suggestions { never.add(w) { [weak self] in self?.model.blocked.insert(w.lowercased()); self?.model.saveInBackground(); self?.engine.block(w.lowercased()); self?.scheduleRefresh() } }
        if !view.suggestions.isEmpty { learned.sub("Never Suggest", never) }
        learned.addItem(.separator())
        learned.add("Forget Everything Learned…") { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert(); a.messageText = "Forget all learned words?"; a.informativeText = "This cannot be undone."
            a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Forget")
            if a.runModal() == .alertSecondButtonReturn { self?.forgetLearned() }
        }
        m.sub("Learned Words", learned)
        m.addItem(.separator())
        m.add("Edit Keys…") { [weak self] in self?.rowEditor.show() }
        m.add("Settings…") { [weak self] in self?.openSettings() }
        m.add("Getting Started…") { [weak self] in self?.welcome.show() }
        let login = SMAppService.mainApp
        m.add("Open at Login", on: login.status == .enabled) {
            do { login.status == .enabled ? try login.unregister() : try login.register() } catch { NSAlert(error: error).runModal() }
        }
        m.add("Quit") { NSApp.terminate(nil) }
        return m
    }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) { self.run = run; super.init(title: title, action: #selector(fire), keyEquivalent: ""); target = self }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
extension NSMenu {
    func add(_ title: String, on: Bool = false, _ run: @escaping () -> Void) { let i = ActionItem(title, run); i.state = on ? .on : .off; addItem(i) }
    func sub(_ title: String, _ m: NSMenu) { let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = m; addItem(i) }
}

/// The small bar shown while minimized; click to restore, drag to move.
final class MiniView: NSView {
    private let restore: () -> Void
    init(_ r: @escaping () -> Void) { restore = r; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ r: NSRect) {
        let t = Settings.shared[.darkTheme] ? Theme.dark : Theme.light
        t.border.setFill(); NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        t.panel.setFill(); NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7).fill()
        let s = NSAttributedString(string: "⌨︎ Keyboard", attributes: [.font: NSFont.boldSystemFont(ofSize: 14), .foregroundColor: t.text]), z = s.size()
        s.draw(at: NSPoint(x: (bounds.width - z.width) / 2, y: (bounds.height - z.height) / 2))
    }
    override func mouseDown(with e: NSEvent) {
        let start = window?.frame.origin
        window?.performDrag(with: e)
        if let a = start, let b = window?.frame.origin, hypot(a.x - b.x, a.y - b.y) < 4 { restore() }
    }
}
