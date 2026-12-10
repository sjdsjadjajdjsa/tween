import Metal
import QuartzCore
import CoreVideo

/// Puts each captured frame on screen the moment it arrives.
///
/// The capture thread drops its newest frame into a one-slot mailbox (replacing anything older)
/// and wakes the render thread, which draws it straight away. Capture never waits for drawing,
/// and an old frame can never queue up behind a new one, so the delay can't build up over time.
/// Frames stay in the capture card's own memory, wrapped as GPU textures without copying,
/// and are turned into RGB in the shader.
final class Renderer: NSObject {
    let device: MTLDevice
    let layer = CAMetalLayer()
    let stats = FrameStats()

    private let queue: MTLCommandQueue
    private let yuy2Pipeline: MTLRenderPipelineState
    private let nv12Pipeline: MTLRenderPipelineState
    private let rgbPipeline: MTLRenderPipelineState
    private let warpPipeline: MTLRenderPipelineState
    private let motionField = MotionField()
    /// Vision's flow field is not in pixels: on synthetic pans of 4, 8, 16 and 32 px the vector came out at
    /// 0.93, 1.69, 3.14 and 5.61, so one unit is about 5.5 px. Worth re-checking on real gameplay.
    private let flowPixelsPerUnit: Float = 5.5
    private var textureCache: CVMetalTextureCache?

    private let mailboxLock = NSLock()
    private typealias Frame = (buffer: CVPixelBuffer, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval, isNew: Bool, grid: [UInt8]?)
    private var mailbox: Frame?
    private let wake = DispatchSemaphore(value: 0)
    private let duplicates = DuplicateDetector()
    private var latest: CVPixelBuffer?
    private var renderThread: Thread?
    private var firstPresentSent = false

    /// Called once, on any thread, when the very first frame is on screen.
    var onFirstPresent: (() -> Void)?

    // MARK: Frame generation

    /// What the picture is aimed at, in frames per second. Best effort by design: inside each gap the
    /// renderer makes as many frames as the measured cost allows and shows the rest at the real rate,
    /// so the target is a goal, never a claim. Integer multiples only: 90 from a 30 FPS game is three
    /// slots, 90 from a 60 FPS game (1.5x) is not something a whole number of frames can build.
    enum FrameGenTarget: Int, CaseIterable {
        case fps60 = 60, fps90 = 90, fps120 = 120
    }

    /// How a frame is produced: Neural waits for the next real frame and makes the one in between
    /// (smooth, but the real frame waits); Lookahead shows the real frame at once and predicts the rest
    /// of the gap (responsive, and the prediction is only used for the moment between real frames).
    enum FrameGenMethod {
        case neural(NeuralInterpolator)
        case lookahead
    }

    private let frameGenLock = NSLock()
    private var frameGenSetting: (method: FrameGenMethod, target: FrameGenTarget)?
    private var lastReal: Frame?   // render thread only
    private var pacer = AdaptivePacer()   // render thread only

    /// Motion guard: when the picture slid further than `pixels` between two real frames (a very fast
    /// turn), or still differs by more than `cutError` once lined up (a camera cut, or a slide too fast
    /// to track), the generated frame is thrown away, since thin details like hair can glitch in it.
    /// The real frame then goes up as soon as it arrives instead of waiting out the pacing hold.
    /// `pixels` and `cutError` are the camera's own motion; `localShare` is the share of the frame that moves
    /// on its own (a turning head, a swinging limb) - the part a global estimate cannot see.
    /// `holdNext`: also skip the gap after a guarded one (a turn that was too fast is usually still too
    /// fast). It doubles the cost of every trigger, so only High uses it.
    struct MotionGuard { var pixels: Double; var cutError: Double; var localShare: Double; var holdNext: Bool }

    /// Matches `ColourParams` in Shaders.metal, field for field.
    struct ColourUniforms {
        var saturation: Float
        var vibrance: Float
        var contrast: Float
        var temperature: Float
        var dither: Float
    }
    /// No look at all: the original side of Compare and Record Compare.
    static let untouched = ColourUniforms(saturation: 1, vibrance: 0, contrast: 0, temperature: 0, dither: 0)
    private var motionGuardSetting: MotionGuard?
    /// Gaps that asked for generated frames, and those where the model ran out of time (render thread adds,
    /// the stats timer takes): what the performance status turns red on.
    private let generationTally = NSLock()
    private var generationAsked = 0
    private var generationLate = 0
    func takeGenerationTally() -> (asked: Int, late: Int) {
        generationTally.lock(); defer { generationTally.unlock() }
        let out = (generationAsked, generationLate)
        generationAsked = 0; generationLate = 0
        return out
    }

    /// Still guard (nil = off): what stayed put between the real frames is copied into the generated ones.
    private let stillGuard: StillGuard?
    private var stillGuardSetting: StillGuard.Params?
    func setStillGuard(_ setting: StillGuard.Params?) {
        frameGenLock.lock(); stillGuardSetting = setting; frameGenLock.unlock()
    }
    private var stillGuardParams: StillGuard.Params? {
        frameGenLock.lock(); defer { frameGenLock.unlock() }
        return stillGuardSetting
    }
    /// Share of the picture the Still guard kept from the real frame on the last gap, and its time (ms). Diagnostics.
    private(set) var stillShare = 0.0
    private(set) var stillMs = 0.0

    func setMotionGuard(_ setting: MotionGuard?) {
        frameGenLock.lock(); motionGuardSetting = setting; frameGenLock.unlock()
        updateMotionGrids()
    }

    /// The 80×45 motion picture of every frame is only needed when a generated frame may be thrown away:
    /// Neural on and the guard on. With frame generation off it was pure work (~0.5 ms per frame).
    private func updateMotionGrids() {
        frameGenLock.lock()
        let wanted = motionGuardSetting != nil && frameGenSetting != nil
        frameGenLock.unlock()
        // A hidden window generates nothing, so it needs no camera-motion picture either.
        duplicates.wantsMotion = wanted && isOnScreen
    }
    private var motionGuard: MotionGuard? {
        frameGenLock.lock(); defer { frameGenLock.unlock() }
        return motionGuardSetting
    }
    private let motionLog = MotionLog()
    private var lastNewArrival: CFTimeInterval = 0   // capture thread only
    /// The previous gap was too fast for a good generated frame. Known before this gap's frame is made,
    /// so a turn doesn't pay for a frame that gets thrown away.
    private var lastGapFast = false                   // render thread only
    private var lastShowEnd: CFTimeInterval = 0      // render thread only
    /// Where the time goes on each generated gap (Diagnostics/gen.csv). Rows are only collected on the
    /// render thread; the stats timer writes them out.
    let genLog = GenLog()

    /// Turns frame generation on (with a ready interpolator) or off (nil).
    func setFrameGen(_ method: FrameGenMethod?, target: FrameGenTarget) {
        frameGenLock.lock()
        frameGenSetting = method.map { ($0, target) }
        frameGenLock.unlock()
        updateMotionGrids()
    }

    private var frameGen: (method: FrameGenMethod, target: FrameGenTarget)? {
        frameGenLock.lock(); defer { frameGenLock.unlock() }
        return frameGenSetting
    }

    private var recorderSetting: CompareRecorder?

    /// Record and Record Compare: every frame shown is also handed to the recorder, paired with the original.
    /// True while either kind of recording is being written (diagnostics).
    var isRecording: Bool { recorder != nil }

    func setRecorder(_ recorder: CompareRecorder?) {
        frameGenLock.lock(); recorderSetting = recorder; frameGenLock.unlock()
    }

    private var recorder: CompareRecorder? {
        frameGenLock.lock(); defer { frameGenLock.unlock() }
        return recorderSetting
    }

