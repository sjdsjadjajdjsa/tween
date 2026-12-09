import SwiftUI

@main
struct TweenApp: App {
    @AppStorage(SettingKey.appearance) private var appearance = Appearance.auto.rawValue
    @State private var model = TweenModel()

    init() { SettingKey.registerDefaults() }

    private var scheme: ColorScheme? { (Appearance(rawValue: appearance) ?? .auto).colorScheme }

    var body: some Scene {
        WindowGroup {
            ContentView(model: model)
                .preferredColorScheme(scheme)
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
                Button("Save Replay") { model.saveReplay() }
                    .keyboardShortcut("c", modifiers: [.control, .command])
                Divider()
                Button("Next frame generation method") { model.cycleMethod() }
                    .keyboardShortcut("m", modifiers: [.control, .command])
                Button("Next motion guard level") { model.cycleGuard() }
                    .keyboardShortcut("g", modifiers: [.control, .command])
            }
        }
    }
}
