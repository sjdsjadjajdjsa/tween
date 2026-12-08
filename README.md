<p align="center">
  <img src=".github/assets/banner.svg" alt="Tween" width="100%">
</p>

<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111?style=flat-square&logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-native-111?style=flat-square">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI%20%2B%20Metal-F05138?style=flat-square&logo=swift&logoColor=white">
  <img alt="Status" src="https://img.shields.io/badge/status-early%20development-6b7280?style=flat-square">
</p>

**Tween** puts your console on your Mac through a capture card, with as little delay as the hardware allows, and (soon) generates the frames a 30 FPS game leaves out. It is built for Apple Silicon from the ground up: the picture never leaves the GPU's shared memory, frame generation runs on the Neural Engine, and the interface is pure Liquid Glass.

## Why another one?

Capture-card frame generation took off with Windows apps. On the Mac they run as ports, with motion tracking on the CPU and little else. Tween starts from what a Mac is good at:

- **Zero-copy pipeline.** Frames go from the capture card to the screen in the same memory. No copies between CPU and GPU.
- **Raw YUY2.** Tween takes the card's own pixel format and converts it on the GPU, skipping macOS's CPU conversion.
- **Newest frame wins.** Capture and drawing run on separate threads with a one-slot handoff, so delay can't build up over time.
- **Honest numbers.** *Signal* is what the console sends, *Game* is the real frame rate (repeated frames are detected and not counted), *Mac delay* is measured from frame arrival to on screen.
- **Game Mode ready.** Declared as a game so macOS can give it priority in fullscreen.

## Features

| | Status |
|---|---|
| Capture card picture and sound, 1080p60 | ✅ |
| Live stats: signal, real game FPS, Mac delay split into capture and display | ✅ |
| NV12 straight from the card: ~25 ms Mac delay, no frame gen, windowed | ✅ |
| **Instant** mode (show frames without waiting for the screen's refresh) | ✅ |
| Edge panels: stats (top), sound (right), frame gen (left), controls (bottom) | ✅ |
| Screenshots to Pictures/Tween | ✅ |
| **Neural** frame generation (Apple Video Toolbox, Neural Engine) | 🔜 next |
| **Auto Pace**: adapts to 30 / 60 / uneven games by itself | 🔜 |
| Liquid chrome launch animation | 🔜 |
| **Flow**: fast GPU frame generation | 🧪 planned |
| **Lookahead**: experimental frame extrapolation for lower delay | 🧪 planned |

Every experimental feature is tested against *off* and only ships if it looks or feels better.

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
| Left | Frame generation |
| Right | Sound |
| Bottom | Screenshot · Reconnect · Fullscreen (⌃⌘F) |

In the middle of the picture everything hides, including the pointer.

## Project layout

```
Tween/
├─ TweenApp.swift          App entry, window style
├─ ContentView.swift       Picture, edge panels, glass UI
├─ TweenModel.swift        State shared with the UI
├─ CaptureEngine.swift     Capture card video + sound (AVFoundation)
├─ Renderer.swift          Zero-copy Metal display, render thread
├─ Shaders.metal           YUY2 / NV12 → RGB on the GPU
├─ DuplicateDetector.swift Tells new game frames from repeats
└─ FrameStats.swift        Live figures
```

## Acknowledgements

Inspired by [Veyra](https://github.com/Likely7/Veyra-NRVideo) and [PushFPS](https://github.com/DosukaSOL/PushFPS), which brought capture-card frame generation to console players. Tween is a separate, from-scratch Mac app and shares no code with them.
