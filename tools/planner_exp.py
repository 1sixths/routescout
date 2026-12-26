"""RouteScout planner prototype (v0).

Builds a leveling route from QuestieDB data with time estimates.
Model:
  * Each quest = pickup stop, objective stops, turn-in stop.
  * Objective location = densest cluster of the relevant spawns; work time from kill/loot counts,
    drop rates (QuestieDB's Wowhead drop table) and a per-kill time.
  * Route built by cheapest-insertion; then quests whose XP per marginal minute is below the
    route's average are pruned and the route rebuilt, until stable.
All tunable constants are at the top; tonight's RouteScout log calibrates them.
"""
import math, re, sys, json
sys.path.insert(0, '/home/claude/planner')
from common import Q, N, O, IT, XP, pos, aslist, avail, starters, finishers, spawns

# ---------------- tunables (to be calibrated from logs) ----------------
RUN_SPEED = 7.0          # yards/sec on foot
PATH_FACTOR = 1.25       # real paths vs straight line
T_KILL = 26.0            # sec per kill incl. downtime and finding the next mob (same-level mob)
T_OBJECT = 14.0          # sec per object interaction incl. walking between them
T_NPC = 8.0              # sec per pickup/turn-in stop (talking, reading, choosing reward)
DEFAULT_DROP = 0.4       # drop chance when unknown
CLUSTER_R = 120.0        # yards: radius for spawn-density clustering

# Level -> XP needed for next level (classic curve)
XP_TO_NEXT = {1: 400, 2: 900, 3: 1400, 4: 2100, 5: 2800, 6: 3600, 7: 4500, 8: 5400, 9: 6500,
              10: 7600, 11: 8800, 12: 10100, 13: 11400, 14: 12900, 15: 14400, 16: 16000,
              17: 17700, 18: 19400, 19: 21300, 20: 23200, 21: 25200, 22: 27300, 23: 29400,
              42: 101800, 43: 106800, 44: 111800, 45: 117000, 46: 122300, 47: 127700}
REST = {'pool': 0}
LAST = {'score': 0.0}
EARLY_XP = 0.5
INCIDENTAL_PER_MIN = 1.0   # kill-quest mobs killed in passing per minute of collecting nearby (calibrate from logs)   # tie-breaker: weight on the average time XP arrives (rewards doing things sooner)
PRUNE = 0.8   # drop quests earning less than this fraction of the route's XP/hour   # rested XP at route start; doubles kill XP until used up

# ---------------- geography (from the in-game map dump) ----------------
MAPS = {int(k): v for k, v in json.load(open('/home/claude/planner/data/maps.json')).items()}
A2U = {int(k): v for k, v in json.load(open('/home/claude/planner/data/area2ui.json')).items()}
UC_AREA = 1497
UC_ENTRY_SEC = 40.0          # elevators / corridors into Undercity


class _Zones(dict):
    def __getitem__(self, area):
        m = MAPS.get(A2U.get(area, -1))
        return (m["name"] if m else str(area), 0, 0)


ZONES = _Zones()


def has_geo(area):
    m = MAPS.get(A2U.get(area, -1))
    return bool(m and "x0" in m)


def frame(zone, x, y):
    """(continent, worldA, worldB) in yards for an area-ID map position given in percent."""
    m = MAPS[A2U[zone]]
    u, v = x / 100.0, y / 100.0
    wa = float(m["x0"]) + v * (float(m["x1"]) - float(m["x0"]))
    wb = float(m["y0"]) + u * (float(m["y1"]) - float(m["y0"]))
    return (int(m["cont"]), wa, wb)


def _d(a, b):
    return math.hypot(a[1] - b[1], a[2] - b[2]) * PATH_FACTOR / RUN_SPEED


_TC = {}
def travel(a, b):
    """Seconds between two located points (frame tuple + (zone, x, y))."""
    key = (a[:4], b[:4])
    v = _TC.get(key)
    if v is None:
        if a[0] != b[0]:
            v = 3600.0     # other continent: effectively excluded for now
        else:
            v = _d(a, b) + (UC_ENTRY_SEC if (a[3] == UC_AREA) != (b[3] == UC_AREA) else 0)
        _TC[key] = v
    return v


