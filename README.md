<p align="center">
  <img src=".github/assets/banner.svg" alt="Tween" width="100%">
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?style=flat-square&logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-native-111?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Metal-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Status" src="https://img.shields.io/badge/status-early%20development-6b7280?style=flat-square">
</p>

**Tween** puts your console on your Mac through a capture card, with as little delay as the hardware allows, and generates the frames a 30 FPS game leaves out. It is built for Apple Silicon from the ground up: the picture never leaves the GPU's shared memory, frame generation runs on Apple's own interpolation model, and the interface is pure Liquid Glass.

## Why another one?

Capture-card frame generation took off with Windows apps. On the Mac they run as ports, with motion tracking on the CPU and little else. Tween starts from what a Mac is good at:

- **Zero-copy pipeline.** Frames go from the capture card to the screen, and through frame generation, in the same memory. No copies, no format conversions.
- **NV12 straight from the card.** 25% less data over USB than YUY2, turned into RGB on the GPU.
- **Newest frame wins.** Capture and drawing run on separate threads with a one-slot handoff, so delay can't build up over time.
- **Honest numbers.** *Signal* is what the console sends, *Game* is the real frame rate (repeats are detected from measured data and not counted), *Mac delay* runs from the frame reaching the Mac to it being on screen. The card's own delay is invisible to software, so Tween doesn't pretend to know it.
- **Game Mode ready.** Declared as a game so macOS can give it priority in fullscreen.

## Features

| | Status |
|---|---|
| Capture card picture and sound, 1080p60, NV12 | ✅ |
| **Mac delay** ~10 ms, or **~3.4 ms** fullscreen with **Instant** | ✅ |
| **Neural** frame generation: Apple's low-latency interpolation model, ~6.5 ms per frame | ✅ |
| Even frame pacing: 30 → 60, or **Double** (60 → 120), still screens and pauses left alone | ✅ |
| **Record Compare**: split-screen video, original vs Neural, 1080p60 | ✅ |
| Liquid launch animation with sound, Metal shaders, no files | ✅ |
| Settings: intro, theme (Auto / Light / Dark), Liquid Glass or Solid panels | ✅ |
| Live stats: signal, real game FPS, shown FPS, Mac delay | ✅ |
| Screenshots to Pictures/Tween | ✅ |
| **Motion guard** (Off / Gentle / Strong): skips the generated frame in very fast camera turns, no added delay | ✅ |
| Lower delay with Neural on | 🔜 next |
| **Flow**: fast GPU frame generation | 🧪 planned |
| **Lookahead**: experimental frame extrapolation for lower delay | 🧪 planned |

Every experimental feature is tested against *off* and only ships if it looks or feels better.

### About delay

Frame generation has to wait for the next real frame before it can make the one in between, so turning **Neural** on adds delay. In theory that's about 23 ms for a 30 FPS game; right now Tween measures about 45 ms more with Neural on, and closing that gap is the next job. Neural is off by default, and the stats always show the real cost. **Instant** and **Lookahead** exist to win that time back.

## Requirements

- A Mac with Apple Silicon, macOS 26 or later
- A USB capture card that shows up as a camera (UVC)
- Xcode 27 to build

## Build

```sh
git clone https://github.com/sjdsjadjajdjsa/tween.git
open tween/Tween.xcodeproj
```

Press **Run** (⌘R). The scheme runs a Release build. The first launch asks for camera access (that is the capture card's picture) and microphone access (its sound).

## Using it

Move the pointer to an edge of the window:

| Edge | Panel |
|---|---|
| Top | Live stats |
| Left | Frame generation (Neural, Smooth to, Motion guard) · Instant |
| Right | Sound |
| Bottom | Screenshot · Record Compare · Reconnect · Fullscreen (⌃⌘F) · Settings (⌘,) |

In the middle of the picture everything hides, including the pointer.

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
├─ FrameStats.swift         Live figures
├─ CompareRecorder.swift    Record Compare video (with Compare.metal)
├─ IntroView.swift          Launch animation (with Intro.metal)
└─ IntroSound.swift         Launch sounds, made in code
```

## Acknowledgements

Inspired by [Veyra](https://github.com/Likely7/Veyra-NRVideo) and [PushFPS](https://github.com/DosukaSOL/PushFPS), which brought capture-card frame generation to console players. Tween is a separate, from-scratch Mac app and shares no code with them.

## License

Copyright 2026 Colin Jaxon (CJ). Tween is released under the [Functional Source License, Version 1.1, ALv2 Future License](LICENSE.md) (FSL-1.1-ALv2): you can read, learn from, use and modify it for anything except a competing product or service. Two years after each version is released, that version becomes available under the Apache License 2.0.
