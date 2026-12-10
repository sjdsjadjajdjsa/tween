import Metal
import CoreVideo
import QuartzCore

/// Still guard: whatever stayed put between the two real frames (the phone, the map, a notification, the
/// crosshair) is copied from the real frame into the generated one, in place, so the model's guesswork can't
/// make it shake. Runs on the render thread right after the model, before the pacing sleep, so its time
/// (a fraction of a millisecond) comes out of the wait rather than adding delay.
final class StillGuard {
    /// Matches `StillParams` in Shaders.metal, field for field.
    struct Params: Equatable {
        var blockThreshold: Float
        var radius: Int32
        var pixelThreshold: Float
        var structure: Float
        var persistence: Int32
        var minStill: Int32
    }

    /// Low: only large still areas well away from anything moving (the phone, the map, notification panels).
    /// Medium: smaller still areas too, and still detail that has stayed put for a while (HUD text, icons).
    /// High: down to single small marks like the crosshair. The higher, the more it protects; the cost is that
    /// something thin moving fast across a still, detailed background can lose its in-between position.
    static func params(level: String) -> Params? {
        switch level {
        case "low": return Params(blockThreshold: 5 / 255, radius: 3, pixelThreshold: 0, structure: 0, persistence: 0, minStill: 9)
        case "medium": return Params(blockThreshold: 5 / 255, radius: 2, pixelThreshold: 6 / 255, structure: 24 / 255, persistence: 4, minStill: 7)
        case "high": return Params(blockThreshold: 5 / 255, radius: 1, pixelThreshold: 8 / 255, structure: 16 / 255, persistence: 2, minStill: 5)
        default: return nil
        }
    }

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pixels: MTLComputePipelineState
    private let blocks: MTLComputePipelineState
    private let spread: MTLComputePipelineState
    private let apply: MTLComputePipelineState
    private var cache: CVMetalTextureCache?
    private let counter: MTLBuffer

    // Render thread only.
    private var history: [MTLTexture] = []      // ping-pong, per real pixel: pairs in a row it stayed the same
    private var historyIndex = 0
    private var blockTexture: MTLTexture?
    private var spreadTexture: MTLTexture?
    private var lastPair: (CFTimeInterval, CFTimeInterval)?
    private var lastParams: Params?
    /// Share of the picture that counted as still on the last pair (0...1), the last call's time on the render
    /// thread (ms) and its GPU time (ms, from the GPU's own clock). Diagnostics.
    private(set) var stillShare = 0.0
    private(set) var lastMs = 0.0
    private let gpuLock = NSLock()
    private var gpuMsValue = 0.0
    var gpuMs: Double { gpuLock.lock(); defer { gpuLock.unlock() }; return gpuMsValue }

