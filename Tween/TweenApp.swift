import SwiftUI

@main
struct TweenApp: App {
    @AppStorage(SettingKey.appearance) private var appearance = Appearance.auto.rawValue

    init() { SettingKey.registerDefaults() }

    private var scheme: ColorScheme? { (Appearance(rawValue: appearance) ?? .auto).colorScheme }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(scheme)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 720)

        Settings {
            SettingsView()
                .preferredColorScheme(scheme)
        }
    }
}
