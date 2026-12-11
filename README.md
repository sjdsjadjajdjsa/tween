# Tween

<img src=".github/assets/banner.svg" alt="Tween — a Mac-native capture card viewer with frame generation for consoles" width="100%">

**Your console on your Mac, with the frames a 30 FPS game leaves out.** Tween opens a capture card, puts the picture on screen as fast as the hardware allows, and generates the frames between the console's own — on Apple Silicon, with Apple's own model.

<p>
<img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Metal-F05138?style=flat-square&logo=swift&logoColor=white">
<img alt="macOS 26" src="https://img.shields.io/badge/macOS-26-000000?style=flat-square&logo=apple&logoColor=white">
<img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-only-000000?style=flat-square">
<img alt="No dependencies" src="https://img.shields.io/badge/dependencies-none-2ea44f?style=flat-square">
<a href="https://github.com/sjdsjadjajdjsa/tween/releases/latest"><img alt="Download" src="https://img.shields.io/github/v/release/sjdsjadjajdjsa/tween?label=download&color=7c5cff&style=flat-square"></a>
</p>

<p align="center">
  <img src=".github/assets/reel.gif" alt="The opening of a gameplay edit made from Tween recordings: twelve windows of GTA 6 and Red Dead Redemption 2 footage pop in pixelated and merge into one shot of a highway" width="100%">
</p>
<p align="center"><sub>The opening of an edit cut entirely from <b>Record</b> clips · GTA 6 and Red Dead Redemption 2 on an Xbox Series S, 60 fps with Neural</sub></p>

<p align="center">
  <img src=".github/assets/compare.jpg" alt="Record Compare on a GTA 6 highway: the left half is the original picture, the right half is Tween's generated frame at the same moment" width="100%">
</p>
<p align="center"><sub><b>Record Compare</b> · left: the original picture · right: the frame Tween generated, same moment · <a href="https://github.com/sjdsjadjajdjsa/tween/releases/download/v1.1/tween-compare.mp4">watch the clip (60 fps)</a></sub></p>

## The numbers

| | Mac delay (frame reaches the Mac → on screen) |
|---|---|
| **Off** | **3.4 ms** — the capture card and nothing else |
| **Lookahead** | **~5 ms** — predicts the gap instead of waiting for it |
| **Neural** | **~37 ms** — one generated frame between every two real ones |

Measured at 1080p60, full screen, Instant on. Tween publishes every stage in `Diagnostics/live.log` and draws the same numbers over the picture, because "low latency" is not a number.

<img src=".github/assets/delay.svg" alt="What each method costs: Off 3.4 ms, Lookahead 5 ms, Neural 37 ms made of a 14 ms model, a 16.7 ms even-spacing hold, 1.8 ms of queue and 4.5 ms to the screen" width="100%">

## Features

**Best settings:** Neural, Target 60, Size *Auto* (the default), and whichever Motion guard feels best to you. **Reset** at the top of the Frame Gen panel puts it all back in one click. Lookahead and Target 90 are **beta**: they work, but they're choppier.

