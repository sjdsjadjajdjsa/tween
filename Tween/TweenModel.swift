import SwiftUI
import Observation
import CoreImage
import AppKit

/// Everything the UI shows. Updated on the main thread only.
@Observable
final class TweenModel {
    enum State { case starting, live, failed }

    var state: State = .starting
    var message = "Looking for your capture card…"
    var deviceName = ""
    var resolution = ""
    var signalHz: Double = 0
    var hasAudio = false

    var gameFPS: Double = 0
    var shownFPS: Double = 0
    var latencyMs: Double = 0

    /// True once the first frame from the card is on screen (the loading screen waits for this).
    var firstFrameShown = false
    private let launchTime = CACurrentMediaTime()

    // Settings, remembered between launches.
    var instant = false {
        didSet { renderer?.instant = instant; Self.defaults.set(instant, forKey: Keys.instant) }
    }

    /// Picture sharpening, 0...1 (0 = off). Brightness only, in the display shader.
    var sharpen: Double = 0 {
        didSet { renderer?.setSharpen(Float(sharpen)); Self.defaults.set(sharpen, forKey: Keys.sharpen) }
    }
    var volume: Double = 1.0 {
        didSet { applyVolume(); Self.defaults.set(volume, forKey: Keys.volume) }
    }
    var muted = false {
        didSet { applyVolume(); Self.defaults.set(muted, forKey: Keys.muted) }
    }

    /// Frame generation: "off" or "neural". Neural loads its model in the background (~1.6 s, during the intro).
    var frameGenMethod = "off" {
        didSet { Self.defaults.set(frameGenMethod, forKey: Keys.frameGenMethod); applyFrameGen() }
    }
    /// What the picture aims at: "60", "90" or "120" frames per second. Best effort - inside each gap the
    /// renderer makes as many frames as the measured cost allows, and the pill shows what was achieved.
    var frameGenTarget = "60" {
        didSet { Self.defaults.set(frameGenTarget, forKey: Keys.frameGenTarget); applyFrameGen() }
    }
    /// Motion guard strength: "off", "gentle" (default: only really fast spins) or "strong" (fast turns too).
    /// Skips the generated frame when the camera moves too fast for it, where thin details like hair glitch.
    /// Adds no delay at any strength.
    var motionGuardLevel = "gentle" {
        didSet { Self.defaults.set(motionGuardLevel, forKey: Keys.motionGuard); applyMotionGuard() }
    }

    /// "" when frame gen is running or off; otherwise what it's doing ("Warming up…") or why it can't run.
    var frameGenStatus = ""
    var generatedFPS: Double = 0

    /// Record Compare is running since this moment.
    var recordingSince: Date?
    private var recorder: CompareRecorder?

    /// Frame gen is running, so there's something to compare against.
    var canRecordCompare: Bool { frameGenMethod == "neural" && frameGenStatus.isEmpty && state == .live }
    private var interpolator: NeuralInterpolator?

    private static let defaults = UserDefaults.standard
    private enum Keys {
        static let instant = "instant", volume = "volume", muted = "muted"
        static let sharpen = "sharpen"
        static let frameGenMethod = "frameGenMethod", frameGenTarget = "frameGenTarget"
        static let motionGuard = "motionGuardLevel"
    }

    /// A short note that fades out, e.g. after saving a screenshot.
    var toast: String?

    private let renderer: Renderer?
    private let capture = CaptureEngine()
    private var timer: Timer?
    private let ciContext = CIContext()
    private var logTick = 0
    private let logURL: URL = {
        let dir = DiagnosticsFolder.url
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("live.log")
    }()

    var rendererForView: Renderer? { renderer }

    /// How frame generation is set up, for the log line.
    private var frameGenLabel: String {
        switch frameGenMethod {
        case "neural": return "neural-\(frameGenTarget)"
        case "lookahead": return "lookahead"
        default: return "off"
        }
    }

    /// Diagnostics for the panel: the delay history and where each generated frame's time went.
    func delayHistory() -> [FrameStats.Sample] { renderer?.stats.history() ?? [] }
    var genAverages: GenLog.Averages { renderer?.genLog.averages ?? .init() }

