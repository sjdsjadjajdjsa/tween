import SwiftUI

/// Tween's settings (⌘,). Everything here is looks and sound: none of it touches the picture's path,
/// so none of it can add delay.
enum SettingKey {
    static let introEnabled = "introEnabled"
    static let introSounds = "introSounds"
    static let appearance = "appearance"
    static let panelStyle = "panelStyle"
    static let accent = "accent"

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
            Features.busyHint: true,
            "realtimePacing": true,
            "adaptivePacing": true,
            introEnabled: true,
            introSounds: true,
            appearance: Appearance.auto.rawValue,
            panelStyle: PanelStyle.glass.rawValue,
            accent: AccentChoice.water.rawValue,
            // The setup CJ landed on after real play: Neural, smooth to 60, low guard.
            "frameGenMethod": "neural",
            "frameGenTarget": "60",
            "saturation": 1.0,
            "vibrance": 0.0,
            "colourPop": 0.0,
            "contrast": 0.0,
            "temperature": 0.0,
            "deband": false,
            "lookPreset": "neutral",
            "motionGuardLevel": "low",
            "stillGuardLevel": "off",
            "instant": true,
            "sharpen": 0.0,
            "volume": 1.0,
            "muted": false,
            "lipSync": true,
            "nightMode": false,
            "nightStrength": "medium",
            "soundLook": "off",
            "dialogueBoost": "off",
            "debandStrength": "medium",
            "lipSyncOffsetMs": 0.0,
            "fillDrops": true,
            "neuralSize": "auto",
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
    /// "Mac busy" in the stats pill when Neural's model runs slow.
    static let busyHint = "featureBusyHint"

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

    /// What the panels actually draw: Solid when picked, and also whenever macOS Reduce Transparency is on,
    /// so the accessibility setting is honoured without anyone having to find Tween's own switch.
    static func isSolid(_ stored: String, reduceTransparency: Bool) -> Bool {
        reduceTransparency || stored == PanelStyle.solid.rawValue
    }
}

/// The accent, picked in Settings → Appearance. Each is muted and deep enough that a switch's white knob stands
/// out on it, so an on switch can't be mistaken for an off one over glass. Water (the clear-water intro's blue)
/// is the default; Mac follows the accent colour chosen in System Settings.
enum AccentChoice: String, CaseIterable, Identifiable {
    case water, sage, sand, rose, graphite, mac
    var id: String { rawValue }
    var title: String { self == .mac ? "Mac accent" : rawValue.capitalized }
    var color: Color {
        switch self {
        case .water: Color(red: 0.20, green: 0.55, blue: 0.76)
        case .sage: Color(red: 0.33, green: 0.58, blue: 0.47)
        case .sand: Color(red: 0.74, green: 0.56, blue: 0.33)
        case .rose: Color(red: 0.76, green: 0.40, blue: 0.50)
        case .graphite: Color(red: 0.44, green: 0.47, blue: 0.52)
        case .mac: Color.accentColor
        }
    }
}

/// Tween's accent. Set on every panel (`.tint` in `tweenPanel`), so switches, segments, Done and the delay chart
/// share it; never on the window, where it filled the bottom bar's plain glass buttons solid blue.
enum Theme {
    static var accent: Color {
        (AccentChoice(rawValue: UserDefaults.standard.string(forKey: SettingKey.accent) ?? "") ?? .water).color
    }
}

struct SettingsCard: View {
    /// Dismisses the card (the Done button and the dimmed area behind it).
    var onClose: () -> Void = {}
    var model: TweenModel

    @AppStorage(SettingKey.introEnabled) private var introEnabled = true
    @AppStorage(SettingKey.introSounds) private var introSounds = true
    @AppStorage(SettingKey.appearance) private var appearance = Appearance.auto.rawValue
    @AppStorage(SettingKey.panelStyle) private var panelStyle = PanelStyle.glass.rawValue
    @AppStorage(SettingKey.accent) private var accent = AccentChoice.water.rawValue
    @AppStorage(Features.compare) private var compareOn = true
    @AppStorage(Features.mini) private var miniOn = true
    @AppStorage(Features.liveText) private var liveTextOn = true
    @AppStorage(Features.shortcuts) private var shortcutsOn = true
    @AppStorage(Features.shareAfter) private var shareAfterOn = true
    @AppStorage(Features.verticalCompare) private var verticalOn = false
    @AppStorage(Features.busyHint) private var busyHintOn = true
    @AppStorage("realtimePacing") private var realtimeOn = true
    @AppStorage("adaptivePacing") private var adaptiveOn = true
    @AppStorage(Features.loopback) private var loopbackOn = true
    @AppStorage(Features.moreButton) private var moreOn = true