# ---------------- data helpers ----------------
DROP = {}
_txt = open('/home/claude/qdb/QuestieDB/support/Forever/DropTables/classicItemDrops.lua').read()
_cur = None
for line in _txt.splitlines():
    m = re.match(r'\s*\[(\d+)\] = \{', line)
    if m: _cur = int(m[1]); DROP[_cur] = {}; continue
    m = re.match(r'\s*\[(\d+)\] = ([\d.]+),', line)
    if m and _cur is not None: DROP[_cur][int(m[1])] = float(m[2]) / 100


def pts(kind, eid, zones):
    out = []
    for z in zones:
        if not has_geo(z): continue
        for p in spawns(kind, eid, z):
            out.append(frame(z, p[0], p[1]) + (z, p[0], p[1]))
    return out


_LAST_ALTS = []


def _densest(points):
    best, bestn, members = None, 0, []
    for p in points:
        near = [q for q in points if q[0] == p[0] and q[3] == p[3] and math.hypot(q[1] - p[1], q[2] - p[2]) <= CLUSTER_R]
        if len(near) > bestn:
            bestn, members = len(near), near
            best = (p[0], sum(q[1] for q in near) / len(near), sum(q[2] for q in near) / len(near),
                    p[3], sum(q[4] for q in near) / len(near), sum(q[5] for q in near) / len(near))
    return best, bestn, members


def densest(points, max_alts=3):
    """Densest spawn cluster, plus other good clusters remembered as alternatives.

    The route later picks whichever alternative is closest to where you already are.
    Sparser alternatives get a work-time penalty (more running between mobs)."""
    global _LAST_ALTS
    remaining, alts, top = list(points), [], 0
    while remaining and len(alts) < max_alts:
        c, n, members = _densest(remaining)
        if not c: break
        top = top or n
        if n < max(3, 0.35 * top) and alts: break
        alts.append((c, 1.0 + 0.4 * (1 - n / top)))
        ids = set(map(id, members))
        remaining = [q for q in remaining if id(q) not in ids]
    _LAST_ALTS = alts
    return (alts[0][0], top) if alts else (None, 0)


def npc_level(nid):
    n = N.get(str(nid), {})
    lo, hi = n.get('minLevel') or 1, n.get('maxLevel') or n.get('minLevel') or 1
    return (lo + hi) / 2


def count_for(text_lines, name, default=1):
    """Number in front of the target's name, allowing filler like '6 samples of'."""
    if name:
        first = re.escape(name.split()[0].rstrip("'s"))
        for t in text_lines or []:
            m = re.search(r'(\d+)\s+(?:[\w\'-]+\s+){0,3}?' + first, t, re.I)
            if m: return int(m[1])
    nums = [int(x) for t in (text_lines or []) for x in re.findall(r'\b(\d+)\b', t)]
    return nums[0] if len(nums) == 1 else default


def place_name(z, x, y):
    return f"{ZONES[z][0]} {x:.0f},{y:.0f}"


# ---------------- quest model ----------------
class Stop:
    def __init__(self, q, kind, loc, work, label, mob_level=None, kills=0, target=None):
        self.q, self.kind, self.loc, self.work, self.label = q, kind, loc, work, label
        self.target = target
        self.npc, self.rate, self.items = None, None, None   # set for kill / loot-from-mob objectives
        self.alts = _LAST_ALTS if (kind in ('kill', 'object') and _LAST_ALTS and loc is _LAST_ALTS[0][0] and len(_LAST_ALTS) > 1) else None
        self.mob_level, self.kills = mob_level, kills


