# Tween: instructions for AI coding agents

**Read [`CLAUDE.md`](CLAUDE.md) first.** It is the full handoff: who the owner is and how they like to work, what Tween is, the hardware, every measurement so far, what's been decided and why, and the next steps in order. It's written for Claude but applies to any agent.

The short version:

- **Owner:** CJ (Colin Jaxon). Wants short, plain answers; polish matters; check things (screen, files, logs) before telling CJ to do something. No spoilers for games past where CJ says he is.
- **App:** native macOS (Swift 5 mode, SwiftUI with Liquid Glass, Metal, AVFoundation, VideoToolbox), no third-party packages. Capture-card viewer with Neural frame generation for an Xbox Series S.
- **Build and run:** `scripts/build-run.sh` (or `--no-run` to only build). It sets `DEVELOPER_DIR`, builds Release, refreshes `/Applications/Tween.app` with `ditto`, quits the running copy and opens the installed one. Never launch the binary directly: macOS re-asks for camera/microphone when it isn't started through `open`.
- **Restarting:** only restart Tween when CJ says so; he is usually playing through it.
- **Check results** in `Diagnostics/live.log` (and `dupdiff.txt`, `motion.txt`). Test with CJ actually playing: give a short timed script and which settings to flip; settings appear in `live.log`.
- **Never** add extra delay or heavy CPU/RAM use. Never make numbers look better than they are. No code from Veyra or PushFPS (GPL); Tween is FSL-1.1-ALv2.
- **Commit** in small named steps, push to `main` when a step works, keep README and CLAUDE.md up to date.
- **Where things stand (2026-12-08):** Neural at ~35-39 ms full screen (63 → 37 by trimming the pipeline), Lookahead experimental at ~5 ms, two audit passes done and their high/medium findings fixed (`Audit` in CLAUDE.md lists what's left). Audio has shipped; 0.2.0 is installed in `/Applications`.
- **Next candidates:** 60 FPS games via Lookahead (needs real play to judge the prediction), packaging/notarization (`get-task-allow` is set, app is not sandboxed), and a README before/after image cut from a fresh Record Compare clip (every clip before commit `8553045` is wrong - each side showed half a frame).
