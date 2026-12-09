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
    private var textureCache: CVMetalTextureCache?

    private let mailboxLock = NSLock()
    private var mailbox: (buffer: CVPixelBuffer, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval)?
    private let wake = DispatchSemaphore(value: 0)
    private let duplicates = DuplicateDetector()
    private var latest: CVPixelBuffer?
    private var renderThread: Thread?
    private var firstPresentSent = false

    /// Called once, on any thread, when the very first frame is on screen.
    var onFirstPresent: (() -> Void)?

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
              let rgb = pipeline("tween_fragment_rgb") else { return nil }
        return Renderer(device: device, queue: queue, yuy2: yuy2, nv12: nv12, rgb: rgb)
    }

    private init(device: MTLDevice, queue: MTLCommandQueue,
                 yuy2: MTLRenderPipelineState, nv12: MTLRenderPipelineState, rgb: MTLRenderPipelineState) {
        self.device = device
        self.queue = queue
        self.yuy2Pipeline = yuy2
        self.nv12Pipeline = nv12
        self.rgbPipeline = rgb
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

    /// Instant: show each frame the moment it's drawn instead of waiting for the screen's next refresh.
    /// Lowest delay; a thin tear line can show when the picture moves fast.
    var instant = false {
        didSet { layer.displaySyncEnabled = !instant }
    }

    // MARK: - Capture side (capture thread)

    /// Never blocks: replaces whatever frame was waiting with this newer one and wakes the renderer.
    func submit(_ buffer: CVPixelBuffer, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval) {
        stats.recordCapture(isNew: duplicates.isNewFrame(buffer))
        mailboxLock.lock()
        let wasEmpty = mailbox == nil
        mailbox = (buffer, captureTime, arrivalTime)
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
                self.mailboxLock.lock()
                let frame = self.mailbox
                self.mailbox = nil
                self.mailboxLock.unlock()
                if let frame {
                    autoreleasepool { self.draw(frame.buffer, captureTime: frame.captureTime, arrivalTime: frame.arrivalTime) }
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

    private func draw(_ buffer: CVPixelBuffer, captureTime: CFTimeInterval, arrivalTime: CFTimeInterval) {
        let size = layer.drawableSize
        guard size.width > 0, size.height > 0 else { return }

        let pixelFormat = CVPixelBufferGetPixelFormatType(buffer)
        let pipeline: MTLRenderPipelineState
        var textures: [CVMetalTexture] = []
        switch pixelFormat {
        case kCVPixelFormatType_422YpCbCr8_yuvs:
            guard let t = texture(buffer, plane: 0, format: .gbgr422) else { return }
            textures = [t]; pipeline = yuy2Pipeline
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            guard let y = texture(buffer, plane: 0, format: .r8Unorm),
                  let c = texture(buffer, plane: 1, format: .rg8Unorm) else { return }
            textures = [y, c]; pipeline = nv12Pipeline
        default:
            guard let t = texture(buffer, plane: 0, format: .bgra8Unorm) else { return }
            textures = [t]; pipeline = rgbPipeline
        }

        guard let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer() else { return }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let frameAspect = Float(width) / Float(height)
        let viewAspect = Float(size.width / size.height)
        var scale = viewAspect > frameAspect
            ? SIMD2<Float>(frameAspect / viewAspect, 1)
            : SIMD2<Float>(1, viewAspect / frameAspect)

        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&scale, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        for (i, t) in textures.enumerated() {
            encoder.setFragmentTexture(CVMetalTextureGetTexture(t), index: i)
        }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()

        let stats = self.stats
        drawable.addPresentedHandler { [weak self] shown in
            if shown.presentedTime > 0 {
                stats.recordPresent(at: shown.presentedTime, captureTime: captureTime, arrivalTime: arrivalTime)
                self?.firstPresent()
            }
        }
        commands.present(drawable)
        commands.addCompletedHandler { _ in _ = textures }  // capture memory stays valid until the GPU is done
        commands.commit()
    }
}
