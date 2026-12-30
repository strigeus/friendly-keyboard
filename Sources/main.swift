import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: Controller!
    private(set) var status: NSStatusItem?
    private var signals: [DispatchSourceSignal] = []
    private var activity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ n: Notification) {
        // The keyboard is never the front app, so without this macOS may slow it down to save power.
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "On-screen keyboard")
        controller = Controller()
        controller.start()
        RemoteDictation.shared.prepare = { [weak controller] in controller?.dictated($0) ?? $0 }
        RemoteDictation.shared.onFront = { [weak controller] in controller?.view.showsClipboard = $0 && Settings.shared[.clipboardKey] }
        RemoteDictation.shared.onClipboard = { [weak controller] in controller?.view.isTypingClipboard = $0 }
        Extras.start()
        updateStatusItem()
        for n in [Settings.changed, Controller.shownChanged] { NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.updateStatusItem() } }
        HotKey.shared.pressed = { [weak self] in self?.controller.reveal(mouse: NSEvent.mouseLocation) }
        GestureReader.made = { [weak self] in self?.controller.reveal(mouse: NSEvent.mouseLocation) }
        updateHotKey()
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in self?.updateHotKey() }
        // Tests start the app like this too, but should open no extra window.
        if Extras.allowed, !AXIsProcessTrusted() || !Settings.shared[.welcomed] { Settings.shared[.welcomed] = true; controller.welcome.show() }
        // Release held modifiers however the app is stopped.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .main); s.setEventHandler { NSApp.terminate(nil) }; s.resume(); signals.append(s)
        }
    }
    private func updateHotKey() {
        guard Extras.allowed else { return }
        HotKey.shared.set(HotKeyRecorder.isRecording ? [] : Settings.shared.hotKeys)
    }
    @objc private func statusClicked() { controller.show() }
    /// Only there while the keyboard is hidden, and then one click brings it back, unless it was chosen to be there always.
    var wantsStatusItem: Bool { Settings.shared[.menuBarIcon] || !controller.isShown }
    private func updateStatusItem() {
        guard wantsStatusItem, Extras.allowed else {
            if let s = status { NSStatusBar.system.removeStatusItem(s); status = nil }
            return
        }
        let always = Settings.shared[.menuBarIcon]
        if let item = status, (item.menu != nil) == always { return }
        let item = status ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status = item
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Friendly Keyboard")
        item.button?.toolTip = "Show Friendly Keyboard"; item.button?.target = self; item.button?.action = #selector(statusClicked)
        guard always else { item.menu = nil; return }
        let m = NSMenu()
        m.add("Show or Hide Keyboard") { [weak self] in guard let c = self?.controller else { return }; c.window.isVisible ? c.hide() : c.show() }
        m.add("Settings…") { [weak self] in self?.controller.openSettings() }
        m.addItem(.separator())
        m.add("Quit") { NSApp.terminate(nil) }
        item.menu = m
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { controller.show(); return false }
    // Closing the keyboard or the settings window only hides it; Quit in the menu stops the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ n: Notification) { controller.output.releaseAll(); controller.saveNow() }
}

let app = NSApplication.shared
if CommandLine.arguments.count > 1, runTool(CommandLine.arguments) { exit(0) }
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
