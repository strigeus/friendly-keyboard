import AppKit
import CoreAudio

/// Sends brightness, media and volume keys the way Apple's keyboard does, and makes sure volume and brightness really changed.
enum SystemControls {
    enum Media { static let volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 }
    private static let queue = DispatchQueue(label: "system controls", qos: .userInitiated)

    /// Press and release, with the same contents as the events of Apple's keyboard.
    static func events(_ type: Int) -> [CGEvent] {
        [0xA, 0xB].compactMap { state in
            guard let e = CGEvent(source: nil), let kind = CGEventType(rawValue: 14),
                  let subtype = CGEventField(rawValue: 0x53), let data = CGEventField(rawValue: 0x95) else { return nil }
            e.type = kind; e.timestamp = 0
            e.setIntegerValueField(subtype, value: 8)
            e.setIntegerValueField(data, value: Int64((type << 16) | (state << 8)))
            e.flags = CGEventFlags(rawValue: .max)
            return e
        }
    }

    private typealias Post = @convention(c) (Int32, CGEvent, Int32) -> Int32
    private typealias Connection = @convention(c) () -> Int32
    private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    private static let postEvent: Post? = dlsym(skyLight, "SLSPostEvent").map { unsafeBitCast($0, to: Post.self) }
    private static let connection: Connection? = dlsym(skyLight, "SLSMainConnectionID").map { unsafeBitCast($0, to: Connection.self) }
    static var canPostLikeApple: Bool { postEvent != nil && connection != nil }

    static func press(_ type: Int) {
        let events = events(type)
        queue.async {
            let before = value(type)
            for e in events {
                if let postEvent, let connection, postEvent(connection(), e, 0) == 0 { continue }
                e.post(tap: .cghidEventTap)
            }
            guard let before else { return }
            queue.asyncAfter(deadline: .now() + 0.5) {
                if let now = value(type), abs(now - before) < 0.001 { set(type, target(type, before)) }
            }
        }
    }
    static func target(_ type: Int, _ v: Float) -> Float {
        switch type {
        case Media.mute: return v > 0.5 ? 0 : 1
        case Media.volumeUp, Media.brightnessUp: return min(1, v + 1 / 16)
        default: return max(0, v - 1 / 16)
        }
    }

    /// nil where the setting does not exist, for example the volume of many HDMI screens.
    static func value(_ type: Int) -> Float? {
        switch type {
        case Media.volumeUp, Media.volumeDown: return audio(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(0))
        case Media.mute: return audio(kAudioDevicePropertyMute, UInt32(0)).map { Float($0) }
        case Media.brightnessUp, Media.brightnessDown:
            var v: Float = 0
            guard let screen, let getBrightness, getBrightness(screen, &v) == 0 else { return nil }
            return v
        default: return nil
        }
    }
    @discardableResult static func set(_ type: Int, _ v: Float) -> Bool {
        switch type {
        case Media.volumeUp, Media.volumeDown: return setAudio(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, Float32(v))
        case Media.mute: return setAudio(kAudioDevicePropertyMute, UInt32(v))
        case Media.brightnessUp, Media.brightnessDown:
            guard let screen, let setBrightness else { return false }
            return setBrightness(screen, v) == 0
        default: return false
        }
    }

    // MARK: Sound
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static let kAudioHardwareServiceDeviceProperty_VirtualMainVolume: AudioObjectPropertySelector = 0x766D7663   // 'vmvc'
    private static var output: AudioObjectID? {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        var id = AudioObjectID(0), size = UInt32(MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == 0 && id != 0 ? id : nil
    }
    private static func audio<T: BitwiseCopyable>(_ s: AudioObjectPropertySelector, _ start: T) -> T? {
        guard let output else { return nil }
        var a = address(s, kAudioDevicePropertyScopeOutput), v = start, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(output, &a, 0, nil, &size, &v) == 0 ? v : nil
    }
    private static func setAudio<T: BitwiseCopyable>(_ s: AudioObjectPropertySelector, _ new: T) -> Bool {
        guard let output else { return false }
        var a = address(s, kAudioDevicePropertyScopeOutput), v = new
        return AudioObjectSetPropertyData(output, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == 0
    }

    // MARK: Built-in screen
    private static let display = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private static let getBrightness = dlsym(display, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self) }
    private static let setBrightness = dlsym(display, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self) }
    private static var screen: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// Checks everything without changing anything: each setting is set to the value it already has.
    static func report() {
        print("post like Apple:", canPostLikeApple)
        for (name, t) in [("volume", Media.volumeUp), ("mute", Media.mute), ("brightness", Media.brightnessUp)] {
            guard let v = value(t) else { print("\(name): not available"); continue }
            print("\(name): \(v), can be set: \(set(t, v)), afterwards \(value(t) ?? -1)")
        }
    }
}
