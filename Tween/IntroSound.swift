import AVFoundation

/// Sound for the loading screen, made in code (no audio files, so the app stays small):
/// - gather: a soft, airy chord with tiny star-like chimes while the drops drift together
/// - form:   a liquid "bloop" (a drop's pitch rising, like water) when the mark forms
/// - open:   a gentle whoosh as the mark melts open into the picture
/// Everything is built on a background queue, plays through its own small audio engine at Tween's
/// volume (silent when muted), and the engine shuts down once the intro is over.
final class IntroSound {
    enum Cue: CaseIterable { case gather, form, open }

    private let engine = AVAudioEngine()
    private var players: [Cue: AVAudioPlayerNode] = [:]
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private let rate = 48_000.0
    private lazy var format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    private let queue = DispatchQueue(label: "tween.intro-sound", qos: .userInitiated)
    private var running = false
    private var waiting: [Cue] = []

    init(volume: Float) {
        queue.async { [self] in
            buffers[.gather] = buffer(seconds: 2.6, Self.gather)
            buffers[.form] = buffer(seconds: 0.7, Self.droplet)
            buffers[.open] = buffer(seconds: 1.5, Self.whoosh)
            for cue in Cue.allCases {
                let player = AVAudioPlayerNode()
                engine.attach(player)
                engine.connect(player, to: engine.mainMixerNode, format: format)
                players[cue] = player
            }
            engine.mainMixerNode.outputVolume = volume
            do { try engine.start() } catch { return }
            for player in players.values { player.play() }
            running = true
            waiting.forEach(schedule)
            waiting = []
        }
    }

    func play(_ cue: Cue) {
        queue.async { [self] in running ? schedule(cue) : waiting.append(cue) }
    }

    func setVolume(_ volume: Float) {
        queue.async { [self] in engine.mainMixerNode.outputVolume = volume }
    }

    /// Lets the last sound ring out, then turns the engine off.
    func finish() {
        queue.asyncAfter(deadline: .now() + 1.6) { [self] in
            players.values.forEach { $0.stop() }
            engine.stop()
            running = false
        }
    }

    private func schedule(_ cue: Cue) {
        guard let buffer = buffers[cue], let player = players[cue] else { return }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
    }

    private func buffer(seconds: Double, _ make: (Double, Int) -> ([Float], [Float])) -> AVAudioPCMBuffer? {
        let count = Int(seconds * rate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let channels = buf.floatChannelData else { return nil }
        buf.frameLength = AVAudioFrameCount(count)
        let (left, right) = make(rate, count)
        for i in 0..<count {
            channels[0][i] = left[i]
            channels[1][i] = right[i]
        }
        return buf
    }

    // MARK: - The sounds

    /// A soft chord swelling in and out, with a few high chimes like distant stars.
    private static func gather(rate: Double, count: Int) -> ([Float], [Float]) {
        var l = [Float](repeating: 0, count: count), r = l
        let chord: [(Double, Double)] = [(293.66, 0.30), (440.0, 0.24), (587.33, 0.18), (739.99, 0.11), (880.0, 0.08)]
        let length = Double(count) / rate
        for i in 0..<count {
            let t = Double(i) / rate
            let swell = sin(.pi * min(1, t / 0.9) / 2)                               // eases in
            let fade = t > length - 1.0 ? max(0, (length - t) / 1.0) : 1             // eases out
            let shimmer = 1 + 0.12 * sin(2 * .pi * 3.2 * t)
            var a = 0.0, b = 0.0
            for (k, (f, amp)) in chord.enumerated() {
                let detune = 0.35 * Double(k + 1)
                a += amp * sin(2 * .pi * (f - detune) * t)
                b += amp * sin(2 * .pi * (f + detune) * t + 0.4)
            }
            let env = swell * swell * fade * fade * shimmer * 0.16
            l[i] = Float(a * env); r[i] = Float(b * env)
        }
        // Chimes: short, quiet, high notes from a pentatonic scale, scattered left and right.
        var seed: UInt64 = 0x7EE11
        func random() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
        let notes = [1174.66, 1318.51, 1479.98, 1760.0, 1975.53, 2349.32]
        for _ in 0..<11 {
            let start = 0.15 + random() * 1.5
            let f = notes[Int(random() * Double(notes.count)) % notes.count]
            let pan = random()
            let amp = 0.035 + 0.03 * random()
            let first = Int(start * rate)
            for j in 0..<Int(0.9 * rate) where first + j < count {
                let t = Double(j) / rate
                let v = amp * sin(2 * .pi * f * t) * exp(-t / 0.22) * min(1, t / 0.004)
                l[first + j] += Float(v * (1 - pan)); r[first + j] += Float(v * pan)
            }
        }
        return (l, r)
    }

    /// A drop of water: a short tone whose pitch rises quickly, with a soft low body under it.
    private static func droplet(rate: Double, count: Int) -> ([Float], [Float]) {
        var out = [Float](repeating: 0, count: count)
        var phase = 0.0, low = 0.0
        for i in 0..<count {
            let t = Double(i) / rate
            let f = 420 * pow(2.0, min(t, 0.08) / 0.08)                   // 420 → 840 Hz over 80 ms
            phase += 2 * .pi * f / rate
            low += 2 * .pi * 196 / rate
            let attack = min(1, t / 0.003)
            let v = 0.30 * sin(phase) * exp(-t / 0.10) * attack
                  + 0.16 * sin(low) * exp(-t / 0.16) * attack
            out[i] = Float(v)
        }
        return (out, out)
    }

    /// Air rushing outward: filtered noise that opens up and fades, over a low, warm swell.
    private static func whoosh(rate: Double, count: Int) -> ([Float], [Float]) {
        var l = [Float](repeating: 0, count: count), r = l
        var seed: UInt64 = 0xB10B
        func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 30) - 1 }
        var l1 = 0.0, l2 = 0.0, r1 = 0.0, r2 = 0.0, low = 0.0
        let length = Double(count) / rate
        for i in 0..<count {
            let t = Double(i) / rate
            let x = t / length
            let cutoff = 260 * pow(5200 / 260, sin(.pi * min(1, x * 1.15) / 2))  // opens up
            let a = 1 - exp(-2 * .pi * cutoff / rate)
            l1 += a * (noise() - l1); l2 += a * (l1 - l2)
            r1 += a * (noise() - r1); r2 += a * (r1 - r2)
            let env = pow(sin(.pi * min(1, x / 0.42) / 2), 2) * pow(1 - x, 1.6)
            low += 2 * .pi * (110 + 55 * x) / rate
            let body = 0.10 * sin(low) * env
            l[i] = Float(l2 * env * 0.42 + body)
            r[i] = Float(r2 * env * 0.42 + body)
        }
        return (l, r)
    }
}
