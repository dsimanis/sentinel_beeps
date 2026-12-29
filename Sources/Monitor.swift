import Foundation
import IOKit
import IOKit.ps

struct Port: Equatable {
    let name: String
    let connected: Bool
    let connections: Int?
}

enum TriggerMode {
    case anyDisconnect
    case externalPowerOnly
}

struct Snapshot: Equatable {
    var ports: [Port]
    var externalPower: Bool?

    func canArm(in mode: TriggerMode) -> Bool {
        externalPower == true || (mode == .anyDisconnect && ports.contains(where: \.connected))
    }

    // Unknown readings are never evidence of a disconnect.
    func loss(since old: Snapshot, mode: TriggerMode) -> String? {
        if mode == .anyDisconnect, let reason = portLoss(since: old) { return reason }
        if old.externalPower == true && externalPower == false {
            return "External power disconnected"
        }
        return nil
    }

    private func portLoss(since old: Snapshot) -> String? {
        for port in ports {
            guard let previous = old.ports.first(where: { $0.name == port.name }),
                  previous.connected else { continue }
            if !port.connected { return "\(port.name) disconnected" }
            if let before = previous.connections, let now = port.connections, now > before {
                return "\(port.name) reconnected after a disconnect"
            }
        }
        return nil
    }

    mutating func merge(_ sample: Snapshot) {
        for port in sample.ports {
            if let i = ports.firstIndex(where: { $0.name == port.name }) {
                ports[i] = port
            } else {
                ports.append(port)
            }
        }
        externalPower = sample.externalPower ?? externalPower
    }
}

struct Detector {
    enum State: Equatable {
        case idle, armed, alarm(String)
    }

    private(set) var state = State.idle
    private var mode = TriggerMode.anyDisconnect
    private var previous = Snapshot(ports: [], externalPower: nil)

    mutating func arm(_ sample: Snapshot, mode: TriggerMode = .anyDisconnect) -> Bool {
        guard state == .idle, sample.canArm(in: mode) else { return false }
        self.mode = mode
        previous = sample
        state = .armed
        return true
    }

    mutating func disarm() { state = .idle }

    mutating func observe(_ sample: Snapshot) -> String? {
        guard state == .armed else { return nil }
        if let reason = sample.loss(since: previous, mode: mode) {
            state = .alarm(reason)
            return reason
        }
        previous.merge(sample)
        return nil
    }
}

enum Hardware {
    private static func property(_ entry: io_registry_entry_t, _ key: String) -> AnyObject? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
    }

    private static func ports() -> [Port] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPort"),
                                           &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result = [Port]()
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            guard let kind = property(entry, "PortTypeDescription") as? String,
                  kind == "USB-C" || kind.hasPrefix("MagSafe"),
                  let number = property(entry, "PortNumber") as? Int,
                  let active = property(entry, "ConnectionActive") as? Bool else { continue }
            let label = kind == "USB-C" ? "USB-C \(number)" : kind
            result.append(Port(name: label, connected: active,
                               connections: property(entry, "ConnectionCount") as? Int))
        }
        return result.sorted {
            if $0.name.first == $1.name.first { return $0.name < $1.name }
            return $0.name.hasPrefix("USB")
        }
    }

    private static func power() -> Bool? {
        // A full battery can stop charging with the cable still plugged in.
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if battery != 0 {
            defer { IOObjectRelease(battery) }
            if let value = property(battery, "ExternalConnected") as? Bool { return value }
        }
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            switch details[kIOPSPowerSourceStateKey] as? String {
            case kIOPSACPowerValue: return true
            case kIOPSBatteryPowerValue: return false
            default: return nil
            }
        }
        return nil
    }

    static func read() -> Snapshot { Snapshot(ports: ports(), externalPower: power()) }
}

final class Monitor {
    private var source: CFRunLoopSource?
    private var timer: Timer?
    var onUpdate: ((Snapshot) -> Void)?

    func start(armed: Bool) {
        if source == nil {
            source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                Unmanaged<Monitor>.fromOpaque(context).takeUnretainedValue().sample()
            }, Unmanaged.passUnretained(self).toOpaque())?.takeRetainedValue()
            if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        }
        timer?.invalidate()
        let timer = Timer(timeInterval: armed ? 0.25 : 2, repeats: true) { [weak self] _ in
            self?.sample()
        }
        timer.tolerance = armed ? 0.025 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func sample() { onUpdate?(Hardware.read()) }

    deinit {
        timer?.invalidate()
        if let source { CFRunLoopSourceInvalidate(source) }
    }
}
