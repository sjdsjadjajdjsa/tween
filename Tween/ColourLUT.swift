import Metal

/// The colour look as a 33x33x33 table (a 3D LUT), built on the GPU when a setting changes. The grade itself
/// (OKLab saturation, vibrance, contrast and warmth with a gamut fit, `tween_grade_colour` in Shaders.metal)
/// costs ~0.5 ms per 1080p frame run per pixel; read from the table it costs one texture read, less than the
/// old, simpler grade did. Neutral settings don't read it at all.
final class ColourLUT {
    static let size = 33
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let lock = NSLock()
    private var current: MTLTexture
    private var builtFor: Renderer.ColourUniforms?

    init?(device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary) {
        guard let function = library.makeFunction(name: "tween_build_lut"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        guard let first = Self.build(device: device, queue: queue, pipeline: pipeline,
                                     params: .init(saturation: 1, vibrance: 0, contrast: 0, temperature: 0, dither: 0))
        else { return nil }
        current = first
    }

    /// The table for the look in use. Any thread; a command buffer that already bound the old one keeps it.
    var texture: MTLTexture {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    /// Rebuilds the table for new settings (deband's dither isn't in it, so changing that alone does nothing).
    func update(_ look: Renderer.ColourUniforms) {
        var params = look
        params.dither = 0
        lock.lock()
        let same = builtFor.map { $0.saturation == params.saturation && $0.vibrance == params.vibrance
                                  && $0.contrast == params.contrast && $0.temperature == params.temperature
                                  && $0.pop == params.pop } ?? false
        lock.unlock()
        guard !same, let table = Self.build(device: device, queue: queue, pipeline: pipeline, params: params) else { return }
        lock.lock(); current = table; builtFor = params; lock.unlock()
    }

    private static func build(device: MTLDevice, queue: MTLCommandQueue, pipeline: MTLComputePipelineState,
                              params: Renderer.ColourUniforms) -> MTLTexture? {
        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba16Float
        desc.width = size; desc.height = size; desc.depth = size
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        guard let texture = device.makeTexture(descriptor: desc),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { return nil }
        var p = params
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setBytes(&p, length: MemoryLayout<Renderer.ColourUniforms>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: size, height: size, depth: size),
                                threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 4))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        return commands.status == .completed ? texture : nil
    }
}
