import SwiftUI
import ServiceManagement

/// The settings: pages in a sidebar, with large rows. Every change shows on the keyboard at once.
final class SettingsWindow: NSObject {
    /// Low enough to fit above or below the keyboard.
    static let least = NSSize(width: 640, height: 360)
    private(set) var window: NSWindow?
    private unowned let controller: Controller
    let model: SettingsModel
    init(controller: Controller, settings: Settings = .shared) { self.controller = controller; model = SettingsModel(controller: controller, settings: settings) }

    func show(_ page: SettingsPage? = nil) {
        if window == nil { build() }
        if let page { model.page = page }
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        if let w = window, !w.isVisible || Controller.keyboardFrame()?.intersects(w.frame) == true {
            if !w.isVisible { w.setContentSize(NSSize(width: 840, height: 640)) }
            w.placeBesideKeyboard()
        }
        window?.makeKeyAndOrderFront(nil)
    }
    func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Friendly Keyboard Settings"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true; w.isReleasedWhenClosed = false
        let v = NSHostingView(rootView: SettingsView(model: model)); v.sizingOptions = []
        w.contentView = v; w.contentMinSize = Self.least; w.setContentSize(NSSize(width: 840, height: 640))
        window = w
    }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General", appearance = "Appearance", keys = "Keys", suggestions = "Suggestions", languages = "Languages", learning = "Learning", extras = "Mac Extras", windows = "Windows App"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: "gearshape"; case .appearance: "paintbrush"; case .keys: "keyboard"; case .suggestions: "text.bubble"
        case .languages: "globe"; case .learning: "book"; case .extras: "macwindow"; case .windows: "display"
        }
    }
    var about: String {
        switch self {
        case .general: "Showing, hiding and starting the keyboard"
        case .appearance: "Size, text and colors"
        case .keys: "Which keys are shown, and how they are pressed"
        case .suggestions: "The words offered above the keys"
        case .languages: "Choose the languages you write in. One to three work best."
        case .learning: "How the keyboard gets to know your words"
        case .extras: "Small helpers for the whole Mac"
        case .windows: "Writing on a Windows PC from this Mac"
        }
    }
}

final class SettingsModel: ObservableObject {
    unowned let controller: Controller
    let s: Settings
    @Published var page = SettingsPage.general { didSet { recorder.stop() } }
    let recorder: HotKeyRecorder
    /// Those in use when the page was opened come first, so a row does not jump away when it is clicked.
    private(set) var languages: [Language] = []
    init(controller: Controller, settings: Settings = .shared) {
        self.controller = controller; s = settings; recorder = HotKeyRecorder(settings: settings); refresh()
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in self?.objectWillChange.send() }
        NotificationCenter.default.addObserver(forName: Controller.shownChanged, object: nil, queue: .main) { [weak self] _ in self?.objectWillChange.send() }
        // Access can be granted, and login items changed, in System Settings.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.objectWillChange.send() }
    }
    func refresh() {
        let mine = Language.matching(Locale.preferredLanguages, in: Language.available)
        let first = (s.languages + mine.filter { !s.languages.contains($0) }).map { Language($0) }
        languages = first + Language.offered.filter { !first.contains($0) }
        objectWillChange.send()
    }
    func flag(_ f: Settings.Flag) -> Binding<Bool> { Binding { self.s[f] } set: { self.s[f] = $0 } }
    var login: Binding<Bool> {
        Binding { SMAppService.mainApp.status == .enabled } set: { _ in self.controller.toggleLogin(); self.objectWillChange.send() }
    }
}

// MARK: Building blocks

