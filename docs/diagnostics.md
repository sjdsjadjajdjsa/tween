# Diagnostics

Tween writes down everything it measures, so a claim can be checked afterwards instead of trusted. The logs are plain text. They go to `~/Projects/Tween/Diagnostics/` when the source tree is there (that folder is git-ignored), and to `~/Library/Logs/Tween/` otherwise.

| File | What's in it |
|---|---|
| `live.log` | One line every 2 s (fields below). Trims itself past 4 MB |
| `gen.csv` | The per-gap breakdown for every generated frame over the last ~2 minutes, refreshed every 10 s |
| `formats.txt` | Every format the capture card offers, and the one Tween picked |
| `firstframe.txt` | What the card actually hands over: pixel format, size, and whether it's GPU-shareable memory |
| `dupdiff.txt` | How different consecutive frames are, which is how repeats are told from new frames |
| `motion.txt` | How fast the camera moved between real frames, and how many frames the motion guard skipped |

## `live.log` fields

| Field | Meaning |
|---|---|
| `signal` / `game` / `shown` / `gen` | frames per second: from the card, new game frames, on screen, generated |
| `guard` | generated frames the motion guard skipped, per second |
| `delay` | Mac delay: arrival → on screen, ms |
| `stamp` | the card's timestamp → arrival. Diagnostic only, because the card's stamps aren't real capture times |
| `instant`, `framegen`, `mguard`, `fullscreen`, `rec`, `win` | which settings were on, whether a recording ran, whether the window was visible |
| `audio` | `on/<frames written>/<queued ms>`, plus drops if any |
| `out` | the Mac's output device |
| `note` | what the last generated gap did: `ok 1/2`, `guard`, `instant` (predicted skip), `pre1/2` (its slot had passed), `nil1/2` (the model returned nothing) |
| `model` | median time of the model call alone, ms |
| `loc` | share of the frame moving on its own, per cent |
| `eng` / `wake` | the model's engine time, and how long the wait took to wake after it |
| `cad` | frame spacing on screen, median / p95, ms (16.7 for an even 60) |
| `drawable` | the window's pixel size |
| `mid … tot` | with frame generation on, per-gap averages: `mid` the whole generation step, `pool`/`proc` getting a buffer / the model, `q` arrival → render thread, `idle`, `est` the motion-guard estimate, `slp` the pacing sleep, `nd` waiting for a drawable, `pres` commit → screen, `busy` the whole render pass, `tot` arrival → screen |

## The diagnostics card

The chart button in the bottom bar (or a click on the stats pill) opens a live view. It shows the last two minutes of Mac delay with the average, and, with frame generation on, where the last two seconds went: the model, the queue, the pacing hold, the drawable and the commit to screen. With Neural on, **Measure frame quality** scores the model against a real frame it never saw (PSNR). The card is read-only, so opening it can't change the delay.

## Updates

*Check for Updates* in Settings asks GitHub for the newest release and compares the version numbers. If there is a newer one, it downloads the disk image, installs it in place and reopens. That is the **only** network traffic Tween ever makes, and it happens only when you press the button.

<img src="../.github/assets/settings.png" alt="The Settings card over the picture: loading screen, appearance, updates and reset" width="52%">
