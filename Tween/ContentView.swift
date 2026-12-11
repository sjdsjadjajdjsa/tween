import SwiftUI
import AppKit

/// The picture fills the window. Panels hide until the pointer comes near an edge:
/// top = live stats, left = frame generation, right = sound and picture, bottom = quick controls.
struct ContentView: View {
    @Bindable var model: TweenModel
    @State private var openEdge: Edge?
    /// The real size of each edge's panel (stats pill, control bar, the side columns), measured whenever it is
    /// up. The pointer opens a panel only at the part of the edge where that panel appears, and keeps it open
    /// anywhere over it (2026-12-10, CJ: anywhere along an edge opened it; and a fixed 340 pt keep-open area
    /// missed the Sound panel once Sound and Picture went side by side). Until first measured: rough sizes.
    @State private var panelSizes: [Edge: CGSize] = [:]
    /// Leaving a panel closes it after a moment, so brushing past its edge doesn't make it flicker.
    @State private var closeTask: Task<Void, Never>?
    @State private var idleTask: Task<Void, Never>?
    @State private var introDone = !UserDefaults.standard.bool(forKey: SettingKey.introEnabled)
    @State private var githubShown = false
    @State private var githubHovered = false
    @State private var introSound: IntroSound?
    @State private var diagnosticsShown = false
    @State private var miniHover = false
    @State private var moreShown = false
    /// A trailer take is playing (`TrailerTake`): the pointer leaves the panels alone, the tutorial plays itself.
    @State private var takeRunning = false
    @State private var tutorialAutoplay: Double?
    /// The panel a take wants open: anything else that closes or swaps it during the take is undone at once.
    @State private var takeEdge: Edge?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                if let renderer = model.rendererForView {
                    MetalVideoView(renderer: renderer)
                }

                if introDone && model.state != .live {
                    StatusCard(model: model)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }

                if !introDone {
                    IntroView(ready: model.firstFrameShown || model.state == .failed) { phase in
                        switch phase {
                        case .formed:
                            introSound?.play(.form)
                        case .opening:
                            introSound?.play(.open)
                        case .finished:
                            introSound?.finish()
                            introSound = nil
                            withAnimation(.easeOut(duration: 0.3)) { introDone = true }
                        }
                    }
                }

                if model.isComparing {
                    CompareOverlay(model: model)
                        .transition(.opacity)
                }

                if model.isReadingText {
                    LiveTextOverlay(model: model)
                        .transition(.opacity)
                }

                if model.isMini {
                    miniOverlay
                }

                VStack {
                    if let since = model.recordingSince, openEdge != .top {
                        RecordingBadge(since: since, title: model.recordingKind?.isCompare == true ? "Recording compare" : "Recording")
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if introDone && !model.isMini && (openEdge == .top || model.state != .live) {
                        StatsPill(model: model) { diagnosticsShown = true }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSizes[.top] = $0 }
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                }
                .padding(.top, model.isMini ? 8 : 14)

                // The full window's panels; the mini window has its own small bar instead.
                if !model.isMini {
                    HStack {
                        if openEdge == .leading {
                            EdgeColumn { FrameGenPanel(model: model) }
                                .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSizes[.leading] = $0 }
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        Spacer()
                    }
                    .padding(.leading, 14)

                    HStack {
                        Spacer()
                        if openEdge == .trailing {
                            // Side by side only on a window too short for both with everything switched on
                            // (~960 pt since Sound look, Dialogue and Colour pop, 2026-12-10), decided by the window
                            // and not by what's open, so turning on Night mode never makes the layout jump.
                            EdgeColumn(sideBySide: geo.size.height < 980) {
                                SoundPanel(model: model)
                                PicturePanel(model: model)
                            }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSizes[.trailing] = $0 }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .padding(.trailing, 14)

                    if diagnosticsShown {
                        diagnosticsCard
                    }
                }

                if model.settingsShown {
                    settingsCard
                }

                if model.tutorialShown {
                    tutorialCard
                }

                // Top right, like a macOS notification banner, clear of the stats pill in the middle.
                VStack {
                    HStack {
                        Spacer()
                        if githubShown && !model.isMini {
                            GitHubNotice(onOpen: {
                                NSWorkspace.shared.open(GitHubNudge.url)
                                GitHubNudge.markDone()
                                githubShown = false
                            }, onHide: {
                                GitHubNudge.markDone()
                                githubShown = false
                            })
                            .onHover { githubHovered = $0 }
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    Spacer()
                }
                .padding(.top, 14)
                .padding(.trailing, 14)
                .zIndex(4)

                VStack(spacing: 10) {
                    Spacer()
                    if let clip = model.shareableClip {
                        // Plain, not glass: it is up for 10 s over the moving picture (see overPicture()).
                        ShareLink(item: clip) {
                            Label("Share clip", systemImage: "square.and.arrow.up")
                                .font(.system(.callout, design: .rounded).weight(.semibold))
                                .padding(.horizontal, 16).padding(.vertical, 9)
                                .overPicture()
                        }
                        .buttonStyle(.plain)
                        .help("AirDrop, Messages, Mail… for the clip you just saved.")
                        .transition(.opacity)
                    }
                    if let toast = model.toast {
                        Text(toast)
                            .font(.system(.callout, design: .rounded))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .overPicture()
                            .transition(.opacity)
                    }
                    // Not while frozen: Compare and Live Text have their own Live button (and Esc), so the bar
                    // would only add a second one.
                    if openEdge == .bottom && !model.isMini && !model.isComparing && !model.isReadingText {
                        ControlBar(model: model, moreShown: $moreShown) { diagnosticsShown = true }
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { panelSizes[.bottom] = $0 }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(.bottom, model.isMini ? 44 : 14)
            }
            .background(WindowReader { model.window = $0 })
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    pointerMoved(to: point, in: geo.size)
                case .ended:
                    guard !takeRunning else { break }
                    closeTask?.cancel()
                    openEdge = nil
                    miniHover = false
                }
            }
        }
        .ignoresSafeArea()
        // No bounce: the panels glide in and out and settle, rather than overshooting over the picture.
        .animation(.smooth(duration: 0.32), value: openEdge)
        .animation(.easeInOut(duration: 0.25), value: model.toast)
        .onChange(of: openEdge) {
            if openEdge != .bottom { moreShown = false }
            if takeRunning, openEdge != takeEdge { openEdge = takeEdge }
        }
        .animation(.easeInOut(duration: 0.25), value: model.shareableClip)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: model.recordingSince)
        .frame(minWidth: model.isMini ? MiniWindow.minWidth : 720, minHeight: model.isMini ? MiniWindow.minHeight : 405)
        .onChange(of: model.isMini) {
            openEdge = nil
            miniHover = false
            diagnosticsShown = false
        }
        .animation(.spring(duration: 0.35, bounce: 0.15), value: diagnosticsShown)
        .animation(.smooth(duration: 0.32), value: model.tutorialShown)
        .animation(.smooth(duration: 0.4), value: githubShown)
        .onAppear {
            if !introDone && UserDefaults.standard.bool(forKey: SettingKey.introSounds) {
                introSound = IntroSound(volume: model.muted ? 0 : Float(min(1, model.volume)))
                introSound?.play(.gather)
            }
            model.start()
            if introDone { afterIntro() }
        }
        .onChange(of: introDone) { if introDone { afterIntro() } }
        .onChange(of: model.volume) { introSound?.setVolume(model.muted ? 0 : Float(min(1, model.volume))) }
        .onChange(of: model.muted) { introSound?.setVolume(model.muted ? 0 : Float(min(1, model.volume))) }
        .onChange(of: model.takeSerial) { runTake(model.takeRequest) }
    }

