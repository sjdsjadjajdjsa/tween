import SwiftUI
import MetalKit

/// Where the loading screen is, so the window can fade its words in and out in step.
enum IntroPhase { case formed, opening, finished }

/// The loading screen (Intro.metal), drawn on top of the picture while Tween starts up.
/// It covers real work only: the drops gather into the mark while the capture card starts, and the
/// moment the first frame is on screen underneath (`ready`), it melts open. Nothing is padded:
/// if startup is quick, the drops gather faster.
struct IntroView: NSViewRepresentable {
    let ready: Bool
    let onPhase: (IntroPhase) -> Void

    func makeCoordinator() -> IntroRenderer { IntroRenderer() }

    func makeNSView(context: Context) -> MTKView {
        let intro = context.coordinator
        let view = MTKView(frame: .zero, device: intro.device)
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.layer?.isOpaque = false
        view.preferredFramesPerSecond = NSScreen.main?.maximumFramesPerSecond ?? 120
        view.delegate = intro
        intro.ready = ready
        intro.onPhase = onPhase
        return view
    }

    func updateNSView(_ view: MTKView, context: Context) {
        context.coordinator.ready = ready
        context.coordinator.onPhase = onPhase
    }
}

final class IntroRenderer: NSObject, MTKViewDelegate {
    let device = MTLCreateSystemDefaultDevice()
    private let queue: MTLCommandQueue?
    private let pipeline: MTLRenderPipelineState?

    /// Set from the window: true once the first frame is on screen (or startup failed and there's a message to show).
    var ready = false
    var onPhase: ((IntroPhase) -> Void)?

    // Timing, in seconds.
    private let gatherTime = 1.1        // drops gathering into the mark, while still waiting
    private let gatherTimeReady = 0.55  // the same, once startup is already done
    private let openTime = 0.9          // melting open into the picture

    private var start: CFTimeInterval = 0
    private var last: CFTimeInterval = 0
    private var form: Double = 0
    private var open: Double = 0
    private var sent: Set<IntroPhase> = []

    private struct Uniforms {
        var size: SIMD2<Float>
        var time: Float
        var form: Float
        var open: Float
    }

    override init() {
        queue = device?.makeCommandQueue()
        if let device, let library = device.makeDefaultLibrary() {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: "intro_vertex")
            desc.fragmentFunction = library.makeFunction(name: "intro_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: desc)
        } else {
            pipeline = nil
        }
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        if start == 0 { start = now; last = now }
        let dt = min(now - last, 1.0 / 30)
        last = now

        // If the GPU side couldn't be set up, step aside at once rather than hide the window.
        guard let queue, let pipeline else { finish(view); return }

        form = min(1, form + dt / (ready ? gatherTimeReady : gatherTime))
        if form >= 0.85 { send(.formed) }
        if ready && form >= 0.85 {
            send(.opening)
            open = min(1, open + dt / openTime)
        }

        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var u = Uniforms(size: SIMD2(Float(view.drawableSize.width), Float(view.drawableSize.height)),
                         time: Float(now - start), form: Float(form), open: Float(open))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()

        if open >= 1 { finish(view) }
    }

    private func finish(_ view: MTKView) {
        view.isPaused = true
        send(.finished)
    }

    private func send(_ phase: IntroPhase) {
        guard !sent.contains(phase) else { return }
        sent.insert(phase)
        onPhase?(phase)
    }
}
