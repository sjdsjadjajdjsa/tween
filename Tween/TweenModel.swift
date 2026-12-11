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
    /// Neural's model is running slow because the Mac is busy elsewhere, so generated frames start missing
    /// their slot. The stats pill says so; nothing changes on its own.
    var macBusy = false
    /// The pill's always-on status while Neural runs: green Smooth, yellow Mac busy (the model is near its time
    /// limit), yellow Uneven (frames reach the screen unevenly on the Mac's side), yellow Game dipping (the console
    /// itself is skipping frames, which no Mac setting fixes), red Overloaded (smooth frames are actually being
    /// missed). `.none` when there's nothing to judge.
    enum Performance: String { case none, smooth, busy, uneven, dipping, overloaded }
    var performance = Performance.none
    @ObservationIgnored private var overloadWatch = OverloadWatch()
    @ObservationIgnored private var busyWatch = MacBusyWatch()
    @ObservationIgnored private var pacingWatch = PacingWatch()
    @ObservationIgnored private var dipWatch = GameDipWatch()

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
    /// Colour pop, 0...1: greens, cyans and pinks louder and olive foliage greener, other colours and skin alone.
    var pop = 0.0 { didSet { applyColour(); Self.defaults.set(pop, forKey: Keys.pop); markCustom() } }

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

    /// A slider moved: the Look becomes "custom", unless the values now match a preset exactly (Reset lands on
    /// Neutral, say), in which case it shows that preset's name.
    private func markCustom() {
        guard !applyingLook else { return }
        let name = Self.looks.first(where: { $0.value.matches(currentLook) })?.key ?? "custom"
        guard name != lookPreset else { return }
        applyingLook = true
        lookPreset = name
        applyingLook = false
        Self.defaults.set(name, forKey: Keys.look)
    }

    /// A Look is colour and deband. Sharpen is not part of it (2026-12-09): it lives in the Frame Gen panel, so
    /// moving it there turned the Picture panel's Look to "Custom" with no change in the Picture panel.
    struct Look: Equatable {
        var saturation, vibrance, contrast, temperature: Double
        var deband: Bool
        var pop = 0.0

        /// Same picture, allowing for the rounding a slider and UserDefaults can add.
        func matches(_ other: Look) -> Bool {
            deband == other.deband
                && [saturation - other.saturation, vibrance - other.vibrance, contrast - other.contrast,
                    temperature - other.temperature, pop - other.pop].allSatisfy { abs($0) < 0.001 }
        }
    }

    /// Tuned for the OKLab grade (2026-12-09): saturation and vibrance keep hue and lightness, contrast is an
    /// S-curve (about half as strong per step as the old straight line), and colours that would clip are fitted
    /// instead. So the numbers differ from the old ones for a similar strength, with true colours.
    static let looks: [String: Look] = [
        "neutral":   Look(saturation: 1.0, vibrance: 0, contrast: 0, temperature: 0, deband: false),
        "vivid":     Look(saturation: 1.12, vibrance: 0.55, contrast: 0.20, temperature: 0, deband: true, pop: 0.35),
        // CJ, 2026-12-10: GTA 6's greens read olive and everything warm; wanted greens, pinks and cyans to pop.
        "pop":       Look(saturation: 1.10, vibrance: 0.50, contrast: 0.22, temperature: -0.10, deband: true, pop: 1.0),
        "cinematic": Look(saturation: 0.92, vibrance: 0.05, contrast: 0.40, temperature: -0.15, deband: true),
        "warm":      Look(saturation: 1.0, vibrance: 0.15, contrast: 0.10, temperature: 0.70, deband: true),
    ]
    /// The presets' values before that rework, so a Look saved with them still reads as its preset and moves
    /// to the new values instead of showing as Custom.
    private static let oldLooks: [String: Look] = [
        "vivid":     Look(saturation: 1.15, vibrance: 0.35, contrast: 0.10, temperature: 0, deband: true),
        "cinematic": Look(saturation: 0.95, vibrance: 0.10, contrast: 0.18, temperature: -0.15, deband: true),
        "warm":      Look(saturation: 1.05, vibrance: 0.20, contrast: 0.05, temperature: 0.35, deband: true),
    ]

    private var currentLook: Look {
        Look(saturation: saturation, vibrance: vibrance, contrast: contrast, temperature: temperature, deband: deband,
             pop: pop)
    }

    func applyLook(_ name: String) {
        applyingLook = true
        defer { applyingLook = false }
        let look = Self.looks[name] ?? Self.looks["neutral"]!
        saturation = look.saturation; vibrance = look.vibrance; contrast = look.contrast
        temperature = look.temperature; deband = look.deband; pop = look.pop
    }

    func applyColour() {
        renderer?.setColour(saturation: Float(saturation), vibrance: Float(vibrance),
                            contrast: Float(contrast), temperature: Float(temperature),
                            dither: deband ? (DebandStrength(rawValue: debandStrength) ?? .medium).dither : 0,
                            pop: Float(pop))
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
    /// Holds the sound back by the picture's measured delay, so it lines up with frame generation.
    var lipSync = true {
        didSet { Self.defaults.set(lipSync, forKey: Keys.lipSync); applyLipSync() }
    }
    /// A light compressor for late-night play: explosions down, voices up. No added buffering.
    var nightMode = false {
        didSet { applyNight(); Self.defaults.set(nightMode, forKey: Keys.nightMode) }
    }
    /// Sound look: "off" (default), "clear", "bass" or "footsteps". EQ in the audio callback, no added delay.
    var soundLook = "off" {
        didSet { applyTone(); Self.defaults.set(soundLook, forKey: Keys.soundLook) }
    }
    /// Dialogue boost: "off" (default), "low", "medium" or "high". Voices up in the middle of the mix.
    var dialogueBoost = "off" {
        didSet { applyTone(); Self.defaults.set(dialogueBoost, forKey: Keys.dialogueBoost) }
    }
    private func applyTone() { capture.setTone(look: soundLook, dialogue: dialogueBoost) }
    /// Night mode's strength: "low", "medium" (the original curve) or "high".
    var nightStrength = "medium" {
        didSet { applyNight(); Self.defaults.set(nightStrength, forKey: Keys.nightStrength) }
    }
    /// Deband's strength: "low", "medium" (the original one bit of noise) or "high". Not part of a Look.
    var debandStrength = "medium" {
        didSet { applyColour(); Self.defaults.set(debandStrength, forKey: Keys.debandStrength) }
    }
    /// Lip sync fine-tune, -40...+40 ms on top of the measured hold. Positive = sound later. 0 = Auto alone.
    var lipSyncOffsetMs: Double = 0 {
        didSet {
            capture.setLipSyncOffset(lipSyncOffsetMs)
            Self.defaults.set(lipSyncOffsetMs, forKey: Keys.lipSyncOffset)
            applyLipSync()
        }
    }

    private func applyNight() {
        capture.setNightMode(nightMode, strength: NightStrength(rawValue: nightStrength) ?? .medium)
    }
    /// How far lip sync is holding the sound right now, for the Sound panel.
    var lipSyncHoldMs: Double = 0

    /// Frame generation: "off", "neural" (default) or "lookahead" (experimental). Neural loads its model in the
    /// background (~1.6 s, during the intro).
    var frameGenMethod = "off" {
        didSet { Self.defaults.set(frameGenMethod, forKey: Keys.frameGenMethod); applyFrameGen() }
    }
    /// What the picture aims at: "60", "90" or "120" frames per second. Best effort - inside each gap the
    /// renderer makes as many frames as the measured cost allows, and the pill shows what was achieved.
    var frameGenTarget = "60" {
        didSet { Self.defaults.set(frameGenTarget, forKey: Keys.frameGenTarget); applyFrameGen() }
    }
    /// Neural's working size: "full" (1080p, the model at 12-16 ms in play), "balanced" (1536x864, ~12 ms: the
    /// only size Apple's model takes between 720p and 1080p), "fast" (720p, ~5 ms), or "auto" (Full normally,
    /// Balanced while the Mac is busy). Smaller sizes are GPU-scaled copies; the picture is drawn at full size.
    var neuralSize = "auto" {
        didSet {
            guard neuralSize != oldValue else { return }
            Self.defaults.set(neuralSize, forKey: Keys.neuralSize)
            autoSizeWatch.reset()
            autoStepActive = false
            // A different size is a different model session: load the new one (tens of ms when cached).
            interpolator?.stop()
            interpolator = nil
            applyFrameGen()
        }
    }
    /// True when `neuralSize == "auto"` has temporarily stepped down to Balanced because the Mac is busy.
    private(set) var autoStepActive = false
    @ObservationIgnored private var autoSizeWatch = AutoSizeWatch()
    /// The size Neural is actually running at right now ("full", "balanced" or "fast").
    var activeNeuralSize: String {
        switch neuralSize {
        case "fast": return "fast"
        case "balanced": return "balanced"
        case "auto" where autoStepActive: return "balanced"
        default: return "full"
        }
    }
    /// A stored guard level, read in today's names: Gentle became Low and Strong became High (2026-12-09).
    static func guardLevel(_ stored: String?) -> String {
        switch stored {
        case "off": return "off"
        case "medium": return "medium"
        case "high", "strong": return "high"
        default: return "low"
        }
    }
    /// Apple's model takes only these three: everything tried in between (1344x756 to 1472x828, 1664x936,
    /// 1792x1008) fails every call. Probe with Tween running, 2026-12-09: 15 / 12 / 5.5 ms.
    static func neuralDimensions(_ size: String) -> (width: Int, height: Int) {
        switch size {
        case "fast": return (1280, 720)
        case "balanced": return (1536, 864)
        default: return (1920, 1080)
        }
    }
    /// Motion guard strength: "off", "low" (default: only really fast spins), "medium" or "high" (fast turns too).
    /// Skips the generated frame when the camera moves too fast for it, where thin details like hair glitch.
    /// Adds no delay at any strength, but every skip is a 30 fps moment, so higher is choppier.
    var motionGuardLevel = "low" {
        didSet { Self.defaults.set(motionGuardLevel, forKey: Keys.motionGuard); applyMotionGuard() }
    }
    /// Still guard strength: "off" (default), "low", "medium" or "high". What stayed put between the two real
    /// frames (the phone, the map, notifications, the crosshair) is copied from the real frame into the new
    /// one, so it can't shake. Runs inside the wait before each new frame: no added delay.
    var stillGuardLevel = "off" {
        didSet {
            guard stillGuardLevel != oldValue else { return }
            Self.defaults.set(stillGuardLevel, forKey: Keys.stillGuard)
            renderer?.setStillGuard(StillGuard.params(level: stillGuardLevel))
        }
    }

    /// Real-time pacing (render thread on a time-constraint policy). Read from defaults and watched, so it can be
    /// flipped while Tween runs: `defaults write io.github.sjdsjadjajdjsa.tween realtimePacing -bool NO`.
    var realtimePacing = true {
        didSet {
            renderer?.realtimePacing = realtimePacing
            if Self.defaults.object(forKey: Keys.realtimePacing) as? Bool != realtimePacing {
                Self.defaults.set(realtimePacing, forKey: Keys.realtimePacing)
            }
        }
    }
    @ObservationIgnored private var realtimeWatch: NSKeyValueObservation?

    /// Adaptive pacing: smooths capture gap jitter and shifts generated + real frames earlier when the model has
    /// headroom, keeping 16.7 ms spacing while cutting delay. Watched so it can be flipped live for A/B tests.
    var adaptivePacing = true {
        didSet {
            renderer?.adaptivePacing = adaptivePacing
            if Self.defaults.object(forKey: Keys.adaptivePacing) as? Bool != adaptivePacing {
                Self.defaults.set(adaptivePacing, forKey: Keys.adaptivePacing)
            }
        }
    }
    @ObservationIgnored private var adaptiveWatch: NSKeyValueObservation?
    /// A trailer take asked for from outside (`TrailerTake`); `takeSerial` moves on each request, so the same
    /// take can be asked for twice in a row.
    var takeRequest = ""
    var takeSerial = 0
    @ObservationIgnored private var takeWatch: NSKeyValueObservation?
    /// A line in live.log (trailer takes mark their start and end there).
    func logEvent(_ text: String) {
        appendLine(Date().formatted(date: .omitted, time: .standard) + " " + text + "\n")
    }

    /// Smooth frame drops: when the game drops a frame, make the frames that fit instead of a hole.
    var fillDrops = true {
        didSet { Self.defaults.set(fillDrops, forKey: Keys.fillDrops); renderer?.fillDrops = fillDrops }
    }

    /// "" when frame gen is running or off; otherwise what it's doing ("Warming up…") or why it can't run.
    var frameGenStatus = ""
    /// True for a couple of seconds after the model finishes warming up, so a Method or Size change visibly
    /// lands ("Ready") instead of the note just going quiet.
    var frameGenJustReady = false
    @ObservationIgnored private var readyFlash: Task<Void, Never>?
    private func flashReady() {
        readyFlash?.cancel()
        frameGenJustReady = true
        readyFlash = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.frameGenJustReady = false
        }
    }
    var generatedFPS: Double = 0

    /// A recording (Record or Record Compare) is running since this moment.
    var recordingSince: Date?
    /// Which kind is running, while `recordingSince` is set.
    var recordingKind: CompareRecorder.Kind?
    private var recorder: CompareRecorder?

    /// Record works whenever there's a picture: with frame gen on it saves the smooth picture you see.
    var canRecordClip: Bool { state == .live && !isComparing && !isReadingText }

    /// Frame gen is running, so there's something to compare against.
    var canRecordCompare: Bool { frameGenMethod == "neural" && frameGenStatus.isEmpty && state == .live && !isMini }

    /// Mini window: small, always on top, in a corner. Frame generation pauses while mini (the model is
    /// kept loaded, so going back is instant) and the picture is the card's own frames at a small size.
    private(set) var isMini = false
    private let mini = MiniWindow()
    /// The window the picture lives in, reported by the view.
    @ObservationIgnored weak var window: NSWindow? {
        didSet {
            guard let window, window !== oldValue else { return }
            // After SwiftUI has put back the remembered frame, not before it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window === window else { return }
                // Every launch opens as a normal window (CJ, 2026-12-10): never fullscreen, never mini, even after
                // quitting or crashing in either. macOS state restoration is off for the window (TweenApp), and
                // anything that still came back is undone here.
                Self.defaults.removeObject(forKey: Keys.reopenMini)   // the old "reopen mini" note
                if window.styleMask.contains(.fullScreen) {
                    // Leaving fullscreen puts back the frame from before it, which is a normal window.
                    window.toggleFullScreen(nil)
                    return
                }
                if let visible = (window.screen ?? NSScreen.main)?.visibleFrame,
                   let normal = MiniWindow.launchFrame(window.frame, in: visible) {
                    window.setFrame(normal, display: true)
                }
                MiniWindow.prepareFullWindow(window)
            }
        }
    }
    /// Interactive Compare: the picture is frozen on the last generated frame, with the real frame before it
    /// left of a divider you drag. Nothing runs for it during play beyond keeping two buffer references.
    private(set) var isComparing = false
    private var comparePending = false
    private var compareRequest = 0
    /// 0 = all generated, 1 = all real.
    var compareDivider = 0.5 { didSet { renderer?.setCompareDivider(Float(compareDivider)) } }
    var canCompare: Bool {
        frameGenMethod == "neural" && frameGenStatus.isEmpty && state == .live && !isMini && recordingSince == nil
    }

    /// Live Text: the picture frozen on the newest frame, with its text selectable by macOS's own Live Text.
    /// `textStill` is that frame as an image, ready once it has been made (a few ms after the freeze).
    private(set) var isReadingText = false
    private(set) var textStill: CGImage?

    /// Loopback delay test: "" before a run, "Testing…" during, then the result or why there is none.
    var loopbackText = ""

    /// The clip just saved, offered for sharing for a few seconds (Settings → Features → Share after recording).
    private(set) var shareableClip: URL?

    /// Frame generation is chosen and not paused by the mini window.
    private var frameGenActive: Bool { frameGenMethod != "off" && !isMini }
    private var interpolator: NeuralInterpolator?

    private static let defaults = UserDefaults.standard
    private enum Keys {
        static let instant = "instant", volume = "volume", muted = "muted"
        static let lipSync = "lipSync", nightMode = "nightMode", nightStrength = "nightStrength"
        static let soundLook = "soundLook", dialogueBoost = "dialogueBoost"
        static let lipSyncOffset = "lipSyncOffsetMs", debandStrength = "debandStrength"
        static let sharpen = "sharpen"
        static let saturation = "saturation", vibrance = "vibrance"
        static let contrast = "contrast", temperature = "temperature", deband = "deband", pop = "colourPop"
        static let look = "lookPreset"
        static let frameGenMethod = "frameGenMethod", frameGenTarget = "frameGenTarget"
        static let motionGuard = "motionGuardLevel"
        static let stillGuard = "stillGuardLevel"
        static let reopenMini = "reopenMini"
        static let fillDrops = "fillDrops", realtimePacing = "realtimePacing", adaptivePacing = "adaptivePacing", neuralSize = "neuralSize"
    }

    /// A short note that fades out, e.g. after saving a screenshot.
    var toast: String?
    /// Result of the last quality measurement, shown in the diagnostics card.
    var qualityText = ""
    /// The Settings card, shown over the picture like the other panels.
    var settingsShown = false
    /// The four-step tutorial card: after the first launch's intro, or from Settings / the Play menu.
    var tutorialShown = false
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
    @ObservationIgnored private lazy var ciContext = CIContext()
    private var logTick = 0
    private let logURL: URL = {
        let dir = DiagnosticsFolder.url
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("live.log")
    }()

    var rendererForView: Renderer? { renderer }

    /// How frame generation is set up, for the log line.
    private var frameGenLabel: String {
        if isMini { return "off" }   // paused: the picture is the card's own frames
        switch frameGenMethod {
        case "neural": return "neural-\(frameGenTarget)" + (activeNeuralSize == "full" ? "" : "-" + activeNeuralSize)
        case "lookahead": return "lookahead"
        default: return "off"
        }
    }

    /// Diagnostics for the panel: the delay history and where each generated frame's time went.
    func delayHistory() -> [FrameStats.Sample] { renderer?.stats.history() ?? [] }
    var genAverages: GenLog.Averages { renderer?.genLog.averages ?? .init() }

    init() {
        renderer = Renderer.make()
        TweenControl.model = self   // Shortcuts act on this model
        if renderer == nil {
            state = .failed
            message = "This Mac's graphics couldn't be set up."
        }
        let d = Self.defaults
        // In an @Observable class, didSet DOES run for these assignments (everything is initialised by now).
        // Loading saturation used to trip markCustom() and save "custom" over the chosen Look on every launch,
        // so the whole look is loaded with that switched off.
        instant = d.bool(forKey: Keys.instant)
        applyingLook = true
        sharpen = d.double(forKey: Keys.sharpen)
        saturation = d.object(forKey: Keys.saturation) as? Double ?? 1
        vibrance = d.object(forKey: Keys.vibrance) as? Double ?? 0
        contrast = d.object(forKey: Keys.contrast) as? Double ?? 0
        temperature = d.object(forKey: Keys.temperature) as? Double ?? 0
        pop = d.object(forKey: Keys.pop) as? Double ?? 0
        deband = d.bool(forKey: Keys.deband)
        lookPreset = d.string(forKey: Keys.look) ?? "neutral"
        // Undo what old bugs saved: "custom" whose values are exactly a preset (today's or the old values)
        // is that preset.
        if lookPreset == "custom",
           let name = Self.looks.first(where: { $0.value.matches(currentLook) })?.key
                ?? Self.oldLooks.first(where: { $0.value.matches(currentLook) })?.key {
            lookPreset = name
            d.set(name, forKey: Keys.look)
        }
        applyingLook = false
        // A named Look always shows its current values, so a retune of the presets reaches saved settings.
        if lookPreset != "custom", let look = Self.looks[lookPreset], !look.matches(currentLook) { applyLook(lookPreset) }
        volume = d.object(forKey: Keys.volume) as? Double ?? 1.0
        muted = d.bool(forKey: Keys.muted)
        lipSync = d.object(forKey: Keys.lipSync) as? Bool ?? true
        nightMode = d.bool(forKey: Keys.nightMode)
        nightStrength = d.string(forKey: Keys.nightStrength).flatMap(NightStrength.init(rawValue:))?.rawValue ?? "medium"
        soundLook = ["clear", "bass", "footsteps"].contains(d.string(forKey: Keys.soundLook) ?? "") ? d.string(forKey: Keys.soundLook)! : "off"
        dialogueBoost = ["low", "medium", "high"].contains(d.string(forKey: Keys.dialogueBoost) ?? "") ? d.string(forKey: Keys.dialogueBoost)! : "off"
        debandStrength = d.string(forKey: Keys.debandStrength).flatMap(DebandStrength.init(rawValue:))?.rawValue ?? "medium"
        lipSyncOffsetMs = min(max(d.double(forKey: Keys.lipSyncOffset), -40), 40)
        // Before the method, so Neural loads at the remembered size the first time.
        let storedSize = d.string(forKey: Keys.neuralSize)
        neuralSize = ["fast", "balanced", "full"].contains(storedSize ?? "") ? storedSize! : "auto"
        frameGenMethod = d.string(forKey: Keys.frameGenMethod) ?? "neural"
        // Older builds stored "sixty" / "double"; carry those forward instead of resetting the choice.
        switch d.string(forKey: Keys.frameGenTarget) {
        case "sixty": frameGenTarget = "60"
        case "double": frameGenTarget = "120"
        case let stored?: frameGenTarget = stored
        case nil: frameGenTarget = "60"
        }
        motionGuardLevel = Self.guardLevel(d.string(forKey: Keys.motionGuard))
        stillGuardLevel = ["low", "medium", "high"].contains(d.string(forKey: Keys.stillGuard) ?? "") ? d.string(forKey: Keys.stillGuard)! : "off"
        fillDrops = d.object(forKey: Keys.fillDrops) as? Bool ?? true
        realtimePacing = d.object(forKey: Keys.realtimePacing) as? Bool ?? true
        realtimeWatch = d.observe(\.realtimePacing, options: [.new]) { [weak self] defaults, _ in
            let on = defaults.object(forKey: Keys.realtimePacing) as? Bool ?? true
            DispatchQueue.main.async { if self?.realtimePacing != on { self?.realtimePacing = on } }
        }
        adaptivePacing = d.object(forKey: Keys.adaptivePacing) as? Bool ?? true
        adaptiveWatch = d.observe(\.adaptivePacing, options: [.new]) { [weak self] defaults, _ in
            let on = defaults.object(forKey: Keys.adaptivePacing) as? Bool ?? true
            DispatchQueue.main.async { if self?.adaptivePacing != on { self?.adaptivePacing = on } }
        }
        d.removeObject(forKey: TrailerTake.key)   // never replay a request left over from a quit
        takeWatch = d.observe(\.trailerTake, options: [.new]) { [weak self] defaults, _ in
            guard let name = defaults.string(forKey: TrailerTake.key), TrailerTake(rawValue: name) != nil else { return }
            DispatchQueue.main.async {
                defaults.removeObject(forKey: TrailerTake.key)
                self?.takeRequest = name
                self?.takeSerial += 1
            }
        }
        applyMotionGuard()
        renderer?.setStillGuard(StillGuard.params(level: stillGuardLevel))
        // Pushed again explicitly: the didSets above ran before these were all loaded.
        renderer?.instant = instant
        renderer?.fillDrops = fillDrops
        renderer?.realtimePacing = realtimePacing
        renderer?.adaptivePacing = adaptivePacing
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
        applyFrameGen()
        // Quitting mid-recording (⌘Q, closing the window, the updater) still leaves a playable clip.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // Quit while mini: put the window back first, so the size macOS remembers is the full one.
                // (The next launch opens normally either way.)
                if let self, self.isMini, let window = self.window { self.isMini = false; self.mini.exit(window, animate: false) }
                guard let self, let recorder = self.recorder else { return }
                self.recorder = nil
                self.renderer?.setRecorder(nil)
                self.capture.endAudioTap()
                recorder.finishBeforeQuit()
            }
        }
    }

    /// Limits per strength: how far the picture may slide between two real frames (1080p pixels), how
    /// different it may still be once lined up (a cut, or a slide too fast to track), and how much of it may
    /// move on its own. Tuned from Diagnostics/motion.txt; never change them without a real-play A/B vs Off.
    private func applyMotionGuard() {
        switch motionGuardLevel {
        // The localShare limits are provisional: they are tuned from a play session's own numbers
        // (motion.txt), because how much of the frame a character occupies depends on the game and the camera.
        // Set from a real RDR2/GTA session (2026-12-09, 2,400 gaps): the old Gentle (140 px / 15 / 8 %)
        // skipped 27 % of frames and turned normal play into a 60↔40 fps stutter. A skip IS a stutter, so
        // Low (was Gentle) only catches the extreme (target ~1-2 % of gaps), and High (was Strong) a few per cent
        // more. Medium sits halfway, without High's skip-the-next-gap too, which is what makes High feel choppy.
        case "high": renderer?.setMotionGuard(.init(pixels: 144, cutError: 20, localShare: 0.20, holdNext: true))
        case "medium": renderer?.setMotionGuard(.init(pixels: 168, cutError: 25, localShare: 0.25, holdNext: false))
        case "low": renderer?.setMotionGuard(.init(pixels: 192, cutError: 30, localShare: 0.30, holdNext: false))
        default: renderer?.setMotionGuard(nil)
        }
    }

    /// Starts, retargets or stops frame generation to match the settings.
    private func applyFrameGen() {
        guard let renderer else { return }
        renderer.cancelQualityMeasurement()   // scored against the old method's model: meaningless now
        endCompare()                           // the frozen frames came from the old setup
        // A split-screen comparison only means something while Neural is the method: stop the clip
        // rather than keep writing one with both halves identical.
        if frameGenMethod != "neural" || isMini, recordingKind?.isCompare == true { toggleCompareRecording() }
        let target = Renderer.FrameGenTarget(rawValue: Int(frameGenTarget) ?? 60) ?? .fps60
        // Mini: paused, not stopped. A loaded model stays loaded so the full window gets it back at once,
        // and a model that hasn't loaded yet waits for the full window.
        if isMini {
            renderer.setFrameGen(nil, target: target)
            applyLipSync()
            return
        }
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
        readyFlash?.cancel()
        frameGenJustReady = false
        frameGenStatus = "Warming up…"
        let dims = Self.neuralDimensions(activeNeuralSize)
        let starting = NeuralInterpolator(width: dims.width, height: dims.height)
        interpolator = starting
        let began = CACurrentMediaTime()
        starting.start { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.interpolator === starting, !self.isMini else { return }
                switch state {
                case .ready:
                    self.frameGenStatus = ""
                    self.flashReady()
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
            self.applyLipSync()
            let generating = s.generatedFPS >= 5 && !self.isMini
            // Judged only while a model is up: a reloading model starts a fresh judgement, not the old one's.
            let modelUp = self.interpolator?.isReady == true
            let busy = self.busyWatch.update(modelMs: renderer.modelMs, generating: generating && modelUp)
            if busy != self.macBusy { self.macBusy = busy }
            let tally = renderer.takeGenerationTally()
            let overloaded = self.overloadWatch.update(asked: tally.asked, late: tally.late)
            // The model can be on time and the picture still choppy (2026-12-10: Claude and media analysis busy,
            // windowed, gaps up to 44 ms while the pill said Smooth). The present gaps catch that, whatever the cause.
            let uneven = self.pacingWatch.update(p95Ms: s.cadenceP95Ms, guardedFPS: s.guardedFPS,
                                                 generating: generating && modelUp)
            let judging = self.state == .live && self.frameGenMethod == "neural" && !self.isMini && self.interpolator?.isReady == true
            // The console skipping frames makes the same uneven gaps as a busy Mac (signal steady at 60, game
            // 22-28 near trees on Series S), but nothing on the Mac helps: say so, and keep Auto out of it.
            let dipping = self.dipWatch.update(gaps: tally.gaps, drops: tally.drops, judging: generating && modelUp)
            let macUneven = uneven && !dipping
            let performance: Performance = !judging ? .none : overloaded ? .overloaded : busy ? .busy
                : dipping ? .dipping : macUneven ? .uneven : .smooth
            if performance != self.performance { self.performance = performance }
            // Only judged while a model is up and making frames: right after a Size change the old model's
            // numbers still read busy, and stepping then reloaded a model that was still loading.
            let wantFast = self.autoSizeWatch.update(auto: self.neuralSize == "auto" && self.frameGenMethod == "neural",
                                                     macBusy: (busy || macUneven) && modelUp, generating: generating && modelUp)
            if wantFast != self.autoStepActive {
                self.autoStepActive = wantFast
                self.interpolator?.stop()
                self.interpolator = nil
                self.applyFrameGen()
            }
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
        let line = String(format: "%@ signal=%.0f game=%.0f shown=%.0f gen=%.0f guard=%.0f delay=%.1f stamp=%.1f instant=%@ framegen=%@ mguard=%@ still=%@ drops=%@ rt=%@ ap=%@ busy=%@ perf=%@ fullscreen=%@ mini=%@ cmp=%@ rec=%@ win=%@ audio=%@ out=%@ note=%@ model=%.1f scale=%.1f loc=%.1f eng=%.1f wake=%.1f cad=%.1f/%.1f drawable=%.0fx%.0f%@\n",
                          Date().formatted(date: .omitted, time: .standard),
                          s.signalFPS, s.gameFPS, s.shownFPS, s.generatedFPS, s.guardedFPS, s.latencyMs, s.stampMs,
                          instant ? "on" : "off", frameGenLabel, motionGuardLevel,
                          stillGuardLevel == "off" ? "off" : String(format: "%@:%.0f%%/%.2fms", stillGuardLevel, (renderer?.stillShare ?? 0) * 100, renderer?.stillMs ?? 0),
                          fillDrops ? "on" : "off", realtimePacing ? "on" : "off", adaptivePacing ? "on" : "off", macBusy ? "yes" : "no", performance.rawValue,
                          fullscreen ? "yes" : "no", isMini ? "yes" : "no", isComparing ? "on" : "off", renderer?.isRecording == true ? "on" : "off",
                          renderer?.isOnScreen == true ? "on" : "off", capture.audioStatus, outputDevice.isEmpty ? "-" : outputDevice,
                          renderer?.lastNote ?? "-", renderer?.modelMs ?? 0, renderer?.scaleMs ?? 0, (renderer?.lastLocalShare ?? 0) * 100, renderer?.engineMs ?? 0, renderer?.wakeMs ?? 0, s.cadenceMs, s.cadenceP95Ms,
                          size.width, size.height, gen.isEmpty ? "" : " " + gen)
        appendLine(line)
    }

    /// A 2-second line is ~400 bytes, so a long session would grow `live.log` without limit (it reached 3.8 MB
    /// in one evening). Past 4 MB the oldest lines are dropped and the tail kept. All disk I/O runs on `logQueue`.
    @ObservationIgnored private var logBytes = 0
    @ObservationIgnored private let logQueue = DispatchQueue(label: "tween.livelog", qos: .utility)

    private func trimLogIfNeeded(at url: URL) {
        if logBytes == 0,
           let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? Int {
            logBytes = size
        }
        guard logBytes > 4_000_000,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let kept = text.split(separator: "\n", omittingEmptySubsequences: false).suffix(3000).joined(separator: "\n")
        try? kept.write(to: url, atomically: true, encoding: .utf8)
        logBytes = kept.utf8.count
    }

    private func appendLine(_ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        let url = logURL
        logQueue.async { [weak self] in
            guard let self else { return }
            self.trimLogIfNeeded(at: url)
            self.logBytes += data.count
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }

    /// Starts or stops Record Compare (split-screen video in Movies/Tween).
    func toggleCompareRecording() {
        toggleRecording(Features.isOn(Features.verticalCompare) ? .vertical : .compare)
    }

    /// Starts or stops Record (the picture as shown, full size, in Movies/Tween).
    func toggleClipRecording() { toggleRecording(.clip) }

    private func toggleRecording(_ kind: CompareRecorder.Kind) {
        if let recorder {
            // Either button (or the hotkey) stops whatever is running.
            self.recorder = nil
            recordingSince = nil
            recordingKind = nil
            renderer?.setRecorder(nil)
            capture.endAudioTap()
            showToast("Saving…")
            recorder.finish { [weak self] url in
                guard let self else { return }
                self.showToast(url == nil ? "Nothing was recorded" : "Saved to Movies → Tween")
                if let url, Features.isOn(Features.shareAfter) { self.offerShare(url) }
            }
            return
        }
        if kind.isCompare, !canRecordCompare {
            showToast("Turn on Neural in the left panel first")
            return
        }
        guard canRecordClip else {
            showToast(isComparing ? "Go back to live first" : "No picture to record yet")
            return
        }
        guard let renderer else { showToast("Couldn't start recording"); return }
        let fallbackLUT = renderer.lut.texture   // never read: a neutral look skips the table
        guard let recorder = CompareRecorder(device: renderer.device, withAudio: hasAudio, kind: kind,
                                             look: { [weak renderer] in
            renderer?.shownLook ?? (Renderer.ColourUniforms(saturation: 1, vibrance: 0, contrast: 0, temperature: 0, dither: 0), 0, fallbackLUT)
        }) else {
            showToast("Couldn't start recording")
            return
        }
        self.recorder = recorder
        recordingKind = kind
        recordingSince = Date()
        renderer.setRecorder(recorder)
        // The card's sound goes into the same file; the tap is removed when recording stops.
        capture.beginAudioTap { [weak recorder] buffer in recorder?.appendAudio(buffer) }
    }

    func reconnect() {
        endCompare()
        endLiveText()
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
                // Reconnect cancelled this loop while the card was opening: its own start owns the state now.
                if Task.isCancelled { return }
                self.apply(result)
                if self.state == .live { break }
                let pause = attempt == 1 ? 1 : (attempt == 2 ? 2 : 5)
                attempt += 1
                try? await Task.sleep(for: .seconds(pause))
            }
            // Only clear our own slot: a Reconnect may already have put a newer recovery there.
            if let self, !Task.isCancelled { self.recovery = nil }
        }
    }

    private func applyVolume() {
        capture.setVolume(muted ? 0 : Float(volume))
    }

    /// Only frame generation delays the picture enough to matter; with it off (~4 ms) the hold is zero anyway,
    /// unless the fine-tune asks for more.
    private func applyLipSync() {
        let on = lipSync && (frameGenActive || lipSyncOffsetMs != 0) && latencyMs > 0
        capture.setPictureDelay(on ? latencyMs : nil)
        let hold = capture.lipSyncHoldMs.rounded()
        if hold != lipSyncHoldMs { lipSyncHoldMs = hold }   // redraw the panel only when the number changes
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

    /// Menu commands: next method, next guard level. Both show a toast, because a shortcut with no
    /// feedback is a shortcut you press twice.
    /// Mini window on or off (Play menu, the bottom bar, the mini window's own button).
    func toggleMini() {
        guard let window, !mini.isBusy else { return }
        guard isMini || Features.isOn(Features.mini) else { return }
        endCompare()
        endLiveText()
        if isMini {
            isMini = false
            mini.exit(window)
        } else {
            settingsShown = false
            isMini = true
            // One turn of the run loop first, so SwiftUI has dropped the full window's minimum size
            // before the window shrinks below it.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isMini, let window = self.window else { return }
                self.mini.enter(window)
            }
        }
        applyFrameGen()
    }

    /// Compare on or off (Play menu, the bottom bar, Esc or the Live button while frozen).
    func toggleCompare() {
        guard let renderer else { return }
        if isComparing || comparePending { endCompare(); return }
        guard Features.isOn(Features.compare) else { return }
        endLiveText()
        guard frameGenMethod == "neural", frameGenStatus.isEmpty, state == .live, !isMini else {
            showToast("Compare needs Neural running")
            return
        }
        guard recordingSince == nil else { showToast("Stop recording first"); return }
        compareDivider = 0.5
        comparePending = true
        compareRequest += 1
        let request = compareRequest
        renderer.beginCompare(divider: 0.5) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, self.compareRequest == request, self.comparePending else { return }
                self.comparePending = false
                if ok { self.isComparing = true } else { self.showToast("No generated frame yet: play for a moment first") }
            }
        }
    }

    /// Live Text on or off (Play menu, the bottom bar, Esc or Live while frozen).
    func toggleLiveText() {
        if isReadingText { endLiveText(); return }
        guard Features.isOn(Features.liveText) else { return }
        guard let renderer, state == .live, !isMini, let buffer = renderer.latestFrame() else {
            showToast("No picture yet")
            return
        }
        guard recordingSince == nil else { showToast("Stop recording first"); return }
        endCompare()
        isReadingText = true
        renderer.beginCompare(divider: 1, still: buffer) { _ in }
        let context = ciContext
        let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let image = context.createCGImage(CIImage(cvPixelBuffer: buffer), from: rect)
            DispatchQueue.main.async {
                guard let self, self.isReadingText else { return }
                self.textStill = image
            }
        }
    }

    /// Flashes the window black and white for ~6 s and times the flashes coming back through the card.
    func runLoopbackTest() {
        guard Features.isOn(Features.loopback), let renderer, loopbackText != "Testing…" else { return }
        guard state == .live, !isMini, recordingSince == nil else {
            loopbackText = "Needs a live picture, full size, and no recording."
            return
        }
        endCompare()
        endLiveText()
        loopbackText = "Testing…"
        renderer.runLoopback { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                if let result {
                    self.loopbackText = String(format: "Loop: %.0f ms (%d flashes), Mac out → card → Tween. The card's own delay is inside this.",
                                               result.medianMs, result.samples)
                    self.appendLine(String(format: "%@ loopback: %.1f ms median over %d flashes\n",
                                           Date().formatted(date: .omitted, time: .standard), result.medianMs, result.samples))
                } else {
                    self.loopbackText = "Tween didn't see its own flashes. Plug the Mac's HDMI out into the capture card (mirror the display) and try again."
                }
            }
        }
    }

    private func endLiveText() {
        guard isReadingText else { return }
        isReadingText = false
        textStill = nil
        renderer?.endCompare()
    }

    private func endCompare() {
        guard isComparing || comparePending else { return }
        compareRequest += 1
        comparePending = false
        isComparing = false
        renderer?.endCompare()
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
        case "off": motionGuardLevel = "low"
        case "low": motionGuardLevel = "medium"
        case "medium": motionGuardLevel = "high"
        default: motionGuardLevel = "off"
        }
        showToast("Motion guard: \(motionGuardLevel.capitalized)")
    }

    /// Puts a Share button under the toast for 10 seconds. A still button, no animation over the picture.
    private func offerShare(_ url: URL) {
        shareableClip = url
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(10))
            if self.shareableClip == url { self.shareableClip = nil }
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