    /// README screenshots: a synthetic mouse can't open the hover panels, so `TWEEN_SHOT` opens them once the
    /// intro is done. `left`, `right`, `top`, `bottom`, `more`, `diag` or `settings` opens one and leaves it;
    /// `tour` shows each for 4 s in that order, then closes them all, so one launch
    /// covers every still. Unset, it does nothing. Set it with `launchctl setenv TWEEN_SHOT tour`, launch, then
    /// `launchctl unsetenv TWEEN_SHOT` (AGENTS.md → Diagnostics).
    /// Once the intro is done: the README tour if asked for, otherwise the tutorial the first time, and on
    /// some later launches the GitHub notification.
    private func afterIntro() {
        if ProcessInfo.processInfo.environment["TWEEN_SHOT"] != nil { openForScreenshot(); return }
        if !Tutorial.seen {
            model.tutorialShown = true
        } else if GitHubNudge.decideForThisLaunch() {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                guard !model.tutorialShown, !model.settingsShown, !model.isMini else { return }
                githubShown = true
                // Goes by itself, unless the pointer is resting on it.
                try? await Task.sleep(for: .seconds(8))
                while githubHovered { try? await Task.sleep(for: .seconds(1)) }
                githubShown = false
            }
        }
    }

    /// One trailer take (`TrailerTake`): ~8-12 s, starting and ending on the bare picture, every setting it
    /// touches put back afterwards. One at a time.
    private func runTake(_ name: String) {
        guard let take = TrailerTake(rawValue: name), !takeRunning, introDone else { return }
        takeRunning = true
        let d = UserDefaults.standard
        let saved = (accent: d.string(forKey: SettingKey.accent) ?? AccentChoice.water.rawValue,
                     look: model.lookPreset, soundLook: model.soundLook, dialogue: model.dialogueBoost,
                     guardLevel: model.motionGuardLevel, still: model.stillGuardLevel, sharpen: model.sharpen,
                     size: model.neuralSize, target: model.frameGenTarget, fillDrops: model.fillDrops,
                     instant: model.instant, method: model.frameGenMethod)
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
            func show(_ edge: Edge?) { takeEdge = edge; withAnimation { openEdge = edge } }
            openEdge = nil; moreShown = false; diagnosticsShown = false; model.settingsShown = false
            NSCursor.setHiddenUntilMouseMoves(true)
            model.logEvent("take: \(name) start")
            await wait(1.0)
            switch take {
            case .panels:
                for edge in [Edge.leading, .trailing, .top, .bottom] {
                    show(edge); await wait(edge == .leading || edge == .trailing ? 2.4 : 2.0)
                    show(nil); await wait(0.6)
                }
            case .accents:
                show(.leading); await wait(1.4)
                let current = AccentChoice(rawValue: saved.accent) ?? .water
                for choice in TrailerTake.accentTour(from: current) {
                    model.logEvent("take: accent \(choice.rawValue)")
                    withAnimation(.smooth(duration: 0.35)) { d.set(choice.rawValue, forKey: SettingKey.accent) }
                    await wait(1.1)
                }
                await wait(0.6); show(nil)
            case .tutorial:
                tutorialAutoplay = 1.7
                model.tutorialShown = true
                while model.tutorialShown { await wait(0.1) }
            case .reset:
                show(.leading); await wait(1.4)
                model.motionGuardLevel = "high"; await wait(0.7)
                model.stillGuardLevel = "high"; await wait(0.7)
                model.sharpen = 0.6; await wait(1.4)
                model.logEvent("take: reset click")
                withAnimation { model.resetFrameGen() }
                await wait(2.2); show(nil)
            case .pill:
                show(.top); await wait(4.5); show(nil)
            case .sound:
                show(.trailing); await wait(1.4)
                for look in ["clear", "bass", "footsteps"] { model.soundLook = look; await wait(1.2) }
                model.dialogueBoost = "medium"; await wait(1.6)
                show(nil)
            case .picture:
                show(.trailing); await wait(1.4)
                for look in ["neutral", "vivid", "pop"] {
                    model.logEvent("take: look \(look)")
                    model.lookPreset = look; await wait(1.5)
                }
                await wait(0.6); show(nil)
            case .settings:
                withAnimation { model.settingsShown = true }
                await wait(4.0)
                withAnimation { model.settingsShown = false }
            }
            await wait(1.0)
            // Put back whatever the take changed, quietly, with the panels closed.
            if d.string(forKey: SettingKey.accent) != saved.accent { d.set(saved.accent, forKey: SettingKey.accent) }
            if model.lookPreset != saved.look { model.lookPreset = saved.look }
            if model.soundLook != saved.soundLook { model.soundLook = saved.soundLook }
            if model.dialogueBoost != saved.dialogue { model.dialogueBoost = saved.dialogue }
            if model.motionGuardLevel != saved.guardLevel { model.motionGuardLevel = saved.guardLevel }
            if model.stillGuardLevel != saved.still { model.stillGuardLevel = saved.still }
            if model.sharpen != saved.sharpen { model.sharpen = saved.sharpen }
            if model.neuralSize != saved.size { model.neuralSize = saved.size }
            if model.frameGenTarget != saved.target { model.frameGenTarget = saved.target }
            if model.fillDrops != saved.fillDrops { model.fillDrops = saved.fillDrops }
            if model.instant != saved.instant { model.instant = saved.instant }
            if model.frameGenMethod != saved.method { model.frameGenMethod = saved.method }
            model.logEvent("take: \(name) end")
            takeEdge = nil
            takeRunning = false
        }
    }

    private func openForScreenshot() {
        guard let shot = ProcessInfo.processInfo.environment["TWEEN_SHOT"] else { return }
        let names = shot == "tour" ? ["left", "right", "top", "more", "settings", "diag", "none"] : [shot]
        Task { @MainActor in
            for (i, name) in names.enumerated() {
                if i > 0 { try? await Task.sleep(for: .seconds(4)) }
                openEdge = nil; moreShown = false; diagnosticsShown = false; model.settingsShown = false
                switch name {
                case "left": openEdge = .leading
                case "right": openEdge = .trailing
                case "top": openEdge = .top
                case "bottom": openEdge = .bottom
                case "more": openEdge = .bottom; moreShown = true
                case "diag": diagnosticsShown = true
                case "settings": model.settingsShown = true
                default: break
                }
            }
        }
    }

    /// Opens the panel for the edge the pointer is near, keeps it open while the pointer is on it,
    /// and hides the pointer after a moment of stillness in the middle of the picture.
    private func pointerMoved(to p: CGPoint, in size: CGSize) {
        guard introDone, !takeRunning else { return }
        // Mini: one small set of buttons while the pointer is on the window, and the pointer never hides
        // (it is usually on its way to another app).
        if model.isMini { if !miniHover { miniHover = true }; return }
        if diagnosticsShown || model.settingsShown || model.tutorialShown { if openEdge != nil { openEdge = nil }; return }
        var edge: Edge?
        if let current = openEdge, isOnPanel(p, current, size) {
            edge = current
        } else {
            edge = [Edge.top, .bottom, .leading, .trailing].first { opens($0, at: p, size) }
        }
        if let edge {
            closeTask?.cancel(); closeTask = nil
            if edge != openEdge { openEdge = edge }
        } else if openEdge != nil, closeTask == nil {
            closeTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                openEdge = nil
                closeTask = nil
            }
        }

        idleTask?.cancel()
        idleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled && openEdge == nil { NSCursor.setHiddenUntilMouseMoves(true) }
        }
    }

    /// Mini window: drag anywhere to move it, double-click to go back to full size. The buttons are only up
    /// while the pointer is on the window, like the full window's panels; nothing stays over the picture.
    private var miniOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
                .onTapGesture(count: 2) { model.toggleMini() }
            if miniHover {
                MiniBar(model: model)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.15), value: miniHover)
    }

    /// Settings, floating over the picture: the same glass as the panels, because the picture is behind it.
    private var settingsCard: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { model.settingsShown = false }
                .transition(.opacity)
            EdgeColumn {
                SettingsCard(onClose: { model.settingsShown = false }, model: model)
                    .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
            }
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
    }

    /// The tutorial, floating over the picture like Settings. A click outside doesn't close it (Skip or Esc does),
    /// so a stray click on the first launch doesn't lose it.
    private var tutorialCard: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .transition(.opacity)
            TutorialCard(onClose: {
                Tutorial.seen = true
                model.tutorialShown = false
                tutorialAutoplay = nil
            }, autoplay: tutorialAutoplay)
            .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .zIndex(3)
    }

    /// The delay graph, floating over the picture like the other panels.
    private var diagnosticsCard: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { diagnosticsShown = false }
                .transition(.opacity)
            EdgeColumn {
                DiagnosticsPanel(model: model) { diagnosticsShown = false }
                    .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
            }
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .zIndex(3)
    }

    /// A panel's size: measured once it has been up, a rough guess before.
    private func panelSize(_ edge: Edge, _ window: CGSize) -> CGSize {
        if let measured = panelSizes[edge], measured.width > 0 { return measured }
        switch edge {
        case .top: return CGSize(width: 520, height: 44)
        case .bottom: return CGSize(width: 640, height: 60)
        case .leading, .trailing: return CGSize(width: 380, height: min(window.height, 700))
        }
    }

    private func opens(_ edge: Edge, at p: CGPoint, _ size: CGSize) -> Bool {
        EdgeHover.opens(edge, at: p, window: size, panel: panelSize(edge, size))
    }

    private func isOnPanel(_ p: CGPoint, _ edge: Edge, _ size: CGSize) -> Bool {
        EdgeHover.keepsOpen(edge, at: p, window: size, panel: panelSize(edge, size))
    }
}

