import Foundation
import QuartzCore

/// Thread-safe running figures: signal frames per second, new game frames per second,
/// frames shown per second, and the delay from the Mac receiving a frame to it being on screen.
///
/// The card's own timestamps are not real capture times: a per-frame trace showed they tick at an exact
/// 1/60 s from an anchor, while frames really arrive ~200 ppm faster and skip a slot every ~90 s.
/// So "Mac delay" starts at arrival, which is measured; the gap to the card's stamp is kept only as
/// `stampMs` for diagnostics.
final class FrameStats {
    private let lock = NSLock()
    private var captures: [CFTimeInterval] = []
    private var uniques: [CFTimeInterval] = []
    private var presents: [CFTimeInterval] = []
    private var generated: [CFTimeInterval] = []
    private var guarded: [CFTimeInterval] = []
    private var latencies: [Double] = []
    private var stampGaps: [Double] = []

    struct Snapshot {
        var signalFPS: Double
        var gameFPS: Double
        var shownFPS: Double
        var generatedFPS: Double
        var guardedFPS: Double
        var latencyMs: Double
        var stampMs: Double
    }

    func recordCapture(isNew: Bool) {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        captures.append(now)
        if isNew { uniques.append(now) }
        trim(&captures); trim(&uniques)
    }

    func recordPresent(at time: CFTimeInterval, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval) {
        let latency = time - arrivalTime
        let stampGap = arrivalTime - captureTime
        lock.lock(); defer { lock.unlock() }
        presents.append(time)
        trim(&presents)
        if latency > 0 && latency < 1 {
            latencies.append(latency)
            stampGaps.append(stampGap)
        }
        if latencies.count > 120 { latencies.removeFirst(latencies.count - 120) }
        if stampGaps.count > 120 { stampGaps.removeFirst(stampGaps.count - 120) }
    }

    /// A frame made by frame generation reached the screen: counts toward frames shown, not toward delay.
    func recordGenerated(at time: CFTimeInterval) {
        lock.lock(); defer { lock.unlock() }
        presents.append(time); generated.append(time)
        trim(&presents); trim(&generated)
    }

    /// Motion guard skipped a generated frame.
    func recordGuarded() {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        guarded.append(now); trim(&guarded)
    }

    func snapshot() -> Snapshot {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        func perSecond(_ list: [CFTimeInterval]) -> Double { Double(list.filter { now - $0 <= 1.0 }.count) }
        func avgMs(_ list: [Double]) -> Double {
            let recent = list.suffix(60)
            return recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count) * 1000
        }
        return Snapshot(signalFPS: perSecond(captures), gameFPS: perSecond(uniques),
                        shownFPS: perSecond(presents), generatedFPS: perSecond(generated), guardedFPS: perSecond(guarded), latencyMs: avgMs(latencies),
                        stampMs: avgMs(stampGaps))
    }

    func reset() {
        lock.lock(); captures.removeAll(); uniques.removeAll(); presents.removeAll(); generated.removeAll(); guarded.removeAll(); latencies.removeAll(); stampGaps.removeAll(); lock.unlock()
    }

    private func trim(_ list: inout [CFTimeInterval]) {
        if list.count > 512 { list.removeFirst(list.count - 512) }
    }
}
