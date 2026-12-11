import SwiftUI
import Charts
import Combine

/// Live delay graph and where each generated frame's time goes. Read-only: nothing here is on the
/// picture's path, so opening it can't add delay.
struct DiagnosticsPanel: View {
    let model: TweenModel
    let onClose: () -> Void
    @State private var samples: [FrameStats.Sample] = []
    @AppStorage(Features.loopback) private var loopbackOn = true
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: PanelMetrics.groupSpacing) {
            HStack {
                Label("Diagnostics", systemImage: "chart.xyaxis.line")
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                Spacer()
                Button("Done") { onClose() }.keyboardShortcut(.defaultAction).tweenButtonStyle(prominent: true)
            }

            PanelGroup {
                HStack(spacing: 26) {
                    figure("Mac delay", model.latencyMs > 0 ? String(format: "%.1f ms", model.latencyMs) : "—")
                    figure("Game", "\(Int(model.gameFPS.rounded())) fps")
                    figure("Shown", model.generatedFPS > 0 ? "\(Int((model.gameFPS + model.generatedFPS).rounded())) fps" : "—")
                    figure("Signal", "\(Int(model.signalHz.rounded())) Hz")
                    figure("Quality", model.qualityDb.map { String(format: "%.1f dB", $0) } ?? "—")
                }
                PanelNote(modeLine)
            }

            PanelGroup {
                Text("Mac delay, last two minutes (ms)")
                chart
                PanelNote("From the frame reaching your Mac to it being on screen. The capture card's own delay can't be seen by software.")
            }

            PanelGroup {
                if model.genAverages.samples > 0 {
                    breakdown(model.genAverages)
                } else {
                    PanelNote("Turn on frame generation to see where each generated frame's time goes.")
                }
            }

            if model.frameGenMethod == "neural" || loopbackOn {
                PanelGroup {
                    if model.frameGenMethod == "neural" {
                        PanelLine("Frame quality") {
                            Button("Measure") { model.measureFrameQuality() }
                                .tweenButtonStyle()
                                .controlSize(.small)
                                .disabled(model.qualityText == "Measuring…")
                        }
                        PanelNote(model.qualityText.isEmpty
                                  ? "Takes a real frame the model never saw, rebuilds it, and scores the rebuild against the original (PSNR). Pauses generation for a second."
                                  : model.qualityText)
                    }
                    if model.frameGenMethod == "neural" && loopbackOn { PanelSeparator() }
                    if loopbackOn {
                        PanelLine("Loopback test") {
                            Button("Run") { model.runLoopbackTest() }
                                .tweenButtonStyle()
                                .controlSize(.small)
                                .disabled(model.loopbackText == "Testing…")
                        }
                        PanelNote(model.loopbackText.isEmpty
                                  ? "Plug the Mac's HDMI out into the capture card. The window flashes black and white once a second for 6 s, and Tween times each flash coming back."
                                  : model.loopbackText)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { samples = model.delayHistory() }
        .onReceive(tick) { _ in samples = model.delayHistory() }
    }

    /// What is switched on, so the numbers can be read in context.
    private var modeLine: String {
        var parts: [String] = []
        switch model.frameGenMethod {
        case "neural":
            parts.append("Neural, aiming for \(model.frameGenTarget) fps")
            parts.append("guard \(model.motionGuardLevel)")
            if model.stillGuardLevel != "off" { parts.append("still \(model.stillGuardLevel)") }
        case "lookahead":
            parts.append("Lookahead (experimental)")
        default:
            parts.append("Frame generation off")
        }
        parts.append(model.instant ? "Instant" : "vsync")
        return parts.joined(separator: " · ")
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(.body, design: .rounded).weight(.semibold)).monospacedDigit()
        }
    }

    @ViewBuilder
    private var chart: some View {
        let shown = Array(samples.suffix(480))   // two minutes at four readings a second
        let now = shown.last?.time ?? 0
        Chart {
            ForEach(shown) { s in
                AreaMark(x: .value("Seconds", s.time - now), y: .value("Delay", s.latencyMs))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.28), Theme.accent.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Seconds", s.time - now), y: .value("Delay", s.latencyMs))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(Theme.accent)
            }
            RuleMark(y: .value("Average", mean(shown)))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(.secondary)
        }
        .chartXAxis {
            AxisMarks(values: [-120.0, -90.0, -60.0, -30.0, 0.0]) { value in
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(seconds == 0 ? "now" : "\(Int(-seconds)) s")
                    }
                }
            }
        }
        .chartYAxis { AxisMarks(position: .leading) }
        .chartYScale(domain: 0...max(40, (shown.map(\.latencyMs).max() ?? 0) * 1.15))
        .frame(height: 170)
        .overlay {
            if shown.count < 4 {
                Text("Collecting…").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func mean(_ list: [FrameStats.Sample]) -> Double {
        let values = list.map(\.latencyMs).filter { $0 > 0 }
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }

    private func breakdown(_ a: GenLog.Averages) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Where the last two seconds went")
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 5) {
                // Lookahead has no model call to time (its motion field runs beside the real frame).
                if a.proc.isFinite { row("Neural frame", a.proc) }
                row("Queue (frame waited)", a.queue)
                row("Holding for even pacing", a.sleep)
                if a.est.isFinite && a.est > 0.05 { row("Motion guard estimate", a.est) }
                row("Drawable", a.drawable)
                row("Commit → screen", a.present)
                Divider()
                row("Total, arrival → screen", a.total, bold: true)
            }
        }
    }

    private func row(_ label: String, _ ms: Double, bold: Bool = false) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(bold ? .primary : .secondary)
                .gridColumnAlignment(.leading)
            Text(String(format: "%.1f ms", ms))
                .monospacedDigit()
                .fontWeight(bold ? .semibold : .regular)
                .gridColumnAlignment(.trailing)
        }
    }
}