/// Where the pointer opens and keeps open each edge's panel. The stats pill and control bar are centred along
/// the top and bottom, the side panels centred down the left and right, each 14 pt from its edge.
enum EdgeHover {
    /// Opens: the strip of the edge right where that panel appears, plus a little.
    static func opens(_ edge: Edge, at p: CGPoint, window: CGSize, panel: CGSize) -> Bool {
        let reach: CGFloat = 56
        switch edge {
        case .top: return p.y < reach && abs(p.x - window.width / 2) < panel.width / 2 + 30
        case .bottom: return p.y > window.height - reach && abs(p.x - window.width / 2) < panel.width / 2 + 30
        case .leading: return p.x < reach && abs(p.y - window.height / 2) < panel.height / 2 + 20
        case .trailing: return p.x > window.width - reach && abs(p.y - window.height / 2) < panel.height / 2 + 20
        }
    }

    /// Stays open: over the panel, its margin to the edge, and some slack around it.
    static func keepsOpen(_ edge: Edge, at p: CGPoint, window: CGSize, panel: CGSize) -> Bool {
        let slack: CGFloat = 36
        switch edge {
        case .top:
            return p.y < 14 + panel.height + slack && abs(p.x - window.width / 2) < panel.width / 2 + slack
        case .bottom:
            return p.y > window.height - (14 + panel.height + slack) && abs(p.x - window.width / 2) < panel.width / 2 + slack
        case .leading:
            return p.x < 14 + panel.width + slack && abs(p.y - window.height / 2) < panel.height / 2 + slack
        case .trailing:
            return p.x > window.width - (14 + panel.width + slack) && abs(p.y - window.height / 2) < panel.height / 2 + slack
        }
    }
}

// MARK: - Top: live stats

private struct StatsPill: View {
    let model: TweenModel
    var onOpen: () -> Void = {}
    @AppStorage(Features.busyHint) private var busyHintOn = true

