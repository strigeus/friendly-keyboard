import AppKit
import SQLite3

/// Text for a remote desktop window. Such an app passes on key presses, and loses text that is sent to it in one piece,
/// so every character is typed with the key that makes it.
enum RemoteText {
    static let apps: Set<String> = ["com.microsoft.rdc.macos", "com.microsoft.rdc.mac"]        // Windows App and its older name
    /// Replaced in tests.
    static var isFront: () -> Bool = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier.map(apps.contains) == true }

    struct Stroke: Equatable { var key: Int; var flags: CGEventFlags; var text: String? }       // text: only for characters that no key makes
    private static var map: [String: Stroke] = [:], mapID = ""
    /// Only on the main thread, like the keyboard layout itself.
    static func strokes(_ text: String) -> [Stroke] {
        let layout = KeyboardLayout.shared
        let id = "\(layout.hardwareID)" + [0, 1, 6, 10, 12, 27, 30, 33, 39, 41, 50].map { layout.translate(mac: $0, flags: []).text }.joined(separator: "|")
        if id != mapID {
            mapID = id; map = [:]
            for flags in [[], .maskShift, .maskAlternate, [.maskShift, .maskAlternate]] as [CGEventFlags] {
                for key in 0...50 where ![36, 48].contains(key) {
                    let t = layout.translate(mac: key, flags: flags)
                    if t.dead == 0, t.text.count == 1, map[t.text] == nil { map[t.text] = Stroke(key: key, flags: flags) }
                }
            }
        }
        var out: [Stroke] = []
        for c in plain(text) {
            // A line break must not send a message, so it is typed with Shift.
            if c == "\n" { out.append(Stroke(key: 36, flags: .maskShift)) } else { out.append(map[String(c)] ?? Stroke(key: 0, flags: [], text: String(c))) }
        }
        return out
    }
    /// Curly quotes, long dashes and special spaces have no key of their own.
    static func plain(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").precomposedStringWithCanonicalMapping
        for (a, b) in ["’": "'", "‘": "'", "“": "\"", "”": "\"", "–": "-", "—": "-", "…": "...", "\u{a0}": " ", "\u{202f}": " ", "\t": " "] { t = t.replacingOccurrences(of: a, with: b) }
        return t
    }
    private static let source = CGEventSource(stateID: .privateState)
    static func events(_ s: Stroke) -> [CGEvent] {
        var out: [CGEvent] = []
        func add(_ key: Int, _ down: Bool, _ flags: CGEventFlags, modifier: Bool = false) {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down) else { return }
            if modifier { e.type = .flagsChanged }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: Output.marker)
            if let t = s.text { let u = Array(t.utf16); e.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }
            out.append(e)
        }
        let held = [Modifier.shift, .option].filter { s.flags.contains($0.mask) }
        var flags: CGEventFlags = []
        for m in held { flags.formUnion(m.flags); add(m.macKeyCode, true, flags, modifier: true) }
        add(s.key, true, flags); add(s.key, false, flags)
        for m in held.reversed() { flags.subtract(m.flags); add(m.macKeyCode, false, flags, modifier: true) }
        return out
    }
}

