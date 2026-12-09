import AVFoundation
import CoreMedia
import CoreVideo
import QuartzCore

/// Opens the capture card and hands every video frame to `onFrame` as soon as it arrives.
/// Frames stay in the IOSurface the capture driver filled: nothing is copied on the way to the GPU.
final class CaptureEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioPreview = AVCaptureAudioPreviewOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private let audioQueue = DispatchQueue(label: "tween.audio", qos: .userInitiated)
    private var audioDevice: AVCaptureDevice?
    private var audioTapped = false
    /// The card and the format Tween picked, so it can be put back if macOS drops it.
    private var device: AVCaptureDevice?
    private var chosen: (AVCaptureDevice.Format, AVFrameRateRange)?
    private var formatChecks = 0
    private let fixQueue = DispatchQueue(label: "tween.format", qos: .userInitiated)
    /// Called (off the capture queue) when the card had fallen to another format and was put back,
    /// with the rate it had fallen to.
    var onFormatRestored: ((Double) -> Void)?
    private let queue = DispatchQueue(label: "tween.capture", qos: .userInteractive)

    /// Called on the capture queue: the frame, the host time the card stamped it with,
    /// and the host time it actually reached Tween.
    var onFrame: ((CVPixelBuffer, CFTimeInterval, CFTimeInterval) -> Void)?
    /// The card's sound as it arrives, while `beginAudioTap` is on (Record Compare's audio track).
    private var onAudio: ((CMSampleBuffer) -> Void)?

    struct Info {
        var deviceName: String
        var width: Int32
        var height: Int32
        var fps: Double
        var hasAudio: Bool
    }

    enum Failure: Error, CustomStringConvertible {
        case noCameraAccess, noDevice, cannotOpen(String)
        var description: String {
            switch self {
            case .noCameraAccess: return "Camera access is off. Allow Tween in System Settings → Privacy & Security → Camera."
            case .noDevice: return "No capture card found. Plug it in, then press Reconnect."
            case .cannotOpen(let why): return "Couldn't open the capture card: \(why)"
            }
        }
    }

    func start(completion: @escaping (Result<Info, Failure>) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { videoOK in
            guard videoOK else { completion(.failure(.noCameraAccess)); return }
            AVCaptureDevice.requestAccess(for: .audio) { audioOK in
                self.queue.async { completion(self.configure(allowAudio: audioOK)) }
            }
        }
    }

    /// Volume of the console's sound, 0…1.
    func setVolume(_ volume: Float) {
        audioPreview.volume = volume
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    // MARK: - Sound for recordings

    /// Hands the card's sound to `tap` until `endAudioTap`. Off by default: a tap costs a little CPU,
    /// so it only exists while a recording does, and it can't add delay to the picture.
    func beginAudioTap(_ tap: @escaping (CMSampleBuffer) -> Void) {
        queue.async {
            self.onAudio = tap
            guard !self.audioTapped, self.audioDevice != nil, self.session.isRunning else { return }
            self.audioOutput.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000.0,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            self.session.beginConfiguration()
            if self.session.canAddOutput(self.audioOutput) {
                self.audioOutput.setSampleBufferDelegate(self, queue: self.audioQueue)
                self.session.addOutput(self.audioOutput)
                self.audioTapped = true
            }
            self.session.commitConfiguration()
            // Adding an output renegotiates the session, and macOS drops the card to its default
            // format (20 fps on this card) when that happens. Put ours back, or a recording costs
            // the picture 40 Hz and ~7 ms of delay until the next reconnect.
            self.restoreChosenFormat()
        }
    }

    func endAudioTap() {
        queue.async {
            self.onAudio = nil
            guard self.audioTapped else { return }
            self.session.beginConfiguration()
            self.session.removeOutput(self.audioOutput)
            self.session.commitConfiguration()
            self.audioTapped = false
            self.restoreChosenFormat()
        }
    }

    // MARK: - Setup

    private func configure(allowAudio: Bool) -> Result<Info, Failure> {
        if session.isRunning { session.stopRunning() }
        audioDevice = nil   // the card may come back with different sound, or none at all
        device = nil
        chosen = nil
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }

        guard let device = Self.videoDevices().first else {
            session.commitConfiguration()
            return .failure(.noDevice)
        }
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else { throw Failure.cannotOpen("the input was refused") }
            session.addInput(input)
        } catch {
            session.commitConfiguration()
            return .failure(.cannotOpen("\(error)"))
        }

        let choice = Self.bestFormat(for: device)
        if let choice { Self.apply(choice, to: device) }
        self.device = device
        self.chosen = choice

        videoOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Self.preferredPixelFormat,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }

        var hasAudio = false
        if allowAudio, let mic = Self.audioDevice(matching: device),
           let audioInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(audioInput) {
            audioDevice = mic
            session.addInput(audioInput)
            audioPreview.volume = 1.0
            if session.canAddOutput(audioPreview) {
                session.addOutput(audioPreview)
                hasAudio = true
            }
        }

        session.commitConfiguration()
        if let choice { Self.apply(choice, to: device) }   // again: commit can reset it
        session.startRunning()
        if let choice { Self.apply(choice, to: device) }   // and once more after the card starts streaming
        Self.dumpFormats(of: device, chosen: choice?.0)
        let fps = choice?.1.maxFrameRate ?? 0

        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        return .success(Info(deviceName: device.localizedName, width: dims.width, height: dims.height,
                             fps: fps, hasAudio: hasAudio))
    }

    /// NV12 is 25% less data per frame than YUY2, so it crosses USB faster on cards that send it natively.
    static let preferredPixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

    static func videoDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices
    }

    /// The card's own audio: same name or same model as the video device, never the Mac's microphone.
    private static func audioDevice(matching video: AVCaptureDevice) -> AVCaptureDevice? {
        let audio = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external],
                                                     mediaType: .audio, position: .unspecified).devices
        if let same = audio.first(where: { $0.localizedName == video.localizedName }) { return same }
        if let model = audio.first(where: { $0.modelID == video.modelID && !video.modelID.isEmpty }) { return model }
        let key = video.localizedName.lowercased()
        return audio.first(where: {
            let n = $0.localizedName.lowercased()
            return n.contains(key) || key.contains(n) || n.contains("hdmi") || n.contains("capture")
        })
    }

    /// Every format the card offers, written to ~/Projects/Tween/Diagnostics/formats.txt so we can see them.
    static func dumpFormats(of device: AVCaptureDevice, chosen: AVCaptureDevice.Format?) {
        func fourCC(_ v: FourCharCode) -> String {
            let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((v >> $0) & 0xFF))) }
            return String(chars)
        }
        var lines = ["Device: \(device.localizedName)  model: \(device.modelID)", ""]
        for f in device.formats {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let sub = fourCC(CMFormatDescriptionGetMediaSubType(f.formatDescription))
            let rates = f.videoSupportedFrameRateRanges.map { String(format: "%.2f-%.2f", $0.minFrameRate, $0.maxFrameRate) }
            lines.append("\(f == chosen ? "*" : " ") \(d.width)x\(d.height) \(sub) \(rates.joined(separator: ", "))")
        }
        lines.append("")
        lines.append("Game Mode keys in built app: LSSupportsGameMode=\(Bundle.main.object(forInfoDictionaryKey: "LSSupportsGameMode") ?? "missing") GCSupportsGameMode=\(Bundle.main.object(forInfoDictionaryKey: "GCSupportsGameMode") ?? "missing") category=\(Bundle.main.object(forInfoDictionaryKey: "LSApplicationCategoryType") ?? "missing")")
        lines.append("Active: \(CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)) \(fourCC(CMFormatDescriptionGetMediaSubType(device.activeFormat.formatDescription))) min duration \(device.activeVideoMinFrameDuration.seconds)")
        let dir = DiagnosticsFolder.url
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? lines.joined(separator: "\n").write(to: dir.appendingPathComponent("formats.txt"), atomically: true, encoding: .utf8)
    }

    /// Picks 1920×1080 at the highest frame rate, preferring uncompressed formats (no JPEG decoding).
    static func bestFormat(for device: AVCaptureDevice) -> (AVCaptureDevice.Format, AVFrameRateRange)? {
        func maxRate(_ f: AVCaptureDevice.Format) -> Double {
            f.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        }
        func isCompressed(_ f: AVCaptureDevice.Format) -> Bool {
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            return sub == kCMVideoCodecType_JPEG || sub == kCMVideoCodecType_JPEG_OpenDML || sub == kCMVideoCodecType_H264
        }
        let fullHD = device.formats.filter {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return d.width == 1920 && d.height == 1080
        }
        let pool = fullHD.isEmpty ? device.formats : fullHD
        let ranked = pool.sorted {
            let r0 = maxRate($0), r1 = maxRate($1)
            if abs(r0 - r1) > 0.5 { return r0 > r1 }
            if isCompressed($0) != isCompressed($1) { return !isCompressed($0) }
            // The card's own format first, so macOS never has to convert on the CPU.
            let y0 = CMFormatDescriptionGetMediaSubType($0.formatDescription) == Self.preferredPixelFormat
            let y1 = CMFormatDescriptionGetMediaSubType($1.formatDescription) == Self.preferredPixelFormat
            return y0 && !y1
        }
        guard let format = ranked.first,
              let range = format.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) else { return nil }
        return (format, range)
    }

    /// Locks the card to the chosen format and frame rate. Called after the session is configured,
    /// because committing the configuration can put the device back on a default.
    static func apply(_ choice: (AVCaptureDevice.Format, AVFrameRateRange), to device: AVCaptureDevice) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.activeFormat = choice.0
        device.activeVideoMinFrameDuration = choice.1.minFrameDuration
        device.activeVideoMaxFrameDuration = choice.1.minFrameDuration
        device.unlockForConfiguration()
    }

    // MARK: - Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if output === audioOutput { onAudio?(sampleBuffer); return }
        let arrived = CACurrentMediaTime()
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let clock = session.synchronizationClock {
            pts = CMSyncConvertTime(pts, from: clock, to: CMClockGetHostTimeClock())
        }
        onFrame?(pixelBuffer, CMTimeGetSeconds(pts), arrived)
        formatChecks &+= 1
        if formatChecks % 120 == 0 { watchFormat() }   // ~every 2 s at 60 Hz
    }

    // MARK: - Keeping the chosen format

    /// The rate the card is actually running at, when it is no longer the one Tween chose.
    /// `nil` when it is fine. Reads are cheap and safe from the capture thread.
    private func fallenRate() -> Double? {
        guard let chosen, let device else { return nil }
        let active = device.activeVideoMinFrameDuration
        let dims = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        let want = CMVideoFormatDescriptionGetDimensions(chosen.0.formatDescription)
        let slower = !active.isValid || active > chosen.1.minFrameDuration
        guard slower || dims.width != want.width || dims.height != want.height else { return nil }
        return active.isValid && active.seconds > 0 ? 1.0 / active.seconds : 0
    }

    /// Puts the chosen format back. Called on the capture queue right after a commit,
    /// because that is when macOS resets the card.
    private func restoreChosenFormat() {
        guard let fallen = fallenRate() else { return }
        scheduleFormatFix(fallen)
    }

    /// Applying a format takes the device lock, which can block for a few milliseconds: never do that
    /// on the capture thread, where it would delay a frame.
    private func scheduleFormatFix(_ fallen: Double) {
        fixQueue.async { [weak self] in
            guard let self, let chosen = self.chosen, let device = self.device else { return }
            Self.apply(chosen, to: device)
            self.onFormatRestored?(fallen)
        }
    }

    /// A slow safety net for a fallback Tween did not cause (HDMI re-sync, display change):
    /// better to fix the card than run at 20 fps in silence. The lock-and-apply runs off the
    /// capture thread so a frame never waits on it.
    private func watchFormat() {
        guard let fallen = fallenRate() else { return }
        scheduleFormatFix(fallen)
    }
}
