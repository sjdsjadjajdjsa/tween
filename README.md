<p align="center">
  <img src=".github/assets/banner.svg" alt="Tween" width="100%">
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?style=flat-square&logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-native-111?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Metal-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Status" src="https://img.shields.io/badge/status-early%20development-6b7280?style=flat-square">
</p>
<p align="center"><b>Console frame generation, done natively on the Mac.</b></p>

**Tween** puts your console on your Mac through a capture card, with as little delay as the hardware allows, and generates the frames a 30 FPS game leaves out. It is built for Apple Silicon from the ground up: the picture never leaves the GPU's shared memory, frame generation runs on Apple's own interpolation model, and the interface is pure Liquid Glass.

## Screenshots

<p align="center">
  <img src=".github/assets/intro.png" alt="Tween's launch animation: two glass drops joined by a smaller one over a nebula" width="49%">
  <img src=".github/assets/frame-gen.png" alt="The Frame Gen panel over a game: Method Off / Neural / Lookahead, Smooth to 60 fps or Double, Motion guard, Instant" width="49%">
</p>
<p align="center">
  <img src=".github/assets/diagnostics.png" alt="The diagnostics card: two minutes of Mac delay as a graph, and where the last two seconds went" width="49%">
</p>
<p align="center"><sub>The launch animation · Frame generation in one panel · The honest delay meter, live</sub></p>

## Different by construction

