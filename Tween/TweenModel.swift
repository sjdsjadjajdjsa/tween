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
    var volume: Double = 1.0 {
        didSet { applyVolume(); Self.defaults.set(volume, forKey: Keys.volume) }
    }
    var muted = false {
        didSet { applyVolume(); Self.defaults.set(muted, forKey: Keys.muted) }
    }

    private static let defaults = UserDefaults.standard
    private enum Keys {
        static let instant = "instant", volume = "volume", muted = "muted"
    }

    /// A short note that fades out, e.g. after saving a screenshot.
    var toast: String?

    private let renderer: Renderer?
    private let capture = CaptureEngine()
    private var timer: Timer?
    private let ciContext = CIContext()
    private var logTick = 0
    private let logURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Projects/Tween/Diagnostics")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("live.log")
    }()

    var rendererForView: Renderer? { renderer }

    init() {
        renderer = Renderer.make()
        if renderer == nil {
            state = .failed
            message = "This Mac's graphics couldn't be set up."
        }
        let d = Self.defaults
        instant = d.bool(forKey: Keys.instant)
        volume = d.object(forKey: Keys.volume) as? Double ?? 1.0
        muted = d.bool(forKey: Keys.muted)
        renderer?.instant = instant  // didSet doesn't run inside init
        renderer?.onFirstPresent = { [weak self] in
            DispatchQueue.main.async {
                guard let self, !self.firstFrameShown else { return }
                self.firstFrameShown = true
                let ms = (CACurrentMediaTime() - self.launchTime) * 1000
                self.appendLine(String(format: "%@ startup: first frame on screen %.0f ms after launch\n",
                                       Date().formatted(date: .omitted, time: .standard), ms))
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
            self.logTick += 1
            if self.logTick % 8 == 0 { self.appendLog(s) }
        }
    }

    /// One line every 2 seconds in ~/Projects/Tween/Diagnostics/live.log, so a run can be read back afterwards.
    private func appendLog(_ s: FrameStats.Snapshot) {
        let fullscreen = NSApp.keyWindow?.styleMask.contains(.fullScreen) ?? false
        let line = String(format: "%@ signal=%.0f game=%.0f shown=%.0f delay=%.1f stamp=%.1f instant=%@ fullscreen=%@\n",
                          Date().formatted(date: .omitted, time: .standard),
                          s.signalFPS, s.gameFPS, s.shownFPS, s.latencyMs, s.stampMs,
                          instant ? "on" : "off", fullscreen ? "yes" : "no")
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
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: ".")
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