extension UserDefaults {
    /// For KVO: the key path matches the defaults key, so a change from `defaults write` is seen live.
    @objc dynamic var realtimePacing: Bool { bool(forKey: "realtimePacing") }
    @objc dynamic var adaptivePacing: Bool { bool(forKey: "adaptivePacing") }
}

/// Steps Neural down from Full (1080p) to Balanced (1536x864) when `MacBusyWatch` says the Mac is busy,
/// and holds Fast for a cooldown (60 s, backing off to 120/180 s if Full is still busy) so it never ping-pongs.
/// Fed four times a second.
struct AutoSizeWatch {
    static let baseCooldownTicks = 240   // 60 s at 4 Hz
    static let quickBusyTicks = 60       // 15 s: busy again this quickly doubles the cooldown
    private(set) var usingFast = false
    private var cooldownTicks = 0
    private var fullSinceTicks = 0
    private var backoff = 1

    mutating func reset() {
        usingFast = false
        cooldownTicks = 0
        fullSinceTicks = 0
        backoff = 1
    }

    mutating func update(auto: Bool, macBusy: Bool, generating: Bool) -> Bool {
        guard auto else { reset(); return false }
        guard generating else { return usingFast }
        if !usingFast {
            fullSinceTicks += 1
            if fullSinceTicks >= Self.baseCooldownTicks { backoff = 1 }
            if macBusy {
                usingFast = true
                if fullSinceTicks < Self.quickBusyTicks { backoff = min(3, backoff + 1) }
                cooldownTicks = Self.baseCooldownTicks * backoff
                fullSinceTicks = 0
            }
        } else {
            cooldownTicks -= 1
            if cooldownTicks <= 0 {
                usingFast = false
                fullSinceTicks = 0
            }
        }
        return usingFast
    }
}

