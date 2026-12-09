#!/usr/bin/env python3
"""Draws the README charts (.github/assets/delay.svg, methods.svg, stability.svg).

Every number below is a measurement, with where it came from. Change a chart by changing a number
here and re-running `python3 scripts/charts.py`; never edit the SVGs by hand.
"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / ".github" / "assets"

# --- Measurements (1080p60, full screen, Instant on, Mac mini M-series) -----------------------------

OFF_MS = 3.4          # Mac delay with frame generation off (AGENTS.md, "Measured delay")
LOOKAHEAD_MS = 5.0    # first ride with CJ: p50 4.6, mean 5.3 (AGENTS.md, "Lookahead")
GAP_MS = 33.3         # a 30 FPS game: one new frame every 33.3 ms
NEURAL_PARTS = [      # where Neural's delay goes (AGENTS.md, "Neural delay" + "contention")
    ("model", 14.0),             # Apple's model during play: engine 11.5-13.4 + wake, 12-15 ms
    ("even-spacing hold", 16.7), # half a 30 FPS gap, so frames come out evenly spaced
    ("queue", 1.8),              # queue ~1 ms after the fix, plus ~0.8 ms of timer overshoot
    ("to screen", 4.5),          # commit -> on screen, 4-4.8 ms with Instant
]
NEURAL_MS = round(sum(v for _, v in NEURAL_PARTS), 1)   # 37.0, matches the measured ~37

# Median Mac delay per minute of a 45-minute Neural session of a 30 FPS game (live.log, 2026-12-08).
STABILITY = [36.1, 36.4, 35.7, 34.9, 37.6, 37.7, 36.3, 35.2, 36.2, 36.9, 36.4, 32.3, 32.3, 35.7, 34.1,
             37.1, 36.4, 35.8, 35.3, 35.4, 36.0, 36.2, 36.7, 35.6, 35.9, 36.0, 36.2, 36.3, 35.9, 36.5,
             36.7, 35.2, 35.1, 34.2, 34.2, 33.3, 33.6, 36.6, 35.4, 36.5, 36.6, 36.2, 36.1, 35.8, 35.8]

# --- One look for every chart ----------------------------------------------------------------------

W = 940
BG, INK, SUB, FAINT, GRID = "#f6f7fa", "#15171c", "#5c6373", "#7a8291", "#e3e7ee"
REAL = "#2b6cb0"                                   # a real frame from the console
TWEEN = ["#7c5cff", "#9d8bff", "#bdb1ff", "#ccd8ea"]   # Tween's own work, darkest first
FONT = "-apple-system,BlinkMacSystemFont,'SF Pro Text',Helvetica,Arial,sans-serif"


def svg(height, label, body, title, subtitle):
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {height}" width="{W}" height="{height}" '
            f'role="img" aria-label="{label}"><rect width="{W}" height="{height}" rx="18" fill="{BG}"/>'
            f'<g font-family="{FONT}">'
            f'<text x="36" y="44" font-size="18" font-weight="600" fill="{INK}">{title}</text>'
            f'<text x="36" y="68" font-size="12.5" fill="{SUB}">{subtitle}</text>'
            f'{body}</g></svg>\n')


def text(x, y, s, size=12, fill=SUB, weight=None, anchor=None):
    w = f' font-weight="{weight}"' if weight else ""
    a = f' text-anchor="{anchor}"' if anchor else ""
    return f'<text x="{x:.1f}" y="{y:.1f}" font-size="{size}" fill="{fill}"{w}{a}>{s}</text>'


def ms(v):
    return f"{v:.1f} ms"


def delay_chart():
    x0, x1, top_ms = 250.0, 880.0, 40.0
    px = (x1 - x0) / top_ms
    rows = [("Off", [(OFF_MS, REAL)]), ("Lookahead", [(LOOKAHEAD_MS, REAL)]),
            ("Neural", [(v, TWEEN[i]) for i, (_, v) in enumerate(NEURAL_PARTS)])]
    body = ""
    for i, (name, parts) in enumerate(rows):
        y = 121 + i * 56
        body += text(36, y + 14, name, 14, INK, 600)
        x = x0
        for v, colour in parts:
            body += f'<rect x="{x:.1f}" y="{y}" width="{v * px:.1f}" height="18" rx="4" fill="{colour}"/>'
            x += v * px
        body += text(924, y + 14, ms(sum(v for v, _ in parts)), 13, INK, 600, "end")
    body += f'<line x1="{x0}" y1="286" x2="{x1}" y2="286" stroke="#d9dee7" stroke-width="1.5"/>'
    for t in range(0, 41, 10):
        x = x0 + t * px
        body += f'<line x1="{x:.0f}" y1="286" x2="{x:.0f}" y2="291" stroke="#c3cad6" stroke-width="1.5"/>'
        body += text(x, 306, f"{t} ms", 11, FAINT, anchor="middle")
    # Legend for Neural's parts.
    body += text(36, 345, "Neural, part by part", 12, INK, 600)
    x = x0
    for i, (name, v) in enumerate(NEURAL_PARTS):
        body += f'<rect x="{x:.0f}" y="335" width="11" height="11" rx="2.5" fill="{TWEEN[i]}"/>'
        label = f'<tspan font-weight="600" fill="{INK}">{v:g} ms</tspan> {name}'
        body += text(x + 17, 345, label, 12)
        x += 17 + 6.4 * len(f"{v:g} ms {name}") + 20
    label = (f"Mac delay by method: Off {ms(OFF_MS)}, Lookahead {ms(LOOKAHEAD_MS)}, Neural {ms(NEURAL_MS)}, "
             + ", ".join(f"{v:g} ms {n}" for n, v in NEURAL_PARTS))
    return svg(372, label, body, "What each method costs",
               "A frame reaches the Mac, and this much later it is on the screen. "
               "1080p60, full screen, Instant on, a 30 FPS game.")


def methods_chart():
    x0, x1, end_ms = 250.0, 900.0, 75.0
    px = (x1 - x0) / end_ms
    X = lambda t: x0 + t * px
    P, R = 0.0, GAP_MS
    half = GAP_MS / 2
    lines = [  # (name, delay, [(time on screen, kind, note)])
        ("Off", OFF_MS, [(P + OFF_MS, "real", ""), (R + OFF_MS, "real", "")]),
        ("Neural", NEURAL_MS, [(P + half, "made-old", ""), (P + NEURAL_MS, "real", ""),
                               (R + half, "made", "made after R arrives"),
                               (R + NEURAL_MS, "real", "R")]),
        ("Lookahead", LOOKAHEAD_MS, [(P + LOOKAHEAD_MS, "real", ""), (P + half + LOOKAHEAD_MS, "guess", "predicted from P"),
                                     (R + LOOKAHEAD_MS, "real", ""), (R + half + LOOKAHEAD_MS, "guess-old", "")]),
    ]
    body = f'<line x1="{x0}" y1="104" x2="{x1}" y2="104" stroke="#d9dee7" stroke-width="1.5"/>'
    for t in range(0, 76, 15):
        body += text(X(t), 122, f"{t} ms" if t == 75 else t, 11, FAINT, anchor="middle")
    for t, name in ((P, "P arrives"), (R, "R arrives")):
        body += f'<line x1="{X(t):.1f}" y1="104" x2="{X(t):.1f}" y2="330" stroke="#c9d3e3" stroke-width="1.5" stroke-dasharray="5 5"/>'
        body += text(X(t), 92, name, 11, FAINT, anchor="middle")
    for i, (name, delay, marks) in enumerate(lines):
        y = 176 + i * 68
        body += text(36, y - 6, name, 14, INK, 600)
        body += text(36, y + 12, f"real frame {ms(delay)} after it arrives", 11.5, "#6b7383")
        body += f'<line x1="{x0}" y1="{y}" x2="{x1}" y2="{y}" stroke="#cfd6e2" stroke-width="1.5"/>'
        for t, kind, note in marks:
            # The frames that belong to the gaps before and after this one are drawn faint.
            faint = kind.endswith("-old")
            kind = kind.removesuffix("-old")
            if faint:
                body += '<g opacity="0.35">'
            if kind == "real":
                body += f'<circle cx="{X(t):.1f}" cy="{y}" r="6.5" fill="{REAL}"/>'
            elif kind == "made":
                body += f'<rect x="{X(t) - 7.5:.1f}" y="{y - 7.5}" width="15" height="15" rx="3" fill="{TWEEN[0]}"/>'
            else:
                body += (f'<rect x="{X(t) - 7.5:.1f}" y="{y - 7.5}" width="15" height="15" rx="3" fill="none" '
                         f'stroke="{TWEEN[0]}" stroke-width="2" stroke-dasharray="3 2.5"/>')
            if faint:
                body += '</g>'
            if note and kind != "real":
                body += text(X(t), y + 30, note, 11, FAINT, anchor="middle")
    ly = 366
    body += f'<circle cx="262" cy="{ly - 4}" r="5" fill="{REAL}"/>' + text(275, ly, "real frame on screen", 11, "#6b7383")
    body += f'<rect x="440" y="{ly - 10}" width="12" height="12" rx="2.5" fill="{TWEEN[0]}"/>'
    body += text(459, ly, "generated by Apple's model", 11, "#6b7383")
    body += (f'<rect x="646" y="{ly - 10}" width="12" height="12" rx="2.5" fill="none" stroke="{TWEEN[0]}" '
             f'stroke-width="2" stroke-dasharray="3 2.5"/>') + text(665, ly, "predicted by Tween", 11, "#6b7383")
    label = (f"Timeline of one {GAP_MS:g} ms gap between real frames P and R. Off shows each real frame {ms(OFF_MS)} after it "
             f"arrives. Neural shows a generated frame half a gap after R arrives and R itself {ms(NEURAL_MS)} after it arrives. "
             f"Lookahead shows each real frame {ms(LOOKAHEAD_MS)} after it arrives and a predicted frame in between.")
    return svg(382, label, body, f"One {GAP_MS:g} ms gap, three methods",
               "A 30 FPS game sends real frames P and R 33 ms apart. Each mark is a frame reaching the screen; faint ones belong to the gaps either side.")


def stability_chart():
    x0, x1, lo, hi, y_lo, y_hi = 70.0, 900.0, 30.0, 45.0, 265.0, 110.0
    Y = lambda v: y_lo - (v - lo) / (hi - lo) * (y_lo - y_hi)
    body = ""
    for v in range(30, 46, 5):
        body += f'<line x1="{x0}" y1="{Y(v):.1f}" x2="{x1}" y2="{Y(v):.1f}" stroke="{GRID}" stroke-width="1"/>'
        body += text(60, Y(v) + 4, f"{v} ms", 11, FAINT, anchor="end")
    step = (x1 - x0) / (len(STABILITY) - 1)
    pts = " ".join(f"{x0 + i * step:.1f},{Y(v):.1f}" for i, v in enumerate(STABILITY))
    body += f'<polyline points="{pts}" fill="none" stroke="{TWEEN[0]}" stroke-width="2.5" stroke-linejoin="round"/>'
    med = sorted(STABILITY)[len(STABILITY) // 2]
    body += (f'<line x1="{x0}" y1="{Y(med):.1f}" x2="{x1}" y2="{Y(med):.1f}" stroke="{TWEEN[0]}" stroke-width="1" '
             f'stroke-dasharray="4 4" opacity="0.55"/>')
    body += text(896, Y(med) - 8, f"median {ms(med)}", 11, TWEEN[0], anchor="end")
    body += text(70, 291, "start of session", 11, FAINT) + text(900, 291, "45 minutes in", 11, FAINT, anchor="end")
    label = (f"Median Mac delay per minute over a {len(STABILITY)}-minute Neural session: between {min(STABILITY)} and "
             f"{max(STABILITY)} ms, median {ms(med)}, with no upward drift")
    return svg(330, label, body, "The delay does not drift",
               f"Median Mac delay for every minute of a {len(STABILITY)}-minute session of a 30 FPS game with Neural, "
               "straight from Tween's own log.")


if __name__ == "__main__":
    for name, draw in (("delay", delay_chart), ("methods", methods_chart), ("stability", stability_chart)):
        (OUT / f"{name}.svg").write_text(draw())
        print(f"wrote .github/assets/{name}.svg")
