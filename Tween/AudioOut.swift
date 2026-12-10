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
    /// 80 ms for jitter plus up to 80 ms of lip-sync hold: 61 KB, and the backlog stays bounded either way.
    private static let ringFrames = 7_680
    /// Above this much queued audio (30 ms, on top of the lip-sync hold) the oldest is dropped, back to ~15 ms.
    private static let targetFrames = 1_440
    /// The most lip sync will ever hold the sound back.
    static let maxHoldMs = 80.0
    /// While the hold moves, the sound plays 1 % slow or fast: 10 ms of hold per second, no gap and no jump.
    private static let holdRate = 0.01

    private let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?

    /// Interleaved stereo: written by the capture queue, read by the audio thread.
    private var ring = [Float](repeating: 0, count: ringFrames * 2)
    private var readIndex = 0
    private var available = 0
    /// Where between `readIndex` and the next frame the reader is (0..<1); only off zero after the hold moved.
    private var readFraction = 0.0
    /// Frames deliberately held back for lip sync, and where that is heading. The hold is pure accounting:
    /// the reader ran slow until the backlog grew by exactly this much, so trimming leaves it alone.
    private var holdFrames = 0.0
    private var holdTarget = 0.0
    /// The backlog the ring settles at by itself (without the hold), smoothed, in frames.
    private var naturalBacklog = 0.0
    /// The output device's own delay, read when the engine starts.
    private var deviceLatencyMs = 0.0

    private let ringLock = NSLock()
    private let startLock = NSLock()
    private var started = false
    private var lastAttempt = -1.0
    private var volume: Float = 1
    private var nightMode = false
    private var nightStrength = NightStrength.medium
    /// Lip sync fine-tune, added to the measured hold (positive = the sound later).
    private var holdOffsetMs = 0.0
    /// Audio thread only.
    private var shaper = SoundShaper(sampleRate: Float(sampleRate))
    /// Sound look + Dialogue boost (EQ), before volume and night mode.
    private var tone = SoundTone(sampleRate: Float(sampleRate))
    private var toneSetting = SoundTone.Setting()
    /// Capture audio queue only: reused scratch header for CMSampleBuffer's AudioBufferList (zero allocs/packet).
    private var ablScratch: UnsafeMutableRawPointer?
    private var ablCapacity = 0

    deinit {
        ablScratch?.deallocate()
    }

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

    /// Volume of the console's sound, 0...2 (above 1 is boost, with soft peaks). Zero is mute. Applied in
    /// `render`, eased so a slider drag cannot click; the mixer stays at 1.
    func setVolume(_ value: Float) {
        let clamped = max(0, min(2, value))
        ringLock.lock(); volume = clamped; ringLock.unlock()
    }

    /// Night mode: a light compressor (loud down, quiet up), no lookahead, no extra buffering.
    func setNightMode(_ on: Bool, strength: NightStrength = .medium) {
        ringLock.lock(); nightMode = on; nightStrength = strength; ringLock.unlock()
    }

    /// Sound look ("off", "clear", "bass", "footsteps") and Dialogue boost ("off", "low", "medium", "high").
    func setTone(look: String, dialogue: String) {
        let setting = SoundTone.setting(look: look, dialogue: dialogue, rate: Float(Self.sampleRate))
        ringLock.lock(); toneSetting = setting; ringLock.unlock()
    }

    /// Lip sync fine-tune in ms, for a TV or headphones with their own delay. Positive holds the sound longer.
    func setLipSyncOffset(_ ms: Double) {
        ringLock.lock(); holdOffsetMs = ms; ringLock.unlock()
    }

    /// Lip sync: hold the sound back so it leaves the Mac when the picture does. `pictureMs` is the picture's
    /// measured delay (arrival → screen); nil turns it off. Called about four times a second.
    func setPictureDelay(_ pictureMs: Double?) {
        ringLock.lock()
        let ownMs = naturalBacklog / Self.sampleRate * 1000 + deviceLatencyMs
        let wantMs = pictureMs.map { Self.lipSyncHoldMs(pictureMs: $0, soundMs: ownMs, offsetMs: holdOffsetMs) } ?? 0
        let currentMs = holdTarget / Self.sampleRate * 1000
        // Picture delay wobbles a few ms; only move the hold for a real change, so the rate stays at 1.
        if wantMs == 0 || abs(wantMs - currentMs) >= 3 {
            holdTarget = (wantMs * Self.sampleRate / 1000).rounded()
        }
        ringLock.unlock()
    }

    /// The lip-sync hold right now, in ms (it eases toward its target).
    var holdMs: Double {
        ringLock.lock(); defer { ringLock.unlock() }
        return holdFrames / Self.sampleRate * 1000
    }

    /// How long to hold the sound: what the picture takes beyond what the sound already takes, in 0...80 ms.
    static func lipSyncHoldMs(pictureMs: Double, soundMs: Double, offsetMs: Double = 0) -> Double {
        guard pictureMs.isFinite, soundMs.isFinite else { return 0 }
        let offset = offsetMs.isFinite ? offsetMs : 0
        return max(0, min(maxHoldMs, pictureMs - soundMs + offset))
    }

    /// One buffer from the card, in step with the video. Called on the capture session's audio queue.
    func play(_ sample: CMSampleBuffer) {
        let handled = withPlanes(from: sample) { left, right, frames in
            ringLock.lock()
            // If this packet would overflow the ring, drop the oldest frames in one step (latency wins).
            let overflow = available + frames - Self.ringFrames
            if overflow > 0 {
                let drop = min(overflow, available)
                readIndex = (readIndex + drop) % Self.ringFrames
                available -= drop
                droppedFrames += drop
            }
            let start = max(0, frames - Self.ringFrames)
            let count = frames - start
            var write = (readIndex + available) % Self.ringFrames
            ring.withUnsafeMutableBufferPointer { dst in
                for i in start..<frames {
                    let pos = write &* 2
                    dst[pos] = left[i]
                    dst[pos &+ 1] = right[i]
                    write &+= 1
                    if write == Self.ringFrames { write = 0 }
                }
            }
            available += count
            writtenFrames += count
            // Keep the queue short: a burst or a hiccup leaves a backlog behind for good, since producer and
            // consumer run at the same rate. Trimming to ~15 ms costs a few dropped samples and keeps the delay flat.
            let held = Int(holdFrames)
            if available > held + Self.targetFrames {
                let excess = available - held - Self.targetFrames / 2
                readIndex = (readIndex + excess) % Self.ringFrames
                available -= excess
                droppedFrames += excess
            }
            ringLock.unlock()
        }
        if handled { startIfNeeded() }
    }

    func stop() {
        startLock.lock()
        if started { engine.stop(); started = false }
        startLock.unlock()
    }

    /// Diagnostics for live.log: "on/<frames written>/<queued ms>", plus the lip-sync hold and drops if any.
    var status: String {
        ringLock.lock()
        let queued = (Double(available) - holdFrames) / Self.sampleRate * 1000
        let hold = holdFrames / Self.sampleRate * 1000
        let written = writtenFrames
        let dropped = droppedFrames
        let up = started
        ringLock.unlock()
        // queued = the ring's own backlog, as before; hold = lip sync on top of it.
        var base = String(format: "%@/%d/%.0fms", up ? "on" : "off", written, queued)
        if hold >= 0.5 { base += String(format: "/hold%.0fms", hold) }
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
            engine.mainMixerNode.outputVolume = 1   // volume is applied in render
            engine.prepare()
        }
        do {
            try engine.start()
            started = true
            let latency = engine.outputNode.presentationLatency * 1000
            ringLock.lock(); deviceLatencyMs = latency.isFinite ? max(0, min(50, latency)) : 0; ringLock.unlock()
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
        var filled = 0
        if holdFrames == holdTarget && readFraction == 0 {
            // The usual path, unchanged: a straight copy.
            filled = min(frames, available)
            for i in 0..<filled {
                let index = ((readIndex + i) % Self.ringFrames) * 2
                left[i] = ring[index]
                right?[i] = ring[index + 1]
            }
            readIndex = (readIndex + filled) % Self.ringFrames
            available -= filled
        } else {
            // The hold is moving: read 1 % slow (hold grows) or fast (it shrinks), between samples.
            while filled < frames && available >= 2 {
                let step: Double
                if holdFrames < holdTarget {
                    step = 1 - Self.holdRate; holdFrames = min(holdTarget, holdFrames + Self.holdRate)
                } else if holdFrames > holdTarget {
                    step = 1 + Self.holdRate; holdFrames = max(holdTarget, holdFrames - Self.holdRate)
                } else {
                    step = 1
                }
                let a = (readIndex % Self.ringFrames) * 2, b = ((readIndex + 1) % Self.ringFrames) * 2
                let t = Float(readFraction)
                left[filled] = ring[a] + (ring[b] - ring[a]) * t
                right?[filled] = ring[a + 1] + (ring[b + 1] - ring[a + 1]) * t
                filled += 1
                readFraction += step
                while readFraction >= 1 {
                    readFraction -= 1
                    readIndex = (readIndex + 1) % Self.ringFrames
                    available -= 1
                }
            }
            // Back on whole frames once the hold has arrived, so the straight copy takes over again.
            if holdFrames == holdTarget && readFraction != 0 {
                if readFraction >= 0.5 && available >= 1 {
                    readIndex = (readIndex + 1) % Self.ringFrames
                    available -= 1
                }
                readFraction = 0
            }
        }
        if filled < frames {
            for i in filled..<frames { left[i] = 0; right?[i] = 0 }
        }
        // A stall in the card's sound eats into the hold; count only what is really there, and let the
        // slow-read path build it back up (1 % at a time) instead of a gap.
        if Double(available) < holdFrames { holdFrames = Double(available).rounded(.down) }
        // Smoothed over ~1 s of callbacks: what the ring holds by itself, for the lip-sync sum.
        naturalBacklog += (max(0, Double(available) - holdFrames) - naturalBacklog) * 0.01
        let gain = volume, night = nightMode, strength = nightStrength
        let wantedTone = toneSetting
        ringLock.unlock()
        tone.want(wantedTone)
        tone.process(left: left, right: right, count: frames)
        shaper.process(left: left, right: right, count: frames, gain: gain, night: night, strength: strength)
        return noErr
    }

    // MARK: - Sample buffer

    /// The capture output delivers Float32, planar, 48 kHz stereo: two planes of `frames` samples.
    /// Reads directly from the retained block buffer using a reused header buffer (no heap allocations per packet).
    private func withPlanes(from sample: CMSampleBuffer,
                            _ body: (UnsafePointer<Float>, UnsafePointer<Float>, Int) -> Void) -> Bool {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0 else { return false }
        var needed = 0
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &block) == noErr, needed > 0 else { return false }

        if needed > ablCapacity {
            ablScratch?.deallocate()
            ablScratch = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
            ablCapacity = needed
        }
        guard let raw = ablScratch else { return false }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sample, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &block) == noErr else { return false }

        let source = UnsafeMutableAudioBufferListPointer(list)
        guard source.count >= 2,
              let l = source[0].mData?.assumingMemoryBound(to: Float.self),
              let r = source[1].mData?.assumingMemoryBound(to: Float.self) else { return false }
        body(l, r, frames)
        withExtendedLifetime(block) {}
        return true
    }
}

