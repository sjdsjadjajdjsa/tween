import SwiftUI
import AppKit

/// The picture fills the window. Panels hide until the pointer comes near an edge:
/// top = live stats, left = frame generation, right = sound and picture, bottom = quick controls.
struct ContentView: View {
    @Bindable var model: TweenModel
    @State private var openEdge: Edge?
    @State private var idleTask: Task<Void, Never>?
    @State private var introDone = !UserDefaults.standard.bool(forKey: SettingKey.introEnabled)
    @State private var introSound: IntroSound?
    @State private var diagnosticsShown = false
    @State private var miniHover = false
    @State private var moreShown = false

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
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                }
                .padding(.top, model.isMini ? 8 : 14)

                // The full window's panels; the mini window has its own small bar instead.
                if !model.isMini {
                    HStack {
                        if openEdge == .leading {
                            FrameGenPanel(model: model)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        Spacer()
                    }
                    .padding(.leading, 14)

                    HStack {
                        Spacer()
                        if openEdge == .trailing {
                            VStack(spacing: 14) {
                                SoundPanel(model: model)
                                PicturePanel(model: model)
                            }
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
                    openEdge = nil
                    miniHover = false
                }
            }
        }
        .ignoresSafeArea()
        .animation(.spring(duration: 0.35, bounce: 0.15), value: openEdge)
        .animation(.easeInOut(duration: 0.25), value: model.toast)
        .onChange(of: openEdge) { if openEdge != .bottom { moreShown = false } }
        .animation(.easeInOut(duration: 0.25), value: model.shareableClip)
        .animation(.spring(duration: 0.35, bounce: 0.15), value: model.recordingSince)
        .frame(minWidth: model.isMini ? MiniWindow.minWidth : 720, minHeight: model.isMini ? MiniWindow.minHeight : 405)
        .onChange(of: model.isMini) {
            openEdge = nil
            miniHover = false
            diagnosticsShown = false
        }
        .animation(.spring(duration: 0.35, bounce: 0.15), value: diagnosticsShown)
        .onAppear {
            if !introDone && UserDefaults.standard.bool(forKey: SettingKey.introSounds) {
                introSound = IntroSound(volume: model.muted ? 0 : Float(min(1, model.volume)))
                introSound?.play(.gather)
            }
            model.start()
        }
        .onChange(of: model.volume) { introSound?.setVolume(model.muted ? 0 : Float(min(1, model.volume))) }
        .onChange(of: model.muted) { introSound?.setVolume(model.muted ? 0 : Float(min(1, model.volume))) }
    }

    /// Opens the panel for the edge the pointer is near, keeps it open while the pointer is on it,
    /// and hides the pointer after a moment of stillness in the middle of the picture.
    private func pointerMoved(to p: CGPoint, in size: CGSize) {
        guard introDone else { return }
        // Mini: one small set of buttons while the pointer is on the window, and the pointer never hides
        // (it is usually on its way to another app).
        if model.isMini { if !miniHover { miniHover = true }; return }
        if diagnosticsShown || model.settingsShown { if openEdge != nil { openEdge = nil }; return }
        let reach: CGFloat = 64
        var edge: Edge?
        if let current = openEdge, isOnPanel(p, current, size) {
            edge = current
        } else if p.y < reach {
            edge = .top
        } else if p.y > size.height - reach {
            edge = .bottom
        } else if p.x < reach {
            edge = .leading
        } else if p.x > size.width - reach {
            edge = .trailing
        }
        if edge != openEdge { openEdge = edge }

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
            SettingsCard(onClose: { model.settingsShown = false }, model: model)
                .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
                .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
    }

    /// The delay graph, floating over the picture like the other panels.
    private var diagnosticsCard: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { diagnosticsShown = false }
                .transition(.opacity)
            DiagnosticsPanel(model: model) { diagnosticsShown = false }
                .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
                .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .zIndex(3)
    }

    private func isOnPanel(_ p: CGPoint, _ edge: Edge, _ size: CGSize) -> Bool {
        switch edge {
        case .top: return p.y < 96
        // With More open, its panel (six rows) sits above the bar.
        case .bottom: return p.y > size.height - (moreShown ? 400 : 110)
        case .leading: return p.x < 360
        case .trailing: return p.x > size.width - 340
        }
    }
}

// MARK: - Top: live stats

private struct StatsPill: View {
    let model: TweenModel
    var onOpen: () -> Void = {}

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

private struct FrameGenPanel: View {
    @Bindable var model: TweenModel

    private var on: Bool { model.frameGenMethod != "off" }

