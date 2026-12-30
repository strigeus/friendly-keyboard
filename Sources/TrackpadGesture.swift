import Foundation

/// A finger gesture on the trackpad that brings the keyboard up.
enum TrackpadGesture: String, CaseIterable {
    case none = "", fourTap, fiveTap, pinch, spread, threeUp, threeDown
    var name: String {
        switch self {
        case .none: "Off"
        case .fourTap: "Tap with four fingers"
        case .fiveTap: "Tap with five fingers"
        case .pinch: "Pinch with four or five fingers"
        case .spread: "Spread four or five fingers"
        case .threeUp: "Move three fingers up"
        case .threeDown: "Move three fingers down"
        }
    }
    /// What macOS does with the same gesture, as set in System Settings. Then both happen.
    var alsoUsedFor: String? {
        func number(_ key: String, _ domain: String, _ normally: Int) -> Int { (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber)?.intValue ?? normally }
        let pad = "com.apple.AppleMultitouchTrackpad", dock = "com.apple.dock"
        switch self {
        case .threeUp: return number("TrackpadThreeFingerVertSwipeGesture", pad, 2) != 0 && number("showMissionControlGestureEnabled", dock, 1) != 0 ? "Mission Control" : nil
        case .threeDown: return number("TrackpadThreeFingerVertSwipeGesture", pad, 2) != 0 && number("showAppExposeGestureEnabled", dock, 0) != 0 ? "App Exposé" : nil
        case .pinch: return number("TrackpadFiveFingerPinchGesture", pad, 2) != 0 && number("showLaunchpadGestureEnabled", dock, 1) != 0 ? "showing apps" : nil
        case .spread: return number("TrackpadFiveFingerPinchGesture", pad, 2) != 0 && number("showDesktopGestureEnabled", dock, 1) != 0 ? "showing the desktop" : nil
        default: return nil
        }
    }
}

/// Follows the fingers from the first one down until all are up. Positions go from 0 to 1, upward and to the right.
struct GestureWatcher {
    struct Finger { var id: Int32, x: Double, y: Double }
    static let tapTime = 0.45, still = 0.05, swipe = 0.14, pinched = 0.75, spread = 1.35
    private var began = 0.0, most = 0, moved = 0.0, fired = false
    private var from: [Int32: Finger] = [:], firsts: [Int32: Finger] = [:]

    /// True at the moment the gesture is made, once until all fingers have been lifted.
    mutating func sees(_ fingers: [Finger], at now: Double, wanted: TrackpadGesture) -> Bool {
        guard !fingers.isEmpty else {
            defer { most = 0; moved = 0; fired = false; from = [:]; firsts = [:] }
            let count = wanted == .fourTap ? 4 : wanted == .fiveTap ? 5 : 0
            return count > 0 && most == count && !fired && now - began <= Self.tapTime && moved <= Self.still
        }
        if most == 0 { began = now }
        most = max(most, fingers.count)
        for f in fingers { if let a = firsts[f.id] { moved = max(moved, hypot(f.x - a.x, f.y - a.y)) } else { firsts[f.id] = f } }
        // Movement counts from when the last finger came down.
        if Set(from.keys) != Set(fingers.map(\.id)) { from = Dictionary(fingers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }); return false }
        guard !fired else { return false }
        let old = Array(from.values), a = Self.middle(old), b = Self.middle(fingers), dx = b.x - a.x, dy = b.y - a.y
        switch wanted {
        case .threeUp, .threeDown:
            fired = most == 3 && fingers.count == 3 && abs(dy) > 2 * abs(dx) && (wanted == .threeUp ? dy : -dy) >= Self.swipe
        case .pinch, .spread:
            guard fingers.count >= 4, Self.width(old) > 0.02 else { return false }
            let r = Self.width(fingers) / Self.width(old)
            fired = hypot(dx, dy) < 0.15 && (wanted == .pinch ? r <= Self.pinched : r >= Self.spread)
        default: break
        }
        return fired
    }
    private static func middle(_ f: [Finger]) -> (x: Double, y: Double) { (f.map(\.x).reduce(0, +) / Double(f.count), f.map(\.y).reduce(0, +) / Double(f.count)) }
    private static func width(_ f: [Finger]) -> Double { let m = middle(f); return f.map { hypot($0.x - m.x, $0.y - m.y) }.reduce(0, +) / Double(f.count) }
}

/// Reads the fingers from the trackpad that DragRelease has opened.
enum GestureReader {
    static var wanted = TrackpadGesture.none
    static var made: () -> Void = {}
    private static var watcher = GestureWatcher()
    private static let size = 96          // of one finger in the list; its state is at 20, its number at 16, its place at 32 and 36
    static func frame(_ list: UnsafeMutableRawPointer?, _ count: Int32, _ now: Double) {
        guard wanted != .none else { return }
        var fingers: [GestureWatcher.Finger] = []
        if let list, count > 0 {
            for i in 0..<Int(count) {
                let p = list + i * size
                guard [3, 4].contains(p.load(fromByteOffset: 20, as: Int32.self)) else { continue }          // touching, not just near
                fingers.append(.init(id: p.load(fromByteOffset: 16, as: Int32.self), x: Double(p.load(fromByteOffset: 32, as: Float.self)), y: Double(p.load(fromByteOffset: 36, as: Float.self))))
            }
        }
        if watcher.sees(fingers, at: now, wanted: wanted) { DispatchQueue.main.async { made() } }
    }
}
