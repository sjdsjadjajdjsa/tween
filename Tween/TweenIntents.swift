import AppIntents

/// Shortcuts, Siri and Stream Deck (through its Shortcuts action): Tween's own actions as App Intents.
/// Each one does exactly what its button or hotkey does, in the running app. Nothing runs until one is
/// called, and Settings → Features → Shortcuts app switches them all off.
enum TweenControl {
    /// The app's model, set when it is made. Weak: the app owns it.
    static weak var model: TweenModel?
}

enum TweenIntentError: Error, CustomLocalizedStringResourceConvertible {
    case off, notRunning

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .off: "Shortcuts are turned off in Tween's Settings → Features."
        case .notRunning: "Tween isn't showing a picture yet."
        }
    }
}

/// Runs `body` on the app's model, or says why it can't.
@MainActor private func withTween(_ body: (TweenModel) -> Void) throws {
    guard Features.isOn(Features.shortcuts) else { throw TweenIntentError.off }
    guard let model = TweenControl.model else { throw TweenIntentError.notRunning }
    body(model)
}

struct ScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Take a Tween Screenshot"
    static let description = IntentDescription("Saves the current frame to Pictures → Tween.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.takeScreenshot() }
        return .result()
    }
}

struct RecordIntent: AppIntent {
    static let title: LocalizedStringResource = "Start or Stop Tween Recording"
    static let description = IntentDescription("Records the picture as shown, or stops the recording that's running.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.toggleClipRecording() }
        return .result()
    }
}

struct RecordCompareIntent: AppIntent {
    static let title: LocalizedStringResource = "Start or Stop Tween Record Compare"
    static let description = IntentDescription("Records the original and Neural side by side, or stops it.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.toggleCompareRecording() }
        return .result()
    }
}

enum FrameGenChoice: String, AppEnum {
    case off, neural, lookahead
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Frame Generation"
    static let caseDisplayRepresentations: [FrameGenChoice: DisplayRepresentation] = [
        .off: "Off", .neural: "Neural", .lookahead: "Lookahead",
    ]
}

struct SetMethodIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Tween Frame Generation"
    static let description = IntentDescription("Switches frame generation to Off, Neural or Lookahead.")
    @Parameter(title: "Method") var method: FrameGenChoice
    static var parameterSummary: some ParameterSummary { Summary("Set frame generation to \(\.$method)") }

    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.frameGenMethod = method.rawValue }
        return .result()
    }
}

struct NextMethodIntent: AppIntent {
    static let title: LocalizedStringResource = "Next Tween Frame Generation Method"
    static let description = IntentDescription("Off → Neural → Lookahead → Off, like ⌃⌘M.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.cycleMethod() }
        return .result()
    }
}

struct MiniWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Tween Mini Window"
    static let description = IntentDescription("Shrinks Tween to a small always-on-top window, or brings it back.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.toggleMini() }
        return .result()
    }
}

struct CompareIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Tween Compare"
    static let description = IntentDescription("Freezes the picture with a real | generated divider, or goes back to live.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.toggleCompare() }
        return .result()
    }
}

struct LiveTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Tween Live Text"
    static let description = IntentDescription("Freezes the picture so its text can be selected, or goes back to live.")
    @MainActor func perform() async throws -> some IntentResult {
        try withTween { $0.toggleLiveText() }
        return .result()
    }
}

/// Ready-made shortcuts, so the actions show up in Shortcuts and Spotlight without building anything.
struct TweenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ScreenshotIntent(), phrases: ["Take a screenshot in \(.applicationName)"],
                    shortTitle: "Screenshot", systemImageName: "camera")
        AppShortcut(intent: RecordIntent(), phrases: ["Record in \(.applicationName)"],
                    shortTitle: "Record", systemImageName: "record.circle")
        AppShortcut(intent: RecordCompareIntent(), phrases: ["Record compare in \(.applicationName)"],
                    shortTitle: "Record Compare", systemImageName: "rectangle.split.2x1")
        AppShortcut(intent: NextMethodIntent(), phrases: ["Next method in \(.applicationName)"],
                    shortTitle: "Next Method", systemImageName: "sparkles")
        AppShortcut(intent: MiniWindowIntent(), phrases: ["Mini window in \(.applicationName)"],
                    shortTitle: "Mini Window", systemImageName: "pip.enter")
        AppShortcut(intent: CompareIntent(), phrases: ["Compare in \(.applicationName)"],
                    shortTitle: "Compare", systemImageName: "slider.horizontal.below.rectangle")
        AppShortcut(intent: LiveTextIntent(), phrases: ["Live Text in \(.applicationName)"],
                    shortTitle: "Live Text", systemImageName: "text.viewfinder")
    }
}
