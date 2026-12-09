import SwiftUI

@main
struct TweenApp: App {
    @AppStorage(SettingKey.appearance) private var appearance = Appearance.auto.rawValue
    @State private var model = TweenModel()

    init() { SettingKey.registerDefaults() }

    private var current: Appearance { Appearance(rawValue: appearance) ?? .auto }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .onAppear { current.apply() }
                .onChange(of: appearance) { current.apply() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)

        .commands {
            CommandMenu("Play") {
                Button("Settings…") { model.settingsShown = true }
                    .keyboardShortcut(",", modifiers: .command)
                Divider()
                Button("Screenshot") { model.takeScreenshot() }
                    .keyboardShortcut("s", modifiers: [.control, .command])
                Button(model.recordingSince == nil ? "Record" : "Stop Recording") { model.toggleClipRecording() }
                    .keyboardShortcut("r", modifiers: [.control, .command])
                Button(model.isComparing ? "Back to Live" : "Compare") { model.toggleCompare() }
                    .keyboardShortcut("c", modifiers: [.control, .command])
                Button(model.isMini ? "Full Size Window" : "Mini Window") { model.toggleMini() }
                    .keyboardShortcut("p", modifiers: [.control, .command])
                Divider()
                Button("Next frame generation method") { model.cycleMethod() }
                    .keyboardShortcut("m", modifiers: [.control, .command])
                Button("Next motion guard level") { model.cycleGuard() }
                    .keyboardShortcut("g", modifiers: [.control, .command])
            }
        }
    }
}
