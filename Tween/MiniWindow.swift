import AppKit

/// Mini window: Tween shrinks to a small always-on-top picture in a corner of the screen, for working in
/// other apps with the game still in view. Going back restores the window exactly as it was: frame,
/// level, Spaces behaviour, and fullscreen if it was fullscreen.
///
/// The window itself is the same one (no second window, no second drawable): only its frame, level and
/// resize rules change. Frame generation pausing while mini is the model's job (`TweenModel.isMini`).
final class MiniWindow {
    /// Width and height kept while mini.
    static let aspect = CGSize(width: 16, height: 9)
    static let defaultWidth: CGFloat = 480
    static let minWidth: CGFloat = 288
    static var minHeight: CGFloat { (minWidth * aspect.height / aspect.width).rounded() }
    /// Gap between the mini window and the screen's edges.
    static let margin: CGFloat = 16

    private static let frameKey = "miniFrame"

    /// Everything about the full window that mini changes, so it can be put back as it was.
    private struct Saved {
        var frame: NSRect
        var fullscreen: Bool
        var level: NSWindow.Level
        var behavior: NSWindow.CollectionBehavior
        var aspect: NSSize
        var increments: NSSize
        var buttonsHidden: Bool
    }
    private var saved: Saved?
    private var fullscreenObserver: NSObjectProtocol?

    var isMini: Bool { saved != nil }
    /// Still leaving fullscreen on the way to mini: a second toggle now would restore a half-made state.
    var isBusy: Bool { fullscreenObserver != nil }

    // MARK: Geometry (pure, tested)

    /// The default place: the bottom-right corner of the visible screen (above the Dock, below the menu bar).
    static func cornerFrame(in visible: CGRect, width: CGFloat = defaultWidth) -> CGRect {
        let w = max(minWidth, min(width, visible.width / 2))
        let h = (w * aspect.height / aspect.width).rounded()
        return CGRect(x: visible.maxX - margin - w, y: visible.minY + margin, width: w, height: h)
    }

    /// A remembered mini frame, made 16:9 again and moved fully onto the screen (the screen may have
    /// changed since it was saved). With nothing remembered, the default corner.
    static func fitted(_ frame: CGRect?, in visible: CGRect) -> CGRect {
        guard let frame, frame.width >= 1, frame.height >= 1 else { return cornerFrame(in: visible) }
        let w = max(minWidth, min(frame.width, visible.width))
        let h = (w * aspect.height / aspect.width).rounded()
        let x = min(max(frame.minX, visible.minX), visible.maxX - w)
        let y = min(max(frame.minY, visible.minY), visible.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    // MARK: Enter and leave

    /// Shrinks the window into its corner. From fullscreen, it first leaves fullscreen (macOS animates
    /// that), then shrinks, and remembers to go back to fullscreen afterwards.
    func enter(_ window: NSWindow) {
        guard saved == nil else { return }
        let fullscreen = window.styleMask.contains(.fullScreen)
        saved = Saved(frame: window.frame, fullscreen: fullscreen, level: window.level,
                      behavior: window.collectionBehavior, aspect: window.contentAspectRatio,
                      increments: window.contentResizeIncrements,
                      buttonsHidden: window.standardWindowButton(.closeButton)?.isHidden ?? false)
        if fullscreen {
            fullscreenObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self, weak window] _ in
                guard let self, let window else { return }
                self.stopWatchingFullscreen()
                // The frame before fullscreen is only known once fullscreen is gone.
                self.saved?.frame = window.frame
                if self.saved != nil { self.shrink(window) }
            }
            window.toggleFullScreen(nil)
        } else {
            shrink(window)
        }
    }

    /// Puts the window back exactly as it was before `enter`.
    func exit(_ window: NSWindow) {
        guard let s = saved else { return }
        saved = nil
        stopWatchingFullscreen()
        if !window.styleMask.contains(.fullScreen) {
            UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: Self.frameKey)
        }
        window.level = s.level
        window.collectionBehavior = s.behavior
        setButtons(window, hidden: s.buttonsHidden)
        // Setting an aspect ratio clears the resize increments and the other way round, so set whichever
        // the full window really had.
        if s.aspect.width > 0 && s.aspect.height > 0 {
            window.contentAspectRatio = s.aspect
        } else {
            window.contentResizeIncrements = s.increments
        }
        window.setFrame(s.frame, display: true, animate: !s.fullscreen)
        if s.fullscreen { window.toggleFullScreen(nil) }
    }

    private func shrink(_ window: NSWindow) {
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
        let remembered = UserDefaults.standard.string(forKey: Self.frameKey).map(NSRectFromString)
        let target = Self.fitted(remembered, in: visible)
        window.level = .floating
        // On every Space, and over other apps' fullscreen windows; never a fullscreen window itself.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentAspectRatio = Self.aspect
        setButtons(window, hidden: true)
        window.setFrame(target, display: true, animate: true)
    }

    private func setButtons(_ window: NSWindow, hidden: Bool) {
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = hidden
        }
    }

    private func stopWatchingFullscreen() {
        if let fullscreenObserver { NotificationCenter.default.removeObserver(fullscreenObserver) }
        fullscreenObserver = nil
    }
}
