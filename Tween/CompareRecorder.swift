import AVFoundation
import AppKit
import Metal
import CoreVideo

/// Record Compare: saves a split-screen 1080p60 video to Movies/Tween with the original picture on
/// the left and the Neural picture on the right, at the same moment in the game, so the difference
/// is easy to see.
///
/// Frames are paired by game time, not by when they reached the screen: next to a generated frame
/// the left half shows the real frame the player would have been looking at without frame gen.
/// Each frame is one small compute pass on the recorder's own queue (`record_kernel` in Shaders.metal):
/// it applies the same colour look and sharpening as the screen and writes NV12, the video engine's own
/// format, so the encoder converts nothing. The first version drew an 8 MB BGRA frame and let the encoder
/// convert it back to YUV: in real play that cost the live picture ~6 ms of delay while recording.
/// The live picture never waits for the recorder; if the encoder falls behind, a frame is left out.
///
/// The same recorder also makes plain clips (`Kind.clip`): just the picture as shown, full size,
/// for edits and sharing.
final class CompareRecorder {
    enum Kind {
        /// Split-screen: original left, Neural right, labelled.
        case compare
        /// The picture exactly as shown, full size, no labels.
        case clip
        /// 9:16 for Shorts and TikTok: original on top, Neural below, each the middle of the frame.
        case vertical

        var isCompare: Bool { self != .clip }
        /// The file's size: 1080p, turned on its side for vertical.
        var size: (width: Int, height: Int) { self == .vertical ? (1080, 1920) : (1920, 1080) }
        /// What `record_kernel` does (params.x): 0 = as shown, 1 = side by side, 2 = stacked.
        var mode: Float { switch self { case .clip: 0; case .compare: 1; case .vertical: 2 } }
    }

    let kind: Kind
    private let width: Int, height: Int

    let url: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    /// The card's sound, encoded as AAC in the same file. Optional: the picture is the point.
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    /// The screen's colour look and sharpening, read for every frame so the file matches what is shown.
    private let look: () -> (colour: Renderer.ColourUniforms, sharpen: Float, lut: MTLTexture)
    /// Divider and labels, Record Compare only (a plain clip has none, so it doesn't pay for the 8 MB).
    private let overlay: MTLTexture?
    private var cache: CVMetalTextureCache?
    private let work = DispatchQueue(label: "tween.compare", qos: .userInitiated)
    private var start: CFTimeInterval?
    private var last: CFTimeInterval = -1
    private var frames = 0
    private var dropped = 0
    private var closed = false          // recorder's queue only: no appends after finish()
    /// Frames handed to `work` and not yet written. Capped so a busy GPU drops frames from the clip instead of
    /// piling up closures that hold the card's and the model's buffers (which would starve the live picture).
    private var queued = 0
    private let queuedLock = NSLock()

    init?(device: MTLDevice, withAudio: Bool, kind: Kind = .compare,
          look: @escaping () -> (colour: Renderer.ColourUniforms, sharpen: Float, lut: MTLTexture)) {
        self.kind = kind
        self.look = look
        (width, height) = kind.size
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Tween")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date.fileStamp()
        let name = switch kind {
        case .compare: "Tween Compare"
        case .vertical: "Tween Compare Vertical"
        case .clip: "Tween Clip"
        }
        url = folder.appendingPathComponent("\(name) \(stamp).mp4")
        let (width, height) = kind.size

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,   // plays everywhere: phones, Discord, YouTube
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            // Say what the pixels are, so players don't guess (HD video: BT.709 throughout).
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 40_000_000,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        guard writer.canAdd(input) else { return nil }
        writer.add(input)

        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        audio.expectsMediaDataInRealTime = true
        if withAudio && writer.canAdd(audio) { writer.add(audio); audioInput = audio } else { audioInput = nil }

        guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else { return nil }
        guard let function = library.makeFunction(name: "record_kernel"),
              let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
        let overlay = kind.isCompare ? Self.makeOverlay(device: device, kind: kind) : nil
        if kind.isCompare && overlay == nil { return nil }

        self.writer = writer
        self.input = input
        self.adaptor = adaptor
        self.queue = queue
        self.pipeline = pipeline
        self.overlay = overlay
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)