def build_quest(qid, zones, in_log):
    d = Q[str(qid)]
    npcs, objs, items = starters(d)
    fn, fo = finishers(d)
    stops, why = [], None
    if not in_log:
        p = None
        for x in npcs: p = p or (pts('npc', x, zones) or [None])[0]
        for x in objs: p = p or (pts('obj', x, zones) or [None])[0]
        if p is None: return None, "starts outside the planned zones" if (npcs or objs) else "starts from an item drop"
        stops.append(Stop(qid, 'pickup', p, T_NPC, f"Pick up '{d['name']}'"))
    text = d.get('objectivesText') or []
    objv = d.get('objectives') or []
    for kind_idx in (1, 2, 3):
        for o in aslist(pos(objv, kind_idx)):
            if not o: continue
            eid = o[0]
            if kind_idx == 1:   # kill creature
                n = N.get(str(eid), {})
                c, cnt = densest(pts('npc', eid, zones))
                if not c: return None, f"no spawns for {n.get('name')}"
                k = count_for(text, n.get('name'))
                lvl = npc_level(eid)
                if 'H' in str(n.get('friendlyToFaction') or ''):
                    stops.append(Stop(qid, 'talk', c, T_NPC * 2, f"Talk to {n.get('name')}", target=n.get('name')))
                else:
                    stops.append(Stop(qid, 'kill', c, k * T_KILL, f"Kill {k} {n.get('name')}", lvl, k, target=n.get('name')))
                    stops[-1].npc = int(eid)
            elif kind_idx == 2:  # use object
                ob = O.get(str(eid), {})
                c, cnt = densest(pts('obj', eid, zones))
                if not c: return None, f"no spawns for {ob.get('name')}"
                k = count_for(text, ob.get('name'))
                stops.append(Stop(qid, 'object', c, k * T_OBJECT, f"Use {k}x {ob.get('name')}", target=ob.get('name')))
            else:                # collect item
                it = IT.get(str(eid), {})
                k = count_for(text, it.get('name'))
                if len(aslist(it.get('npcDrops'))) > 25 or re.search(r'\b(Cloth|Linen|Wool|Silk)\b', it.get('name', '')):
                    stops.append(Stop(qid, 'note', stops[-1].loc if stops else None, 0,
                                      f"{k} {it.get('name')} (drops from many mobs; collect along the way or buy)"))
                    continue
                best = None
                for src in aslist(it.get('npcDrops')):
                    c, cnt = densest(pts('npc', src, zones))
                    if not c: continue
                    known = DROP.get(int(eid), {}).get(int(src))
                    if known:
                        rate, how = known, f"{known:.0%} drop"
                    else:
                        # No measured rate. A quest item from a single named mob with only a few
                        # spawns (WANTED targets, bosses, "bring me his head") is a guaranteed drop.
                        nsp = sum(len(spawns('npc', src, z)) for z in zones)
                        spawning = [n for n in aslist(it.get('npcDrops'))
                                    if any(spawns('npc', n, z) for z in zones)]
                        unique = len(spawning) == 1 and nsp <= 3
                        rate = 1.0 if unique else DEFAULT_DROP
                        how = "guaranteed" if unique else f"drop rate unknown, ~{rate:.0%} assumed"
                    kills = math.ceil(k / max(rate, 0.05))
                    cost = kills * T_KILL
                    if best is None or cost < best[0]:
                        label = (f"Kill {N[str(src)]['name']} for {it.get('name')} ({how})" if rate >= 1.0 and k == 1
                                 else f"Loot {k} {it.get('name')} from {N[str(src)]['name']} (~{kills} kills, {how})")
                        st = Stop(qid, 'kill', c, cost, label, npc_level(src), kills, target=it.get('name'))
                        st.npc, st.rate, st.items = int(src), rate, k
                        best = (cost, st)
                for src in aslist(it.get('objectDrops')):
                    c, cnt = densest(pts('obj', src, zones))
                    if not c: continue
                    cost = k * T_OBJECT
                    if best is None or cost < best[0]:
                        best = (cost, Stop(qid, 'object', c, cost, f"Collect {k} {it.get('name')} ({O[str(src)]['name']})", target=it.get('name')))
                if not best: return None, f"no source for {it.get('name')}"
                stops.append(best[1])
    for o in aslist(pos(objv, 5)):   # kill-credit groups, e.g. "kill the Pyrewood Council"
        if not o: continue
        group = aslist(o[0]) if isinstance(o[0], (list, dict)) else [o[0]]
        allp = [p for nid in group for p in pts('npc', nid, zones)]
        c, cnt = densest(allp)
        if not c: return None, "no spawns for kill-credit targets"
        lvl = max(npc_level(n) for n in group)
        k = max(1, min(len(group), 4))
        stops.append(Stop(qid, 'kill', c, max(90.0, k * T_KILL * 1.5), f"Kill objective: {text[0][:60] if text else 'targets'}", lvl, k))
    stops = [s for s in stops if s.kind != 'note' or s.loc is not None]
    if len([s for s in stops if s.kind not in ('pickup', 'note')]) == 0 and not d.get('triggerEnd') \
            and not d.get('sourceItemId') and re.search(r"\b(retrieve|kill|collect|slay|destroy|gather|obtain|find|recover|search)\b", " ".join(text).lower()):
        here = stops[-1].loc if stops else None
        if here is None:
            for x in fn: here = here or (pts('npc', x, zones) or [None])[0]
        if here is not None:
            stops.append(Stop(qid, 'unknown', here, 240, "Objective not mapped in the database - follow quest text (~4 min guess)"))
    if len(stops) == (0 if in_log else 1) and d.get('triggerEnd'):
        te = d['triggerEnd']
        locs = pos(te, 2) or {}
        if isinstance(locs, list): locs = {str(i + 1): v for i, v in enumerate(locs)}
        for z in zones:
            for p in aslist(locs.get(str(z))):
                stops.append(Stop(qid, 'explore', frame(z, p[0], p[1]) + (z, p[0], p[1]), 5, f"Explore: {pos(te, 1)}"))
                break
            if len(stops) > (0 if in_log else 1): break
    joined = " ".join(text).lower()
    has_work = len(stops) > (0 if in_log else 1)
    if any(w in joined for w in ("escort", "protect", "must reach", "accompany", "guide ")):
        here = stops[-1].loc if stops else None
        if here is None:
            for x in npcs: here = here or (pts('npc', x, zones) or [None])[0]
        if here is not None:
            stops = [s for s in stops if s.kind != 'explore']
            stops.append(Stop(qid, 'event', here, 240, "Escort / event (~4 min)"))
    elif not has_work and re.search(r"\b(defend|survive|ambush|wait|observe|ritual|summon)\b", joined):
        here = stops[-1].loc if stops else None
        if here is not None:
            stops.append(Stop(qid, 'event', here, 150, "Event (~2.5 min)"))
    end = None
    for x in fn: end = end or (pts('npc', x, zones) or [None])[0]
    for x in fo: end = end or (pts('obj', x, zones) or [None])[0]
    if end is None: return None, "turn-in outside the planned zones"
    stops.append(Stop(qid, 'turnin', end, T_NPC, f"Turn in '{d['name']}'"))
    return stops, None