    init?(device: MTLDevice, queue: MTLCommandQueue, library: MTLLibrary) {
        func pipeline(_ name: String) -> MTLComputePipelineState? {
            library.makeFunction(name: name).flatMap { try? device.makeComputePipelineState(function: $0) }
        }
        guard let pixels = pipeline("tween_still_pixels"), let blocks = pipeline("tween_still_blocks"),
              let spread = pipeline("tween_still_spread"), let apply = pipeline("tween_still_apply"),
              let counter = device.makeBuffer(length: 4, options: .storageModeShared) else { return nil }
        self.device = device
        self.queue = queue
        self.pixels = pixels
        self.blocks = blocks
        self.spread = spread
        self.apply = apply
        self.counter = counter
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    /// Forget what stayed still (a new signal, the guard switched on again): history starts over.
    func reset() { lastPair = nil; history = [] }

    /// Copies what stayed still between `previous` and `current` into `generated`, in place. `pair` names the
    /// two real frames (their arrival times), so the still map is worked out once per pair even when several
    /// frames are made between them. Returns false (and leaves `generated` alone) if it couldn't be queued.
    /// `wait: false` only queues the work: a draw committed afterwards to the same queue runs after it, so the
    /// render thread doesn't wait for the GPU. Anything reading `generated` from another queue (the recorder)
    /// needs `wait: true`.
    @discardableResult
    func apply(to generated: CVPixelBuffer, previous: CVPixelBuffer, current: CVPixelBuffer,
               pair: (CFTimeInterval, CFTimeInterval), params: Params, wait: Bool = true) -> Bool {
        let began = CACurrentMediaTime()
        guard Self.isNV12(generated), Self.isNV12(previous), Self.isNV12(current),
              CVPixelBufferGetPixelFormatType(generated) == CVPixelBufferGetPixelFormatType(current),
              CVPixelBufferGetWidth(previous) == CVPixelBufferGetWidth(current),
              CVPixelBufferGetHeight(previous) == CVPixelBufferGetHeight(current),
              let py = texture(previous, 0, .r8Unorm), let pc = texture(previous, 1, .rg8Unorm),
              let cy = texture(current, 0, .r8Unorm), let cc = texture(current, 1, .rg8Unorm),
              let gy = texture(generated, 0, .r8Unorm, write: true), let gc = texture(generated, 1, .rg8Unorm, write: true),
              let prevY = CVMetalTextureGetTexture(py), let prevC = CVMetalTextureGetTexture(pc),
              let curY = CVMetalTextureGetTexture(cy), let curC = CVMetalTextureGetTexture(cc),
              let midY = CVMetalTextureGetTexture(gy), let midC = CVMetalTextureGetTexture(gc),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder()
        else { return false }
        let width = curY.width, height = curY.height
        if history.first?.width != width || history.first?.height != height { makeMaps(width: width, height: height) }
        guard history.count == 2, let blockTexture, let spreadTexture else { encoder.endEncoding(); return false }
        var p = params
        let group = MTLSize(width: 16, height: 16, depth: 1)
        let newPair = lastPair.map { $0.0 != pair.0 || $0.1 != pair.1 } ?? true
        if newPair || params != lastParams {
            // The previous pair's count is done by now (it ran a gap ago): read it before starting over.
            if lastPair != nil {
                stillShare = Double(counter.contents().load(as: UInt32.self)) / Double(spreadTexture.width * spreadTexture.height)
            }
            if newPair {
                encoder.setComputePipelineState(pixels)
                for (i, t) in [prevY, curY, prevC, curC, history[historyIndex], history[1 - historyIndex]].enumerated() {
                    encoder.setTexture(t, index: i)
                }
                encoder.setBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
                encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: group)
                historyIndex = 1 - historyIndex
                encoder.setComputePipelineState(blocks)
                for (i, t) in [prevY, curY, prevC, curC, blockTexture].enumerated() { encoder.setTexture(t, index: i) }
                encoder.dispatchThreads(MTLSize(width: blockTexture.width, height: blockTexture.height, depth: 1),
                                        threadsPerThreadgroup: group)
            }
            counter.contents().storeBytes(of: UInt32(0), as: UInt32.self)
            encoder.setComputePipelineState(spread)
            encoder.setTexture(blockTexture, index: 0)
            encoder.setTexture(spreadTexture, index: 1)
            encoder.setBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
            encoder.setBuffer(counter, offset: 0, index: 1)
            encoder.dispatchThreads(MTLSize(width: spreadTexture.width, height: spreadTexture.height, depth: 1),
                                    threadsPerThreadgroup: group)
        }
        encoder.setComputePipelineState(apply)
        for (i, t) in [midY, midC, curY, curC, spreadTexture, history[historyIndex], curY, blockTexture].enumerated() {
            encoder.setTexture(t, index: i)
        }
        encoder.setBytes(&p, length: MemoryLayout<Params>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: midC.width, height: midC.height, depth: 1), threadsPerThreadgroup: group)
        encoder.endEncoding()
        let textures = [py, pc, cy, cc, gy, gc]
        commands.addCompletedHandler { [weak self] done in
            _ = textures   // the buffers' textures stay alive until the GPU is done with them
            let ms = (done.gpuEndTime - done.gpuStartTime) * 1000
            guard let self else { return }
            self.gpuLock.lock(); self.gpuMsValue = ms; self.gpuLock.unlock()
        }
        commands.commit()
        if wait {
            commands.waitUntilCompleted()
            guard commands.status == .completed else { lastPair = nil; return false }
            stillShare = Double(counter.contents().load(as: UInt32.self)) / Double(spreadTexture.width * spreadTexture.height)
        }
        lastPair = pair
        lastParams = params
        lastMs = (CACurrentMediaTime() - began) * 1000
        return true
    }

    private func makeMaps(width: Int, height: Int) {
        func make(_ format: MTLPixelFormat, _ w: Int, _ h: Int) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        history = [make(.r8Uint, width, height), make(.r8Uint, width, height)].compactMap { $0 }
        historyIndex = 0
        blockTexture = make(.rg16Float, (width + 7) / 8, (height + 7) / 8)
        spreadTexture = make(.r16Float, (width + 7) / 8, (height + 7) / 8)
        lastPair = nil
        // A new private texture holds whatever was in that memory: clear the history once, on the GPU.
        if let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() {
            for t in history {
                let bytes = device.makeBuffer(length: width * height, options: .storageModePrivate)!
                blit.fill(buffer: bytes, range: 0..<bytes.length, value: 0)
                blit.copy(from: bytes, sourceOffset: 0, sourceBytesPerRow: width, sourceBytesPerImage: width * height,
                          sourceSize: MTLSize(width: width, height: height, depth: 1),
                          to: t, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
            }
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
        }
    }

    private static func isNV12(_ buffer: CVPixelBuffer) -> Bool {
        let f = CVPixelBufferGetPixelFormatType(buffer)
        return (f == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || f == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)
            && CVPixelBufferGetPlaneCount(buffer) == 2
    }

    private func texture(_ buffer: CVPixelBuffer, _ plane: Int, _ format: MTLPixelFormat, write: Bool = false) -> CVMetalTexture? {
        guard let cache else { return nil }
        var out: CVMetalTexture?
        let usage: MTLTextureUsage = write ? [.shaderRead, .shaderWrite] : .shaderRead
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, [kCVMetalTextureUsage as String: usage.rawValue] as CFDictionary,
                                                  format, CVPixelBufferGetWidthOfPlane(buffer, plane),
                                                  CVPixelBufferGetHeightOfPlane(buffer, plane), plane, &out)
        return out
    }

    /// Now and then, so the cache doesn't hold textures for buffers that are gone.
    func flush() { if let cache { CVMetalTextureCacheFlush(cache, 0) } }
}