    init() {
        renderer = Renderer.make()
        if renderer == nil {
            state = .failed
            message = "This Mac's graphics couldn't be set up."
        }
        let d = Self.defaults
        instant = d.bool(forKey: Keys.instant)
        sharpen = d.double(forKey: Keys.sharpen)
        volume = d.object(forKey: Keys.volume) as? Double ?? 1.0
        muted = d.bool(forKey: Keys.muted)
        frameGenMethod = d.string(forKey: Keys.frameGenMethod) ?? "neural"
        // Older builds stored "sixty" / "double"; carry those forward instead of resetting the choice.
        switch d.string(forKey: Keys.frameGenTarget) {
        case "sixty": frameGenTarget = "60"
        case "double": frameGenTarget = "120"
        case let stored?: frameGenTarget = stored
        case nil: frameGenTarget = "60"
        }
        motionGuardLevel = d.string(forKey: Keys.motionGuard) ?? "gentle"
        applyMotionGuard()
        renderer?.instant = instant  // didSet doesn't run inside init
        renderer?.setSharpen(Float(sharpen))
        renderer?.onFirstPresent = { [weak self] in
            DispatchQueue.main.async {
                guard let self, !self.firstFrameShown else { return }
                self.firstFrameShown = true
                let ms = (CACurrentMediaTime() - self.launchTime) * 1000
                self.appendLine(String(format: "%@ startup: first frame on screen %.0f ms after launch\n",
                                       Date().formatted(date: .omitted, time: .standard), ms))
            }
        }
        applyFrameGen()  // didSet doesn't run inside init
    }

    /// Limits per strength: how far the picture may slide between two real frames (1080p pixels), and
    /// how different it may still be once lined up (a cut, or a slide too fast to track). First guesses,
    /// to be tuned from Diagnostics/motion.txt.
    private func applyMotionGuard() {
        switch motionGuardLevel {
        case "strong": renderer?.setMotionGuard(.init(pixels: 90, cutError: 12))
        case "gentle": renderer?.setMotionGuard(.init(pixels: 140, cutError: 15))
        default: renderer?.setMotionGuard(nil)
        }
    }