def quest_xp(qid, level):
    base = XP.get(int(qid), (0, 0))
    qlvl = Q[str(qid)].get('questLevel') or base[0] or level
    diff = level - qlvl
    mult = 1.0 if diff <= 5 else {6: 0.8, 7: 0.6, 8: 0.4, 9: 0.2}.get(diff, 0.1)
    return int(base[1] * mult)


def mob_xp(mob_level, level):
    if mob_level is None: return 0
    diff = mob_level - level
    gray = 5 if level < 20 else 6
    if diff <= -gray: return 0
    return max(0, int((45 + 5 * mob_level) * (1 + 0.05 * diff)))


# ---------------- route evaluation ----------------
need_pickup, need_objs = set(), {}


def register(pool):
    need_pickup.clear(); need_objs.clear()
    for q, stops in pool.items():
        if any(s.kind == 'pickup' for s in stops): need_pickup.add(q)
        need_objs[q] = sum(1 for s in stops if s.kind not in ('pickup', 'turnin', 'note'))


def simulate(route, start, level, xp, prereq, detail=False):
    """Walk the route; return (seconds, xp_gained, feasible, timeline)."""
    t, cur, L, X, gained = 0.0, start, level, xp, 0
    done, timeline, ok = set(), [], True
    picked, progress = set(), {}
    rested = REST['pool']
    xp_time = 0.0
    pick_idx = {}          # quest -> route index where it was picked up (log quests: -1)
    bank = {}              # mob id -> [(route index, kills made there)]
    hist = []              # (route index, location, minutes) of collecting / named-kill work
    for idx, s in enumerate(route):
        if s.kind == 'pickup':
            pick_idx.setdefault(s.q, idx)
        if s.kind == 'pickup':
            picked.add(s.q)
        elif s.kind == 'turnin':
            if s.q in need_pickup and s.q not in picked: ok = False
            if progress.get(s.q, 0) < need_objs.get(s.q, 0): ok = False
        else:
            if s.q in need_pickup and s.q not in picked: ok = False
            progress[s.q] = progress.get(s.q, 0) + 1
        loc, factor = s.loc, 1.0
        if s.alts:
            loc, factor = min(s.alts, key=lambda a: travel(cur, a[0]) + s.work * a[1])
        tr = travel(cur, loc)
        kill_count = s.kills
        work = s.work * factor
        if s.npc and (s.kills or 0) > 1:
            # Kills on this mob made earlier, while this quest was active, count here too
            # (e.g. looting items from Raiders also counts toward "kill 8 Raiders").
            since = -1 if s.q not in need_pickup else pick_idx.get(s.q, 10 ** 9)
            credit = sum(c for (h, c) in bank.get(s.npc, ()) if h > since)
            if s.rate:
                left = max(0.0, s.items - credit * s.rate)
                need = math.ceil(left / s.rate) if left > 0 else 0
            else:
                need = max(0, s.kills - credit)
            # Mobs killed in passing while collecting or hunting named mobs in this area.
            inc = 0.0
            if need:
                mins = sum(m for (h, l, m) in hist[-8:] if h > since and l[0] == loc[0]
                           and math.hypot(l[1] - loc[1], l[2] - loc[2]) <= AREA_R)
                inc = min(need * 0.5, mins * INCIDENTAL_PER_MIN)
            per_kill = s.work / max(s.kills, 1)
            work = (need - inc) * per_kill * factor
            kill_count = need
            bank.setdefault(s.npc, []).append((idx, need))
        elif s.kind in ('object', 'explore', 'talk') or (s.kind == 'kill' and (s.kills or 0) <= 1):
            hist.append((idx, loc, work / 60.0))
            if s.npc:
                bank.setdefault(s.npc, []).append((idx, s.kills or 0))
        if s.mob_level:
            work *= 1 + 0.15 * max(0.0, s.mob_level - L)   # tougher mobs take longer
        t += tr + work
        cur = loc
        if s.kind == 'pickup':
            d = Q[str(s.q)]
            if (d.get('requiredLevel') or 1) > L: ok = False
            anyof, allof = prereq.get(s.q, ([], []))
            if anyof and not any(p in done for p in anyof): ok = False
            if any(p not in done for p in allof): ok = False
        g = 0
        if kill_count:
            kx = kill_count * mob_xp(s.mob_level, L)
            bonus = min(kx, rested)
            rested -= bonus
            g += kx + bonus
        if s.kind == 'turnin':
            g += quest_xp(s.q, L)
            done.add(s.q)
        X += g; gained += g
        xp_time += g * t
        while X >= XP_TO_NEXT.get(L, 10 ** 9):
            X -= XP_TO_NEXT[L]; L += 1
        if detail: timeline.append((t, tr, L, X, s, loc))
    LAST['score'] = t + EARLY_XP * (xp_time / max(gained, 1))
    LAST['rested'] = rested; LAST['level'] = L; LAST['X'] = X; LAST['cur'] = cur
    return t, gained, ok, timeline


