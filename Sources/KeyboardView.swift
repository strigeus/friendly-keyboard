import AppKit
import SwiftUI

/// Colors of one key: border, fill and text.
struct KeyColors { var edge, fill, text: NSColor }

/// The built-in keyboard's own theme colors.
struct Theme {
    enum State { case normal, hover, pressed, latched, latchedHover, locked }
    let panel, border, text: NSColor
    private let states: [State: KeyColors]
    private static func g(_ w: CGFloat) -> NSColor { NSColor(srgbRed: w / 255, green: w / 255, blue: w / 255, alpha: 1) }
    private static func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: 1) }
    static let deadKey = c(233, 146, 70)
    static let dark = Theme(panel: g(0), border: g(255), text: g(255), states: [
        .normal: KeyColors(edge: g(88), fill: g(37), text: g(255)), .hover: KeyColors(edge: g(255), fill: g(75), text: g(255)),
        .pressed: KeyColors(edge: g(255), fill: g(88), text: g(255)), .latched: KeyColors(edge: c(101, 50, 50), fill: g(37), text: g(255)),
        .latchedHover: KeyColors(edge: c(139, 69, 69), fill: g(75), text: g(255)), .locked: KeyColors(edge: c(165, 0, 0), fill: c(101, 50, 50), text: g(255))])
    static let light = Theme(panel: g(236), border: g(77), text: g(0), states: [
        .normal: KeyColors(edge: g(204), fill: g(236), text: g(0)), .hover: KeyColors(edge: g(102), fill: g(204), text: g(0)),
        .pressed: KeyColors(edge: g(51), fill: g(128), text: g(255)), .latched: KeyColors(edge: c(115, 57, 58), fill: g(179), text: g(0)),
        .latchedHover: KeyColors(edge: c(140, 70, 70), fill: g(204), text: g(0)), .locked: KeyColors(edge: c(109, 1, 1), fill: c(172, 86, 86), text: g(255))])

    func colors(_ state: State, custom: NSColor?, dead: Bool) -> KeyColors {
        var k = states[state]!
        if let custom {
            func darker(_ by: CGFloat) -> NSColor {
                NSColor(colorSpace: .sRGB, hue: custom.hueComponent, saturation: custom.saturationComponent, brightness: max(0, custom.brightnessComponent - by), alpha: custom.alphaComponent)
            }
            switch state {
            case .normal: k.fill = custom; k.edge = darker(0.2)
            case .hover, .latchedHover: k.fill = darker(0.15); k.edge = darker(0.75)
            case .pressed: k.fill = darker(0.2); k.edge = darker(0.2)
            case .latched, .locked: k.fill = custom
            }
            if dead { k.edge = k.fill }
        } else if dead, state == .normal || state == .hover { k.edge = Self.deadKey }
        return k
    }
}

protocol KeyboardViewDelegate: AnyObject {
    func keyPressed(_ key: Key, repeating: Bool)
    func closePressed()
    func minimizePressed()
    func optionsPressed(from rect: NSRect)
    func panelListPressed(from rect: NSRect)
    func activity()
}

/// Draws the whole keyboard, title bar included, at any scale.
final class KeyboardView: NSView {
    enum Hit: Equatable { case key(Int), close, minimize, options, grip }

    weak var delegate: KeyboardViewDelegate?
    var panel: Panel { didSet { rebuild() } }
    var suggestions: [String] = [] { didSet {
        waiting = nil; waitTimer?.invalidate()
        if suggestions != oldValue { before = suggestions.isEmpty ? nil : (oldValue, keys); changedAt = ProcessInfo.processInfo.systemUptime; rebuild() }
    } }
    /// Shown only while a remote desktop window is in front; stops the typing while it is going on.
    var showsClipboard = false { didSet { if showsClipboard != oldValue { rebuild() } } }
    var isTypingClipboard = false { didSet { if isTypingClipboard != oldValue { rebuild() } } }
    var canUndo = false { didSet { if canUndo != oldValue { rebuild() } } }

