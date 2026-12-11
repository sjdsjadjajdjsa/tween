# Tween: handoff for any AI coding agent

**This is the canonical handoff** — read it before touching anything: who the owner is and how they work, what Tween is, the hardware, every measurement, what was decided and why, what is open, and the attempts that failed so they are not repeated blind.

(Some tools look for a file called `CLAUDE.md`; that file is a two-line pointer to this one. Everything lives here, in the vendor-neutral name.)


Read this first. It sums up everything decided so far, so a new session can pick up without the old chat.

## Pick up here (2026-12-11, after v1.3)

**Tween 1.3 is released** (Latest on GitHub, `Tween-1.3.dmg`, build 4), and its trailer is posted on X. main is clean and pushed; all 1127 checks pass. CJ paused the project here and plans to pick it up in a **different coding tool**, so this section is written for a fresh agent with no chat history. The rest of this file is the full record, newest first; search it before proposing anything (`grep -n -i "<idea>" AGENTS.md`), because several ideas were already built and removed.

**What 1.3 shipped** (release notes on the v1.3 page): redesigned Liquid Glass panels and accent colours, a first-launch tutorial, the status pill (Smooth / Mac busy / Uneven / Game dipping / Overloaded), Size Auto + Balanced, Motion guard levels, Still guard, one in-between frame per dropped game frame, Frame Gen Reset, Sound looks + Dialogue boost, the OKLab grade + Pop look + Colour pop, and the stability work from the Gemini pass.

**How CJ works (from past sessions; these rules are his, follow them):**
- **No added cost.** Every change that touches the picture or timing gets a same-launch real-play A/B against Off (compare `Diagnostics/live.log`, window in front). If it adds delay or stutter, CJ wants it **removed**, not kept as an option.
- **Never quit, relaunch or reinstall Tween without asking**, even after an install was approved: he may be mid-game, and the capture card has one user. Verify through `live.log` and `defaults`, not restarts. Never steal focus or activate the window while he plays, and keep heavy work `nice`'d.
- **No screenshot or screen-recording runs** of his screen unless he asks. If he does: say exactly what will happen first, one short step at a time, check for his messages between steps, and stop the moment he says stop. He often steers from his iPad while fullscreen, and messages sent while a long command runs can't reach the agent. Only clean pictures ever go on GitHub.
- **Read him literally**, restate a request in one line when it could be read two ways, and check before telling him something exists. Short, plain answers. Ask before publishing a release or posting anything.
- Code he shares from friends' repos is meant to be built into Tween, not run beside it. Never use GPL code (PushFPS and Veyra are GPL: ideas only).

**Everyday commands:**
- Tests: `zsh scripts/test.sh`. Install into /Applications and relaunch: `zsh scripts/build-run.sh` (**ask CJ first**). DMG: `zsh scripts/package.sh` → `dist/Tween-X.dmg` (it briefly opens a Finder window to lay out the DMG). Release: bump `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.pbxproj`, package, `gh release create vX dist/Tween-X.dmg --notes-file …`; the in-app updater reads GitHub's latest release.
- Logs: `Diagnostics/live.log` (every 2 s), `gen.csv`, `python3 scripts/session-report.py --last 2` for an A/B. Live switches without a restart: `defaults write io.github.sjdsjadjajdjsa.tween adaptivePacing -bool false` (also `realtimePacing`, and `trailerTake -string panels|accents|tutorial|reset|pill|sound|picture|settings` to play one UI moment for a recording).

**Open, in rough order (none is urgent):**
1. **README stills**: the More, Settings and Diagnostics pictures still show the pre-1.3 look. Retake only when CJ wants to, and only clean frames.
2. **A/Bs still owed**: `adaptivePacing` off vs on (same launch, same camera spin), and the Strength controls launch that read 41.7 vs 39.7 ms.
3. **Game dipping threshold**: right after a take it showed "Game dipping" with the game at 28-30 fps (~4 % long gaps). That was most likely real, but if CJ sees it while play feels smooth, raise `GameDipWatch.setShare` (0.06) to ~0.08.
4. **Still guard** is not yet tuned on the real card's frames; **picture presets** were tuned on a synthetic chart and want CJ's real GTA screenshots.
5. The audit items under "Audit, reported and not fixed" below, and `ROADMAP.md`.
6. CJ's own /Applications Tween is the pre-release build labelled 1.2: Settings → Check for Updates moves it to 1.3 (his call).