def insert_quest(route, stops, start, level, xp, prereq):
    """Cheapest insertion keeping the quest's stops in order. Returns new route or None."""
    best = None
    r = list(route)
    lo = 0
    # Insert stops one by one at the cheapest position after the previous one.
    for s in stops:
        cand = None
        for i in range(lo, len(r) + 1):
            trial = r[:i] + [s] + r[i:]
            t, g, ok, _ = simulate(trial, start, level, xp, prereq)
            score = LAST['score'] + (1e6 if not ok else 0)
            if cand is None or score < cand[0]:
                cand = (score, i, trial)
        r, lo = cand[2], cand[1] + 1
    t, g, ok, _ = simulate(r, start, level, xp, prereq)
    return r if ok else r  # feasibility enforced in pruning


def improve(route, start, level, xp, prereq, passes=4):
    """Relocate blocks of stops (1-3 long) to cheaper feasible positions."""
    simulate(route, start, level, xp, prereq)
    best_t = LAST['score']
    for _ in range(passes):
        improved = False
        i = 0
        while i < len(route):
            for blen in (3, 2, 1):
                if i + blen > len(route): continue
                block = route[i:i + blen]
                rest = route[:i] + route[i + blen:]
                cand = None
                for j in range(len(rest) + 1):
                    if j == i: continue
                    trial = rest[:j] + block + rest[j:]
                    t, g, ok, _ = simulate(trial, start, level, xp, prereq)
                    sc = LAST['score']
                    if ok and sc < best_t - 1 and (cand is None or sc < cand[0]):
                        cand = (sc, trial)
                if cand:
                    best_t, route = cand
                    improved = True
                    break
            i += 1
        if not improved: break
    return route


