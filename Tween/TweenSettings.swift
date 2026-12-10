import SwiftUI

/// Tween's settings (⌘,). Everything here is looks and sound: none of it touches the picture's path,
/// so none of it can add delay.
enum SettingKey {
    static let introEnabled = "introEnabled"
    static let introSounds = "introSounds"
    static let appearance = "appearance"
    static let panelStyle = "panelStyle"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Features.compare: true,
            Features.mini: true,
            Features.liveText: true,
            Features.shortcuts: true,
            Features.shareAfter: true,
            Features.verticalCompare: false,
            Features.loopback: true,
            Features.moreButton: true,
            introEnabled: true,
            introSounds: true,
            appearance: Appearance.auto.rawValue,
            panelStyle: PanelStyle.glass.rawValue,
            // The setup CJ landed on after real play: Neural, smooth to 60, gentle guard.
            "frameGenMethod": "neural",
            "frameGenTarget": "60",
            "saturation": 1.0,
            "vibrance": 0.0,
            "contrast": 0.0,
            "temperature": 0.0,
            "deband": false,
            "lookPreset": "neutral",
            "motionGuardLevel": "gentle",
            "instant": true,
            "sharpen": 0.0,
            "volume": 1.0,
            "muted": false,
            "lipSync": true,
            "nightMode": false,
            "nightStrength": "medium",
            "debandStrength": "medium",
            "lipSyncOffsetMs": 0.0,
            "fillDrops": true,
        ])
    }
}

/// One switch per optional feature, in Settings → Features. Off hides the feature's buttons and makes its
/// hotkey and Shortcut do nothing, so anything that turns out to cost something can be switched off on its own.
/// None of them does any work until it is used.
enum Features {
    static let compare = "featureCompare"
    static let mini = "featureMini"
    static let liveText = "featureLiveText"
    static let shortcuts = "featureShortcuts"
    static let shareAfter = "featureShareAfter"
    /// Not an on/off for a button: Record Compare makes a 9:16 clip instead of a 16:9 one.
    static let verticalCompare = "featureVerticalCompare"
    static let loopback = "featureLoopback"
    /// The bottom bar keeps four buttons and tucks the rest behind More; off puts every button in one row.
    static let moreButton = "featureMoreButton"

    static func isOn(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
}

enum Appearance: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    /// nil follows the Mac's own light/dark setting.
    var nsAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    /// Set on the app itself, not through `.preferredColorScheme`: SwiftUI on macOS does not clear that
    /// override when it goes back to nil, so Auto stayed stuck on whatever was picked last. Assigning nil
    /// to `NSApp.appearance` removes the override and the app follows the Mac again, live.
    @MainActor func apply() { NSApp.appearance = nsAppearance }
}

enum PanelStyle: String, CaseIterable, Identifiable {
    case glass, solid
    var id: String { rawValue }
    var title: String { self == .glass ? "Liquid Glass" : "Solid" }
}

struct SettingsCard: View {
    /// Dismisses the card (the Done button and the dimmed area behind it).
    var onClose: () -> Void = {}
    var model: TweenModel

    @AppStorage(SettingKey.introEnabled) private var introEnabled = true
    @AppStorage(SettingKey.introSounds) private var introSounds = true
    @AppStorage(SettingKey.appearance) private var appearance = Appearance.auto.rawValue
    @AppStorage(SettingKey.panelStyle) private var panelStyle = PanelStyle.glass.rawValue
    @AppStorage(Features.compare) private var compareOn = true
    @AppStorage(Features.mini) private var miniOn = true
    @AppStorage(Features.liveText) private var liveTextOn = true
    @AppStorage(Features.shortcuts) private var shortcutsOn = true
    @AppStorage(Features.shareAfter) private var shareAfterOn = true
    @AppStorage(Features.verticalCompare) private var verticalOn = false
    @AppStorage(Features.loopback) private var loopbackOn = true
    @AppStorage(Features.moreButton) private var moreOn = true

