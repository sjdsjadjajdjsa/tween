# Diagnostics

Tween writes everything it measures, so a claim can be checked afterwards instead of trusted.

Tween writes plain-text logs so a play session can be read back afterwards: to `~/Projects/Tween/Diagnostics/` when the source tree is there (that folder is git-ignored), otherwise to `~/Library/Logs/Tween/`.

| File | What's in it |
|---|---|
| `live.log` | One line every 2 s: signal, game, shown and generated FPS, model time per generated frame, guard skips, Mac delay, the audio output device, which settings were on, and with Neural the per-gap breakdown |
| `gen.csv` | The same breakdown for every generated frame, last two minutes |
| `formats.txt` | Every format the capture card offers and the one Tween picked |
| `dupdiff.txt` | How different consecutive frames are (how repeats are told from new frames) |
| `motion.txt` | How fast the camera moved between real frames, and how many the motion guard caught |

## The diagnostics card

The chart button in the bottom bar opens a live view: the last two minutes of Mac delay, the average, and (with Neural on) where the last two seconds went — the model, the queue, the pacing hold, the drawable and the commit to screen. It is read-only, so opening it can't change the delay.

### Settings

**Updates** live in the card too: *Check for Updates* asks GitHub for the newest release, compares versions numerically, and - if there is a newer one - downloads the disk image and installs it in place, then reopens. That is the **only** network traffic Tween ever makes, and it happens only when you press the button.

Settings is a **glass card over the picture** - the same `.glassEffect` treatment as the panels, because the picture is what the glass refracts (⌘, or the gear opens it, `Esc`/click away closes it). *Reset to defaults* sits at the bottom.

<img src=".github/assets/settings.png" alt="The Settings window: glass panel with Loading screen, Appearance and Reset sections, and the version at the top right" width="52%">
