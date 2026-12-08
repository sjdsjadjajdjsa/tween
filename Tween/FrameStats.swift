import Foundation
import QuartzCore

/// Thread-safe running figures: signal frames per second, new game frames per second,
/// frames shown per second, and the delay from the Mac receiving a frame to it being on screen.
final class FrameStats {
    private let lock = NSLock()
    private var captures: [CFTimeInterval] = []
    private var uniques: [CFTimeInterval] = []
    private var presents: [CFTimeInterval] = []
    private var latencies: [Double] = []

    struct Snapshot {
        var signalFPS: Double
        var gameFPS: Double
        var shownFPS: Double
        var latencyMs: Double
    }

    func recordCapture(isNew: Bool) {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        captures.append(now)
        if isNew { uniques.append(now) }
        trim(&captures); trim(&uniques)
    }

    func recordPresent(at time: CFTimeInterval, captureTime: CFTimeInterval) {
        let latency = time - captureTime
        lock.lock(); defer { lock.unlock() }
        presents.append(time)
        trim(&presents)
        if latency > 0 && latency < 1 { latencies.append(latency) }
        if latencies.count > 120 { latencies.removeFirst(latencies.count - 120) }
    }

    func snapshot() -> Snapshot {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        func perSecond(_ list: [CFTimeInterval]) -> Double { Double(list.filter { now - $0 <= 1.0 }.count) }
        let recent = latencies.suffix(60)
        let avg = recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count)
        return Snapshot(signalFPS: perSecond(captures), gameFPS: perSecond(uniques),
                        shownFPS: perSecond(presents), latencyMs: avg * 1000)
    }

    func reset() {
        lock.lock(); captures.removeAll(); uniques.removeAll(); presents.removeAll(); latencies.removeAll(); lock.unlock()
    }

    private func trim(_ list: inout [CFTimeInterval]) {
        if list.count > 512 { list.removeFirst(list.count - 512) }
    }
}
