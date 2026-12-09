# Roadmap

Tween's one rule: **nothing ships that adds delay, stutter or a noticeable CPU or memory cost.** Each item below is checked in real play, against the same session with it switched off, before it goes in. If it costs anything, it doesn't ship.

## Now: two open questions

- **Frame quality number.** The PSNR check is built into the diagnostics card; the README needs one measured result.
- **90 beta**: keep it or drop it, after it has been judged in real play.

## Shipped

- **Mini window** (2026-12-09), ⌃⌘P or the bottom bar's Mini button. Real play: 110 s in mini at 4.8 ms delay and 60 shown, with frame generation paused. Neural came straight back at full size, with no warm-up.
- **Volume boost**, **Auto lip sync** and **Night mode** (2026-12-09), in the Sound panel. Real play: picture delay 37.5 ms vs 37.7 before, 60 shown, no audio drops after startup.

## Next: new features, in order

| | Feature | What it does | Cost while you play |
|---|---|---|---|
| 1 | **Interactive Compare** | Freeze the picture and drag a divider between the real frame and the generated one. | None: it only runs while frozen |
| 2 | **Live Text on a frozen frame** | Select, copy or translate text from the game (codes, signs, menus) with the Mac's own Live Text. | None: it runs only on the frozen still |
| 3 | **Shortcuts** | Record, screenshot and switch methods from macOS Shortcuts, Siri or a Stream Deck. | None until it's called |
| 4 | **Share after recording** | The macOS share sheet (AirDrop, Messages) on a clip you just saved. | None |
| 5 | **Vertical Compare clip** | A 9:16 split-screen for Shorts and TikTok. | Same as Record today, only while recording |
| 6 | **Loopback delay test** | Plug the Mac's HDMI out into the capture card; Tween flashes a patch and times its return, giving the card's own delay. | None: it's a test mode |

Lip sync (shipped) and ideas 2, 4 and 5 come from features in the Windows apps [PushFPS](https://github.com/DosukaSOL/PushFPS) and [Veyra](https://github.com/Likely7/Veyra-NRVideo). Tween builds its own versions from scratch and shares no code with them.

## On hold

- **HUD Hold.** An automatic version for the crosshair (Crosshair Hold) was built and removed on 2026-12-09: in real play it pasted background into fast turns, and Apple's model already keeps a dot crosshair clean. Only worth retrying as hand-drawn boxes, if HUD smear ever becomes a real complaint.

## Engine work

- **A perfectly even 60.** During play Apple's model needs 12-15 ms of a 16.7 ms slot, which leaves about 3 ms to spare. Running the model at half size would fix that. It needs the frames scaled in Metal, because the capture thread's buffers can't be locked on the render thread.
- **Lighter on the CPU.** Tween uses about 39 % of one core with Neural on. The goal is to find where that goes: the render thread's waits, the per-frame grids and the stats timer.
- **Lookahead**: work out why `shown=0` appeared in long stretches of its first ride, then tune the prediction on real gameplay.

## Not planned

Streaming to Twitch and similar sites, scenes, mixers and mic filters: they add weight to a viewer that is meant to stay small. **Upscaling** is out because Apple's low-latency scaler refuses a 1080p source. **Remote Play and other streaming sources** are out because Tween is a capture-card viewer.