    var body: some View {
        HStack(spacing: 14) {
            Text("Tween").font(.system(.headline, design: .rounded).weight(.bold))
            Divider().frame(height: 16)
            HStack(spacing: 6) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text(model.state == .live ? model.deviceName : "Not connected")
            }
            if model.state == .live {
                Divider().frame(height: 16)
                Stat(label: "Signal", value: "\(model.resolution) · \(Int(model.signalHz.rounded())) Hz")
                Stat(label: "Game", value: "\(Int(model.gameFPS.rounded())) fps")
                if model.frameGenMethod != "off" {
                    // Achieved against the target, so the pill answers "is it doing what I asked?" not just "is it on".
                    let shown = Int((model.gameFPS + model.generatedFPS).rounded())
                    let target = Int(model.frameGenTarget) ?? 60
                    Stat(label: "Shown", value: target > 60 ? "\(shown) / \(target) fps" : "\(shown) fps")
                        .help(target > 60
                              ? "Frames on screen per second, against the \(target) you aimed for. The model fills whatever fits inside each gap, so this number is the truth about what you are getting."
                              : "Frames on screen per second.")
                }
                Stat(label: "Mac delay", value: model.latencyMs > 0 ? String(format: "%.1f ms", model.latencyMs) : "—")
                    .help("From the frame reaching your Mac to it being on screen. The capture card's own delay can't be seen by software.")
                if busyHintOn, let status = performanceStatus {
                    // Plain text in the pill (only up while the pointer is at the top): nothing new over the picture.
                    Label(status.text, systemImage: status.icon)
                        .foregroundStyle(status.colour)
                        .contentTransition(.opacity)
                        .help(status.help)
                }
                if !model.hasAudio {
                    Label("No sound", systemImage: "speaker.slash").foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(.callout, design: .rounded))
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .tweenPanel(in: .capsule, interactive: true)
        .contentShape(.capsule)
        .onTapGesture { onOpen() }
        .help("Signal: what the console sends. Game: new pictures per second. Mac delay: from the Mac receiving a frame to it being on screen. Click for the delay graph.")
    }

    private var performanceStatus: (text: String, icon: String, colour: Color, help: String)? {
        switch model.performance {
        case .none: return nil
        case .smooth:
            return ("Smooth", "checkmark.circle", .green,
                    "Neural is keeping up: every smooth frame is made in time.")
        case .busy:
            return ("Mac busy", "gauge.with.dots.needle.67percent", .yellow,
                    "Neural's model is close to its time limit (a heavy scene, or other apps), so now and then a smooth frame can arrive late. Frame Gen → Size → Balanced gives it room.")
        case .uneven:
            return ("Uneven", "waveform.path", .yellow,
                    "Frames are reaching the screen unevenly (some gaps much longer than others) while the game itself is steady, so turns can look choppy. Usually other busy apps or a window that isn't fullscreen: try ⌃⌘F, close heavy apps, or Frame Gen → Size → Balanced. Size Auto steps down by itself.")
        case .dipping:
            return ("Game dipping", "gamecontroller", .yellow,
                    "The console itself is skipping frames right now (heavy scenes like dense trees), so it sends fewer than its usual 30 a second. Tween fills each skipped frame with one smooth frame; the rest can't be made up without adding delay. Nothing on the Mac needs changing.")
        case .overloaded:
            return ("Overloaded", "exclamationmark.triangle.fill", .red,
                    "Smooth frames are being missed right now (one in ten or more), so it feels choppier. Frame Gen → Size → Balanced or Fast, or close heavy apps.")
        }
    }

    private var dotColor: Color {
        switch model.state {
        case .live: return .green
        case .starting: return .yellow
        case .failed: return .red
        }
    }
}

private struct Stat: View {
    let label: String
    let value: String
    var body: some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            Text(value).monospacedDigit().fontWeight(.semibold)
        }
    }
}

// MARK: - Left: frame generation

struct FrameGenPanel: View {
    @Bindable var model: TweenModel

    private var on: Bool { model.frameGenMethod != "off" }

    /// The line under Method, Target and Size. Warming up, then a short "Ready", say a change landed; a problem
    /// is red, so a setting that didn't take is never silent.
    private var note: (text: String, icon: String?, tint: Color?) {
        if model.frameGenStatus == "Warming up…" { return ("Warming up…", "hourglass", nil) }
        if !model.frameGenStatus.isEmpty { return (model.frameGenStatus, "exclamationmark.triangle.fill", .red) }
        if model.frameGenJustReady && model.frameGenMethod == "neural" {
            return ("Ready: Neural at \(sizeName) is making the new frames.", "checkmark.circle.fill", .green)
        }
        switch model.frameGenMethod {
        case "lookahead":
            return ("Beta: ~5 ms instead of ~37, by predicting the next picture. The HUD and fast characters can smear; Neural is cleaner.", nil, nil)
        case "off":
            return ("Neural uses Apple's frame interpolation model to add a new frame between every two real ones.", nil, nil)
        default:
            var text = model.frameGenTarget == "90"
                ? "Beta, best effort: about 75 fps on a calm scene, and about 4 ms more delay. Does nothing on a 60 fps game."
                : "Smooths 30 fps games to 60; 60 fps games are left alone. Adds about one game frame of delay."
            // Only when Auto has stepped down: the rest is in the Size tooltip.
            if model.neuralSize == "auto" && model.autoStepActive { text += " Auto is using Balanced for now, to keep up." }
            return (text, nil, nil)
        }
    }

    /// The size in the Ready line: the one picked, and for Auto also what it is using right now.
    private var sizeName: String {
        let using: String
        switch model.activeNeuralSize {
        case "balanced": using = "Balanced"
        case "fast": using = "Fast"
        default: using = "Full"
        }
        return model.neuralSize == "auto" ? "Auto (\(using) for now)" : using
    }

