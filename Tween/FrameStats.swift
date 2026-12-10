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
    private var samples: [Sample] = []
    private var stampGaps: [Double] = []

    /// One reading from the stats timer, for the diagnostics graph.
    struct Sample: Identifiable {
        let time: CFTimeInterval
        let latencyMs: Double
        let gameFPS: Double
        let shownFPS: Double
        var id: CFTimeInterval { time }
    }

    struct Snapshot {
        var signalFPS: Double
        var gameFPS: Double
        var shownFPS: Double
        var generatedFPS: Double
        var guardedFPS: Double
        var latencyMs: Double
        var stampMs: Double
        /// Spacing between frames actually presented: the median and the 95th percentile, in ms.
        /// A steady 16.7 for 60 on screen; judder shows up here as a p95 far above the median.
        var cadenceMs: Double
        var cadenceP95Ms: Double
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

    /// The last ~2.5 minutes of readings, oldest first.
    func history() -> [Sample] {
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    func snapshot() -> Snapshot {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        func perSecond(_ list: [CFTimeInterval]) -> Double {
            var count = 0
            for t in list.reversed() {
                if now - t <= 1.0 { count &+= 1 } else { break }
            }
            return Double(count)
        }
        func avgMs(_ list: [Double]) -> Double {
            let start = max(0, list.count - 60)
            let n = list.count - start
            guard n > 0 else { return 0 }
            var sum = 0.0
            for i in start..<list.count { sum += list[i] }
            return sum / Double(n) * 1000
        }
        /// Intervals between consecutive presents. Averaged figures hide judder; this is the number that
        /// shows it: an even cadence keeps the median at the display's frame time and p95 close to it.
        func cadence(_ list: [CFTimeInterval]) -> (Double, Double) {
            let start = max(0, list.count - 100)
            let count = list.count - start
            guard count > 4 else { return (0, 0) }
            var gaps: [Double] = []
            gaps.reserveCapacity(count - 1)
            for index in (start + 1)..<list.count { gaps.append((list[index] - list[index - 1]) * 1000) }
            gaps.sort()
            return (gaps[gaps.count / 2], gaps[min(gaps.count - 1, Int(Double(gaps.count) * 0.95))])
        }
        let game = perSecond(uniques), shown = perSecond(presents), latency = avgMs(latencies)
        let (cadenceMid, cadenceTail) = cadence(presents)
        samples.append(Sample(time: now, latencyMs: latency, gameFPS: game, shownFPS: shown))
        if samples.count > 600 { samples.removeFirst(samples.count - 600) }   // 4 readings a second
        return Snapshot(signalFPS: perSecond(captures), gameFPS: game,
                        shownFPS: shown, generatedFPS: perSecond(generated), guardedFPS: perSecond(guarded), latencyMs: latency,
                        stampMs: avgMs(stampGaps), cadenceMs: cadenceMid, cadenceP95Ms: cadenceTail)
    }

    func reset() {
        lock.lock(); captures.removeAll(); uniques.removeAll(); presents.removeAll(); generated.removeAll(); guarded.removeAll(); latencies.removeAll(); stampGaps.removeAll(); lock.unlock()
    }

    private func trim(_ list: inout [CFTimeInterval]) {
        if list.count > 512 { list.removeFirst(list.count - 512) }
    }
}
