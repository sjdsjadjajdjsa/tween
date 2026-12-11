import SwiftUI

@main
struct TweenApp: App {
    @AppStorage(SettingKey.appearance) private var appearance = Appearance.auto.rawValue
    @State private var model = TweenModel()
    @AppStorage(Features.compare) private var compareOn = true
    @AppStorage(Features.liveText) private var liveTextOn = true
    @AppStorage(Features.mini) private var miniOn = true

    init() {
        SettingKey.registerDefaults()
        GitHubNudge.recordLaunch()
    }

    private var current: Appearance { Appearance(rawValue: appearance) ?? .auto }

    var body: some Scene {
        // One window, ever: a capture card can only feed one picture, and a second ContentView would start a
        // second capture of it. `Window` (not `WindowGroup`) has no File → New Window and no ⌘N.
        Window("Tween", id: "main") {
            ContentView(model: model)
                .onAppear { current.apply() }
                .onChange(of: appearance) { current.apply() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1600, height: 900)
        // Opens as a normal window every time: macOS doesn't bring back fullscreen (or anything else) from the
        // last session, including one that crashed.
        .restorationBehavior(.disabled)

        .commands {
            CommandMenu("Play") {
                Button("Settings…") { model.settingsShown = true }
                    .keyboardShortcut(",", modifiers: .command)
                Button("Show Tutorial") { model.settingsShown = false; model.tutorialShown = true }
                Divider()
                Button("Screenshot") { model.takeScreenshot() }
                    .keyboardShortcut("s", modifiers: [.control, .command])
                Button(model.recordingSince == nil ? "Record" : "Stop Recording") { model.toggleClipRecording() }
                    .keyboardShortcut("r", modifiers: [.control, .command])
                Button(model.isComparing ? "Back to Live" : "Compare") { model.toggleCompare() }
                    .keyboardShortcut("c", modifiers: [.control, .command])
                    .disabled(!compareOn && !model.isComparing)
                Button(model.isReadingText ? "Back to Live" : "Live Text") { model.toggleLiveText() }
                    .keyboardShortcut("t", modifiers: [.control, .command])
                    .disabled(!liveTextOn && !model.isReadingText)
                Button(model.isMini ? "Full Size Window" : "Mini Window") { model.toggleMini() }
                    .keyboardShortcut("p", modifiers: [.control, .command])
                    .disabled(!miniOn && !model.isMini)
                Divider()
                Button("Next frame generation method") { model.cycleMethod() }
                    .keyboardShortcut("m", modifiers: [.control, .command])
                Button("Next motion guard level") { model.cycleGuard() }
                    .keyboardShortcut("g", modifiers: [.control, .command])
            }
        }
    }
}