/// FluidVoice cannot insert text into a remote desktop window, but it saves every dictation together with the name of the app it was meant for.
/// While such a window is in front, new dictations are read from there and typed. Nothing is written to that file or kept.
final class RemoteDictation {
    static let shared = RemoteDictation()
    var file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/FluidVoice/TranscriptionHistory.sqlite3").path
    var enabled = false { didSet { if enabled != oldValue { update() } } }
    /// Called on the main thread with a new dictation; returns the text to type.
    var prepare: (String) -> String = { $0 }
    // Replaced in tests.
    var post: (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }
    var pause: UInt32 = 5000
    var modifiersHeld: () -> Bool = { !CGEventSource.flagsState(.hidSystemState).intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]).isEmpty }
    var inTextField: () -> Bool = RemoteDictation.localTextField

    private let queue = DispatchQueue(label: "remote dictation", qos: .userInitiated), typing = DispatchQueue(label: "remote typing", qos: .userInteractive)
    private var timer: DispatchSourceTimer?, db: OpaquePointer?, last: Int64 = -1, seen: Set<String> = []
    private let lock = NSLock(); private var front = false
    private var isFront: Bool { lock.lock(); defer { lock.unlock() }; return front }
    private var observer: Any?

    func start() {
        guard observer == nil else { return }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.update() }
        update()
    }
    /// Reads only while a remote desktop window is in front.
    func update() {
        let isRemote = RemoteText.isFront(), f = enabled && isRemote
        lock.lock(); front = isRemote; lock.unlock()
        onFront(isRemote)
        queue.async { [self] in
            if f, timer == nil {
                last = -1
                let t = DispatchSource.makeTimerSource(queue: queue); t.schedule(deadline: .now(), repeating: 0.1, leeway: .milliseconds(20))
                t.setEventHandler { [weak self] in self?.check() }
                timer = t; t.resume()
            } else if !f, let t = timer { t.cancel(); timer = nil; close() }
        }
    }
    private func close() { if let db { sqlite3_close_v2(db) }; db = nil }
    private func rows(_ sql: String, _ each: (OpaquePointer) -> Void) -> Bool {
        if db == nil, sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) != SQLITE_OK { close(); return false }
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { close(); return false }
        defer { sqlite3_finalize(s) }
        while true { switch sqlite3_step(s) { case SQLITE_ROW: each(s); case SQLITE_DONE: return true; default: return false } }
    }
    private func check() {
        var newest: Int64 = 0
        guard rows("select max(rowid) from history", { newest = sqlite3_column_int64($0, 0) }) else { return }
        if last < 0 || newest < last { last = newest; return }          // what was there before is not typed
        guard newest > last else { return }
        var found: [Data] = []
        guard rows("select payload from history where rowid > \(last) order by rowid", { s in
            if let p = sqlite3_column_blob(s, 0) { found.append(Data(bytes: p, count: Int(sqlite3_column_bytes(s, 0)))) }
        }) else { return }
        last = newest
        for d in found { if let t = accept(d) { type(t) } }
    }
    /// Only something said just now, once, and meant for the remote desktop app.
    func accept(_ d: Data, now: Date = Date()) -> String? {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let id = j["id"] as? String, !seen.contains(id),
              let at = j["timestamp"] as? Double, abs(now.timeIntervalSinceReferenceDate - at) < 15,
              ["Windows App", "Microsoft Remote Desktop"].contains(j["appName"] as? String ?? "") else { return nil }
        let text = [j["processedText"], j["rawText"]].compactMap { $0 as? String }.first { !$0.isEmpty }
        guard let text else { return nil }
        seen.insert(id)
        return text
    }
    private func type(_ text: String) {
        typing.async { [self] in
            // Letters pressed together with a held Command or Control would be shortcuts.
            let limit = Date() + 3
            while modifiersHeld() { if Date() > limit { return }; usleep(20_000) }
            guard isFront, !inTextField() else { return }
            guard let strokes = Self.onMain({ RemoteText.strokes(self.prepare(text)) }) else { return }
            for s in strokes {
                guard isFront else { return }           // never into another app
                RemoteText.events(s).forEach(post); usleep(pause)
            }
        }
    }
    // MARK: The clipboard
    var onFront: (Bool) -> Void = { _ in }, onClipboard: (Bool) -> Void = { _ in }
    private(set) var isTypingClipboard = false { didSet { onClipboard(isTypingClipboard) } }      // main thread
    private var startedAt = 0.0, stopped = false                                              // stopped: under the lock
    /// Replaced in tests. `secret`: a password manager has marked it as private.
    var clipboard: () -> (text: String, secret: Bool)? = {
        let p = NSPasteboard.general
        return p.string(forType: .string).map { ($0, p.types?.contains(.init("org.nspasteboard.ConcealedType")) == true) }
    }
    func stopClipboard() {
        // Not by the second half of a shaky double click.
        guard ProcessInfo.processInfo.systemUptime - startedAt > 0.6 else { return }
        lock.lock(); stopped = true; lock.unlock()
    }
    func typeClipboard(_ text: String) {
        startedAt = ProcessInfo.processInfo.systemUptime; isTypingClipboard = true
        lock.lock(); stopped = false; lock.unlock()
        let strokes = RemoteText.strokes(text.replacingOccurrences(of: "\t", with: "    "))
        typing.async { [self] in
            let limit = Date() + 3
            while modifiersHeld(), Date() < limit { usleep(20_000) }
            if !modifiersHeld() {
                for s in strokes {
                    lock.lock(); let go = front && !stopped; lock.unlock()
                    guard go else { break }             // never into another app
                    RemoteText.events(s).forEach(post); usleep(pause)
                }
            }
            _ = Self.onMain { self.isTypingClipboard = false }
        }
    }
    /// Through the run loop, not the main queue: that one stands still while a job on it is waiting for something.
    static func onMain<T>(_ work: @escaping () -> T) -> T? {
        let done = DispatchSemaphore(value: 0); var result: T?
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { result = work(); done.signal() }
        CFRunLoopWakeUp(CFRunLoopGetMain())
        done.wait()
        return result
    }
    /// The app's own fields, such as the name of a PC, take text from FluidVoice as usual.
    static func localTextField() -> Bool {
        let system = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(system, 0.3)
        var f: CFTypeRef?, r: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &f) == .success, let f, CFGetTypeID(f) == AXUIElementGetTypeID(),
              AXUIElementCopyAttributeValue(f as! AXUIElement, kAXRoleAttribute as CFString, &r) == .success, let role = r as? String else { return false }
        return [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
    }
}
