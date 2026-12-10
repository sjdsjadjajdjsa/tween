# Roadmap

Tween's one rule: **nothing ships that adds delay, stutter or a noticeable CPU or memory cost.** Each item below is checked in real play, against the same session with it switched off, before it goes in. If it costs anything, it doesn't ship.

## Now: two open questions

- **Frame quality number.** The PSNR check is built into the diagnostics card; the README needs one measured result.
- **90 beta**: keep it or drop it, after it has been judged in real play.

## Shipped

- **Neural size Full / Fast** (2026-12-09): Fast makes the in-between frames at 720p, scaled in Metal. Same-launch real play: model 5.5 ms vs 15.9, delay 36.3 vs 36.9 ms, 60 shown both. CJ: "looks fine". This replaces the "perfectly even 60" engine item.
- **Real-time pacing and the Mac busy hint** (2026-12-09), each with a switch in Settings → Features. Same-launch real play: spacing p95 23.9 ms with real-time pacing on and 25.1 with it off, at 37.3 / 37.5 ms delay and 60 shown.
- **New look** (2026-12-09): the loading screen's drops are clear water on a deep blue-black sky (smooth joins, no stray glints), and every panel and Settings uses one grouped layout with each note under its control. Panels that are too tall for the window now scroll instead of pushing the picture down. Real play: commit → screen 4.6 ms with the new panels against 4.5 before, delay unchanged.
- **Strength controls** (2026-12-09): Night mode and Deband at Low / Medium / High (Medium is the original), and a ±40 ms lip sync fine-tune on top of Auto. At Medium and Auto nothing changes. CJ: "look pretty good". The one launch with them showed 41.7 ms against 39.7 the launch before, with identical settings and shader work, so a same-launch on/off A/B is still owed.
- **Bottom bar More button** (2026-12-09): four everyday buttons plus a **More** panel for the rest; Settings → Features → More button puts them back in one row. Real play: Neural 39.7 ms delay, 60 shown, against 39.3 ms in the launch before.
- **Live Text, Shortcuts, Share after recording, Vertical Compare clips and the Loopback delay test** (2026-12-09), each with its own switch in Settings → Features. Real play with them built in: Neural 38.3 ms delay and 60 shown, the same as the launch before (38.3). Each one still needs a hands-on try.
- **Interactive Compare** (2026-12-09), ⌃⌘C or the bottom bar's Compare button. Real play: Neural 37.4 ms delay and 60 shown in the same session it was used in, against 37.5 ms in the session before it existed.
- **Mini window** (2026-12-09), ⌃⌘P or the bottom bar's Mini button. Real play: 110 s in mini at 4.8 ms delay and 60 shown, with frame generation paused. Neural came straight back at full size, with no warm-up.
- **Volume boost**, **Auto lip sync** and **Night mode** (2026-12-09), in the Sound panel. Real play: picture delay 37.5 ms vs 37.7 before, 60 shown, no audio drops after startup.

## Next: new features

All approved features are built. Each one has its own switch in Settings → Features.

Lip sync, Live Text, Share after recording and the vertical Compare clip come from features in the Windows apps [PushFPS](https://github.com/DosukaSOL/PushFPS) and [Veyra](https://github.com/Likely7/Veyra-NRVideo). Tween builds its own versions from scratch and shares no code with them.

## On hold

- **HUD Hold.** An automatic version for the crosshair (Crosshair Hold) was built and removed on 2026-12-09: in real play it pasted background into fast turns, and Apple's model already keeps a dot crosshair clean. Only worth retrying as hand-drawn boxes, if HUD smear ever becomes a real complaint.

## Engine work

- **Lighter on the CPU.** Tween uses about 39 % of one core with Neural on. The goal is to find where that goes: the render thread's waits, the per-frame grids and the stats timer.
- **Lookahead**: work out why `shown=0` appeared in long stretches of its first ride, then tune the prediction on real gameplay.

## Tried and not built

- **Apple's AI denoise** (VideoToolbox temporal noise filter): it wants two future frames (~33 ms of delay), or ~8 ms per frame without them, to clean a console picture that has almost no noise.
- **RIFE** as a second frame-gen engine (MIT, converted to Core ML): correct, but 14 ms per frame at 1024x576 on the GPU against 4 ms for Apple's model at the same size.

## Not planned

Streaming to Twitch and similar sites, scenes, mixers and mic filters: they add weight to a viewer that is meant to stay small. **Upscaling** is out because Apple's low-latency scaler refuses a 1080p source. **Remote Play and other streaming sources** are out because Tween is a capture-card viewer.
