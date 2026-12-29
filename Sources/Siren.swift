import AudioToolbox
import Foundation

// Each buffer contains one complete cycle so the callback only has to requeue it.
final class Siren {
    private var queue: AudioQueueRef?

    static func samples() -> [Float] {
        let rate = 48_000
        var result = [Float]()
        result.reserveCapacity(rate * 2)
        for frame in 0..<rate {
            let index = frame % (rate / 2)
            let hz = frame < rate / 2 ? 880.0 : 1280.0
            let envelope = min(1, Double(min(index, rate / 2 - index - 1)) / 480)
            let sample = Float(0.58 * envelope * sin(Double(index) * 2 * .pi * hz / Double(rate)))
            result.append(sample)
            result.append(sample)
        }
        return result
    }

    init?(speaker: Speaker, silentProbe: Bool = false) {
        var format = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        guard AudioQueueNewOutput(&format, { _, queue, buffer in
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }, nil, nil, nil, 0, &queue) == noErr, let queue else { return nil }

        // Bind directly to the speakers, leaving the user's default route alone.
        let route = withExtendedLifetime(speaker.uid as CFString) { uid in
            var pointer = Unmanaged.passUnretained(uid).toOpaque()
            return AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, &pointer,
                                         UInt32(MemoryLayout.size(ofValue: pointer)))
        }
        guard route == noErr else { return nil }
        let pcm = silentProbe ? [Float](repeating: 0, count: 96_000) : Self.samples()
        let bytes = UInt32(pcm.count * MemoryLayout<Float>.stride)
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            guard AudioQueueAllocateBuffer(queue, bytes, &buffer) == noErr, let buffer else { return nil }
            pcm.withUnsafeBytes { buffer.pointee.mAudioData.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            buffer.pointee.mAudioDataByteSize = bytes
            guard AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr else { return nil }
        }
    }

    func start() -> Bool {
        guard let queue else { return false }
        return AudioQueueStart(queue, nil) == noErr
    }

    var running: Bool {
        var playing: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: playing))
        guard let queue else { return false }
        return AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &playing, &size) == noErr && playing != 0
    }

    deinit {
        if let queue {
            AudioQueueStop(queue, true)
            AudioQueueDispose(queue, true)
        }
    }
}

// All mutable playback state lives on one queue, independent of the UI and Messages.
final class AlarmAudio {
    private let work = DispatchQueue(label: "Sentinel.audio", qos: .userInitiated)
    private var speaker: Speaker?
    private var original: Levels?
    private var siren: Siren?
    private var watchdog: DispatchSourceTimer?
    private var onStatus: ((String?) -> Void)?
    private var error: String?
    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.enforce()
    }

    func start(onStatus: @escaping (String?) -> Void) {
        work.async { [self] in
            guard self.watchdog == nil else { return }
            self.onStatus = onStatus
            let timer = DispatchSource.makeTimerSource(queue: self.work)
            self.watchdog = timer
            timer.schedule(deadline: .now(), repeating: .milliseconds(250))
            timer.setEventHandler { [weak self] in self?.check() }
            timer.resume()
        }
    }

    private func report(_ message: String?) {
        guard error != message else { return }
        error = message
        if let callback = onStatus { DispatchQueue.main.async { callback(message) } }
    }

    private func check() {
        guard watchdog != nil else { return }
        if speaker?.levels == nil {
            speaker?.listen(on: work, block: listener, enable: false)
            speaker = nil
            siren = nil
            guard let device = Speaker.find(), let initial = device.levels else {
                report("Speakers unavailable. Retrying…")
                return
            }
            if original == nil { original = initial }
            speaker = device
            device.listen(on: work, block: listener, enable: true)
        }
        guard let speaker else { return }
        if siren?.running != true {
            siren = nil
            guard let player = Siren(speaker: speaker), player.start() else {
                report("Couldn’t start the siren. Retrying…")
                return
            }
            siren = player
        }
        enforce()
    }

    private func enforce() {
        guard watchdog != nil, siren != nil, let speaker, let levels = speaker.levels else { return }
        let success = speaker.apply(levels.protected(minimum: 0.85), current: levels)
        report(success ? nil : "Couldn’t restore speaker volume. Retrying…")
    }

    func stop() -> Bool {
        work.sync {
            watchdog?.cancel()
            watchdog = nil
            speaker?.listen(on: work, block: listener, enable: false)
            siren = nil
            var restored = true
            if let original {
                restored = (Speaker.find() ?? speaker)?.apply(original, current: nil) == true
            }
            original = nil
            speaker = nil
            error = nil
            onStatus = nil
            return restored
        }
    }
}