    var body: some View {
        PanelCard(title: "Frame Gen", systemImage: "sparkles", accessory: {
            Button("Reset") { model.resetFrameGen() }
                .tweenButtonStyle()
                .controlSize(.small)
                .disabled(model.frameGenIsDefault)
                .help("Back to the recommended setup: Neural, Target 60, Size Auto, Motion guard Low, Still guard Off, Smooth frame drops on, Sharpen off, Instant on.")
        }) {
            PanelGroup {
                PanelLine("Method") {
                    PanelSegments(selection: $model.frameGenMethod,
                                  options: [("Off", "off"), ("Neural", "neural"), ("Lookahead", "lookahead")])
                }
                PanelLine("Target") {
                    PanelSegments(selection: $model.frameGenTarget, options: [("60", "60"), ("90 beta", "90")])
                        .disabled(!on)
                }
                PanelLine("Size") {
                    PanelSegments(selection: $model.neuralSize,
                                  options: [("Full", "full"), ("Bal", "balanced"), ("Fast", "fast"), ("Auto", "auto")])
                        .disabled(model.frameGenMethod != "neural")
                        .help("The size Neural makes its new frames at. Full: 1080p, sharpest, near the model's time limit (~15 ms of 16.7). Balanced: 1536×864, about 3 ms quicker, nearly as sharp. Fast: 720p, ~3× quicker, softer. Auto: Full, switching to Balanced while your Mac is busy. Real frames stay 1080p either way.")
                }
                // What the method and target do, right under them: one line of text that cross-fades when it
                // changes (two notes swapping would both take space for a moment and make the panel jump).
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let icon = note.icon {
                        Image(systemName: icon).foregroundStyle(note.tint ?? .secondary).transition(.opacity)
                    }
                    Text(note.text)
                        .foregroundStyle(note.tint == .red ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
                        .contentTransition(.opacity)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            PanelGroup {
                PanelLine("Motion guard") {
                    PanelSegments(selection: $model.motionGuardLevel,
                                  options: [("Off", "off"), ("Low", "low"), ("Med", "medium"), ("High", "high")])
                        .disabled(model.frameGenMethod != "neural")
                        .help("In very fast camera turns, thin details like hair can glitch in the new frame. The guard skips the new frame there. Low: only really fast spins. Medium: fast turns. High: more turns, and the frame after too, so it feels choppier. No extra delay at any level.")
                }
                PanelSeparator()
                PanelLine("Still guard") {
                    PanelSegments(selection: $model.stillGuardLevel,
                                  options: [("Off", "off"), ("Low", "low"), ("Med", "medium"), ("High", "high")])
                        .disabled(model.frameGenMethod != "neural")
                        .help("Keeps things that don't move (your phone, the map, notifications, the crosshair) steady in the new frames by copying them from the real frame. Low: big still areas like the phone and map. Medium: HUD text and icons too. High: small marks like the crosshair, but something thin moving fast past still detail can flicker. No extra delay.")
                }
                PanelSeparator()
                PanelToggle("Smooth frame drops",
                            help: "For games that dip below 30: fills a dropped frame's longer gap instead of leaving a hole.",
                            isOn: $model.fillDrops)
                    .disabled(model.frameGenMethod != "neural" || model.frameGenTarget != "60")
            }

            PanelGroup {
                PanelSlider("Sharpen", value: $model.sharpen, in: 0...1) {
                    Text(model.sharpen < 0.005 ? "Off" : "\(Int((model.sharpen * 100).rounded()))%")
                }
                .help("Edge definition, in the shader that already draws the picture. No delay.")
                PanelSeparator()
                PanelToggle("Instant",
                            help: "Shows each frame the moment it's ready. Lowest delay; a thin tear line can appear in fast motion.",
                            isOn: $model.instant)
            }
        }
        // Switching method, target or status changes how much explaining there is; grow into it instead of jumping.
        .animation(.smooth(duration: 0.28), value: note.text)
    }
}

// MARK: - Right: picture and sound

/// Colour controls for the picture. Every value is applied inside the draw that already happens, so nothing
/// here can add a frame or a millisecond.
struct PicturePanel: View {
    @Bindable var model: TweenModel

    private var offTarget: Bool {
        abs(model.saturation - 1) < 0.001 && abs(model.vibrance) < 0.001
            && abs(model.contrast) < 0.001 && abs(model.temperature) < 0.001 && abs(model.pop) < 0.001
    }

    var body: some View {
        PanelCard(title: "Picture", systemImage: "paintpalette.fill") {
            PanelGroup {
                PanelLine("Look") {
                    Picker("", selection: $model.lookPreset) {
                        Text("Neutral").tag("neutral")
                        Text("Vivid").tag("vivid")
                        Text("Pop").tag("pop")
                        Text("Cinematic").tag("cinematic")
                        Text("Warm").tag("warm")
                        if model.lookPreset == "custom" { Text("Custom").tag("custom") }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: PanelMetrics.controlWidth)
                    // Plain text, not the accent: tinted, the chosen name was pale blue on glass and hard to read.
                    .tint(.primary)
                    .help("Colour and deband in one click. Moving a slider below switches to Custom.")
                }
            }

            PanelGroup {
                PanelSlider("Saturation", value: $model.saturation, in: 0...2) {
                    Text("\(Int((model.saturation * 100).rounded()))%")
                }
                PanelSlider("Vibrance", value: $model.vibrance, in: -1...1) { Text(signed(model.vibrance)) }
                PanelSlider("Contrast", value: $model.contrast, in: -1...1) { Text(signed(model.contrast)) }
                PanelSlider("Warmth", value: $model.temperature, in: -1...1) { Text(signed(model.temperature)) }
                PanelSlider("Colour pop", value: $model.pop, in: 0...1) { Text("\(Int((model.pop * 100).rounded()))%") }
                    .help("Greens, cyans and pinks louder, and olive trees greener. Reds, yellows and skin stay as they are.")
                HStack(alignment: .firstTextBaseline) {
                    Spacer(minLength: 8)
                    Button("Reset") {
                        model.saturation = 1
                        model.vibrance = 0
                        model.contrast = 0
                        model.temperature = 0
                        model.pop = 0
                    }
                    .tweenButtonStyle()
                    .controlSize(.small)
                    .disabled(offTarget)
                    .help("Back to neutral colour. All of these run in the shader that already draws the picture: no delay.")
                }
            }

            PanelGroup {
                PanelToggle("Deband", help: "Breaks up the steps in skies and fog with noise too fine to see.", isOn: $model.deband)
                if model.deband {
                    strengthPicker(selection: $model.debandStrength)
                        .help("How much noise breaks up the bands: half a bit, one bit (the original), or one and a half.")
                }
            }
        }
        // Rows that appear (Deband's strength) fade in while the panel grows, at the same pace everywhere.
        .animation(.smooth(duration: 0.28), value: model.deband)
    }

    private func signed(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        return percent > 0 ? "+\(percent)" : "\(percent)"
    }
}

struct SoundPanel: View {
    @Bindable var model: TweenModel

    private var lipSyncReadout: String {
        let ms = Int(model.lipSyncOffsetMs.rounded())
        return ms == 0 ? "Auto" : ms > 0 ? "+\(ms) ms" : "\(ms) ms"
    }

    var body: some View {
        PanelCard(title: "Sound", systemImage: "speaker.wave.2.fill") {
            if model.hasAudio {
                PanelGroup {
                    HStack(spacing: 10) {
                        Button {
                            model.muted.toggle()
                        } label: {
                            Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.fill")
                                .frame(width: 16)
                        }
                        .tweenButtonStyle()
                        .controlSize(.small)
                        .help(model.muted ? "Unmute" : "Mute")
                        // Past 100 % is boost; peaks are rounded off rather than clipped.
                        Slider(value: $model.volume, in: 0...2) { Text("Volume") }
                            .labelsHidden()
                            .controlSize(.small)
                            .disabled(model.muted)
                            .help("Above 100 % the sound is boosted; loud peaks are rounded off instead of crackling.")
                        Text("\(Int((model.volume * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 42, alignment: .trailing)
                            .foregroundStyle(model.volume > 1.005 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    }
                    PanelSeparator()
                    VStack(alignment: .leading, spacing: 2) {
                        PanelNote("From \(model.deviceName)")
                        if !model.outputDevice.isEmpty {
                            // Device names run long (TANCHJIM-SPACE PRO AT); keep the panel's width stable and
                            // put the full name in a tooltip instead of letting the line push the layout.
                            Text("Playing through \(model.outputDevice)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(model.outputDevice)
                        }
                    }
                }

                PanelGroup {
                    PanelToggle("Lip sync",
                                note: model.lipSync && model.lipSyncHoldMs >= 0.5
                                    ? "Sound held back \(Int(model.lipSyncHoldMs.rounded())) ms to match the picture."
                                    : "Holds the sound back by frame generation's picture delay.",
                                isOn: $model.lipSync)
                    if model.lipSync {
                        // No `step:`: on macOS that draws tick marks under the slider. Whole ms are kept by rounding.
                        PanelSlider("Fine-tune", value: Binding(get: { model.lipSyncOffsetMs },
                                                                set: { model.lipSyncOffsetMs = $0.rounded() }),
                                    in: -40...40) {
                            Button(lipSyncReadout) { model.lipSyncOffsetMs = 0 }
                                .buttonStyle(.plain)
                                .help("Click to go back to Auto.")
                        }
                        .help("On top of Auto. Right holds the sound longer (a TV or soundbar that delays the picture), left lets it out sooner.")
                    }
                }

                PanelGroup {
                    PanelLine("Sound look") {
                        Picker("", selection: $model.soundLook) {
                            Text("Off").tag("off")
                            Text("Clear").tag("clear")
                            Text("Bass").tag("bass")
                            Text("Footsteps").tag("footsteps")
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: PanelMetrics.controlWidth)
                        // Plain text, not the accent: tinted, the chosen name was pale blue on glass and hard to read.
                        .tint(.primary)
                        .help("Clear: crisper, a little less boom. Bass: deeper explosions and engines. Footsteps: booms and music down, steps and reloads up. No added delay.")
                    }
                    PanelSeparator()
                    PanelLine("Dialogue") {
                        PanelSegments(selection: $model.dialogueBoost,
                                      options: [("Off", "off"), ("Low", "low"), ("Med", "medium"), ("High", "high")])
                            .help("Makes voices clearer in cutscenes and calls: lifts the part of the mix voices sit in, and turns the wide ambience down a little. Explosions aren't made louder. No added delay.")
                    }
                }

                PanelGroup {
                    PanelToggle("Night mode", help: "Explosions come down, voices come up.", isOn: $model.nightMode)
                    if model.nightMode {
                        strengthPicker(selection: $model.nightStrength)
                            .help("Low: a light touch. Medium: explosions ~12 dB down, voices 8 up. High: the most even.")
                    }
                }
            } else {
                PanelGroup {
                    PanelNote("No sound is coming from the capture card. Check the microphone permission for Tween in System Settings → Privacy & Security.")
                }
            }
        }
        .animation(.smooth(duration: 0.28), value: model.lipSync)
        .animation(.smooth(duration: 0.28), value: model.nightMode)
        .animation(.smooth(duration: 0.28), value: model.hasAudio)
        .animation(.smooth(duration: 0.28), value: model.outputDevice)
    }
}

/// Low / Medium / High, for a feature that is switched on.
private func strengthPicker(selection: Binding<String>) -> some View {
    PanelLine("Strength") {
        PanelSegments(selection: selection, options: [("Low", "low"), ("Medium", "medium"), ("High", "high")])
    }
}

// MARK: - Bottom: quick controls

private struct ControlBar: View {
    let model: TweenModel
    @Binding var moreShown: Bool
    let onDiagnostics: () -> Void
    @AppStorage(Features.compare) private var compareOn = true
    @AppStorage(Features.mini) private var miniOn = true
    @AppStorage(Features.liveText) private var liveTextOn = true
    @AppStorage(Features.moreButton) private var moreOn = true

    var body: some View {
        if moreOn {
            // Four everyday buttons and More; the rest sits in a small panel above the bar.
            VStack(alignment: .trailing, spacing: 10) {
                if moreShown {
                    morePanel
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                GlassEffectContainer(spacing: 10) {
                    HStack(spacing: 10) {
                        screenshot(iconsOnly: false)
                        record(iconsOnly: false, stopsAny: true)
                        if compareOn { compare(iconsOnly: false) }
                        if miniOn { mini(iconsOnly: false) }
                        ControlButton("More", systemImage: moreShown ? "chevron.down" : "chevron.up",
                                      prominent: moreShown) { moreShown.toggle() }
                            .help("Record Compare, Live Text, Diagnostics, Reconnect, Fullscreen and Settings.")
                    }
                    .fixedSize()
                }
            }
            .fixedSize()
            .animation(.spring(duration: 0.3, bounce: 0.15), value: moreShown)
        } else {
            // Every button in one row (Settings → Features → More button off).
            // Labels while they fit; icons (with tooltips) in a narrow window, so the bar never runs off the edge.
            ViewThatFits(in: .horizontal) {
                fullBar(iconsOnly: false)
                fullBar(iconsOnly: true)
            }
        }
    }

    private func fullBar(iconsOnly: Bool) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                screenshot(iconsOnly: iconsOnly)
                record(iconsOnly: iconsOnly, stopsAny: false)
                recordCompare(iconsOnly: iconsOnly)
                if compareOn { compare(iconsOnly: iconsOnly) }
                if liveTextOn { liveText(iconsOnly: iconsOnly) }
                diagnostics(iconsOnly: iconsOnly)
                reconnect(iconsOnly: iconsOnly)
                if miniOn { mini(iconsOnly: iconsOnly) }
                fullscreen(iconsOnly: iconsOnly)
                settings(iconsOnly: iconsOnly)
            }
            .fixedSize()
        }
    }

    /// The panel More opens: one button per row, the same glass as the other panels. It is only up while
    /// the pointer is on the bar, like every panel, so it never sits over the picture during play.
    private var morePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            recordCompare(iconsOnly: false)
            if liveTextOn { liveText(iconsOnly: false) }
            diagnostics(iconsOnly: false)
            reconnect(iconsOnly: false)
            fullscreen(iconsOnly: false)
            settings(iconsOnly: false)
        }
        .environment(\.inMorePanel, true)
        .padding(8)
        .frame(width: 210)
        .tweenPanel(in: .rect(cornerRadius: 20, style: .continuous))
    }

    /// Picking something in More closes it.
    private func pick(_ action: @escaping () -> Void) -> () -> Void {
        { moreShown = false; action() }
    }

    private func screenshot(iconsOnly: Bool) -> some View {
        ControlButton("Screenshot", systemImage: "camera", iconsOnly: iconsOnly) { model.takeScreenshot() }
    }

    /// With More on, this button also stops a Record Compare, whose own button is tucked away in the panel.
    private func record(iconsOnly: Bool, stopsAny: Bool) -> some View {
        let clipOn = model.recordingKind == .clip, compareRec = model.recordingKind?.isCompare == true
        let stop = clipOn || (stopsAny && compareRec)
        return ControlButton(stop ? "Stop" : "Record", systemImage: stop ? "stop.fill" : "record.circle",
                             iconsOnly: iconsOnly, prominent: stop) {
            if compareRec { model.toggleCompareRecording() } else { model.toggleClipRecording() }
        }
        .tint(stop ? .red : nil)
        .disabled(!stop && (compareRec || !model.canRecordClip))
        .help("Records the picture exactly as you see it, smooth frames included, with sound. Saved to Movies → Tween. ⌃⌘R")
    }

    private func recordCompare(iconsOnly: Bool) -> some View {
        let clipOn = model.recordingKind == .clip, compareRec = model.recordingKind?.isCompare == true
        return ControlButton(compareRec ? "Stop" : "Record Compare", systemImage: compareRec ? "stop.fill" : "rectangle.split.2x1",
                             iconsOnly: iconsOnly, prominent: compareRec, action: pick { model.toggleCompareRecording() })
            .tint(compareRec ? .red : nil)
            .disabled(clipOn || (!compareRec && !model.canRecordCompare))
            .help(model.canRecordCompare || compareRec
                  ? "Records a split-screen video: original on one side, Neural on the other. Saved to Movies → Tween."
                  : "Turn on Neural in the left panel to compare.")
    }

    private func compare(iconsOnly: Bool) -> some View {
        ControlButton(model.isComparing ? "Live" : "Compare",
                      systemImage: model.isComparing ? "play.fill" : "slider.horizontal.below.rectangle",
                      iconsOnly: iconsOnly, prominent: model.isComparing) { model.toggleCompare() }
            .disabled(!model.isComparing && !model.canCompare)
            .help(model.isComparing || model.canCompare
                  ? "Freezes the picture: drag the divider between the real frame and the one Neural made. ⌃⌘C"
                  : "Turn on Neural in the left panel to compare.")
    }

    private func liveText(iconsOnly: Bool) -> some View {
        ControlButton(model.isReadingText ? "Live" : "Live Text",
                      systemImage: model.isReadingText ? "play.fill" : "text.viewfinder",
                      iconsOnly: iconsOnly, prominent: model.isReadingText, action: pick { model.toggleLiveText() })
            .disabled(!model.isReadingText && (model.state != .live || model.recordingSince != nil))
            .help("Freezes the picture so you can select, copy or translate any text in it. ⌃⌘T")
    }

    private func diagnostics(iconsOnly: Bool) -> some View {
        ControlButton("Diagnostics", systemImage: "chart.xyaxis.line", iconsOnly: iconsOnly, action: pick(onDiagnostics))
            .help("Live delay graph and where each generated frame's time goes.")
    }

    private func reconnect(iconsOnly: Bool) -> some View {
        ControlButton("Reconnect", systemImage: "arrow.clockwise", iconsOnly: iconsOnly, action: pick { model.reconnect() })
    }

    private func mini(iconsOnly: Bool) -> some View {
        ControlButton("Mini", systemImage: "pip.enter", iconsOnly: iconsOnly) { model.toggleMini() }
            .help("A small Tween in a corner, always on top, while you use other apps. Frame generation pauses while it's small. ⌃⌘P")
    }

    // ⌃⌘F is macOS's own View → Enter Full Screen, so it works with the bar hidden too.
    private func fullscreen(iconsOnly: Bool) -> some View {
        ControlButton("Fullscreen", systemImage: "arrow.up.left.and.arrow.down.right", iconsOnly: iconsOnly,
                      action: pick { NSApp.keyWindow?.toggleFullScreen(nil) })
            .help("Fullscreen (⌃⌘F)")
    }

    // Command-comma belongs to the Play menu item: registering it here as well would leave the
    // shortcut working only while the bar happens to be on screen.
    private func settings(iconsOnly: Bool) -> some View {
        ControlButton("Settings", systemImage: "gearshape", iconsOnly: iconsOnly, action: pick { model.settingsShown = true })
            .help("Settings (⌘,)")
    }
}

/// Icon in a fixed-width column, so every row's text starts at the same place.
private struct IconColumnLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.frame(width: 20)
            configuration.title
        }
    }
}