/// Decides when smooth frames are actually being missed: over the last 3 s, at least 10 % of the gaps that asked
/// for a frame came out short because the model ran out of time (and at least 20 gaps, so a menu or a pause
/// can't decide it). Clears under 4 %, so it never flickers. Guard skips and the game's own drops don't count.
/// Fed four times a second.
struct OverloadWatch {
    static let window = 12, minimumAsked = 20
    static let setShare = 0.10, clearShare = 0.04
    private(set) var overloaded = false
    private var recent: [(asked: Int, late: Int)] = []

    mutating func update(asked: Int, late: Int) -> Bool {
        recent.append((asked, late))
        if recent.count > Self.window { recent.removeFirst() }
        let a = recent.reduce(0) { $0 + $1.asked }, l = recent.reduce(0) { $0 + $1.late }
        guard a >= Self.minimumAsked else { overloaded = false; return false }
        let share = Double(l) / Double(a)
        if overloaded { if share < Self.clearShare { overloaded = false } }
        else if share >= Self.setShare { overloaded = true }
        return overloaded
    }
}

/// Spots a frame the game itself skipped: a gap between new game frames well over the game's usual one (the
/// median of the last 15). A 30 FPS game's gaps are ~33 ms, a skipped frame makes ~50 (two make ~67). Pauses
/// and menus (gaps of 0.2 s or more) aren't counted at all. Returns nil for gaps it doesn't judge.
struct DropCounter {
    static let history = 15, dropFactor = 1.35, longestGap = 0.2
    private var recent: [Double] = []

