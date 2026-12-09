import AVFoundation
import Metal
import CoreVideo
import UniformTypeIdentifiers

/// Anything that takes the frames Tween shows (and the card's sound): Record, Record Compare, Instant Replay.
/// `left` is the original picture and `right` what was actually on screen; they are the same buffer
/// unless a generated frame is up.
protocol FrameSink: AnyObject {
    func append(left: CVPixelBuffer, right: CVPixelBuffer, time: CFTimeInterval)
    func appendAudio(_ buffer: CMSampleBuffer)
}

extension CompareRecorder: FrameSink {}

/// Hands every frame and sound packet to several sinks (a recording and the replay buffer at once).
final class SinkTee: FrameSink {
    private let sinks: [FrameSink]
    init(_ sinks: [FrameSink]) { self.sinks = sinks }
    func append(left: CVPixelBuffer, right: CVPixelBuffer, time: CFTimeInterval) {
        for sink in sinks { sink.append(left: left, right: right, time: time) }
    }
    func appendAudio(_ buffer: CMSampleBuffer) {
        for sink in sinks { sink.appendAudio(buffer) }
    }
}

/// Instant Replay: always keeps the last 30 seconds of what you saw, and one key saves them.
///
/// The design is Rewind's (CJ's replay app, github.com/tnrjns/Rewind): encode continuously into a ring
/// of one-second segments on disk, and on save stitch the newest ones together with no re-encode, so
/// saving is instant and costs nothing. Rewind drives FFmpeg and captures the whole screen; here
/// Apple's encoder cuts the segments itself (fragmented MP4, `mpeg4AppleHLS`), fed with the exact
/// frames Tween shows, generated ones included, so there is no screen capture at all.
///
/// Everything runs on the recorder's own queues: the live picture never waits for it. If the
/// encoder falls behind, a frame is left out rather than slowing anything down.
final class ReplayRecorder: NSObject, FrameSink, AVAssetWriterDelegate {
    static let seconds = 30
    static let width = 1920, height = 1080

    private let folder: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput?
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let queue: MTLCommandQueue
    private var cache: CVMetalTextureCache?
    private let work = DispatchQueue(label: "tween.replay", qos: .utility)
    private var started = false          // work queue only
    private var closed = false           // work queue only
    private var last: CFTimeInterval = -1

    // The ring. Disk queue only.
    private let disk = DispatchQueue(label: "tween.replay.disk", qos: .utility)
    private var initSegment: URL?
    private var segments: [URL] = []
    private var counter = 0

