import Foundation

/// Sound looks (Clear, Bass, Footsteps) and Dialogue boost: a few EQ filters on the card's sound, inside the
/// audio callback, before volume and night mode. No buffering and no lookahead, so the sound gets no later;
/// it costs a few multiply-adds per sample (well under 1 % of a core at 48 kHz).
/// A change cross-fades over ~40 ms: the old setting fades to the dry sound, the new one fades in, so a
/// switch never clicks.
struct SoundTone {
    /// One RBJ "Audio EQ Cookbook" biquad, transposed direct form II, one per channel.
    struct Biquad: Equatable {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0

        static func peaking(_ f: Float, db: Float, q: Float, rate: Float) -> Biquad {
            let a = pow(10, db / 40), w = 2 * .pi * f / rate, alpha = sin(w) / (2 * q), c = cos(w)
            return normalized(1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a)
        }
        static func lowShelf(_ f: Float, db: Float, rate: Float) -> Biquad {
            let a = pow(10, db / 40), w = 2 * .pi * f / rate, c = cos(w)
            let alpha = sin(w) / 2 * (2 as Float).squareRoot()   // shelf slope 1
            let s = 2 * a.squareRoot() * alpha
            return normalized(a * ((a + 1) - (a - 1) * c + s), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - s),
                              (a + 1) + (a - 1) * c + s, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - s)
        }
        static func highShelf(_ f: Float, db: Float, rate: Float) -> Biquad {
            let a = pow(10, db / 40), w = 2 * .pi * f / rate, c = cos(w)
            let alpha = sin(w) / 2 * (2 as Float).squareRoot()
            let s = 2 * a.squareRoot() * alpha
            return normalized(a * ((a + 1) + (a - 1) * c + s), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - s),
                              (a + 1) - (a - 1) * c + s, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - s)
        }
        private static func normalized(_ b0: Float, _ b1: Float, _ b2: Float, _ a0: Float, _ a1: Float, _ a2: Float) -> Biquad {
            Biquad(b0: b0 / a0, b1: b1 / a0, b2: b2 / a0, a1: a1 / a0, a2: a2 / a0)
        }

        /// Gain in dB at `f` Hz (for tests and the panel's notes).
        func responseDb(at f: Float, rate: Float) -> Float {
            let w = 2 * Double.pi * Double(f) / Double(rate)
            func mag(_ c0: Float, _ c1: Float, _ c2: Float) -> Double {
                let re = Double(c0) + Double(c1) * cos(w) + Double(c2) * cos(2 * w)
                let im = -(Double(c1) * sin(w) + Double(c2) * sin(2 * w))
                return (re * re + im * im).squareRoot()
            }
            return Float(20 * log10(mag(b0, b1, b2) / mag(1, a1, a2)))
        }
    }

    /// What to apply: EQ on both channels, and on the middle (what's in both channels, where voices sit)
    /// for Dialogue boost, with the sides (ambience, music width) turned down a little.
    struct Setting: Equatable {
        var both: [Biquad] = []
        var middle: [Biquad] = []
        var sideGain: Float = 1
        var isFlat: Bool { both.isEmpty && middle.isEmpty && sideGain == 1 }
    }

    static func setting(look: String, dialogue: String, rate: Float) -> Setting {
        var s = Setting()
        switch look {
        case "clear":       // crisper: a little less boom, more presence and air
            s.both = [.lowShelf(150, db: -2, rate: rate), .peaking(3_000, db: 2, q: 0.7, rate: rate),
                      .highShelf(7_000, db: 3, rate: rate)]
        case "bass":        // deeper explosions and engines, the muddy middle kept in check
            s.both = [.lowShelf(110, db: 6, rate: rate), .peaking(400, db: -1.5, q: 1, rate: rate)]
        case "footsteps":   // booms and music down, steps, reloads and movement up
            s.both = [.lowShelf(180, db: -5, rate: rate), .peaking(3_500, db: 6, q: 1, rate: rate),
                      .highShelf(9_000, db: 2, rate: rate)]
        default: break
        }
        let (voice, side): (Float, Float)
        switch dialogue {
        case "low": (voice, side) = (4, -1.5)
        case "medium": (voice, side) = (6, -3)
        case "high": (voice, side) = (9, -4.5)
        default: (voice, side) = (0, 0)
        }
        if voice > 0 {
            // Speech's clarity band (1-4 kHz) up in the middle, plus a touch of its body (~300 Hz).
            s.middle = [.peaking(2_200, db: voice, q: 0.9, rate: rate), .peaking(300, db: voice / 3, q: 1, rate: rate)]
            s.sideGain = pow(10, side / 20)
        }
        return s
    }

    private let fade: Float
    private var active = Setting()
    private var pending: Setting?
    private var mix: Float = 0          // 0 = dry, 1 = the active setting fully on
    // Filter memories: two per biquad per channel, made once here so the audio callback never allocates.
    static let maxFilters = 4
    private var stateL = [SIMD2<Float>](repeating: .zero, count: maxFilters)
    private var stateR = [SIMD2<Float>](repeating: .zero, count: maxFilters)
    private var stateM = [SIMD2<Float>](repeating: .zero, count: maxFilters)

    init(sampleRate: Float) {
        fade = 1 - exp(-1 / (0.010 * sampleRate))   // ~40 ms to settle
    }

    /// Called from the audio callback (under the caller's lock-free copy of the wanted setting).
    mutating func want(_ setting: Setting) {
        guard setting.both.count <= Self.maxFilters, setting.middle.count <= Self.maxFilters else { return }
        if setting != (pending ?? active) { pending = setting }
    }

    @inline(__always)
    private static func run(_ f: Biquad, _ x: Float, _ z: inout SIMD2<Float>) -> Float {
        let y = f.b0 * x + z.x
        z.x = f.b1 * x - f.a1 * y + z.y
        z.y = f.b2 * x - f.a2 * y
        return y
    }

    mutating func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, count: Int) {
        // Flat and settled: nothing to do (the usual case when both are off).
        if pending == nil && active.isFlat { mix = 0; return }
        for i in 0..<count {
            // Fade out to dry before a change, swap, then fade the new setting in.
            let target: Float = pending == nil ? 1 : 0
            mix += (target - mix) * fade
            if pending != nil && mix < 0.001 {
                active = pending!
                pending = nil
                mix = 0
                for k in 0..<Self.maxFilters { stateL[k] = .zero; stateR[k] = .zero; stateM[k] = .zero }
            }
            if active.isFlat { continue }
            let l0 = left[i], r0 = right?[i] ?? l0
            var l = l0, r = r0
            for k in active.both.indices {
                l = Self.run(active.both[k], l, &stateL[k])
                r = Self.run(active.both[k], r, &stateR[k])
            }
            if !active.middle.isEmpty || active.sideGain != 1 {
                var m = (l + r) * 0.5
                let s = (l - r) * 0.5 * active.sideGain
                for k in active.middle.indices { m = Self.run(active.middle[k], m, &stateM[k]) }
                l = m + s; r = m - s
            }
            l = l0 + (l - l0) * mix
            r = r0 + (r - r0) * mix
            left[i] = SoundShaper.softClip(l)
            right?[i] = SoundShaper.softClip(r)
        }
        if pending == nil && mix > 0.999 { mix = 1 }
    }
}