    mutating func record(gap: Double) -> Bool? {
        guard gap.isFinite, gap > 0.004, gap < Self.longestGap else { return nil }
        let usual = recent.count >= 5 ? recent.sorted()[recent.count / 2] : nil
        recent.append(gap)
        if recent.count > Self.history { recent.removeFirst() }
        guard let usual else { return nil }
        return gap > usual * Self.dropFactor
    }
}

/// Decides when the console itself is dipping: over the last 3 s, at least 6 % of the gaps between new game
/// frames were a skipped frame (~2 a second at 30 FPS; the tree areas of 2026-12-10 ran ~20 %, steady play ~0)
/// and at least 20 gaps were seen. Clears under 3 %. Fed four times a second.
struct GameDipWatch {
    static let window = 12, minimumGaps = 20
    static let setShare = 0.06, clearShare = 0.03
    private(set) var dipping = false
    private var recent: [(gaps: Int, drops: Int)] = []

    mutating func update(gaps: Int, drops: Int, judging: Bool) -> Bool {
        guard judging else { recent.removeAll(); dipping = false; return false }
        recent.append((gaps, drops))
        if recent.count > Self.window { recent.removeFirst() }
        let g = recent.reduce(0) { $0 + $1.gaps }, d = recent.reduce(0) { $0 + $1.drops }
        guard g >= Self.minimumGaps else { dipping = false; return false }
        let share = Double(d) / Double(g)
        if dipping { if share < Self.clearShare { dipping = false } }
        else if share >= Self.setShare { dipping = true }
        return dipping
    }
}

