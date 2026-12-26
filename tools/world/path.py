"""Step 1c: whole-path planner. Chooses a sequence of zone chunks from a starting state to level 60
that minimises total time (travel + questing), then reports, for each step of the suggested path,
how much slower each other possible next chunk would be. Output: world/path.json
"""
import json, sys, os, math, heapq
sys.path.insert(0, '/home/claude/planner'); os.chdir('/home/claude/planner')
sys.argv = ['planner']
import planner as P
import common as C

W = json.load(open(C.WORLD + '/chunks.json')); M = json.load(open(C.WORLD + '/chunk_metrics.json'))
QS, CH = W['quests'], W['chunks']
TARGET = 60
MIN_Q = int(os.environ.get("MIN_Q", 3))
SWITCH = float(os.environ.get("SWITCH", 600))   # planning penalty (not real time) for changing zone: favours finishing a zone in one go
CITIES = {'Undercity', 'Orgrimmar', 'Thunder Bluff', 'Stormwind City', 'Ironforge', 'Darnassus'}   # city chunks are mostly dungeon turn-ins: not planned yet
FLY_SPEED, FLY_OVER = 17.8, 60.0        # straight-line yards/sec on a flight, + talking/landing
TRANSPORT = [  # (area, x, y) <-> (area, x, y), seconds including the wait
    ((85, 60.7, 58.8), (14, 50.8, 13.6), 300),   # Undercity zeppelin <-> Orgrimmar
    ((33, 31.6, 29.1), (14, 50.6, 12.6), 300),   # Grom'gol zeppelin <-> Orgrimmar
    ((33, 26.0, 73.0), (17, 63.7, 38.6), 300),   # Booty Bay boat <-> Ratchet
]
if C.FACTION == 'A':
    TRANSPORT = [
        ((11, 4.6, 57.1), (15, 71.6, 56.4), 300),    # Menethil boat <-> Theramore
        ((11, 4.8, 63.5), (148, 32.4, 43.8), 300),   # Menethil boat <-> Auberdine
        ((148, 33.2, 40.3), (141, 54.9, 96.7), 240), # Auberdine boat <-> Rut'theran Village
        ((33, 26.0, 73.0), (17, 63.7, 38.6), 300),   # Booty Bay boat <-> Ratchet
    ]


def pace(level):
    return (6.8 if level < 40 else 10.7), 20 + max(0, level - 14) * 0.43


def pt(z, x, y): return P.frame(z, x, y) + (z, x, y)


def leg(a, b, level):
    """Same-continent travel: ride, or (from level 10, flight paths assumed learned on the way) fly."""
    speed = pace(level)[0]
    d = math.hypot(a[1] - b[1], a[2] - b[2])
    t = d * 1.25 / speed
    if level >= 10 and d > 1500:
        t = min(t, FLY_OVER + 2 * 300 / speed + d / FLY_SPEED)
    return t


_TP = [(pt(*a), pt(*b), s) for a, b, s in TRANSPORT]


def travel(a, b, level):
    if a[0] == b[0]: return leg(a, b, level)
    best = 1e9
    for p, q, s in _TP:
        for x, y in ((p, q), (q, p)):
            if x[0] == a[0] and y[0] == b[0]:
                best = min(best, leg(a, x, level) + s + leg(y, b, level))
    return best


CLASSIC = dict(zip(range(24, 42), [31700, 34000, 36400, 38900, 41400, 44300, 47400, 50800, 54500, 58600, 62800,
                                    67100, 71600, 76100, 80800, 85700, 90700, 95800]))
CLASSIC.update(zip(range(48, 60), [135100, 141200, 147500, 153900, 160400, 167100, 173900, 180800, 187900, 195000,
                                   202300, 209800]))
XPN = dict(CLASSIC); XPN.update(P.XP_TO_NEXT)
P.XP_TO_NEXT.update({k: v for k, v in XPN.items() if k not in P.XP_TO_NEXT})


def add_xp(L, X, g):
    X += g
    while L < TARGET and X >= XPN.get(L, 10 ** 9):
        X -= XPN[L]; L += 1
    return L, X


def chunk_offer(cid, L, done, zones_seen):
    """What doing chunk `cid` now gives: (seconds of questing, XP, quests done) - only quests whose
    prerequisites are met, that aren't grey for you, and that you can pick up (bridge quests need
    their pickup zone visited earlier)."""
    c, m = CH[cid], M.get(cid)
    if not m or 'error' in m: return None
    secs, qx, kx, qs = 0.0, 0, 0.0, []
    tot_t = max(m['t'], 1.0)
    qsum = sum(v.get('qxp_at', 0) for v in m['quests'].values())
    lo = c['lo']
    cap = P.mob_xp(lo, lo) / pace(lo)[1]                 # can't out-earn nonstop killing
    kill_rate = min(cap, max(0.0, (m['xp'] - qsum) / tot_t))   # XP/sec from kills at the chunk's level
    ok_set = set()
    for q, v in sorted(m['quests'].items(), key=lambda kv: QS[kv[0]]['level']):
        meta = QS[q]; qi = int(q)
        if qi in done: continue
        if meta.get('dungeon_part'): continue                   # needs a dungeon: not planned yet
        if v['t'] > 45 * 60: continue                            # data problem (unreachable spawns etc.)
        if meta['level'] < L - 5: continue                     # grey: barely any XP
        if meta['req'] > L + 1: continue                         # can't pick it up yet
        if meta['start'] not in (None, c['zone']) and meta['start'] not in zones_seen: continue
        if meta['pre'] and not any(p in done or p in ok_set for p in meta['pre']): continue
        if meta['preg'] and not all(p in done or p in ok_set for p in meta['preg']): continue
        ok_set.add(qi); qs.append(qi); secs += v['t']
        qx += P.quest_xp(qi, L)
    if len(qs) < MIN_Q or secs <= 0: return None
    scale = P.mob_xp(L, L) / max(P.mob_xp(lo, lo), 1)
    kx = kill_rate * secs * scale
    return secs, int(qx + kx), qs


