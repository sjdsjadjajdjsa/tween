#!/usr/bin/env python3
"""Turns Diagnostics/live.log into one table per play session, and flags any that got worse.

    python3 scripts/session-report.py            # every session still in the log
    python3 scripts/session-report.py --last 5   # the last five

Only seconds of real play count: a game running at 20+ FPS, the window visible. Each session is split by
what was on (method, fullscreen, recording), because those change the delay on purpose. A row is flagged
when its delay or frame spacing is clearly worse than the best session with the same settings: that is
"it feels laggier" as a number. Reads the log only; never touches Tween.
"""
import re
import sys
from pathlib import Path

LOG = Path(__file__).resolve().parent.parent / "Diagnostics" / "live.log"
if not LOG.exists():
    LOG = Path.home() / "Library" / "Logs" / "Tween" / "live.log"

DELAY_SLACK_MS = 2.0     # worse than the best by more than this is flagged
CADENCE_SLACK_MS = 3.0   # same, for the p95 frame spacing


def median(values):
    values = sorted(v for v in values if v == v)   # drop NaN
    return values[len(values) // 2] if values else float("nan")


def parse():
    sessions, current = [], None
    for raw in LOG.read_text(errors="replace").splitlines():
        line = raw.replace(" ", " ")
        if "startup: first frame" in line:
            current = {"start": line.split(" startup")[0].strip(), "rows": []}
            sessions.append(current)
            continue
        if " signal=" not in line:
            continue
        if current is None:
            current = {"start": "(before the log's first launch)", "rows": []}
            sessions.append(current)
        fields = dict(re.findall(r"(\w+)=(\S+)", line))
        current["rows"].append(fields)
    return sessions


def number(fields, key, part=0):
    try:
        return float(fields[key].split("/")[part])
    except (KeyError, ValueError, IndexError):
        return float("nan")


def summarise(sessions):
    groups = []
    for index, session in enumerate(sessions):
        playing = [f for f in session["rows"] if number(f, "game") >= 20 and number(f, "shown") >= 20
                   and f.get("win", "on") != "off"]
        by_setup = {}
        for f in playing:
            method = f.get("framegen", "?")
            # Frame generation switched on but not generating (model still loading, a measurement) is its
            # own setup: its delay is the Off delay and would make every real Neural second look slow.
            if method.startswith("neural") and number(f, "gen") < 25:
                method += " (not generating)" if number(f, "gen") < 5 else " (partly generating)"
            setup = (method, "mini" if f.get("mini") == "yes" else
                     "fullscreen" if f.get("fullscreen") == "yes" else "window",
                     "recording" if f.get("rec") == "on" else "-", "instant" if f.get("instant") == "on" else "vsync",
                     "drop fill off" if f.get("drops") == "off" else "-",
                     "realtime off" if f.get("rt") == "off" else "-",
                     "adaptive off" if f.get("ap") == "off" else "-")
            by_setup.setdefault(setup, []).append(f)
        for setup, rows in by_setup.items():
            if len(rows) < 5:      # under ten seconds says nothing
                continue
            groups.append({
                "session": index, "start": session["start"], "setup": setup, "seconds": len(rows) * 2,
                "delay": median(number(f, "delay") for f in rows),
                "present": median(number(f, "pres") for f in rows),
                "model": median(number(f, "model") for f in rows),
                "shown": median(number(f, "shown") for f in rows),
                "cad95": median(number(f, "cad", 1) for f in rows),
                "guard": sum(number(f, "guard") for f in rows if number(f, "guard") == number(f, "guard")) * 2,
            })
    return groups


def main():
    if not LOG.exists():
        sys.exit(f"No live.log at {LOG}")
    groups = summarise(parse())
    # The baseline is the best stretch with at least a minute of play: short stretches are too noisy.
    best = {}
    for g in groups:
        if g["seconds"] < 60:
            continue
        b = best.setdefault(g["setup"], {"delay": g["delay"], "cad95": g["cad95"]})
        b["delay"] = min(b["delay"], g["delay"])
        b["cad95"] = min(b["cad95"], g["cad95"])
    if "--last" in sys.argv:
        keep = int(sys.argv[sys.argv.index("--last") + 1])
        wanted = sorted({g["session"] for g in groups})[-keep:]
        groups = [g for g in groups if g["session"] in wanted]

    print(f"{'launched':>12}  {'setup':<44} {'play':>6} {'delay':>7} {'present':>8} {'model':>6} {'shown':>6} {'spacing p95':>12}")
    flagged = 0
    for g in groups:
        b = best.get(g["setup"], {"delay": g["delay"], "cad95": g["cad95"]})
        notes = []
        if g["delay"] > b["delay"] + DELAY_SLACK_MS:
            notes.append(f"delay +{g['delay'] - b['delay']:.1f} ms vs best")
        if g["cad95"] > b["cad95"] + CADENCE_SLACK_MS:
            notes.append(f"spacing +{g['cad95'] - b['cad95']:.1f} ms vs best")
        flagged += bool(notes)
        setup = " · ".join(s for s in g["setup"] if s != "-")
        print(f"{g['start']:>12}  {setup:<44} {g['seconds']:>5}s {g['delay']:>6.1f} {g['present']:>8.1f} "
              f"{g['model']:>6.1f} {g['shown']:>6.0f} {g['cad95']:>12.1f}  {'  <- ' + ', '.join(notes) if notes else ''}")
    print(f"\n{len(groups)} stretches of play, {flagged} flagged. Times in ms. 'present' = commit → on screen;"
          " a jump there with nothing else changed means something is drawing over the picture.")


if __name__ == "__main__":
    main()