/// Decides when frames reach the screen unevenly: the slowest 5 % of gaps between presents (over the last ~100)
/// at 26 ms or more, where a steady 60 is 16.7 and normal play reads 19-25, for 4 s in a row; clear again under
/// 25 ms for 6 s (normal play sits around 23.5 for minutes, so it must count as even).
/// Set against CJ's log of 2026-12-10: in ~5.7 h of play it trips only on the choppy stretch (p95 ~39 ms).
/// Not judged while the motion guard is skipping frames, whose longer gaps are on purpose.
/// Reads numbers the stats already keep, four times a second: nothing on the picture's path.
struct PacingWatch {
    static let unevenMs = 26.0, evenMs = 25.0
    static let ticksToSet = 16, ticksToClear = 24
    private(set) var uneven = false
    private var run = 0

    mutating func update(p95Ms: Double, guardedFPS: Double, generating: Bool) -> Bool {
        guard generating, p95Ms.isFinite, p95Ms > 0 else { uneven = false; run = 0; return uneven }
        if guardedFPS >= 1 { run = 0; return uneven }   // guard skips: hold the verdict, don't judge
        if uneven {
            run = p95Ms < Self.evenMs ? run + 1 : 0
            if run >= Self.ticksToClear { uneven = false; run = 0 }
        } else {
            run = p95Ms >= Self.unevenMs ? run + 1 : 0
            if run >= Self.ticksToSet { uneven = true; run = 0 }
        }
        return uneven
    }
}