/// Volume, boost and night mode, sample by sample on the audio thread. No lookahead and no buffer: each
/// sample goes out in the same callback it came in. At 100 % or less with night mode off it is a plain multiply.
struct SoundShaper {
    /// The volume actually applied, eased toward the slider (~10 ms) so moving it never clicks.
    private(set) var appliedGain: Float = 1
    /// Night mode's level detector (dB) and the gain it applies (dB), each eased.
    private var level: Float = -120
    private var nightGainDb: Float = 0
    private let gainEase: Float, attack: Float, release: Float, nightEase: Float

    init(sampleRate: Float) {
        gainEase = 1 - exp(-1 / (0.010 * sampleRate))
        attack = 1 - exp(-1 / (0.005 * sampleRate))       // catches an explosion in ~5 ms
        release = 1 - exp(-1 / (0.200 * sampleRate))      // lets go over ~200 ms, so speech doesn't pump
        nightEase = 1 - exp(-1 / (0.050 * sampleRate))    // turning night mode on or off fades over ~50 ms
    }

    // Night mode, Medium: above -30 dB, 3:1; then +8 dB back. Speech at -30 comes up 8 dB, a full-scale blast
    // goes down ~12 dB. The soft clip catches what the detector is too slow for.
    static let nightThresholdDb: Float = -30, nightRatio: Float = 3, nightMakeupDb: Float = 8

