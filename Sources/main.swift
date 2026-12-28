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
        NotificationCenter.default.addObserver(forName: Settings.changed, object: nil, queue: .main) { [weak self] _ in self?.updateStatusItem() }
        // Tests start the app like this too, but should open no extra window.
        if Extras.allowed, !AXIsProcessTrusted() || !Settings.shared[.welcomed] { Settings.shared[.welcomed] = true; controller.welcome.show() }
        // Release held modifiers however the app is stopped.
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .main); s.setEventHandler { NSApp.terminate(nil) }; s.resume(); signals.append(s)
        }
    }
    /// Off unless chosen in the settings: the ••• menu holds the same commands, and the corner or opening the app again brings the keyboard back.
    private func updateStatusItem() {
        guard Settings.shared[.menuBarIcon] else {
            if let s = status { NSStatusBar.system.removeStatusItem(s); status = nil }
            return
        }
        guard status == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Friendly Keyboard")
        let m = NSMenu()
        m.add("Show or Hide Keyboard") { [weak self] in guard let c = self?.controller else { return }; c.window.isVisible ? c.hide() : c.show() }
        m.add("Settings…") { [weak self] in self?.controller.openSettings() }
        m.addItem(.separator())
        m.add("Quit") { NSApp.terminate(nil) }
        item.menu = m
        status = item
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
