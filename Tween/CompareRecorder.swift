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
/// The split-screen is put together on the GPU and encoded by the Mac's video engine, all on the
/// recorder's own queue: the live picture never waits for it. If the encoder ever falls behind,
/// a frame is left out of the file rather than slowing anything down.
///
/// The same recorder also makes plain clips (`Kind.clip`): just the picture as shown, full size,
/// for edits and sharing.
final class CompareRecorder {
    static let width = 1920, height = 1080

    enum Kind {
        /// Split-screen: original left, Neural right, labelled.
        case compare
        /// The picture exactly as shown, full size, no labels.
        case clip
    }

    let kind: Kind

    let url: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    /// The card's sound, encoded as AAC in the same file. Optional: the picture is the point.
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// Divider and labels, Record Compare only (a plain clip has none, so it doesn't pay for the 8 MB).
    private let overlay: MTLTexture?
    private var cache: CVMetalTextureCache?
    private let work = DispatchQueue(label: "tween.compare", qos: .userInitiated)
    private var start: CFTimeInterval?
    private var last: CFTimeInterval = -1
    private var frames = 0
    private var dropped = 0
    private var closed = false          // recorder's queue only: no appends after finish()

    init?(device: MTLDevice, withAudio: Bool, kind: Kind = .compare) {
        self.kind = kind
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Tween")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date.fileStamp()
        url = folder.appendingPathComponent(kind == .compare ? "Tween Compare \(stamp).mp4" : "Tween Clip \(stamp).mp4")

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,   // plays everywhere: phones, Discord, YouTube
            AVVideoWidthKey: Self.width,
            AVVideoHeightKey: Self.height,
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
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Self.width,
            kCVPixelBufferHeightKey as String: Self.height,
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
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = library.makeFunction(name: "compare_vertex")
        desc.fragmentFunction = library.makeFunction(name: kind == .compare ? "compare_fragment" : "clip_fragment")
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: desc) else { return nil }
        let overlay = kind == .compare ? Self.makeOverlay(device: device) : nil
        if kind == .compare && overlay == nil { return nil }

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
        work.async { [self] in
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
                  let target = texture(out, plane: 0, .bgra8Unorm),
                  let commands = queue.makeCommandBuffer() else { return }

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = CVMetalTextureGetTexture(target)
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
            encoder.setRenderPipelineState(pipeline)
            for (i, t) in [ly, lc, ry, rc].enumerated() { encoder.setFragmentTexture(CVMetalTextureGetTexture(t), index: i) }
            if let overlay { encoder.setFragmentTexture(overlay, index: 4) }
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()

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
                DispatchQueue.main.async { done(ok ? url : nil) }
            }
        }
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, _ format: MTLPixelFormat) -> CVMetalTexture? {
        guard let cache else { return nil }
        let planar = CVPixelBufferIsPlanar(buffer)
        guard planar || plane == 0 else { return nil }
        let w = planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
        let h = planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
        var out: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, format, w, h, plane, &out)
        return out
    }

    // MARK: - Divider and labels, drawn once

    private static func makeOverlay(device: MTLDevice) -> MTLTexture? {
        let w = width, h = height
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
        NSRect(x: CGFloat(w) / 2 - 1.5, y: 0, width: 3, height: CGFloat(h)).fill()
        NSShadow().set()

        func label(_ text: String, rightAligned: Bool) {
            let font = NSFont.systemFont(ofSize: 30, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let size = (text as NSString).size(withAttributes: attrs)
            let padX: CGFloat = 22, padY: CGFloat = 11, margin: CGFloat = 36
            let pill = NSRect(x: rightAligned ? CGFloat(w) - margin - size.width - padX * 2 : margin,
                              y: margin, width: size.width + padX * 2, height: size.height + padY * 2)
            NSColor.black.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2).fill()
            (text as NSString).draw(at: NSPoint(x: pill.minX + padX, y: pill.minY + padY), withAttributes: attrs)
        }
        label("Original", rightAligned: false)
        label("Tween Neural", rightAligned: true)
        NSGraphicsContext.restoreGraphicsState()

        guard let data = ctx.data else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4)
        return tex
    }
}
