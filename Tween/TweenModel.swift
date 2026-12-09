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
    /// The card can vanish (cable pulled, HDMI re-sync, another app grabbing it). When that happens Tween
    /// looks for it again - 1 s, 2 s, then every 5 s - and never touches a setting. Nothing here runs while
    /// frames are flowing, so a normal session behaves exactly as before.
    private var recovery: Task<Void, Never>?
    private var emptySignalTicks = 0

    // Settings, remembered between launches.
    /// Colour look, neutral at these values. Applied in the display shader, so nothing here costs delay.
    var saturation = 1.0 { didSet { applyColour(); Self.defaults.set(saturation, forKey: Keys.saturation); markCustom() } }
    var vibrance = 0.0 { didSet { applyColour(); Self.defaults.set(vibrance, forKey: Keys.vibrance); markCustom() } }
    var contrast = 0.0 { didSet { applyColour(); Self.defaults.set(contrast, forKey: Keys.contrast); markCustom() } }
    var temperature = 0.0 { didSet { applyColour(); Self.defaults.set(temperature, forKey: Keys.temperature); markCustom() } }

    /// Removes the banding 8-bit gradients show in skies and fog: a least-significant-bit of noise, which is
    /// invisible on its own but breaks up the steps.
    var deband = false { didSet { applyColour(); Self.defaults.set(deband, forKey: Keys.deband); markCustom() } }

    /// A one-click look: colour, sharpening and deband together. Moving any slider drops it to "custom" rather
    /// than pretending the picture still matches a named preset.
    var lookPreset = "neutral" {
        didSet {
            guard !applyingLook, lookPreset != "custom" else { return }
            Self.defaults.set(lookPreset, forKey: Keys.look)
            applyLook(lookPreset)
        }
    }
    private var applyingLook = false

    private func markCustom() {
        guard !applyingLook, lookPreset != "custom" else { return }
        lookPreset = "custom"
        Self.defaults.set("custom", forKey: Keys.look)
    }

    func applyLook(_ name: String) {
        applyingLook = true
        defer { applyingLook = false }
        switch name {
        case "vivid":
            saturation = 1.15; vibrance = 0.35; contrast = 0.10; temperature = 0; sharpen = 0.25; deband = true
        case "cinematic":
            saturation = 0.95; vibrance = 0.10; contrast = 0.18; temperature = -0.15; sharpen = 0.15; deband = true
        case "warm":
            saturation = 1.05; vibrance = 0.20; contrast = 0.05; temperature = 0.35; sharpen = 0.10; deband = true
        default:
            saturation = 1.0; vibrance = 0; contrast = 0; temperature = 0; sharpen = 0; deband = false
        }
    }

    func applyColour() {
        renderer?.setColour(saturation: Float(saturation), vibrance: Float(vibrance),
                            contrast: Float(contrast), temperature: Float(temperature),
                            dither: deband ? 1 : 0)
    }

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

    /// A recording (Record or Record Compare) is running since this moment.
    var recordingSince: Date?
    /// Which kind is running, while `recordingSince` is set.
    var recordingKind: CompareRecorder.Kind?
    private var recorder: CompareRecorder?

    /// Instant Replay: keeps the last 30 s of what you see; ⌃⌘C (or Save Replay) saves them.
    var instantReplay = false {
        didSet { Self.defaults.set(instantReplay, forKey: "instantReplay"); applyReplay() }
    }
    private var replay: ReplayRecorder?

    /// Record works whenever there's a picture: with frame gen on it saves the smooth picture you see.
    var canRecordClip: Bool { state == .live }

    /// Frame gen is running, so there's something to compare against.
    var canRecordCompare: Bool { frameGenMethod == "neural" && frameGenStatus.isEmpty && state == .live }
    private var interpolator: NeuralInterpolator?

    private static let defaults = UserDefaults.standard
    private enum Keys {
        static let instant = "instant", volume = "volume", muted = "muted"
        static let sharpen = "sharpen"
        static let saturation = "saturation", vibrance = "vibrance"
        static let contrast = "contrast", temperature = "temperature", deband = "deband"
        static let look = "lookPreset"
        static let frameGenMethod = "frameGenMethod", frameGenTarget = "frameGenTarget"
        static let motionGuard = "motionGuardLevel"
    }

    /// A short note that fades out, e.g. after saving a screenshot.
    var toast: String?
    /// Result of the last quality measurement, shown in the diagnostics card.
    var qualityText = ""
    /// The Settings card, shown over the picture like the other panels.
    var settingsShown = false
    /// Update checking: one HTTPS request when asked, never in the background.
    var updateStatus = ""
    var updateBusy = false
    var updateAvailable: Updater.Release?
    /// Last measured frame quality in dB, shown beside the delay so quality and cost are read together.
    var qualityDb: Double?
    /// The Mac output device's name, refreshed once a second (it changes when headphones are plugged in).
    var outputDevice = ""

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
        saturation = d.object(forKey: Keys.saturation) as? Double ?? 1
        vibrance = d.object(forKey: Keys.vibrance) as? Double ?? 0
        contrast = d.object(forKey: Keys.contrast) as? Double ?? 0
        temperature = d.object(forKey: Keys.temperature) as? Double ?? 0
        deband = d.bool(forKey: Keys.deband)
        lookPreset = d.string(forKey: Keys.look) ?? "neutral"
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
        instantReplay = d.bool(forKey: "instantReplay")   // starts once the card is live
        applyMotionGuard()
        renderer?.instant = instant  // didSet doesn't run inside init
        renderer?.setSharpen(Float(sharpen))
        applyColour()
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
        // The localShare limits are provisional: they are tuned from a play session's own numbers
        // (motion.txt), because how much of the frame a character occupies depends on the game and the camera.
        // Set from a real RDR2/GTA session (2026-12-09, 2,400 gaps): the old Gentle (140 px / 15 / 8 %)
        // skipped 27 % of frames and turned normal play into a 60↔40 fps stutter. A skip IS a stutter, so
        // Gentle only catches the extreme (target ~1-2 % of gaps), and Strong a few per cent more.
        case "strong": renderer?.setMotionGuard(.init(pixels: 144, cutError: 20, localShare: 0.20, holdNext: true))
        case "gentle": renderer?.setMotionGuard(.init(pixels: 192, cutError: 30, localShare: 0.30, holdNext: false))
        default: renderer?.setMotionGuard(nil)
        }
    }

    /// Starts, retargets or stops frame generation to match the settings.
    private func applyFrameGen() {
        guard let renderer else { return }
        // A split-screen comparison only means something while Neural is the method: stop the clip
        // rather than keep writing one with both halves identical.
        if frameGenMethod != "neural", recordingKind == .compare { toggleCompareRecording() }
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
        // Diagnostics only: a request file in Diagnostics/ dumps three raw frames for the offline probe.
        if FileManager.default.fileExists(atPath: DiagnosticsFolder.url.appendingPathComponent("dump").path) {
            try? FileManager.default.removeItem(at: DiagnosticsFolder.url.appendingPathComponent("dump"))
            renderer.requestFrameDump(3)
        }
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
            DispatchQueue.main.async { self?.apply(result) }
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
            if self.logTick % 4 == 0 { self.outputDevice = AudioRoute.outputName() }
            if self.logTick % 8 == 0 { self.appendLog(s) }
            self.watchForLostSignal(s)
        }
    }

    /// One line every 2 seconds in ~/Projects/Tween/Diagnostics/live.log, so a run can be read back afterwards.
    private func appendLog(_ s: FrameStats.Snapshot) {
        let fullscreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false
        // Where the time went on the generated gaps since the last line ("" when frame gen was idle).
        let gen = renderer?.genLog.flush() ?? ""
        let size = renderer?.layer.drawableSize ?? .zero
        let line = String(format: "%@ signal=%.0f game=%.0f shown=%.0f gen=%.0f guard=%.0f delay=%.1f stamp=%.1f instant=%@ framegen=%@ mguard=%@ fullscreen=%@ rec=%@ win=%@ audio=%@ out=%@ note=%@ model=%.1f loc=%.1f eng=%.1f wake=%.1f cad=%.1f/%.1f drawable=%.0fx%.0f%@\n",
                          Date().formatted(date: .omitted, time: .standard),
                          s.signalFPS, s.gameFPS, s.shownFPS, s.generatedFPS, s.guardedFPS, s.latencyMs, s.stampMs,
                          instant ? "on" : "off", frameGenLabel, motionGuardLevel,
                          fullscreen ? "yes" : "no", recorder != nil ? "on" : "off",
                          renderer?.isOnScreen == true ? "on" : "off", capture.audioStatus, outputDevice.isEmpty ? "-" : outputDevice,
                          renderer?.lastNote ?? "-", renderer?.modelMs ?? 0, (renderer?.lastLocalShare ?? 0) * 100, renderer?.engineMs ?? 0, renderer?.wakeMs ?? 0, s.cadenceMs, s.cadenceP95Ms,
                          size.width, size.height, gen.isEmpty ? "" : " " + gen)
        appendLine(line)
    }

    /// A 2-second line is ~400 bytes, so a long session would grow `live.log` without limit (it reached 3.8 MB
    /// in one evening). Past 4 MB the oldest lines are dropped and the tail kept.
    private var logBytes = 0

    private func trimLogIfNeeded() {
        if logBytes == 0,
           let attributes = try? FileManager.default.attributesOfItem(atPath: logURL.path),
           let size = attributes[.size] as? Int {
            logBytes = size
        }
        guard logBytes > 4_000_000,
              let text = try? String(contentsOf: logURL, encoding: .utf8) else { return }
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(3000).joined(separator: "\n")
        try? kept.write(to: logURL, atomically: true, encoding: .utf8)
        logBytes = kept.utf8.count
    }

    private func appendLine(_ line: String) {
        trimLogIfNeeded()
        guard let data = line.data(using: .utf8) else { return }
        logBytes += data.count
        if let handle = try? FileHandle(forWritingTo: logURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: logURL)
        }
    }

    /// Starts or stops Record Compare (split-screen video in Movies/Tween).
    func toggleCompareRecording() { toggleRecording(.compare) }

    /// Starts or stops Record (the picture as shown, full size, in Movies/Tween).
    func toggleClipRecording() { toggleRecording(.clip) }

    private func toggleRecording(_ kind: CompareRecorder.Kind) {
        if let recorder {
            // Either button (or the hotkey) stops whatever is running.
            self.recorder = nil
            recordingSince = nil
            recordingKind = nil
            updateSinks()
            showToast("Saving…")
            recorder.finish { [weak self] url in
                self?.showToast(url == nil ? "Nothing was recorded" : "Saved to Movies → Tween")
            }
            return
        }
        if kind == .compare, !canRecordCompare {
            showToast("Turn on Neural in the left panel first")
            return
        }
        guard canRecordClip else { return }
        guard let renderer, let recorder = CompareRecorder(device: renderer.device, withAudio: hasAudio, kind: kind) else {
            showToast("Couldn't start recording")
            return
        }
        self.recorder = recorder
        recordingKind = kind
        recordingSince = Date()
        updateSinks()
    }

    /// Instant Replay on (once there's a picture) or off.
    private func applyReplay() {
        if instantReplay, replay == nil, state == .live, let renderer {
            replay = ReplayRecorder(device: renderer.device, withAudio: hasAudio)
            if replay == nil { showToast("Couldn't start Instant Replay") }
        } else if !instantReplay, let replay {
            replay.stop()
            self.replay = nil
        }
        updateSinks()
    }

    /// Points the renderer and the card's sound at whatever is taking frames: a recording, the replay, or both.
    private func updateSinks() {
        var sinks: [FrameSink] = []
        if let recorder { sinks.append(recorder) }
        if let replay { sinks.append(replay) }
        let sink: FrameSink? = sinks.isEmpty ? nil : sinks.count == 1 ? sinks[0] : SinkTee(sinks)
        renderer?.setRecorder(sink)
        if let sink {
            capture.beginAudioTap { buffer in sink.appendAudio(buffer) }
        } else {
            capture.endAudioTap()
        }
    }

    /// Saves the last 30 seconds (Instant Replay) to Movies/Tween.
    func saveReplay() {
        guard let replay else {
            showToast("Turn on Instant Replay in Settings first")
            return
        }
        replay.save { [weak self] url in
            guard let self else { return }
            if url != nil {
                NSSound(named: "Glass")?.play()
                self.showToast("Saved the last 30 s to Movies → Tween")
            } else {
                self.showToast("Nothing to save yet")
            }
        }
    }

    func reconnect() {
        recovery?.cancel()
        recovery = nil
        capture.stop()
        start()
    }

    // MARK: - Losing and finding the card

    private func apply(_ result: Result<CaptureEngine.Info, CaptureEngine.Failure>) {
        switch result {
        case .success(let info):
            state = .live
            deviceName = info.deviceName
            resolution = "\(info.width)×\(info.height)"
            hasAudio = info.hasAudio
            message = ""
            applyReplay()
            emptySignalTicks = 0
            applyVolume()
        case .failure(let failure):
            state = .failed
            message = failure.description
        }
    }

    /// Two seconds of no frames while we thought the card was live means it went away.
    private func watchForLostSignal(_ snapshot: FrameStats.Snapshot) {
        guard state == .live, recovery == nil else { return }
        emptySignalTicks = snapshot.signalFPS < 1 ? emptySignalTicks + 1 : 0
        guard emptySignalTicks >= 8 else { return }
        beginRecovery()
    }

    private func beginRecovery() {
        guard recovery == nil else { return }
        state = .starting
        message = "Looking for your capture card…"
        recovery = Task { @MainActor [weak self] in
            var attempt = 1
            while !Task.isCancelled {
                guard let self else { return }
                let result = await withCheckedContinuation { (done: CheckedContinuation<Result<CaptureEngine.Info, CaptureEngine.Failure>, Never>) in
                    self.capture.start { done.resume(returning: $0) }
                }
                self.apply(result)
                if self.state == .live { break }
                let pause = attempt == 1 ? 1 : (attempt == 2 ? 2 : 5)
                attempt += 1
                try? await Task.sleep(for: .seconds(pause))
            }
            self?.recovery = nil
        }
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

    /// Hold back a frame, rebuild it with the model, and score the rebuild against the original (PSNR).
    /// Pauses frame generation for a second while it samples; changes no setting.
    func measureFrameQuality() {
        guard let renderer, frameGenMethod == "neural" else { return }
        guard !renderer.isMeasuringQuality else { return }
        qualityText = "Measuring…"
        renderer.measureQuality(samples: 8) { [weak self] psnr in
            DispatchQueue.main.async {
                guard let self else { return }
                if let psnr {
                    self.qualityDb = psnr
                    self.qualityText = String(format: "%.1f dB", psnr)
                } else {
                    self.qualityText = "No frames to measure"
                }
            }
        }
    }

    /// Menu commands: next method, next guard level. Both show a toast, because a shortcut with no
    /// feedback is a shortcut you press twice.
    func checkForUpdates() {
        guard !updateBusy else { return }
        updateBusy = true
        updateStatus = "Checking…"
        Updater.check { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.updateBusy = false
                switch result {
                case .success(let release):
                    self.updateAvailable = release
                    self.updateStatus = release.map { "Version \($0.version) is available." }
                        ?? "You're on the newest version (\(Updater.currentVersion))."
                case .failure(let failure):
                    self.updateAvailable = nil
                    self.updateStatus = failure.description
                }
            }
        }
    }

    func installUpdate() {
        guard let release = updateAvailable, !updateBusy else { return }
        updateBusy = true
        Updater.install(release) { [weak self] message in
            DispatchQueue.main.async { self?.updateStatus = message }
        } done: { [weak self] result in
            DispatchQueue.main.async {
                self?.updateBusy = false
                if case .failure(let failure) = result { self?.updateStatus = failure.description }
            }
        }
    }

    func cycleMethod() {
        switch frameGenMethod {
        case "off": frameGenMethod = "neural"
        case "neural": frameGenMethod = "lookahead"
        default: frameGenMethod = "off"
        }
        showToast(frameGenMethod == "off" ? "Frame generation off"
                  : frameGenMethod == "neural" ? "Neural" : "Lookahead")
    }

    func cycleGuard() {
        switch motionGuardLevel {
        case "off": motionGuardLevel = "gentle"
        case "gentle": motionGuardLevel = "strong"
        default: motionGuardLevel = "off"
        }
        showToast("Motion guard: \(motionGuardLevel.capitalized)")
    }

    func showToast(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            if self.toast == text { self.toast = nil }
        }
    }
}
