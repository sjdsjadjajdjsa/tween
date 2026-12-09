import AVFoundation
import CoreMedia

/// Plays the capture card's sound through the Mac's output.
///
/// `AVCaptureAudioPreviewOutput` (Apple's preview node) decides its own buffering, and there is no way to
/// see or change it — so when the sound sat behind the picture there was nothing to measure or fix.
/// This plays the card's samples itself through an `AVAudioEngine`, which runs at the output device's own
/// buffer size (512 frames, ~11 ms on the USB DAC measured here), on top of the card's input buffering.
///
/// The samples come from the same `AVCaptureAudioDataOutput` the recorder uses, so there is one audio path,
/// not two, and starting a recording no longer reconfigures the capture session at all.
final class AudioOut {
    /// Float32, de-interleaved, 48 kHz stereo: a player node only accepts planar buffers, and this is the
    /// format the capture output is asked for, so a sample buffer copies across plane by plane.
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let lock = NSLock()
    private var running = false
    private var attached = false
    private var connected = false
    private var lastAttempt = -1.0
    private var volume: Float = 1
    /// Diagnostics: buffers handed to the player, and whether the engine is up.
    private var played = 0

    /// Volume of the console's sound, 0...1. Also used for mute (0).
    func setVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        lock.lock(); volume = clamped; lock.unlock()
        player.volume = clamped
    }

    /// Plays one buffer from the card. Called on the capture session's audio queue, in step with the video.
    func play(_ sample: CMSampleBuffer, muted: Bool = false) {
        _ = muted
        guard let buffer = pcmBuffer(from: sample) else { return }
        lock.lock()
        let ready = startIfNeededLocked()
        lock.unlock()
        guard ready else { return }
        player.scheduleBuffer(buffer, completionHandler: nil)
        lock.lock(); played += 1; lock.unlock()
    }

    /// Diagnostics: "on/1234" once buffers are flowing, "off" while the output can't be opened.
    var status: String {
        lock.lock(); defer { lock.unlock() }
        return running ? "on/\(played)" : "off/\(played)"
    }

    /// Stops playback (used when the card goes away).
    func stop() {
        lock.lock()
        if running { engine.stop(); running = false }
        lock.unlock()
    }

    private func startIfNeededLocked() -> Bool {
        if running { return true }
        // If the output can't be opened, don't hammer it once per buffer: try once a second at most.
        let now = CACurrentMediaTime()
        guard now - lastAttempt > 1 else { return false }
        lastAttempt = now
        if !attached {
            engine.attach(player)
            attached = true
        }
        if !connected {
            if #available(macOS 27.0, *) {
                do { try engine.connectNode(player, to: engine.mainMixerNode, format: format) } catch { return false }
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: format)
            }
            connected = true
        }
        engine.prepare()
        do {
            try engine.start()
            player.volume = volume
            if #available(macOS 27.0, *) {
                try player.playAudio()
            } else {
                player.play()
            }
            running = true
        } catch {
            running = false
        }
        return running
    }

    private func pcmBuffer(from sample: CMSampleBuffer) -> AVAudioPCMBuffer? {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0 else { return nil }
        var needed = 0
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &block) == noErr, needed > 0 else { return nil }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &block) == noErr else { return nil }

        let source = UnsafeMutableAudioBufferListPointer(list)
        guard source.count >= 1, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)) else { return nil }
        out.frameLength = AVAudioFrameCount(frames)
        let destination = UnsafeMutableAudioBufferListPointer(out.mutableAudioBufferList)
        if source.count >= 2 {
            // One plane per channel, as asked for: copy each across.
            for channel in 0..<min(source.count, destination.count) {
                guard let from = source[channel].mData, let to = destination[channel].mData else { continue }
                memcpy(to, from, Int(min(source[channel].mDataByteSize, destination[channel].mDataByteSize)))
            }
        } else if let from = source[0].mData, let to = destination[0].mData {
            // Interleaved source: split it into the two planes the player wants.
            let samples = UnsafeBufferPointer(start: from.assumingMemoryBound(to: Float.self), count: frames * 2)
            let left = to.assumingMemoryBound(to: Float.self)
            for i in 0..<frames { left[i] = samples[i * 2] }
            if destination.count > 1, let rightPlane = destination[1].mData {
                let right = rightPlane.assumingMemoryBound(to: Float.self)
                for i in 0..<frames { right[i] = samples[i * 2 + 1] }
            }
        }
        return out
    }
}
