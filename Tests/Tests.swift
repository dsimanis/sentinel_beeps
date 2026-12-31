import Foundation

@main
enum Tests {
    static func main() throws {
        var count = 0
        func check(_ condition: Bool, _ name: String) {
            guard condition else { fatalError("Failed: \(name)") }
            count += 1
            print("PASS", name)
        }
        func sample(usb: Bool = false, mag: Bool = false, ac: Bool? = false, generation: Int = 1) -> Snapshot {
            Snapshot(ports: [
                Port(name: "USB-C 1", connected: usb, connections: generation),
                Port(name: "MagSafe 3", connected: mag, connections: nil)
            ], externalPower: ac)
        }
        let empty = sample()
        let power = sample(usb: true, ac: true)
        let both = sample(usb: true, mag: true, ac: true)
        let unknown = Snapshot(ports: [], externalPower: nil)
        var detector = Detector()
        check(detector.observe(power) == nil && detector.observe(empty) == nil, "idle ignores removal")
        check(!detector.arm(empty) && !detector.arm(unknown), "no arming with no cable")
        check(detector.arm(both), "arm with both cables")
        check(detector.observe(both) == nil, "steady signal")
        check(detector.observe(unknown) == nil, "unknown data is not a disconnect")
        check(detector.observe(power) == "MagSafe 3 disconnected", "MagSafe loss on AC after unknown sample")
        check(detector.observe(empty) == nil && detector.observe(both) == nil, "latch one incident")
        check(!detector.arm(power), "cannot override alarm")
        detector.disarm()
        check(detector.arm(power), "rearm")
        check(detector.observe(both) == nil, "attach another cable after arming")
        check(detector.observe(sample(mag: true, ac: true)) == "USB-C 1 disconnected", "USB-C loss with MagSafe still present")
        detector.disarm()
        check(detector.arm(sample(usb: true)), "USB-C data only")
        check(detector.observe(sample(usb: true, generation: 2)) != nil, "rapid unplug and replug")
        detector.disarm()
        check(detector.arm(Snapshot(ports: [], externalPower: true)), "power fallback")
        check(detector.observe(unknown) == nil && detector.observe(empty) == "External power disconnected",
              "power loss without port telemetry")
        detector.disarm()
        check(detector.arm(power) && detector.observe(both) == nil &&
              detector.observe(power) == "MagSafe 3 disconnected", "monitor newly connected port")
        detector.disarm()
        check(detector.arm(power) && detector.observe(empty) == "USB-C 1 disconnected", "prefer known port when AC also lost")
        detector.disarm()
        let magPower = sample(mag: true, ac: true)
        let powerLoss = "External power disconnected"
        check(!detector.arm(sample(usb: true), mode: .externalPowerOnly), "power-only requires external power")
        check(!detector.arm(sample(mag: true, ac: nil), mode: .externalPowerOnly), "unknown power cannot arm power-only")
        check(detector.arm(both, mode: .externalPowerOnly), "power-only arms with AC")
        check(detector.observe(magPower) == nil, "ignore USB-C removal while MagSafe supplies power")
        check(detector.observe(both) == nil && detector.observe(power) == nil,
              "ignore MagSafe removal while USB-C supplies power")
        check(detector.observe(sample(usb: true, ac: true, generation: 2)) == nil,
              "ignore rapid reconnect with steady power")
        check(detector.observe(unknown) == nil && detector.observe(sample(usb: true, ac: false)) == powerLoss,
              "wall power failure with cable still attached after a missing reading")
        check(detector.observe(power) == nil && detector.observe(empty) == nil && detector.state == .alarm(powerLoss),
              "power restoration and loss do not repeat the alarm")
        detector.disarm()
        check(detector.arm(magPower, mode: .externalPowerOnly) && detector.observe(empty) == powerLoss,
              "MagSafe removal with simultaneous AC loss")
        detector.disarm()
        check(detector.arm(power, mode: .externalPowerOnly) && detector.observe(sample(ac: true)) == nil &&
              detector.observe(empty) == powerLoss, "AC reading lags behind charger removal")
        detector.disarm()
        check(detector.arm(Snapshot(ports: [], externalPower: true), mode: .externalPowerOnly) &&
              detector.observe(empty) == powerLoss, "power-only works without port telemetry")
        detector.disarm()
        check(detector.arm(both, mode: .anyDisconnect) && detector.observe(magPower) == "USB-C 1 disconnected",
              "switch back to any disconnect")

        check(Messages.handle(" +1 (202) 555-0123 ") == "+12025550123", "normalize phone")
        check(Messages.handle("test+alarm@example.org") == "test+alarm@example.org", "email")
        check(["", "+", "555-0100", "x@x", "a@b.com\nabc", "abc\"test"].allSatisfy { Messages.handle($0) == nil },
              "reject invalid addresses")
        let muted = Levels(muted: 1, volume: 0)
        let alarm = muted.protected(minimum: 0.85)
        check(alarm == Levels(muted: 0, volume: 0.85), "override mute and zero volume")
        check(Levels(muted: 1, volume: 1).protected(minimum: 0.85) == Levels(muted: 0, volume: 1),
              "preserve louder levels")
        check(alarm.protected(minimum: 0.85) == alarm, "steady volume")
        let pcm = Siren.samples()
        check(pcm.count == 96000 && pcm.first == 0 && pcm.last == 0, "stereo loop format")
        check(pcm.allSatisfy { abs($0) < 0.6 } && pcm.contains { $0 > 0.55 }, "non-silent bounded waveform")
        try ReplyTests.run(check)
        print("\(count) tests passed")
    }
}
