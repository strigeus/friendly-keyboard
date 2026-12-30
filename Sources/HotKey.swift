import AppKit
import Carbon.HIToolbox

/// Key combinations that bring the keyboard back in every app. macOS handles them, so they need no permission.
final class HotKey {
    struct Combo: Hashable {
        var key: Int, modifiers: Int
        static let start = Combo(key: kVK_ANSI_K, modifiers: controlKey | optionKey)
        private static let signs = [("⌃", controlKey), ("⌥", optionKey), ("⇧", shiftKey), ("⌘", cmdKey)]
        private static let functionKeys: Set<Int> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        /// Without Control, Option or Command it would take an ordinary letter away from all typing.
        var isAllowed: Bool { modifiers & (controlKey | optionKey | cmdKey) != 0 || Self.functionKeys.contains(key) }
        var name: String { Self.signs.filter { modifiers & $0.1 != 0 }.map(\.0).joined() + (RowKey.choices.first { $0.key == key }?.name ?? "key \(key)") }
        init(key: Int, modifiers: Int) { self.key = key; self.modifiers = modifiers }
        init(_ e: NSEvent) {
            let f = e.modifierFlags
            self.init(key: Int(e.keyCode), modifiers: (f.contains(.control) ? controlKey : 0) | (f.contains(.option) ? optionKey : 0) | (f.contains(.shift) ? shiftKey : 0) | (f.contains(.command) ? cmdKey : 0))
        }
    }
    static let shared = HotKey()
    var pressed: () -> Void = {}
    /// Combinations that macOS refused because another app has them.
    private(set) var taken: Set<Combo> = []
    private var refs: [EventHotKeyRef] = [], handler: EventHandlerRef?, current: [Combo] = []

    func set(_ wanted: [Combo]) {
        let wanted = wanted.filter(\.isAllowed)
        guard wanted != current else { return }
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; taken = []; current = wanted
        if handler == nil, !wanted.isEmpty {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, _, _ in DispatchQueue.main.async { HotKey.shared.pressed() }; return noErr }, 1, &spec, nil, &handler)
        }
        for (i, c) in wanted.enumerated() {
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(c.key), UInt32(c.modifiers), EventHotKeyID(signature: 0x464B4244, id: UInt32(i + 1)), GetEventDispatcherTarget(), 0, &ref) == noErr, let ref { refs.append(ref) } else { taken.insert(c) }
        }
    }
}

/// Records a combination in the settings window: the next key pressed there becomes the hotkey.
final class HotKeyRecorder: ObservableObject {
    private let settings: Settings
    init(settings: Settings) { self.settings = settings }
    /// Which one is being recorded; one past the last is a new one.
    @Published private(set) var recording: Int?
    @Published private(set) var problem = ""
    private var monitors: [Any] = [], observer: NSObjectProtocol?
    /// While recording, the hotkeys do nothing, so that one that is already in use can be pressed too.
    static private(set) var isRecording = false

    func start(_ i: Int) {
        stop()
        recording = i; Self.isRecording = true; HotKey.shared.set([])
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in self?.take(HotKey.Combo(e)); return nil }) { monitors.append(m) }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] _ in self?.stop() }
    }
    func take(_ c: HotKey.Combo) {
        guard let i = recording else { return }
        if c.key == kVK_Escape, c.modifiers == 0 { return stop() }
        guard c.isAllowed else { problem = "Use ⌃, ⌥ or ⌘ together with a key"; return }
        var all = settings.hotKeys
        if let same = all.firstIndex(of: c), same != i { problem = "You already have \(c.name)"; return }
        if all.indices.contains(i) { all[i] = c } else { all.append(c) }
        stop(); settings.hotKeys = all
    }
    func remove(_ i: Int) { stop(); var all = settings.hotKeys; guard all.indices.contains(i) else { return }; all.remove(at: i); settings.hotKeys = all }
    func stop() {
        guard recording != nil else { return }
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        recording = nil; problem = ""; Self.isRecording = false
        NotificationCenter.default.post(name: Settings.changed, object: "hotKeys")          // turns them on again
    }
}