    /// Starts, retargets or stops frame generation to match the settings.
    private func applyFrameGen() {
        guard let renderer else { return }
        // A split-screen comparison only means something while Neural is the method: stop the clip
        // rather than keep writing one with both halves identical.
        if frameGenMethod != "neural", recorder != nil { toggleCompareRecording() }
        let target = Renderer.FrameGenTarget(rawValue: Int(frameGenTarget) ?? 60) ?? .fps60
        if frameGenMethod == "lookahead" {   // no model to load: Vision's flow is ready when called
            interpolator?.stop()
            interpolator = nil
            frameGenStatus = ""
            renderer.setFrameGen(.lookahead, target: target)
            return
        }
        guard frameGenMethod == "neural" else {
            renderer.setFrameGen(nil, target: target)
            interpolator?.stop()
            interpolator = nil
            frameGenStatus = ""
            return
        }
        if let interpolator {
            if interpolator.isReady { renderer.setFrameGen(.neural(interpolator), target: target) }
            return
        }
        guard NeuralInterpolator.isSupported else {
            frameGenStatus = "This Mac doesn't support Neural frame generation."
            return
        }
        frameGenStatus = "Warming up…"
        let starting = NeuralInterpolator()
        interpolator = starting
        let began = CACurrentMediaTime()
        starting.start { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.interpolator === starting else { return }
                switch state {
                case .ready:
                    self.frameGenStatus = ""
                    let target = Renderer.FrameGenTarget(rawValue: Int(self.frameGenTarget) ?? 60) ?? .fps60
                    renderer.setFrameGen(.neural(starting), target: target)
                    self.appendLine(String(format: "%@ neural: model ready in %.0f ms\n",
                                           Date().formatted(date: .omitted, time: .standard),
                                           (CACurrentMediaTime() - began) * 1000))
                case .unavailable(let why):
                    self.frameGenStatus = why
                    self.interpolator = nil
                case .warmingUp:
                    break
                }
            }
        }
    }

    func start() {
        guard let renderer else { return }
        state = .starting
        message = "Looking for your capture card…"
        renderer.stats.reset()
        capture.onFrame = { [renderer] buffer, stamped, arrived in
            renderer.submit(buffer, captureTime: stamped, arrivalTime: arrived)
        }
        renderer.startRendering()
        // The card can be dropped to a slower format by a session change. Say so, so a fallback
        // never shows up as "Tween feels delayed" with no explanation.
        capture.onFormatRestored = { [weak self] fallen in
            DispatchQueue.main.async {
                guard let self else { return }
                self.showToast(fallen > 0
                    ? "Capture card fell to \(Int(fallen.rounded())) fps - restored"
                    : "Capture card format restored")
            }
        }
        capture.start { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let info):
                    self.state = .live
                    self.deviceName = info.deviceName
                    self.resolution = "\(info.width)×\(info.height)"
                    self.hasAudio = info.hasAudio
                    self.message = ""
                    self.applyVolume()
                case .failure(let failure):
                    self.state = .failed
                    self.message = failure.description
                }
            }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, let renderer = self.renderer else { return }
            let s = renderer.stats.snapshot()
            self.signalHz = s.signalFPS
            self.gameFPS = s.gameFPS
            self.shownFPS = s.shownFPS
            self.latencyMs = s.latencyMs
            self.generatedFPS = s.generatedFPS
            self.logTick += 1
            if self.logTick % 8 == 0 { self.appendLog(s) }
        }
    }

    /// One line every 2 seconds in ~/Projects/Tween/Diagnostics/live.log, so a run can be read back afterwards.
    private func appendLog(_ s: FrameStats.Snapshot) {
        let fullscreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false
        // Where the time went on the generated gaps since the last line ("" when frame gen was idle).
        let gen = renderer?.genLog.flush() ?? ""
        let size = renderer?.layer.drawableSize ?? .zero
        let line = String(format: "%@ signal=%.0f game=%.0f shown=%.0f gen=%.0f guard=%.0f delay=%.1f stamp=%.1f instant=%@ framegen=%@ mguard=%@ fullscreen=%@ rec=%@ win=%@ audio=%@ note=%@ drawable=%.0fx%.0f%@\n",
                          Date().formatted(date: .omitted, time: .standard),
                          s.signalFPS, s.gameFPS, s.shownFPS, s.generatedFPS, s.guardedFPS, s.latencyMs, s.stampMs,
                          instant ? "on" : "off", frameGenLabel, motionGuardLevel,
                          fullscreen ? "yes" : "no", renderer?.isRecording == true ? "on" : "off",
                          renderer?.isOnScreen == true ? "on" : "off", capture.audioStatus,
                          renderer?.lastNote ?? "-",
                          size.width, size.height, gen.isEmpty ? "" : " " + gen)
        appendLine(line)
    }

    private func appendLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }

    /// Starts or stops Record Compare (split-screen video in Movies/Tween).
    func toggleCompareRecording() {
        if let recorder {
            self.recorder = nil
            recordingSince = nil
            renderer?.setRecorder(nil)
            capture.endAudioTap()
            showToast("Saving…")
            recorder.finish { [weak self] url in
                self?.showToast(url == nil ? "Nothing was recorded" : "Saved to Movies → Tween")
            }
            return
        }
        guard canRecordCompare else {
            showToast("Turn on Neural in the left panel first")
            return
        }
        guard let renderer, let recorder = CompareRecorder(device: renderer.device, withAudio: hasAudio) else {
            showToast("Couldn't start recording")
            return
        }
        self.recorder = recorder
        recordingSince = Date()
        renderer.setRecorder(recorder)
        // The card's sound goes into the same file; the tap is removed when recording stops.
        capture.beginAudioTap { [weak recorder] buffer in recorder?.appendAudio(buffer) }
    }

    func reconnect() {
        capture.stop()
        start()
    }

    private func applyVolume() {
        capture.setVolume(muted ? 0 : Float(volume))
    }

    /// Saves the current frame, as the card sent it, to Pictures/Tween.
    func takeScreenshot() {
        guard let buffer = renderer?.latestFrame() else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Tween")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stamp = Date.fileStamp()
        let url = folder.appendingPathComponent("Tween \(stamp).png")
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        do {
            try ciContext.writePNGRepresentation(of: image, to: url, format: .RGBA8, colorSpace: space)
            showToast("Saved to Pictures → Tween")
        } catch {
            showToast("Couldn't save the screenshot")
        }
    }

    func showToast(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if self.toast == text { self.toast = nil }
        }
    }
}
