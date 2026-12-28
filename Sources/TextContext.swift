import AppKit
import Carbon.HIToolbox

/// Follows what is being typed, from key events plus the focused text field when the app exposes it.
final class TextTracker {
    private(set) var buffer = ""            // text typed since the cursor last moved
    /// True while `buffer` also holds what stood in the field before, so there is no need to wait for the app to report its text.
    private(set) var complete = false
    private(set) var window = ""            // which window the text is in, for remembering its language
    var known: String? { complete && !buffer.isEmpty && !Self.isSecure ? buffer : nil }
    var onChange: () -> Void = {}
    var onWord: (String, [String]) -> Void = { _, _ in }
    private var monitors: [Any] = []
    private let queue = DispatchQueue(label: "text-context", qos: .userInteractive)

    static var isSecure: Bool { IsSecureEventInputEnabled() }

    private var watchesApps = false
    /// Safe to call again: key monitors only start working once Accessibility access is granted.
    func start() {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Output.marker { return }
            self?.keyDown(code: Int(e.keyCode), characters: e.characters ?? "", flags: e.modifierFlags)
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { [weak self] e in
            self?.mouse(down: e.type == .leftMouseDown, own: e.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()))
        }) { monitors.append(m) }
        guard !watchesApps else { return }
        watchesApps = true
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.processIdentifier != getpid() { self?.reset() }
        }
    }

    private var mouseIsDown = false
    /// A click in another app may move the cursor. The release that this app sends when the fingers leave the trackpad counts only if it ends such a click.
    func mouse(down: Bool, own: Bool) {
        if !down, own, !mouseIsDown { return }
        mouseIsDown = down
        reset()
    }
    func reset() { buffer = ""; complete = false; onChange() }

    func keyDown(code: Int, characters: String, flags: NSEvent.ModifierFlags) {
        if Self.isSecure { buffer = ""; complete = false; return onChange() }
        defer { if buffer.isEmpty || code == 48 { complete = false }; onChange() }      // Tab may lead to another field
        switch code {
        case 51:
            if flags.contains(.command) { buffer = "" }
            else if flags.contains(.option) {
                while let c = buffer.last, !TypingContext.isWordCharacter(c) { buffer.removeLast() }
                while let c = buffer.last, TypingContext.isWordCharacter(c) { buffer.removeLast() }
            } else if !buffer.isEmpty { buffer.removeLast() }
        case 36, 76, 48: typed(code == 48 ? "\t" : "\n")
        case 53, 115, 116, 117, 119, 121, 123...126: buffer = ""
        default:
            if flags.contains(.command) || flags.contains(.control) { buffer = "" }
            else if !characters.isEmpty, !characters.unicodeScalars.contains(where: { $0.value < 32 || (0xF700...0xF8FF).contains($0.value) }) { typed(characters) }
        }
    }

    /// Adds text to the buffer and reports each word as it is finished.
    func typed(_ s: String) {
        for ch in s {
            if !TypingContext.isWordCharacter(ch) {
                let c = TypingContext(buffer)
                if !c.prefix.isEmpty { onWord(c.prefix, c.sentence) }
            }
            buffer.append(ch)
        }
        if buffer.count > 3000 { buffer = String(buffer.suffix(2000)) }
    }
    func endsWith(_ s: String) -> Bool {
        func plain(_ t: Substring) -> String { t.replacingOccurrences(of: "\u{a0}", with: " ") }
        return !s.isEmpty && plain(buffer.suffix(s.count)) == plain(s[...])
    }
    /// Undoes an insertion without counting its words as typed.
    func takeBack(_ n: Int, _ s: String) { buffer.removeLast(min(n, buffer.count)); buffer += s; if buffer.isEmpty { complete = false }; onChange() }
    func replaceTyped(in context: TypingContext, deleting n: Int, inserting s: String) {
        if TypingContext(buffer).prefix != context.prefix { buffer = context.full }
        buffer.removeLast(min(n, buffer.count)); typed(s); onChange()
    }

    /// Text before the cursor. Prefers the text field, but trusts our own record when the app reports something that does not match.
    func fetch(_ done: @escaping (String?) -> Void) {
        if Self.isSecure { return done(nil) }
        let own = buffer
        queue.async {
            var window = ""
            let result = Self.readFocusedField(&window)
            DispatchQueue.main.async {
                self.window = window
                switch result {
                case .secure: done(nil)
                case .text(let t) where own.isEmpty || TypingContext(t).prefix == TypingContext(own).prefix:
                    // Remember text that was already there: a word finished later is learned whole, and the next letters need no waiting.
                    self.noteField(t, typed: own)
                    done(t)
                default: done(own)
                }
            }
        }
    }

    /// The title without counters and marks such as "(3)" or "•", which change while it is the same conversation.
    static func windowName(_ title: String) -> String { String(title.filter { $0.isLetter || $0 == " " }).trimmingCharacters(in: .whitespaces) }
    func noteField(_ t: String, typed own: String) {
        if own == buffer { buffer = String(t.suffix(2000)); complete = !t.isEmpty }
    }
    enum FieldResult { case secure, text(String), unavailable }
    static func readFocusedField(_ window: inout String) -> FieldResult {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        func get(_ e: AXUIElement, _ a: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
        guard let f = get(system, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return .unavailable }
        let field = f as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.15)
        var pid: pid_t = 0; AXUIElementGetPid(field, &pid); window = "\(pid)"
        if let w = get(field, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() {
            AXUIElementSetMessagingTimeout(w as! AXUIElement, 0.15)
            if let t = get(w as! AXUIElement, kAXTitleAttribute) as? String { window += windowName(t) }
        }
        if get(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .secure }
        guard let r = get(field, kAXSelectedTextRangeAttribute), CFGetTypeID(r) == AXValueGetTypeID() else { return .unavailable }
        var sel = CFRange()
        guard AXValueGetValue(r as! AXValue, .cfRange, &sel), sel.location >= 0 else { return .unavailable }
        if sel.location == 0 { return .text("") }
        let start = max(0, sel.location - 2000)
        var want = CFRange(location: start, length: sel.location - start)
        if let v = AXValueCreate(.cfRange, &want) {
            var out: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(field, kAXStringForRangeParameterizedAttribute as CFString, v, &out) == .success, let s = out as? String { return .text(s) }
        }
        if let s = get(field, kAXValueAttribute) as? NSString, s.length >= sel.location, s.length < 200_000 {
            return .text(s.substring(with: NSRange(location: start, length: sel.location - start)))
        }
        return .unavailable
    }
}