| | |
|---|---|
| **Neural frame generation** | Apple's low-latency interpolation model on the **Neural Engine**: a new frame between every two of the console's. Zero copies — the card's NV12 picture goes straight to the GPU. |
| **Lookahead** *(beta)* | Shows the real frame the moment it arrives and predicts the gap with Vision optical flow + a Metal warp. ~5 ms, at the cost of smearing on HUD and fast-moving characters. |
| **Target: 60 / 90 beta** | *60* smooths 30 FPS games; *90 beta* fills what fits inside each gap (measured ~75 fps, +4 ms). Best effort by design — the pill shows what you actually got. |
| **Motion guard** | Generated frames can glitch thin details in the most extreme moments: a whip-fast spin, a camera cut, half the screen moving on its own. The guard measures the camera's slide and the share of the frame moving locally, and skips the generated frame only there. Leaves and grass swaying don't count as things moving on their own (only something new moving into a calm area does), so foliage stays smooth. *Low* (default) leaves normal play alone — 0.2 % of frames skipped in a real session; *Medium* catches fast turns; *High* catches more and skips the frame after too, so it feels choppier. No added delay. |
| **Still guard** | Keeps what doesn't move (your phone, the map, notifications, HUD text, the crosshair) steady in the generated frames: anything that stayed exactly put between the two real frames is copied from the real frame instead of the model's guess. *Low*: big still areas (phone, map). *Medium*: HUD text and icons too. *High*: down to the crosshair; something thin moving fast past still detail can flicker. Off by default. About 0.5 ms of GPU inside the wait before each new frame: no added delay. |
| **Smooth frame drops** | When the game drops a frame (GTA 6 on a Series S dips below 30), the longer gap gets the frames the model can make in time, usually one in the middle, instead of a hole or late frames. A steady 30 FPS game is untouched. On by default. |
| **Instant** | Shows each frame the moment it is ready instead of waiting for the display's refresh. Lowest delay; a thin tear line can appear in fast motion. |
| **Picture + Look presets** | *Neutral · Vivid · Pop · Cinematic · Warm* set colour and deband (Low, Medium or High) in one click; touch a slider and it becomes *Custom*. The colour is graded in OKLab, so faces stay natural, hues don't drift (no orange skin, no cyan skies) and strong colours are fitted to the screen instead of clipped. It's baked into a small 3D table when a setting changes, so the picture pays one texture read — no extra pass, no extra frame. **Pop** (and the **Colour pop** slider) makes greens, cyans and pinks louder and turns GTA 6's olive trees green, leaving skin, wood, reds and yellows alone; Vivid has a little of it too. |
| **Record** (⌃⌘R) | Records the picture exactly as you see it, smooth frames included, full 1080p with sound, to Movies → Tween. |
| **Record Compare** | Records a split-screen clip: the original picture on the left, untouched (no Look, sharpening or deband), Tween's on the right, at the same moment, with the card's sound. The live **Compare** shows the original side untouched too. |
| **Sound: boost, lip sync, night mode** | Volume up to **200 %**, with loud peaks rounded off instead of crackling. **Lip sync** (on by default) holds the sound back by the part of the picture's delay the sound doesn't already have, ~20 ms with Neural, 0 with frame gen off. **Night mode** brings explosions down and voices up, at Low, Medium or High. Lip sync has a ±40 ms **fine-tune** on top of Auto, for a TV or soundbar with its own delay. All in the audio path that already runs, with no extra buffering for boost or night mode. |
| **Sound looks + Dialogue boost** | **Sound look**: *Clear* (crisper, a little less boom), *Bass* (+6 dB deep end for explosions and engines), *Footsteps* (booms and music down 5 dB, steps and reloads up 6 dB around 3.5 kHz). **Dialogue** Off / Low / Med / High lifts the voice band (1-4 kHz) in the middle of the mix, where voices sit, and turns the wide ambience down a little, so voices are clearer without explosions getting louder. A few EQ filters in the audio callback: no buffering, no added delay, under 1 % of a core; switching fades over ~40 ms so it never clicks. |
| **Interactive Compare** (⌃⌘C) | Freezes the picture and lets you drag a divider: the real frame on the left, the frame Neural made for the same moment on the right, with your Look and sharpening on both. Esc goes back to live. It runs only while frozen, so it costs nothing during play (measured: 37.4 ms delay with it built in, 37.5 before). |
| **Live Text** (⌃⌘T) | Freezes the picture so you can select, copy, look up or translate any text in it (codes, signs, menus) with the Mac's own Live Text. Runs only on the frozen frame. |
| **Shortcuts** | Screenshot, Record, Record Compare, set or cycle the method, Mini, Compare and Live Text as actions in the Shortcuts app, Siri and Spotlight. A Stream Deck can run them through its Shortcuts action. |
| **Share after recording** | A **Share clip** button for 10 s after a clip saves: AirDrop, Messages, Mail. |
| **Vertical Compare clips** | Optional: Record Compare makes a 9:16 video for Shorts and TikTok, with the original on top and Neural below, each the middle of the frame and nothing squeezed. |
| **Loopback delay test** | Plug the Mac's HDMI out into the capture card. The window flashes black and white, and Tween times each flash coming back: the loop that holds the card's own delay. In the Diagnostics card. |
| **Bottom bar** | Screenshot, Record, Compare and Mini, with everything else (Record Compare, Live Text, Diagnostics, Reconnect, Fullscreen, Settings) one click away under **More**. Only up while your pointer is at the middle of the bottom edge, where the bar appears. Every panel works the same way: each opens from the part of its edge where it shows up (stats at the top centre, Frame Gen at the left middle, Sound + Picture at the right middle), stays open anywhere over it, and slides away a moment after you leave. |
| **Tutorial** | A four-step tour of where everything is, after the first launch. Settings → Tutorial (or Play → Show Tutorial) runs it again. |
| **Feature switches** | Settings → Features turns each optional feature off on its own. None of them does any work until you use it. |
| **Appearance** | Theme *Auto / Light / Dark*, panels in *Liquid Glass* or *Solid* (Solid automatically when Reduce Transparency is on in macOS), and an accent for the switches and selections: *Water*, *Sage*, *Sand*, *Rose*, *Graphite* or your Mac's own. Looks only: the picture and its delay stay the same. |
| **Mini window** (⌃⌘P) | A small Tween in a corner, always on top, for when you're working in other apps. 16:9, drag it anywhere, resize it, and it remembers where you put it, and whether you quit in mini. Frame generation pauses while it's small (measured ~5 ms delay, 60 fps), and the full window comes back exactly as it was. |
| **Neural size: Full / Balanced / Fast / Auto** | Apple's model only takes three sizes. *Full* (1080p) is sharpest but uses ~15 ms of the 16.7 it has. *Balanced* (1536×864) is ~12 ms and nearly as sharp: the pick when the pill turns yellow. *Fast* (720p) is **5.5 ms**, a little softer. *Auto* stays Full and steps down to Balanced while the Mac is busy. Smaller sizes are GPU-scaled copies; real frames stay full 1080p. |
| **Real-time pacing** | Tween's drawing thread runs at real-time priority, so each smooth frame lands on its slot instead of ~2 ms late (a normal thread's sleep overshoot, measured). Same work, no extra CPU. |
| **Performance status** | The stats pill shows how Neural is keeping up: green **Smooth**; yellow **Mac busy** (the model is near its time limit for 3 s); yellow **Uneven** (frames reaching the screen unevenly for 4 s while the game itself is steady: another busy app, a window that isn't fullscreen; Size *Auto* steps down to Balanced for it too); yellow **Game dipping** (the console itself is skipping frames, as a Series S does in dense scenes; Tween fills each one, and nothing on the Mac needs changing); red **Overloaded** (one in ten or more smooth frames actually missed over 3 s). Guard skips and the game's own drops don't count against it. |
| **Honest stats** | Signal, real game FPS (repeats are detected, not counted), frames on screen, Mac delay, frame spacing, and the audio queue live in `live.log`. |
| **Diagnostics card** | The last two minutes of delay as a graph, where each generated frame's time went, and a PSNR quality check on your own picture. |
| **Hotkeys** | `⌃⌘S` screenshot · `⌃⌘R` record · `⌃⌘C` compare · `⌃⌘T` Live Text · `⌃⌘P` mini window · `⌃⌘M` next method · `⌃⌘G` next guard · `⌃⌘F` fullscreen · `⌘,` settings. All in the **Play** menu too. |

<img src=".github/assets/methods.svg" alt="One 33 ms gap under three methods: Off shows each real frame 3.4 ms after it arrives, Neural shows a generated frame half a gap after the next real one arrives and the real one 37 ms after, Lookahead shows each real frame after 5 ms and a predicted one in between" width="100%">

## Requirements

- **Apple Silicon Mac** (any M-series)
- **macOS 26** or later — the frame generation API lives there
- A **UVC capture card**: 1920×1080 at 60 Hz (a console, a camera, anything HDMI)
- The card carries the console's **sound**; Tween plays it through the Mac's own output device

## Install

[Download the DMG](https://github.com/sjdsjadjajdjsa/tween/releases/latest), open it, and drag **Tween** onto the Applications folder in the same window.

macOS will refuse the first launch — there is **no Apple Developer account** behind this project, so the app is signed ad-hoc instead of notarised. Open it once:

1. Double-click Tween, let macOS refuse it.
2. **System Settings → Privacy & Security → Open Anyway**, and confirm.

That dialog is the whole cost of not paying Apple $99/year. Then allow the capture card (camera) and its audio (microphone) once.

### Build it yourself

```sh
git clone https://github.com/sjdsjadjajdjsa/tween.git && open tween/Tween.xcodeproj
```

Pick your own team under *Signing & Capabilities*, press **Run** (⌘R). The scheme builds Release. `scripts/build-run.sh` builds and relaunches in one command; `scripts/package.sh` builds the DMG.

## How it compares

The Windows projects are further along in features, and their own READMEs are the source for anything said about them here. The difference is the engine:

| | Tween | The Windows apps |
|---|---|---|
| Built for | **macOS 26, Apple Silicon** — Swift, Metal, SwiftUI | Windows 11 + DirectX 12; macOS exists as a smaller preview port |
| Frame generation | **Apple's model, on the Neural Engine** | Their own models on the GPU (RIFE/DirectML, ANR from Apex Compute, vendor DLSS/FSR paths) |
| Picture path | **NV12 from the card straight into a Metal texture — nothing copied** | not measured here |
| Delay | **published per stage**, shown live, ~37 ms with generation | not published in this form |
| Checking the result | **Record Compare**: split-screen video of the same moment | a PSNR frame test on the PC |
| Setup | one app, no packages, no model downloads, no network | setup EXE plus a GPU runtime |
| They have, Tween doesn't *(yet)* | — | super resolution, denoising, HDR, video playback mode, streaming sources, 120–240 Hz targets |

What Tween aims at isn't more switches: it's the Mac app of the bunch — native, zero-copy, and honest about what each frame costs.

## Screenshots

<p align="center">
  <img src=".github/assets/intro.png" alt="Tween's launch animation: two clear water drops joined by a smaller one, over a dark starry sky" width="49%">
  <img src=".github/assets/frame-gen.png" alt="The Frame Gen panel over GTA 6: Method, Target, Motion guard, Smooth frame drops, Sharpen and Instant, each with a short note under it" width="49%">
</p>
<p align="center">
  <img src=".github/assets/sound-picture.png" alt="The Sound and Picture panels on the right edge: volume, lip sync, night mode, Look preset and colour sliders" width="49%">
  <img src=".github/assets/more.png" alt="The bottom bar with Screenshot, Record, Compare, Mini and More, and the More panel open above it" width="49%">
</p>
<p align="center">
  <img src=".github/assets/diagnostics.png" alt="The diagnostics card: two minutes of Mac delay as a graph, and where the last two seconds went" width="49%">
  <img src=".github/assets/settings.png" alt="The Settings card over the picture: loading screen, appearance, feature switches and updates" width="49%">
</p>
<p align="center"><sub>Launch animation · Frame generation · Sound and picture · The bottom bar and More · The delay meter, live · Settings</sub></p>

## Documentation

- [Frame generation in detail](docs/frame-generation.md) — how Neural and Lookahead work, and where the milliseconds go
- [Measurements](docs/measurements.md) — every number in this README, how it was taken, and what was rejected
- [Diagnostics](docs/diagnostics.md) — what each field in `live.log` means
- [Roadmap](ROADMAP.md) — what comes next, and what each item may cost while you play

## Built on

Tween is written against Apple's own frameworks, not on top of someone else's engine:

| Framework | What Tween uses it for |
|---|---|
| [VideoToolbox](https://developer.apple.com/documentation/videotoolbox) | Apple's [frame processor](https://developer.apple.com/documentation/videotoolbox/frame-processing) for the Neural method — the [low-latency interpolation configuration](https://developer.apple.com/documentation/videotoolbox/vtlowlatencyframeinterpolationconfiguration) — and H.264 encoding for Record and Record Compare |
| [Vision](https://developer.apple.com/documentation/vision) | [optical flow](https://developer.apple.com/documentation/vision/vngenerateopticalflowrequest) — the camera motion Lookahead warps with |
| [Metal](https://developer.apple.com/metal/) | every pixel: the NV12 shaders, the Lookahead warp, the split-screen composite, the colour grade |
| [CoreVideo](https://developer.apple.com/documentation/corevideo) | the card's buffers as GPU textures, with no copy at any point |
| [AVFoundation](https://developer.apple.com/documentation/avfoundation) | the capture card and the console's sound |
| [SwiftUI](https://developer.apple.com/documentation/swiftui) | the interface, Liquid Glass included |

The frame-generation API arrived in macOS 26; Apple introduced it in [WWDC25 session 300](https://developer.apple.com/videos/play/wwdc2025/300/).

## Project

```
Tween/            the app (Swift, Metal, no third-party code)
  Renderer.swift  the render thread: newest frame wins, frame generation, pacing
  Neural…/Look…   Apple's interpolation model; Vision flow + Metal warp
Support/          Info.plist (Game Mode keys)
scripts/          build-run.sh, package.sh, charts.py (draws the charts from measured numbers),
                  test.sh (logic tests), session-report.py (delay per play session), tsan.sh (race checker)
Tests/            the logic tests that test.sh runs against the app's real sources
.github/assets/   the images in this README
```

Nothing here is a port. Every line was written for this project; the only frameworks are Apple's.

## Acknowledgements

Inspired by [Veyra](https://github.com/Likely7/Veyra-NRVideo) and [PushFPS](https://github.com/DosukaSOL/PushFPS), which brought capture-card frame generation to console players. Tween is a separate, from-scratch Mac app and shares no code with them.

## License

Copyright 2026 Colin Jaxon (CJ). [FSL-1.1-ALv2](LICENSE.md): read it, learn from it, use it and modify it for anything except a competing product or service. Each version becomes Apache 2.0 two years after release.