    private static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Label("Settings", systemImage: "gearshape.fill")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Spacer()
                Button("Done") { onClose() }.keyboardShortcut(.defaultAction).tweenButtonStyle(prominent: true)
            }

            section("Loading screen", "sparkles") {
                Toggle("Play the intro", isOn: $introEnabled)
                    .toggleStyle(.switch)
                Toggle("Intro sounds", isOn: $introSounds)
                    .toggleStyle(.switch)
                    .disabled(!introEnabled)
                note("The liquid animation when Tween opens. The capture card starts underneath it either way.")
            }

            section("Appearance", "paintpalette.fill") {
                HStack {
                    Text("Theme")
                    Spacer(minLength: 16)
                    Picker("Theme", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
                HStack {
                    Text("Panels")
                    Spacer(minLength: 16)
                    Picker("Panels", selection: $panelStyle) {
                        ForEach(PanelStyle.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
                note("Auto follows your Mac's light or dark mode. These only change the panels: the picture and its delay stay the same.")
            }

            section("Features", "switch.2") {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Toggle("Compare (⌃⌘C)", isOn: $compareOn)
                        Toggle("Mini window (⌃⌘P)", isOn: $miniOn)
                    }
                    GridRow {
                        Toggle("Live Text (⌃⌘T)", isOn: $liveTextOn)
                        Toggle("Shortcuts app", isOn: $shortcutsOn)
                    }
                    GridRow {
                        Toggle("Share after recording", isOn: $shareAfterOn)
                        Toggle("Loopback delay test", isOn: $loopbackOn)
                    }
                    GridRow {
                        Toggle("Vertical Compare clips", isOn: $verticalOn)
                            .help("Record Compare makes a 9:16 video for Shorts and TikTok: the original on top, Neural below.")
                        Toggle("More button", isOn: $moreOn)
                            .help("The bottom bar shows Screenshot, Record, Compare and Mini, with the rest under More. Off puts every button in one row.")
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                note("None of these does anything until you use it. Turning one off hides its button and its hotkey.")
            }

            section("Updates", "arrow.triangle.2.circlepath") {
                HStack {
                    Text("Version \(Self.version)")
                    Spacer(minLength: 16)
                    Button(model.updateBusy ? "Working…" : "Check for Updates") { model.checkForUpdates() }
                        .tweenButtonStyle()
                        .disabled(model.updateBusy)
                }
                if model.updateAvailable != nil {
                    HStack {
                        Button("Download and install") { model.installUpdate() }
                            .tweenButtonStyle(prominent: true)
                            .disabled(model.updateBusy)
                        Spacer()
                    }
                }
                if !model.updateStatus.isEmpty { note(model.updateStatus) }
            }

            // No "Reset" header above a "Reset to defaults" button: two labels for one control read as two
            // controls. A divider and the footnote say what it does.
            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("Reset to defaults") {
                        introEnabled = true
                        introSounds = true
                        appearance = Appearance.auto.rawValue
                        panelStyle = PanelStyle.glass.rawValue
                    }
                    .tweenButtonStyle()
                    Spacer()
                }
                note("Resets these settings. Frame generation, the motion guard and sound are untouched.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(22)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func section<C: View>(_ title: String, _ symbol: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(.headline, design: .rounded).weight(.semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Panel look, following the Panels setting

extension View {
    /// Liquid Glass, or a solid card, in the given shape. A tint darkens the glass for big cards
    /// that sit over bright picture.
    func tweenPanel<S: InsettableShape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(TweenPanel(shape: shape, tint: tint, interactive: interactive))
    }

    /// Glass buttons, or ordinary bordered ones for the solid look.
    func tweenButtonStyle(prominent: Bool = false) -> some View { modifier(TweenButton(prominent: prominent)) }
}

private struct TweenPanel<S: InsettableShape>: ViewModifier {
    @AppStorage(SettingKey.panelStyle) private var style = PanelStyle.glass.rawValue
    let shape: S
    var tint: Color?
    var interactive = false

    func body(content: Content) -> some View {
        if style == PanelStyle.solid.rawValue {
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
        } else {
            // .interactive() is Liquid Glass's own pointer response: the specular highlight and slight
            // scale that make a surface feel like glass instead of a blur. Only on surfaces you can act on.
            // A light dark tint keeps text readable over bright picture without turning the glass milky;
            // the gradient rim (bright top-left, faint bottom-right) is the glass edge catching light.
            let base: Glass = interactive ? .regular.interactive() : .regular
            let glass = base.tint(tint ?? .black.opacity(interactive ? 0.18 : 0.22))
            content
                .glassEffect(glass, in: shape)
                .overlay(shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.08), .white.opacity(0), .white.opacity(0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: interactive ? 12 : 22, y: interactive ? 5 : 10)
        }
    }
}

private struct TweenButton: ViewModifier {
    @AppStorage(SettingKey.panelStyle) private var style = PanelStyle.glass.rawValue
    let prominent: Bool

    func body(content: Content) -> some View {
        switch (style == PanelStyle.solid.rawValue, prominent) {
        case (true, true): content.buttonStyle(.borderedProminent)
        case (true, false): content.buttonStyle(.bordered)
        case (false, true): content.buttonStyle(.glassProminent)
        case (false, false): content.buttonStyle(.glass)
        }
    }
}

extension Date {
    /// "2026-12-08 at 16.44.01" in the Mac's own time zone, for file names (":" isn't allowed in Finder).
    static func fileStamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f.string(from: Date())
    }
}
