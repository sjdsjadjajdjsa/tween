import Metal
import CoreVideo
import QuartzCore

/// Fast Neural: scales the card's NV12 frames on the GPU (never on the CPU: the card's buffers can't be
/// locked on the render thread while Metal holds them, which is what broke the first half-size attempt).
/// One compute pass per plane, into IOSurface buffers from a pool, so the model and the draw read them
/// without a copy. Measured ~0.3-0.6 ms for 1080p -> 720p including the wait.
final class Resampler {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private var cache: CVMetalTextureCache?
    private var pools: [Int: CVPixelBufferPool] = [:]
    private let lock = NSLock()
    /// The last call's time, submit to done (ms). Diagnostics.
    private(set) var lastMs = 0.0

    init?(device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary) {
        guard let function = library.makeFunction(name: "tween_resample"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    /// `source` scaled to `width` x `height`, same NV12 format, or nil. Blocks until the GPU is done.
    func resample(_ source: CVPixelBuffer, width: Int, height: Int) -> CVPixelBuffer? {
        let format = CVPixelBufferGetPixelFormatType(source)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                || format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
              CVPixelBufferGetPlaneCount(source) == 2 else { return nil }
        lock.lock(); defer { lock.unlock() }
        let began = CACurrentMediaTime()
        guard let pool = pool(width: width, height: height, format: format) else { return nil }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out,
              let sy = texture(source, plane: 0, .r8Unorm, writable: false),
              let sc = texture(source, plane: 1, .rg8Unorm, writable: false),
              let dy = texture(out, plane: 0, .r8Unorm, writable: true),
              let dc = texture(out, plane: 1, .rg8Unorm, writable: true),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { return nil }
        encoder.setComputePipelineState(pipeline)
        for (src, dst) in [(sy, dy), (sc, dc)] {
            guard let s = CVMetalTextureGetTexture(src), let d = CVMetalTextureGetTexture(dst) else {
                encoder.endEncoding(); return nil
            }
            encoder.setTexture(s, index: 0)
            encoder.setTexture(d, index: 1)
            let group = MTLSize(width: 16, height: 16, depth: 1)
            encoder.dispatchThreads(MTLSize(width: d.width, height: d.height, depth: 1), threadsPerThreadgroup: group)
        }
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        // Keep the textures alive until the GPU is done with them (they are released with this scope).
        withExtendedLifetime([sy, sc, dy, dc]) {}
        lastMs = (CACurrentMediaTime() - began) * 1000
        return commands.status == .completed ? out : nil
    }

    private func pool(width: Int, height: Int, format: OSType) -> CVPixelBufferPool? {
        let key = width << 20 | height
        if let pool = pools[key] { return pool }
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 5] as CFDictionary,
                                attrs as CFDictionary, &pool)
        pools[key] = pool
        return pool
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, _ format: MTLPixelFormat, writable: Bool) -> CVMetalTexture? {
        guard let cache else { return nil }
        var out: CVMetalTexture?
        let usage: MTLTextureUsage = writable ? [.shaderRead, .shaderWrite] : .shaderRead
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, [kCVMetalTextureUsage as String: usage.rawValue] as CFDictionary,
                                                  format, CVPixelBufferGetWidthOfPlane(buffer, plane),
                                                  CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &out)
        return out
    }

    /// Now and then, so the cache doesn't hold textures for buffers that are gone.
    func flush() {
        lock.lock(); defer { lock.unlock() }
        if let cache { CVMetalTextureCacheFlush(cache, 0) }
    }
}