AREA_R = 250.0       # yards: "same area" for grouping objectives
AREA_SLACK = 75.0    # seconds of total time we'll accept to finish an area in one visit


def finish_areas(route, start, level, xp, prereq):
    """While you're somewhere, do every objective that can be done there.

    Walk the route once. At each stop, look later for kill/object objectives whose spawn area
    (including alternative areas) is within AREA_R of where you are, and move them up to right
    after this stop if the route stays valid and total time grows by <= AREA_SLACK."""
    tried = set()
    i = 0
    while i < len(route):
        base = simulate(route, start, level, xp, prereq, detail=True)
        here = base[3][i][5]
        moved = False
        for j in range(i + 2, len(route)):
            s = route[j]
            if s.kind not in ('kill', 'object', 'turnin', 'pickup'): continue
            key = (id(route[i]), id(s))
            if key in tried: continue
            tried.add(key)
            # Objectives: anywhere in the area. Turn-ins/pickups: same NPC, i.e. right here.
            radius = AREA_R if s.kind in ('kill', 'object') else 40.0
            locs = [a[0] for a in s.alts] if s.alts else [s.loc]
            if not any(l[0] == here[0] and math.hypot(l[1] - here[1], l[2] - here[2]) <= radius for l in locs):
                continue
            trial = route[:i + 1] + [s] + route[i + 1:j] + route[j + 1:]
            t, g, ok, _ = simulate(trial, start, level, xp, prereq)
            if ok and t <= base[0] + AREA_SLACK:
                route, moved = trial, True
                break
        if not moved:
            i += 1
    return route


def area_rank(s):
    """Order inside an area: pickups, collecting / named kills, loot-from-mob, plain kills, turn-ins."""
    if s.kind == 'pickup': return 0
    if s.kind == 'turnin': return 4
    if s.kind == 'kill' and s.rate: return 2 if (s.kills or 0) > 1 else 1
    if s.kind == 'kill': return 3 if (s.kills or 0) > 1 else 1
    return 1


