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
    private var captureParts: [Double] = []
    private var displayParts: [Double] = []

    struct Snapshot {
        var signalFPS: Double
        var gameFPS: Double
        var shownFPS: Double
        var latencyMs: Double
        var captureMs: Double
        var displayMs: Double
    }

    func recordCapture(isNew: Bool) {
        let now = CACurrentMediaTime()
        lock.lock(); defer { lock.unlock() }
        captures.append(now)
        if isNew { uniques.append(now) }
        trim(&captures); trim(&uniques)
    }

    func recordPresent(at time: CFTimeInterval, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval) {
        let latency = time - captureTime
        let capturePart = arrivalTime - captureTime
        let displayPart = time - arrivalTime
        lock.lock(); defer { lock.unlock() }
        presents.append(time)
        trim(&presents)
        if latency > 0 && latency < 1 {
            latencies.append(latency)
            captureParts.append(max(0, capturePart))
            displayParts.append(max(0, displayPart))
        }
        for i in [0, 1, 2] {
            switch i {
            case 0: if latencies.count > 120 { latencies.removeFirst(latencies.count - 120) }
            case 1: if captureParts.count > 120 { captureParts.removeFirst(captureParts.count - 120) }
            default: if displayParts.count > 120 { displayParts.removeFirst(displayParts.count - 120) }
            }
        }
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
                        shownFPS: perSecond(presents), latencyMs: avgMs(latencies),
                        captureMs: avgMs(captureParts), displayMs: avgMs(displayParts))
    }

    func reset() {
        lock.lock(); captures.removeAll(); uniques.removeAll(); presents.removeAll(); latencies.removeAll(); captureParts.removeAll(); displayParts.removeAll(); lock.unlock()
    }

    private func trim(_ list: inout [CFTimeInterval]) {
        if list.count > 512 { list.removeFirst(list.count - 512) }
    }
}