    private static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Settings", systemImage: "gearshape.fill")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Spacer()
                Button("Done") { onClose() }.keyboardShortcut(.defaultAction).tweenButtonStyle(prominent: true)
            }

            section("Loading screen", "sparkles") {
                PanelToggle("Play the intro",
                            note: "The liquid animation when Tween opens. The capture card starts underneath it either way.",
                            isOn: $introEnabled)
                PanelSeparator()
                PanelToggle("Intro and tutorial sounds", note: "A soft chord, chimes and a splash, and a bubble on each tutorial button, at Tween's own volume.", isOn: $introSounds)
            }

            section("Appearance", "paintpalette.fill") {
                PanelLine("Theme") {
                    PanelSegments(selection: $appearance, options: Appearance.allCases.map { ($0.title, $0.rawValue) })
                }
                PanelNote("Auto follows your Mac's light or dark mode.")
                PanelSeparator()
                PanelLine("Panels") {
                    PanelSegments(selection: $panelStyle, options: PanelStyle.allCases.map { ($0.title, $0.rawValue) })
                }
                PanelNote("Only the panels change: the picture and its delay stay the same. Solid is used automatically while Reduce Transparency is on in System Settings → Accessibility.")
                PanelSeparator()
                PanelLine("Accent") {
                    HStack(spacing: 8) {
                        ForEach(AccentChoice.allCases) { choice in
                            AccentSwatch(color: choice.color, selected: accent == choice.rawValue) {
                                accent = choice.rawValue
                            }
                            .help(choice.title)
                        }
                    }
                }
                PanelNote("Colours the switches and selections in every panel.")
            }

            section("Features", "switch.2") {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        feature("Compare (⌃⌘C)", $compareOn)
                        feature("Mini window (⌃⌘P)", $miniOn)
                    }
                    GridRow {
                        feature("Live Text (⌃⌘T)", $liveTextOn)
                        feature("Shortcuts app", $shortcutsOn)
                    }
                    GridRow {
                        feature("Share after recording", $shareAfterOn)
                        feature("Loopback delay test", $loopbackOn)
                    }
                    GridRow {
                        feature("Vertical Compare clips", $verticalOn)
                            .help("Record Compare makes a 9:16 video for Shorts and TikTok: the original on top, Neural below.")
                        feature("More button", $moreOn)
                            .help("The bottom bar shows Screenshot, Record, Compare and Mini, with the rest under More. Off puts every button in one row.")
                    }
                    GridRow {
                        feature("Performance status", $busyHintOn)
                            .help("The stats pill shows how Neural is keeping up: green Smooth, yellow Mac busy (near its time limit) or Uneven (frames reaching the screen unevenly), yellow Game dipping (the console itself skipping frames), red Overloaded (smooth frames being missed).")
                        feature("Real-time pacing", $realtimeOn)
                            .help("Tween's drawing thread runs at real-time priority, so each smooth frame is shown on time instead of ~2 ms late.")
                    }
                    GridRow {
                        feature("Adaptive pacing", $adaptiveOn)
                            .help("Smooths capture-card jitter and shows frames earlier when Neural finishes with headroom, keeping 60 fps spacing with lower delay.")
                        Color.clear.frame(height: 1)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                PanelNote("None of these does anything until you use it. Turning one off hides its button and its hotkey.")
            }

            section("Updates", "arrow.triangle.2.circlepath") {
                PanelLine("Version \(Self.version)") {
                    if model.updateAvailable != nil {
                        Button("Download and install") { model.installUpdate() }
                            .tweenButtonStyle(prominent: true)
                            .controlSize(.small)
                            .disabled(model.updateBusy)
                    } else {
                        Button(model.updateBusy ? "Working…" : "Check for Updates") { model.checkForUpdates() }
                            .tweenButtonStyle()
                            .controlSize(.small)
                            .disabled(model.updateBusy)
                    }
                }
                PanelNote(model.updateStatus.isEmpty ? "One check of GitHub when you press it, never in the background." : model.updateStatus)
            }

            PanelGroup {
                PanelLine("Tutorial") {
                    Button("Show") { model.settingsShown = false; model.tutorialShown = true }
                        .tweenButtonStyle()
                        .controlSize(.small)
                }
                PanelNote("A quick tour of where everything is, the one you saw on first launch.")
            }

            // One button and its note; no "Reset" header above a "Reset to defaults" button, which read as two controls.
            PanelGroup {
                Button("Reset to defaults") {
                    introEnabled = true
                    introSounds = true
                    appearance = Appearance.auto.rawValue
                    panelStyle = PanelStyle.glass.rawValue
                    accent = AccentChoice.water.rawValue
                }
                .tweenButtonStyle()
                .controlSize(.small)
                PanelNote("Resets the settings above. Frame generation, the motion guard and sound are untouched.")
            }
        }
        .padding(20)
        .frame(width: 470)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A Features switch: the name on the left, the switch at the right edge of its column, so both columns line up.
    private func feature(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) { Text(title).frame(maxWidth: .infinity, alignment: .leading) }
            .frame(width: 194)
    }

    private func section<C: View>(_ title: String, _ symbol: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.system(.headline, design: .rounded).weight(.semibold))
            PanelGroup { content() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

// MARK: - Panel layout ("B · Grouped", CJ's pick 2026-12-09)
//
// One set of pieces for every panel and Settings, so spacing, type and control sizes match everywhere:
// related controls sit together in a quiet inset group, the name is on the left and the control or value on
// the right, and a control's explanation is the short note right under it.

enum PanelMetrics {
    /// Width of every segmented picker, menu and strength picker on the right of a line.
    static let controlWidth: CGFloat = 180
    /// Space between groups, and between a panel's title and its first group.
    static let groupSpacing: CGFloat = 12
    /// Space between the lines inside a group.
    static let lineSpacing: CGFloat = 10
}

/// A quiet inset block that holds related controls. Works on glass and on the solid look.
struct PanelGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.lineSpacing) { content }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 14, style: .continuous))
    }
}