def order_areas(route, start, level, xp, prereq):
    """Within each run of stops in the same area, put them in collect-first order
    (respecting quest order and prerequisites), keeping it only if the route stays valid."""
    i = 0
    while i < len(route):
        tl = simulate(route, start, level, xp, prereq, detail=True)[3]
        anchor = tl[i][5]
        j = i
        while j + 1 < len(route):
            l = tl[j + 1][5]
            if l[0] != anchor[0] or math.hypot(l[1] - anchor[1], l[2] - anchor[2]) > AREA_R: break
            j += 1
        run = route[i:j + 1]
        if len(run) > 2:
            phase = lambda s: 0 if s.kind == 'pickup' else (2 if s.kind == 'turnin' else 1)
            remaining, ordered = list(enumerate(run)), []
            placed = set()
            while remaining:
                ready = []
                for pos, s in remaining:
                    deps = [r for p2, r in remaining if p2 < pos and r.q == s.q and phase(r) < phase(s)]
                    if s.kind == 'pickup':
                        anyof, allof = prereq.get(s.q, ([], []))
                        deps += [r for p2, r in remaining if r.kind == 'turnin' and r.q in (anyof + allof)]
                    if not deps: ready.append((area_rank(s), pos, s))
                ready.sort(key=lambda x: (x[0], x[1]))
                _, pos, s = ready[0]
                ordered.append(s)
                remaining = [(p2, r) for p2, r in remaining if r is not s]
            trial = route[:i] + ordered + route[j + 1:]
            base = simulate(route, start, level, xp, prereq)
            t, g, ok, _ = simulate(trial, start, level, xp, prereq)
            if ok and t <= base[0] + 5:
                route = trial
        i = j + 1
    return route


def plan(level, xp, start, log_ids, completed, race, cls, zones, horizon_level):
    prereq, pool, skipped = {}, {}, {}
    cands = {}
    for k, d in Q.items():
        qid = int(k)
        if qid in completed: continue
        if not avail(d, race, cls): continue
        if d.get('requiredSkill') or (d.get('specialFlags') or 0) & 1: continue
        if 'Camping 101' in d.get('name', '') or 'Darkmoon' in d.get('name', '') or 'Tickets' in d.get('name', ''): continue
        qlvl = d.get('questLevel') or 0
        if qid not in log_ids and not (level - 6 <= qlvl <= horizon_level + 2): continue
        if (d.get('requiredLevel') or 1) > horizon_level: continue
        cands[qid] = d
    have = set(completed) | set(log_ids)
    # Fixed point: a quest is reachable if its prerequisites are done, in the log, or reachable.
    reachable = set(log_ids)
    changed = True
    while changed:
        changed = False
        for qid, d in cands.items():
            if qid in reachable: continue
            pre = [int(p) for p in aslist(d.get('preQuestSingle'))]
            preg = [int(p) for p in aslist(d.get('preQuestGroup'))]
            okp = (not pre or any(p in have or p in reachable for p in pre)) and \
                  all(p in have or p in reachable for p in preg)
            if okp:
                reachable.add(qid); changed = True
    for qid, d in cands.items():
        if qid not in reachable:
            skipped[qid] = "needs an earlier quest you haven't done"; continue
        stops, why = build_quest(qid, zones, qid in log_ids)
        if stops is None:
            skipped[qid] = why; continue
        pool[qid] = stops
        if qid in log_ids:
            prereq[qid] = ([], [])
        else:
            pre = [int(p) for p in aslist(d.get('preQuestSingle'))]
            preg = [int(p) for p in aslist(d.get('preQuestGroup'))]
            # Only quests already turned in count as satisfied; quests still in the log must be
            # turned in earlier in the route before their follow-ups can be picked up.
            anyof = [] if any(p in completed for p in pre) else [p for p in pre]
            allof = [p for p in preg if p not in completed]
            prereq[qid] = (anyof, allof)

    register(pool)

    def closure(ids):
        """Drop quests whose unmet prerequisites aren't in the set."""
        ids = set(ids)
        changed = True
        while changed:
            changed = False
            for q in list(ids):
                anyof, allof = prereq[q]
                if (anyof and not any(p in ids for p in anyof)) or any(p not in ids for p in allof):
                    ids.discard(q); changed = True
        return ids

    def build(ids):
        ids = closure(ids)
        order = sorted(ids, key=lambda q: -quest_xp(q, level) / max(60, sum(s.work for s in pool[q]) + 60))
        route, placed = [], set()
        def place(q):
            if q in placed: return
            placed.add(q)
            anyof, allof = prereq[q]
            for p in allof + ([next(p for p in anyof if p in ids)] if anyof else []):
                place(p)
            nonlocal route
            route = insert_quest(route, pool[q], start, level, xp, prereq)
        for q in order:
            place(q)
        return route

    active = closure(set(pool))
    route = build(active)
    for _ in range(30):
        t, g, ok, _ = simulate(route, start, level, xp, prereq)
        rate = g / max(t, 1)
        worst = None
        for q in list(active):
            keep = closure(active - {q})
            r2 = [s for s in route if s.q in keep]
            t2, g2, ok2, _ = simulate(r2, start, level, xp, prereq)
            dt, dg = t - t2, g - g2
            q_rate = dg / max(dt, 1)
            if worst is None or q_rate < worst[0]:
                worst = (q_rate, q, dt, dg)
        if worst and worst[0] < PRUNE * rate:
            active = closure(active - {worst[1]})
            skipped[worst[1]] = f"not worth it: ~{worst[3]} XP for {worst[2] / 60:.0f} extra min ({worst[0] * 3600:.0f} XP/hr vs route {rate * 3600:.0f})"
            route = build(active)
        else:
            break
    route = improve(route, start, level, xp, prereq)
    route = finish_areas(route, start, level, xp, prereq)
    route = order_areas(route, start, level, xp, prereq)
    return route, skipped, prereq


