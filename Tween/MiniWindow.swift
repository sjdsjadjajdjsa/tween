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
    private var animate = true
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

    /// The full window made 16:9, so the picture fills it with no black bars: same width and top edge,
    /// unless that is taller than the screen, then shrunk to fit and kept on it.
    static func fullFrame(_ frame: CGRect, in visible: CGRect) -> CGRect {
        var w = frame.width
        var h = (w * aspect.height / aspect.width).rounded()
        if h > visible.height {
            h = visible.height
            w = (h * aspect.width / aspect.height).rounded()
        }
        var x = frame.minX
        var y = frame.maxY - h            // keep the top edge where it was
        x = min(max(x, visible.minX), visible.maxX - w)
        y = min(max(y, visible.minY), visible.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The window's size at launch, if the remembered one isn't a normal window: smaller than 900 pt wide
    /// (left over from the mini window after a crash) or bigger than the screen (left over from fullscreen).
    /// The default, 1600x900 fitted to the screen and centred. Nil when the remembered frame is fine.
    static func launchFrame(_ frame: CGRect, in visible: CGRect) -> CGRect? {
        let tooSmall = frame.width < 900
        let tooBig = frame.width > visible.width + 1 || frame.height > visible.height + 1
        guard tooSmall || tooBig else { return nil }
        var w = min(1600, visible.width - 40)
        var h = (w * aspect.height / aspect.width).rounded()
        if h > visible.height - 40 { h = visible.height - 40; w = (h * aspect.width / aspect.height).rounded() }
        return CGRect(x: (visible.midX - w / 2).rounded(), y: (visible.midY - h / 2).rounded(), width: w, height: h)
    }

    /// Run once when the window first appears: the full window always resizes in 16:9 from now on, and
    /// a size remembered from before (or one the user dragged off 16:9 in an older version) is corrected.
    static func prepareFullWindow(_ window: NSWindow) {
        window.contentAspectRatio = aspect
        guard !window.styleMask.contains(.fullScreen),
              let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let fixed = fullFrame(window.frame, in: visible)
        if abs(fixed.width - window.frame.width) > 1 || abs(fixed.height - window.frame.height) > 1
            || abs(fixed.minY - window.frame.minY) > 1 {
            window.setFrame(fixed, display: true)
        }
    }

    // MARK: Enter and leave

    /// Shrinks the window into its corner. From fullscreen, it first leaves fullscreen (macOS animates
    /// that), then shrinks, and remembers to go back to fullscreen afterwards.
    func enter(_ window: NSWindow, animate: Bool = true) {
        self.animate = animate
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
    func exit(_ window: NSWindow, animate: Bool = true) {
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
        window.setFrame(s.frame, display: true, animate: animate && !s.fullscreen)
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
        window.setFrame(target, display: true, animate: animate)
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