def grind_offer(L):
    """Fallback: kill same-level mobs (about 35% slower than mobs on the way to quests)."""
    tk = pace(L)[1] * 1.35
    return P.mob_xp(L, L) / tk     # XP per second


def entry(cid): return pt(*M[cid]['entry'])


def exit_(cid): return pt(*M[cid]['exit'])


class State:
    __slots__ = ('t', 'L', 'X', 'pos', 'done', 'zones', 'path', 'pen')

    def __init__(self, t, L, X, pos, done, zones, path, pen=0.0):
        self.t, self.L, self.X, self.pos, self.done, self.zones, self.path, self.pen = t, L, X, pos, done, zones, path, pen


def options(s, limit=14):
    """Candidate next chunks from state s, best XP/hour first."""
    out = []
    for cid in M:
        if 'error' in M[cid]: continue
        c = CH[cid]
        if c['zoneName'] in CITIES: continue
        if c['hi'] < s.L - 5 or c['lo'] > s.L + 3: continue
        off = chunk_offer(cid, s.L, s.done, s.zones)
        if not off: continue
        secs, xp, qs = off
        tr = travel(s.pos, entry(cid), s.L)
        pen = 0.0 if s.pos[3] == c['zone'] else SWITCH
        out.append(((xp / (secs + tr + pen)), cid, tr, secs, xp, qs, pen))
    out.sort(reverse=True)
    return out[:limit]


def step(s, opt):
    rate, cid, tr, secs, xp, qs, pen = opt
    L, X = add_xp(s.L, s.X, xp)
    return State(s.t + tr + secs, L, X, exit_(cid), s.done | set(qs), s.zones | {CH[cid]['zone']},
                 s.path + [dict(chunk=cid, zone=CH[cid]['zoneName'], travel=tr, secs=secs, xp=xp, quests=len(qs),
                                L0=s.L, L1=L, t0=s.t)], s.pen + pen)


def grind(s):
    """Grind to the next level where you are."""
    r = grind_offer(s.L)
    need = XPN.get(s.L, 0) - s.X
    secs = need / r
    return State(s.t + secs, s.L + 1, 0, s.pos, s.done, s.zones,
                 s.path + [dict(chunk='grind', zone='Grind', travel=0, secs=secs, xp=need, quests=0, L0=s.L, L1=s.L + 1, t0=s.t)], s.pen)


def finished(s): return s.L >= TARGET


def complete(s, beam=6, branch=5):
    """Best finish from state s (small beam search, rate-greedy branching)."""
    frontier = [s]
    while True:
        if all(finished(x) for x in frontier):
            return min(frontier, key=lambda x: x.t + x.pen)
        nxt = []
        for x in frontier:
            if finished(x): nxt.append(x); continue
            opts = options(x, branch)
            g = grind_offer(x.L)
            good = [o for o in opts if o[0] > g]
            if not good:
                nxt.append(grind(x))
            for o in good: nxt.append(step(x, o))
        # rank by projected time to 60 at a level-appropriate rate
        def proj(x):
            if finished(x): return x.t + x.pen
            rem = XPN.get(x.L, 0) - x.X + sum(XPN.get(l, 0) for l in range(x.L + 1, TARGET))
            return x.t + x.pen + rem / (grind_offer(x.L) * 2.2)
        nxt.sort(key=proj)
        frontier = nxt[:beam]


def explain(best, start):
    """For each step of the best path: what the other next-chunk choices would cost."""
    s = start
    rows = []
    for k, seg in enumerate(best.path):
        alts = []
        if seg['chunk'] != 'grind' and k < 25:
            for o in options(s, 8):
                if o[1] == seg['chunk']: continue
                alt = complete(step(s, o), beam=3, branch=3)
                alts.append(dict(chunk=o[1], zone=CH[o[1]]['zoneName'], delta_min=round((alt.t - best.t) / 60)))
            alts.sort(key=lambda a: a['delta_min'])
        rows.append(dict(seg, alts=alts[:6]))
        # advance
        if seg['chunk'] == 'grind': s = grind(s)
        else:
            o = next((o for o in options(s, 400) if o[1] == seg['chunk']), None)
            s = step(s, o)
    return rows


if __name__ == '__main__':
    start = State(0.0, 1, 0, pt(85, 30.2, 71.7), frozenset(), frozenset({85}), [])   # Deathknell
    best = complete(start, beam=int(os.environ.get('BEAM', 8)), branch=6)
    print(f"to 60: {best.t / 3600:.1f} h  ({len(best.path)} steps)")
    for seg in best.path:
        print(f"  L{seg['L0']:2d}->{seg['L1']:2d}  {seg['zone']:22s} {seg['chunk']:14s} {seg['quests']:3d}q "
              f"{(seg['travel'] + seg['secs']) / 60:6.1f} min  {seg['xp']:7d} xp")
    rows = explain(best, start) if os.environ.get('EXPLAIN') else best.path
    json.dump(dict(total_h=best.t / 3600, path=rows), open('world/path.json', 'w'))
