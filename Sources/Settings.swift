import AppKit

/// All user-adjustable settings. First-run defaults come from the built-in Accessibility Keyboard's own preferences.
final class Settings {
    static let shared = Settings()
    static let changed = Notification.Name("KeyboardSettingsChanged")
    private let d: UserDefaults
    private let system = UserDefaults(suiteName: "com.apple.universalaccess")

    init(defaults: UserDefaults = .standard) {
        d = defaults
        // Size and opacity that the built-in keyboard remembers for this panel.
        let apple = UserDefaults(suiteName: "com.apple.AssistiveControl.virtualKeyboard")
        let saved = d.string(forKey: "panelID") ?? "", panel = saved.isEmpty ? PanelStore.load().first?.id ?? "" : saved
        let zoom = apple?.object(forKey: "PanelViewingZoomScale.\(panel)") as? Double ?? 416.0 / 598.0
        let alpha = apple?.object(forKey: "PanelviewingAlpha.\(panel)") as? Double ?? 1
        d.register(defaults: [
            "zoom": min(4, max(0.36, zoom)), "keyTextScale": 1.0, "suggestionTextScale": 2.2,
            "opacity": min(1, max(0.3, (alpha * 1000).rounded() / 1000)), "fadeEnabled": system?.object(forKey: "dwellHideUIEnabled") as? Bool ?? false,
            "fadeDelay": system?.object(forKey: "dwellHideUITimeout") as? Double ?? 15.0, "fadeOpacity": 0.3,
            "darkTheme": (system?.string(forKey: "virtualKeyboardTheme") ?? "DisplayThemeLightOnDark") == "DisplayThemeLightOnDark",
            "showSuggestions": true, "showFunctionKeys": false,
            "autoSpace": true,       // not taken from Apple's keyboard: without it a space is needed between two suggestions
            "autoCapitalize": false, "learn": true, "emoji": false,
            "rightClick": false,       // not taken from Apple's keyboard: a right-click opens the menu
            "languages": Language.matching(Locale.preferredLanguages, in: Language.available), "panelID": "", "cornerReveal": true, "hoverOpen": true, "autoHide": false, "scrollHide": false, "shrinkDelay": 3.0, "titleMark": true, "phrases": true, "twoLines": true, "compactTitle": true, "windowLanguage": true, "nearMisses": true, "welcomed": false, "dragRelease": false, "editingKeys": true, "largeArrows": false, "menuBarIcon": false, "remoteDictation": false, "clipboardKey": true, "cutAndMove": false,
        ])
    }
    // Read hundreds of times per redraw, and preferences are slow, so values are kept in memory.
    private var numbers: [String: Double] = [:], flags: [Flag: Bool] = [:]
    private func set(_ v: Any, _ k: String) { d.set(v, forKey: k); numbers = [:]; flags = [:]; NotificationCenter.default.post(name: Self.changed, object: k) }
    private func num(_ k: String) -> CGFloat {
        if let v = numbers[k] { return CGFloat(v) }
        let v = d.double(forKey: k); numbers[k] = v; return CGFloat(v)
    }

    func reread() { numbers = [:]; flags = [:] }

    var zoom: CGFloat { get { num("zoom") } set { set(Double(min(4, max(0.36, newValue))), "zoom") } }
    var keyTextScale: CGFloat { get { num("keyTextScale") } set { set(Double(min(2, max(0.5, newValue))), "keyTextScale") } }
    var suggestionTextScale: CGFloat { get { num("suggestionTextScale") } set { set(Double(min(3, max(0.75, newValue))), "suggestionTextScale") } }
    var opacity: CGFloat { get { num("opacity") } set { set(Double(min(1, max(0.3, newValue))), "opacity") } }
    var fadeOpacity: CGFloat { get { num("fadeOpacity") } set { set(Double(newValue), "fadeOpacity") } }
    var fadeDelay: Double { get { d.double(forKey: "fadeDelay") } set { set(newValue, "fadeDelay") } }
    /// The trackpad gesture that brings the keyboard up.
    var showGesture: TrackpadGesture { get { TrackpadGesture(rawValue: d.string(forKey: "showGesture") ?? "") ?? .none } set { set(newValue.rawValue, "showGesture") } }
    /// The key combinations that bring the keyboard back, from the start Control-Option-K.
    var hotKeys: [HotKey.Combo] {
        get { (d.array(forKey: "hotKeys") as? [[Int]]).map { $0.filter { $0.count == 2 }.map { HotKey.Combo(key: $0[0], modifiers: $0[1]) } } ?? [.start] }
        set { set(newValue.map { [$0.key, $0.modifiers] }, "hotKeys") }
    }
    /// Seconds before the keyboard hides after the mouse has left.
    var shrinkDelay: Double { get { min(60, max(1, d.double(forKey: "shrinkDelay"))) } set { set(newValue, "shrinkDelay") } }
    var panelID: String { get { d.string(forKey: "panelID") ?? "" } set { set(newValue, "panelID") } }
    var languages: [String] {
        get { let l = (d.stringArray(forKey: "languages") ?? []).filter(Language.available.contains); return l.isEmpty ? ["en"] : l }
        set { set(newValue, "languages") }
    }
    /// The last one cannot be turned off.
    func toggleLanguage(_ code: String) {
        var l = languages
        if let i = l.firstIndex(of: code) { if l.count > 1 { l.remove(at: i) } } else { l.append(code) }
        languages = l
    }
    /// The row of editing keys. What cannot be read is left out.
    var editingRow: [RowKey] {
        get { d.array(forKey: "editingRow").map { Array($0.compactMap(RowKey.init(stored:)).prefix(RowKey.most)) } ?? RowKey.standard }
        set { set(newValue.map(\.stored), "editingRow") }
    }
    /// "iso", "ansi", or "" for the shape of the Mac's own keyboard.
    var keyShape: String { get { d.string(forKey: "keyShape") ?? "" } set { set(newValue, "keyShape") } }
    var frameOrigin: NSPoint? {
        get { d.string(forKey: "origin").map(NSPointFromString) }
        set { if let v = newValue { d.set(NSStringFromPoint(v), forKey: "origin") } }
    }
    subscript(_ flag: Flag) -> Bool { get { if let v = flags[flag] { return v }; let v = d.bool(forKey: flag.rawValue); flags[flag] = v; return v } set { set(newValue, flag.rawValue) } }
    enum Flag: String { case fadeEnabled, darkTheme, showSuggestions, showFunctionKeys, autoSpace, autoCapitalize, learn, emoji, rightClick, cornerReveal, hoverOpen, autoHide, scrollHide, titleMark, phrases, twoLines, windowLanguage, nearMisses, compactTitle, dragRelease, cutAndMove, editingKeys, largeArrows, menuBarIcon, remoteDictation, clipboardKey, welcomed }
}
