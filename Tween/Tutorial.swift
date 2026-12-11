import SwiftUI

// MARK: - Tutorial

/// Four steps that show where everything lives: the controls hide at the window's edges, so a new player
/// can't find them by looking. Shown once after the first launch's intro, and again from Settings or the
/// Play menu. A glass card over the picture like Settings; it is only up while someone is reading it.
struct TutorialCard: View {
    var onClose: () -> Void

    @State private var step: Int

    /// Plays itself through, a page every `autoplay` seconds (a trailer take); nil waits for clicks as usual.
    var autoplay: Double?

    init(onClose: @escaping () -> Void, startStep: Int = 0, autoplay: Double? = nil) {
        self.onClose = onClose
        self._step = State(initialValue: startStep)
        self.autoplay = autoplay
    }

    private func next() {
        if isLast {
            sound?.play(.done)
            onClose()
        } else {
            sound?.play(.next(step + 1))
            withAnimation(.smooth(duration: 0.3)) { step += 1 }
        }
    }
    @AppStorage(SettingKey.accent) private var accent = AccentChoice.water.rawValue
    @State private var sound: TutorialSound?

    struct Step {
        let symbol: String
        let title: String
        let text: String
        let lit: Set<WindowDiagram.Area>
    }

    static let steps: [Step] = [
        Step(symbol: "sparkles", title: "Welcome to Tween",
             text: "Tween turns your console's 30 fps games into smooth 60, live from your capture card, and shows you exactly how much delay that costs.",
             lit: [.picture]),
        Step(symbol: "slider.horizontal.3", title: "Frame Gen, on the left",
             text: "Point at the left edge. Neural, aiming for 60, is the recommended setup; Reset at the top brings it back any time.",
             lit: [.leading]),
        Step(symbol: "speaker.wave.2.fill", title: "Sound and Picture, on the right",
             text: "Point at the right edge for volume, lip sync and night mode, and for Looks like Pop or Cinematic, or your own colour.",
             lit: [.trailing]),
        Step(symbol: "rectangle.bottomthird.inset.filled", title: "Everything else",
             text: "The middle of the bottom edge has Screenshot, Record, Compare and More. The top edge shows live stats; click them for the delay graph. Settings is ⌘, and has this tour again.",
             lit: [.bottom, .top]),
    ]

    private var isLast: Bool { step == Self.steps.count - 1 }
    private var tint: Color { (AccentChoice(rawValue: accent) ?? .water).color }

    var body: some View {
        let s = Self.steps[step]
        VStack(spacing: 20) {
            WindowDiagram(lit: s.lit, tint: tint)
                .frame(width: 236, height: 133)
                .animation(.smooth(duration: 0.35), value: step)

            VStack(spacing: 8) {
                Label(s.title, systemImage: s.symbol)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Text(s.text)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            // Same height for every step, so the dots and buttons never move as the text changes.
            .frame(height: 96, alignment: .top)
            .id(step)
            .transition(.opacity.combined(with: .offset(y: 4)))

            StepDots(count: Self.steps.count, current: step, tint: tint)

            HStack {
                if step == 0 {
                    Button("Skip") { sound?.play(.skip); onClose() }
                        .tweenButtonStyle()
                } else {
                    Button("Back") {
                        sound?.play(.back(step - 1))
                        withAnimation(.smooth(duration: 0.3)) { step -= 1 }
                    }
                        .tweenButtonStyle()
                }
                Spacer()
                Button(isLast ? "Get Started" : "Next") { next() }
                .keyboardShortcut(.defaultAction)
                .tweenButtonStyle(prominent: true)
            }
        }
        .padding(24)
        .frame(width: 420)
        .onExitCommand { sound?.play(.skip); onClose() }   // Esc closes the tour on any step
        // The bubbles' engine is up only while the tour is: built as it appears, so the first press is instant.
        .onAppear { if sound == nil && TutorialSound.enabled { sound = TutorialSound(volume: TutorialSound.currentVolume) } }
        .onDisappear { sound?.finish() }
        .task {
            guard let autoplay else { return }
            for _ in 0..<Self.steps.count {
                try? await Task.sleep(for: .seconds(autoplay))
                if Task.isCancelled { return }
                next()
            }
        }
    }
}

/// The step dots: the current one is a wider capsule in the accent, the others small and quiet.
private struct StepDots: View {
    let count: Int
    let current: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? AnyShapeStyle(tint) : AnyShapeStyle(.primary.opacity(0.22)))
                    .frame(width: i == current ? 20 : 7, height: 7)
            }
        }
        .animation(.smooth(duration: 0.3), value: current)
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

