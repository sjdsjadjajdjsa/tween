import SwiftUI
import AppKit

/// Hosts the renderer's CAMetalLayer and keeps its pixel size in step with the window.
struct MetalVideoView: NSViewRepresentable {
    let renderer: Renderer

    func makeNSView(context: Context) -> HostView {
        let view = HostView(renderer: renderer)
        return view
    }

    func updateNSView(_ nsView: HostView, context: Context) {}

    final class HostView: NSView {
        let renderer: Renderer

        init(renderer: Renderer) {
            self.renderer = renderer
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func makeBackingLayer() -> CALayer { renderer.layer }

        override func layout() {
            super.layout()
            updateDrawableSize()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateDrawableSize()
        }

        private var visibilityObservers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            visibilityObservers.forEach(NotificationCenter.default.removeObserver)
            visibilityObservers.removeAll()
            guard let window else { reportVisibility(); return }
            let center = NotificationCenter.default
            for name in [NSWindow.didChangeOcclusionStateNotification,
                         NSWindow.didMiniaturizeNotification,
                         NSWindow.didDeminiaturizeNotification] {
                visibilityObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.reportVisibility()
                })
            }
            reportVisibility()
        }

        deinit {
            visibilityObservers.forEach(NotificationCenter.default.removeObserver)
        }

        /// A minimised window, a hidden app, or a window on another Space is not visible to the user:
        /// there is nothing to draw and no reason to spend the Neural Engine on it.
        private func reportVisibility() {
            guard let window else { renderer.setVisible(false); return }
            let shown = !window.isMiniaturized && window.occlusionState.contains(.visible)
            renderer.setVisible(shown)
        }

        private func updateDrawableSize() {
            let scale = window?.backingScaleFactor ?? 2
            renderer.layer.contentsScale = scale
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            guard size != renderer.layer.drawableSize else { return }
            renderer.layer.drawableSize = size
            renderer.drawableChanged()   // a frozen Compare picture is redrawn to the new size
        }
    }
}
