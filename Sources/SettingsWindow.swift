import AppKit

/// Large sliders and checkboxes that change the keyboard live.
final class SettingsWindow: NSObject {
    private var window: NSWindow?
    private unowned let controller: Controller
    private var updates: [() -> Void] = []
    init(controller: Controller) { self.controller = controller }

    func show() {
        if window == nil { build() }
        updates.forEach { $0() }
        NSApp.activate(ignoringOtherApps: true)
        window?.center(); window?.makeKeyAndOrderFront(nil)
    }
    private func build() {
        let s = Settings.shared
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        func slider(_ title: String, _ lo: Double, _ hi: Double, _ get: @escaping () -> CGFloat, _ set: @escaping (CGFloat) -> Void) {
            let label = NSTextField(labelWithString: ""); label.font = .systemFont(ofSize: 15, weight: .medium)
            let sl = ActionSlider(lo, hi); sl.controlSize = .large; sl.widthAnchor.constraint(equalToConstant: 330).isActive = true
            let update = { label.stringValue = "\(title): \(Int((get() * 100).rounded()))%"; sl.doubleValue = Double(get()) }
            sl.run = { set(CGFloat($0)); update() }
            func step(_ t: String, _ d: CGFloat) -> NSButton { let b = ActionButton(t) { set(get() + d); update() }; b.controlSize = .large; b.widthAnchor.constraint(equalToConstant: 44).isActive = true; return b }
            stack.addArrangedSubview(label)
            stack.addArrangedSubview(NSStackView(views: [step("−", -0.1), sl, step("+", 0.1)]))
            updates.append(update)
        }
        func open(_ t: String, _ r: @escaping () -> Void) -> NSButton { let b = ActionButton(t, r); b.controlSize = .large; b.font = .systemFont(ofSize: 14); return b }
        stack.addArrangedSubview(NSStackView(views: [open("Edit keys…") { [unowned self] in controller.rowEditor.show() }, open("Suggestion languages…") { [unowned self] in controller.languageWindow.show() }]))
        slider("Keyboard size", 0.4, 2.5, { s.zoom }, { s.zoom = $0 })
        slider("Key text size", 0.5, 2, { s.keyTextScale }, { s.keyTextScale = $0 })
        slider("Suggestion text size", 0.75, 3, { s.suggestionTextScale }, { s.suggestionTextScale = $0 })
        slider("Opacity", 0.3, 1, { s.opacity }, { s.opacity = $0 })
        slider("Opacity when faded", 0.05, 1, { s.fadeOpacity }, { s.fadeOpacity = $0 })
        for (t, f) in [("Fade when not in use", Settings.Flag.fadeEnabled), ("Add a space after a suggestion", .autoSpace), ("Capitalize the first letter", .autoCapitalize),
                       ("Show two lines of suggestions", .twoLines), ("Merge title bar with suggestions", .compactTitle), ("Keep to the language of each window", .windowLanguage), ("Correct clicks on neighboring keys", .nearMisses), ("Suggest several words at once when very certain", .phrases), ("Learn from my typing (stays on this Mac)", .learn),
                       ("Right-click also presses keys", .rightClick),
                       ("Show the keyboard when the mouse stays in the top left corner for 3 seconds", .cornerReveal),
                       ("Show the row of editing keys", .editingKeys), ("Large arrow keys", .largeArrows),
                       ("Show an icon in the menu bar", .menuBarIcon),
                       ("Type FluidVoice dictations into Windows App", .remoteDictation),
                       ("Show a key that types the clipboard into Windows App", .clipboardKey),
                       ("End trackpad drags at once when the fingers lift", .dragRelease),
                       ("Move files in Finder with ⌘X and ⌘V", .cutAndMove),
                       ("Show the name Friendly Keyboard in the title bar", .titleMark)] {
            let b = ActionButton(checkbox: t) { s[f].toggle() }; b.controlSize = .large; b.font = .systemFont(ofSize: 14)
            stack.addArrangedSubview(b)
            updates.append { b.state = s[f] ? .on : .off }
        }
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Keyboard Settings"; w.isReleasedWhenClosed = false; w.contentView = stack
        w.setContentSize(stack.fittingSize)
        window = w
    }
}
final class ActionSlider: NSSlider {
    var run: (Double) -> Void = { _ in }
    convenience init(_ lo: Double, _ hi: Double) { self.init(value: lo, minValue: lo, maxValue: hi, target: nil, action: nil); target = self; action = #selector(fire); isContinuous = true }
    @objc private func fire() { run(doubleValue) }
}
final class ActionButton: NSButton {
    private var run: () -> Void = {}
    convenience init(_ t: String, _ r: @escaping () -> Void) { self.init(title: t, target: nil, action: nil); run = r; target = self; action = #selector(fire) }
    convenience init(checkbox t: String, _ r: @escaping () -> Void) { self.init(checkboxWithTitle: t, target: nil, action: nil); run = r; target = self; action = #selector(fire) }
    @objc private func fire() { run() }
}