**Outside this repo:**
- `~/Projects/tween-promo` (not a git repo): both promo videos. The 1.3 trailers come from `plan13.py` → `render13.sh` / `render13-vertical.sh` → `~/Movies/Tween/Tween 1.3 Trailer.mp4` and `… Vertical.mp4` (the vertical one isn't posted yet). Footage and CJ's rules for it: `FOOTAGE-1.3.md`. **Never upload either trailer anywhere** (the song is copyrighted); CJ posts them himself.
- `~/Projects/tween-edit`: CJ's own edit toolkit (`make.sh`).
- `CLAUDE.md` is only a pointer to this file. Claude Code also kept a private memory outside the repo; everything in it that matters is in the rules above.

## Where things stood (2026-12-09 evening, after v1.2)

**History.** main is clean and pushed. Plan file: CJ's approved six-item plan (bottom bar, strength controls, Mac busy, AI denoise, half-size Neural, RIFE). Done so far:
1. **Bottom bar More button**: shipped (2412e7a). See "Bottom bar More button".
2. **Strength controls** (night mode, deband, lip sync fine-tune) and a UI tidy: shipped (6384f36). See "Strength controls and UI tidy".
3. **Real-time pacing + Mac busy hint**: shipped (f20cbaf). See "Real-time pacing and the Mac busy hint". In CJ's 5:41 PM launch the hint read `busy=yes` in ~250 lines: the model sat at 15.5-16.3 ms (against 10-13 in earlier sessions) with the Claude app (~27 % CPU) and Vorssaint (~11 %) running alongside. A 104 s fullscreen stretch ran at 53 shown with spacing p95 49 ms, and CJ felt it as laggy. Real-time pacing on or off made no difference there.
4. **Apple AI denoise** (`VTTemporalNoiseFilter`): probed and **not built**. See "AI denoise probe".
5. **Half-size Neural**: shipped as **Size: Full / Fast**. See "Neural size Full / Fast".
6. **RIFE as Core ML**: licence checked (MIT), converted and measured, **not built into Tween**: ~3.4x slower than Apple's model at the same size. See "RIFE probe".
- Also today (other session): grouped glass panels, the Clear water intro, new README stills (f5b5e81, dc14f58, 02a0813).
- **CJ's sign-off (2026-12-09, end of day):** the plan is complete. The intro "feels good", and the strength controls, Fast and every Frame Gen setting felt "decent enough" in play, with CJ's own settings feeling best. Nothing is open from this plan. If CJ reports lag later, check `busy=` and the model time in `live.log` first, and suggest Size → Fast.

## Gemini optimization pass (2026-12-09 night, merged)

CJ ran Gemini 4 Neon in OpenCode on the branch `gemini-optimize`, starting from the tag `before-gemini`. There were 9 commits: adaptive pacing (`adaptivePacing`, on by default; it smooths the capture gap and shifts the generated and real frames earlier by the model's spare time, so spacing stays even), an Auto Neural size, Lookahead flow at 960x540, no heap allocations in AudioOut, off-thread log writes, a half-precision display pass, lazy CIContext and right-sized pools, and SIMD in the motion guard. The build is clean and all 1000 checks pass (most of the jump from 157 is checks inside loops).
- **Measured (`session-report.py`):** Full ~36 ms delay and spacing p95 ~20.7 over 2-3 minute stretches (before: 37-38 and 23.5). Fast was 27.9-28.8 ms, 90-fast reached 90 shown, and Lookahead reached 43 fps, **but each of those comes from only 14-20 s of play**. Longer Lookahead stretches stayed at 33. Present rose to ~7.5 ms in a few stretches (normally ~4.5). There is **no same-launch A/B of `adaptivePacing` off yet**: do one with `defaults write io.github.sjdsjadjajdjsa.tween adaptivePacing -bool false`. Gemini's claim of CPU 39 % → 25 % is not in the logs.
- **First GTA 6 session after the merge (7:39 PM):** "the delay feels so much better". `busy=yes` showed only in the first ~2 minutes (model ~15.6-16 ms at Full), then the model settled at ~12. CJ sees the character's head glitch a bit more in camera spins. Checked: Gemini's motion-guard rewrite is mathematically identical (exact early-exit bound plus SIMD, with an unchanged grid); the model's inputs and phase are unchanged on Full; the pool's minimum went 10 → 6, but draws keep their textures until the GPU finishes, so buffers aren't reused early. **No code cause found.** The next check is a same-spin A/B with `adaptivePacing` off. Lookahead and Target 90 are now labelled **beta** in the app and the README. The tests' build copy of Tween.app is deleted after each check, so Spotlight only finds /Applications.
- **After that (CJ's asks):** Motion guard is now **Off / Low / Medium / High**. Low = the old Gentle and stays the default; High = the old Strong; Medium is 168 px / 25 / 25 % without `holdNext`. Stored "gentle"/"strong" are read as low/high (`TweenModel.guardLevel`). **Size Auto is the default** (a stored Full or Fast is kept). The edge panels' explanations moved into hover tooltips (`PanelToggle(help:)`), which took Frame Gen from 589 to 427 pt. Sound + Picture sit side by side when they don't fit stacked (`EdgeColumn(sideBySide:)`), and the first window is 1600x900. Sizes were measured offscreen with `ImageRenderer` (glass doesn't render there, but sizes do); the real look still needs a `TWEEN_SHOT` check.
- **Picture presets reworked (2026-12-09, 8 PM):** the "Custom" bug was Sharpen: it lives in the Frame Gen panel but counted as part of the Look, so moving it there flipped Picture to Custom. Sharpen is no longer part of a Look. Saved Looks with the old preset values (named or "custom") move to the new values on launch. The grade (`tween_grade_colour`) is now OKLab: warmth is a luminance-kept white balance; contrast is an S-curve on OKLab L pivoted at mid-grey (L 0.6), eased on intense colours; saturation and vibrance scale chroma at fixed hue and L, with vibrance at a third on skin hues (~55°); out-of-gamut colours are fitted by a chroma search, giving back lightness first, so a colour is never weaker than the game's own. Run per pixel it cost ~0.65 ms per 1080p frame (old: 0.12), so it is **baked into a 33³ rgba16F LUT** (`ColourLUT.swift`, built on settings change; bound at fragment texture 3 and record_kernel texture 7). On a synthetic chart against the old maths (Vivid): hue shift 3.3° → 0.2°, skin colour ×1.43 → ×1.24, clipped pixels 31 % → 16 %. The presets were tuned on that chart only; **CJ's real GTA screenshots are still wanted** to fine-tune (the comparison tool lives in the session scratchpad; rebuild it from this note if needed). Also: Method's segment reads "Lookahead" again ("Lookahead beta" overflowed the panel; the note says Beta), and `build-run.sh` deletes the DerivedData copy after installing, so Spotlight finds one Tween.
- **Still guard (CJ's ask, evening of 2026-12-09):** HUD that should stay still (phone, map, notifications, crosshair) shook in generated frames. `StillGuard.swift` + the `tween_still_*` kernels copy what stayed put between the two real frames into the generated frame, in place, before the pacing sleep: per 8x8 block the largest change, spread over `radius` neighbour blocks (so a thin thing moving through keeps its in-between position), and for Medium/High a per-pixel version (stayed the same `persistence` pairs in a row, `minStill` of its 3x3 still, and only where its 8x8 area has detail, never flat sky). Low r=3, Medium r=2 + pixels, High r=1 + looser pixels. Queued without waiting on the renderer's own queue (the draw runs after it); waits only while recording, since the recorder has its own queue. Off by default. Synthetic test: phone ≥98 % restored, background untouched, bar kept, crosshair at High; 0.4-0.5 ms GPU. `live.log` shows `still=<level>:<share of still blocks>%/<GPU ms>` (`-1.00ms` = couldn't run). **Not yet tuned on the real card's frames** (capture compression noise could make the 5/255 threshold too tight): check `still=` with the phone open.
- **Crash on switching Size to Auto (2026-12-09 21:35 and 2026-12-10 02:18):** the second report is `BUG IN CLIENT OF LIBMALLOC: memory corruption of free block` (main thread, in CA layer filters), with a new model mid-load (Espresso compile under `startSession`) on another thread. live.log: Auto loaded Full at 02:18:25, read Mac busy at :31, stepped to Balanced, crash at :36. So the old model was stopped while making frames at Full (~16 ms, some past the 30 ms timeout). `NeuralInterpolator.stop()` used to call `endSession` at once on the main thread. A frame that `midpoint` had given up on could still be running in VideoToolbox, and a model still in `startSession` could be ended under it. Now: `inFlight` DispatchGroup (entered per `process`, left in its callback), `sessionOpen` (only a session whose start has returned is ended by `stop`; a loading one ends itself), and teardown on a background queue after `processLock` + `inFlight`. Auto and Mac-busy also judge only while the model is ready, so a Size change starts a fresh judgement. Not reproduced: a stress run (40 rounds of stop mid-load/mid-frame with 3 models hogging the Neural Engine) survived on old and new code alike, so this is the most likely cause, not a proven one. If it crashes again, read the newest `~/Library/Logs/DiagnosticReports/Tween-*.ips` first.
- **Side-by-side panels closed on hover (bug CJ hit, 2026-12-10):** c5f6efc put Sound and Picture side by side below 980 pt, but `isOnPanel` still kept the trailing edge open only within a fixed 340 pt, so moving toward Sound closed both. The leading and trailing columns now measure their width (`onGeometryChange`), and the hover area is that width + 14 margin + 24 slack (at least the old 360/340). When changing panel layout, check the hover area as well as the screenshot. Then (CJ, same day: "anywhere along an edge opens it") each panel opens only from the part of the edge where it appears: `EdgeHover.opens` / `keepsOpen` (ContentView.swift), from each panel's measured size (`panelSizes`, rough guesses until first shown). Pill and bar are centred top/bottom, side columns centred left/right; corners open nothing. Leaving a panel closes it after 220 ms (no flicker brushing its edge); open/close animation is `.smooth(0.32)`, no bounce. Tests: "panels open only where they appear".
- **Colour pop + Pop look (CJ's ask, 2026-12-10):** CJ: GTA 6 looks warm and its trees aren't green; wanted greens, pinks and cyans to pop, in Vivid or a new crazy preset. Measured CJ's 3 raw screenshots (Pictures/Tween, saved as the card sent them): greys neutral (no cast), foliage at OKLab hue ~90-130° with chroma ~0.05 (olive). `ColourParams.pop` (0...1, in the LUT so no per-pixel cost): hue windows boost leafy olive (115°±32, only chroma < ~0.12 so taxi yellows are left), greens 150°, cyans/sea 215°, pinks 345°, sky 262° a little; olive turns up to 18° toward green. Skin/wood/reds (~20-80°) untouched. Looks: `pop` (sat 1.10, vib 0.50, con 0.22, warmth -0.10, pop 1.0), Vivid now has pop 0.35 (a saved Vivid picks it up on launch). Slider "Colour pop" in Picture; Reset clears it. Tests: olive greener, pink and dull cyan louder, skin and taxi yellow unchanged, greys grey. Previewed with Tween's real kernel on CJ's shots (scratch tool `grade`).
- **Ready / error feedback (CJ's ask, 2026-12-10):** CJ liked seeing "Warming up…" after a Size change and wanted every change to say it landed. Only Method/Size changes take time (model load); colours, sound, guards are instant. The Frame Gen note now goes Warming up… → green "Ready: Neural at <size> is making the new frames." for 2.5 s (`frameGenJustReady`, `flashReady()`) → the usual text, and a failure (`frameGenStatus` other than warming) shows red with a filled warning icon. Also: the black "no signal" second when a game opens/closes is the Xbox re-syncing HDMI (the card keeps sending its own frames; `signal=` never dropped in live.log). CJ unticked 50/24 Hz and YCC 4:2:2, 8-bit Standard; it still happens on some launches and is harmless.
- **Sound looks + Dialogue boost (CJ picked it, 2026-12-10):** `SoundTone.swift`: RBJ biquads (TDF-II) in `AudioOut.render` before `SoundShaper` (volume/night). Looks: Clear (low shelf -2 @150, peak +2 @3k, high shelf +3 @7k), Bass (low shelf +6 @110, peak -1.5 @400), Footsteps (low shelf -5 @180, peak +6 @3.5k Q1, high shelf +2 @9k). Dialogue on mid = (L+R)/2: peak +4/+6/+9 dB @2.2k Q0.9 and +1/3 of that @300 Hz; side × -1.5/-3/-4.5 dB. Changes fade to dry and back (~40 ms), filter memories preallocated (no allocation on the audio thread), soft clip after. Settings `soundLook`, `dialogueBoost`, both off by default; flat = skipped entirely (bit-exact, tested). Tests: tones through each look, centred vs wide voice, low rumble not raised, no click on switching, 1 s of sound in well under 10 ms. Instant Replay stays removed (CJ, earlier: it cost ~3 ms of delay).
- **Smarter Motion guard (CJ picked it, 2026-12-10):** the 80x45 grid point-samples each 24 px cell, so in foliage any slide that isn't a whole number of cells made cells jump and `localShare` read 10-30 %, which skipped frames all through trees. Now a changed cell (>20) only counts when its new value lies outside its old 3x3 neighbourhood's range by >10 (something moved in) or the change spans >80 % of that range (something moved out of a calm area). Synthetic: foliage at a 10 px slide 13.4 % → 2.9 %; a 240x360 block moving 72 px over a calm background 2.5 % → 2.2 % (still caught). Limits unchanged. `motion.txt` now says which limit fired (slide / leftover / local) and keeps the old local count beside the new one. **Still to check in play:** the skips left near trees (the `leftover` limit could fire there too; real foliage hasn't been measured for it).
- **Balanced size + performance status (CJ's ask, 11:40 PM):** an hour of Full showed the model at 15.7 ms average (eng 15.5) of the 16.7 slot, Mac busy most of the time, yet only 5 lines with real misses; 39 of the 58 choppy lines were **Motion guard Medium** skipping in foliage (leaves = high `loc`), 29 the game itself under 29 fps. A probe (scratchpad, Tween running alongside) found Apple's model takes **only 1280x720, 1536x864 and 1920x1080** (1344x756-1472x828, 1664x936 and 1792x1008 fail every call); 1536x864 is ~12 ms vs ~15. So Size is now **Full / Bal / Fast / Auto**, and Auto steps Full → Balanced (was → Fast, which CJ found choppy). The pill's status is always on while Neural runs: green Smooth, yellow Mac busy (`MacBusyWatch`), red Overloaded (`OverloadWatch`: ≥10 % of asking gaps late for time over 3 s, ≥20 gaps, clears under 4 %; counted in `Renderer.takeGenerationTally`). `live.log` has `perf=`. Smooth frame drops was left as is: a 50 ms gap wants two frames and the first must be ready ~12.7 ms after arrival, which no size but Fast makes, so a slider couldn't change anything.
- **UI review, first batch (CJ's ask, 2026-12-10):** an outside list of 10 UI ideas was checked against this file. Rejected as costly: an edge glow near panels (animated over the picture, see the direct-to-display rule), bouncy `glassEffectID` morphs (14c6247 chose no bounce; panels sit on different edges anyway), live delays on every Method segment (segments are as wide as the widest label; only the running method has a real number). Already done: notes in tooltips, `GlassEffectContainer` on the bars. The "three circles bottom-left" in `frame-gen.png` are **GTA's HUD, not Tween**. Shipped: `Theme.accent` (calm water blue, `.tint` inside `tweenPanel`, **not on the window**: on the window it filled every plain `.glass` button in the bottom bar solid blue once Tween had focus) so on switches no longer read as off over glass (they were pale knob on pale track); prominent buttons and the delay chart use it too; Panel glass tint 22 % -> 30 % (pill stays 18 %) for sunny scenes. `PanelStyle.isSolid` makes panels Solid whenever macOS Reduce Transparency is on. Build clean, 1087 checks pass. Seen in the real app: switches and selected segments blue when focused. Still to do: CJ's real-play A/B and a look at the 30 % tint over a sunny scene. Next: Settings as a real window (it is a glass card over the picture now), "Reset to defaults" instead of presets, `frame-gen.png` and `sound-picture.png` retaken (sunset pier, Pop look); `more.png`, `settings.png` and `diagnostics.png` are still the 2026-12-09 ones and should be retaken with this build (old ones show the previous accent).
- **UI, second batch (CJ: "do everything", 2026-12-10 night):** **Accent choices** in Settings → Appearance (`AccentChoice`: Water default, Sage, Sand, Rose, Graphite, Mac accent; swatches, stored as `accent`; `tweenPanel` reads it, `Theme.accent` for the chart). **Frame Gen Reset** in the panel's title row (`PanelCard(accessory:)`, `TweenModel.resetFrameGen()`): back to the fresh-install setup, sets only what differs so the model isn't reloaded needlessly, greyed out when already there; a test ties it to `registerDefaults`. Look and Sound look menus use `.tint(.primary)` (the accent made the chosen name pale blue). **Settings stays a card in the main window**: it was a separate window once and 05ec46f moved it in on purpose (a window's flat background gives glass nothing to refract), so the outside "make it a macOS Settings window" idea was dropped. 1092 checks pass, Release build clean. Installed 9:40 PM; CJ looked at the bottom bar, accents and Reset in the real app: "everything looks good". First live.log lines unchanged (60 shown, ~37 ms, smooth). Still no full A/B (`session-report.py --last 2`).
- **Tutorial + GitHub notification (CJ's ideas, 2026-12-10 night), `Tutorial.swift`:** `TutorialCard`: 4 steps (welcome; Frame Gen left; Sound + Picture right; bottom bar, stats pill, ⌘,), each with a `WindowDiagram` of the window with that area lit in the accent, `StepDots` (current = wide accent capsule), Skip/Back/Next/Get Started, Esc closes. Glass card like Settings (dim backdrop, a click outside does *not* close it). Shown once after the first launch's intro (`tutorialSeen`; existing installs see it once too), again from Settings → Tutorial → Show or Play → Show Tutorial; panels don't open while it's up. `GitHubNotice`: notification-banner sized (356 wide, 20 pt radius, app icon, Open / Hide) top right, 2.5 s after the intro, gone after 8 s unless hovered; `GitHubNudge.shouldShow`: never before launch 4 (`launchCount`, counted in `TweenApp.init`), never with the tutorial pending, ~1 launch in 5, never again after Open or Hide (`githubNudgeDone`). Both are glass over the picture, so delay is a few ms higher only while one is up. Layout checked offscreen with `ImageRenderer` (tutorial renders; the glass notice and buttons render blank there). 1099 checks pass.
- **Tutorial sounds (CJ: "super satisfying click or bubble"):** `TutorialSound` in `IntroSound.swift`: synthesized water bubbles (sine gliding up, 2 ms attack, ~55 ms decay, faint noise tick). Next climbs A–C♯–E–F♯–A per page, Back glides down, Get Started is two bubbles a fifth apart plus shimmer, Skip/Esc a low bubble. Own engine only while the card is up; follows volume/mute and the Settings switch now called **Intro and tutorial sounds** (no longer greyed out when the intro is off). Tests: no clipping, gone by 0.3 s, each Next higher. Not heard by CJ yet.
- **Uneven status (CJ felt choppy turns while the pill said Smooth, 2026-12-10 10:38 PM):** live.log showed the model on time (no late frames, model 13-16 ms, so neither Mac busy nor Overloaded tripped) but present-gap p95 at ~39 ms (normal 19-25) and game 26-29. Cause was load outside Tween: the Claude app ~110 % CPU, mediaanalysisd ~57 % (scanning tonight's clips/shots), Vorssaint ~23 %, Claude's own builds, and Tween windowed. New `PacingWatch` (p95 >= 26 ms for 4 s sets, < 25 ms for 6 s clears, not judged while the guard skips) → yellow **Uneven** in the pill, and it also feeds Size Auto's step to Balanced. Thresholds set on the whole live.log (~5.7 h): only that stretch trips. Stats-timer only, nothing on the picture path. Not seen live yet. Advice to CJ: fullscreen (⌃⌘F), minimise Claude while playing. **Claude: don't compile or run heavy jobs while CJ is playing or recording** (use `nice` at least).
- **Game dipping status (CJ's pick, 2026-12-10 ~11 PM):** correction to the entry above: the 10:38 stretch was most likely the **console**, not Mac load. Signal stayed 60 while game fell to 26-28, exactly like the tree areas at 10:51 (game 22-28, 170 of 800 gaps filled as drops, model 10-15 ms on time), and the Mac can't make the Xbox repeat frames. So Uneven was mostly firing for the game. Now `DropCounter` (render thread, every gap between new frames: a gap > 1.35x the median of the last 15 is a skipped frame; gaps of 0.2 s or more ignored) feeds `GameDipWatch` (>= 6 % of gaps skipped over 3 s with >= 20 gaps sets, < 3 % clears), via `takeGenerationTally`'s new `gaps`/`drops`. Pill: yellow **Game dipping** (gamecontroller icon) takes Uneven's place, and Size Auto no longer steps down for it (only Mac busy or Uneven with the game steady). Steady play in gen.csv peaks at 2 % per 3 s, so it doesn't trip there. `live.log` shows it as `perf=dipping`. Not seen live yet.
- **Trailer takes (2026-12-10, CJ asked Claude to record the UI while he drives):** `TrailerTake.swift` + `ContentView.runTake`. `defaults write io.github.sjdsjadjajdjsa.tween trailerTake -string <panels|accents|tutorial|reset|pill|sound|picture|settings>` makes Tween play that UI moment by itself (~8-12 s, starts and ends on the bare picture, pointer ignored and hidden, tutorial auto-advances every 1.7 s with its bubbles), then puts back every setting it touched. Start/end (and accent, look, reset moments) go in live.log as `take: ...` for placing the cursor and clicks in the edit. The key is cleared on launch and after each read. Nothing comes forward, so CJ keeps playing.
- **Trailer for the new UI (CJ's plan, later, not started):** like the launch promo (`~/Projects/tween-promo`): record the tutorial playing through, the accent swatches, Frame Gen Reset and the panels, over CJ's gameplay in any menu; add a cursor and clicks in the edit (a synthetic mouse can't open the panels anyway). CJ wants to *try* an AI voiceover after all: cheapest first test is macOS `say` with a downloaded Premium voice (free, local); paid options like ElevenLabs or OpenAI's TTS if that sounds flat. Recording needs CJ's OK and the one-launch rules above (CJ stopped Claude-run screenshot sessions; this is the exception only when he asks).
  - **Footage so far (2026-12-10):** 12 checked clips in `~/Projects/tween-promo/footage-1.3/`, listed with trims and reasons in `~/Projects/tween-promo/FOOTAGE-1.3.md` (originals untouched in ~/Movies/Tween). CJ's rules: no game or Xbox notifications in any corner (GTA shows location names bottom left), no bad driving, CJ okays the picks. Song for 1.3: Woesum - L.L.L.
- **Crash, 9:35 PM (the only Tween crash report on record):** right after CJ set Size to Auto, the new model loaded and Tween died on the main thread in `objc_release` inside `CA::Transaction::commit` (a freed object). No Tween code was on that stack. The one thing in Tween that broke Apple's drawable rules was Gemini's reused `MTLRenderPassDescriptor`: it kept the last drawable's texture alive after it was presented, and Core Animation frees drawables on the main thread. It is now a fresh descriptor per frame again (as before Gemini). It is the likely cause, not a proven one: the crash couldn't be reproduced on demand. If it ever happens again, read the newest `~/Library/Logs/DiagnosticReports/Tween-*.ips`.
- **Metal Toolchain after a restart:** Xcode's `metal` stub said "missing Metal Toolchain" although it was installed and `xcrun metal` worked. `build-run.sh` now sets `TOOLCHAINS` to the installed toolchain's identifier when the stub fails. For a manual `xcodebuild`, prefix `TOOLCHAINS=$(xcodebuild -showComponent MetalToolchain -json | sed -n 's/.*"toolchainIdentifier" : "\(.*\)".*/\1/p')`.
- **Panel overflow fix (CJ's screenshot, 8:20 PM):** on macOS 26 a segmented control makes every segment as wide as its widest label, so Method (Off / Neural / Lookahead) is ~235 pt, and the fixed 180 pt frame let it spill out of its group. Now `PanelSegments` takes its own width (at least 180 so the controls still line up), panels are 360 wide, and `PanelLine` falls back to the name above the control (`ViewThatFits`) if a row ever can't fit. The Frame Gen explanation is one cross-fading line, not notes swapping in and out. Sound + Picture go side by side by window height (< 860 pt), not by what's switched on, so the layout never jumps, and it animates via `AnyLayout`. Every row that appears fades at the same 0.28 s smooth pace. **Lesson: look at the panels in the real app before calling UI done.** `ImageRenderer` and `cacheDisplay` render these panels blank offscreen; the `TWEEN_SHOT` recipe needs CJ's OK.
- **CJ:** "everything feels amazing right now" and merged it. If anything regresses, `git diff before-gemini` shows the whole pass.

## Neural size Full / Fast (2026-12-09; item 5, shipped)

- **Probe (Tween running alongside, one call per 33 ms):** Apple's model costs 16.0 ms at 1920x1080, **5.3 at 1280x720**, 4.2 at 1024x576 and 4.0 at 960x544. It **refuses 960x540 and 1600x900** (-19740 / -50). Loads in 15-70 ms when cached. 720p was picked for detail.
- **How:** `Resampler.swift` + `tween_resample` (Shaders.metal) scale each NV12 plane on the GPU (4 bilinear taps going down, 1 going up) into IOSurface buffers from a pool. That is the fix for the first attempt, which tried to CPU-lock the card's buffers on the render thread. `Renderer.modelInput` scales each real frame once and caches the last two **by arrival time**, never by buffer (the card reuses its buffers, and holding them would starve its pool). The generated 720p frame is drawn, recorded and compared as-is: every shader samples by normalized coordinates. PSNR on Fast scales the mid back to 1080p, so the score includes the loss.
- **Switch:** Frame Gen → **Size** Full / Fast (`neuralSize`, default full; changing it reloads the session). `live.log`: `framegen=neural-60-fast`, `scale=` ms (0.5-1.2 in play).
- **Same-launch real play (6:14 PM, window):** Full 104 s: model 15.9, delay 36.9, present 4.2, p95 22.8, 60 shown. Fast 64 s: model **5.5**, delay **36.3**, present 3.7, p95 22.9, 60 shown. CJ: "looks fine", and every Frame Gen setting "felt pretty good". Spacing p95 didn't move, so what's left of it isn't the model. Full stays the default until CJ says otherwise.
- Tests: the scaler on the GPU (luma/chroma land right at 720p, down-and-up leaves a ramp unchanged, quick), size settings.

## RIFE probe (2026-12-09; item 6, not built)

- **Licence:** `hzwer/Practical-RIFE` and `hzwer/ECCV2022-RIFE` are **MIT**. The README says the model weights on its Drive links are under the same MIT licence. Not GPL, so usable with a credit line.
- **Work folder, outside the repo:** `~/Projects/tween-rife`. It holds a Python 3.12 venv (made with uv; the system Python 3.15 has no torch wheels), torch 2.7.0 (the newest coremltools 9.0 is tested with), the source clone in `src/`, RIFE **4.25 lite** weights in `weights/` (loaded with `weights_only=True`), `convert.py` and `check.py`.
- **Conversion traps:** the `jit.trace` check fails on `warplayer`'s grid cache (use `check_trace=False`). Core ML rejects sizes computed from tensor shapes (`'int' op` errors), so `convert.py` re-implements `IFNet.forward` with two separate inputs, a constant t=0.5, `interpolate` with fixed sizes and a cache-free `warp`. The size must be a multiple of 64: 1024x576.
- **Correct:** on a picture moved 12 px, the output is off from the true 6 px middle by 0.0012 (a plain blend: 0.025).
- **Speed (Python `predict`, Tween running):** GPU **14.2 ms**, ANE 227 ms (grid_sample can't run there), ALL 97 ms. Apple's model at 1024x576 is **4.2 ms**, and Tween's Fast (720p) is 5.5. On top of that, RIFE needs NV12 → planar float RGB in and back out. So it can't beat Apple's model on this Mac at any size. At 1080p it would be ~45-50 ms.
- **Verdict:** not wired in. Only worth reopening if a much lighter RIFE variant appears, or for an offline (non-live) quality comparison.

## AI denoise probe (2026-12-09; item 4, not built)

`VTTemporalNoiseFilterConfiguration` (macOS 26) is supported here at 1080p 420v and starts instantly. But:
- It wants `previousFrameCount` 1 and `nextFrameCount` **2**: two future frames means holding the picture back ~33 ms. With 0 or 1 future frames it still runs, but it gets slower, not faster: **7.9 ms** (0 next), 10.0 (1), 5.1 (2) per frame in a bare probe, and more during play, where it would share the GPU/ANE with Neural's 15 ms.
- Its output is Apple's compressed `&8v0`. Asking for plain `420v` fails (-19741), so Tween would need a conversion before drawing it.
- It works: on a noisy synthetic picture the noise std went 4.61 → 2.27 (0 next) / 1.76 (2 next). But a console over HDMI into an uncompressed NV12 card has almost no noise to remove.
- Verdict: it breaks the no-added-delay rule for little gain. CJ moved straight on to half-size Neural. The probe lives only in a scratchpad; it is ~80 lines and easy to redo from this note.

## Where things stood earlier (2026-12-09, v1.1 shipped)

**State (2026-12-11):** release **v1.3** (build 4) is Latest with `Tween-1.3.dmg`, published right after CJ posted the 1.3 trailer on X (the trailers live in `~/Projects/tween-promo`, `plan13.py`; never upload them anywhere: the song is copyrighted). Older state: repo is **public**; release **v1.1** was Latest with `Tween-1.1.dmg` and a 12-second Record Compare clip (`tween-compare.mp4`, correct split). v1.1 = v1.0 + **Record** (⌃⌘R), the Record Compare squeeze fix, and the motion-guard stutter fix; Instant Replay was built and removed the same day. README leads with `reel.gif` (the opening of CJ's L.L.L edit, silent - **the full edit is never uploaded: it carries a copyrighted song**) and `compare.jpg`. CJ's edit toolkit lives outside the repo in `~/Projects/tween-edit` (`make.sh`, `plan.py`, `edit.metal`).

**Shipped since the notes below were written:**
- **Live Text, Shortcuts, Share after recording, Vertical Compare clips, Loopback test**, plus a switch per feature in Settings → Features. See "Five features and the switches".
- **Interactive Compare** (⌃⌘C): freeze the picture and drag a real | generated divider. See "Interactive Compare".
- **Mini window** (⌃⌘P): always-on-top 16:9 corner window, with frame gen paused while mini. See "Mini window".
- **Colour grading + Look presets** (`Neutral / Vivid / Cinematic / Warm`) and **deband**, all inside the display shader - no extra pass, no extra frame, no delay (measured: delay and frame spacing identical with the grade on).
- **Local motion guard**: `MotionEstimator` reports `localShare` (share of cells that disagree after the best global shift); the guard fires on it. First session: p50 0 %, p90 2.3 %, p99 18.9 %, skips in 7 of 90 samples. CJ: spins "pretty much perfect".
- **Pacing**: the sleep now subtracts the measured draw lead, so the generated frame is presented *on* its slot rather than ~4 ms after it (cadence p95 25.9 → 23.9, worst-decile 49 → 33). Gaps with no generated frame re-present the real frame at the halfway slot so the spacing never collapses to 33 ms.
- **Packaging and servicing**: app icon, drag-to-Applications DMG (`scripts/package.sh`, Finder layout needs a *browsable* mount), in-app updater (works now the repo is public), automatic card re-detection.
- **Diagnostics**: `live.log` carries `model=`, `eng=`/`wake=` (engine vs our wake), `cad=<median>/<p95>`, `loc=`, `out=`; it trims itself past 4 MB.
- **README**: 130 lines with the comparison video inline, screenshots, charts, and `docs/` for the long-form material.

**Open, and only these:**
1. **PSNR was never measured.** The button exists in the diagnostics card. One press gives the number the README is missing.
2. **90 beta has never been judged** by CJ in play - keep or drop.
3. ~~Interactive compare~~ - **shipped 2026-12-09**, see "Interactive Compare".
4. ~~Instant replay~~ - built and **removed** 2026-12-09 at CJ's call, see "Instant Replay (removed)".
5. **A perfectly even 60** needs the model to finish ~4 ms before its slot. It costs 12-16 ms while the display is live (contention; 7.9 ms with the window hidden), so ~3 ms of slack remains. The only route is half-size interpolation, and that attempt is documented as broken below.

**Do not rebuild these without reading why they failed:** adaptive/CAS sharpener (weaker, halos unproven), Full/Auto/Fast interpolation quality (card buffers cannot be CPU-locked on the render thread), pacing off the card's own repeat (p95 45 ms), a third drawable (+4.4 ms delay).

## Lag hunt, recording cost and bug catching (2026-12-09, after v1.1; not yet tagged)

CJ said Tween felt laggier. `live.log` showed it: ordinary play is unchanged (fullscreen Neural ~36 ms), but **recording added ~6 ms**, all in `pres` (commit → screen, 2.6 → 8.9 ms). What was found and done, uncommitted work now committed:
- **The cause was the recording badge, not the encoder.** Anything animated or glass *over the picture* stops macOS sending Tween's frames straight to the display (direct-to-display in fullscreen), so every frame gets composited. Measured offline in fullscreen: no badge 3.1 ms, still plain badge 3.1, still Liquid Glass badge 7.3, pulsing badge 9.1. A 1 Hz timer tick costs nothing. **Rule: nothing over the picture animates or uses glass.** The badge and the toast now use `overPicture()` (plain dark capsule) in `ContentView.swift`. Glass stays on the panels, which are only up while the pointer is on them.
- **Recorder rewritten** (`CompareRecorder` + `record_kernel` in `Shaders.metal`; `Compare.metal` deleted): one compute pass writes NV12 (BT.709 video range) straight into the encoder's buffer, so the video engine converts nothing, and it applies the shown **Look and sharpening**, which v1.1 clips were missing. Offline: 0.1-0.2 ms GPU per frame, ~half the CPU of the old BGRA render. Neutral look in = out within 2/255 (tested).
- **Bug catching, new:**
  - `zsh scripts/test.sh`: compiles the app's real sources (minus `TweenApp.swift`) with `Tests/main.swift` into a command-line program and runs 40 checks: Look survives relaunch (all four presets), the "custom" repair, slider → custom → back to preset, every setting round-trips, fresh-install defaults, old target names, `Updater.isNewer`, `MotionEstimator`, `DuplicateDetector`, and the recording kernel's colour. It uses its own defaults domain (never Tween's) and never opens the card. Proven to catch the original Custom-Look bug when it is put back. Run it before every commit.
  - `python3 scripts/session-report.py [--last N]`: per launch and setup (method, window/fullscreen, recording), the median delay, present, model, shown fps and p95 spacing from `live.log`, flagging stretches worse than the best ≥1 min stretch with the same setup. This is "it feels laggier" as a number; run it after any change CJ plays with.
  - `zsh scripts/tsan.sh`: a Thread Sanitizer Debug build into `build/tsan` (gitignored), never opened by the script. Running it needs CJ's Tween closed (one app per capture card) - **ask CJ first**. Delay numbers from it mean nothing.
- **Also fixed:** two compiler warnings a filtered build had hidden (`AudioRoute` CFString pointer, an implicit `self` capture in the recorder). Always grep a *clean* build for `warning: `.
- **Independent review (2026-12-09), fixed:**
  - PSNR measurement could hang forever and leave frame generation paused (no frames scored while the model warmed up / after a method switch). Now bounded to 3x the tries, cancelled on method change, and all its state is under `qualityLock` (this also fixes the old `qualitySamples` race).
  - `CaptureEngine.onAudio` race (set on main/capture, called on the audio queue): now under a lock.
  - Deband dither was seeded by colour, so a flat band got one constant offset and kept its steps. Now seeded by pixel position (`tween_grade(rgb, pixel, c)`), screen and recording alike.
  - Lookahead's Vision queue was unbounded; now one estimate in flight, a busy gap shows the real frame.
  - Recorder backlog capped at 4 frames (drops counted), texture failures counted as drops.
  - `dupdiff.txt` was written on the capture queue; now written on a utility queue.
  - Quitting mid-recording left an unplayable MP4: a `willTerminate` observer now finishes the file (`finishBeforeQuit`, up to 5 s).
  - Updater relaunch: opening the app while it runs only re-activated it, so Tween quit and stayed quit. A tiny `/bin/sh` helper now waits for the old process to exit, then `open`s the new app (never two copies on the card).
  - Output device change (headphones, DAC) stopped the audio engine for good; `.AVAudioEngineConfigurationChange` now marks it stopped so it restarts on the next buffer. `setVolume` takes `startLock`.
  - Neural stopped during its ~1.6 s load leaked a started VT session; now a `stopped` flag ends it.
  - Recovery: a cancelled loop could clear a newer `recovery` and run `apply` after Reconnect; now checks `Task.isCancelled`.
- **Review, not fixed (small, needs the card to verify):** recorded audio uses the card's PTS while video uses arrival time, so sound can lead the picture in clips by the arrival delay (a few ms); `CaptureEngine.configure` writes `device/chosen/audioDevice` on the capture queue while `fixQueue` reads them; YUY2/RGB cards record nothing (toast says so).
- **Not yet real-played:** none of the above has been played on the card. Before tagging 1.2: CJ plays a session with and without Record in fullscreen, then `python3 scripts/session-report.py --last 1`; press Measure frame quality once (the PSNR number the README lacks); unplug/replug headphones once while playing; optionally run the TSan build (needs CJ's Tween closed).
- **Glass polish (2026-12-09, CJ picked option "B · Crisp edge"):** every panel, the stats pill, Settings and Diagnostics share one `tweenPanel(in:)` look: `.regular` glass with a light black tint (22 %, 18 % on the pill; panels raised to 30 % on 2026-12-10), a white-to-clear gradient rim, a soft shadow and one 26 pt radius. The cards' own heavier tint and shadow were removed. Every button in the panels and Settings uses `.tweenButtonStyle()`, so hover matches the bottom bar. Still only on pointer-shown surfaces: the badge and toast stay plain `overPicture()` (glass over the moving picture costs ~4 ms). **Theme bug fixed:** Auto stayed stuck on Light/Dark because SwiftUI's `.preferredColorScheme(nil)` does not clear the override on macOS; the theme is now `NSApp.appearance` (`Appearance.apply()`, nil for Auto). Still to do: CJ's real-play A/B of the glass (`python3 scripts/session-report.py --last 2`; baseline present 4.6 ms window / 2.6 fullscreen) and a hands-on check of Light → Dark → Auto.
- **Panel layout (2026-12-09, CJ picked "B · Grouped" from three real-glass mockups):** every panel, Settings and Diagnostics are built from shared pieces in `TweenSettings.swift`: `PanelGroup` (quiet inset block, 14 pt radius, primary 6 %), `PanelLine` (name left, control right), `PanelNote` (footnote, always *under* the control it explains), `PanelToggle` (name + note, small switch on the right edge), `PanelSlider` (name + value above a small slider), `PanelSegments` (small segmented picker, `PanelMetrics.controlWidth` 180). Group spacing 12, line spacing 10, panel padding 20. One button per action (Updates shows Check *or* Download; Diagnostics' tools are "Frame quality: Measure" and "Loopback test: Run"). More rows keep icons in a 20 pt column. New panel text should use these pieces, never raw `.font(.footnote)` stacks. CJ: "everything looks good".
- **Layout bug fixed with it:** Sound + Picture (~830 pt), Settings and Diagnostics are taller than a 720 pt window, and an overflowing panel grew the whole ZStack, which pushed the *picture* down behind a black band and cut the panels off (this is also why the old `diagnostics.png` had black bars). `EdgeColumn` (ContentView) shows them centred when they fit and in a scroll view (`scrollClipDisabled`) when they don't. Real play: present 4.6 ms vs 4.5, delay 37.3 vs 37.8, same spacing.
- **Still needed from CJ:** one real-play session recording vs not recording, in fullscreen, then `scripts/session-report.py --last 1`. Expected: `pres` the same with and without recording.

## Feature plan, audit and roadmap (2026-12-09, after v1.1)

**Approved features (CJ picked all eight, in this order).** They are public in `ROADMAP.md`:
1. Interactive Compare.
2. HUD Hold: user-drawn boxes always show the real frame, which fixes minimap smear. **On hold**, see "Crosshair Hold (removed)".
3. Auto lip sync: delay the sound by the measured picture delay. **Shipped 2026-12-09** with volume boost and night mode; see "Sound: boost, lip sync, night mode".
4. Live Text on a frozen frame (VisionKit).
5. Shortcuts / App Intents.
6. Loopback delay test.
7. Share sheet after recording.
8. Vertical 9:16 Compare clip.

Ideas 2, 3, 4, 7 and 8 came from PushFPS's and Veyra's READMEs as ideas only: never their code, because both are GPL. Every one must pass a real-play A/B against Off before it ships.

**Code audit, fixed:**
- **Data race:** `Renderer.modelMs` sorted `recentMidMs` on the main thread while the render thread appended to it, which could crash. The median is now computed on the render thread.
- **Diagnostics card in Lookahead:** it said "Neural off" and showed a `nan ms` row. Both are fixed.
- **Updater:** a 404 said "repository is private". It now says no release is published.
- **`gen.csv` building:** the ~400 KB string was built every 2 s on the main thread but written only every 10 s. It is now built only when written.
- **`est` was always 0.** It now times the motion-guard estimate.
- **`CompareRecorder`:** its texture cache was never flushed, so memory grew with recording length. It now flushes every 120 frames, and plain Record no longer builds the 8 MB overlay.
- **Dead code removed:**
  - `CaptureEngine.restoreChosenFormat`
  - `AudioOut.play(muted:)`
  - `DuplicateDetector.lastChange`
  - a duplicate colour bind in the warp draw
- **Stale or misplaced comments fixed.**
- **Verification:** builds clean with no warnings, checked unsigned. **Not yet real-play A/B'd:** run one session against v1.1 before the next tag.

**Audit, reported and not fixed:**
- ~~**`measureQuality`** race~~: fixed 2026-12-09 (see "Lag hunt").
- **`NeuralInterpolator` 30 ms timeout:** after a timeout, `processLock` is released while VideoToolbox may still be working, so `stop()` could end a session mid-frame.
- **Colour grading and sharpening on YUY2:** the YUY2 fallback shader has neither. NV12 is the path in use.
- **Mono-audio cards play silence:** `AudioOut` needs two planes.
- **`⌃⌘F`:** it is registered on the bottom-bar button, so it works only while the bar is visible. macOS's View → Enter Full Screen covers it.
- ~~**Screenshots**~~: retaken 2026-12-09 after the panel layout (see Diagnostics → Screenshots).
- **v1.0 release clip:** v1.0's `tween-compare.mp4` is the squeezed split. v1.1 has the correct one.

**Repo polish:**
- **Charts:** `scripts/charts.py` now draws `delay.svg`, `methods.svg` and `stability.svg` from measured numbers, each with its source in a comment. Re-run it; never hand-edit the SVGs.
- **Neural's chart figure:** it is now 37.0 ms = 14 model + 16.7 hold + 1.8 queue/timer + 4.5 to screen, matching the README table. The old chart said 35.7.
- **Timeline chart:** it now uses measured times.
- **`docs/measurements.md`:** rewritten as real tables.
- **`docs/diagnostics.md`:** gained the `live.log` field table, and its broken image path is fixed.
- **`ROADMAP.md`:** added.
- **GitHub settings:** the description, topics and homepage were already set.

## Who you're working with

- **CJ / Colin Jaxon** (GitHub: `sjdsjadjajdjsa`). Solo developer, comfortable with Rust/Slint, new to macOS and Swift.
- Wants **simple, easy-to-read answers**: short sections, plain words, no walls of text.
- Cares a lot about **polish**: clean design, smooth animations, well-named controls. Nothing sloppy ships.
- Likes niche, lightweight, "cool" tools over mainstream ones.
- Hates being sent to chase things that don't exist. **Check before telling him to do something.** Look at the screen or the file first.
- Don't spoil video games past where he says he is.

## What Tween is

A **Mac-native capture-card viewer with frame generation** for consoles (CJ plays on an **Xbox Series** through a capture card). The goal is to beat PushFPS (a Veyra fork; its Mac build is a thin port with CPU motion estimation) on delay, looks and features, using what Apple Silicon is good at.

- Repo (**public** since v1.0, 2026-12-09): https://github.com/sjdsjadjajdjsa/tween
- Local project: `~/Projects/Tween`, Xcode project `Tween.xcodeproj`
- Credit Veyra and PushFPS as inspiration only. **Tween shares no code with them**; keep it that way unless CJ decides otherwise (both are GPL-3.0).
- **License: FSL-1.1-ALv2** (`LICENSE.md`, official Sentry text, "Copyright 2026 Colin Jaxon (CJ)"; CJ chose it 2026-12-08): no competing use, each version becomes Apache 2.0 after 2 years. The repo went public with v1.0. Never add GPL code, and never commit personal identifiers (the signing team lives in the git-ignored `scripts/local.env`).

## Hardware

- **Mac mini (Apple Silicon, 24 GB)**, macOS 26+, **Xcode 27.2**, Metal Toolchain installed.
- Monitor: **~255 Hz**.
- Capture card: **"HDMI Capture", MacroSilicon chip** (UVC, vendor 0x345F, product 0x2131). Offers `yuvs` (YUY2) and `420v` (NV12), 640×480 up to **1920×1080 at 60/50/30/20/10 fps**. One app can use it at a time.
- Xbox sends **1080p 60 Hz**; GTA 6 runs at 30 fps inside that (every frame sent twice).

## Stack

Swift 5 mode · SwiftUI (Liquid Glass: `.glassEffect`, `.buttonStyle(.glass)`) · Metal · AVFoundation · VideoToolbox. No Rust, no third-party packages so far.

## How the pipeline works now (all measured, all working)

1. **CaptureEngine** opens the card with AVFoundation, picks **1920×1080, highest rate, uncompressed, preferring `preferredPixelFormat`** and re-applies the format/frame rate after `commitConfiguration()` and after `startRunning()`. macOS silently fell back to 20 fps before this was done.
2. **NV12 (`420v`) from the card** is the current choice: it cut the capture delay from ~24 ms (YUY2) to **~15 ms**, since it's 25% less data over USB. The YUY2 path (`.gbgr422` texture + `tween_fragment_yuy2`) is still in the shaders as a fallback.
3. Frames are wrapped as Metal textures with `CVMetalTextureCache`, with **no copies**, and converted to RGB in the shader (BT.709 video range).
4. **Newest frame wins**: the capture thread drops the frame into a one-slot mailbox and wakes a dedicated **render thread**, which draws immediately. Capture never waits on drawing, so delay can't build up. (A `CAMetalDisplayLink` version dropped frames, so it was replaced.)
5. `CAMetalLayer`: `maximumDrawableCount = 2`, `displaySyncEnabled = true` unless **Instant** is on.
6. **Audio**: Tween plays the card's sound itself through a fixed ring buffer (`AudioOut.swift`), so its delay cannot grow; see "Sound" below. The preview node it used to use is gone.
7. **DuplicateDetector** samples a 96×54 grid of brightness values from each frame to tell new game frames from repeats, which gives the real **Game FPS**. Frame gen will use the same thing.
8. **Game Mode**: `LSSupportsGameMode`, `GCSupportsGameMode` and the games category are in the built app (verified). It turns on in fullscreen after a few seconds.
9. The scheme runs a **Release** build with no debugger attached (shared scheme in `xcshareddata`).

## Measured delay (Mac delay = frame reaches the Mac → on screen)

| Setup | Mac delay |
|---|---|
| Windowed, vsync | ~10.5 ms |
| Fullscreen, vsync | ~10.2 ms |
| Windowed, Instant on | ~4.8 ms |
| **Fullscreen, Instant on** | **~3.4 ms** (no dropped frames) |
| Windowed, Instant on, Neural | ~35 ms (36–39 typical) |
| Fullscreen, Instant on, Neural | **~39 ms** (63 before the queue fix) |

**The card's timestamps aren't real capture times** (per-frame trace, 2026-12-08): they tick at exactly 1/60 s from an anchor, while frames really arrive ~200 ppm faster and skip one slot (a 35 ms gap) every ~90 s. So "card stamp → arrival" was a sawtooth between ~12 and ~33 ms that measured nothing; the old "capture ~15/24 ms" figures were points on it. Since then **Mac delay starts at arrival** and the pill shows only that (tooltip says the card's own delay is invisible to software). `live.log` keeps the old gap as `stamp=` for diagnostics only.

The card's real delay (HDMI in → Mac) needs a hardware test, e.g. a **loopback**: Mac HDMI out → capture card, Tween flashes a patch and times when it comes back in.

The ~90 s skipped slot is real: one frame shows twice. Barely matters at 30 fps game, but frame gen should treat that gap as a hiccup, not a scene change.

## UI (CJ likes it; keep the feel)

The picture fills the window. Panels hide until the pointer nears an edge, with spring animations and a fade. The README's Features table is the current list of what each edge holds (stats pill on top, Frame Gen on the left, Sound + Picture on the right, the bottom bar with Screenshot, Record, Compare, Mini and **More**; see "Bottom bar More button"); "UI additions" and "Settings" below have the details. The pointer hides after 2 s of stillness in the middle, and every setting is remembered between launches.

## Loading screen (shipped 2026-12-08)

`Intro.metal` + `IntroView.swift`: galaxy sky (fbm nebula, sparse twinkling stars), 8 glossy metaball drops (soft union of rounded drops, lit from a dome height over the outline, Blinn spec + fresnel). They gather into the **Tween mark** (designed here: two drops = frame and frame, joined by a small middle drop = the tween), then a liquid ring opens from the centre past the corners and the picture shows through (premultiplied alpha MTKView over the video layer).
- **Look (CJ picked, 2026-12-08): "clear liquid"**: see-through drops that refract the galaxy behind them, white spec + fresnel rim. No text: CJ found the "Tween" wordmark sloppy, so it was removed.
- **Palette and shading (CJ picked "A · Clear water", 2026-12-09):** the violet/ice/pink banner palette "reminded me of AI slop", so the drops are now colourless (three near-whites drifting) on a deep blue-black sky (#0e1420 → #040507, cool blue and faint warm nebula). The middle of the mark looked "off": the polynomial smooth-min was only once-smooth and creased where drops overlapped, drop centres were cones (a pinch in small drops), and stars refracted through the joins broke into glints. Now each drop is `exp(-(|q|²-r²)/(2r·soft))` summed (soft 0.040, a smooth field with the same edge distance), light comes from a round dome over that distance, the sharp highlight sits on the tops only, and the liquid refracts the nebula without stars. Timing, the mark's shape and the ring are unchanged. Compared offline with `device.makeLibrary(source:)` and a fixed time/form/open, no live capture needed.
- **Pacing (CJ's call, 2026-12-08): same steady pace every launch, ~2.8 s**: gather 1.4 s → mark rests 0.55 s → melts open 1.1 s. The capture card starts underneath (first frame ~0.33–0.42 s), so the intro is the only wait. If the card is slower, the mark keeps breathing until `model.firstFrameShown` (or failure). CJ wants it "slow and nice, not too slow". This replaces the old "never longer than real work" rule.
- **Sound** (`IntroSound.swift`): synthesized in code, no files: airy chord + star chimes (gather), rising-pitch water "bloop" (form), filtered-noise whoosh (open). Own small AVAudioEngine, follows Tween volume/mute, shut down after the intro.
- `live.log` gets a `startup: first frame on screen N ms` line each launch.
- To check visuals, render stills offline: compile `Intro.metal` to a metallib and render with fixed time/form/open (no need to catch it live).

## Frame generation: Neural (shipped 2026-12-08; CJ: "feels and looks great")

`NeuralInterpolator.swift`: `VTLowLatencyFrameInterpolationConfiguration` (1920×1080, 1 interpolated frame, phase 0.5). Probe on this Mac: supported, **420v only** (= card format, zero copies), max 1920×1080, **startSession ~1.6 s** cold (61 ms when cached). Loaded in the background at launch when Neural is on (during the intro).
- Renderer (`show(_:)`): with frame gen on, repeats arriving <50 ms after a new frame are skipped; on a new frame R after real P (gap 10–70 ms, and >25 ms unless "Double"), make mid(P,R), show it, sleep gap/2, show R. Still screens pass repeats through.
- Settings (UserDefaults): `frameGenMethod` off/neural (default **off**), `frameGenTarget` sixty/double. Panel: Method Off/Neural, "Smooth to" 60 fps/Double; pill shows **Shown** fps when generating.
- **DuplicateDetector threshold is now 0.05** (was 0.6): `Diagnostics/dupdiff.txt` over 28,800 frames: card repeats are 0.00–0.02, real frames ≥0.05 (thousands in 0.05–0.2 that 0.6 missed).
- `live.log` adds `gen=` and `framegen=`.

## Neural delay: where it goes (measured 2026-12-08, fixed)

Tween with Neural on was 34–38 ms windowed and **63 ms fullscreen**. A per-gap trace (`Diagnostics/gen.csv`, new) plus a bare probe (no capture, no drawing) split it up:

| Part | ms | Notes |
|---|---|---|
| Neural mid frame | **15–16** | one call per 30 fps gap. Back-to-back calls run at ~7 ms, which is *throughput*: the old "6.5 ms" figure was throughput, not latency. Every config has the same ~16 ms base. |
| Even-pacing hold | 16.7 | half a 30 fps gap: the mid is displayed for the part of the gap it represents |
| Commit → on screen | 4–4.8 | Instant; exists without Neural too (that is most of the 3.4–4.8 ms off-mode figure) |
| Sleep overshoot | ~0.8 | `usleep` granularity |
| Queue (was 10–22) | **~1** | see below |

**The bug that cost the most:** the render thread's work per gap (mid + hold ≈ 33.4 ms) was almost exactly the 33.3 ms gap, so it had *zero* slack. Any hiccup left the thread a millisecond behind and the backlog never drained: it random-walked up to 22 ms (p50 9.2, p90 21.8 over a 133 s take), added to every frame after it. Fullscreen made it worse (63 ms).

**Fix:** when a frame has already waited, the pacing hold gives up to 4 ms back (floor: a quarter gap), so the queue drains within a few frames. Fullscreen 63 → **39 ms**; queue now p50 0.5 ms, p90 2.5.

**Phase experiments (rejected):** the API offers only phase 0.5 at `numberOfInterpolatedFrames: 1`; 0.25/0.5/0.75 need 2. One 0.75 frame costs **27–28 ms** (n=2), three phases cost 37 ms, and every extra phase adds ~10 ms. So there is no cheaper variant; a "Snappy" mode (phase 0.75, real frame ~8 ms sooner) lost 6 ms to the model and was removed.

**Honest floor:** 16 model + 16.7 hold + 4.5 present ≈ **37 ms** fullscreen, measured 39. The 23 ms in the old notes counted the model as 6.5 ms and forgot present latency. Going lower needs **Lookahead** (extrapolation): interpolation always has to wait for the next real frame.

## Lookahead (built 2026-12-08, needs judging on real play)

Goal: show the real frame the instant it arrives and fill the rest of the gap with a *predicted* frame, instead of a delayed in-between one — the only route below the ~37 ms interpolation floor.

**Motion source: Vision's optical flow**, not VideoToolbox's. `VTOpticalFlowConfiguration` (macOS 26) is supported and fast (5.6 ms) but its field is undocumented and its destination buffers were never written in probes — identical values for opposite motion — so it was dropped. `VNGenerateOpticalFlowRequest` is documented, gives a per-pixel float2 field, and costs **12–18 ms at 1080p** at `.low` accuracy; it runs on its own queue (`MotionField.swift`) so the real frame never waits.

**Calibration (synthetic pans, 1080p):** content moving right gives a negative vector (so the shader *adds* the field), and one unit is about **5.5 px** — 4 px pan → 0.93, 8 → 1.69, 16 → 3.14, 32 → 5.61. Baked in as `flowPixelsPerUnit`. **Re-check on real gameplay**: the fit is good at large pans and looser at small ones, and under-shooting the displacement only slows the prediction (it does not smear), while the wrong direction would be obvious.

Pipeline: `showLookahead` draws the real frame at once, starts the flow, waits until arrival + half a gap, then draws the same frame with `tween_fragment_warp` (edges clamped; the sample is taken from behind, so the picture moves forward). If the field isn't ready in 4 ms, the real frame simply stays up. Guard and Record Compare are Neural-only; the guard picker is disabled for Lookahead.

**First ride with CJ (2026-12-08):** Lookahead delay **p50 4.6 ms, mean 5.3, p90 6.6** (vs 37 with Neural), and CJ: "feels better than the other stuff". Worth keeping as the experimental Method.

**CJ's verdict on the picture (2026-12-08):** latency is great, but the minimap and a running character glitch — inherent to prediction (the HUD does not move with the camera; limbs occlude each other), not a tuning bug. The motion guard is not a fix: it disables generation on fast motion, exactly where the delay is felt. Decision: **Lookahead stays experimental, off by default**, with the caveat in the UI; Neural remains the mode for a clean picture. Do not build the 60 fps path on prediction unless CJ accepts that look.

**Open question:** `live.log` showed `shown=0` for long stretches while `game=30` during that ride, which should be impossible if real frames are presented — either a counting bug or real stalls. `showLookahead` now writes a `GenLog` row per gap (`note` = `warp` / `miss` / `idle`, `mid` = flow latency, `tot` = real-frame delay), so `gen.csv` and the `live.log` averages answer it on the next ride. Check that before calling Lookahead done.

**What to judge with CJ:** how often `note=miss` (flow not ready in 4 ms), whether the predicted frame holds up in slow pans, and how bad the smear is at the frame edges. Then tune `flowPixelsPerUnit` and possibly raise the accuracy level.

**Version and install (2026-12-08):** 0.2.0 (2), shown in Settings. `scripts/build-run.sh` now also installs a copy at `/Applications/Tween.app` with `ditto` and opens that, so the app CJ uses is a real app rather than a DerivedData path.

## Neural is Apple's model (naming)

Neural = `VTLowLatencyFrameInterpolationConfiguration` (VideoToolbox, macOS 26), Apple's low-latency frame interpolation model; it runs on the **Neural Engine** (ANE) and GPU. "ANR" is not a thing - CJ saw it somewhere; the chip block is the ANE. Tween ships no network of its own; the README says so. Lookahead is ours: Vision optical flow + a Metal warp (extrapolation, ~5 ms).

## Motion guard (2026-12-08)

Thin details (Arthur's hair) glitch in generated frames during fast spins, worst at a standstill (CJ saw the same on Veyra with a 4060: inherent to interpolation). First try used mean brightness change: **never fired** (spins over grass barely change brightness). Now `MotionEstimator.swift`: 80×45 grid (each cell = avg of 4×4 points, from the capture buffer on the capture thread, only while the guard is on), exhaustive shift search ±14×±7 cells (24 px/cell), ~0.45 ms, accurate to one cell in offline tests (4 points/cell was fooled by fine texture). Runs on a global queue **while** Neural makes the mid frame, so **no added delay**; if slide > limit or leftover error > cut limit, the mid is dropped and the real frame keeps its slot. **Tuned from a 4-min RDR2 session (6,900 gaps):** slides were 0–24 px for 81%, and spins topped out at ~144–192 px per game frame (only 2 above 240); leftover error mostly <12. The first limits (216/120 px) almost never fired, so now **Gentle = 140 px or error >15 (~1.3% of gaps), Strong = 90 px or error >12 (~3%)**. CJ: still a bit glitchy, doesn't want to spend much more on it; the rest is inherent (Flow later). Setting `motionGuardLevel` off/gentle(default)/strong, segmented picker in the Frame Gen panel. `live.log` `guard=` = frames skipped per second.

**Predictive skip (2026-12-08):** if the *previous* gap was too fast for a good generated frame, the next one doesn't call the model at all — the real frame goes up the moment it arrives (~6 ms). Measured before this change: guard-skipped frames were 21 ms (the 16 ms hold removed, but the 16 ms model still ran first), normal frames 37 ms. `gen.csv` note `instant` = predicted skip, `guard` = model ran and was then dropped, `ok` = generated frame shown.

**A skipped frame means an instant real frame (2026-12-08):** when the guard drops the generated frame (or the model returns nothing), the real frame is drawn at once instead of waiting out the half-gap hold. On a turn that is ~5 ms instead of ~40 ms — the place where delay is felt. Trade: during those frames the picture runs at the game's own rate (no inserted frame), which is the right call exactly when interpolation looks worst. A 40 px Strong limit was tried the same day and **reverted**: it dropped generated frames on ordinary turns, which CJ felt as *worse* (game-rate frames with the pacing flipping between hold and no hold) and bought only 16 ms. Strong is back to 90 px. Lesson: dropping frames is not a latency lever; only predicting them is.

## Resource use (2026-12-08, Neural + Gentle guard, RDR2)

Tween: **CPU avg 39% of one core (max 46%), memory ~262 MB**, 28 threads (`Diagnostics/usage.log`, sampled with `ps`). No Neural-off baseline yet. CJ wants Tween to cost the Mac next to nothing: find what the 39% is (render-thread sleep/semaphores, per-frame grids, SwiftUI stats timer).

## What the Windows apps actually do (verified 2026-12-08 from their own READMEs)

Read these before writing anything comparative, and never claim a fact about them that isn't in this list:

- **Veyra** (Likely7/Veyra-NRVideo, GPL-3.0, 7k stars): Windows 11 x64 + DirectX 12, C++. Super resolution, denoising, HDR, frame generation, capture, streaming. **NVIDIA and AMD unified under DirectML** plus HLSL VFG; DLSS/XeSS/FSR options; vendor model variants (SF, NVIDIA original for RTX 50, AMD NR experimental). Most of their own tests used an RTX 5070. **No macOS build.**
- **PushFPS** (DosukaSOL/PushFPS) is built on Veyra. GPU: "any capture card, NVIDIA, AMD or Intel" — RTX 30/40/50 get NVIDIA's methods, every DX12 card gets **PushFlow** (RIFE on DirectML, 2x-4x) and FSR. Also: a frame quality test with **PSNR**, "Optimise for my PC", HUD Lock, Crosshair Hold, hitch fill, video playback mode, streaming sources. **ANR frame generation is by Apex Compute** (that is the "ANR" CJ had seen). Ships a **Linux and macOS preview port** (separate, smaller app, Metal on macOS).
- **Lossless Scaling** (Steam, $6.99) adds frame generation to any window, so it covers a capture preview too.

So: do **not** claim Tween is the only macOS option, and do **not** claim they need an RTX card. The honest pitch is the one the README now makes: written as a Mac app rather than ported, Apple's model on the Neural Engine, zero-copy, delay published per stage — and an explicit list of what they have that Tween does not yet.

## Record (2026-12-09)

Same recorder as Record Compare (`CompareRecorder`, `Kind.clip`), now with `record_kernel` (see "Lag hunt" above): the shown picture only (the renderer's "right" input is always what was on screen), full 1080p, no labels, card sound. Works with frame gen off too. Bottom bar **Record** + Play menu **⌃⌘R**; one recording at a time, either button stops it. Tested: 1920x1080, 60.0 fps, AAC audio. Files: `Movies/Tween/Tween Clip <date>.mp4`. In Lookahead the warped frames aren't pixel buffers, so a clip holds the real frames only. Instant Replay was built and then removed (next section).

## Instant Replay (removed 2026-12-09)

CJ gave Rewind (`github.com/tnrjns/Rewind`, pinned on his profile; co-owned with Tanner Jensen, FSL-1.1-ALv2) as **code to build replay into Tween** - not to run beside it. It was built (commit 3453845: Rewind's ring of 1 s segments, natively via `AVAssetWriter` `.mpeg4AppleHLS`, NV12 blit, +8 % CPU, saved files verified) and **reverted** the same day: in real fullscreen play, delay was 39.9 ms with it on vs 37.0 ms in the previous session without it (+~3 ms, different sessions, not a clean A/B). CJ: "if it is adding extra delay I do not want it… just the record options are fine." If ever revisited, the code is in 3453845; measure it with a same-session on/off A/B first.

## Record Compare: the split was right, the "fix" squeezed it (corrected 2026-12-09)

Commit 8553045 decided the split-screen was wrong because the left half of a clip is the left half of the original and the right half is the right half of the generated frame. That **is** a split-screen: one scene cut down the middle, the same moment on both sides, which is how frame-generation comparisons are normally shown. Its replacement (`fract(uv.x * 2)`) fitted each whole 16:9 frame into a 960-px half, squeezing the picture to 56 % of its width, and v1.0's README still and release clip were recorded that way. Restored to the plain split (verified offline: a ramp across both inputs now comes out as one continuous 0 -> 255 across the width, seamless at the divider). **Re-record the README still and the comparison clip.** If a full-frame-per-side view is ever wanted, it has to be 3840x1080 (two unsqueezed frames), never two frames in one 1920.

## Memory: warms up, then stops (measured 2026-12-08)

Five separate `footprint` sessions, same shape: +7-12 MB during the first minutes, then flat (349 -> 356 MB with the last samples identical). RSS ~265 MB, footprint ~355 MB (the difference is GPU/IOSurface buffers). `leaks` reports nothing of ours. The texture-cache flush and the "stop drawing while hidden" change both came out of this hunt; the flush did not change the slope, so the growth was warm-up, not a leak. Do not run `heap`/`vmmap` against the live app - they suspend it.

## Smooth frame drops (2026-12-09, on by default, its own switch)

CJ's heavy GTA 6 scenes (Series S) dip to 25-27 FPS. A dropped game frame makes a ~50 ms gap, which at target 60 asked Neural for **two** frames. At 17-19 ms each, the first was already late (`gen.csv` notes `pre1/3`, `nil1/3`), so the gap ended in a hole or late frames: shown 50-55, spacing p95 ~50 ms, delay 41-43. Such a gap now gets exactly one frame, at the halfway point (2026-12-10; this replaced `framesThatFit`, which still asked for two when the model looked quick). Reason, measured with a VT probe at 1536x864: the model takes ~11 ms for phase 0.5 but ~29 ms for phase 1/3 or 2/3, so two frames hit the 30 ms timeout (`nil1/3`, proc=30.0) in 45 of 64 drop gaps in CJ's session near trees, showing nothing for 50 ms: the "lag near trees". The game itself was at 28 FPS there (Series S), which Tween can't change. It applies only at target 60 and only when `wanted > 1`, so a steady 30 FPS game is never touched and 90 beta is unchanged. `gen.csv` note `ok 1/2f` = a fitted gap. `live.log` has `drops=on/off`, and `session-report.py` splits on it. Frame Gen panel switch "Smooth frame drops" (`fillDrops`). A console picker was considered and dropped: the renderer measures each gap itself, so it already adapts to any console and game.
- **Real play:** only ~20 s so far (game 29.5, delay 39.3, shown 58.5, one fitted gap). CJ: "it feels so good". **Still owed:** a few minutes on vs off in a heavy scene, then `session-report.py`.
- **Two frames per drop gap re-tested at 720p (2026-12-10, 11 PM, CJ asked after choppy tree areas; Tween live alongside, 60 calls each, real frames from his bridge clip, one call per 33 ms):** one halfway frame: 720p **5.5** ms median (p90 10.5), 1536x864 12.6 (17.2), 1080p 16.4 (23.0). Two frames (1/3, 2/3) in one call (`numberOfInterpolatedFrames: 2`, both come back together): 720p **20.0** (p90 30.3), 1536x864 31.2, 1080p 38.3. The first of the two must be on screen ~16.7 ms after the real frame arrives (~12.7 ms of work), so **no size fits, not even 720p**. Chaining phase-0.5 calls (0.25/0.75 from the halfway frame) needs two calls before the first frame and only trades a hold for an uneven step. Not built. Making it fit would mean showing the gap later, i.e. more delay, which the no-added-cost rule rules out. The chop in those spots is the Series S itself (game 22-28 FPS); the one halfway frame stays.
- Tests: 50 ms gap with a 17 ms model gives 1, 67 ms with 16 ms gives 2, a fast model keeps both, and never below 1.

## Window: always 16:9, one only, reopens mini (2026-12-09)

- **No black bars:** `MiniWindow.prepareFullWindow` runs once the window is known (`TweenModel.window` didSet, one run-loop turn later, so SwiftUI's restored frame is in). It sets `contentAspectRatio` 16:9, so every resize stays 16:9, and corrects a remembered frame with `fullFrame`, which keeps the width and top edge, fits the screen and stays 16:9. Mini already restored the saved aspect. Checked on launch: 1229×691.
- **Always opens normally (CJ, 2026-12-10; replaced "reopens mini"):** every launch is a normal window, never fullscreen or mini, even after a quit or crash in either. `Window` has `.restorationBehavior(.disabled)`. On first window: the old `reopenMini` key is removed, a window that still came back fullscreen leaves it, and `MiniWindow.launchFrame` resets a remembered frame under 900 pt wide (mini left over from a crash) or bigger than the screen to 1600x900 fitted and centred. At quit, mini is still put back to full size first so macOS remembers the full frame.
- **One window:** the scene is `Window("Tween", id: "main")`, not `WindowGroup`, so there is no File → New Window and no ⌘N. One capture card feeds one picture.
- Tests: `fullFrame` (wrong aspect fixed, top edge kept, too tall shrunk onto the screen, a right frame untouched).

## Real-time pacing and the Mac busy hint (2026-12-09; item 3 of next-plan)

- **Why:** the render thread paces generated frames with `usleep`. An offline probe (600 sleeps toward an 8 ms deadline) showed that an ordinary `.userInteractive` thread wakes **~2 ms late** (p50 1.9, p99 2.0, idle or with every core loaded), while a `THREAD_TIME_CONSTRAINT_POLICY` thread wakes **0.003-0.015 ms** late. So every generated frame was landing ~2 ms after its slot.
- **What:** `Renderer.setRenderThreadRealtime` (period 1/60 s, computation 5 ms, constraint 1/60 s, preemptible). The render loop applies it after each wake when the setting changes (`applyPacingPolicy`), so it can flip live. Off puts the standard policy back at `.userInteractive`. The kernel demotes a real-time thread that overruns, so a stuck draw can't hog a core. Capture stays on its `.userInteractive` queue, and audio is CoreAudio's own real-time thread.
- **Switch:** Settings → Features → **Real-time pacing** (`realtimePacing`, default on). `TweenModel` watches the defaults key with KVO, so `defaults write io.github.sjdsjadjajdjsa.tween realtimePacing -bool NO` flips it while Tween runs. That's how the A/B was done. `live.log` has `rt=on/off`, and `session-report.py` splits on it.
- **Same-launch A/B (5:41 PM, 30 fps game, window):** on 206 s at 37.3 ms delay, present 4.6, spacing p95 **23.9**, 60 shown; off 60 s at 37.5 ms, present 4.3, p95 **25.1**, 59 shown. A small gain with no cost. The rest of the p95 is the model's own 15 ms against the 16.7 ms slot.
- **Mac busy hint:** `MacBusyWatch` (TweenModel.swift) sets when the model median is ≥16 ms for 3 s while generating, and clears under 14 ms for 5 s, so it never flickers. `macBusy` shows an orange "Mac busy" in the stats pill (only up while the pointer is at the top) and is logged as `busy=`. Switch: Settings → Features → **Mac busy hint** (`featureBusyHint`). Not yet seen firing in real play: it needs a heavy app running alongside.
- **Not done:** a 40 fps feed (the Xbox dashboard) shows spacing p95 ~46 ms with either setting. That comes from the content (uneven gaps), not from pacing.
- Tests: the policy switching both ways, sleeps waking on time, the setting round trip, and the busy watch (set, clear, no flicker, stop).

## Strength controls and UI tidy (2026-12-09; item 2 of next-plan)

- **Night mode strength** (`nightStrength` low/medium/high, `NightStrength.curve` in `AudioOut.swift`): Low -24 dB 2:1 +5, Medium -30 3:1 +8 (the original), High -36 4:1 +12. Picker under the switch while it is on.
- **Deband strength** (`debandStrength`, `DebandStrength.dither` 0.5 / 1 / 1.5 bits; the shader clamps at 2). Not part of a Look, so changing it never makes the Look Custom.
- **Lip sync fine-tune** (`lipSyncOffsetMs`, -40...+40, clamped on load): added to the Auto hold inside `AudioOut.lipSyncHoldMs`, still within 0...80. A non-zero offset also applies with frame gen off. The slider has no `step:` because macOS draws tick marks for it; it rounds in the binding instead.
- **Tidy (CJ's notes):** the bottom bar hides while Compare or Live Text is frozen (their overlay Live button and Esc are the only way back, no duplicate). In the Frame Gen panel, each explanation now sits under its own control (method/target text under Target, a line under Motion guard).
- Real play: one launch, 130 s, 41.7 ms / present 8.4 against 39.7 / 6.4 the launch before, with the same settings (Vivid, deband Medium = the same dither as before) and an identical draw. That is likely something else on screen, but a same-launch on/off A/B is still owed. Tests: 19 new checks (133 total).

## Bottom bar More button (2026-12-09, shipped; item 1 of next-plan)

`ControlBar` (ContentView) shows Screenshot, Record, Compare, Mini and **More** (chevron). More opens `morePanel` above the bar, right-aligned under More: Record Compare, Live Text, Diagnostics, Reconnect, Fullscreen, Settings as plain rows (`MoreRowStyle`, chosen by the `inMorePanel` environment value in `ControlButton`), one `tweenPanel`. Picking a row closes it; leaving the bottom edge closes it (`onChange(of: openEdge)`), and `isOnPanel` keeps the bottom edge open up to 400 pt while it is up. **Record turns into Stop for a Record Compare too**, since that button is tucked away. Switch: Settings → Features → **More button** (`featureMoreButton`, default on); off = the old single row with the icons-only fallback.
- Real play: 36 s, Neural 39.7 ms delay, present 6.4, 60 shown, spacing p95 22.6, against 39.3 / 6.0 / 22.3 in the launch before. UI only, nothing on the picture's path. CJ: "Looks good".

## Five features and the switches (2026-12-09, committed; CJ hasn't tried each by hand yet)

CJ asked for "everything, each a toggle that actually works". `Features` (TweenSettings.swift) holds one UserDefaults key per optional feature. All are on by default except `featureVerticalCompare`. Settings → Features shows them as switches. Off hides the bottom-bar button, disables the Play menu item and makes the model's toggle and the Shortcut do nothing. Compare and Mini are switches too.
- **Live Text** (⌃⌘T, bar **Text**, `LiveTextView.swift`): `toggleLiveText()` freezes through the Compare machinery with a still (`beginCompare(divider: 1, still:)`, drawn full width). `compareRestart` re-freezes when going straight from Compare to Live Text. It turns the buffer into a CGImage off the main thread, and VisionKit's `ImageAnalysisOverlayView` reads it once (`.text`, `.automatic` interaction, items highlighted). `contentsRect` maps the letterboxed 16:9 picture. Esc / Live leaves it, and Record can't run meanwhile.
- **Shortcuts** (`TweenIntents.swift`): App Intents on `TweenControl.model` (weak, set in `TweenModel.init`) for Screenshot, Record, Record Compare, Set Method (Off/Neural/Lookahead), Next Method, Mini, Compare and Live Text, plus an `AppShortcutsProvider`. If the switch is off, they throw "Shortcuts are turned off…". The build's old "no AppIntents.framework dependency" note is gone.
- **Share after recording:** when a clip saves, `shareableClip` holds a `ShareLink` above the toast for 10 s. It is plain `overPicture()`, not glass, because it is up over the moving picture.
- **Vertical Compare clips:** `CompareRecorder.Kind.vertical` is 1080×1920, and `record_kernel` mode 2 (`record_source`) is stacked, original on top. Each half is the middle 1215×1080 of the frame (81/128 of the width), so nothing is squeezed. The overlay has a horizontal divider and a label per half. Tested on the GPU: the edges and middle land on the right source columns.
- **Loopback test** (Diagnostics card, `LoopbackTest.swift`): `runLoopback` runs ~6 s on the render thread, drawing 12 solid black/white frames 0.5 s apart and noting each one's `presentedTime`. Meanwhile the capture thread feeds the mean brightness (`DuplicateDetector.wantsMean`, only during the test). A flip counts when the brightness crosses the middle of the learned black/white range, and the first two flips are warm-up. The result is the median of flip on screen → arrival, which is the whole loop including the card. `live.log` gets a `loopback:` line. It is untested on real hardware, so it needs the HDMI loop.
- **Bottom bar:** `ViewThatFits` switches to icons only when the labels don't fit. ⌃⌘F was removed from the bar button because it duplicated macOS's own View → Enter Full Screen.
- **Real play (same day, CJ busy with other apps):** Neural 38.3 ms, 60 shown, spacing p95 23.5, identical to the launch before (38.3 / 23.4). CJ: "feels fine… I don't think anything changed." None of the five was exercised by hand yet, so the first real try of each is still open.
- Tests (104): the vertical kernel's crop, the loopback timing (50 ms loop reads 50, a picture that never flashes gives none), switch defaults, Live Text off does nothing, and `pictureUnitRect`.

## Interactive Compare (2026-12-09, shipped)

**⌃⌘C**, the bottom bar's **Compare** button (it turns into **Live**), and **Esc** or the overlay's **Live** button to leave. Neural only, like Record Compare.
- **During play:** after each generated frame the renderer sets `lastPair = (prev.buffer, mid)`. That is two references, with no copy and no draw. It is cleared when frame gen is off, so no buffers are held then. Because the pair always exists, Compare works on a paused game. Same-session real play: Neural 37.4 ms and 60 shown, against 37.5 ms the launch before. Delay before and after a freeze was identical (37.3 / 37.4). CJ: "Looks good".
- **Frozen:** `serviceCompare()` runs at the top of the render loop. While frozen it leaves the mailbox frame where it is, so `submit` stops waking the thread, and draws only when the divider moves or the drawable changes (`drawableChanged()` from `MetalVideoView`). `drawCompare` is the live NV12 pipeline (Look and sharpening) drawn twice with a scissor: `prev` left of `compareSplitX`, the generated frame right of it. Leaving clears `lastReal`, so pacing restarts from the next frame. `beginCompare` answers `false` when Neural hasn't made a frame yet (toast).
- **The real side is `prev`**, the frame on screen at that moment without frame gen. That is the same pairing Record Compare uses.
- **UI:** `CompareOverlay` (ContentView) maps the drag to 0-1 across the letterboxed 16:9 picture (`pictureRect`, the same fit as `Renderer.fitScale`). It has a white line, a plain `overPicture(in: .circle)` handle and Real / Generated labels. Compare can't start while recording, Record can't start while frozen, and switching method, going mini or reconnecting ends it.
- `live.log` has `cmp=on/off`. Frozen seconds show `shown=0`, so `session-report.py` already leaves them out.
- Tests: the divider column for 16:9, 21:9 and 4:3 windows (the bars are skipped), clamping, and no compare without Neural.

## Mini window (2026-12-09, shipped)

`MiniWindow.swift` + `TweenModel.toggleMini()`: Play menu **⌃⌘P**, the bottom bar's **Mini** button, or the mini window's own **Full size** button (or a double-click on it). The same window, with no second window or drawable. It goes to `.floating`, `[.canJoinAllSpaces, .fullScreenAuxiliary]`, `contentAspectRatio` 16:9, traffic lights hidden, and a remembered frame (`miniFrame` default, fitted back onto the screen) or 480×270 in the bottom-right corner. Exit restores the frame, level, Spaces behaviour, aspect/increments and fullscreen as saved. From fullscreen it leaves fullscreen first (`didExitFullScreen`) and toggles are ignored until that lands (`isBusy`). Quitting while mini restores first, so macOS remembers the full size.
- **Frame gen pauses, not stops:** `applyFrameGen` sets the renderer to nil while `isMini`, and the loaded Neural session stays loaded, so full size gets Neural back at once. A model still loading waits. Lip sync uses `frameGenActive`, and Record Compare stops and can't start in mini. Record keeps running.
- **Layout:** in mini only the picture, the recording badge, toasts and a hover-only `MiniBar` (mute, Full size). There are no panels or stats pill, and the pointer never auto-hides. `WindowDragGesture` moves it from anywhere. The SwiftUI min size switches to 288×162 one run-loop turn *before* the window shrinks, or AppKit holds the old 720×405 minimum.
- `live.log` has `mini=yes/no`, logged as `framegen=off` while mini. `session-report.py` shows mini as its own setup.
- **Real play (same launch, 2026-12-09):** mini 110 s, delay **4.8 ms**, 60 shown, spacing p95 20.5. Full size before it: Neural 39.5 ms, and back to full size Neural resumed at once (37.5 ms on the first line). CPU ~22-27 % of a core in mini vs ~39 % for full Neural (older measurement). CJ: "mini player looks so good… I'm able to use it in mini player." The full-size stretch *after* mini was only a few seconds: a longer one is still worth reading.
- Tests: corner placement, refit of a remembered frame, minimum size, small screens, never mini at launch.

## Sound: boost, lip sync, night mode (2026-12-09, shipped)

All in `AudioOut.swift`; the Sound panel has the slider (0-200 %, shown as a %) and two switches. CJ played it: "I think it's better... the audio".
- **Volume/boost:** applied in `render` by `SoundShaper` (eased ~10 ms, so no clicks); the mixer stays at 1. Above a gain of 1, `softClip` (untouched below 0.8, tanh bend above it, slope 1 at the knee) rounds peaks. At ≤100 % with night mode off it's a plain multiply; at exactly 100 % it returns early.
- **Lip sync** (default on, only while frame gen is on): hold = picture delay (`latencyMs`) − the sound's own delay (smoothed natural ring backlog + `outputNode.presentationLatency`), clamped 0-80 ms, retargeted only when it moves ≥3 ms. The hold is reached by reading the ring 1 % slow (or fast, to shrink it) with linear interpolation: 10 ms of hold per second, no gap. The 30 ms trim now sits *on top of* the hold, so the backlog stays bounded (ring 160 ms = 61 KB). A stall that eats into the hold lowers it to what is really there and it regrows. `live.log`: `audio=on/<frames>/<queued ms>/hold<ms>` (queued excludes the hold). Measured: hold 22 ms with Neural at 37.5 ms delay.
- **Night mode** (default off): stereo-linked peak detector (5 ms attack, 200 ms release), 3:1 above -30 dB, +8 dB makeup; a full-scale blast comes down ~12 dB, quiet speech up 8 dB. Sample by sample, no lookahead, no buffer; the soft clip catches the attack.
- **Real play (same launch, window, Neural):** delay 37.5 ms vs 37.7 in the launch before, shown 60, cadence median 16.6 ms; `drop` stayed at the 816 frames of startup trim. Only ~30 s were played in front and no off-half was played in the same launch, so a longer on/off A/B is still worth doing.
- Tests: 11 new checks in `Tests/main.swift` (gain, soft clip, easing, night mode, lip-sync math, settings).

## Sound: played by Tween, not the preview node (2026-12-08)

CJ reported the sound sitting behind the picture. `AVCaptureAudioPreviewOutput` was the path: its buffering is invisible and unchangeable, and the audio code had not changed all day (only a format re-apply on record start). Replaced with `AudioOut.swift`: the card's audio arrives through the same `AVCaptureAudioDataOutput` the recorder uses (Float32, planar, 48 kHz, always in the session). Measured device buffers: **13.8 ms** in (card), **11.2 ms** out (TANCHJIM USB DAC).

**Two designs failed before the third worked - read this before touching audio again:**
1. `AVAudioPlayerNode` + `scheduleBuffer`: the queue has no limit, so any hiccup left a permanent backlog and the sound drifted behind the picture again (CJ hit exactly that). `heap`/`vmmap` probes suspend the app and are enough to cause it - never run them on the live app.
2. The ring design has to *bound* the backlog, not just buffer it: writing into an 80 ms ring still settled at 32 ms queued, because producer and consumer run at the same rate and a one-off burst never drains.
3. **What works:** `AVAudioSourceNode` pulling from a fixed ring, oldest frames dropped when the ring is full or when the backlog passes 30 ms (trimming to ~15 ms). `live.log` carries `audio=on/<frames>/<queued ms>`, which reads 11-21 ms and cannot climb.

- Planning buffers must be **planar**; an interleaved `AVAudioPCMBuffer` makes `connect`/`start` fail and the engine retried ~2,600 times a minute before that was caught.
- macOS 27 renamed `play()` -> `playAudio()` and `connect(_:to:format:)` -> `connectNode(...)`; `AudioOut` uses `#available` branches so the macOS 26 target still builds without warnings.
- Bonus: Record Compare no longer reconfigures the session at all (`beginAudioTap`/`endAudioTap` only set/clear a closure), so the 20 Hz fallback cannot be triggered by recording.
- `live.log` carries `audio=on/<buffers>`; it should climb ~94/s at 48 kHz with 512-frame buffers.

## Never let a latch clear itself inside the code it gates (fixed 2026-12-08)

The multi-frame rewrite moved the camera-motion estimate *inside* the generation loop. `lastGapFast` (a fast turn skips a generated frame) is set from that estimate, so once it latched true the loop was skipped, the estimate never ran again, and **frame generation stayed off for the rest of the session** - seen in the log as `gen=0` for 29 of 40 samples after a fast turn. Fixed by measuring every gap, before deciding, and assigning `lastGapFast = tooFast` unconditionally each gap. The estimator is 0.45 ms on the render thread now instead of running in parallel with the model; that is the price of the invariant.

## Packaging and updates (2026-12-08)

- **Icon**: `Tween/Assets.xcassets/AppIcon` - the loading-screen mark (two glass drops joined by a small middle one) drawn at 1024 and cut to every size. `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` is set in both configurations; the bundle carries `AppIcon.icns` and `CFBundleIconName`.
- **DMG**: `scripts/package.sh` builds into `build/package`, signs ad-hoc, and lays out a drag-to-Applications image with the mark and the "Open Anyway" line drawn on the background (`.github/assets/dmg/`). **Trap:** the Finder AppleScript only takes effect on a volume Finder can browse - attaching with `-nobrowse` silently ships the default layout. Mount has to be at a fixed `/Volumes/Tween` for `tell disk "Tween"` to resolve.
- **Updater** (`Updater.swift`): no third-party framework, no background checks. One request to the GitHub releases API when you press Check, then download + mount + replace in place + reopen. Version compare is numeric (0.10 > 0.9). While the repo was private an unauthenticated check got a 404; since v1.0 the repo is public and the check works.

## Glass polish, and a window trick that had to be undone (2026-12-08)

- **Do not fake a transparent window.** Making the Settings window `isOpaque = false` with a clear background did not produce Liquid Glass - it produced a see-through panel with nothing refracting, and it broke dragging and placement. Reverted: Settings is an ordinary titled, draggable window with one `.tweenPanel` inside it over a soft vertical gradient (`SettingsBackdrop`). That is where Liquid Glass belongs; a window with no background layer behind it has nothing to blur.
- Glass surfaces now use `.interactive()` where they respond to the pointer (the stats pill opens the diagnostics card), which is Apple's own specular pointer response.
- All panels use one corner radius, 26, `style: .continuous` (the macOS squircle) - earlier there were 24 and 26 and two corner styles.
- The Sound panel's device line is truncated in the middle with the full name in a tooltip, so a long DAC name can't push the panel's layout.

## README restructure (2026-12-09)

The front page was 317 lines. It is now ~128, with the long material moved to `docs/`: `frame-generation.md` (how the methods work and where the milliseconds go), `measurements.md` (every number and how it was taken) and `diagnostics.md` (what each `live.log` field means). Charts live where they earn their space: the compare still leads, the delay bar sits under the numbers table, the methods timeline and the app screenshots come after. When adding a feature: one row in the Features table, one line in the docs it belongs to, and a measured number if it claims anything.

## README image from a real Compare clip (2026-12-09)

`scripts`-free: the clip is pulled from `Movies/Tween`, and `/tmp/pick.swift`-style sampling picks the **frame whose two halves differ most** (mean absolute difference between left and right on a 192×108 grid) instead of a guessed timestamp - a still with no motion shows nothing. The chosen frame (27.5 s clip, best at 20.5 s, difference 8.2) is `.github/assets/compare.png` and leads the Screenshots section. Clips stay out of the repo (129 MB); only the still is committed.

## Sharpening: the adaptive version was built, measured, and not shipped (2026-12-09)

Idea: replace the plain unsharp mask with a contrast-adaptive one so 80-100 % stops making halos. Built it, measured on the paused console frame with `/tmp/measure.swift` (mean |Laplacian| for edge energy, overshoot beyond the neighbours' min/max for halos):

| | edge energy | overshoot |
|---|---|---|
| sharpen 0 | 3.26 | 0.156 % |
| adaptive, full | **5.01** | 0.489 % |
| plain formula, 0.8 (documented earlier) | **3.6x of flat** | not measured |

So the adaptive kernel sharpens *less* than the formula it would replace at a lower slider position, and without the old formula's overshoot number there is no evidence the halos are better. Reverted; the shipped sharpener is unchanged. The missing piece before this can be judged is an overshoot measurement of the plain formula on the same frame - cheap, and it should be taken before the idea is tried again. CJ's verdict on the shipped sharpener stands as the baseline.

## Motion guard regression: Gentle made play stutter (fixed 2026-12-09)

CJ: "shown fps goes 35-60… Gentle makes it feel worse when it used to feel great." Real RDR2/GTA session: Gentle (140 px / error 15 / local 8 %) guarded **656 of 2,400 gaps (27 %)**, and each trigger also skipped the next gap (`lastGapFast` latch), so shown fps swung 60↔38 and cadence p50 went 16→32 ms. Guard Off in the same session: steady 60, cad 15.7/19.6. Cause: the local-motion limit was tuned on a calm scene (p90 2.3 %); in open-world play `loc` sits at 9-20 % for seconds at a time (NPCs, foliage). **A skip is a stutter**, so a guard that fires often is worse than the glitch it hides.

Fixed: Gentle = 192 px / error 30 / local 30 %, no hold-next (target ~1-2 % of gaps); Strong = 144 / 20 / 20 % with hold-next. `motion.txt` now also histograms local motion per gap, so the limits can be set from real play. First seconds on the fix: shown 57-60, guard 0-2/s. **Rule: never change guard limits without a real-play session compared against guard Off.**

## Motion guard: local motion, measured (2026-12-09)

The guard only knew the camera's global slide and leftover error, so a character turning its head - a few cells moving hard while the camera stays put - never fired it, and the generated frame glitched on the head. `MotionEstimator` now does a second pass at the winning shift and reports `localShare`: the share of grid cells that still differ by more than 20/255. The guard fires when that passes a limit (Gentle 8 %, Strong 5 %), and `live.log` carries `loc=` (per cent).

First play session with it: `loc` p50 0 %, p90 2.3 %, p99 18.9 %; the guard skipped frames in only 7 of 90 samples (max 11 per second). CJ: "normal play perfect, spins so good, pretty much perfect - barely noticeable shake". So the local rule is conservative by design: it fires in the extreme moments and leaves ordinary play alone. If the residual shake ever bothers him, the next step is comparing Gentle with Strong rather than lowering both.

## Colour grading and the quality setting that did not ship (2026-12-09)

- **Picture panel** (right edge, under Sound): Saturation 0-200 %, Vibrance / Contrast / Warmth -100…+100, neutral by default, Reset. All of it is a `ColourParams` uniform applied in `tween_fragment_nv12`, `tween_fragment_warp` and the RGB fallback, in the draw that already happens - no extra pass, no delay. Neutral values keep the picture bit-identical, so it cannot regress anyone who leaves it alone.
- **Half-size interpolation (Full / Auto / Fast) was built and reverted the same night.** The idea: run the model at 960x540 when 1080p cannot finish in its slot, so the cadence becomes exact. It fails because the card's frames cannot be locked on the render thread (`CVPixelBufferLockBaseAddress` fails while the GPU holds the texture), so the scaled pair was never produced and the model returned nil - frame generation silently stopped (`note=nil1/2`, `model=0.0`). The fix is to scale on the capture thread or in Metal. Do not re-add the setting until that is done.

## The pacing was presenting a draw late, every gap (fixed 2026-12-09)

The generated frame's slot is `arrival + gap/2`, but the code slept *until* that slot and only then issued the draw - so the frame was presented a draw (3-5 ms) after its slot, every single gap. Subtracting the measured draw lead (`drawLeadMs`, an exponential average of drawable + encode + commit) from the sleep puts the present on the slot instead.

Measured on a 30 fps game, 70 samples before and 40 after:

| | shown | delay | cadence median / p95 | p90 of p95 |
|---|---|---|---|---|
| before | 56 | 37.6 | 16.9 / 25.9 | 49.1 |
| after | **60** | 38.2 | 16.8 / **23.9** | **32.6** |

Costs +0.6 ms of delay and removes the worst spacing. The remainder (~24 ms p95 against ~19 for plain passthrough) is the model's own 12-16 ms against a 16.7 ms slot.

## Why the model costs 14 ms during play: it is contention, not scheduling (2026-12-09)

Split the interpolation call into engine time and wake time (`live.log` now carries `eng=`/`wake=`):

| state | engine | wake |
|---|---|---|
| window hidden, not drawing | **7.9 ms** (matches a bare probe: 6.5-7.6) | 0.0 |
| window visible, presenting 60 fps | **11.5-13.4 ms** | 0.0 |

Same buffers as the probe (`Diagnostics/firstframe.txt`: 420v, 1920x1080, IOSurface, 2 planes, row 1920). So **VideoToolbox's engine itself runs ~5 ms slower while the display is being driven** - it shares memory bandwidth with presentation. That is the whole 8.8-vs-15 mystery: the cheap readings were taken with the window hidden (or occluded), which is why the earlier "8.8 ms" baseline was optimistic and the pause menu now reads 15.

Consequences: during play the model is 12-14 ms against a 16.7 ms half-gap, i.e. ~3 ms of slack, and cadence p95 sits at ~23 ms against ~19 for passthrough. This is the floor with Apple's model on this machine; a cheaper interpolator is the only way past it.

## Frame cadence: measured, and two pacing fixes that made it worse (2026-12-09)

`live.log` now carries `cad=<median>/<p95>` of the interval between presented frames. On a 60 fps picture both should be ~16.7 ms. Measured in one sitting:

| method | shown | median | p95 |
|---|---|---|---|
| Neural | 56-60 | 16.9-17.5 | **22.5-27.1** |
| Off (passthrough) | 60 | 16.6 | 19.4 |
| Lookahead | 30-33 | 33.2 | 35.9 (its flow took 10.7 ms against a 4 ms budget, so it generated nothing) |

**Why the judder is real:** during gameplay Apple's model costs ~15 ms (8.8 ms in menus - it *is* content dependent, contrary to the synthetic probe), and the generated frame's slot is 16.7 ms. ~1.5 ms of slack means the mid lands late whenever the model wobbles, and the mid-to-real interval shrinks.

**Two fixes, both measured worse, both reverted:**
1. **Pace off the card's repeat** (the repeat arrives exactly half a gap later, by hardware). Waiting for it instead of sleeping pushed the present *past* the slot by the present latency: p95 45 ms.
2. **Skip the mid when it is late** (threshold 0.35 gap). p95 47 ms, shown down to ~54 - the mid was being dropped often.

So the current best-effort pacing stands (16.9 / 23.5). Even 60 fps pacing would need the model at ~12 ms or less in gameplay; that is Apple's floor, not a scheduling bug. Left to try: `maximumDrawableCount` (currently 2) - passthrough alone shows ~3 ms of present-side jitter (16.6 / 19.4), so a third drawable may shave the base wobble.

## Panel width, and a widget that stuck out (2026-12-08)

The Frame Gen card was 300 pt wide and one of its controls did not fit: a small rounded block of the panel's own background leaked past the card's right edge, at the height of the header. It was invisible in code review and obvious in a capture. Widening `PanelCard.width` to **340** gave the layout room and the block disappeared - measure the panel, do not assume the width is enough for the controls inside it.

## UI additions (2026-12-08, after the target work)

- **Sound panel** names the Mac output device (`AudioRoute.swift`, CoreAudio default-output name, refreshed every second, also logged as `out=` in live.log). Tonight's audio confusion was the sound going to the TUNDA/TANCHJIM USB DAC - now the panel says so.
- **Hotkeys** in the **Play** menu: `⌃⌘M` method cycle, `⌃⌘G` guard cycle, `⌃⌘S` screenshot. Verified end to end by sending the keystrokes and watching `framegen=`/`mguard=` change in live.log. The model moved to `TweenApp` so the menu can reach it (`ContentView` takes `@Bindable var model`).
- **Frame quality figure** in the diagnostics card next to Mac delay, from the last PSNR measurement.
- **Settings**: "Reset to defaults" for the four look settings, and the version row that was already there.
- The pill shows `Shown` as `achieved / target` when the target is above 60. The Frame Gen row is labelled **Target** (it said "Smooth to" while offering 60 / 90 beta).

## Quality check (PSNR) and card recovery (2026-12-08)

- **PSNR quality check**: a button in the diagnostics card (Neural only). While it runs, frame generation pauses, three consecutive real frames are collected, the model is asked for the middle one from the outer two, and the result is scored against the frame it never saw (mean squared error over luma -> dB). 8 samples, ~1 s. It changes no setting and stops by itself. CJ has not pressed it yet: the number is unverified until he does.
- **Card recovery**: if the signal is 0 for ~2 s while the app believes it is live, `TweenModel.beginRecovery()` retries opening the card at 1 s, 2 s, then every 5 s until it comes back, showing "Looking for your capture card?". It never runs while frames flow, never touches a setting, and Reconnect cancels it. Unverified by unplugging (that needs CJ's hardware).
- **Dropped on purpose**: auto-profile by game FPS. The dashboard reports ~0 fps, menus 30, cutscenes 24-30, and hitching games dip constantly - an automatic switch would thrash the owner's own settings. CJ's call, and the right one.

## Target rates: what multi-frame really costs (measured 2026-12-08)

The renderer can make several interpolations inside one gap (the target divides the gap into slots; the real frame closes it). Measured on the pause screen, 30 FPS game, 1080p:

| target | generated per gap | shown | delay | model time |
|---|---|---|---|---|
| 60 | 1 | 60 | 36.9 ms | ~9 ms |
| 90 | 1-2 (best effort) | **75** | **41 ms** | ~30 ms for two calls |

So 90 works, reaches about 75 fps on a calm scene, and costs ~4 ms of delay because two calls leave no slack in a 33 ms gap. 120 needs three calls (42-51 ms) and does not fit. It ships as **"90 beta"** in the picker, with the cost written under it; 60 stays the default and is byte-identical to before (same delay, same pacing).

Two traps found on the way, both worth remembering:
- `floor(target / gameFPS)` flips between 2 and 3 slots when the game measures 29.8 instead of 30; **round()**, clamped to 1...4.
- The "can this call finish before its slot" pre-check rejected almost every gap, because the render thread starts each gap 6-9 ms late (it was drawing the previous real frame). Ask only whether the slot has **already passed**.
- **The model is not the bottleneck, and an earlier note here was wrong.** A bare probe on **the card's own dumped frames** (`Diagnostics/frames`, written when a `Diagnostics/dump` file exists) gives **6.9 ms** per call, exactly like synthetic content: 6.8 ms smooth, 6.8 ms noise, 6.9 ms uncorrelated. Inside the app it is **8.8-9.2 ms** for one call, ~10 ms per call when two run back to back. The old "median 14 ms" was a **measurement bug**: after the multi-frame rewrite the logged `mid` included the pacing sleeps. `live.log` now carries `model=` (the calls alone); `mid=` is the whole gap step.
- What limits 90 and 120 is the **draw path**, not the model: three interpolations plus the real frame is four draws inside 33 ms, which leaves nothing for the present. 90 measures 74 shown at 41 ms; 60 is 37 ms.

## Sharpening (shipped 2026-12-08)

A four-tap unsharp mask on brightness, inside the existing display shaders (`tween_sharpen` in `Shaders.metal`; NV12, warp and RGB paths), driven by `renderer.setSharpen(0...1)` and the `sharpen` setting, 0-100 % slider in the left panel under the frame-gen controls. Default 0 (off). Cost: four texture taps in the same draw call - no extra pass, no frame, no measurable delay. Verified by rendering one still through the real `tween_fragment_rgb` at 0 and 0.8: edge energy (mean |Laplacian| of luma) 1.77 -> 6.36, i.e. 3.6x, same input.

## Upscaling: what Apple actually offers (probed 2026-12-08)

`VTLowLatencySuperResolutionScalerConfiguration` (VideoToolbox, macOS 26+) is **supported** on this Mac: `maximumDimensions` 1280×1280, `minimumDimensions` 96×96, scale factors 1.5 / 2.0 / 4.0. Measured with a standalone probe: **1280×720 → 1920×1080 (×1.5) works at 1.4 ms per frame** (median, n=10); a **1920×1080 source is refused** (destination pool comes back nil), and 1280×720 ×2.0 is refused too. So it cannot upscale a 1080p capture — don't promise 1080p → 4K with it. MetalFX (`MTLFXSpatialScaler`, `MTLFXTemporalScaler`, `MTLFXFrameInterpolator`) is the other local option: spatial takes any size; temporal needs the game's motion vectors and depth, which a capture card never provides.

Also present and untried: `VTOpticalFlowConfiguration` (Apple's optical flow, with quality prioritisation) for Lookahead, and `MTLFXFrameInterpolator` as a second interpolation engine to compare against VideoToolbox.

## The card can fall back to 20 fps (fixed 2026-12-08)

Pressing **Record Compare** dropped the card from 60 to 20 Hz at that instant (proven in `live.log` at 7:49:57): adding the recorder's audio tap reconfigures the session and macOS resets the device to its default format - the same fallback guarded against at startup. At 20 Hz the even-spacing half-gap is 25 ms, so delay went ~37 → ~45 and stayed there after stopping, which read as "recording and then Tween both add delay". Fixed: `CaptureEngine.restoreChosenFormat()` after every audio-tap commit, plus a ~2 s watchdog (`watchFormat`) that puts the chosen format back for any cause and shows a toast. `live.log` now has `rec=on/off`. Recording costs ~1.7 ms while it runs (present 5.9 → 7.3), nothing after.

## Record Compare (shipped 2026-12-08)

`CompareRecorder.swift` + `Compare.metal`: bottom-bar button (needs Neural running), red badge + timer at top. Saves `Movies/Tween/Tween Compare <local date>.mp4`: 1080p60 H.264 40 Mbps, left half = original, right half = Neural, same game moment (next to a generated frame the left shows the previous real frame). GPU composite + hardware encode on its own queue; drops a frame rather than stall. Overlay (divider, "Original" / "Tween Neural" pills) drawn once with AppKit. CJ's first clips: 59.9 fps, max gap 26.7 ms.

**Sound (2026-12-08):** the card's audio goes in as AAC 192 kbps. `CaptureEngine.beginAudioTap` adds an `AVCaptureAudioDataOutput` (LPCM 48 kHz stereo) only while a recording runs and removes it on stop, so it costs nothing the rest of the time. The writer session starts at the first picture, 150 ms early, and both tracks keep their absolute host-clock timestamps, so audio and video share one clock. Verified: a 5.7 s test clip has avc1 1920x1080 + AAC, both starting at 0. **A/V sync against real sound has not been judged yet** — listen to one clip with CJ before calling it done.

## Settings (⌘, or the gear in the bottom bar)

`TweenSettings.swift`, all `@AppStorage`: **Play the intro** (on), **Intro sounds** (on), **Theme** Auto/Light/Dark (Auto follows macOS), **Panels** Liquid Glass/Solid (`.tweenPanel(in:)` / `.tweenButtonStyle()` instead of raw `.glassEffect` / `.buttonStyle(.glass)`). Looks only; nothing touches the video path. CJ wants Tween super lightweight: no feature may add delay.

## Diagnostics

- `~/Projects/Tween/Diagnostics/formats.txt`: every format the card offers, the chosen one (`*`), the active format, and whether the Game Mode keys are in the built app.
- `~/Projects/Tween/Diagnostics/live.log`: one line every 2 s: signal, game, shown, delay (arrival → screen), stamp (diagnostic only), instant, fullscreen, drawable size, and with Neural on the per-gap averages: `mid` (Neural call), `pool`/`proc` (getting a buffer vs the model), `q` (arrival → render thread starts), `idle`, `est` (motion guard wait), `slp` (pacing sleep), `nd` (blocked for a drawable), `pres` (commit → screen), `busy` (whole render pass), `tot` (arrival → screen, real frame). Use it to watch a play session without interrupting CJ.
- `~/Projects/Tween/Diagnostics/gen.csv`: the same figures per generated gap, last ~2 min, rewritten every 2 s by the stats timer (nothing is written on the render thread). This is how the delay budget was found, and how to check any future pacing change.

**Screenshots (retaken 2026-12-09):** `.github/assets/frame-gen.png`, `sound-picture.png`, `more.png`, `diagnostics.png` and `settings.png` are 1280×694 window captures over GTA 6 (top 26 px cut to drop the window buttons); `intro.png` is rendered offline from `Intro.metal` at the same size (time 3.0, form 1, open 0). A synthetic mouse can't open the hover panels, so `ContentView.openForScreenshot()` reads **`TWEEN_SHOT`** once the intro is done: `left`, `right`, `top`, `bottom`, `more`, `diag` or `settings` opens one; `tour` shows each for 4 s in that order and then closes them, so **one relaunch covers every still**. It stays in the app (unset, it does nothing). Recipe: ask CJ to be in a bright game scene and to OK the relaunch; `launchctl setenv TWEEN_SHOT tour`; run a loop that waits for a new `startup:` line in `live.log` and `screencapture -x -o -l <window id>` once a second (window id from `CGWindowListCopyWindowInfo`, owner "Tween", layer 0); `zsh scripts/build-run.sh`; `launchctl unsetenv TWEEN_SHOT`; pick frames from a contact sheet. `sips --cropOffset` silently did nothing here; crop with `CGImage.cropping`. A window that isn't key draws its switches grey, so prefer frames after it has focus. **Lessons from the 2026-12-10 retake (CJ was furious, read this):** Tween must be the key window for the whole tour or switches, Done and segments come out grey; forcing `.environment(\.controlActiveState, .key)` does **not** fix it (tried, removed). So launch once with plain `open` (it takes focus) and tell CJ beforehand that Tween will come to the front for ~40 s and he must keep the mouse off the window (a hovered row or button is highlighted in the shot). Never `activate` mid-run, never relaunch repeatedly, and stop the instant CJ says stop. In-game light changes fast and GTA drops into a letterboxed idle camera after ~30 s without input, so check the first frame for bars before trusting a run. Crop for README: cut 24 px top (window buttons) and 8 px bottom at 1600x900, then scale to 1280x694, so the HUD's top line isn't clipped.

**Stability (2026-12-08):** no crash reports across the day's sessions. A 4.3-minute watch during play: RSS 252 → 257 MB with the steps getting smaller (cache/page warm-up, not a straight line), **30 threads, unchanged**, and `leaks` finding only 160-byte CFStrings inside Apple's CinematicCommunication framework — nothing of ours. `footprint` reports 358 MB (peak 470 MB), which includes the card's IOSurfaces, two drawables and the model. CPU 38–41 % of one core with Neural. Nothing unbounded in the code: stat rings, `GenLog`'s 4000 rows and the frame pools are all capped. If a future long session still creeps, diff `heap` between two snapshots.

**Theme check (2026-12-08):** Solid panels + Light theme were launched and screenshotted: white card, separator stroke, readable dark text; the glass-only tint is correctly ignored in Solid. The two preferences were written and deleted again afterwards, so CJ's settings are untouched.

**Diagnostics panel:** the chart button in the bottom bar (or a click on the stats pill) opens a Liquid Glass card over the picture: the last two minutes of Mac delay as a filled line with the average, and with Neural on, where the last two seconds went. `tweenPanel(in:tint:)` takes an optional tint, used to darken this big card so text stays readable over bright picture. Read-only — nothing in it is on the picture's path.
- `Diagnostics/` is git-ignored. The app writes there while the source tree is next to it; on any machine without it, the same files go to `~/Library/Logs/Tween` (`DiagnosticsFolder.swift`), so nothing writes to a path that doesn't exist.
- **Nothing personal in the repo:** the signing team lives in `scripts/local.env` (git-ignored) and `build-run.sh` passes it to `xcodebuild`; the project file carries no `DEVELOPMENT_TEAM`. Note that the *built app's signature* contains CJ's Apple ID email, so a binary from a Personal Team should never be published.

## Audit (2026-12-08, two passes)

Fixed: `instant` were never registered as a default, so a fresh install ran at 42 ms instead of the documented 37 (now Neural/60/Gentle/Instant out of the box); `NeuralInterpolator` serialises `process` against `endSession` (switching Method mid-play used to tear the session down under a running frame); `CompareRecorder` has a `closed` flag checked on its own queue (an audio packet could append after `markAsFinished` and the clip got deleted); changing Method away from Neural stops a running comparison; hover panels stay shut while the diagnostics card is open; the capture engine forgets its audio device when it reconfigures; the diagnostics row says "Motion field" in Lookahead.

Verified and fine: Info.plist strings, Game Mode keys and category in the built app; `Support/Info.plist` is the file that supplies the Game Mode keys (not dead); `defaultSize` and the stored window frame; the first audio packet lands after the session start (150 ms pre-roll covers it).

**Packaging trap:** the Release build carries `com.apple.security.get-task-allow` and is **not sandboxed**. Fine for CJ, blocks notarization for anyone else.

**Not a bug, remember it:** black bars in a screenshot are usually the game's own letterboxing (RDR2 cutscenes are ~2.35:1). Check `live.log`'s `drawable=` before chasing it: it stays 1280x720.

**Left, low:** ~400 KB string built on the main thread every 10 s; file writes on the capture and render threads (micro-hitches); Lookahead's phase ignores the ~4 ms to screen and `MotionField` has no single-flight guard; frame-gen preference keys are literal strings in two places.

## Known issues / to check

- **Game FPS may miss slow cinematic pans**: the DuplicateDetector threshold is 0.05 (mean |ΔY| on a 96×54 grid), set from `dupdiff.txt`; still worth watching for slow pans.
- **Signing: fixed (2026-12-08).** Automatic signing with CJ's Personal Team. The Team ID is deliberately **not** in the project: it lives in `scripts/local.env` (git-ignored) and `build-run.sh` passes it to `xcodebuild`. If Xcode writes it back into `project.pbxproj`, revert that line before committing. Camera/mic popups no longer return on relaunch. CJ clicked **Allow** (not Always Allow) on the Keychain popups for `codesign`, so builds may ask for the Mac login password again; tell CJ to click **Always Allow** next time.
- **`xcode-select` points at Command Line Tools**, so plain `xcodebuild` fails. Prefix builds with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` until CJ runs `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.
- The built app lives in DerivedData (`~/Library/Developer/Xcode/DerivedData/Tween-*/Build/Products/Release/Tween.app`); CJ can't easily find it to reopen. Open it for CJ with `open`, or offer an Applications copy / Dock shortcut.

## Next steps, in order (2026-12-09)

1. **CJ's two calls**: press Measure frame quality once; judge 90 beta in play. Also one real-play session on the audit build vs v1.1.
2. **The eight approved features, in `ROADMAP.md` order**, starting with Interactive Compare. Talk to CJ before building each; real-play A/B vs off before shipping.
3. ~~Instant replay~~ - removed; do not rebuild without CJ asking (see "Instant Replay (removed)").
4. **A real even 60** - half-size interpolation done properly (scale on the capture thread or in Metal), then judge the softness with CJ's eye.
5. Only then: more picture features (the sharpening line needs an overshoot measurement of the shipped formula first).

CJ's standards: test everything with real play before calling it done, no bloat, every feature must actually be good, no extra delay or resource cost.

Names are Tween's own (Neural, Flow, Lookahead, Auto Pace, Instant). Don't reuse PushFPS/Veyra names.

## Working rules

- Build and relaunch with `scripts/build-run.sh` (`--no-run` to only build). A bare `xcodebuild` fails with "requires a development team" because the team ID lives in the git-ignored `scripts/local.env`, not the project. Then and read `Diagnostics/` to check results. Tell CJ when he needs to close PushFPS or press anything.
- Commit in small, named steps and push to `main` when a step works.
- README stays polished: update the feature table when something ships.

## Crosshair Hold (removed 2026-12-09)

Built and removed the same day at CJ's call. Rule: inside a 128×128 box at the centre of each generated frame, any pixel whose
luma was within 3/255 between the two real frames showed the real pixel. Offline tests on single frames looked perfect. In real
play (RDR2, dot crosshair) it made a **blotch** in turns: flat sky, ground and shadow also pass the "unchanged" test, so
stale background got pasted into the moving picture, and CJ found it clearly better off. Lessons: an "unchanged pixel" test
is not a crosshair detector; single-frame offline tests miss motion artefacts, so judge any picture change in real play.
Apple's model already keeps a dot crosshair acceptable. Do not rebuild without CJ asking; if ever, hand-drawn boxes only.

