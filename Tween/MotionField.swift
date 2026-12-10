import Vision
import CoreVideo
import Foundation
import QuartzCore

/// A motion vector per pixel between two frames, from Vision's optical-flow model.
///
/// One call takes ~14 ms at 1080p, so it runs on its own queue and the caller only waits as long as it
/// can afford — Lookahead shows the real frame first, then asks for this to fill the rest of the gap.
final class MotionField {
    /// The field, or nothing, filled in on the flow queue.
    final class Pending {
        private let lock = NSLock()
        private let done = DispatchSemaphore(value: 0)
        private var buffer: CVPixelBuffer?
        private var finished = false

        fileprivate func set(_ field: CVPixelBuffer?) {
            lock.lock()
            let first = !finished
            buffer = field
            finished = true
            lock.unlock()
            if first { done.signal() }
        }

        /// The field if it is ready within `timeout` seconds, otherwise nil (the caller moves on).
        /// Uses a semaphore instead of polling so the render thread sleeps with zero CPU and wakes at once.
        func wait(_ timeout: TimeInterval) -> CVPixelBuffer? {
            lock.lock()
            if finished {
                let b = buffer
                lock.unlock()
                return b
            }
            lock.unlock()
            if timeout > 0 {
                _ = done.wait(timeout: .now() + timeout)
            }
            lock.lock(); defer { lock.unlock() }
            return finished ? buffer : nil
        }
    }

    private let queue = DispatchQueue(label: "tween.flow", qos: .userInitiated)
    /// One estimate at a time. Vision takes ~14 ms of a 16.7 ms gap, so if it ever falls behind (heat, load) a
    /// queue would grow without end, holding card buffers and serving ever-staler motion. A gap that finds it
    /// busy gets no flow (shown as the real frame) instead.
    private var busy = false
    private let busyLock = NSLock()

    /// Starts estimating how everything moved from `previous` to `current`. Returns immediately.
    func estimate(previous: CVPixelBuffer, current: CVPixelBuffer) -> Pending {
        let pending = Pending()
        busyLock.lock()
        if busy { busyLock.unlock(); pending.set(nil); return pending }
        busy = true
        busyLock.unlock()
        queue.async { [self] in
            let result: CVPixelBuffer?
            let request = VNGenerateOpticalFlowRequest(targetedCVPixelBuffer: previous, options: [:])
            request.computationAccuracy = .low   // 14 ms here, ~16 at .medium: not worth 2 ms
            request.outputPixelFormat = kCVPixelFormatType_TwoComponent32Float
            do {
                try VNImageRequestHandler(cvPixelBuffer: current, options: [:]).perform([request])
                result = (request.results?.first as? VNPixelBufferObservation)?.pixelBuffer
            } catch {
                result = nil
            }
            // Clear `busy` BEFORE waking the waiter, so the next immediate call never sees a stale busy flag.
            busyLock.lock(); busy = false; busyLock.unlock()
            pending.set(result)
        }
        return pending
    }
}