/// A row in the More panel: full width, left-aligned, with the same hover highlight on glass and solid panels.
private struct MoreRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MoreRow(configuration: configuration)
    }

    private struct MoreRow: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            configuration.label
                .labelStyle(IconColumnLabel())
                .font(.system(.body, design: .rounded))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .contentShape(.rect(cornerRadius: 12, style: .continuous))
                .background(.primary.opacity(configuration.isPressed ? 0.16 : hover && enabled ? 0.09 : 0),
                            in: .rect(cornerRadius: 12, style: .continuous))
                .opacity(enabled ? 1 : 0.4)
                .onHover { hover = $0 }
        }
    }
}

/// Interactive Compare, over the frozen picture: the divider and its handle, a label for each side, and the
/// way back to live. The picture itself is drawn by the renderer (real left of the divider, generated right),
/// so this view only says where the divider is. Nothing here moves unless you drag it.
private struct CompareOverlay: View {
    @Bindable var model: TweenModel
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let picture = Self.pictureRect(in: geo.size)
            let x = picture.minX + picture.width * model.compareDivider
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            dragging = true
                            model.compareDivider = min(max((value.location.x - picture.minX) / picture.width, 0), 1)
                        }
                        .onEnded { _ in dragging = false })
                Rectangle()
                    .fill(.white)
                    .frame(width: 2, height: picture.height)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .position(x: x, y: picture.midY)
                    .allowsHitTesting(false)
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 36, height: 36)
                    .overPicture(in: .circle)
                    .scaleEffect(dragging ? 1.1 : 1)
                    .position(x: x, y: picture.midY)
                    .allowsHitTesting(false)
                label("Real")
                    .position(x: max(picture.minX + 50, x - 60), y: picture.minY + 70)
                    .opacity(model.compareDivider > 0.08 ? 1 : 0)
                label("Generated")
                    .position(x: min(picture.maxX - 70, x + 80), y: picture.minY + 70)
                    .opacity(model.compareDivider < 0.92 ? 1 : 0)
                Button { model.toggleCompare() } label: {
                    Label("Live", systemImage: "play.fill")
                }
                .tweenButtonStyle(prominent: true)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .help("Back to the live picture (Esc)")
                .position(x: picture.midX, y: picture.maxY - 120)
            }
            .animation(.spring(duration: 0.2), value: dragging)
        }
        .ignoresSafeArea()
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(.callout, design: .rounded).weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .overPicture()
            .allowsHitTesting(false)
    }

    /// Where the 16:9 picture sits in the view (the renderer letterboxes it the same way).
    static func pictureRect(in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let aspect: CGFloat = 16 / 9
        if size.width / size.height > aspect {
            let w = size.height * aspect
            return CGRect(x: (size.width - w) / 2, y: 0, width: w, height: size.height)
        }
        let h = size.width / aspect
        return CGRect(x: 0, y: (size.height - h) / 2, width: size.width, height: h)
    }
}

