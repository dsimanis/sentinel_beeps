import AudioToolbox
import CoreAudio
import Foundation

private let output = kAudioObjectPropertyScopeOutput
private let global = kAudioObjectPropertyScopeGlobal
private let muteSelector = kAudioDevicePropertyMute
private let volumeSelector = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

private func address(_ selector: UInt32, _ scope: UInt32) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private extension AudioObjectID {
    func read<T>(_ selector: UInt32, _ scope: UInt32, _ initial: T) -> T? {
        var property = address(selector, scope)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &result) {
            AudioObjectGetPropertyData(self, &property, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? result : nil
    }

    func string(_ selector: UInt32) -> String? {
        let ref = read(selector, global, Optional<Unmanaged<CFString>>.none)
        return ref.flatMap { $0 }?.takeRetainedValue() as String?
    }

    func writable(_ selector: UInt32) -> Bool {
        var property = address(selector, output)
        var result: DarwinBoolean = false
        return AudioObjectIsPropertySettable(self, &property, &result) == noErr && result.boolValue
    }

    func write<T>(_ selector: UInt32, _ value: T) -> Bool {
        var property = address(selector, output)
        return withUnsafeBytes(of: value) {
            AudioObjectSetPropertyData(self, &property, 0, nil, UInt32($0.count), $0.baseAddress!) == noErr
        }
    }
}

struct Levels: Equatable {
    var muted: UInt32
    var volume: Float

    func protected(minimum: Float) -> Levels {
        Levels(muted: 0, volume: max(volume, minimum))
    }
}

struct Speaker {
    let id: AudioObjectID
    let uid: String

    static func find() -> Speaker? {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyDevices, global)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return nil }
        var devices = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.stride)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &devices) == noErr else { return nil }
        for device in devices {
            guard device.read(kAudioDevicePropertyTransportType, global, UInt32(0)) == kAudioDeviceTransportTypeBuiltIn,
                  let uid = device.string(kAudioDevicePropertyDeviceUID),
                  uid.localizedCaseInsensitiveContains("speaker") ||
                    device.string(kAudioObjectPropertyName)?.localizedCaseInsensitiveContains("speaker") == true
            else { continue }
            return Speaker(id: device, uid: uid)
        }
        return nil
    }

    var controllable: Bool { id.writable(muteSelector) && id.writable(volumeSelector) && levels != nil }

    var levels: Levels? {
        guard let muted = id.read(muteSelector, output, UInt32(0)),
              let volume = id.read(volumeSelector, output, Float(0)) else { return nil }
        return Levels(muted: muted, volume: volume)
    }

    func apply(_ target: Levels, current: Levels?) -> Bool {
        var ok = true
        if current?.volume != target.volume { ok = id.write(volumeSelector, target.volume) }
        if current?.muted != target.muted { ok = id.write(muteSelector, target.muted) && ok }
        return ok
    }

    func listen(on queue: DispatchQueue, block: @escaping AudioObjectPropertyListenerBlock, enable: Bool) {
        for selector in [muteSelector, volumeSelector] {
            var property = address(selector, output)
            if enable {
                AudioObjectAddPropertyListenerBlock(id, &property, queue, block)
            } else {
                AudioObjectRemovePropertyListenerBlock(id, &property, queue, block)
            }
        }
    }
}
