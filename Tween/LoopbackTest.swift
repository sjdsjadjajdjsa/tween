import Foundation

/// Loopback delay test: with the Mac's HDMI out plugged into the capture card, Tween fills its window black,
/// then white, then black…, and times how long each flip takes to come back in through the card. That loop
/// (Mac → display out → card → USB → Tween) holds the card's own delay, which software can't see otherwise.
///
/// Fed from two threads: `flipped` with the moment each flip reached the screen (render thread, presented
/// handler), `seen` with each captured frame's mean brightness and arrival (capture thread).
final class LoopbackTest {
    struct Result: Equatable {
        /// Median flip → seen, in milliseconds.
        let medianMs: Double
        let samples: Int
    }

    /// Flips before this many are used only to learn black and white: the first one also has to wait for
    /// the screen to settle.
    static let warmUpFlips = 2

    private let lock = NSLock()
    private var flips: [(time: Double, white: Bool)] = []
    private var matched = Set<Int>()
    private var low = Double.infinity, high = -Double.infinity
    private var lastBright: Bool?
    private var delays: [Double] = []

    /// A flip to white (or black) was on screen at `time`.
    func flipped(white: Bool, at time: Double) {
        lock.lock(); flips.append((time, white)); lock.unlock()
    }

    /// A captured frame of mean brightness `mean` (0-255) arrived at `time`.
    func seen(mean: Double, at time: Double) {
        lock.lock(); defer { lock.unlock() }
        guard !flips.isEmpty else { return }          // the game's picture before the test doesn't count
        low = min(low, mean); high = max(high, mean)
        // Black and white must be clearly apart, or what comes in isn't Tween's own window.
        guard high - low > 40 else { return }
        let bright = mean > (low + high) / 2
        defer { lastBright = bright }
        guard let last = lastBright, bright != last else { return }
        // The newest flip to this side that was already on screen, not yet answered.
        guard let index = flips.indices.last(where: { flips[$0].white == bright && flips[$0].time <= time }),
              index >= Self.warmUpFlips, !matched.contains(index) else { return }
        let delay = time - flips[index].time
        guard delay > 0, delay < 0.4 else { return }
        matched.insert(index)
        delays.append(delay * 1000)
    }

    /// nil when no flip came back (no loop plugged in, or the card shows something else).
    var result: Result? {
        lock.lock(); defer { lock.unlock() }
        guard delays.count >= 3 else { return nil }
        let sorted = delays.sorted()
        return Result(medianMs: sorted[sorted.count / 2], samples: sorted.count)
    }
}
