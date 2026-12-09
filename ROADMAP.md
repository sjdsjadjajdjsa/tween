# Roadmap

Tween's one rule: **nothing ships that adds delay, stutter or a noticeable CPU or memory cost.** Each item below is checked in real play, against the same session with it switched off, before it goes in. If it costs anything, it doesn't ship.

## Now: two open questions

- **Frame quality number.** The PSNR check is built into the diagnostics card; the README needs one measured result.
- **90 beta**: keep it or drop it, after it has been judged in real play.

## Next: new features, in order

| | Feature | What it does | Cost while you play |
|---|---|---|---|
| 1 | **Volume boost** | The volume slider goes past 100 %, up to 200 %, for quiet games and quiet speakers. Loud peaks are rounded off smoothly instead of crackling. | None: a multiply in the audio path that already runs |
| 2 | **Auto lip sync** | Holds the sound back by the measured picture delay, so gunshots and voices line up with Neural's picture. | None on the picture. A few KB of audio buffer |
| 3 | **Night mode** | Evens out the sound for late-night play: explosions come down, voices come up. | None: same audio path, no extra buffering |
| 4 | **Mini window** | A small always-on-top Tween in a corner while you work in other apps. | Lighter than the full window: frame generation pauses while it's mini |
| 5 | **Interactive Compare** | Freeze the picture and drag a divider between the real frame and the generated one. | None: it only runs while frozen |
| 6 | **Live Text on a frozen frame** | Select, copy or translate text from the game (codes, signs, menus) with the Mac's own Live Text. | None: it runs only on the frozen still |
| 7 | **Shortcuts** | Record, screenshot and switch methods from macOS Shortcuts, Siri or a Stream Deck. | None until it's called |
| 8 | **Share after recording** | The macOS share sheet (AirDrop, Messages) on a clip you just saved. | None |
| 9 | **Vertical Compare clip** | A 9:16 split-screen for Shorts and TikTok. | Same as Record today, only while recording |
| 10 | **Loopback delay test** | Plug the Mac's HDMI out into the capture card; Tween flashes a patch and times its return, giving the card's own delay. | None: it's a test mode |

Ideas 2, 6, 8 and 9 come from features in the Windows apps [PushFPS](https://github.com/DosukaSOL/PushFPS) and [Veyra](https://github.com/Likely7/Veyra-NRVideo). Tween builds its own versions from scratch and shares no code with them.

## On hold

- **HUD Hold.** An automatic version for the crosshair (Crosshair Hold) was built and removed on 2026-12-09: in real play it pasted background into fast turns, and Apple's model already keeps a dot crosshair clean. Only worth retrying as hand-drawn boxes, if HUD smear ever becomes a real complaint.

## Engine work

- **A perfectly even 60.** During play Apple's model needs 12-15 ms of a 16.7 ms slot, which leaves about 3 ms to spare. Running the model at half size would fix that. It needs the frames scaled in Metal, because the capture thread's buffers can't be locked on the render thread.
- **Lighter on the CPU.** Tween uses about 39 % of one core with Neural on. The goal is to find where that goes: the render thread's waits, the per-frame grids and the stats timer.
- **Lookahead**: work out why `shown=0` appeared in long stretches of its first ride, then tune the prediction on real gameplay.

## Not planned

Streaming to Twitch and similar sites, scenes, mixers and mic filters: they add weight to a viewer that is meant to stay small. **Upscaling** is out because Apple's low-latency scaler refuses a 1080p source. **Remote Play and other streaming sources** are out because Tween is a capture-card viewer.