    init?(device: MTLDevice, withAudio: Bool) {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tween/Replay", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil
        else { return nil }

        writer = AVAssetWriter(contentType: UTType(AVFileType.mp4.rawValue)!)
        writer.outputFileTypeProfile = .mpeg4AppleHLS
        writer.preferredOutputSegmentInterval = CMTime(seconds: 1, preferredTimescale: 1)

        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Self.width,
            AVVideoHeightKey: Self.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 20_000_000,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoMaxKeyFrameIntervalDurationKey: 1.0,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            ],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            // The card's own format (NV12), which is also what the encoder wants: frames are copied
            // straight across on the GPU with no colour conversion either way.
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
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
            AVEncoderBitRateKey: 160_000,
        ])
        audio.expectsMediaDataInRealTime = true
        if withAudio && writer.canAdd(audio) { writer.add(audio); audioInput = audio } else { audioInput = nil }

        guard let queue = device.makeCommandQueue() else { return nil }
        self.queue = queue
        super.init()
        writer.delegate = self
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    // MARK: - Feeding

    func append(left: CVPixelBuffer, right: CVPixelBuffer, time: CFTimeInterval) {
        work.async { [self] in
            guard !closed else { return }
            if !started {
                // The segments' clock starts at the first frame. A little early, so the card's first
                // sound packet (which can stamp just before the picture) is not refused.
                let start = CMTime(seconds: time - 0.15, preferredTimescale: 60_000)
                writer.initialSegmentStartTime = start
                guard writer.startWriting() else { closed = true; return }
                writer.startSession(atSourceTime: start)
                started = true
            }
            guard time > last, input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
            // Only full-size NV12 frames (the card's and Neural's); anything else is skipped, not converted.
            guard CVPixelBufferGetWidth(right) == Self.width, CVPixelBufferGetHeight(right) == Self.height,
                  CVPixelBufferGetPixelFormatType(right) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { return }
            var out: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess, let out,
                  let sy = texture(right, plane: 0, .r8Unorm), let sc = texture(right, plane: 1, .rg8Unorm),
                  let dy = texture(out, plane: 0, .r8Unorm), let dc = texture(out, plane: 1, .rg8Unorm),
                  let srcY = CVMetalTextureGetTexture(sy), let srcC = CVMetalTextureGetTexture(sc),
                  let dstY = CVMetalTextureGetTexture(dy), let dstC = CVMetalTextureGetTexture(dc),
                  let commands = queue.makeCommandBuffer(),
                  let blit = commands.makeBlitCommandEncoder() else { return }
            blit.copy(from: srcY, to: dstY)
            blit.copy(from: srcC, to: dstC)
            blit.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            if adaptor.append(out, withPresentationTime: CMTime(seconds: time, preferredTimescale: 60_000)) {
                last = time
            }
        }
    }

    func appendAudio(_ buffer: CMSampleBuffer) {
        work.async { [self] in
            guard !closed, started, let audioInput, audioInput.isReadyForMoreMediaData else { return }
            audioInput.append(buffer)
        }
    }

    // MARK: - The ring

    func assetWriter(_ writer: AVAssetWriter, didOutputSegmentData segmentData: Data,
                     segmentType: AVAssetSegmentType, segmentReport: AVAssetSegmentReport?) {
        disk.async { [self] in
            if segmentType == .initialization {
                let url = folder.appendingPathComponent("init.mp4")
                if (try? segmentData.write(to: url)) != nil { initSegment = url }
                return
            }
            counter += 1
            let url = folder.appendingPathComponent("seg-\(counter).m4s")
            guard (try? segmentData.write(to: url)) != nil else { return }
            segments.append(url)
            // Keep a little more than a replay's worth, like Rewind's SEGMENT_WRAP.
            while segments.count > Self.seconds + 3 {
                try? FileManager.default.removeItem(at: segments.removeFirst())
            }
        }
    }

    /// Saves the last 30 seconds to Movies/Tween. `done` gets the file (nil if there was nothing to save)
    /// on the main thread.
    func save(done: @escaping (URL?) -> Void) {
        disk.async { [self] in
            guard let initSegment, !segments.isEmpty,
                  var data = try? Data(contentsOf: initSegment) else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            // Stitch: the init segment plus the newest media segments is a valid fragmented MP4. No re-encode.
            for url in segments.suffix(Self.seconds) {
                if let chunk = try? Data(contentsOf: url) { data.append(chunk) }
            }
            let stitched = folder.appendingPathComponent("stitched-\(counter).mp4")
            guard (try? data.write(to: stitched)) != nil else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            let movies = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Tween")
            try? FileManager.default.createDirectory(at: movies, withIntermediateDirectories: true)
            let out = movies.appendingPathComponent("Tween Replay \(Date.fileStamp()).mp4")
            // A plain MP4 that starts at zero plays and edits everywhere; passthrough copies, never re-encodes.
            Task {
                var ok = false
                if let session = AVAssetExportSession(asset: AVURLAsset(url: stitched),
                                                      presetName: AVAssetExportPresetPassthrough) {
                    ok = (try? await session.export(to: out, as: .mp4)) != nil
                }
                try? FileManager.default.removeItem(at: stitched)
                DispatchQueue.main.async { done(ok ? out : nil) }
            }
        }
    }

    /// Stops encoding and throws the ring away.
    func stop() {
        work.async { [self] in
            guard !closed else { return }
            closed = true
            guard started else { return }
            input.markAsFinished()
            audioInput?.markAsFinished()
            writer.finishWriting { [folder] in
                try? FileManager.default.removeItem(at: folder)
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
}