        guard writer.startWriting() else { return nil }
        // The session starts at the first frame, so picture and sound share one clock.
    }

    /// One moment of the video: `left` is the original picture, `right` the Neural one, at game time `time`.
    func append(left: CVPixelBuffer, right: CVPixelBuffer, time: CFTimeInterval) {
        queuedLock.lock()
        guard queued < 4 else { queuedLock.unlock(); work.async { [self] in dropped += 1 }; return }
        queued += 1
        queuedLock.unlock()
        work.async { [self] in
            defer { queuedLock.lock(); queued -= 1; queuedLock.unlock() }
            guard !closed, input.isReadyForMoreMediaData else { dropped += 1; return }
            if start == nil {
                start = time
                // Start a little early: the card's first audio packet can timestamp just before
                // the first picture, and nothing may be appended before the session's start time.
                writer.startSession(atSourceTime: CMTime(seconds: time - 0.15, preferredTimescale: 60_000))
            }
            guard time > last, start != nil else { return }
            guard let pool = adaptor.pixelBufferPool else { return }
            var out: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out,
                  let ly = texture(left, plane: 0, .r8Unorm), let lc = texture(left, plane: 1, .rg8Unorm),
                  let ry = texture(right, plane: 0, .r8Unorm), let rc = texture(right, plane: 1, .rg8Unorm),
                  let oy = texture(out, plane: 0, .r8Unorm, writable: true),
                  let oc = texture(out, plane: 1, .rg8Unorm, writable: true),
                  let commands = queue.makeCommandBuffer(),
                  let encoder = commands.makeComputeCommandEncoder() else { dropped += 1; return }

            encoder.setComputePipelineState(pipeline)
            let rightY = CVMetalTextureGetTexture(ry)
            for (i, t) in [ly, lc, ry, rc].enumerated() { encoder.setTexture(CVMetalTextureGetTexture(t), index: i) }
            // A plain clip never reads the overlay; any texture fills the slot.
            encoder.setTexture(overlay ?? rightY, index: 4)
            encoder.setTexture(CVMetalTextureGetTexture(oy), index: 5)
            encoder.setTexture(CVMetalTextureGetTexture(oc), index: 6)
            let shown = look()
            var params = SIMD2<Float>(kind.mode, shown.sharpen)
            var colour = shown.colour
            encoder.setBytes(&params, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
            encoder.setBytes(&colour, length: MemoryLayout<Renderer.ColourUniforms>.stride, index: 1)
            encoder.setTexture(shown.lut, index: 7)
            // One thread per 2x2 block: four luma samples and the one chroma sample they share.
            encoder.dispatchThreads(MTLSize(width: width / 2, height: height / 2, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            // The Core Video textures must outlive the GPU work that reads them.
            withExtendedLifetime((ly, lc, ry, rc)) {}

            if adaptor.append(out, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60_000)) {
                last = time
                frames += 1
                // Like the renderer's cache: the card hands out fresh buffers, so without a flush the cache
                // keeps a texture per frame for the whole recording.
                if frames % 120 == 0, let cache { CVMetalTextureCacheFlush(cache, 0) }
            }
        }
    }

    /// One packet of the card's sound. Its timestamp is on the same clock as the frames, so it lands
    /// in the file next to the picture it belongs to.
    func appendAudio(_ buffer: CMSampleBuffer) {
        // On the recorder's own queue, so it can't race the first frame starting the session.
        work.async { [self] in
            guard !closed, start != nil, let audioInput, audioInput.isReadyForMoreMediaData else { return }
            audioInput.append(buffer)
        }
    }

    /// Finishes the file. `done` gets its location (nil if nothing was recorded) and is called on the main thread.
    func finish(done: @escaping (URL?) -> Void) {
        work.async { [self] in
            closed = true   // any append already queued ahead of this still lands; none after it does
            input.markAsFinished()
            audioInput?.markAsFinished()
            writer.finishWriting { [self] in
                let ok = writer.status == .completed && frames > 0
                if !ok { try? FileManager.default.removeItem(at: self.url) }
                DispatchQueue.main.async { done(ok ? self.url : nil) }
            }
        }
    }

    /// For quitting mid-recording: closes the file before the process ends (an MP4 is unplayable until its
    /// index is written). Blocks the caller, at most `timeout` seconds.
    func finishBeforeQuit(timeout: TimeInterval = 5) {
        let written = DispatchSemaphore(value: 0)
        work.sync {
            closed = true
            input.markAsFinished()
            audioInput?.markAsFinished()
        }
        writer.finishWriting { written.signal() }
        if written.wait(timeout: .now() + timeout) == .timedOut || writer.status != .completed || frames == 0 {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, _ format: MTLPixelFormat,
                         writable: Bool = false) -> CVMetalTexture? {
        guard let cache else { return nil }
        let planar = CVPixelBufferIsPlanar(buffer)
        guard planar || plane == 0 else { return nil }
        let w = planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
        let h = planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
        var out: CVMetalTexture?
        let usage: MTLTextureUsage = writable ? [.shaderRead, .shaderWrite] : .shaderRead
        let attributes = [kCVMetalTextureUsage as String: usage.rawValue] as CFDictionary
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, attributes, format, w, h, plane, &out)
        return out
    }

    // MARK: - Divider and labels, drawn once

    /// Side by side: a vertical line down the middle, labels top-left and top-right. Stacked: a horizontal
    /// line across the middle, each half labelled in its own top-left corner.
    private static func makeOverlay(device: MTLDevice, kind: Kind) -> MTLTexture? {
        let (w, h) = kind.size
        let stacked = kind == .vertical
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let gfx = NSGraphicsContext(cgContext: ctx, flipped: true)   // y down, like the video
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gfx

        // Divider: a thin bright line with a soft shadow on both sides.
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.5)
        shadow.shadowBlurRadius = 8
        shadow.set()
        NSColor.white.withAlphaComponent(0.92).setFill()
        if stacked {
            NSRect(x: 0, y: CGFloat(h) / 2 - 1.5, width: CGFloat(w), height: 3).fill()
        } else {
            NSRect(x: CGFloat(w) / 2 - 1.5, y: 0, width: 3, height: CGFloat(h)).fill()
        }
        NSShadow().set()

        func label(_ text: String, rightAligned: Bool, top: CGFloat = 0) {
            let font = NSFont.systemFont(ofSize: 30, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let size = (text as NSString).size(withAttributes: attrs)
            let padX: CGFloat = 22, padY: CGFloat = 11, margin: CGFloat = 36
            let pill = NSRect(x: rightAligned ? CGFloat(w) - margin - size.width - padX * 2 : margin,
                              y: top + margin, width: size.width + padX * 2, height: size.height + padY * 2)
            NSColor.black.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            (text as NSString).draw(at: NSPoint(x: pill.minX + padX, y: pill.minY + padY), withAttributes: attrs)
        }
        if stacked {
            label("Original", rightAligned: false)
            label("Tween Neural", rightAligned: false, top: CGFloat(h) / 2)
        } else {
            label("Original", rightAligned: false)
            label("Tween Neural", rightAligned: true)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let data = ctx.data else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        return tex
    }
}
