import SwiftUI
import VisionKit

/// macOS's own Live Text over the frozen picture: select, copy, look up or translate any text in the frame.
/// The analysis runs once, on the still, when it appears; nothing here exists while the picture is live.
struct LiveTextView: NSViewRepresentable {
    let image: CGImage
    /// Called once the frame has been read: true if it has any text.
    let found: (Bool) -> Void

    func makeNSView(context: Context) -> ImageAnalysisOverlayView {
        let overlay = ImageAnalysisOverlayView()
        overlay.delegate = context.coordinator
        overlay.preferredInteractionTypes = .automatic
        context.coordinator.read(image, into: overlay)
        return overlay
    }

    func updateNSView(_ overlay: ImageAnalysisOverlayView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(found: found) }

    final class Coordinator: NSObject, ImageAnalysisOverlayViewDelegate {
        let found: (Bool) -> Void
        private var task: Task<Void, Never>?

        init(found: @escaping (Bool) -> Void) { self.found = found }
        deinit { task?.cancel() }

        func read(_ image: CGImage, into overlay: ImageAnalysisOverlayView) {
            guard ImageAnalyzer.isSupported else { found(false); return }
            task = Task { @MainActor [weak overlay, found] in
                let analyzer = ImageAnalyzer()
                let analysis = try? await analyzer.analyze(image, orientation: .up,
                                                           configuration: ImageAnalyzer.Configuration([.text]))
                guard !Task.isCancelled, let overlay else { return }
                overlay.analysis = analysis
                // Light up what can be selected, so it's obvious where the text is.
                overlay.selectableItemsHighlighted = true
                found(analysis?.hasResults(for: .text) ?? false)
            }
        }

        /// Where the picture sits in the view, in unit coordinates: the renderer letterboxes it to 16:9.
        func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
            Self.pictureUnitRect(in: overlayView.bounds.size)
        }

        nonisolated static func pictureUnitRect(in size: CGSize, aspect: CGFloat = 16.0 / 9) -> CGRect {
            guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
            let view = size.width / size.height
            if view > aspect {
                let w = aspect / view
                return CGRect(x: (1 - w) / 2, y: 0, width: w, height: 1)
            }
            let h = view / aspect
            return CGRect(x: 0, y: (1 - h) / 2, width: 1, height: h)
        }
    }
}
