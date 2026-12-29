import Foundation
@main
enum Probe {
    static func main() {
        print(Hardware.read())
        if let speaker = Speaker.find() {
            print(speaker.uid, "mute and volume controllable:", speaker.controllable)
            let initial = speaker.levels
            guard let silence = Siren(speaker: speaker, silentProbe: true), silence.start() else {
                fatalError("Failed to start the silent probe")
            }
            Thread.sleep(forTimeInterval: 3.5)
            precondition(silence.running, "Queue stopped after the initial three buffers")
            print("Silent audio queue running beyond initial buffers. Speaker levels unchanged:", initial == speaker.levels)
        } else { print("Built-in speakers unavailable") }
    }
}
