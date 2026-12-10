import VideoToolbox
import os
import CoreVideo
import CoreMedia
import QuartzCore

/// Neural frame generation: Apple's low-latency frame interpolation model (VideoToolbox, macOS 26),
/// running on the Neural Engine / GPU. Given two real frames it makes the one halfway between them.
///
/// Measured on CJ's Mac mini at 1080p: ~7 ms per in-between frame in a bare probe, 12-15 ms during play
/// (it shares memory bandwidth with the display), and ~1.6 s to load the model.
/// It takes NV12 (`420v`) only, which is exactly what the capture card sends, so frames go in
/// without any conversion or copy.
final class NeuralInterpolator {
    enum State: Equatable { case warmingUp, ready, unavailable(String) }

    static var isSupported: Bool { VTLowLatencyFrameInterpolationConfiguration.isSupported }

    let width: Int
    let height: Int
    private(set) var state: State = .warmingUp

    private let processor = VTFrameProcessor()
    private var pool: CVPixelBufferPool?
    private let lock = NSLock()
    /// Serialises `process` against `stop`: ending the session while a frame is being made is not safe.
    private let processLock = NSLock()
    /// Frames VideoToolbox is still making. A call that gave up after 30 ms leaves its frame running, so
    /// `stop` waits for this as well as for `processLock` before ending the session.
    private let inFlight = DispatchGroup()
    /// True once `startSession` has returned and the session is ours to end. Until then `stop` must not touch
    /// the processor: ending a session while it is still starting corrupted memory (the crashes on switching
    /// Size to Auto, 2026-12-09 and 2026-12-10: Auto stepped down at once and stopped the model mid-load).
    private var sessionOpen = false

    init(width: Int = 1920, height: Int = 1080) {
        self.width = width
        self.height = height
    }

    /// Loads the model. Slow (over a second), so call it off the main thread; `done` runs on that thread.
    /// Set by `stop()`; a load still in progress sees it and ends its own session. One start per instance.
    private var stopped = false

    func start(done: @escaping (State) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result: State
            if !Self.isSupported {
                result = .unavailable("This Mac doesn't support Neural frame generation.")
            } else if let config = VTLowLatencyFrameInterpolationConfiguration(frameWidth: width, frameHeight: height,
                                                                                 numberOfInterpolatedFrames: 1) {
                do {
                    try processor.startSession(configuration: config)
                    var attrs = config.destinationPixelBufferAttributes
                    attrs[kCVPixelBufferMetalCompatibilityKey as String] = true
                    var newPool: CVPixelBufferPool?
                    CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 6] as CFDictionary,
                                            attrs as CFDictionary, &newPool)
                    pool = newPool
                    result = newPool == nil ? .unavailable("Couldn't set up frame memory.") : .ready
                } catch {
                    result = .unavailable("Neural couldn't start: \(error.localizedDescription)")
                }
            } else {
                result = .unavailable("Neural doesn't support \(width)×\(height).")
            }
            // Stopped while the model was loading (the method was switched within the second it takes): end the
            // session that just started instead of leaving it running and unowned.
            lock.lock()
            let stoppedMeanwhile = stopped
            if !stoppedMeanwhile { state = result; sessionOpen = result == .ready }
            lock.unlock()
            if stoppedMeanwhile {
                if result == .ready { processor.endSession() }
                return
            }
            done(result)
        }
    }

    var isReady: Bool { lock.lock(); defer { lock.unlock() }; return state == .ready }

    /// How the last call split its time (ms): getting a destination buffer, and the model itself.
    /// Diagnostics only, written by the render thread.
    private(set) var lastPoolMs = 0.0
    private(set) var lastProcessMs = 0.0
    /// The model's own time (submit -> completion callback) and how long the wait took to wake after it.
    /// Together they say whether VideoToolbox is slower here than in a bare probe, or whether waiting costs.
    private(set) var lastEngineMs = 0.0
    private(set) var lastWakeMs = 0.0

    /// The frame halfway between `previous` and `current`, or nil if it couldn't be made.
    /// Blocks the calling thread (the render thread) until it's done, 12-15 ms during play.
    func midpoint(previous: CVPixelBuffer, previousTime: CFTimeInterval,
                  current: CVPixelBuffer, currentTime: CFTimeInterval,
                  phase: Double = 0.5) -> CVPixelBuffer? {
        lastPoolMs = 0; lastProcessMs = 0
        guard isReady, let pool,
              CVPixelBufferGetWidth(current) == width, CVPixelBufferGetHeight(current) == height,
              CVPixelBufferGetWidth(previous) == width, CVPixelBufferGetHeight(previous) == height
        else { return nil }

        var out: CVPixelBuffer?
        let poolBegan = CACurrentMediaTime()
        let got = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        lastPoolMs = (CACurrentMediaTime() - poolBegan) * 1000
        guard got == kCVReturnSuccess, let out else { return nil }

        func time(_ t: CFTimeInterval) -> CMTime { CMTime(seconds: t, preferredTimescale: 1_000_000) }
        guard let prev = VTFrameProcessorFrame(buffer: previous, presentationTimeStamp: time(previousTime)),
              let cur = VTFrameProcessorFrame(buffer: current, presentationTimeStamp: time(currentTime)),
              let dst = VTFrameProcessorFrame(buffer: out, presentationTimeStamp: time((previousTime + currentTime) / 2)),
              let params = VTLowLatencyFrameInterpolationParameters(sourceFrame: cur, previousFrame: prev,
                                                                    interpolationPhase: [Float(phase)], destinationFrames: [dst])
        else { return nil }

        let finished = DispatchSemaphore(value: 0)
        var ok = false
        let processBegan = CACurrentMediaTime()
        processLock.lock()
        guard isReady else { processLock.unlock(); return nil }
        var callbackAt = 0.0
        let running = inFlight
        running.enter()
        processor.process(parameters: params) { _, error in
            callbackAt = CACurrentMediaTime()
            ok = error == nil
            finished.signal()
            running.leave()
        }
        // Never stall the picture on a hiccup: give up after 30 ms and show the real frame instead.
        let waited = finished.wait(timeout: .now() + .milliseconds(30)) == .success
        processLock.unlock()
        let returned = CACurrentMediaTime()
        lastProcessMs = (returned - processBegan) * 1000
        lastEngineMs = callbackAt > 0 ? (callbackAt - processBegan) * 1000 : lastProcessMs
        lastWakeMs = callbackAt > 0 ? (returned - callbackAt) * 1000 : 0
        guard waited, ok else { return nil }
        return out
    }

    /// Stops making frames at once; the session itself ends shortly after, off the calling thread, once no
    /// frame is being made. A model still loading ends its own session when the load finishes (`start`).
    func stop() {
        lock.lock()
        state = .unavailable("Stopped")
        stopped = true
        let open = sessionOpen
        sessionOpen = false
        lock.unlock()
        guard open else { return }
        Self.teardown.async { [self] in
            processLock.lock()   // a call waiting on its frame (at most 30 ms)
            _ = inFlight.wait(timeout: .now() + .seconds(2))   // a frame that call gave up on
            processor.endSession()
            processLock.unlock()
        }
    }
    private static let teardown = DispatchQueue(label: "tween.neural.teardown", qos: .userInitiated)
}
