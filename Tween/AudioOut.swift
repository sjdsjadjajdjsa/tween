import AVFoundation
import CoreMedia
import QuartzCore

/// Plays the capture card's sound through the Mac's output, with a delay that cannot grow.
///
/// Two earlier designs failed, and both are worth remembering:
/// - `AVCaptureAudioPreviewOutput` (Apple's preview node) chooses its own buffering. Nothing to measure,
///   nothing to change, and the sound sat behind the picture.
/// - `AVAudioPlayerNode` with a scheduled-buffer queue: whenever the app hiccupped, buffers kept being
///   scheduled faster than they were played, so the queue grew — and with it the delay, permanently.
///
/// This pulls from a fixed-size ring instead. The output asks for exactly the frames the device needs, and
/// the capture side writes into the ring; if the ring is full, the **oldest** frames are dropped. Latency is
/// therefore bounded by the ring size no matter what happens elsewhere in the app, and a hiccup costs a few
/// dropped samples rather than a permanent delay.
final class AudioOut {
    private static let sampleRate = 48_000.0
    private static let ringFrames = 3_840   // 80 ms of stereo: room for jitter, small enough to stay tight
    /// Above this much queued audio (30 ms) the oldest is dropped, back to ~15 ms.
    private static let targetFrames = 1_440

    private let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?

    /// Interleaved stereo: written by the capture queue, read by the audio thread.
    private var ring = [Float](repeating: 0, count: ringFrames * 2)
    private var readIndex = 0
    private var available = 0

    private let ringLock = NSLock()
    private let startLock = NSLock()
    private var started = false
    private var lastAttempt = -1.0
    private var volume: Float = 1

    init() {
        // Plugging in headphones or switching the output device stops the engine on its own. Mark it stopped,
        // so the next buffer from the card starts it again on the new device (otherwise: silence until Reconnect).
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                               queue: nil) { [weak self] _ in
            guard let self else { return }
            self.startLock.lock(); self.started = false; self.lastAttempt = -1; self.startLock.unlock()
        }
    }

    // Diagnostics.
    private var writtenFrames = 0
    private var droppedFrames = 0

    /// Volume of the console's sound, 0...1. Zero is mute.
    func setVolume(_ value: Float) {
        let clamped = max(0, min(1, value))
        ringLock.lock(); volume = clamped; ringLock.unlock()
        // The audio queue may be building the engine's graph right now; never touch it at the same time.
        startLock.lock(); engine.mainMixerNode.outputVolume = clamped; startLock.unlock()
    }

    /// One buffer from the card, in step with the video. Called on the capture session's audio queue.
    func play(_ sample: CMSampleBuffer) {
        guard let pcm = planes(from: sample) else { return }
        ringLock.lock()
        for frame in 0..<pcm.frames {
            if available == Self.ringFrames {
                readIndex = (readIndex + 1) % Self.ringFrames   // drop the oldest: latency wins over continuity
                available -= 1
                droppedFrames += 1
            }
            let write = (readIndex + available) % Self.ringFrames
            ring[write * 2] = pcm.left[frame]
            ring[write * 2 + 1] = pcm.right[frame]
            available += 1
            writtenFrames += 1
        }
        // Keep the queue short: a burst or a hiccup leaves a backlog behind for good, since producer and
        // consumer run at the same rate. Trimming to ~15 ms costs a few dropped samples and keeps the delay flat.
        if available > Self.targetFrames {
            let excess = available - Self.targetFrames / 2
            readIndex = (readIndex + excess) % Self.ringFrames
            available -= excess
            droppedFrames += excess
        }
        ringLock.unlock()
        startIfNeeded()
    }

    func stop() {
        startLock.lock()
        if started { engine.stop(); started = false }
        startLock.unlock()
    }

    /// Diagnostics for live.log: "on/<buffers played>/<queued ms>", plus drops if any.
    var status: String {
        ringLock.lock()
        let queued = Double(available) / Self.sampleRate * 1000
        let written = writtenFrames
        let dropped = droppedFrames
        let up = started
        ringLock.unlock()
        let base = String(format: "%@/%d/%.0fms", up ? "on" : "off", written, queued)
        return dropped > 0 ? base + "/drop\(dropped)" : base
    }

    // MARK: - Engine

    private func startIfNeeded() {
        startLock.lock()
        defer { startLock.unlock() }
        if started { return }
        // If the output cannot be opened, try once a second rather than once per buffer.
        let now = CACurrentMediaTime()
        guard now - lastAttempt > 1 else { return }
        lastAttempt = now
        if source == nil {
            let node = AVAudioSourceNode(format: format) { [weak self] _, _, frames, list in
                self?.render(frames: Int(frames), into: list) ?? noErr
            }
            source = node
            engine.attach(node)
            if #available(macOS 27.0, *) {
                do { try engine.connectNode(node, to: engine.mainMixerNode, format: format) } catch { return }
            } else {
                engine.connect(node, to: engine.mainMixerNode, format: format)
            }
            engine.mainMixerNode.outputVolume = volume
            engine.prepare()
        }
        do {
            try engine.start()
            started = true
        } catch {
            started = false
        }
    }

    /// Audio thread: hand over exactly the frames asked for, silence if the ring has run dry.
    private func render(frames: Int, into list: UnsafeMutablePointer<AudioBufferList>) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard let left = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
        let right = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        ringLock.lock()
        let count = min(frames, available)
        for i in 0..<count {
            let index = ((readIndex + i) % Self.ringFrames) * 2
            left[i] = ring[index]
            right?[i] = ring[index + 1]
        }
        if count < frames {
            for i in count..<frames { left[i] = 0; right?[i] = 0 }
        }
        readIndex = (readIndex + count) % Self.ringFrames
        available -= count
        ringLock.unlock()
        return noErr
    }

    // MARK: - Sample buffer

    /// The capture output delivers Float32, planar, 48 kHz stereo: two planes of `frames` samples.
    private func planes(from sample: CMSampleBuffer) -> (left: [Float], right: [Float], frames: Int)? {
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
        guard source.count >= 2,
              let l = source[0].mData?.assumingMemoryBound(to: Float.self),
              let r = source[1].mData?.assumingMemoryBound(to: Float.self) else { return nil }
        let left = Array(UnsafeBufferPointer(start: l, count: frames))
        let right = Array(UnsafeBufferPointer(start: r, count: frames))
        return (left, right, frames)
    }
}