/// The name on the left, the control on the right. If the two can't fit side by side (a long name, a wide
/// control), the name goes above the control instead of the control spilling out of its group.
struct PanelLine<Control: View>: View {
    let title: String
    @ViewBuilder let control: Control

    init(_ title: String, @ViewBuilder control: () -> Control) {
        self.title = title
        self.control = control()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // Spacing 0 and a 12 pt spacer: the stack's own spacing on both sides of the spacer cost 16 pt,
            // enough to push Method (name 47 + buttons 235 in a 302 pt group) onto two lines.
            HStack(spacing: 0) {
                Text(title).lineLimit(1).fixedSize()
                Spacer(minLength: 12)
                control
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(title).lineLimit(1)
                control.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
}

/// What the control above does, in one or two short lines.
struct PanelNote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A thin line between two controls in the same group.
struct PanelSeparator: View {
    var body: some View { Divider().opacity(0.4) }
}

/// A switch with its name and, under the name, what it does. The switch sits on the right edge.
/// The edge panels pass `help` instead of `note`: the explanation goes in a hover tooltip, so the panels fit
/// a normal window without scrolling.
struct PanelToggle: View {
    let title: String
    let note: String?
    let help: String?
    @Binding var isOn: Bool

    init(_ title: String, note: String? = nil, help: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.note = note
        self.help = help
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note { PanelNote(note) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .help(help ?? "")
    }
}

/// A slider with its name on the left and its value on the right, above it.
struct PanelSlider<Readout: View>: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @ViewBuilder let readout: Readout

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, @ViewBuilder readout: () -> Readout) {
        self.title = title
        self._value = value
        self.range = range
        self.readout = readout()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                readout.monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range) { Text(title) }
                .labelsHidden()
                .controlSize(.small)
        }
    }
}

/// A segmented picker at the shared width.
struct PanelSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(String, Value)]

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options.indices, id: \.self) { Text(options[$0].0).tag(options[$0].1) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        // Its own width, never squeezed: on macOS 26 every segment is as wide as the widest label, so
        // "Lookahead" makes Method ~235 pt. At least the usual width, so the controls still line up.
        .fixedSize()
        .frame(minWidth: PanelMetrics.controlWidth, alignment: .trailing)
    }
}

private struct TweenPanel<S: InsettableShape>: ViewModifier {
    @AppStorage(SettingKey.panelStyle) private var style = PanelStyle.glass.rawValue
    @AppStorage(SettingKey.accent) private var accent = AccentChoice.water.rawValue
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let shape: S
    var tint: Color?
    var interactive = false

    func body(content: Content) -> some View {
        // The accent lives on the panels' own controls (switches, segments, Done), not on the whole window:
        // set on the window it also filled every plain glass button in the bottom bar solid blue.
        let content = content.tint((AccentChoice(rawValue: accent) ?? .water).color)
        if PanelStyle.isSolid(style, reduceTransparency: reduceTransparency) {
            content
                .background(Color(nsColor: .windowBackgroundColor), in: shape)
                .overlay(shape.stroke(Color(nsColor: .separatorColor), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 4)
        } else {
            // .interactive() is Liquid Glass's own pointer response: the specular highlight and slight
            // scale that make a surface feel like glass instead of a blur. Only on surfaces you can act on.
            // A dark tint keeps text readable over bright picture (30 %: at 22 % sunny scenes turned the glass a
            // muddy brown behind the text). Panels are only up while the pointer is on them: no delay cost.
            // the gradient rim (bright top-left, faint bottom-right) is the glass edge catching light.
            let base: Glass = interactive ? .regular.interactive() : .regular
            let glass = base.tint(tint ?? .black.opacity(interactive ? 0.18 : 0.30))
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let prominent: Bool

    func body(content: Content) -> some View {
        switch (PanelStyle.isSolid(style, reduceTransparency: reduceTransparency), prominent) {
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

/// One accent in Settings: a filled dot, ringed when it's the one in use.
private struct AccentSwatch: View {
    let color: Color
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .padding(3)
                .overlay(Circle().strokeBorder(selected ? Color.primary.opacity(0.8) : .clear, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