/// Decides when Neural's model is slow enough that the Mac is busy: 16 ms or more (normal play is ~9-13, a busy
/// Mac 17-19, the slot 16.7) for 3 s in a row, and clear again under 14 ms for 5 s, so it never flickers.
/// Fed four times a second.
struct MacBusyWatch {
    static let busyMs = 16.0, calmMs = 14.0
    static let ticksToSet = 12, ticksToClear = 20
    private(set) var busy = false
    private var run = 0

    mutating func update(modelMs: Double, generating: Bool) -> Bool {
        guard generating, modelMs.isFinite, modelMs > 0 else { busy = false; run = 0; return busy }
        if busy {
            run = modelMs < Self.calmMs ? run + 1 : 0
            if run >= Self.ticksToClear { busy = false; run = 0 }
        } else {
            run = modelMs >= Self.busyMs ? run + 1 : 0
            if run >= Self.ticksToSet { busy = true; run = 0 }
        }
        return busy
    }
}

// MARK: - Frame Gen reset

extension TweenModel {
    /// The recommended Frame Gen setup, the same as a fresh install (`SettingKey.registerDefaults`).
    static let frameGenDefaults = (method: "neural", target: "60", size: "auto", motion: "low", still: "off",
                                   fillDrops: true, sharpen: 0.0, instant: true)

    /// Whether Frame Gen is already at the recommended setup (Reset is greyed out then).
    var frameGenIsDefault: Bool {
        let d = Self.frameGenDefaults
        return frameGenMethod == d.method && frameGenTarget == d.target && neuralSize == d.size
            && motionGuardLevel == d.motion && stillGuardLevel == d.still && fillDrops == d.fillDrops
            && sharpen < 0.005 && instant == d.instant
    }

    /// Frame Gen's Reset. Only what differs is set, so an unchanged method or size doesn't reload the model.
    func resetFrameGen() {
        let d = Self.frameGenDefaults
        if neuralSize != d.size { neuralSize = d.size }
        if frameGenTarget != d.target { frameGenTarget = d.target }
        if motionGuardLevel != d.motion { motionGuardLevel = d.motion }
        if stillGuardLevel != d.still { stillGuardLevel = d.still }
        if fillDrops != d.fillDrops { fillDrops = d.fillDrops }
        if sharpen != d.sharpen { sharpen = d.sharpen }
        if instant != d.instant { instant = d.instant }
        if frameGenMethod != d.method { frameGenMethod = d.method }
    }
}