    var body: some View {
        PanelCard(title: "Frame Gen", systemImage: "sparkles") {
            VStack(alignment: .leading, spacing: 14) {
                LabeledRow("Method") {
                    Picker("", selection: $model.frameGenMethod) {
                        Text("Off").tag("off")
                        Text("Neural").tag("neural")
                        Text("Lookahead").tag("lookahead")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                LabeledRow("Target") {
                    Picker("", selection: $model.frameGenTarget) {
                        Text("60").tag("60")
                        Text("90 beta").tag("90")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(!on)
                }
                // What the method and target do, right under them.
                Group {
                    if !model.frameGenStatus.isEmpty {
                        Label(model.frameGenStatus, systemImage: model.frameGenStatus == "Warming up…" ? "hourglass" : "exclamationmark.triangle")
                    } else if model.frameGenMethod == "lookahead" {
                        Text("Experimental: ~5 ms instead of ~37, by predicting the next picture. The HUD and fast characters can smear; Neural is cleaner.")
                    } else if on {
                        Text(model.frameGenTarget == "90"
                         ? "Beta, best effort: about 75 fps on a calm scene, and about 4 ms more delay. Does nothing on a 60 fps game."
                         : "Smooths 30 fps games to 60. 60 fps games are left alone. Adds about one game frame of delay.")
                    } else {
                        Text("Neural uses Apple's frame interpolation model to add a new frame between every two real ones.")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                LabeledRow("Motion guard") {
                    Picker("", selection: $model.motionGuardLevel) {
                        Text("Off").tag("off")
                        Text("Gentle").tag("gentle")
                        Text("Strong").tag("strong")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(model.frameGenMethod != "neural")
                    .help("In very fast camera turns, thin details like hair can glitch in the new frame. The guard skips it there. Gentle: only really fast spins. Strong: fast turns too. No extra delay either way.")
                }
                Text("Skips the new frame in the fastest turns, where thin detail can glitch.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $model.fillDrops) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Smooth frame drops")
                        Text("For games that dip below 30: fills a dropped frame's longer gap instead of leaving a hole.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .disabled(model.frameGenMethod != "neural" || model.frameGenTarget != "60")
            }
            // Switching method or target changes how much explaining there is; grow into it instead of jumping.
            .animation(.smooth(duration: 0.28), value: model.frameGenMethod)
            .animation(.smooth(duration: 0.28), value: model.frameGenTarget)
            .animation(.smooth(duration: 0.2), value: on)

            Divider().padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Sharpen")
                    Spacer()
                    Text(model.sharpen < 0.005 ? "Off" : "\(Int((model.sharpen * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $model.sharpen, in: 0...1) {
                    Text("Sharpen")
                }
                .labelsHidden()
                Text("Edge definition, brightness only, four taps in the display shader. No extra frame, no delay.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().padding(.vertical, 4)

            Toggle(isOn: $model.instant) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Instant")
                    Text("Shows each frame the moment it's ready. Lowest delay; a thin tear line can appear in fast motion.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
        }
    }
}

// MARK: - Right: picture and sound

/// Colour controls for the picture. Every value is applied inside the draw that already happens, so nothing
/// here can add a frame or a millisecond.
private struct PicturePanel: View {
    @Bindable var model: TweenModel

    private var offTarget: Bool {
        abs(model.saturation - 1) < 0.001 && abs(model.vibrance) < 0.001
            && abs(model.contrast) < 0.001 && abs(model.temperature) < 0.001
    }

    var body: some View {
        PanelCard(title: "Picture", systemImage: "paintpalette.fill") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Look").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $model.lookPreset) {
                        Text("Neutral").tag("neutral")
                        Text("Vivid").tag("vivid")
                        Text("Cinematic").tag("cinematic")
                        Text("Warm").tag("warm")
                        if model.lookPreset == "custom" { Text("Custom").tag("custom") }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                    .help("Colour, sharpening and deband in one click. Moving a slider switches to Custom.")
                }
                slider("Saturation", value: $model.saturation, range: 0...2, readout: "\(Int((model.saturation * 100).rounded()))%")
                slider("Vibrance", value: $model.vibrance, range: -1...1, readout: signed(model.vibrance))
                slider("Contrast", value: $model.contrast, range: -1...1, readout: signed(model.contrast))
                slider("Warmth", value: $model.temperature, range: -1...1, readout: signed(model.temperature))
                Toggle("Deband", isOn: $model.deband)
                    .toggleStyle(.switch)
                    .help("Breaks up the banding that 8-bit gradients show in skies and fog. One least-significant bit of noise, invisible on its own.")
                if model.deband {
                    strengthPicker("Strength", selection: $model.debandStrength)
                        .help("How much noise breaks up the bands: half a bit, one bit (the original), or one and a half.")
                }
                HStack {
                    Button("Reset") {
                        model.saturation = 1
                        model.vibrance = 0
                        model.contrast = 0
                        model.temperature = 0
                    }
                    .tweenButtonStyle()
                    .disabled(offTarget)
                    Spacer()
                    Text(offTarget ? "Neutral" : "Graded")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("Brighter colour without touching the delay: this runs in the same shader that draws the picture.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func signed(_ value: Double) -> String {
        let percent = Int((value * 100).rounded())
        return percent > 0 ? "+\(percent)" : "\(percent)"
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, readout: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Text(readout).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range).controlSize(.small)
        }
    }
}

private struct SoundPanel: View {
    @Bindable var model: TweenModel

    private var lipSyncReadout: String {
        let ms = Int(model.lipSyncOffsetMs.rounded())
        return ms == 0 ? "Auto" : ms > 0 ? "+\(ms) ms" : "\(ms) ms"
    }

    var body: some View {
        PanelCard(title: "Sound", systemImage: "speaker.wave.2.fill") {
            VStack(alignment: .leading, spacing: 14) {
                if model.hasAudio {
                    HStack(spacing: 10) {
                        Button {
                            model.muted.toggle()
                        } label: {
                            Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.fill")
                                .frame(width: 18)
                        }
                        .tweenButtonStyle()
                        // Past 100 % is boost; peaks are rounded off rather than clipped.
                        Slider(value: $model.volume, in: 0...2)
                            .disabled(model.muted)
                        Text("\(Int((model.volume * 100).rounded()))%")
                            .monospacedDigit()
                            .frame(width: 42, alignment: .trailing)
                            .foregroundStyle(model.volume > 1.005 ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .help("Above 100 % the sound is boosted; loud peaks are rounded off instead of crackling.")
                    }
                    Toggle(isOn: $model.lipSync) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lip sync")
                            Text(model.lipSync && model.lipSyncHoldMs >= 0.5
                                 ? "Sound held back \(Int(model.lipSyncHoldMs.rounded())) ms to match the picture."
                                 : "Holds the sound back by frame generation's picture delay.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .toggleStyle(.switch)
                    if model.lipSync {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text("Fine-tune").font(.footnote).foregroundStyle(.secondary)
                                Spacer()
                                Button(lipSyncReadout) { model.lipSyncOffsetMs = 0 }
                                    .buttonStyle(.plain)
                                    .font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                                    .help("Click to go back to Auto.")
                            }
                            // No `step:`: on macOS that draws tick marks under the slider. Whole ms are kept by rounding.
                            Slider(value: Binding(get: { model.lipSyncOffsetMs },
                                                  set: { model.lipSyncOffsetMs = $0.rounded() }),
                                   in: -40...40)
                        }
                        .help("On top of Auto. Right holds the sound longer (a TV or soundbar that delays the picture), left lets it out sooner.")
                    }
                    Toggle(isOn: $model.nightMode) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Night mode")
                            Text("Explosions come down, voices come up.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    if model.nightMode {
                        strengthPicker("Strength", selection: $model.nightStrength)
                            .help("Low: a light touch. Medium: explosions ~12 dB down, voices 8 up. High: the most even.")
                    }
                    Text("From \(model.deviceName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                } else {
                    Text("No sound is coming from the capture card. Check the microphone permission for Tween in System Settings → Privacy & Security.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Low / Medium / High, for a feature that is switched on.
private func strengthPicker(_ title: String, selection: Binding<String>) -> some View {
    HStack {
        Text(title).font(.footnote).foregroundStyle(.secondary)
        Spacer(minLength: 12)
        Picker(title, selection: selection) {
            Text("Low").tag("low")
            Text("Medium").tag("medium")
            Text("High").tag("high")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 190)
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
                .labelStyle(.titleAndIcon)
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

private struct PanelCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    /// Panels have a fixed width: when the width came from the content, the card reflowed for a frame
    /// as the pointer brought it in (it looked like it shrank before it settled).
    static var width: CGFloat { 340 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: systemImage)
                .font(.system(.title3, design: .rounded).weight(.semibold))
            content
        }
        .padding(20)
        .frame(width: Self.width, alignment: .leading)
        .tweenPanel(in: .rect(cornerRadius: 26, style: .continuous))
    }
}

private struct LabeledRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            content
        }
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
