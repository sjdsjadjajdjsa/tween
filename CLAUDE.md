# Tween: handoff notes for Claude

Read this first. It sums up everything decided so far, so a new session can pick up without the old chat.

## Who you're working with

- **CJ** (GitHub: `sjdsjadjajdjsa`). Solo developer, comfortable with Rust/Slint, new to macOS and Swift.
- Wants **simple, easy-to-read answers**: short sections, plain words, no walls of text.
- Cares a lot about **polish**: clean design, smooth animations, well-named controls. Nothing sloppy ships.
- Likes niche, lightweight, "cool" tools over mainstream ones.
- Hates being sent to chase things that don't exist. **Check before telling him to do something.** Look at the screen or the file first.
- Don't spoil video games past where he says he is.

## What Tween is

A **Mac-native capture-card viewer with frame generation** for consoles (CJ plays on an **Xbox Series** through a capture card). The goal is to beat PushFPS (a Veyra fork; its Mac build is a thin port with CPU motion estimation) on delay, looks and features, using what Apple Silicon is good at.

- Private repo: https://github.com/sjdsjadjajdjsa/tween
- Local project: `~/Projects/Tween`, Xcode project `Tween.xcodeproj`
- Credit Veyra and PushFPS as inspiration only. **Tween shares no code with them**; keep it that way unless CJ decides otherwise (both are GPL-3.0).

## Hardware

- **Mac mini (Apple Silicon, 24 GB)**, macOS 26+, **Xcode 27.2**, Metal Toolchain installed.
- Monitor: **~255 Hz**.
- Capture card: **"HDMI Capture", MacroSilicon chip** (UVC, vendor 0x345F, product 0x2131). Offers `yuvs` (YUY2) and `420v` (NV12), 640×480 up to **1920×1080 at 60/50/30/20/10 fps**. One app can use it at a time.
- Xbox sends **1080p 60 Hz**; GTA 6 runs at 30 fps inside that (every frame sent twice).

## Stack

Swift 5 mode · SwiftUI (Liquid Glass: `.glassEffect`, `.buttonStyle(.glass)`) · Metal · AVFoundation · VideoToolbox (next). No Rust, no third-party packages so far.

## How the pipeline works now (all measured, all working)

1. **CaptureEngine** opens the card with AVFoundation, picks **1920×1080, highest rate, uncompressed, preferring `preferredPixelFormat`** and re-applies the format/frame rate after `commitConfiguration()` and after `startRunning()`. macOS silently fell back to 20 fps before this was done.
2. **NV12 (`420v`) from the card** is the current choice: it cut the capture delay from ~24 ms (YUY2) to **~15 ms**, since it's 25% less data over USB. The YUY2 path (`.gbgr422` texture + `tween_fragment_yuy2`) is still in the shaders as a fallback.
3. Frames are wrapped as Metal textures with `CVMetalTextureCache`, with **no copies**, and converted to RGB in the shader (BT.709 video range).
4. **Newest frame wins**: the capture thread drops the frame into a one-slot mailbox and wakes a dedicated **render thread**, which draws immediately. Capture never waits on drawing, so delay can't build up. (A `CAMetalDisplayLink` version dropped frames, so it was replaced.)
5. `CAMetalLayer`: `maximumDrawableCount = 2`, `displaySyncEnabled = true` unless **Instant** is on.
6. **Audio**: `AVCaptureAudioPreviewOutput` from the card's own audio device, with volume and mute.
7. **DuplicateDetector** samples a 96×54 grid of brightness values from each frame to tell new game frames from repeats, which gives the real **Game FPS**. Frame gen will use the same thing.
8. **Game Mode**: `LSSupportsGameMode`, `GCSupportsGameMode` and the games category are in the built app (verified). It turns on in fullscreen after a few seconds.
9. The scheme runs a **Release** build with no debugger attached (shared scheme in `xcshareddata`).

## Measured delay (Mac delay = card timestamp → on screen)

| Setup | Total | Capture | Display |
|---|---|---|---|
| YUY2, windowed | ~33.6 ms | ~24 ms | ~9.6 ms |
| **NV12, windowed** | **~25 ms** | **~15 ms** | ~10 ms |
| NV12, fullscreen, Instant off | 24–40 ms | 14–30 ms (swings) | ~10.2 ms |
| **NV12, fullscreen, Instant on** | **~21–37 ms** | 14–30 ms (swings) | **~3.4 ms** |

