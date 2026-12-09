# Measurements

Every number in the README comes from one of the runs below, taken with the app running against a real console on a real capture card.

Capture-card frame generation started on Windows, and that is still where it is most developed. Tween is the Mac answer: written for macOS and Apple Silicon, for the whole path from the card to the screen, and built so the delay is a number you can watch instead of a claim you have to trust.

- **Written as a Mac app, not ported to one.** Swift, Metal and Apple's own model: no compatibility layer, no Windows app in a VM, nothing to install beside it. The Windows projects offer macOS as a smaller preview port.
- **Delays, not adjectives.** 1080p60 arrives at the Mac and is on screen **~3.4 ms** later. **Neural** fills the gaps in a 30 FPS game for **~35–39 ms** — the model's real cost, measured every frame. **Lookahead** predicts instead and lands at **~5 ms**.
- **It gets better with the hardware.** The generated frame comes from Apple's low-latency interpolation model on the Neural Engine, not from a CPU fallback three generations behind.

- **Zero-copy pipeline.** Frames go from the capture card to the screen, and through frame generation, in the same memory. No copies, no format conversions.
- **NV12 straight from the card.** 25% less data over USB than YUY2, turned into RGB on the GPU.
- **Newest frame wins.** Capture and drawing run on separate threads with a one-slot handoff, so delay can't build up over time.
- **Honest numbers.** *Signal* is what the console sends, *Game* is the real frame rate (repeats are detected from measured data and not counted), *Mac delay* runs from the frame reaching the Mac to it being on screen. The card's own delay is invisible to software, so Tween doesn't pretend to know it.
- **Game Mode ready.** Declared as a game so macOS can give it priority in fullscreen.

## The delay does not drift

Median Mac delay for every minute of a 45-minute session of a 30 FPS game, straight from Tween's own log. Flat means the pipeline does not accumulate anything.

<img src="../.github/assets/stability.svg" alt="Median Mac delay per minute over a 45-minute session: flat at about 36 ms" width="100%">
