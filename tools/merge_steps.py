"""Merge consecutive route steps that happen in the same area into one guide step.

Each action keeps its own map/x/y so the in-game arrow can point at the next unfinished thing.
Usage: python3 merge_steps.py in_steps.json out_steps.json [radius_yards]
"""
import json, math, sys
sys.path.insert(0, '/home/claude/planner')
from planner import frame, A2U, MAPS

src, dst = sys.argv[1], sys.argv[2]
R = float(sys.argv[3]) if len(sys.argv) > 3 else 250.0
U2A = {}
for area, ui in A2U.items():
    U2A.setdefault(ui, area)


def world(step):
    return frame(U2A[step["map"]], step["x"], step["y"])


steps = json.load(open(src))
merged = []
for s in steps:
    for a in s["actions"]:
        a.setdefault("map", s["map"]) if a["k"] != "hearth" else None
        a.setdefault("x", s["x"]); a.setdefault("y", s["y"])
    w = world(s)
    g = merged[-1] if merged else None
    if g and g["_w"][0] == w[0] and math.hypot(g["_w"][1] - w[1], g["_w"][2] - w[2]) <= R:
        g["actions"] += s["actions"]
        g["t"], g["level"] = s["t"], s["level"]
        g["spots"] += 1
    else:
        s = dict(s); s["_w"] = w; s["spots"] = 1
        merged.append(s)
for g in merged:
    g.pop("_w", None)
json.dump(merged, open(dst, "w"))
print(f"{len(steps)} steps -> {len(merged)} grouped steps (radius {R:.0f} yd)")
