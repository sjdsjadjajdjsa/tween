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

        private func updateDrawableSize() {
            let scale = window?.backingScaleFactor ?? 2
            renderer.layer.contentsScale = scale
            renderer.layer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        }
    }
}