[Veyra](https://github.com/Likely7/Veyra-NRVideo) and [PushFPS](https://github.com/DosukaSOL/PushFPS) did the hard part first: they proved console players want this, on Windows. Tween is not a port of either, not a fork of either, and not built the way they are — every line of it was written for this project.

| | **Tween** | The Windows projects |
|---|---|---|
| Written for | macOS, in Swift, against Apple's own frameworks | Windows; a macOS build is a port |
| Frame generation | Apple's low-latency interpolation model, shipped with the OS, running on the **Neural Engine** | A neural network the app carries itself (RIFE-style through ONNX Runtime and DirectML), or DLSS on Nvidia hardware |
| Hardware it needs | any Apple Silicon Mac | an Nvidia RTX card for the DLSS path (PushFPS also has an AMD path of its own) |
| Frames on the way to the screen | none copied: the card's NV12 becomes a Metal texture, and the generated frame is written back into GPU memory | not something this README can measure |
| Delay | measured per stage and shown live: **~3.4 ms** off, **~35–39 ms** with Neural, **~5 ms** with Lookahead | not published |
| A way to check the picture | **Record Compare** writes a split-screen clip — original on the left, generated on the right, same moment | not offered |
| Faster in fast motion | the **motion guard** drops the generated frame in very fast turns instead of glitching | not offered |
| Third-party code | none. No package manager, no vendored library: every import is an Apple framework | the model runtime, plus a vendor's upscaler |
| Network access | none at all. Nothing downloaded, nothing uploaded, no accounts | — |

**Hardware is the difference that decides who can use it at all.** Veyra's headline features need an Nvidia RTX card; PushFPS runs on RTX and, through its own path, on AMD. Either way it is a Windows app, so the setup is a gaming PC with the right graphics card sitting next to the console. Tween needs the Mac you already own: any Apple Silicon machine, the GPU and Neural Engine that came with it, and nothing to install around it. That is the whole reason this project exists.

None of that is a claim about someone else's code; it is what this repo is. The difference you can feel is the last row of the table above: Tween tells you what its delay is, in milliseconds, while you play — and then tries to make that number smaller.

## Why Tween

Capture-card frame generation took off with Windows apps, and every project we could find is still a Windows app — at best with a port for macOS, motion tracking on the CPU, and numbers that don't say what they measure. Tween is the other way round: written for the Mac, for the whole path from the card to the screen.

- **As far as we can tell, it's the only one built for macOS.** Swift, Metal and Apple's own model: no port, no compatibility layer, no Windows app in a VM, nothing to install beside it.
- **Delays, not adjectives.** 1080p60 arrives at the Mac and is on screen **~3.4 ms** later. **Neural** fills the gaps in a 30 FPS game for **~35–39 ms** — the model's real cost, measured every frame. **Lookahead** predicts instead and lands at **~5 ms**.
- **It gets better with the hardware.** The generated frame comes from Apple's low-latency interpolation model on the Neural Engine, not from a CPU fallback three generations behind.

- **Zero-copy pipeline.** Frames go from the capture card to the screen, and through frame generation, in the same memory. No copies, no format conversions.
- **NV12 straight from the card.** 25% less data over USB than YUY2, turned into RGB on the GPU.
- **Newest frame wins.** Capture and drawing run on separate threads with a one-slot handoff, so delay can't build up over time.
- **Honest numbers.** *Signal* is what the console sends, *Game* is the real frame rate (repeats are detected from measured data and not counted), *Mac delay* runs from the frame reaching the Mac to it being on screen. The card's own delay is invisible to software, so Tween doesn't pretend to know it.
- **Game Mode ready.** Declared as a game so macOS can give it priority in fullscreen.

## Features

| | Status |
|---|---|
| Capture card picture and sound, 1080p60, NV12; the sound is played by Tween itself, not a black-box preview node | ✅ |
| **Mac delay** ~10 ms, or **~3.4 ms** fullscreen with **Instant** | ✅ |
| **Neural** frame generation: Apple's low-latency interpolation model on the **Neural Engine**, ~16 ms per generated frame ([how it works](#frame-generation)) | ✅ |
| Even frame pacing: 30 → 60 with Neural; **Lookahead** can double a 60 FPS game to 120 (see the note below) | ✅ |
| **Record Compare**: split-screen video, original vs Neural, 1080p60, with the card's sound | ✅ |
| Liquid launch animation with sound, Metal shaders, no files | ✅ |
| Settings: intro, theme (Auto / Light / Dark), Liquid Glass or Solid panels | ✅ |
| Live stats: signal, real game FPS, shown FPS, Mac delay | ✅ |
| **Sharpen** (0-100 %): edge definition from four taps in the display shader, no extra frame, no delay | ✅ |
| Screenshots to Pictures/Tween | ✅ |
| **Motion guard** (Off / Gentle / Strong): skips the generated frame in camera turns and shows the real frame at once (~5 ms instead of ~40) | ✅ |
| **Diagnostics**: live delay graph and a breakdown of where each generated frame's time goes | ✅ |
| **Lookahead** (experimental): real frame the moment it arrives, the gap predicted — **~5 ms** instead of ~37 | 🧪 |
| Neural delay measured and trimmed (full screen 63 → ~37 ms) | ✅ |
| **Flow**: fast GPU frame generation | 🧪 planned |

Every experimental feature is tested against *off* and only ships if it looks or feels better.

### What it costs

Measured on the Mac mini (M-series, 24 GB) with Neural on, 1080p60, full screen:

| | |
|---|---|
| CPU | ~39 % of one core |
| Memory | ~265 MB resident, ~355 MB of footprint counting GPU buffers; flat after the first minutes of a session |
| Minimised | ~12 % of one core, no frame generation, resumes instantly |
| Delay without frame generation (Instant) | ~3.4 ms |
| Delay with Neural | ~37 ms |
| Delay with Lookahead (experimental) | ~5 ms |

<img src=".github/assets/stability.svg" alt="Median Mac delay for every minute of a 45-minute session: a flat line between 32 and 38 ms, median 36.0 ms" width="100%">

Nothing is uploaded, nothing phones home: the picture stays in the GPU's shared memory and Tween writes only local logs.

### Roadmap

What's being considered, and how honest each one can be about what it will show:

| | |
|---|---|
| **60 FPS games to 120** — Lookahead filling the 8 ms half-gap | Next, and it needs a real ride to judge |
| **ML upscale** — probed on this Mac: Apple's `VTLowLatencySuperResolutionScaler` accepts sources up to **1280×1280** and scaled 1280×720 to 1920×1080 in **1.4 ms**; it refuses 1920×1080 outright | Not the route for a 1080p capture, as measured. Bigger output would need MetalFX's spatial scaler — and on a 1080p display neither is visible |
| **Lookahead on Apple's optical flow** — `VTOpticalFlowConfiguration` instead of Vision | Worth trying: Apple's flow may smear less on thin detail than the Vision request does |
| **A second interpolator to compare** — MetalFX's frame interpolator, against VideoToolbox's | Exploring. Only ships if it wins on the same content |
| **Packaging** — Developer ID, hardened runtime, notarisation, signed installer | The gate to anyone else running it |
| 8K output | No. The card sends 1080p, and 8K is 33 million pixels 60 times a second; nothing in this chain is built for it |

Nothing here is promised until it runs on a real capture card, and every one of them has to earn its delay: a feature that costs a frame is not a feature.

### How it works

```mermaid
flowchart LR
    console[Console] -->|HDMI| card[Capture card]
    card -->|USB · NV12 · nothing copied| cap[Capture thread]
    cap -->|newest frame, one slot| ren[Render thread]
    ren -->|two real frames| neural[Neural]
    neural -->|the frame in between| ren
    ren -->|Metal, zero copy| layer[CAMetalLayer]
    layer --> screen[Screen]
```

Capture never waits for drawing, and drawing never waits for capture: the card drops each frame into a one-slot mailbox and the render thread draws the newest one. With Neural on, the render thread asks the model for the frame between the last two real ones while the capture thread measures how fast the camera is moving, then shows both at an even spacing.

### About delay

Frame generation has to wait for the next real frame before it can make the one in between, so turning **Neural** on adds delay. Measured at 1080p, full screen with Instant on:

| Neural on, 30 FPS game | ms |
|---|---|
| The model making the in-between frame | ~12–16 |
| Holding the real frame so both are spaced evenly | ~17 |
| Frame to the screen | ~4 |
| **Total, frame reaches the Mac → on screen** | **~35–39** |

Without Neural the same measurement is **~3.4 ms**. With **Lookahead** it is **~5 ms** (median 4.6, p90 6.6 in a test ride): the real frame is never held back, and the predicted frame only fills the moment between real ones. The ~35–39 ms is the floor for interpolation: the model has to wait for the next frame, and the real frame has to wait for the model. **Lookahead** is the only way lower, because it predicts instead of interpolating — which is also why it smears the HUD and fast-moving characters. The stats always show the real cost of whatever is on.

<img src=".github/assets/delay.svg" alt="Mac delay by method: Off 3.4 ms, Lookahead 5 ms, Neural 35.7 ms, made of a 14 ms model, 16.7 ms holding a frame and 5 ms to the screen" width="100%">

**Double** on a 60 FPS game would need a generated frame inside an 8 ms half-gap; the model takes ~16 ms, so Neural doesn't attempt it. Lookahead can fill those gaps, with the same prediction caveats.

## Frame generation

A console game that renders at 30 FPS sends the Mac 60 pictures a second, but only every second one is new — the other is a repeat. Tween fills that empty moment with a frame the game never rendered, so the picture moves at 60.

| Method | What it does | Does the work | Mac delay | Best for |
|---|---|---|---|---|
| **Off** | Shows the newest real frame the instant it arrives. | — | ~3.4 ms | 60 FPS games, the cleanest picture |
| **Neural** | *Interpolation.* Holds the newest real frame, asks Apple's [low-latency frame interpolation model](https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration) for the picture halfway between the last two real frames, shows that, then shows the real one half a gap later. | [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) on the **Neural Engine** (ANE) and GPU | ~37 ms | 30 FPS games: smooth and clean |
| **Lookahead** 🧪 | *Extrapolation.* Shows the real frame immediately, then predicts the next one from the camera's motion and warps it on the GPU. Tween's own method — the motion field is Apple's. | [Vision optical flow](https://developer.apple.com/documentation/vision/vngenerateopticalflowrequest) + [Metal](https://developer.apple.com/metal/) | ~5 ms | fast games where delay matters more than a perfect edge |

The two differ in a way you can see:

- **Interpolation** knows what happens on *both* sides of the frame it makes, so the picture stays true — even thin detail like hair. The price is time: the real frame has to wait while the model works, so ~37 ms instead of ~5.
- **Extrapolation** can only look backwards. It is fast, but a guess can smear at the edges, on the HUD, and on fast-moving characters. It is also the only way to fill a 60 FPS game's 8 ms gap, since Neural needs ~16 ms.

**Smooth to** decides how much is generated: *60 fps* fills 30 FPS games and leaves 60 FPS games alone; *Double* fills every gap (30 → 60, 60 → 120). **Motion guard** throws the generated frame away in very fast camera turns, where any interpolation glitches, and shows the real frame at once.

<img src=".github/assets/methods.svg" alt="Timeline: real frames P and R 33 ms apart; Neural's generated frame can only appear after R arrives, while Lookahead's predicted frame appears right after P" width="100%">

The model is Apple's: [VideoToolbox's frame processor](https://developer.apple.com/videos/play/wwdc2025/300/), which Apple describes as a machine-learning video effect — on Apple Silicon that kind of model runs on the Neural Engine, the block in the chip built for it. Tween ships no network of its own. What Tween adds is the timing: the zero-copy pixel paths, the even spacing, the motion guard, the split-screen recording, and the fallbacks when the machine can't keep up.

## Requirements

- A Mac with Apple Silicon, macOS 26 or later
- A USB capture card that shows up as a camera (UVC)
- Xcode 27 to build

## Build

```sh
git clone https://github.com/sjdsjadjajdjsa/tween.git
open tween/Tween.xcodeproj
```

In Xcode, pick your own team under *Signing & Capabilities* (any free Apple ID works), then press **Run** (⌘R). The project deliberately carries no team ID, so Xcode asks once — if it writes your team into `project.pbxproj`, leave that line out of your commits. The scheme runs a Release build. The first launch asks for camera access (that is the capture card's picture) and microphone access (its sound); with a signed build it only asks once.

From the command line, one command builds and restarts it:

```sh
./scripts/build-run.sh          # build Release, then quit and reopen Tween
./scripts/build-run.sh --no-run # build only
```

If you want your signing team kept out of the project entirely, put it in the git-ignored `scripts/local.env` — the script passes it to `xcodebuild`:

```sh
echo 'DEVELOPMENT_TEAM=YOURTEAMID' > scripts/local.env
```

The script sets `DEVELOPER_DIR` itself and finds the app in DerivedData. If `xcodebuild` complains that Xcode is missing while the developer directory points at the Command Line Tools, run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer` once. The first signed build may ask for your Mac password in a Keychain prompt: choose **Always Allow**.

## Using it

Plug in the capture card, turn on the console, open Tween. A short liquid animation plays while the card starts (it can be turned off in Settings), then the picture fills the window. Only one app can use the card at a time, so quit any other capture app first.

Move the pointer to an edge of the window:

| Edge | Panel |
|---|---|
| Top | Live stats: Signal, Game FPS, Shown FPS (with frame gen), Mac delay |
| Left | Frame Gen: Method, Smooth to, Motion guard · Instant |
| Right | Sound: volume and mute |
| Bottom | Screenshot · Record Compare · Diagnostics · Reconnect · Fullscreen (⌃⌘F) · Settings (⌘,) |

In the middle of the picture everything hides, including the pointer. Settings and panel choices are remembered between launches.

Keyboard: **⌃⌘F** fullscreen, **⌘,** settings. Every panel choice, including the frame generation mode, comes back the way you left it.

### Frame Gen panel

| Control | What it does |
|---|---|
| **Method: Off / Neural / Lookahead** | *Neural* adds a generated frame between every two real ones (smooth; the real frame waits ~37 ms). *Lookahead* shows the real frame the moment it arrives and predicts the rest of the gap from the camera's motion (responsive, ~5 ms; the prediction can smear at the edges). Neural is the default; [the two methods in full](#frame-generation). |
| **Smooth to: 60 fps / Double** | *60 fps* smooths 30 FPS games to 60 and leaves 60 FPS games alone. *Double* fills every gap: 30 → 60 always, and 60 → 120 where the method can keep up (Lookahead; Neural needs ~16 ms per frame and won't attempt it). |
| **Sharpen: 0-100 %** | Edge definition for the picture, brightness only, done in the shader that already draws the frame. Measured on one still: 3.6x the edge energy at 80 %. Costs nothing - no extra pass, no extra frame. |
| **Motion guard: Off / Gentle / Strong** | In camera turns, thin details like hair can glitch in a generated frame. The guard measures camera speed and, where it fires, drops the generated frame and shows the real one immediately — the most responsive the picture gets, at the game's own frame rate. *Gentle* fires on really fast spins, *Strong* on ordinary turns. It can't add delay. |
| **Instant** | Shows each frame the moment it's ready instead of waiting for the screen's refresh. Lowest delay; a thin tear line can appear in fast motion. |

### Record Compare

With Neural on, **Record Compare** in the bottom bar records a split-screen video: the original picture on the left, Neural on the right, at the same moment in the game, with the console's sound. Press it again to stop. Videos are saved to **Movies → Tween** as 1080p 60 FPS (watch them at 60 FPS to see the difference). Screenshots go to **Pictures → Tween**.

The sound is only tapped while a recording runs: when it stops, the capture session drops that output again, so nothing pays for it the rest of the time.

### Diagnostics panel

The chart button in the bottom bar opens a live view: the last two minutes of Mac delay, the average, and (with Neural on) where the last two seconds went — the model, the queue, the pacing hold, the drawable and the commit to screen. It is read-only, so opening it can't change the delay.

### Settings (⌘,)

- **Play the intro**, **Intro sounds**
- **Theme**: Auto (follows your Mac), Light or Dark
- **Panels**: Liquid Glass or Solid

None of these touch the picture, so none of them add delay.

## Diagnostics

Tween writes plain-text logs so a play session can be read back afterwards: to `~/Projects/Tween/Diagnostics/` when the source tree is there (that folder is git-ignored), otherwise to `~/Library/Logs/Tween/`.

| File | What's in it |
|---|---|
| `live.log` | One line every 2 s: signal, game, shown and generated FPS, guard skips, Mac delay, which settings were on, and with Neural the per-gap breakdown |
| `gen.csv` | The same breakdown for every generated frame, last two minutes |
| `formats.txt` | Every format the capture card offers and the one Tween picked |
| `dupdiff.txt` | How different consecutive frames are (how repeats are told from new frames) |
| `motion.txt` | How fast the camera moved between real frames, and how many the motion guard caught |

## Project layout

```
Tween/
├─ TweenApp.swift           App entry, window, Settings scene
├─ ContentView.swift        Picture, edge panels, glass UI
├─ TweenModel.swift         State shared with the UI, saved settings
├─ TweenSettings.swift      Settings window, theme and panel styles
├─ CaptureEngine.swift      Capture card video + sound (AVFoundation)
├─ Renderer.swift           Zero-copy Metal display, render thread, frame pacing
├─ Shaders.metal            NV12 / YUY2 → RGB on the GPU
├─ NeuralInterpolator.swift Neural frame generation (Video Toolbox)
├─ MotionEstimator.swift    Camera speed, for the motion guard
├─ DuplicateDetector.swift  Tells new game frames from repeats
├─ FrameStats.swift         Live figures, delay history
├─ GenLog.swift             Where each generated frame's time goes
├─ CompareRecorder.swift    Record Compare video (with Compare.metal)
├─ IntroView.swift          Launch animation (with Intro.metal)
├─ IntroSound.swift         Launch sounds, made in code
├─ DiagnosticsPanel.swift   Live delay graph and breakdown
└─ DiagnosticsFolder.swift  Where the logs go
```

`scripts/build-run.sh` builds a Release copy and restarts Tween.

## Built on

Tween is written against Apple's own frameworks — no third-party packages — and makes no network requests: the picture, the sound and the logs stay on the Mac.

| Framework | What Tween uses it for |
|---|---|
| [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) | Apple's [frame processor](https://developer.apple.com/documentation/videotoolbox/frame-processing) for the Neural method, and H.264 encoding for Record Compare |
| [Vision](https://developer.apple.com/documentation/vision) | optical flow — the camera motion Lookahead warps with |
| [Metal](https://developer.apple.com/metal/) | every pixel: the YUY2/NV12 shaders, the Lookahead warp, the split-screen composite |
| [CoreVideo](https://developer.apple.com/documentation/corevideo) | the card's buffers as GPU textures, with no copy at any point |
| [AVFoundation](https://developer.apple.com/documentation/avfoundation) | the capture card and the console's sound |
| [SwiftUI](https://developer.apple.com/documentation/swiftui) | the interface, Liquid Glass included |

## Acknowledgements

Inspired by [Veyra](https://github.com/Likely7/Veyra-NRVideo) and [PushFPS](https://github.com/DosukaSOL/PushFPS) — the Windows projects that made capture-card frame generation popular with console players, and the reason a Mac version seemed worth making (PushFPS says itself that it's based on Veyra). Motion interpolation itself is far older than any of them; what Veyra proved is that a console player would actually want it.

Tween is a separate, from-scratch Mac app, written in Swift against Apple's frameworks. It shares no code with any of them.

## Contributing notes

Project history, measurements and decisions live in [`CLAUDE.md`](CLAUDE.md) (AI coding tools: read it first, see also [`AGENTS.md`](AGENTS.md)). Every change is built, run with a real capture card, and checked in the logs before it ships.

## License

Copyright 2026 Colin Jaxon (CJ). Tween is released under the [Functional Source License, Version 1.1, ALv2 Future License](LICENSE.md) (FSL-1.1-ALv2): you can read, learn from, use and modify it for anything except a competing product or service. Two years after each version is released, that version becomes available under the Apache License 2.0.