/// Live Text over the frozen picture: macOS selects the text; this adds a hint and the way back to live.
private struct LiveTextOverlay: View {
    @Bindable var model: TweenModel
    @State private var note = "Reading text…"

    var body: some View {
        ZStack {
            if let image = model.textStill {
                LiveTextView(image: image) { found in
                    note = found ? "Select text to copy, look up or translate" : "No text found in this frame"
                }
            }
            VStack {
                Text(note)
                    .font(.system(.callout, design: .rounded))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .overPicture()
                    .padding(.top, 60)
                Spacer()
                Button { model.toggleLiveText() } label: {
                    Label("Live", systemImage: "play.fill")
                }
                .tweenButtonStyle(prominent: true)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
                .help("Back to the live picture (Esc)")
                .padding(.bottom, 96)
            }
        }
        .ignoresSafeArea()
    }
}

/// The mini window's only controls: sound on/off and back to full size.
private struct MiniBar: View {
    @Bindable var model: TweenModel

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                Button { model.muted.toggle() } label: {
                    Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 18)
                }
                .tweenButtonStyle()
                .help(model.muted ? "Sound on" : "Mute")
                Button { model.toggleMini() } label: {
                    Label("Full size", systemImage: "pip.exit")
                }
                .tweenButtonStyle()
                .help("Back to the full window, as it was. ⌃⌘P")
            }
        }
    }
}