/// A rounded box of rows, with a small heading above.
private struct Group<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .background(Color(nsColor: .controlBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
        }
    }
}
private struct Row<Control: View>: View {
    let title: String, note: String, first: Bool, enabled: Bool
    @ViewBuilder let control: Control
    init(_ title: String, _ note: String = "", first: Bool = false, enabled: Bool = true, @ViewBuilder control: () -> Control) { self.title = title; self.note = note; self.first = first; self.enabled = enabled; self.control = control() }
    var body: some View {
        VStack(spacing: 0) {
            if !first { Divider() }
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 14, weight: .medium))
                    if !note.isEmpty { Text(note).font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                control
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 48)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .disabled(!enabled)
    }
}
/// Stays colored when another app is in front, so it can always be seen what is on.
private struct SwitchPicture: View {
    let isOn: Bool
    var body: some View {
        Capsule().fill(isOn ? Color.accentColor : Color.primary.opacity(0.16)).frame(width: 46, height: 24)
            .overlay(alignment: isOn ? .trailing : .leading) { Capsule().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5).frame(width: 27, height: 20).padding(2) }
            .animation(.easeOut(duration: 0.12), value: isOn)
    }
}
/// The whole row can be clicked, not only the switch.
private struct SwitchRow: View {
    let title: String, note: String, isOn: Binding<Bool>, first: Bool, enabled: Bool
    init(_ title: String, _ note: String = "", _ isOn: Binding<Bool>, first: Bool = false, enabled: Bool = true) { self.title = title; self.note = note; self.isOn = isOn; self.first = first; self.enabled = enabled }
    var body: some View {
        Button { isOn.wrappedValue.toggle() } label: { Row(title, note, first: first, enabled: enabled) { SwitchPicture(isOn: isOn.wrappedValue) } }
            .buttonStyle(.plain).disabled(!enabled)
            .accessibilityRepresentation { Toggle(isOn: isOn) { Text(title); if !note.isEmpty { Text(note) } }.disabled(!enabled) }
    }
}
private struct SizeRow: View {
    let title: String, note: String, range: ClosedRange<Double>, value: Binding<CGFloat>, first: Bool, enabled: Bool
    init(_ title: String, _ note: String = "", _ range: ClosedRange<Double>, _ value: Binding<CGFloat>, first: Bool = false, enabled: Bool = true) { self.title = title; self.note = note; self.range = range; self.value = value; self.first = first; self.enabled = enabled }
    private func step(_ icon: String, _ by: Double) -> some View {
        Button { value.wrappedValue = CGFloat(min(range.upperBound, max(range.lowerBound, Double(value.wrappedValue) + by))) } label: { Image(systemName: icon).font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .accessibilityLabel(by < 0 ? "Smaller" : "Larger")
    }
    var body: some View {
        Row(title, note, first: first, enabled: enabled) {
            HStack(spacing: 8) {
                step("minus", -0.1)
                Slider(value: Binding { Double(value.wrappedValue) } set: { value.wrappedValue = CGFloat($0) }, in: range).frame(minWidth: 60, maxWidth: 150).accessibilityLabel(title)
                step("plus", 0.1)
                Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.system(size: 13).monospacedDigit()).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            }
        }
    }
}
private struct Segments<Value: Hashable>: View {
    let choices: [(String, Value)], value: Binding<Value>
    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices.indices, id: \.self) { i in
                let on = value.wrappedValue == choices[i].1
                Button { value.wrappedValue = choices[i].1 } label: { Text(choices[i].0).font(.system(size: 13.5)).padding(.horizontal, 13).frame(height: 26).foregroundStyle(on ? Color.white : .primary).contentShape(Rectangle()) }
                    .buttonStyle(.plain).background(on ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous)).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
