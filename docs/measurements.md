# Measurements

Every number in the README comes from a run below, taken with the app running against a real console (Xbox Series S) on a real capture card. The hardware was a Mac mini (Apple Silicon, 24 GB), a ~255 Hz monitor, and a MacroSilicon USB capture card at 1080p60. Tween writes the raw figures to its own logs (see [Diagnostics](diagnostics.md)).

## Mac delay: from the frame reaching the Mac to it being on screen

| Setup | Mac delay |
|---|---|
| Windowed, vsync | ~10.5 ms |
| Fullscreen, vsync | ~10.2 ms |
| Windowed, Instant | ~4.8 ms |
| **Fullscreen, Instant** | **~3.4 ms** |
| Lookahead (first real-play ride) | p50 4.6, mean 5.3, p90 6.6 ms |
| **Neural, fullscreen, Instant** | **~37 ms** (36.9 on a calm scene, 37-39 in play) |

The capture card's own delay (HDMI in to Mac) is invisible to software. Its timestamps tick at an exact 1/60 s and are not real capture times, so Tween measures from the frame's **arrival**.

<img src="../.github/assets/delay.svg" alt="Mac delay by method: Off 3.4 ms, Lookahead 5 ms, Neural 37 ms" width="100%">

## Where Neural's delay goes

| Part | ms | Notes |
|---|---|---|
| Apple's model | 12-15 | 7-8 ms in a bare probe; slower while the display is being driven, because the two share memory bandwidth |
| Even-spacing hold | 16.7 | half a 30 FPS gap, so generated and real frames come out evenly spaced |
| Queue + timer | ~1.8 | ~1 ms queue (it was 10-22 before the queue fix), ~0.8 ms of `usleep` overshoot |
| Commit → on screen | 4-4.8 | with Instant |

That sums to ~37 ms. Interpolation can't go below this: it always waits for the next real frame. Lookahead is the way under it.

## Frame spacing (a 30 FPS game shown at 60)

| Method | Shown | Median | p95 |
|---|---|---|---|
| Off | 60 | 16.6 ms | 19.4 ms |
| Neural | 60 | 16.8 ms | 23.9 ms |

After the pacing fix, the generated frame is presented *on* its slot instead of a draw late: shown fps went 56 → 60, p95 25.9 → 23.9 ms, for +0.6 ms of delay.

## Targets

| Target | Generated per gap | Shown | Delay |
|---|---|---|---|
| 60 | 1 | 60 | 36.9 ms |
| 90 beta | 1-2, best effort | ~75 | ~41 ms |

## Motion guard

Over 11,700 real-play gaps with *Gentle*, the guard skipped 25 generated frames (0.2 %). Its limits were set from real play: an earlier *Gentle* skipped 27 % of frames in open-world scenes, and the skips themselves were felt as stutter.

## Cost to the Mac

- **CPU:** 38-41 % of one core with Neural and the guard on (sampled with `ps`).
- **Memory:** ~265 MB resident, ~355 MB footprint including GPU buffers; flat after a few minutes of warm-up. `leaks` finds nothing of Tween's.
- **Recording:** in v1.1, **+6 ms while it ran**: fullscreen Neural play went from 36.2 to 42.6 ms, all of it in the commit → screen step (present 2.6 → 8.9 ms, `live.log`, 2026-12-09). The cause was not the encoder but the **recording badge**: its pulsing dot, and the Liquid Glass under it re-blurring the moving picture, make macOS composite every frame instead of sending Tween's frames straight to the display. Measured offline in fullscreen: no badge 3.1 ms, a still plain badge 3.1, a still glass badge 7.3, a pulsing badge 9.1. Since 1.2 the badge is still and plain, and recording itself writes NV12 straight from one compute pass (0.1-0.2 ms GPU, about half the CPU of the old BGRA path). Expected cost now: ~0 ms, **still to be confirmed in real play** with `scripts/session-report.py`. The earlier 1.7 ms figure came from a windowed session, where macOS composites anyway.
- **Sound:** 13.8 ms card input buffer and an 11.2 ms output buffer (USB DAC); Tween's own queue stays at 11-21 ms and can't grow.

## The delay does not drift

Median Mac delay for every minute of a 45-minute Neural session, from Tween's own log. A flat line means nothing builds up over time.

<img src="../.github/assets/stability.svg" alt="Median Mac delay per minute over a 45-minute session: flat at about 36 ms" width="100%">

## Tried and rejected

- **A third drawable**: +4.4 ms of delay.
- **Pacing off the card's own repeat**: p95 frame spacing went to 45 ms.
- **Dropping a late generated frame**: p95 47 ms, and shown fps fell to ~54.
- **Phases 0.25 and 0.75**: one 0.75 frame costs 27-28 ms; each extra phase adds ~10 ms.
- **Half-size interpolation, attempt one**: the capture buffers can't be locked on the render thread, so generation silently stopped. It needs scaling in Metal (see the [roadmap](../ROADMAP.md)).
- **Adaptive sharpening**: less edge energy than the shipped sharpener at a lower setting, and no evidence of fewer halos.
- **Instant Replay**: about +3 ms of delay in real play, so it was removed.

The charts are drawn by `scripts/charts.py` from the numbers on this page. Change a number there and re-run it; the SVGs are never edited by hand.