    /// Builds the renderer, or nil if this Mac's GPU can't be set up.
    static func make() -> Renderer? {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }

        func pipeline(_ fragment: String) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "tween_vertex")
            desc.fragmentFunction = library.makeFunction(name: fragment)
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try? device.makeRenderPipelineState(descriptor: desc)
        }
        guard let yuy2 = pipeline("tween_fragment_yuy2"),
              let nv12 = pipeline("tween_fragment_nv12"),
              let rgb = pipeline("tween_fragment_rgb"),
              let warp = pipeline("tween_fragment_warp"),
              let lut = ColourLUT(device: device, queue: queue, library: library) else { return nil }
        return Renderer(device: device, queue: queue, yuy2: yuy2, nv12: nv12, rgb: rgb, warp: warp,
                        resampler: Resampler(device: device, queue: queue, library: library), lut: lut,
                        stillGuard: StillGuard(device: device, queue: queue, library: library))
    }

    private init(device: MTLDevice, queue: MTLCommandQueue,
                 yuy2: MTLRenderPipelineState, nv12: MTLRenderPipelineState, rgb: MTLRenderPipelineState,
                 warp: MTLRenderPipelineState, resampler: Resampler?, lut: ColourLUT, stillGuard: StillGuard?) {
        self.resampler = resampler
        self.stillGuard = stillGuard
        self.lut = lut
        self.device = device
        self.queue = queue
        self.yuy2Pipeline = yuy2
        self.nv12Pipeline = nv12
        self.rgbPipeline = rgb
        self.warpPipeline = warp
        super.init()

        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)

        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 2
        layer.displaySyncEnabled = true
        layer.isOpaque = true
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    /// The colour look as a table, rebuilt when it changes (see ColourLUT).
    let lut: ColourLUT
    private let lookLock = NSLock()
    private var sharpenLevel: Float = 0
    /// Colour look: saturation 1 = neutral, vibrance/contrast/temperature 0 = neutral.
    private var colourLook = ColourUniforms(saturation: 1, vibrance: 0, contrast: 0, temperature: 0, dither: 0)

    /// Picture sharpening, 0...1, brightness only. Done in the display shader: no extra pass, no delay.
    func setSharpen(_ amount: Float) {
        lookLock.lock(); sharpenLevel = min(max(amount, 0), 1); lookLock.unlock()
    }

    /// Colour look, applied in the same draw as the picture: saturation (1 = unchanged), vibrance, contrast
    /// and temperature, each -1...1.
    func setColour(saturation: Float, vibrance: Float, contrast: Float, temperature: Float, dither: Float = 0) {
        lookLock.lock()
        colourLook = ColourUniforms(saturation: min(max(saturation, 0), 2),
                                    vibrance: min(max(vibrance, -1), 1),
                                    contrast: min(max(contrast, -1), 1),
                                    temperature: min(max(temperature, -1), 1),
                                    dither: min(max(dither, 0), 2))
        let look = colourLook
        lookLock.unlock()
        lut.update(look)
    }

    private var colour: ColourUniforms {
        lookLock.lock(); defer { lookLock.unlock() }
        return colourLook
    }

    private var sharpen: Float {
        lookLock.lock(); defer { lookLock.unlock() }
        return sharpenLevel
    }

    /// The colour look and sharpening the screen uses right now, so a recording can match it. Any thread.
    var shownLook: (colour: ColourUniforms, sharpen: Float, lut: MTLTexture) {
        lookLock.lock(); defer { lookLock.unlock() }
        return (colourLook, sharpenLevel, lut.texture)
    }

    /// Instant: show each frame the moment it's drawn instead of waiting for the screen's next refresh.
    /// Lowest delay; a thin tear line can show when the picture moves fast.
    var instant = false {
        didSet { layer.displaySyncEnabled = !instant }
    }

    // MARK: - Capture side (capture thread)

    /// Never blocks: replaces whatever frame was waiting with this newer one and wakes the renderer.
    /// With frame generation on, repeats of the same game frame are skipped: the renderer paces
    /// real and generated frames itself.
    func submit(_ buffer: CVPixelBuffer, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval) {
        let isNew = duplicates.isNewFrame(buffer)
        if let test = loopbackRunning { test.seen(mean: duplicates.lastMean, at: arrivalTime) }
        stats.recordCapture(isNew: isNew)
        if isNew { lastNewArrival = arrivalTime }
        // A repeat right after a new frame is the game running below 60: skip it, frame gen fills the gap.
        // A still screen (menu, pause) has no new frames at all: let repeats through so nothing stalls.
        if !isNew && frameGen != nil && arrivalTime - lastNewArrival < 0.05 {
            mailboxLock.lock(); latest = buffer; mailboxLock.unlock()
            return
        }
        mailboxLock.lock()
        let wasEmpty = mailbox == nil
        mailbox = (buffer, captureTime, arrivalTime, isNew, duplicates.lastMotionGrid)
        latest = buffer
        mailboxLock.unlock()
        if wasEmpty { wake.signal() }
    }

    /// The newest frame from the card, for screenshots.
    func latestFrame() -> CVPixelBuffer? {
        mailboxLock.lock(); defer { mailboxLock.unlock() }
        return latest
    }

    private func firstPresent() {
        mailboxLock.lock()
        let first = !firstPresentSent
        firstPresentSent = true
        mailboxLock.unlock()
        if first { onFirstPresent?() }
    }

    // MARK: - Render side (its own thread)

    func startRendering() {
        guard renderThread == nil else { return }
        let thread = Thread { [weak self] in
            while let self {
                self.wake.wait()
                self.applyPacingPolicy()
                // Frozen for Compare: nothing new is drawn, and the frame waiting in the mailbox stays there
                // (so the card stops waking this thread) until the picture goes live again.
                if self.serviceCompare() { continue }
                if self.serviceLoopback() { continue }
                self.mailboxLock.lock()
                let frame = self.mailbox
                self.mailbox = nil
                self.mailboxLock.unlock()
                if let frame {
                    autoreleasepool { self.show(frame) }
                    self.flushTexturesNowAndThen()
                }
            }
        }
        thread.name = "tween.render"
        thread.qualityOfService = .userInteractive
        thread.start()
        renderThread = thread
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat) -> CVMetalTexture? {
        guard let cache = textureCache else { return nil }
        let planar = CVPixelBufferIsPlanar(buffer)
        let w = planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
        let h = planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
        var out: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format, w, h, plane, &out)
        return out
    }

    private var draws = 0
    /// Recent model call times (render thread only). Their median is published as `modelMs`.
    private var recentMidMs: [Double] = []
    /// What the last generated gap decided (diagnostics: "ok 1/2", "pre1/2", "guard", "instant").
    private(set) var lastNote = ""
    /// Median of the last model calls only - `mid` in gen.csv also covers the pacing sleeps, which made the
    /// model look twice as slow as it is in a bare probe on the same frames (6.9 ms). Worked out on the render
    /// thread and only read elsewhere: sorting the array from the stats timer raced the render thread's appends.
    private(set) var modelMs = 0.0
    /// How long a generated frame takes to get from "start drawing" to "committed" (drawable wait + encode
    /// + commit). The pacing sleep subtracts this, otherwise the frame is presented that much after its slot.
    private var drawLeadMs: Double = 4
    /// Share of the frame that moved on its own last gap (0...1); logged so the guard can be tuned from play.
    private(set) var lastLocalShare = 0.0
    private(set) var engineMs = 0.0
    private(set) var wakeMs = 0.0

    // MARK: - Quality measurement (PSNR)

    /// While a measurement runs, three consecutive real frames are collected: the model is given the first
    /// and the third and asked for the one in between, and the result is scored against the middle frame it
    /// never saw. Frame generation pauses for the second or two this takes, so nothing else is disturbed.
    /// All of it is shared by the main thread (start, finish) and the render thread (collect), so it is only
    /// touched under `qualityLock` (uncontended except for the second a measurement runs).
    private let qualityLock = NSLock()
    private var qualitySamplesWanted = 0
    private var qualitySamples: [CVPixelBuffer] = []
    private var qualityMSE = 0.0
    private var qualityCount = 0
    private var qualityAttempts = 0
    private var qualityDone: ((Double?) -> Void)?
    private var qualityBusy = false

    /// Diagnostics: when a request file exists (Diagnostics/dump), the next few real frames are written to
    /// Diagnostics/frames as raw NV12, so a standalone probe can time the model on the card's own pictures
    /// instead of synthetic ones. Nothing happens unless that file is there.
    private var dumpWanted = 0
    private var dumpIndex = 0

    func requestFrameDump(_ count: Int = 3) { dumpWanted = count; dumpIndex = 0 }

    var isMeasuringQuality: Bool {
        qualityLock.lock(); defer { qualityLock.unlock() }
        return qualitySamplesWanted > 0
    }

    /// The Neural model, when it is the selected method - a measurement needs it.
    /// Fast Neural's GPU scaler (nil only if its shader is missing).
    private let resampler: Resampler?
    /// Render thread only: the last two frames scaled for the model, so each real frame is scaled once
    /// (it is the "current" of one gap and the "previous" of the next). Keyed by arrival time, not by the
    /// buffer: the card reuses its buffers, and holding them here would starve its pool.
    private var scaledInputs: [(arrival: CFTimeInterval, small: CVPixelBuffer)] = []
    /// Time to scale one frame for Fast Neural, ms (0 at full size). Diagnostics.
    private(set) var scaleMs = 0.0

    /// `buffer` scaled to `width` x `height` (itself if already that size), cached for the last two frames
    /// so each real frame is scaled at most once. Render thread only.
    private func scaledInput(_ buffer: CVPixelBuffer, arrival: CFTimeInterval, width: Int, height: Int) -> CVPixelBuffer? {
        if CVPixelBufferGetWidth(buffer) == width && CVPixelBufferGetHeight(buffer) == height {
            scaleMs = 0
            return buffer
        }
        if let hit = scaledInputs.first(where: { $0.arrival == arrival && CVPixelBufferGetWidth($0.small) == width && CVPixelBufferGetHeight($0.small) == height }) {
            return hit.small
        }
        guard let small = resampler?.resample(buffer, width: width, height: height) else { return nil }
        scaleMs = resampler?.lastMs ?? 0
        scaledInputs.append((arrival, small))
        if scaledInputs.count > 2 { scaledInputs.removeFirst() }
        return small
    }

    /// `buffer` at the model's size: itself at full size, a GPU-scaled copy for Fast.
    private func modelInput(_ buffer: CVPixelBuffer, arrival: CFTimeInterval, for interpolator: NeuralInterpolator) -> CVPixelBuffer? {
        scaledInput(buffer, arrival: arrival, width: interpolator.width, height: interpolator.height)
    }

    private var neuralInterpolator: NeuralInterpolator? {
        if case .neural(let interpolator)? = frameGen?.method { return interpolator }
        return nil
    }

    /// The model's frame between two real ones at full size: for Fast, made at 720p and scaled back up, so the
    /// score includes what the smaller size loses.
    private func qualityMidpoint(_ first: CVPixelBuffer, _ last: CVPixelBuffer) -> CVPixelBuffer? {
        guard let model = neuralInterpolator else { return nil }
        let w = CVPixelBufferGetWidth(first), h = CVPixelBufferGetHeight(first)
        if model.width == w && model.height == h {
            return model.midpoint(previous: first, previousTime: 0, current: last, currentTime: 0, phase: 0.5)
        }
        guard let resampler,
              let a = resampler.resample(first, width: model.width, height: model.height),
              let b = resampler.resample(last, width: model.width, height: model.height),
              let mid = model.midpoint(previous: a, previousTime: 0, current: b, currentTime: 0, phase: 0.5)
        else { return nil }
        return resampler.resample(mid, width: w, height: h)
    }

    func measureQuality(samples: Int = 8, done: @escaping (Double?) -> Void) {
        qualityLock.lock(); defer { qualityLock.unlock() }
        qualitySamplesWanted = samples
        qualitySamples.removeAll()
        qualityMSE = 0
        qualityCount = 0
        qualityAttempts = 0
        qualityDone = done
    }

    /// Ends a measurement now (the method changed, say), reporting what it has. Main thread.
    func cancelQualityMeasurement() {
        qualityLock.lock()
        let running = qualitySamplesWanted > 0
        qualityLock.unlock()
        if running { finishQuality() }
    }

    /// Main thread: stop measuring, so frame generation resumes, and report the PSNR of what was scored.
    private func finishQuality() {
        qualityLock.lock()
        qualitySamplesWanted = 0
        qualitySamples.removeAll()
        let done = qualityDone
        qualityDone = nil
        let psnr = qualityCount > 0 && qualityMSE > 0
            ? 10 * log10((255.0 * 255.0) / (qualityMSE / Double(qualityCount))) : nil
        qualityLock.unlock()
        done?(psnr)
    }

    /// Render thread: collect and score. Called for each new real frame while a measurement is armed.
    private func collectForQuality(_ buffer: CVPixelBuffer) {
        qualityLock.lock()
        guard qualitySamplesWanted > 0, !qualityBusy else { qualityLock.unlock(); return }
        qualitySamples.append(buffer)
        guard qualitySamples.count == 3 else { qualityLock.unlock(); return }
        let first = qualitySamples[0], middle = qualitySamples[1], last = qualitySamples[2]
        qualitySamples.removeAll()
        qualityBusy = true
        qualityLock.unlock()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var mse: Double?
            if let generated = self.qualityMidpoint(first, last) {
                mse = Self.lumaMSE(generated, middle)
            }
            DispatchQueue.main.async {
                self.qualityLock.lock()
                self.qualityBusy = false
                self.qualityAttempts += 1
                if let mse {
                    self.qualityMSE += mse
                    self.qualityCount += 1
                }
                // Done when enough frames were scored - or after three times as many tries, so a model that is
                // still warming up (or was switched off) can never leave frame generation paused for good.
                let finished = self.qualitySamplesWanted == 0 || self.qualityCount >= self.qualitySamplesWanted
                    || self.qualityAttempts >= self.qualitySamplesWanted * 3
                self.qualityLock.unlock()
                if finished { self.finishQuality() }
            }
        }
    }

    /// Writes the luma and chroma planes of one frame, uncompressed, for an offline probe.
    private func dump(_ buffer: CVPixelBuffer) {
        defer { dumpIndex += 1; if dumpIndex >= dumpWanted { dumpWanted = 0 } }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferIsPlanar(buffer), CVPixelBufferGetPlaneCount(buffer) >= 2,
              let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let c = CVPixelBufferGetBaseAddressOfPlane(buffer, 1) else { return }
        let folder = DiagnosticsFolder.url.appendingPathComponent("frames")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let yw = CVPixelBufferGetWidthOfPlane(buffer, 0), yh = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let yr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let cw = CVPixelBufferGetWidthOfPlane(buffer, 1), ch = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let cr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        var out = Data()
        for row in 0..<yh { out.append(y.assumingMemoryBound(to: UInt8.self) + row * yr, count: yw) }
        for row in 0..<ch { out.append(c.assumingMemoryBound(to: UInt8.self) + row * cr, count: cw * 2) }
        try? out.write(to: folder.appendingPathComponent("frame\(dumpIndex).bin"))
        let meta = "\(yw) \(yh) \(cw) \(ch) \(dumpIndex)\n"
        try? meta.write(to: folder.appendingPathComponent("frame\(dumpIndex).txt"), atomically: true, encoding: .utf8)
    }

    /// Mean squared error over the luma plane: the standard way to score a rebuilt frame.
    private static func lumaMSE(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double? {
        let w = min(CVPixelBufferGetWidthOfPlane(a, 0), CVPixelBufferGetWidthOfPlane(b, 0))
        let h = min(CVPixelBufferGetHeightOfPlane(a, 0), CVPixelBufferGetHeightOfPlane(b, 0))
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
        }
        guard let pa = CVPixelBufferGetBaseAddressOfPlane(a, 0),
              let pb = CVPixelBufferGetBaseAddressOfPlane(b, 0) else { return nil }
        let ra = CVPixelBufferGetBytesPerRowOfPlane(a, 0)
        let rb = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        var total = 0.0
        for y in stride(from: 0, to: h, by: 2) {
            let rowA = pa.assumingMemoryBound(to: UInt8.self) + y * ra
            let rowB = pb.assumingMemoryBound(to: UInt8.self) + y * rb
            for x in stride(from: 0, to: w, by: 2) {
                let d = Double(Int(rowA[x]) - Int(rowB[x]))
                total += d * d
            }
        }
        return total / Double((w / 2) * (h / 2))
    }

    private let visibilityLock = NSLock()
    private var visible = true
    private var resyncNeeded = false

    /// Whether the window is on screen right now (reported by the view).
    var isOnScreen: Bool {
        visibilityLock.lock(); defer { visibilityLock.unlock() }
        return visible
    }

    /// Called by the view when the window appears, hides, minimises or moves to another Space.
    func setVisible(_ isVisible: Bool) {
        visibilityLock.lock()
        let changed = isVisible != visible
        visible = isVisible
        if changed && isVisible { resyncNeeded = true }
        visibilityLock.unlock()
        guard changed else { return }
        updateMotionGrids()
        if isVisible { wake.signal() }
    }

    /// Render thread only: false while the window is hidden. On the first visible frame the pacing
    /// history is thrown away, so the picture comes back at once instead of being paced against a frame
    /// from minutes ago.
    private func consumeVisibility() -> Bool {
        visibilityLock.lock()
        defer { visibilityLock.unlock() }
        guard visible else { return false }
        if resyncNeeded { resyncNeeded = false; lastReal = nil; pacer.reset() }
        return true
    }

    /// The texture cache keeps a texture and its buffer per source frame. With a card that hands out a
    /// fresh buffer every frame instead of recycling a small pool, that grows with the session: measured
    /// at ~2 MB a minute. Flushing every couple of seconds keeps it flat, and re-making two textures
    /// costs less than the growth did.
    private func flushTexturesNowAndThen() {
        draws &+= 1
        guard draws % 120 == 0, let cache = textureCache else { return }
        CVMetalTextureCacheFlush(cache, 0)
        resampler?.flush()
        stillGuard?.flush()
    }

    /// Shows a real frame. With frame generation on, first makes and shows the frame(s) between the previous
    /// real frame and this one, then shows this one at the end of the gap, so the frames come out evenly
    /// spaced. Gaps that are too short or too long (a pause, a menu, a dropped signal) are left alone.
    private func show(_ frame: Frame) {
        // Nothing on screen means nothing to pace: minimised (or on another Space) the window gets no
        // drawables, and drawing plus the model would cost a third of a core for frames nobody sees.
        guard consumeVisibility() else { return }
        let showBegan = CACurrentMediaTime()
        let recorder = self.recorder
        if frame.isNew && dumpWanted > 0 { dump(frame.buffer) }
        if frame.isNew && isMeasuringQuality { collectForQuality(frame.buffer) }
        // A measurement pauses generation so the frames it looks at are the card's own, undistributed.
        guard let fg = frameGen, frame.isNew, !isMeasuringQuality else {
            if frameGen == nil { lastReal = nil; lastPair = nil; scaledInputs.removeAll(); pacer.reset() }   // nothing to compare: hold no buffers
            draw(frame.buffer, captureTime: frame.captureTime, arrivalTime: frame.arrivalTime)
            recorder?.append(left: frame.buffer, right: frame.buffer, time: frame.arrivalTime)
            return
        }
        defer { lastReal = frame }
        if case .lookahead = fg.method {
            showLookahead(frame, target: fg.target, showBegan: showBegan)
            return
        }
        guard case .neural(let interpolator) = fg.method else { return }
        var row: GenLog.Row?
        if let prev = lastReal {
            let gap = frame.arrivalTime - prev.arrivalTime
            // Neural needs ~16 ms to make a frame, so a 60 fps gap (16.7 ms) cannot be filled: it would only
            // fall behind and add delay. Lookahead handles those, because nothing waits for the model.
            let worthFilling = gap > 0.025 && gap < 0.070
            if worthFilling {
                var r = GenLog.Row()
                r.gap = gap * 1000
                r.queue = (showBegan - frame.arrivalTime) * 1000
                r.idle = (showBegan - lastShowEnd) * 1000
                // Measure the camera's speed every gap, before deciding anything: this used to run inside the
                // generation loop, so once a fast turn latched `lastGapFast` the measurement stopped happening
                // and the skip could never clear - frame generation stayed off for good. ~0.45 ms, once per gap.
                let guardSetting = motionGuard
                var motion: MotionEstimator.Motion?
                if guardSetting != nil, let before = prev.grid, let after = frame.grid {
                    let estimateBegan = CACurrentMediaTime()
                    motion = MotionEstimator.estimate(previous: before, current: after)
                    r.est = (CACurrentMediaTime() - estimateBegan) * 1000
                }
                // A turn that was already too fast for a generated frame last gap is still too fast now:
                // don't make one. The real frame goes up as soon as it arrives (~6 ms instead of ~37).
                let tooFast = guardSetting.flatMap { g in
                    motion.map { $0.pixels > g.pixels || $0.error > g.cutError || $0.localShare > g.localShare }
                } ?? false
                if let m = motion { lastLocalShare = m.localShare }
                if let m = motion, let g = guardSetting {
                    // Which limit fired, so a session's motion.txt says what the skips were for.
                    let why = m.pixels > g.pixels ? "slide" : m.error > g.cutError ? "leftover" : m.localShare > g.localShare ? "local" : nil
                    motionLog.record(m, guarded: tooFast, why: why)
                }
                let skipMid = guardSetting?.holdNext == true && lastGapFast
                lastGapFast = tooFast
                // How many slots this gap has for the chosen target: the real frame plus the generated ones.
                let gameFPS = 1 / gap
                // Round, not floor: a 30 FPS game measured at 29.8 makes 90/29.8 = 3.02 and 90/30.2 = 2.98,
                // and floor() turned that noise into a different number of frames from gap to gap.
                var slots = min(4, max(1, Int((Double(fg.target.rawValue) / gameFPS).rounded())))
                var wanted = min(slots - 1, 3)
                // A dropped game frame makes a long gap (50 ms when a 30 FPS game slips to ~27), which asks
                // for two frames at 60. The model can't make two in time there, so the gap ended in a hole
                // or late frames: the stutter heavy scenes showed. Make as many evenly spaced frames as fit
                // instead, usually one at the halfway point. Only at 60, and only on those long gaps: a
                // steady 30 FPS game asks for one frame and is never touched.
                var fitted = false
                if wanted > 1, fg.target == .fps60, fillDrops {
                    let fit = Self.framesThatFit(wanted: wanted, gap: gap, elapsed: showBegan - frame.arrivalTime,
                                                 modelCost: max(modelMs, 8) / 1000, drawLead: drawLeadMs / 1000)
                    if fit < wanted { wanted = fit; slots = fit + 1; fitted = true }
                }
                let adaptive = adaptivePacing
                let pacedGap = adaptive ? pacer.pacedGap(for: gap) : gap
                let slot = pacedGap / Double(slots)
                let midBegan = CACurrentMediaTime()
                var reason = "none"
                var made = 0
                var lastDrawn: DrawTiming?
                var gapLead = 0.0
                // Fast Neural: the model works on 720p copies made on the GPU; full size passes straight through.
                let modelPrev = wanted > 0 && !skipMid && !tooFast ? modelInput(prev.buffer, arrival: prev.arrivalTime, for: interpolator) : nil
                let modelCur = modelPrev == nil ? nil : modelInput(frame.buffer, arrival: frame.arrivalTime, for: interpolator)
                if wanted > 0 && !skipMid && !tooFast, modelCur == nil { reason = "scale" }
                let stillParams = stillGuardParams
                if stillParams == nil { stillShare = 0; stillMs = 0 }
                if let modelPrev, let modelCur {
                    for index in 1...wanted {
                        // Best effort: make a frame only if its moment has not already gone by. Timing the
                        // call against the slot up front used to reject nearly every gap - the render thread
                        // starts each gap a few milliseconds late, because it was drawing the previous real
                        // frame - so this asks the only question that matters: is there still time to show it?
                        let baseDeadline = frame.arrivalTime + Double(index) * slot
                        if CACurrentMediaTime() > baseDeadline { reason = "pre\(index)"; break }
                        let callBegan = CACurrentMediaTime()
                        guard let mid = interpolator.midpoint(previous: modelPrev, previousTime: prev.arrivalTime,
                                                              current: modelCur, currentTime: frame.arrivalTime,
                                                              phase: Double(index) / Double(slots)) else { reason = "nil\(index)"; break }
                        let now = CACurrentMediaTime()
                        recentMidMs.append((now - callBegan) * 1000)
                        engineMs = interpolator.lastEngineMs
                        wakeMs = interpolator.lastWakeMs
                        if recentMidMs.count > 12 { recentMidMs.removeFirst() }
                        modelMs = recentMidMs.sorted()[recentMidMs.count / 2]
                        // Still guard: before the pacing sleep, so its fraction of a millisecond comes out of
                        // the wait. Against the full-size real frames, whatever size the model worked at.
                        var workDone = now
                        if let still = stillParams, let stillGuard {
                            // Queued ahead of the draw on the same queue, so the GPU runs it first without this
                            // thread waiting; only the recorder, on its own queue, needs it finished up front.
                            if stillGuard.apply(to: mid, previous: prev.buffer, current: frame.buffer,
                                                pair: (prev.arrivalTime, frame.arrivalTime), params: still,
                                                wait: recorder != nil) {
                                stillShare = stillGuard.stillShare
                                stillMs = stillGuard.gpuMs
                            } else {
                                stillMs = -1   // couldn't run (a frame format it doesn't handle): shows in live.log
                            }
                            workDone = CACurrentMediaTime()
                        }
                        if adaptive && index == 1 {
                            gapLead = pacer.recordWork(workDone - showBegan, slot: slot, slots: slots)
                        }
                        // Sleep to the slot *minus* the time the draw itself costs, so the frame is presented
                        // at the slot rather than a few milliseconds after it (that late-by-a-draw pattern is
                        // what makes the spacing wobble).
                        let deadline = baseDeadline - gapLead
                        let wait = deadline - CACurrentMediaTime() - drawLeadMs / 1000
                        if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                        lastDrawn = draw(mid, captureTime: frame.captureTime, arrivalTime: frame.arrivalTime, generated: true)
                        let at = Double(index) / Double(slots)
                        recorder?.append(left: prev.buffer, right: mid, time: prev.arrivalTime + gap * at)
                        // Two references swapped, nothing copied or drawn: what Compare freezes on.
                        lastPair = (prev.buffer, mid)
                        made += 1
                        if let drawn = lastDrawn {
                            let measured = drawn.drawableWaitMs + drawn.encodeMs + drawn.commitMs
                            drawLeadMs = drawLeadMs * 0.8 + measured * 0.2
                        }
                    }
                }
                let midTime = CACurrentMediaTime()
                r.mid = (midTime - midBegan) * 1000   // whole gap step: model calls plus the sleeps between
                r.midPool = interpolator.lastPoolMs
                r.midProc = interpolator.lastProcessMs
                if let drawn = lastDrawn {
                    r.midND = drawn.drawableWaitMs
                    r.midDraw = drawn.drawableWaitMs + drawn.encodeMs + drawn.commitMs
                    r.midEncode = drawn.encodeMs
                    r.midCommit = drawn.commitMs
                    r.midPres = drawn.present
                }
                if made > 0 {
                    r.note = "ok \(made)/\(slots)" + (fitted ? "f" : "")
                } else if tooFast {
                    r.note = skipMid ? "instant" : "guard"
                    stats.recordGuarded()
                    recorder?.append(left: prev.buffer, right: prev.buffer, time: (prev.arrivalTime + frame.arrivalTime) / 2)
                } else {
                    r.note = "\(reason)/\(slots)"
                }
                lastNote = r.note
                // Performance status: of the gaps that asked for frames (not skipped by the guard), how many
                // came out short because the model ran out of time.
                if wanted > 0, !tooFast, !skipMid {
                    let late = made < wanted && (reason.hasPrefix("pre") || reason.hasPrefix("nil"))
                    generationTally.lock(); generationAsked += 1; if late { generationLate += 1 }; generationTally.unlock()
                }
                // Even pacing: the real frame closes the gap. If the thread is already behind, give up to
                // 4 ms of that spacing back so a queue cannot build.
                // A stable 60 means every half-gap slot shows *something*. When the model could not make a
                // frame in time, show the real frame again at the halfway slot: identical picture, but the
                // spacing stays one display frame instead of collapsing into a 33 ms hole and back.
                if made == 0, !tooFast, gap > 0.02, slots > 1 {
                    let slotDeadline = frame.arrivalTime + slot
                    let wait = slotDeadline - CACurrentMediaTime() - drawLeadMs / 1000
                    if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                    if CACurrentMediaTime() < slotDeadline + gap * 0.35 {
                        lastDrawn = draw(frame.buffer, captureTime: frame.captureTime,
                                         arrivalTime: frame.arrivalTime, generated: false)
                        if let drawn = lastDrawn {
                            drawLeadMs = drawLeadMs * 0.8 + (drawn.drawableWaitMs + drawn.encodeMs + drawn.commitMs) * 0.2
                        }
                    }
                }

                if made > 0 {
                    let backlog = max(showBegan - frame.arrivalTime, 0)
                    let drawTrim = adaptive ? drawLeadMs / 1000 : 0
                    let deadline = frame.arrivalTime + pacedGap - gapLead - min(backlog, 0.004) - drawTrim
                    let wait = deadline - CACurrentMediaTime()
                    r.sleepAsked = wait * 1000
                    let sleptAt = CACurrentMediaTime()
                    if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
                    r.slp = (CACurrentMediaTime() - sleptAt) * 1000
                }
                row = r
            }
        }
        let drawn = draw(frame.buffer, captureTime: frame.captureTime, arrivalTime: frame.arrivalTime)
        let showEnd = CACurrentMediaTime()
        lastShowEnd = showEnd
        if var r = row {
            r.realND = drawn?.drawableWaitMs ?? .nan
            if let drawn {
                r.realDraw = drawn.drawableWaitMs + drawn.encodeMs + drawn.commitMs
                r.realEncode = drawn.encodeMs
                r.realCommit = drawn.commitMs
            }
            r.realPres = drawn?.present
            r.realTotal = drawn?.total
            r.busy = (showEnd - showBegan) * 1000
            genLog.record(r)
        }
        recorder?.append(left: frame.buffer, right: frame.buffer, time: frame.arrivalTime)
    }

    // MARK: - Frame drops

    /// Real-time pacing: the render thread runs under a time-constraint policy, so its pacing sleeps wake on
    /// time. Measured offline (`usleep` toward an 8 ms deadline, 600 tries): an ordinary `.userInteractive`
    /// thread wakes ~2 ms late (p50 1.9, p99 2.0, idle or loaded), a time-constraint one 0.003-0.015 ms late.
    /// The kernel demotes a real-time thread that overruns its budget, so a stuck draw can't hog a core.
    var realtimePacing: Bool {
        get { fillDropsLock.lock(); defer { fillDropsLock.unlock() }; return realtimeWanted }
        set { fillDropsLock.lock(); realtimeWanted = newValue; fillDropsLock.unlock() }
    }
    private var realtimeWanted = true
    /// Render thread only: the policy the thread has now.
    private var realtimeApplied = false

    /// Render thread: switch the thread's scheduling when the setting changed.
    private func applyPacingPolicy() {
        let want = realtimePacing
        guard want != realtimeApplied else { return }
        realtimeApplied = want
        _ = Self.setRenderThreadRealtime(want)
    }

    /// One wake per 60 Hz frame, up to 5 ms of CPU in it, done within the frame. Blocking (the model, a drawable)
    /// does not count against the 5 ms. Off puts the thread back to the standard policy at `.userInteractive`.
    @discardableResult
    static func setRenderThreadRealtime(_ on: Bool) -> Bool {
        let thread = pthread_mach_thread_np(pthread_self())
        guard on else {
            var standard = thread_standard_policy_data_t()
            let ok = withUnsafeMutablePointer(to: &standard) {
                $0.withMemoryRebound(to: integer_t.self, capacity: 1) {
                    thread_policy_set(thread, thread_policy_flavor_t(THREAD_STANDARD_POLICY), $0, 0)
                }
            } == KERN_SUCCESS
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
            return ok
        }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        func ticks(_ ms: Double) -> UInt32 { UInt32(ms * 1e6 * Double(timebase.denom) / Double(timebase.numer)) }
        var policy = thread_time_constraint_policy_data_t(period: ticks(1000.0 / 60), computation: ticks(5),
                                                          constraint: ticks(1000.0 / 60), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy_data_t>.size / MemoryLayout<integer_t>.size)
        return withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(thread, thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        } == KERN_SUCCESS
    }

    private let fillDropsLock = NSLock()
    private var fillDropsSetting = true
    private var adaptivePacingSetting = true
    /// Smooth frame drops (Frame Gen panel): fit the generated frames to what the model can make in a long gap.
    var fillDrops: Bool {
        get { fillDropsLock.lock(); defer { fillDropsLock.unlock() }; return fillDropsSetting }
        set { fillDropsLock.lock(); fillDropsSetting = newValue; fillDropsLock.unlock() }
    }
    /// Adaptive pacing: smooth USB arrival jitter and shift generated + real frames earlier when the model
    /// finishes with headroom, keeping 16.7 ms spacing while cutting delay.
    var adaptivePacing: Bool {
        get { fillDropsLock.lock(); defer { fillDropsLock.unlock() }; return adaptivePacingSetting }
        set { fillDropsLock.lock(); adaptivePacingSetting = newValue; fillDropsLock.unlock() }
    }

    /// Smooths the capture gap and shifts generated + real frame deadlines earlier when the model finishes
    /// well before the half-gap slot (e.g., Fast Neural at ~5.5 ms vs 16.7 ms). Both frames shift by the same
    /// `phaseLead`, so spacing stays an even `pacedGap / 2` while delay drops and queue collisions vanish.
    struct AdaptivePacer {
        private(set) var smoothedGap = 0.0
        private(set) var phaseLead = 0.0
        private var recentWork: [Double] = []
        /// Extra headroom above the 85th-percentile work time so small model wobbles don't miss the slot.
        static let headroom = 0.0015
        /// Most the phase offset can move in one gap (0.5 ms), so transitions are invisible.
        static let maxStep = 0.0005

        mutating func reset() {
            smoothedGap = 0
            phaseLead = 0
            recentWork.removeAll(keepingCapacity: true)
        }

        /// Exponentially smoothed gap for steady rates; jumps immediately on a real rate change or dropped frame.
        mutating func pacedGap(for rawGap: Double) -> Double {
            if smoothedGap == 0 || abs(rawGap - smoothedGap) > smoothedGap * 0.20 {
                smoothedGap = rawGap
            } else {
                smoothedGap = smoothedGap * 0.85 + rawGap * 0.15
            }
            return smoothedGap
        }

        /// Updates the phase lead from this gap's work time (guard + scale + model, seconds) and returns it.
        mutating func recordWork(_ workSeconds: Double, slot: Double, slots: Int) -> Double {
            recentWork.append(workSeconds)
            if recentWork.count > 16 { recentWork.removeFirst() }
            let wanted: Double
            if slots == 2 {
                let sorted = recentWork.sorted()
                let p85 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.85))]
                wanted = max(0, min(slot - (p85 + Self.headroom), slot * 0.65))
            } else {
                wanted = 0
            }
            let delta = wanted - phaseLead
            if abs(delta) <= Self.maxStep {
                phaseLead = wanted
            } else {
                phaseLead += delta > 0 ? Self.maxStep : -Self.maxStep
            }
            return phaseLead
        }
    }

    /// The most evenly spaced frames, up to `wanted`, the model can make in time: frame i of k is due at
    /// i/(k+1) of the gap (minus the draw's own lead), and the model needs `modelCost` per frame from
    /// `elapsed` (how late into the gap the work starts). All in seconds. Never below one.
    static func framesThatFit(wanted: Int, gap: Double, elapsed: Double, modelCost: Double, drawLead: Double) -> Int {
        var k = wanted
        while k > 1 {
            let fits = (1...k).allSatisfy { i in
                Double(i) * gap / Double(k + 1) - drawLead >= elapsed + Double(i) * modelCost
            }
            if fits { break }
            k -= 1
        }
        return max(k, 1)
    }

    // MARK: - Loopback delay test

    private let loopbackLock = NSLock()
    private var loopbackRequest: ((LoopbackTest.Result?) -> Void)?
    private var loopbackTest: LoopbackTest?
    /// The test being fed by the capture thread, if one is running.
    private var loopbackRunning: LoopbackTest? {
        loopbackLock.lock(); defer { loopbackLock.unlock() }
        return loopbackTest
    }

    /// Flashes the window black and white `flips` times, `period` seconds apart, and reports how long each
    /// flip took to come back in through the card. `done` is called on the render thread.
    func runLoopback(done: @escaping (LoopbackTest.Result?) -> Void) {
        loopbackLock.lock(); loopbackRequest = done; loopbackLock.unlock()
        wake.signal()
    }

    /// Render thread: runs a requested test to the end (~6 s), drawing nothing else meanwhile.
    private func serviceLoopback() -> Bool {
        loopbackLock.lock()
        let done = loopbackRequest
        loopbackRequest = nil
        loopbackLock.unlock()
        guard let done else { return false }

        let test = LoopbackTest()
        duplicates.wantsMean = true
        loopbackLock.lock(); loopbackTest = test; loopbackLock.unlock()
        let flips = 12, period = 0.5
        for i in 0..<flips {
            let white = i % 2 == 0
            let began = CACurrentMediaTime()
            autoreleasepool { drawSolid(white: white, test: test) }
            let wait = began + period - CACurrentMediaTime()
            if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
        }
        loopbackLock.lock(); loopbackTest = nil; loopbackLock.unlock()
        duplicates.wantsMean = false
        lastReal = nil   // pace from the next live frame
        pacer.reset()
        done(test.result)
        wake.signal()     // show the live picture again straight away
        return true
    }

    private func drawSolid(white: Bool, test: LoopbackTest) {
        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        let v: Double = white ? 1 : 0
        pass.colorAttachments[0].clearColor = MTLClearColor(red: v, green: v, blue: v, alpha: 1)
        commands.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        drawable.addPresentedHandler { shown in
            if shown.presentedTime > 0 { test.flipped(white: white, at: shown.presentedTime) }
        }
        commands.present(drawable)
        commands.commit()
    }

    // MARK: - Interactive Compare

    /// The last generated frame and the real frame before it (the one on screen without frame generation at
    /// that moment). Kept as two references, replaced every generated gap; render thread only.
    private var lastPair: (real: CVPixelBuffer, generated: CVPixelBuffer)?
    private var frozenPair: (real: CVPixelBuffer, generated: CVPixelBuffer)?   // render thread only
    private let compareLock = NSLock()
    private var compareWanted = false
    private var compareDirty = false
    private var compareDivider: Float = 0.5
    private var compareStarted: ((Bool) -> Void)?
    private var compareStill: CVPixelBuffer?
    private var compareRestart = false

    /// Freezes the picture on the last generated frame and its real frame. `done(false)` when there is none
    /// yet (Neural hasn't made a frame this session). Called on the render thread.
    /// With `still`, freezes on that one frame instead, full width (Live Text).
    func beginCompare(divider: Float, still: CVPixelBuffer? = nil, done: @escaping (Bool) -> Void) {
        compareLock.lock()
        compareWanted = true
        compareStill = still
        compareRestart = true   // Compare straight into Live Text (or back) freezes anew
        compareDivider = divider
        compareDirty = true
        compareStarted = done
        compareLock.unlock()
        wake.signal()
    }

    /// Back to the live picture.
    func endCompare() {
        compareLock.lock(); compareWanted = false; compareLock.unlock()
        wake.signal()
    }

    /// Where the divider is, 0 (all generated) to 1 (all real), across the picture.
    func setCompareDivider(_ x: Float) {
        compareLock.lock()
        let changed = compareWanted && x != compareDivider
        compareDivider = x
        if changed { compareDirty = true }
        compareLock.unlock()
        if changed { wake.signal() }
    }

    /// The window changed size: a frozen picture has to be drawn again to fill it.
    func drawableChanged() {
        compareLock.lock()
        let wanted = compareWanted
        if wanted { compareDirty = true }
        compareLock.unlock()
        if wanted { wake.signal() }
    }

    /// Render thread: true while frozen (the caller then draws nothing live).
    private func serviceCompare() -> Bool {
        compareLock.lock()
        let wanted = compareWanted, dirty = compareDirty, divider = compareDivider
        let started = compareStarted
        let still = compareStill
        let restart = compareRestart
        compareRestart = false
        compareDirty = false
        compareStarted = nil
        compareStill = nil
        if wanted && frozenPair == nil && lastPair == nil && still == nil { compareWanted = false }
        compareLock.unlock()

        guard wanted else {
            if frozenPair != nil {
                frozenPair = nil
                lastReal = nil      // pace from the next frame, not one from before the freeze
                pacer.reset()
                wake.signal()       // the mailbox may already hold a frame: show it now
            }
            return false
        }
        if restart { frozenPair = nil }
        if frozenPair == nil {
            frozenPair = still.map { ($0, $0) } ?? lastPair
            started?(frozenPair != nil)
            guard frozenPair != nil else { return false }
        }
        if dirty, let pair = frozenPair { autoreleasepool { drawCompare(pair, divider: divider) } }
        return true
    }

    /// Real frame left of the divider, generated frame right of it: the same shader as the live picture
    /// (Look and sharpening included), drawn twice with a scissor. Only runs while frozen.
    private func drawCompare(_ pair: (real: CVPixelBuffer, generated: CVPixelBuffer), divider: Float) {
        let size = layer.drawableSize
        guard size.width > 0, size.height > 0,
              let realY = texture(pair.real, plane: 0, format: .r8Unorm), let realC = texture(pair.real, plane: 1, format: .rg8Unorm),
              let genY = texture(pair.generated, plane: 0, format: .r8Unorm), let genC = texture(pair.generated, plane: 1, format: .rg8Unorm),
              let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }

        let frameAspect = Float(CVPixelBufferGetWidth(pair.real)) / Float(CVPixelBufferGetHeight(pair.real))
        var scale = Self.fitScale(frameAspect: frameAspect, viewAspect: Float(size.width / size.height))
        let split = Self.compareSplitX(divider: divider, scaleX: scale.x, drawableWidth: Int(size.width))
        // The original (left) is the card's picture exactly as it came in: no colour look, sharpening or deband,
        // so the difference Tween makes is plain to see. The right side is what Tween shows.
        let shownSharpen = sharpen, shownColour = self.colour
        encoder.setRenderPipelineState(nv12Pipeline)
        encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.setFragmentTexture(lut.texture, index: 3)
        let height = Int(size.height)
        for (y, c, x, w) in [(realY, realC, 0, split), (genY, genC, split, Int(size.width) - split)] where w > 0 {
            let original = x == 0
            var sharpenAmount: Float = original ? 0 : shownSharpen
            var colour = original ? Self.untouched : shownColour
            encoder.setFragmentBytes(&sharpenAmount, length: MemoryLayout<Float>.stride, index: 1)
            encoder.setFragmentBytes(&colour, length: MemoryLayout<ColourUniforms>.stride, index: 2)
            encoder.setScissorRect(MTLScissorRect(x: x, y: 0, width: w, height: height))
            encoder.setFragmentTexture(CVMetalTextureGetTexture(y), index: 0)
            encoder.setFragmentTexture(CVMetalTextureGetTexture(c), index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        commands.present(drawable)
        let textures = [realY, realC, genY, genC]
        commands.addCompletedHandler { _ in _ = textures; _ = pair }
        commands.commit()
    }

    /// How much of the view the picture fills, keeping its aspect (black bars on the long side).
    static func fitScale(frameAspect: Float, viewAspect: Float) -> SIMD2<Float> {
        viewAspect > frameAspect ? SIMD2<Float>(frameAspect / viewAspect, 1) : SIMD2<Float>(1, viewAspect / frameAspect)
    }

    /// The drawable column where the real frame ends: `divider` of the way across the picture, which sits
    /// centred in the drawable and `scaleX` of its width.
    static func compareSplitX(divider: Float, scaleX: Float, drawableWidth: Int) -> Int {
        let w = Float(drawableWidth)
        let left = w * (1 - scaleX) / 2
        let x = left + min(max(divider, 0), 1) * w * scaleX
        return min(max(Int(x.rounded()), 0), drawableWidth)
    }

    /// Lookahead: the real frame goes up the moment it arrives, and a predicted frame — the same frame
    /// pushed forward along the camera's motion — fills the second half of the gap. Nothing here holds
    /// the real frame back.
    private func showLookahead(_ frame: Frame, target: FrameGenTarget, showBegan: CFTimeInterval) {
        let recorder = self.recorder
        var r = GenLog.Row()
        r.queue = (showBegan - frame.arrivalTime) * 1000
        let realDraw = draw(frame.buffer, captureTime: frame.captureTime, arrivalTime: frame.arrivalTime)
        r.realND = realDraw?.drawableWaitMs ?? .nan
        r.realPres = realDraw?.present
        r.realTotal = realDraw?.total
        recorder?.append(left: frame.buffer, right: frame.buffer, time: frame.arrivalTime)
        guard let prev = lastReal else { return }
        let gap = frame.arrivalTime - prev.arrivalTime
        r.gap = gap * 1000
        guard gap > 0.010, gap < 0.070, (Double(target.rawValue) > 60 / gap - 1 || gap > 0.025) else {
            genLog.record(withNote(&r, "idle"))
            return
        }

        // Run Vision optical flow at half-size (960×540): smaller inputs hit the same ~17 ms fixed Vision
        // overhead, so half-size keeps motion detail while cutting GPU/bandwidth work. The picture drawn on
        // screen stays full 1080p.
        let flowPrev = scaledInput(prev.buffer, arrival: prev.arrivalTime, width: 960, height: 540) ?? prev.buffer
        let flowCur = scaledInput(frame.buffer, arrival: frame.arrivalTime, width: 960, height: 540) ?? frame.buffer

        // The flow runs while the real frame is already on screen; the predicted frame is due half a gap later.
        let flowBegan = CACurrentMediaTime()
        let field = motionField.estimate(previous: flowPrev, current: flowCur)
        let pacedGap = adaptivePacing ? pacer.pacedGap(for: gap) : gap
        let due = frame.arrivalTime + pacedGap / 2
        let wait = due - CACurrentMediaTime() - drawLeadMs / 1000
        r.sleepAsked = wait * 1000
        let sleptAt = CACurrentMediaTime()
        if wait > 0 { usleep(useconds_t(wait * 1_000_000)) }
        r.slp = (CACurrentMediaTime() - sleptAt) * 1000
        // Vision optical flow has ~17-20 ms fixed latency on this Mac; waiting up to 8 ms past the midpoint
        // (still ~8 ms before the next real frame) catches it instead of timing out at 19.7 ms and dropping to 30 fps.
        let flow = field.wait(0.008)
        r.mid = (CACurrentMediaTime() - flowBegan) * 1000
        if let flow {
            // Predict as far ahead as this frame will actually be on screen: half a gap normally, a little
            // more when the flow was slow (60 fps games), never past the next real frame.
            let lead = (CACurrentMediaTime() - frame.arrivalTime) / pacedGap
            let phase = Float(min(max(lead, 0.05), 0.9))
            let drawn = draw(frame.buffer, captureTime: frame.captureTime, arrivalTime: frame.arrivalTime,
                             generated: true, motion: flow, phase: phase)
            if let drawn {
                let measured = drawn.drawableWaitMs + drawn.encodeMs + drawn.commitMs
                drawLeadMs = drawLeadMs * 0.8 + measured * 0.2
            }
        }
        r.busy = (CACurrentMediaTime() - showBegan) * 1000
        genLog.record(withNote(&r, flow == nil ? "miss" : "warp"))
    }

    private func withNote(_ row: inout GenLog.Row, _ note: String) -> GenLog.Row {
        row.note = note
        return row
    }

    /// Where a draw spent its time: everything up to a drawable (`drawableWaitMs`, which includes
    /// wrapping the frame as a texture), then commit → on screen (`present`) and arrival → on screen (`total`).
    private struct DrawTiming {
        var drawableWaitMs = Double.nan
        var encodeMs = Double.nan
        var commitMs = Double.nan
        let present = GenLog.Mark()
        let total = GenLog.Mark()
    }

    @discardableResult
    private func draw(_ buffer: CVPixelBuffer, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval,
                      generated: Bool = false, motion: CVPixelBuffer? = nil, phase: Float = 0) -> DrawTiming? {
        let began = CACurrentMediaTime()
        let size = layer.drawableSize
        guard size.width > 0, size.height > 0 else { return nil }

        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        var pipeline: MTLRenderPipelineState
        let tex0: CVMetalTexture
        var tex1: CVMetalTexture?
        var flowTexture: CVMetalTexture?
        switch pixelFormat {
        case kCVPixelFormatType_422YpCbCr8_yuvs:
            guard let t = texture(buffer, plane: 0, format: .gbgr422) else { return nil }
            tex0 = t; pipeline = yuy2Pipeline
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            guard let y = texture(buffer, plane: 0, format: .r8Unorm),
                  let c = texture(buffer, plane: 1, format: .rg8Unorm) else { return nil }
            tex0 = y; tex1 = c; pipeline = nv12Pipeline
        default:
            guard let t = texture(buffer, plane: 0, format: .bgra8Unorm) else { return nil }
            tex0 = t; pipeline = rgbPipeline
        }

        // Lookahead: push the picture forward along the motion field, if there is one and the frame is NV12.
        var warpParams = SIMD3<Float>(phase, 1, 1)
        if let motion, pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange {
            if let flow = texture(motion, plane: 0, format: .rg32Float) {
                flowTexture = flow
                pipeline = warpPipeline
                warpParams = SIMD3<Float>(phase * flowPixelsPerUnit,
                                          1 / Float(CVPixelBufferGetWidth(motion)),
                                          1 / Float(CVPixelBufferGetHeight(motion)))
            }
        }

        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return nil }
        var timing = DrawTiming(drawableWaitMs: (CACurrentMediaTime() - began) * 1000)

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let frameAspect = Float(width) / Float(height)
        let viewAspect = Float(size.width / size.height)
        var scale = Self.fitScale(frameAspect: frameAspect, viewAspect: viewAspect)

        // When the 16:9 picture covers the entire drawable (the normal case), skip the tile clear.
        let fillsDrawable = scale.x >= 0.999 && scale.y >= 0.999
        // A fresh descriptor every frame (about a microsecond). A reused one kept the last drawable's texture
        // alive after it was presented, which Apple says never to do: Core Animation frees drawables on the
        // main thread, and Tween crashed there once, on 2026-12-09 (objc_release in CA::Transaction::commit).
        let renderPass = MTLRenderPassDescriptor()
        renderPass.colorAttachments[0].texture = drawable.texture
        renderPass.colorAttachments[0].loadAction = fillsDrawable ? .dontCare : .clear
        renderPass.colorAttachments[0].storeAction = .store
        renderPass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        let encodeBegan = CACurrentMediaTime()
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: renderPass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        var sharpenAmount = sharpen
        encoder.setFragmentBytes(&sharpenAmount, length: MemoryLayout<Float>.stride, index: 1)
        var colour = self.colour
        encoder.setFragmentBytes(&colour, length: MemoryLayout<ColourUniforms>.stride, index: 2)
        encoder.setFragmentTexture(lut.texture, index: 3)
        encoder.setFragmentTexture(CVMetalTextureGetTexture(tex0), index: 0)
        if let tex1 { encoder.setFragmentTexture(CVMetalTextureGetTexture(tex1), index: 1) }
        if let flowTexture {
            encoder.setFragmentTexture(CVMetalTextureGetTexture(flowTexture), index: 2)
            encoder.setFragmentBytes(&warpParams, length: MemoryLayout<SIMD3<Float>>.stride, index: 0)
        }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        timing.encodeMs = (CACurrentMediaTime() - encodeBegan) * 1000

        let stats = self.stats
        let committed = CACurrentMediaTime()
        let presentMark = timing.present, totalMark = timing.total
        drawable.addPresentedHandler { [weak self] shown in
            guard shown.presentedTime > 0 else { return }
            presentMark.set((shown.presentedTime - committed) * 1000)
            totalMark.set((shown.presentedTime - arrivalTime) * 1000)
            if generated {
                stats.recordGenerated(at: shown.presentedTime)
            } else {
                stats.recordPresent(at: shown.presentedTime, captureTime: captureTime, arrivalTime: arrivalTime)
                self?.firstPresent()
            }
        }
        commands.present(drawable)
        // Capture (and motion field) memory stays valid until the GPU is done with it.
        commands.addCompletedHandler { _ in _ = (tex0, tex1, flowTexture, motion) }
        commands.commit()
        timing.commitMs = (CACurrentMediaTime() - committed) * 1000
        return timing
    }
}