private struct Choice<Value: Hashable>: View {
    let title: String, choices: [(String, Value)], value: Binding<Value>
    var body: some View {
        Picker(title, selection: value) { ForEach(choices.indices, id: \.self) { Text(choices[$0].0).tag(choices[$0].1) } }.labelsHidden().pickerStyle(.menu).controlSize(.large).fixedSize()
    }
}
/// The hotkeys below each other: click one to record it again, ✕ to remove it, and the last field to add one.
private struct HotKeyRow: View {
    @ObservedObject var recorder: HotKeyRecorder
    let hotKeys: [HotKey.Combo]
    private var note: String {
        if recorder.recording != nil { return recorder.problem.isEmpty ? "Press the keys you want, or esc to cancel" : recorder.problem }
        if let t = hotKeys.first(where: HotKey.shared.taken.contains) { return "\(t.name) is used by another app. Choose another one." }
        return "Works in every app"
    }
    private func field(_ i: Int) -> some View {
        let now = recorder.recording == i, exists = i < hotKeys.count
        return ZStack(alignment: .trailing) {
            Button { now ? recorder.stop() : recorder.start(i) } label: {
                Text(now ? "Press keys…" : exists ? hotKeys[i].name : "Add hotkey").font(.system(size: 14, weight: exists && !now ? .semibold : .regular)).foregroundStyle(exists && !now ? .primary : .secondary)
                    .frame(width: 170, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(now ? "Recording, press keys" : exists ? "Hotkey \(hotKeys[i].name), record again" : "Add hotkey")
            if exists, !now {
                Button { recorder.remove(i) } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 34, height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Remove \(hotKeys[i].name)")
            }
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(now ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: now ? 2 : 1))
    }
    var body: some View {
        Row("Bring it back with a hotkey", note) { VStack(spacing: 7) { ForEach(0...hotKeys.count, id: \.self) { field($0) } } }
    }
}
private struct OpenButton: View {
    let title: String, run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) { self.title = title; self.run = run }
    var body: some View { Button(title, action: run).controlSize(.large) }
}

// MARK: Pages

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    private var s: Settings { model.s }
    private var c: Controller { model.controller }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1).background(Color(nsColor: .windowBackgroundColor))
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(model.page.rawValue).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
                        Text(model.page.about).font(.system(size: 13.5)).foregroundStyle(.secondary)
                    }
                    content
                }.padding(.horizontal, 28).padding(.top, 44).padding(.bottom, 28).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
            }.id(model.page).background(Color.primary.opacity(0.022)).background(Color(nsColor: .windowBackgroundColor))
        }.ignoresSafeArea()
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard.fill").font(.system(size: 14)).foregroundStyle(.white).frame(width: 28, height: 28).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Friendly Keyboard").font(.system(size: 14.5, weight: .semibold))
                    Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }.padding(.leading, 8).padding(.bottom, 16)
            ForEach(SettingsPage.allCases) { p in
                Button { model.page = p } label: {
                    HStack(spacing: 10) {
                        Image(systemName: p.icon).font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 24)
                        Text(p.rawValue).font(.system(size: 14, weight: p == model.page ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 9).frame(height: 38).contentShape(Rectangle())
                }
                .buttonStyle(.plain).background(p == model.page ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityAddTraits(p == model.page ? .isSelected : [])
            }
            Spacer()
            if !c.isShown {
                Button { c.show() } label: { Label("Show Keyboard", systemImage: "keyboard").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).padding(.bottom, 14)
            }
        }.padding(.horizontal, 10).padding(.top, 46).frame(width: 206).frame(maxHeight: .infinity).background(Color.primary.opacity(0.055)).background(Color(nsColor: .windowBackgroundColor))
    }
    @ViewBuilder private var content: some View {
        switch model.page {
        case .general: general
        case .appearance: appearance
        case .keys: keys
        case .suggestions: suggestions
        case .languages: languages
        case .learning: learning
        case .extras: extras
        case .windows: windows
        }
    }
    private func seconds(_ v: [Double], _ now: Double) -> [(String, Double)] { Set(v + [now]).sorted().map { ("After \($0.formatted()) Second\($0 == 1 ? "" : "s")", $0) } }

    @ViewBuilder private var general: some View {
        Group(title: "Showing the Keyboard") {
            SwitchRow("Show it from the top left corner", "Hold the mouse in the corner of the screen for 1 second", model.flag(.cornerReveal), first: true)
            Row("Show it with a trackpad gesture", s.showGesture.alsoUsedFor.map { "macOS also uses this for \($0), so both will happen. You can change that in System Settings > Trackpad > More Gestures." } ?? "Works in every app") {
                Choice(title: "Trackpad gesture", choices: TrackpadGesture.allCases.map { ($0.name, $0) }, value: Binding { s.showGesture } set: { s.showGesture = $0 })
            }
            HotKeyRow(recorder: model.recorder, hotKeys: s.hotKeys)
            SwitchRow("Always show an icon in the menu bar", "Otherwise it is there only while the keyboard is hidden", model.flag(.menuBarIcon))
            SwitchRow("Open at login", "The keyboard is there when the Mac starts", model.login)
        }
        Group(title: "Minimized Keyboard") {
            SwitchRow("Open with the mouse", "Point at the small icon, and the keyboard opens", model.flag(.hoverOpen), first: true)
            SwitchRow("Hide when scrolling", "Minimizes the keyboard when you scroll with two fingers, in any app", model.flag(.scrollHide))
            SwitchRow("Auto-hide", "Minimizes the keyboard when the mouse has left it", model.flag(.autoHide))
            Row("Hide", "How long after the mouse has left", enabled: s[.autoHide]) {
                Choice(title: "Hide", choices: seconds([1, 2, 3, 5, 10, 15, 30, 60], s.shrinkDelay), value: Binding { s.shrinkDelay } set: { s.shrinkDelay = $0 })
            }
        }
        Group(title: "Help") {
            Row("Typing in other apps", AXIsProcessTrusted() ? "Allowed" : "Not allowed yet, so the keys do nothing", first: true) {
                if AXIsProcessTrusted() { Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(.green).accessibilityHidden(true) } else { OpenButton("Allow…") { c.welcome.show() } }
            }
            Row("Getting Started", "The first steps, once more") { OpenButton("Open") { c.welcome.show() } }
        }
    }
    @ViewBuilder private var appearance: some View {
        Group(title: "Size") {
            SizeRow("Keyboard", "", 0.4...2.5, Binding { s.zoom } set: { s.zoom = $0 }, first: true)
            SizeRow("Text on keys", "", 0.5...2, Binding { s.keyTextScale } set: { s.keyTextScale = $0 })
            SizeRow("Text of suggestions", "", 0.75...3, Binding { s.suggestionTextScale } set: { s.suggestionTextScale = $0 })
        }
        Group(title: "Look") {
            Row("Colors", first: true) { Segments(choices: [("Dark", true), ("Light", false)], value: model.flag(.darkTheme)) }
            SizeRow("Opacity", "Lower lets you see what is behind", 0.3...1, Binding { s.opacity } set: { s.opacity = $0 })
        }
        Group(title: "Title Bar") {
            SwitchRow("Merge with the suggestions", "Saves a line above the keys", model.flag(.compactTitle), first: true, enabled: s[.showSuggestions])
            SwitchRow("Show the name", "Friendly Keyboard in the title bar, when it is not merged", model.flag(.titleMark), enabled: !(s[.compactTitle] && s[.showSuggestions]))
        }
        Group(title: "When Not in Use") {
            SwitchRow("Fade", "The keyboard gets see-through until the mouse is back", model.flag(.fadeEnabled), first: true)
            Row("Start fading", enabled: s[.fadeEnabled]) { Choice(title: "Start fading", choices: seconds([3, 5, 10, 15, 30, 60], s.fadeDelay), value: Binding { s.fadeDelay } set: { s.fadeDelay = $0 }) }
            SizeRow("Opacity when faded", "", 0.05...1, Binding { s.fadeOpacity } set: { s.fadeOpacity = $0 }, enabled: s[.fadeEnabled])
        }
    }
    @ViewBuilder private var keys: some View {
        let own = PanelStore.load()
        Group(title: "Layout") {
            Row("Return key", "The shape of the keyboard", first: true) { Segments(choices: [("Same as Mac", ""), ("Tall", "iso"), ("Flat", "ansi")], value: Binding { s.keyShape } set: { s.keyShape = $0 }) }
            SwitchRow("Large arrow keys", "", model.flag(.largeArrows))
            SwitchRow("Always show function keys", "Otherwise they appear when you click fn", model.flag(.showFunctionKeys))
            if !own.isEmpty {
                Row("Panel", "Made in Apple's Panel Editor") { OpenButton("Reload") { c.reloadPanel(); model.refresh() }; Choice(title: "Panel", choices: [(PanelStore.standard.name, PanelStore.standard.id)] + own.map { ($0.name, $0.id) }, value: Binding { c.view.panel.id } set: { s.panelID = $0 }) }
            }
        }
        Group(title: "Editing Keys") {
            SwitchRow("Show the row of editing keys", "Copy, paste, undo and more, above the letters", model.flag(.editingKeys), first: true)
            Row("Keys in the row", "Add, move or remove keys, or make your own shortcuts") { OpenButton("Edit Keys…") { c.rowEditor.show() } }
        }
        Group(title: "Pressing") {
            SwitchRow("Correct clicks on neighboring keys", "Suggests the right word when you hit the key beside it", model.flag(.nearMisses), first: true)
            SwitchRow("Right-click presses keys", "Otherwise it opens the ••• menu", model.flag(.rightClick))
        }
    }
    @ViewBuilder private var suggestions: some View {
        let on = s[.showSuggestions]
        Group(title: "What Is Shown") {
            SwitchRow("Show suggestions", "", model.flag(.showSuggestions), first: true)
            SwitchRow("Two lines", "Room for twice as many words", model.flag(.twoLines), enabled: on)
            SwitchRow("Several words at once", "Only when the keyboard is very certain", model.flag(.phrases), enabled: on)
            SwitchRow("Emoji", "", model.flag(.emoji), enabled: on)
        }
        Group(title: "While Typing") {
            SwitchRow("Add a space after a suggestion", "So you can click the next word at once", model.flag(.autoSpace), first: true)
            SwitchRow("Capitalize the first letter", "At the start of a sentence", model.flag(.autoCapitalize))
        }
    }
    @ViewBuilder private var languages: some View {
        Group(title: "Switching Languages") { SwitchRow("Keep to the language of each window", "Remembers what you write in, and skips words from the others", model.flag(.windowLanguage), first: true) }
        Group(title: "Suggest Words In") {
            ForEach(model.languages, id: \.code) { l in
                let on = s.languages.contains(l.code)
                SwitchRow(l.name, ["en", "sv"].contains(l.code) ? "Has a built-in word list" : "", Binding { on } set: { _ in s.toggleLanguage(l.code) }, first: l.code == model.languages.first?.code, enabled: !(on && s.languages.count == 1))
            }
        }
    }
    @ViewBuilder private var learning: some View {
        Group(title: "Your Words") {
            SwitchRow("Learn from my typing", "Stays on this Mac. Password fields are left out.", model.flag(.learn), first: true)
            Row("Learn from text files", "Texts you have written teach it your words at once") { OpenButton("Choose…") { c.learnFromFile() } }
        }
        Group(title: "Start Over") { Row("Forget everything learned", "You are asked first", first: true) { OpenButton("Forget…") { c.askToForget() } } }
    }
    @ViewBuilder private var extras: some View {
        Group(title: "Trackpad") { SwitchRow("End drags at once", "Lets go as soon as your fingers leave the trackpad", model.flag(.dragRelease), first: true) }
        Group(title: "Finder") { SwitchRow("Move files with ⌘X and ⌘V", "Cut and paste files, as in Windows", model.flag(.cutAndMove), first: true) }
    }
    @ViewBuilder private var windows: some View {
        Group(title: "Dictation") { SwitchRow("Type FluidVoice dictations", "FluidVoice cannot insert text there itself", model.flag(.remoteDictation), first: true) }
        Group(title: "Clipboard") { SwitchRow("Show a clipboard key", "Types what you copied on the Mac into Windows", model.flag(.clipboardKey), first: true) }
    }
}

final class ActionButton: NSButton {
    private var run: () -> Void = {}
    convenience init(_ t: String, _ r: @escaping () -> Void) { self.init(title: t, target: nil, action: nil); run = r; target = self; action = #selector(fire) }
    convenience init(checkbox t: String, _ r: @escaping () -> Void) { self.init(checkboxWithTitle: t, target: nil, action: nil); run = r; target = self; action = #selector(fire) }
    @objc private func fire() { run() }
}
