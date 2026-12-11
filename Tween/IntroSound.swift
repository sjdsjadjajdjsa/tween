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

/// The tutorial's button sounds, made in code like the intro's: a soft water bubble on every press.
/// Next climbs a step up a pentatonic scale each page, Back drops back down, and Get Started is two bubbles
/// a fifth apart with a little shimmer. Its own small engine lives only while the tutorial is up, so it is
/// warm when a button is pressed and gone the moment the tour closes. Follows Tween's volume and mute and the
/// "Intro and tutorial sounds" setting.
final class TutorialSound {
    enum Cue: Hashable { case next(Int), back(Int), done, skip }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private let rate = 48_000.0
    private lazy var format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
    private let queue = DispatchQueue(label: "tween.tutorial-sound", qos: .userInitiated)
    private var running = false

    /// A–C♯–E–F♯–A: each Next lands one note higher.
    static let scale: [Double] = [440, 554.37, 659.25, 739.99, 880]

    init?(volume: Float) {
        guard volume > 0 else { return nil }
        queue.async { [self] in
            for i in 0..<Self.scale.count {
                buffers[.next(i)] = buffer { Self.bubble(rate: $0, count: $1, pitch: Self.scale[i], rising: true) }
                buffers[.back(i)] = buffer { Self.bubble(rate: $0, count: $1, pitch: Self.scale[i] * 0.84, rising: false) }
            }
            buffers[.done] = buffer(seconds: 0.9) { Self.finale(rate: $0, count: $1) }
            buffers[.skip] = buffer { Self.bubble(rate: $0, count: $1, pitch: 330, rising: false) }
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = volume
            do { try engine.start() } catch { return }
            player.play()
            running = true
        }
    }

    /// Settings key for the shared switch with the intro's sounds.
    static var enabled: Bool { UserDefaults.standard.bool(forKey: SettingKey.introSounds) }

    /// Tween's own volume (0...1 here; the boost above 100 % is for the game's sound), silent when muted.
    static var currentVolume: Float {
        let d = UserDefaults.standard
        return d.bool(forKey: "muted") ? 0 : Float(min(1, max(0, d.double(forKey: "volume"))))
    }

    func play(_ cue: Cue) {
        queue.async { [self] in
            guard running, let buf = buffers[cue] else { return }
            player.scheduleBuffer(buf, at: nil, options: .interrupts)
        }
    }

    /// Lets the last bubble ring out, then turns the engine off.
    func finish() {
        queue.asyncAfter(deadline: .now() + 1.0) { [self] in
            player.stop()
            engine.stop()
            running = false
        }
    }

    private func buffer(seconds: Double = 0.4, _ make: (Double, Int) -> ([Float], [Float])) -> AVAudioPCMBuffer? {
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

    /// One bubble: a sine whose pitch glides (up like a bubble surfacing, or down for Back), a 2 ms soft
    /// attack, a quick ~55 ms decay and a faint airy tick at the very start so it feels tactile, not beepy.
    static func bubble(rate: Double, count: Int, pitch: Double, rising: Bool, gain: Double = 0.34,
                       pan: Double = 0) -> ([Float], [Float]) {
        var l = [Float](repeating: 0, count: count), r = l
        var phase = 0.0, seed: UInt64 = 0x7ea1
        func noise() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 30) - 1 }
        var tickLP = 0.0
        for i in 0..<count {
            let t = Double(i) / rate
            let glide = rising ? 1 + 0.9 * min(t, 0.05) / 0.05 : 1.25 - 0.25 * min(t, 0.06) / 0.06
            phase += 2 * .pi * pitch * glide / rate
            let attack = min(1, t / 0.002)
            var v = sin(phase) * exp(-t / 0.055) * attack
            v += 0.35 * sin(2 * phase) * exp(-t / 0.025) * attack      // a touch of brightness on the front
            tickLP += 0.35 * (noise() - tickLP)
            v += 0.5 * tickLP * exp(-t / 0.0015)                       // the tactile tick
            let s = gain * v
            l[i] = Float(s * (1 - max(0, pan)))
            r[i] = Float(s * (1 + min(0, pan)))
        }
        return (l, r)
    }

    /// Get Started: two bubbles a fifth apart, the second slightly right, with a soft high shimmer.
    static func finale(rate: Double, count: Int) -> ([Float], [Float]) {
        var (l, r) = bubble(rate: rate, count: count, pitch: 659.25, rising: true, gain: 0.28, pan: -0.25)
        let offset = Int(0.07 * rate)
        let (l2, r2) = bubble(rate: rate, count: count - offset, pitch: 987.77, rising: true, gain: 0.26, pan: 0.25)
        for i in 0..<(count - offset) { l[i + offset] += l2[i]; r[i + offset] += r2[i] }
        for i in 0..<count {
            let t = Double(i) / rate
            let shimmer = 0.05 * sin(2 * .pi * 2637 * t) * exp(-t / 0.25) * min(1, t / 0.02)
            l[i] += Float(shimmer); r[i] += Float(shimmer)
        }
        return (l, r)
    }
}