def render(route, start, level, xp, prereq, skipped, log_ids):
    t, g, ok, tl = simulate(route, start, level, xp, prereq, detail=True)
    lines = []
    prev = None
    step = 0
    for (tt, tr, L, X, s, loc) in tl:
        z, x, y = loc[3], loc[4], loc[5]
        where = place_name(z, x, y)
        label = s.label if s.kind in ('pickup', 'turnin') else f"{s.label}  [{Q[str(s.q)]['name']}]"
        if prev and prev[0] == where and tr < 20:
            lines[-1][3].append(label)
            lines[-1][1] = tt; lines[-1][2] = (L, X)
        else:
            step += 1
            lines.append([step, tt, (L, X), [label], where, tr])
        prev = (where,)
    return lines, t, g, ok




def export_steps(route, start, level, xp, prereq):
    t, g, ok, tl = simulate(route, start, level, xp, prereq, detail=True)
    steps = []
    for (tt, tr, L, X, s, loc) in tl:
        z, x, y = loc[3], loc[4], loc[5]
        act = {"k": s.kind, "q": s.q, "text": s.label, "quest": Q[str(s.q)]['name']}
        if s.target: act["target"] = s.target
        if steps and steps[-1]["zone"] == z and math.hypot(steps[-1]["x"] - x, steps[-1]["y"] - y) < 1.5 and tr < 20:
            steps[-1]["actions"].append(act); steps[-1]["t"] = tt; steps[-1]["level"] = L
        else:
            steps.append({"zone": z, "map": A2U[z], "zoneName": ZONES[z][0], "x": round(x, 1), "y": round(y, 1),
                          "t": tt, "travel": tr, "level": L, "actions": [act]})
    return steps, t, g


if __name__ == "__main__":
    cfg = json.load(open(sys.argv[1]))
    zones = cfg['zones']
    RUN_SPEED = cfg.get('speed', RUN_SPEED)
    T_KILL = cfg.get('t_kill', T_KILL)
    REST['pool'] = cfg.get('rested', 0)
    PRUNE = cfg.get('prune', PRUNE)
    start = frame(*cfg['start'])
    start = start + tuple(cfg['start'])
    log_ids = set(cfg['log'])
    completed = set(cfg['completed'])
    route, skipped, prereq = plan(cfg['level'], cfg['xp'], start, log_ids, completed,
                                  cfg['race'], cfg['class'], zones, cfg['horizon_level'])
    lines, t, g, ok = render(route, start, cfg['level'], cfg['xp'], prereq, skipped, log_ids)
    steps, _, _ = export_steps(route, start, cfg['level'], cfg['xp'], prereq)
    json.dump(steps, open(cfg.get('steps_out', 'steps.json'), 'w'))
    print(json.dumps({"lines": [[a, b, c, d, e, f] for a, b, c, d, e, f in lines], "total_sec": t, "xp": g,
                      "feasible": ok, "skipped": {str(k): v for k, v in skipped.items()},
                      "quests": sorted({s.q for s in route})}))