Test drive 2026-12-08: Instant cuts display delay ~10.2 → ~3.4 ms with no dropped frames (shown ~60). Game FPS reads 30 correctly while driving (the earlier 0 was a still screen). **Capture delay is a sawtooth**: it jumps to ~30 ms then falls ~1 ms every 6 s to ~14 ms, repeating every ~84 s. Likely card-clock vs host-clock drift in `CMSyncConvertTime` (CaptureEngine.swift ~line 197) plus resync, not real lag; the earlier "~15 ms" was probably a low point. Fix the measurement before trusting capture numbers. The stats are labeled honestly ("Mac delay"); the card's own internal delay isn't visible to software. Don't make numbers look better than they are.

## UI (CJ likes it; keep the feel)

The picture fills the window. Panels hide until the pointer nears an edge, with spring animations and a fade:
- **Top:** stats pill: Tween · device · Signal (res · Hz) · Game (fps) · Mac delay (+ capture · display)
- **Left:** Frame Gen panel (Method / Target pickers, disabled until frame gen exists) + **Instant** toggle
- **Right:** Sound: volume slider, mute
- **Bottom:** Screenshot (saves to `~/Pictures/Tween`), Reconnect, Fullscreen (⌃⌘F)
- The pointer hides after 2 s of stillness in the middle.

## Diagnostics

- `~/Projects/Tween/Diagnostics/formats.txt`: every format the card offers, the chosen one (`*`), the active format, and whether the Game Mode keys are in the built app.
- `~/Projects/Tween/Diagnostics/live.log`: one line every 2 s: signal, game, shown, delay, capture, display, instant, fullscreen. Use it to watch a play session without interrupting CJ.
- `Diagnostics/` is git-ignored.

## Known issues / to check

- **Signing: fixed (2026-12-08).** Automatic signing with CJ's Personal Team `JP67K4Q5G4`; camera/mic popups no longer return on relaunch. CJ clicked **Allow** (not Always Allow) on the Keychain popups for `codesign`, so builds may ask for the Mac login password again; tell CJ to click **Always Allow** next time.
- **`xcode-select` points at Command Line Tools**, so plain `xcodebuild` fails. Prefix builds with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` until CJ runs `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- The built app lives in DerivedData (`~/Library/Developer/Xcode/DerivedData/Tween-*/Build/Products/Release/Tween.app`); CJ can't easily find it to reopen. Open it for CJ with `open`, or offer an Applications copy / Dock shortcut.

## Next steps, in order

1. **Test session:** CJ plays fullscreen; compare Instant off/on in `live.log`. Look for more capture-side savings (e.g. 1080p50 vs 60, smaller USB buffers if AVFoundation exposes any).
2. **Loading screen:** dark galaxy sky, **flowing liquid** (not chrome) that drifts, melts together and forms the Tween mark, then melts open into the picture. Same look as the GitHub banner (`.github/assets/banner.svg`: violet / ice blue / pink, glossy, slow colour shimmer). Build it with a Metal shader (metaballs + lighting). It should cover real work (capture start, ML model warm-up) and never last longer than that, about 2–3 s.
3. **Frame generation, "Neural":** `VTFrameProcessor` with `VTLowLatencyFrameInterpolationConfiguration` (macOS 26). Notes: interpolation + 2× upscaling can only add **one** in-between frame, so 120 from 30 means interpolation only; **start the session off the main thread** (the ML model load can take longer than a frame). Use DuplicateDetector to fill only real gaps (**Auto Pace**: 30 → 60, 60 → 120, uneven games handled).
4. Later and experimental, each one tested against "off" before shipping: **Flow** (GPU motion via `VTMotionEstimationSession` + Metal warp), **Lookahead** (frame extrapolation for lower delay), direct USB capture that bypasses AVFoundation.

Names are Tween's own (Neural, Flow, Lookahead, Auto Pace, Instant). Don't reuse PushFPS/Veyra names.

## Working rules

- Build with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -allowProvisioningUpdates -project Tween.xcodeproj -scheme Tween -configuration Release build`, run the built app, and read `Diagnostics/` to check results. Tell CJ when he needs to close PushFPS or press anything.
- Commit in small, named steps and push to `main` when a step works.
- README stays polished: update the feature table when something ships.