    /// Night mode's gain in dB for a signal at `levelDb`.
    static func nightGainDb(levelDb: Float, strength: NightStrength = .medium) -> Float {
        let c = strength.curve
        let over = max(0, levelDb - c.thresholdDb)
        return c.makeupDb - over * (1 - 1 / c.ratio)
    }

    /// Below 0.8 a sample passes untouched; above, it bends smoothly toward 1 and never reaches it, so
    /// boosted peaks are rounded instead of squared off (which is what crackles).
    static func softClip(_ x: Float) -> Float {
        let knee: Float = 0.8
        let a = abs(x)
        guard a > knee else { return x }
        let shaped = knee + (1 - knee) * tanh((a - knee) / (1 - knee))
        return x < 0 ? -shaped : shaped
    }

    mutating func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, count: Int,
                          gain target: Float, night: Bool, strength: NightStrength = .medium) {
        // The usual case costs nothing: settled at 100 %, no night mode, nothing to ease.
        if !night && nightGainDb == 0 && appliedGain == target && target == 1 { return }
        for i in 0..<count {
            appliedGain += (target - appliedGain) * gainEase
            if abs(appliedGain - target) < 1e-5 { appliedGain = target }
            var l = left[i], r = right?[i] ?? l
            var g = appliedGain
            if night || nightGainDb != 0 {
                let peak = max(abs(l), abs(r))
                let db = peak > 1e-6 ? 20 * log10(peak) : -120
                level += (db - level) * (db > level ? attack : release)
                let want: Float = night ? Self.nightGainDb(levelDb: level, strength: strength) : 0
                nightGainDb += (want - nightGainDb) * nightEase
                if !night && abs(nightGainDb) < 0.01 { nightGainDb = 0 }
                g *= pow(10, nightGainDb / 20)
            }
            l *= g; r *= g
            if g > 1 { l = Self.softClip(l); r = Self.softClip(r) }
            left[i] = l
            right?[i] = r
        }
    }
}

/// How hard night mode works. Medium is the original curve.
enum NightStrength: String, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    /// Low: a blast comes down ~7 dB, quiet up 5. Medium: ~12 and 8. High: ~15 and 12.
    var curve: (thresholdDb: Float, ratio: Float, makeupDb: Float) {
        switch self {
        case .low: return (-24, 2, 5)
        case .medium: return (SoundShaper.nightThresholdDb, SoundShaper.nightRatio, SoundShaper.nightMakeupDb)
        case .high: return (-36, 4, 12)
        }
    }
}

/// How much deband noise: Medium is the original one least-significant bit.
enum DebandStrength: String, CaseIterable, Identifiable {
    case low, medium, high
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// The shader's dither amount, in 8-bit steps.
    var dither: Float {
        switch self {
        case .low: return 0.5
        case .medium: return 1
        case .high: return 1.5
        }
    }
}