/// A small drawing of Tween's window with the part a step talks about lit in the accent.
struct WindowDiagram: View {
    enum Area: Hashable { case picture, leading, trailing, bottom, top }
    let lit: Set<Area>
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(lit.contains(.picture) ? AnyShapeStyle(tint.opacity(0.28)) : AnyShapeStyle(.primary.opacity(0.07)))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.primary.opacity(0.18), lineWidth: 1)
                // Window buttons, so it reads as a Mac window.
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(.primary.opacity(0.25)).frame(width: 5, height: 5) }
                }
                .position(x: 18, y: 10)
                if lit.contains(.picture) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 30, weight: .medium))
                        .foregroundStyle(tint)
                }
                // Where each set of controls appears.
                zone(.leading, width: w * 0.22, height: h * 0.62).position(x: w * 0.14, y: h * 0.52)
                HStack(spacing: 4) {
                    zone(.trailing, width: w * 0.17, height: h * 0.52)
                    zone(.trailing, width: w * 0.17, height: h * 0.52)
                }
                .position(x: w * 0.79, y: h * 0.52)
                zone(.bottom, width: w * 0.42, height: h * 0.09).position(x: w * 0.5, y: h * 0.9)
                zone(.top, width: w * 0.36, height: h * 0.08).position(x: w * 0.5, y: h * 0.09)
            }
        }
        .accessibilityHidden(true)
    }

    private func zone(_ area: Area, width: CGFloat, height: CGFloat) -> some View {
        let on = lit.contains(area)
        return RoundedRectangle(cornerRadius: min(6, height / 2), style: .continuous)
            .fill(on ? AnyShapeStyle(tint) : AnyShapeStyle(.primary.opacity(0.10)))
            .frame(width: width, height: height)
            .shadow(color: on ? tint.opacity(0.5) : .clear, radius: 6)
    }
}

enum Tutorial {
    static let seenKey = "tutorialSeen"
    static var seen: Bool {
        get { UserDefaults.standard.bool(forKey: seenKey) }
        set { UserDefaults.standard.set(newValue, forKey: seenKey) }
    }
}

// MARK: - GitHub notification

/// Now and then, right after a launch, a small notification in the top right says Tween is on GitHub.
/// Never on the first few launches or with the tutorial still to come, at most on about one launch in five,
/// gone by itself after a few seconds, and never again once someone opens it or picks Hide.
enum GitHubNudge {
    static let url = URL(string: "https://github.com/sjdsjadjajdjsa/tween")!
    static let launchesKey = "launchCount"
    static let doneKey = "githubNudgeDone"
    /// Launches before it may first appear, and the chance on each launch after that.
    static let firstLaunch = 4
    static let chance = 0.2

    static func shouldShow(launches: Int, done: Bool, tutorialPending: Bool, roll: Double) -> Bool {
        !done && !tutorialPending && launches >= firstLaunch && roll < chance
    }

    /// Counted once per launch, from the app's start.
    static func recordLaunch() {
        let d = UserDefaults.standard
        d.set(d.integer(forKey: launchesKey) + 1, forKey: launchesKey)
    }

    static func decideForThisLaunch() -> Bool {
        let d = UserDefaults.standard
        return shouldShow(launches: d.integer(forKey: launchesKey), done: d.bool(forKey: doneKey),
                          tutorialPending: !Tutorial.seen, roll: Double.random(in: 0..<1))
    }

    static func markDone() { UserDefaults.standard.set(true, forKey: doneKey) }
}

/// The notification itself: the size and shape of a macOS notification banner, in the panels' glass.
struct GitHubNotice: View {
    var onOpen: () -> Void
    var onHide: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("Tween is on GitHub")
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                Text("Star it or follow along for what's next.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                Button("Open") { onOpen() }
                    .tweenButtonStyle(prominent: true)
                Button("Hide") { onHide() }
                    .tweenButtonStyle()
                    .help("Don't show this again")
            }
            .controlSize(.small)
            .frame(width: 64)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 356)
        .tweenPanel(in: .rect(cornerRadius: 20, style: .continuous))
    }
}