/// Hands the hosting NSWindow to the model once the view is in one.
private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Reader(found: found) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Reader: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not used") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}

private struct ControlButton: View {
    let title: String
    let systemImage: String
    var iconsOnly = false
    var prominent = false
    let action: () -> Void
    @Environment(\.inMorePanel) private var inMorePanel

    init(_ title: String, systemImage: String, iconsOnly: Bool = false, prominent: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.iconsOnly = iconsOnly
        self.prominent = prominent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Group {
                if iconsOnly {
                    Label(title, systemImage: systemImage).labelStyle(.iconOnly)
                } else {
                    Label(title, systemImage: systemImage)
                }
            }
            .padding(.horizontal, 4)
        }
        .modifier(ControlButtonLook(prominent: prominent, row: inMorePanel))
        .help(title)
    }
}

extension EnvironmentValues {
    /// True inside the More panel, where buttons are plain rows instead of glass capsules.
    @Entry var inMorePanel = false
}

private struct ControlButtonLook: ViewModifier {
    let prominent: Bool
    let row: Bool

    func body(content: Content) -> some View {
        if row {
            content.buttonStyle(MoreRowStyle())
        } else {
            content.tweenButtonStyle(prominent: prominent).controlSize(.large)
        }
    }
}

// MARK: - Shared pieces

/// Panels centred top to bottom (an edge's panels, Settings, Diagnostics). If the window is too short for them
/// they scroll, instead of growing the layout past the window, which pushed the picture down (a black band at
/// the top) and cut the panels off: Sound + Picture, Settings and Diagnostics are all taller than a 720 pt window.
/// `sideBySide`: the panels sit next to each other instead of one above the other (Sound + Picture on a short
/// window). A change between the two animates, it doesn't jump.
private struct EdgeColumn<Content: View>: View {
    var sideBySide = false
    @ViewBuilder let content: Content

    init(sideBySide: Bool = false, @ViewBuilder content: () -> Content) {
        self.sideBySide = sideBySide
        self.content = content()
    }

    var body: some View {
        let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .center, spacing: 14))
                                : AnyLayout(VStackLayout(spacing: 14))
        ViewThatFits(in: .vertical) {
            layout { content }
                .padding(.vertical, 14)
            ScrollView(.vertical) {
                layout { content }
                    .padding(.vertical, 14)
            }
            .scrollIndicators(.never)
            .scrollClipDisabled()
        }
    }
}

struct PanelCard<Content: View, Accessory: View>: View {
    let title: String
    let systemImage: String
    /// A small control at the right of the title (Frame Gen's Reset); nothing for the other panels.
    let accessory: Accessory
    let content: Content

    init(title: String, systemImage: String, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.accessory = accessory()
        self.content = content()
    }

    /// Panels have a fixed width: when the width came from the content, the card reflowed for a frame
    /// as the pointer brought it in (it looked like it shrank before it settled).
    /// 360: room for the widest line (Method: Off / Neural / Lookahead) beside its name.
    static var width: CGFloat { 360 }

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.groupSpacing) {
            HStack {
                Label(title, systemImage: systemImage)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Spacer(minLength: 8)
                accessory
            }
            content
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
        .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
    }
}

/// Stays at the top while a recording runs, even with the panels hidden.
///
/// The dot does NOT pulse. Anything animating over the picture makes macOS composite every frame instead of
/// sending Tween's frames straight to the display: a pulsing dot measured +6 ms of delay in fullscreen
/// (3.1 → 9.1 ms commit → screen), which is what made recording feel laggy. A still badge, and the timer
/// ticking once a second, cost nothing measurable. Keep everything over the picture still and not glass
/// (see `overPicture()`).
private struct RecordingBadge: View {
    let since: Date
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(.red).frame(width: 9, height: 9)
            Text(title)
            Text(since, style: .timer).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.system(.callout, design: .rounded))
        .padding(.horizontal, 16).padding(.vertical, 9)
        .overPicture()
    }
}

extension View {
    /// For things that stay on screen while you play (the recording badge, toasts): a plain dark capsule.
    /// Liquid Glass has to re-blur the moving picture under it every frame, which stops macOS sending frames
    /// straight to the display: a still glass badge measured +4 ms commit → screen in fullscreen (3.3 → 7.3),
    /// a plain one nothing. Glass stays on the panels, which are only up while the pointer is on them.
    func overPicture() -> some View { overPicture(in: Capsule()) }

    func overPicture<S: InsettableShape>(in shape: S) -> some View {
        self.foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .background(Color.black.opacity(0.55), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }
}

private struct StatusCard: View {
    let model: TweenModel
    var body: some View {
        VStack(spacing: 14) {
            if model.state == .starting {
                ProgressView().controlSize(.large)
            } else {
                Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
            }
            Text(model.message)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if model.state == .failed {
                Button("Reconnect") { model.reconnect() }
                    .tweenButtonStyle(prominent: true)
            }
        }
        .padding(28)
        .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
    }
}

extension PanelCard where Accessory == EmptyView {
    init(title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, systemImage: systemImage, accessory: { EmptyView() }, content: content)
    }
}