    // MARK: Steady suggestions
    static let reaction = 0.35, longestWait = 1.5
    private var waiting: [String]?, waitTimer: Timer?
    private var before: (words: [String], keys: [Key])?, changedAt = 0.0, ignoreUntil = 0.0
    /// Shows new suggestions, but not under the mouse while the word it points at still fits the typed letters.
    /// `atOnce`: they answer a click on the bar itself.
    private var clicked: (word: String, at: Double)?
    func offer(_ new: [String], typed: String, atOnce: Bool) {
        if atOnce { before = nil; suggestions = new; before = nil; ignoreUntil = ProcessInfo.processInfo.systemUptime + Self.reaction; return }
        if new != suggestions, let k = highlighted, case .suggestion(let word) = k.action, !typed.isEmpty, word.lowercased().hasPrefix(typed.lowercased()) {
            let first = waiting == nil
            waiting = new
            if first {
                let t = Timer(timeInterval: Self.longestWait, repeats: false) { [weak self] _ in self?.showWaiting() }
                waitTimer?.invalidate(); waitTimer = t; RunLoop.main.add(t, forMode: .common)
            }
        } else { suggestions = new }
    }
    private func showWaiting() { if let w = waiting { suggestions = w } }
    /// The words changed too recently for this click to be meant for the new one: bring back what was there.
    private func aimedAt(_ p: NSPoint) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if functionLine, now < ignoreUntil, case .key(let i)? = hitKey(p), Self.isFunction(keys[i]) { return false }
        if case .key(let i)? = hitKey(p), keys[i].isSuggestion {
            // A shaky double click must not insert a second word.
            if now < ignoreUntil { return false }
            if case .suggestion(let w) = keys[i].action, !w.isEmpty {
                if let c = clicked, c.word == w, now - c.at < Self.reaction { return false }
            }
        }
        guard let old = before, now - changedAt < Self.reaction, let k = old.keys.first(where: { $0.isSuggestion && screenRect($0.rect).contains(p) }), case .suggestion(let word) = k.action, !word.isEmpty else { return true }
        if case .key(let i)? = hitKey(p), case .suggestion(let shown) = keys[i].action, shown == word { return true }
        suggestions = old.words; before = nil
        return true
    }
    var notice: String? { didSet { if notice != oldValue { rebuild() } } }
    var deadState: UInt32 = 0 { didSet { if deadState != oldValue { refreshKeys() } } }
    private(set) var keys: [Key] = []
    private var firstSuggestion = 0
    private var hover: Hit?, pressed: Hit?
    private var repeatTimer: Timer?
    let settings = Settings.shared

    init(panel: Panel) { self.panel = panel; super.init(frame: .zero); rebuild() }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // MARK: Geometry (values measured from the built-in keyboard)
    static let titleHeight: CGFloat = 33, padding: CGFloat = 10
    var zoom: CGFloat { settings.zoom }
    /// The title bar is merged into the suggestion bar: the move handle in the upper left corner, options on the right. Close and minimize are in the options menu.
    var compact: Bool { settings[.compactTitle] && settings[.showSuggestions] }
    var titleBar: CGFloat { titleBar(zoom) }
    func titleBar(_ z: CGFloat) -> CGFloat { compact ? 8 * z : Self.titleHeight * max(1, z) }
    private func barLeft(_ line: CGFloat) -> CGFloat { !compact ? 0 : escInBar ? (settings[.twoLines] ? 38 : 76) : line == 0 ? 38 : 0 }
    /// Without the function keys, esc moves in beside the suggestions.
    private var escInBar: Bool { compact && !settings[.showFunctionKeys] }
    /// While fn is on, hidden function keys take the place of the last suggestion line, so nothing else moves.
    private var functionLine = false
    private var wordLines: CGFloat { functionLine ? suggestionLines - 1 : suggestionLines }
    func modifiersChanged() {
        let fn = escInBar && Output.shared.fnOn
        if fn { lingerTimer?.invalidate(); lingerTimer = nil } else if fnWasOn { linger(); guardClicks() }
        fnWasOn = fn
        if (fn || lingerTimer != nil) != functionLine { rebuild() } else { refreshKeys() }
    }
    /// After fn the keys stay a while as brightness, media and volume keys; each use starts the time again.
    static var lingerTime = 5.0
    private var lingerTimer: Timer?, fnWasOn = false
    private func linger() {
        lingerTimer?.invalidate()
        let t = Timer(timeInterval: Self.lingerTime, repeats: false) { [weak self] _ in
            guard let self else { return }
            // Never taken away from under the mouse.
            if case .key(let i)? = self.hover, i < self.keys.count, Self.isFunction(self.keys[i]) { self.linger() } else { self.endLinger() }
        }
        lingerTimer = t; RunLoop.main.add(t, forMode: .common)
    }
    private func endLinger() {
        guard lingerTimer != nil else { return }
        lingerTimer?.invalidate(); lingerTimer = nil
        rebuild(); guardClicks()
    }
    /// Call after a key was used: function keys keep the line, modifiers leave it as it is, and anything else gives the words back.
    func used(_ k: Key) {
        guard lingerTimer != nil else { return }
        if Self.isFunction(k) { return linger() }
        if case .key(let usb) = k.action, Modifier.from(usb: usb) != nil || usb == KeyMap.capsLockUSB { return }
        endLinger()
    }
    static func isFunction(_ k: Key) -> Bool { if case .key(let usb) = k.action { return KeyMap.functionActions[usb] != nil }; return false }
    /// A second click of a shaky double click must not hit what took the key's place.
    private func guardClicks() { ignoreUntil = ProcessInfo.processInfo.systemUptime + Self.reaction }
    /// Options replaces the panel button at the end of the function keys, if those are shown.
    var buttonsInRow: Bool { compact && settings[.showFunctionKeys] }
    private var rowPitch: CGFloat { (contentSize.width + 4) / CGFloat(PanelStore.functionRow.count) }
    private var suggestionBlock: CGFloat { settings[.showSuggestions] ? suggestionHeight * suggestionLines + (suggestionLines - 1) * 2 + 5 : 0 }
    private func barRight(_ line: CGFloat) -> CGFloat { compact && !buttonsInRow && line == 0 ? 38 : 0 }
    var titleButtons: [Hit] { compact ? [.grip, .options] : [.close, .minimize, .options] }
    var suggestionHeight: CGFloat { max(38, (12 * settings.suggestionTextScale * 1.2 + 6).rounded(.up)) }
    private var suggestionLines: CGFloat { settings[.twoLines] ? 2 : 1 }
    private var toolbarHeight: CGFloat { suggestionBlock + (settings[.showFunctionKeys] ? 40 : 0) }
    var contentSize: NSSize { NSSize(width: panel.size.width, height: panel.size.height + toolbarHeight) }
    func windowSize(zoom z: CGFloat) -> NSSize {
        NSSize(width: ((contentSize.width + 20) * z).rounded(), height: (titleBar(z) + (contentSize.height + Self.padding) * z).rounded())
    }
    func screenRect(_ r: NSRect) -> NSRect {
        let left = half(Self.padding * zoom), x0 = left + r.minX * zoom, x1 = left + r.maxX * zoom
        let y0 = titleBar + r.minY * zoom, y1 = titleBar + r.maxY * zoom
        // Snapped to half points from the bottom left of the window, like the built-in keyboard.
        let h = windowSize(zoom: zoom).height, top = h - half(h - y0), bottom = h - half(h - y1)
        return NSRect(x: half(x0), y: top, width: half(x1) - half(x0), height: bottom - top)
    }
    private func half(_ v: CGFloat) -> CGFloat { (v * 2).rounded() / 2 }

    func rebuild() {
        var y: CGFloat = 0
        var all: [Key] = []
        firstSuggestion = 0
        functionLine = escInBar && (Output.shared.fnOn || lingerTimer != nil)
        if settings[.showSuggestions], wordLines > 0 {
            let size = 12 * settings.suggestionTextScale
            if let notice {
                all.append(Key(rect: NSRect(x: barLeft(0), y: 0, width: contentSize.width - barLeft(0) - barRight(0), height: suggestionHeight), fontSize: min(size, 16), text: notice, action: .suggestion("")))
            } else {
                let undoWidth: CGFloat = 34
                // Undo ends the last line, just before the buttons.
                let undoLine: CGFloat = compact ? wordLines - 1 : 0
                let clipboardWidth: CGFloat = showsClipboard ? undoWidth + 2 : 0
                if showsClipboard { all.append(Key(rect: NSRect(x: contentSize.width - undoWidth - barRight(undoLine), y: undoLine * (suggestionHeight + 2), width: undoWidth, height: suggestionHeight), fontSize: size, action: .typeClipboard)) }
                if canUndo { all.append(Key(rect: NSRect(x: contentSize.width - undoWidth - barRight(undoLine) - clipboardWidth, y: undoLine * (suggestionHeight + 2), width: undoWidth, height: suggestionHeight), fontSize: size, action: .undo)) }
                let font = NSFont.systemFont(ofSize: size * zoom)      // letter spacing depends on the final size
                var x: CGFloat = barLeft(0), line: CGFloat = 0
                for s in suggestions {
                    let w = max(34, ceil((s as NSString).size(withAttributes: [.font: font]).width / zoom) + 9)
                    func end() -> CGFloat { contentSize.width - barRight(line) - (line == undoLine ? clipboardWidth + (canUndo ? undoWidth + 2 : 0) : 0) }
                    if x + w > end() {
                        if barLeft(1) + w > contentSize.width - barRight(1) { continue }
                        line += 1; x = barLeft(line)
                        if line == wordLines { break }
                    }
                    all.append(Key(rect: NSRect(x: x, y: line * (suggestionHeight + 2), width: w, height: suggestionHeight), fontSize: size, text: s, action: .suggestion(s)))
                    x += w + 2
                }
            }
        }
        if settings[.showSuggestions] {
            if functionLine {
                let left = barLeft(suggestionLines - 1), pitch = (contentSize.width - left - barRight(suggestionLines - 1)) / 12
                all += PanelStore.functionRow[1...12].enumerated().map { i, k in
                    var k = k; k.rect = NSRect(x: left + CGFloat(i) * pitch, y: (suggestionLines - 1) * (suggestionHeight + 2), width: pitch - 2, height: suggestionHeight); return k
                }
            }
            if escInBar, var esc = PanelStore.functionRow.first {
                esc.rect = settings[.twoLines] ? NSRect(x: 0, y: suggestionHeight + 2, width: 36, height: suggestionHeight) : NSRect(x: 38, y: 0, width: 36, height: suggestionHeight)
                all.append(esc)
            }
            y += suggestionBlock
        }
        if buttonsInRow {
            all += PanelStore.functionRow.filter { if case .panelList = $0.action { return false }; return true }.enumerated().map { i, k in
                var k = k; k.rect = NSRect(x: CGFloat(i) * rowPitch, y: y, width: rowPitch - 4, height: k.rect.height); return k
            }
            y += 40
        } else if settings[.showFunctionKeys] {
            let sx = contentSize.width / 578
            all += PanelStore.functionRow.enumerated().map { i, k in
                // The built-in keyboard places this row in two groups, each a fraction of a point off the grid.
                let dx = i < 9 ? 0.0715 + 0.000144 * CGFloat(i) : -0.158, dw: CGFloat = i == 6 ? 0.15 : 0
                var k = k; k.rect = NSRect(x: k.rect.minX * sx + dx, y: y, width: k.rect.width * sx + dw, height: k.rect.height); return k
            }
            y += 40
        }
        all += panel.keys.map { k in var k = k; k.rect.origin.y += y; return k }
        // The number of suggestions changes while typing, so a highlighted key must be found again by its place, not its number.
        func same(_ h: Hit?) -> Hit? {
            guard case .key(let i)? = h else { return h }
            guard i < keys.count else { return nil }
            let old = keys[i]
            return all.firstIndex { $0.rect == old.rect && $0.text == old.text }.map { .key($0) }
        }
        let newPressed = same(pressed); var newHover = same(hover)
        let sameLayout = keys.count > 0 && keys.filter { !$0.isSuggestion && $0.rect.minY >= suggestionBlock }.map(\.rect) == all.filter { !$0.isSuggestion && $0.rect.minY >= suggestionBlock }.map(\.rect)
        keys = all
        if hover != nil, newHover == nil, let w = window { newHover = hitKey(convert(w.mouseLocationOutsideOfEventStream, from: nil)) }
        pressed = newPressed; hover = newHover
        if sameLayout, drawn.count > 0 { setNeedsDisplay(NSRect(x: 0, y: titleBar, width: bounds.width, height: (toolbarHeight - (settings[.showFunctionKeys] ? 40 : 0) - 1) * zoom)); refreshKeys() } else { needsDisplay = true }
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    /// What each key looked like when it was last drawn, to redraw only the ones that changed.
    private var drawn: [String] = []
    private func look(_ k: Key, _ i: Int) -> String {
        if k.isSuggestion { return "" }
        let (l, dead) = label(k)
        return "\(l) \(dead) \(state(k, i)) \(k.rect)"
    }
    func refreshKeys() {
        let new = keys.filter { !$0.isSuggestion }
        guard new.count == drawn.count else { needsDisplay = true; return }
        for (i, k) in keys.enumerated() where !k.isSuggestion {
            let n = i - (keys.count - new.count)
            let l = look(k, i)
            if n >= 0, l != drawn[n] { drawn[n] = l; redraw(.key(i)) }
        }
    }
    private func redraw(_ h: Hit?) {
        switch h {
        case nil: break
        case .key(let i)?: if i < keys.count { setNeedsDisplay(screenRect(keys[i].rect).insetBy(dx: -1.5, dy: -1.5)) }
        case .close?, .minimize?, .options?, .grip?: setNeedsDisplay(titleButton(h!))
        }
    }

    // MARK: Labels
    private enum Label { case text(String, secondary: String?), symbol(String) }
    var labelTexts: [String] { keys.map { if case .text(let t, _) = label($0).0 { return t }; return "" } }        // for tests
    private func label(_ k: Key) -> (Label, dead: Bool) {
        if let t = k.text { return (.text(t, secondary: nil), false) }
        switch k.action {
        case .key(let usb):
            let out = Output.shared
            if let f = KeyMap.functionActions[usb] {
                return !out.fnOn ? (.symbol(f.symbol), false) : (.text("F\(usb - 57)", secondary: nil), false)
            }
            if usb == 42, out.state(.fn) != .off { return (.text("⌦", secondary: nil), false) }
            if let s = KeyMap.symbols[usb] { return (.text(s, secondary: nil), false) }
            guard let mac = KeyMap.usbToMac[usb] else { return (.text("", secondary: nil), false) }
            let layout = KeyboardLayout.shared
            let flags = out.flags.intersection([.maskShift, .maskAlternate])
            let main = layout.translate(mac: mac, flags: flags, capsLock: out.capsLock, deadState: deadState)
            var second: String?
            if !flags.contains(.maskShift), deadState == 0 {
                let shifted = layout.translate(mac: mac, flags: flags.union(.maskShift)).text
                if !shifted.isEmpty, shifted.lowercased() != main.text.lowercased() { second = shifted }
            }
            return (.text(main.text, secondary: second), main.dead != 0)
        case .panelList: return (.symbol("list.bullet"), false)
        case .undo: return (.symbol("arrow.uturn.backward"), false)
        case .typeClipboard: return (.symbol(isTypingClipboard ? "stop.fill" : "doc.on.clipboard"), false)
        default: return (.text("", secondary: nil), false)
        }
    }

    // MARK: Drawing
    override func draw(_ dirty: NSRect) {
        let t = settings[.darkTheme] ? Theme.dark : Theme.light
        let g = NSGraphicsContext.current!.cgContext
        g.addPath(RoundedRectangle(cornerRadius: 6.25, style: .continuous).path(in: bounds).cgPath)
        g.setFillColor(t.border.cgColor); g.fillPath()
        t.panel.setFill(); NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 5, yRadius: 5).fill()
        if compact {
            if titleButtons.contains(where: { needsToDraw(titleButton($0)) }) { drawCompactTitle(t) }
        } else if needsToDraw(NSRect(x: 0, y: 0, width: bounds.width, height: titleBar)) { drawTitleBar(t) }
        if dirty.contains(bounds) { drawn = keys.enumerated().filter { !$1.isSuggestion }.map { look($1, $0) } }
        for (i, k) in keys.enumerated() where needsToDraw(screenRect(k.rect).insetBy(dx: -2, dy: -2)) { draw(k, index: i, t) }
    }

    private func drawTitleBar(_ t: Theme) {
        let z = max(1, zoom)
        let title = NSAttributedString(string: settings[.titleMark] && panel.id == "builtin.standard" ? "Friendly Keyboard" : panel.name, attributes: [.font: NSFont.boldSystemFont(ofSize: 14 * z), .foregroundColor: t.text])
        let s = title.size()
        title.draw(at: NSPoint(x: (bounds.width - s.width) / 2 + 0.25, y: (titleBar - s.height) / 2))
        // Icon point size, weight, and center from the top left (negative: from the right), as in the built-in keyboard.
        for (hit, name, size, weight, x, y) in [(Hit.close, "xmark", 12.5, NSFont.Weight.semibold, 15.125, 16.125), (.minimize, "minus", 12.5, .medium, 41.125, 16.5),
                                                (.options, "ellipsis.circle.fill", 16.0, .medium, -14.5, 16.5)] {
            let r = titleButton(hit)
            if hover == hit || pressed == hit {
                (settings[.darkTheme] ? NSColor(srgbRed: pressed == hit ? 0.4 : 0.278, green: pressed == hit ? 0.4 : 0.282, blue: pressed == hit ? 0.4 : 0.282, alpha: 1) : NSColor(srgbRed: pressed == hit ? 0.4 : 0.8, green: pressed == hit ? 0.4 : 0.8, blue: pressed == hit ? 0.4 : 0.8, alpha: 1)).setFill()
                NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 4, yRadius: 4).fill()
            }
            let colors = hit == .options ? [t.panel, t.text] : [t.text]
            let conf = NSImage.SymbolConfiguration(pointSize: size * z, weight: weight).applying(.init(paletteColors: colors))
            guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) else { continue }
            let w = 14 * z, h = w * img.size.height / img.size.width, cx = x < 0 ? bounds.width + x * z : x * z
            img.draw(in: NSRect(x: cx - w / 2, y: y * z - h / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
    private func drawCompactTitle(_ t: Theme) {
        for hit in titleButtons {
            let r = titleButton(hit), c = t.colors(pressed == hit ? .pressed : pressed == nil && hover == hit ? .hover : .normal, custom: nil, dead: false)
            // The handle looks like a key, so it is easy to find; the others are plain icons as in the title bar.
            if hit == .grip || buttonsInRow {
                c.edge.setFill(); NSBezierPath(roundedRect: r, xRadius: 4 * zoom, yRadius: 4 * zoom).fill()
                c.fill.setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 2 * zoom, dy: 2 * zoom), xRadius: 2 * zoom, yRadius: 2 * zoom).fill()
            } else if hover == hit || pressed == hit {
                c.fill.setFill(); NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 4 * zoom, yRadius: 4 * zoom).fill()
            }
            let (name, size): (String, CGFloat) = switch hit {
            case .grip: ("arrow.up.and.down.and.arrow.left.and.right", 24); default: ("ellipsis.circle.fill", 24)
            }
            drawSymbol(name, in: r, size: size * zoom, weight: .semibold, color: t.text)
        }
    }
    func titleButton(_ h: Hit) -> NSRect {
        if compact {
            let line = suggestionHeight
            if buttonsInRow, h == .options {
                return screenRect(NSRect(x: contentSize.width + 4 - rowPitch, y: suggestionBlock, width: rowPitch - 4, height: 37))
            }
            switch h {
            case .grip: return screenRect(NSRect(x: 0, y: 0, width: 36, height: line))
            default: return screenRect(NSRect(x: contentSize.width - 36, y: 0, width: 36, height: line))
            }
        }
        let z = max(1, zoom), side = 27 * z, y = 3 * z
        switch h {
        case .close: return NSRect(x: 1 * z, y: y, width: side, height: side)
        case .minimize: return NSRect(x: 27 * z, y: y, width: side, height: side)
        default: return NSRect(x: bounds.width - 28.5 * z, y: y, width: side, height: side)
        }
    }

    /// The key's image rectangle: whole points, with the right and top edges falling short exactly like Apple's stretched image.
    private func imageRect(_ k: Key) -> NSRect {
        let r = screenRect(k.rect), short = ((50 * zoom).rounded(.up) - 50 * zoom) / 2
        return NSRect(x: r.minX, y: r.minY + short, width: r.width.rounded(.up) - short, height: r.height.rounded(.up) - short)
    }
    private func shape(_ k: Key, inset: CGFloat, radius: CGFloat) -> NSBezierPath {
        let r = imageRect(k).insetBy(dx: inset, dy: inset)
        guard k.hasNotch, k.rect.height > 60 else { return NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) }
        // ISO return key: full width on top, narrower below.
        // Below 100% the built-in keyboard's step sits further left and has a thicker border.
        let depth = inset / (2 * zoom), small = zoom < 1
        let lx = small ? imageRect(k).minX + 10 * pow(zoom, 1.8) + depth * (12 * pow(zoom, 1.26) - 10 * pow(zoom, 1.8)) : r.minX + 10 * zoom
        let ny = r.minY + 37 * zoom - 2 * inset + (small ? (1 - depth) * 2 * (1 - zoom) : 0)
        let p = NSBezierPath()
        p.move(to: NSPoint(x: r.minX + radius, y: r.minY))
        for (a, b) in [(NSPoint(x: r.maxX, y: r.minY), NSPoint(x: r.maxX, y: r.maxY)), (NSPoint(x: r.maxX, y: r.maxY), NSPoint(x: lx, y: r.maxY)),
                       (NSPoint(x: lx, y: r.maxY), NSPoint(x: lx, y: ny)), (NSPoint(x: lx, y: ny), NSPoint(x: r.minX, y: ny)),
                       (NSPoint(x: r.minX, y: ny), NSPoint(x: r.minX, y: r.minY)), (NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY))] {
            p.appendArc(from: a, to: b, radius: radius)
        }
        p.close()
        return p
    }

    private func state(_ k: Key, _ index: Int) -> Theme.State {
        let isPressed = pressed == .key(index) && hover == .key(index), isHover = pressed == nil && hover == .key(index)
        var latch = Output.Latch.off, held = false
        if case .key(let usb) = k.action {
            if let m = Modifier.from(usb: usb) { latch = Output.shared.state(m); held = Output.shared.held.contains(m) }
            if usb == KeyMap.capsLockUSB, Output.shared.capsLock { latch = .locked }
        }
        return latch == .locked ? .locked : isPressed || held ? .pressed : latch == .latched ? (isHover ? .latchedHover : .latched) : isHover ? .hover : .normal
    }
    private func draw(_ k: Key, index: Int, _ t: Theme) {
        let (label, dead) = label(k)
        let state = state(k, index)
        let c = t.colors(state, custom: k.color, dead: dead)
        c.edge.setFill(); shape(k, inset: 0, radius: 4 * zoom).fill()
        // Border, then a hairline a fifth darker than the key, then the key itself.
        c.fill.setFill(); shape(k, inset: 2 * zoom, radius: 2 * zoom).fill()
        NSColor(white: 0, alpha: 0.2).setFill()
        let line = shape(k, inset: 2 * zoom, radius: 2 * zoom)
        line.append(shape(k, inset: 2 * zoom + 0.5, radius: max(0, 2 * zoom - 1)))
        line.windingRule = .evenOdd; line.fill()

        var color = c.text
        if case .unsupported = k.action { color = color.withAlphaComponent(0.4) }
        var isSuggestion = false
        if case .suggestion = k.action { isSuggestion = true }
        let scale = isSuggestion ? 1 : settings.keyTextScale
        switch label {
        case .symbol(let name): drawIcon(name, in: screenRect(k.rect), scale: scale, color: color)
        case .text(let s, let second):
            let box = textBox(k)
            // On a very small keyboard only the main label is shown.
            if let second, 12 * zoom * max(1, scale) >= 8 {
                let split = half(box.minX + box.width * 0.4)
                drawText(second, size: 12, scale: scale, in: NSRect(x: box.minX, y: box.minY, width: split - box.minX, height: box.height), margin: 4, alignment: .left, top: true, color)
                drawText(s, size: k.fontSize, scale: scale, in: NSRect(x: split, y: box.minY, width: box.maxX - split, height: box.height), margin: 4, alignment: .right, top: false, color)
            } else {
                if isSuggestion {
                    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: k.fontSize * zoom), .foregroundColor: color]), m = a.size(), r = screenRect(k.rect)
                    a.draw(at: NSPoint(x: r.midX - m.width / 2, y: r.midY - m.height / 2)); return
                }
                drawText(s, size: k.fontSize, scale: scale, in: box, margin: isSuggestion ? 0 : k.text == PanelStore.deleteWord ? 2 : 8, alignment: .center, top: false, color)
            }
        }
    }

    /// Two units inside the key, grown outward to whole pixels.
    private func textBox(_ k: Key) -> NSRect {
        let r = screenRect(k.rect), left = (k.hasNotch && k.rect.height > 60 ? 11 : 2) * zoom, e: CGFloat = 0.0001
        let x0 = ((r.minX + left + e) * 2).rounded(.down) / 2, x1 = ((r.maxX - 2 * zoom - e) * 2).rounded(.up) / 2
        let y0 = ((r.minY + 2 * zoom + e) * 2).rounded(.down) / 2, y1 = ((r.maxY - 2 * zoom - e) * 2).rounded(.up) / 2
        return NSRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Draws text at the largest size that fits, stepping down half a unit at a time like the built-in keyboard.
    private func drawText(_ s: String, size: CGFloat, scale: CGFloat, in box: NSRect, margin: CGFloat, alignment: NSTextAlignment, top: Bool, _ color: NSColor) {
        func points(_ v: CGFloat) -> CGFloat { (v * zoom * 10 + 0.000001).rounded(.down) / 10 }
        func font(_ v: CGFloat) -> NSFont { NSFont.systemFont(ofSize: max(1, points(v))) }
        if scale > 1 {
            // Enlarged text may use the margin that Apple leaves empty, but always stays whole and centered.
            func measure(_ v: CGFloat) -> NSSize { (s as NSString).size(withAttributes: [.font: font(v)]) }
            var v = size * scale
            while v > min(8, size) {
                let m = measure(v)
                if m.width <= box.width - 1, m.height <= max(box.height * 1.22, measure(min(size, v)).height) { break }
                v -= 0.5
            }
            let m = measure(v)
            let x = alignment == .left ? box.minX + 0.5 : alignment == .right ? box.maxX - m.width - 0.5 : box.midX - m.width / 2
            return (s as NSString).draw(at: NSPoint(x: x, y: top ? box.minY : box.midY - m.height / 2), withAttributes: [.font: font(v), .foregroundColor: color])
        }
        let limit = box.width - margin
        var v = size * scale
        while v > min(8, size * scale), (s as NSString).size(withAttributes: [.font: font(v)]).width > limit { v -= 0.5 }
        let cell = NSTextFieldCell(textCell: s)
        cell.font = font(v); cell.textColor = color; cell.alignment = alignment; cell.lineBreakMode = .byClipping; cell.isBordered = false; cell.drawsBackground = false
        let h = cell.cellSize.height, slack = max(0, box.height - h)
        // The cell adds two points of its own on each side.
        cell.draw(withFrame: NSRect(x: box.minX - (limit < box.width - 4 || margin >= 4 ? 0 : 2), y: top ? box.minY : box.minY + (slack / 2).rounded(), width: box.width + (limit < box.width - 4 || margin >= 4 ? 0 : 4), height: h), in: self)
    }
    private func drawSymbol(_ name: String, in r: NSRect, size: CGFloat, weight: NSFont.Weight, color: NSColor) {
        let conf = NSImage.SymbolConfiguration(pointSize: size, weight: weight).applying(.init(paletteColors: name.hasSuffix(".fill") && name.contains("circle") ? [settings[.darkTheme] ? .black : .white, color] : [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) else { return }
        let k = min(1, (r.width - 8 * zoom) / img.size.width)
        let s = NSSize(width: img.size.width * k, height: img.size.height * k)
        img.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    /// Icons as the built-in keyboard shows them: point size to render at, width, and center from the key's top left, all in key units.
    private static let icons: [String: (size: CGFloat, width: CGFloat, x: CGFloat, y: CGFloat)] = [
        "sun.min": (40.274, 21.575, 19.957, 18.699),
        "sun.max": (15.822, 21.575, 19.418, 19.418),
        "rectangle.3.group": (21.575, 25.171, 18.878, 18.968),
        "magnifyingglass": (15.822, 20.856, 19.777, 18.878),
        "mic": (71.918, 17.710, 18.699, 19.238),
        "moon": (14.384, 20.856, 19.508, 18.789),
        "backward": (14.384, 25.621, 20.047, 18.968),
        "playpause": (28.767, 25.801, 19.418, 19.598),
        "forward": (16.541, 25.081, 18.968, 19.328),
        "speaker.slash": (17.260, 19.238, 19.418, 19.328),
        "speaker.wave.1": (43.151, 23.014, 18.699, 19.598),
        "speaker.wave.3": (17.260, 22.834, 18.519, 19.238),
        "list.bullet": (17.979, 19.238, 16.092, 19.328)]
    private func drawIcon(_ name: String, in r: NSRect, scale: CGFloat, color: NSColor) {
        guard let i = Self.icons[name] else { return drawSymbol(name, in: r, size: 18 * zoom * scale, weight: .regular, color: color) }
        let conf = NSImage.SymbolConfiguration(pointSize: i.size * zoom, weight: .regular).applying(.init(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(conf) else { return }
        let ratio = img.size.height / img.size.width
        let w = min(i.width * zoom * scale, r.width - 4 * zoom, (r.height - 4 * zoom) / ratio), h = w * ratio
        img.draw(in: NSRect(x: r.minX + i.x * zoom - w / 2, y: r.minY + i.y * zoom - h / 2, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    // MARK: Mouse
    private func hitKey(_ p: NSPoint) -> Hit? {
        for h in titleButtons where titleButton(h).contains(p) { return h }
        // The built-in keyboard treats return as one big rectangle that starts 5 units left of the visible key (measured in Apple's own view),
        // so the right third of the key beside it presses return.
        if let i = keys.firstIndex(where: { $0.hasNotch }) {
            var r = keys[i].rect; r.origin.x -= 5; r.size.width += 5
            if screenRect(r).contains(p) { return .key(i) }
        }
        for (i, k) in keys.enumerated() where screenRect(k.rect).insetBy(dx: -1, dy: -1).contains(p) && shape(k, inset: 0, radius: 4 * zoom).contains(p) { return .key(i) }
        // A near miss still counts: the gaps between keys belong to the closest key.
        return keys.indices.first { !keys[$0].hasNotch && screenRect(keys[$0].rect).insetBy(dx: -1.5 * zoom, dy: -1.5 * zoom).contains(p) }.map { .key($0) }
    }
    func probe(_ p: NSPoint) { _ = hitKey(p) }
    var highlighted: Key? { if case .key(let i)? = hover, i < keys.count { return keys[i] }; return nil }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    private func setHover(_ h: Hit?) {
        if h != hover { redraw(hover); hover = h; redraw(h) }
        if waiting != nil, highlighted?.isSuggestion != true { showWaiting() }
    }
    override func mouseMoved(with e: NSEvent) { delegate?.activity(); setHover(hitKey(convert(e.locationInWindow, from: nil))) }
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) { setHover(nil) }

    override func mouseDown(with e: NSEvent) { begin(e) }
    /// Opens the options menu at the mouse, unless right-clicks are set to press keys and there is one.
    override func rightMouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if settings[.rightClick], case .key? = hitKey(p) { return begin(e) }
        delegate?.activity(); delegate?.optionsPressed(from: NSRect(origin: p, size: .zero))
    }
    override func mouseDragged(with e: NSEvent) {
        setHover(hitKey(convert(e.locationInWindow, from: nil)))
    }
    override func rightMouseDragged(with e: NSEvent) { if settings[.rightClick] { mouseDragged(with: e) } }
    override func mouseUp(with e: NSEvent) { end(e) }
    override func rightMouseUp(with e: NSEvent) { if settings[.rightClick] { end(e) } }

    private var ignored: (area: NSRect, until: Double)?
    func ignoreClicks(in area: NSRect, until: Double) { ignored = (area, until) }
    func ignores(_ p: NSPoint, now: Double) -> Bool { ignored.map { now < $0.until && $0.area.contains(p) } ?? false }
    private func begin(_ e: NSEvent) {
        delegate?.activity()
        if let w = window, ignores(w.convertPoint(toScreen: e.locationInWindow), now: ProcessInfo.processInfo.systemUptime) { return }
        guard aimedAt(convert(e.locationInWindow, from: nil)) else { return }
        guard let hit = hitKey(convert(e.locationInWindow, from: nil)) else { window?.dragWithMouse(); return }
        redraw(hover); pressed = hit; hover = hit; redraw(hit)
        displayIfNeeded()          // show the press before doing anything else
        if hit == .grip {
            window?.dragWithMouse()
            pressed = nil; redraw(.grip)
            return
        }
        guard case .key(let i) = hit else { return }
        let key = keys[i]
        if case .panelList = key.action { return }
        if case .suggestion(let w) = key.action { clicked = (w, ProcessInfo.processInfo.systemUptime) }
        delegate?.keyPressed(key, repeating: false)
        guard case .key(let usb) = key.action, Modifier.from(usb: usb) == nil, usb != KeyMap.capsLockUSB, KeyMap.functionActions[usb] == nil else { return }
        // Same delay and speed as System Settings > Keyboard.
        let delay = NSEvent.keyRepeatDelay, interval = NSEvent.keyRepeatInterval
        guard delay > 0, delay < 30 else { return }
        schedule(after: delay) { [weak self] in
            self?.repeatTimer = Timer(timeInterval: max(0.02, interval), repeats: true) { _ in self?.delegate?.keyPressed(key, repeating: true) }
            self?.repeatTimer.map { RunLoop.main.add($0, forMode: .common) }
        }
    }
    private func schedule(after d: TimeInterval, _ f: @escaping () -> Void) {
        repeatTimer?.invalidate()
        let t = Timer(timeInterval: d, repeats: false) { _ in f() }
        repeatTimer = t; RunLoop.main.add(t, forMode: .common)
    }
    private func end(_ e: NSEvent) {
        repeatTimer?.invalidate(); repeatTimer = nil
        let hit = hitKey(convert(e.locationInWindow, from: nil)), was = pressed
        redraw(was); redraw(hit); pressed = nil; hover = hit
        guard hit == was, let was else { return }
        switch was {
        case .close: delegate?.closePressed()
        case .minimize: delegate?.minimizePressed()
        case .options: delegate?.optionsPressed(from: titleButton(.options))
        case .grip: break
        case .key(let i): if i < keys.count, case .panelList = keys[i].action { delegate?.panelListPressed(from: screenRect(keys[i].rect)) }
        }
    }
    func cancelPress() { showWaiting(); repeatTimer?.invalidate(); repeatTimer = nil; pressed = nil; hover = nil; needsDisplay = true }

    // MARK: Accessibility (lets Switch Control, Voice Control and VoiceOver use the keys)
    private var elements: [KeyElement] = []      // must be kept alive while assistive apps hold on to them
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Keyboard" }
    override func accessibilityChildren() -> [Any]? {
        elements = keys.map { k in
            let e = KeyElement()
            e.onPress = { [weak self] in self?.delegate?.keyPressed(k, repeating: false) }
            e.setAccessibilityParent(self); e.setAccessibilityRole(.button); e.setAccessibilityLabel(spoken(k))
            e.setAccessibilityFrame(window?.convertToScreen(convert(screenRect(k.rect), to: nil)) ?? .zero)
            return e
        }
        return elements
    }
    private func spoken(_ k: Key) -> String {
        if let n = k.name { return n }
        if case .key(let usb) = k.action { if let n = KeyMap.spokenNames[usb] ?? KeyMap.functionActions[usb]?.name { return n } }
        if case .panelList = k.action { return "Panels" }
        if case .undo = k.action { return "Undo suggestion" }
        if case .typeClipboard = k.action { return isTypingClipboard ? "Stop typing" : "Type clipboard" }
        if case .text(let s, _) = label(k).0 { return s }
        return ""
    }
}
final class KeyElement: NSAccessibilityElement {
    var onPress: () -> Void = {}
    override func accessibilityPerformPress() -> Bool { onPress(); return true }
}
