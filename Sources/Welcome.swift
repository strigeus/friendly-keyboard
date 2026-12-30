import AppKit

/// Shown the first time, and whenever typing is not allowed yet: how to give access, and the few choices worth making at once.
final class WelcomeWindow: NSObject {
    private(set) var window: NSWindow?
    private unowned let controller: Controller
    private let state = NSTextField(labelWithString: ""), access = NSTextField(wrappingLabelWithString: ""), shape = NSPopUpButton()
    private var allow: NSButton!, learn: NSButton!
    private var timer: Timer?
    /// Replaced in tests.
    var isTrusted: () -> Bool = { AXIsProcessTrusted() }
    init(controller: Controller) { self.controller = controller }

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        if window?.isVisible != true { window?.placeBesideKeyboard() }
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self, self.window?.isVisible == true else { return t.invalidate() }
            self.refresh()
        }
    }
    private func text(_ t: String, _ size: CGFloat = 14, _ weight: NSFont.Weight = .regular) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: t); l.font = .systemFont(ofSize: size, weight: weight); l.preferredMaxLayoutWidth = 560; return l
    }
    private func button(_ t: String, _ r: @escaping () -> Void) -> NSButton { let b = ActionButton(t, r); b.controlSize = .large; b.font = .systemFont(ofSize: 15); return b }
    private func line() -> NSBox { let b = NSBox(); b.boxType = .separator; b.widthAnchor.constraint(equalToConstant: 560).isActive = true; return b }

    func build() {
        let s = Settings.shared
        access.font = .systemFont(ofSize: 14); access.preferredMaxLayoutWidth = 560
        state.font = .systemFont(ofSize: 15, weight: .semibold)
        allow = button("Open Accessibility Settings") { [unowned self] in
            controller.askForAccess()           // adds the app to the list
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
        }
        for (t, v) in [("Same as this Mac", ""), ("European (tall Return key)", "iso"), ("American (flat Return key)", "ansi")] { shape.addItem(withTitle: t); shape.lastItem?.representedObject = v }
        shape.controlSize = .large; shape.font = .systemFont(ofSize: 15); shape.target = self; shape.action = #selector(shapeChosen)
        learn = ActionButton(checkbox: "Learn from what I type, to suggest better words") { s[.learn].toggle() }; learn.controlSize = .large; learn.font = .systemFont(ofSize: 14)
        let shapeLine = NSStackView(views: [text("Keyboard shape:"), shape]); shapeLine.spacing = 10
        let stack = NSStackView(views: [
            text("Welcome to Friendly Keyboard", 22, .bold), line(),
            text("1. Allow typing", 16, .semibold), access, allow, state, line(),
            text("2. Make it yours", 16, .semibold), button("Suggestion languages…") { [unowned self] in controller.openSettings(.languages) }, shapeLine, learn,
            text("Learned words are stored only on this Mac, and nothing is recorded in password fields.", 13), line(),
            text("Good to know", 16, .semibold),
            text("• Drag the four-arrow handle in the upper left corner to move the keyboard.\n• Click ••• and then Settings… to change things such as text size and which keys are shown.\n• If the keyboard is hidden, rest the mouse in the top left corner of the screen for a second."),
            button("Done") { [unowned self] in window?.close() }])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        stack.widthAnchor.constraint(equalToConstant: 608).isActive = true
        let w = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Getting Started"; w.isReleasedWhenClosed = false; w.contentView = stack
        window = w
    }
    @objc private func shapeChosen() { Settings.shared.keyShape = shape.selectedItem?.representedObject as? String ?? "" }
    var stateText: String { state.stringValue }
    func refresh() {
        let ok = isTrusted()
        access.stringValue = ok ? "The keyboard is allowed to press keys in other apps." : "macOS only lets an app press keys for you if you allow it. Click the button, find Friendly Keyboard in the list and turn it on. You may be asked for your Mac password or Touch ID."
        allow.isHidden = ok
        state.stringValue = ok ? "✓ Typing is allowed" : "Not allowed yet"
        state.textColor = ok ? .systemGreen : .systemOrange
        shape.selectItem(at: ["": 0, "iso": 1, "ansi": 2][Settings.shared.keyShape] ?? 0)
        learn.state = Settings.shared[.learn] ? .on : .off
        if let w = window { let size = w.contentView!.fittingSize; if abs(size.height - w.contentLayoutRect.height) > 1 { let top = w.frame.maxY; w.setContentSize(size); w.setFrameTopLeftPoint(NSPoint(x: w.frame.minX, y: top)) } }
    }
}
