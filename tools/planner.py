import sys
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
T_NAMED = 0.0            # extra sec for a single named/unique kill (clearing to it, finding it)
KILL_XP_BONUS = 0.0      # e.g. 0.08 = XP food (+5% kill XP) + sleeping bag (+3%)
ONLY = set()             # debug/calibration: plan only these quests
CUTOFF = {'rate': None}
AMBIENT_KPM = 0.0        # mobs killed per field minute that aren't quest objectives (in the way, aggro); XP only  # XP/sec every quest must beat; None = the route's own average
DEFAULT_DROP = 0.4       # drop chance when unknown
CLUSTER_R = 120.0        # yards: radius for spawn-density clustering

# Level -> XP needed for next level (classic curve)
XP_TO_NEXT = {1: 400, 2: 900, 3: 1400, 4: 2100, 5: 2800, 6: 3600, 7: 4500, 8: 5400, 9: 6500,
              10: 7600, 11: 8800, 12: 10100, 13: 11400, 14: 12900, 15: 14400, 16: 16000,
              17: 17700, 18: 19400, 19: 21300, 20: 23200, 21: 25200, 22: 27300, 23: 29400,
              42: 101800, 43: 106800, 44: 111800, 45: 117000, 46: 122300, 47: 127700}
REST = {'pool': 0}
LAST = {'score': 0.0}
END = {'loc': None}   # if set, the route must finish by travelling here
EARLY_XP = 0.5
INCIDENTAL_PER_MIN = 1.0
ZONE_REENTRY = 600.0   # score penalty (sec) for coming back to a zone you already left: finish zones in one visit   # kill-quest mobs killed in passing per minute of collecting nearby (calibrate from logs)   # tie-breaker: weight on the average time XP arrives (rewards doing things sooner)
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


# ---------------- terrain ----------------
# Known impassable lines (mountains, cliffs) per zone, from data/barriers.json. Travel is a straight
# line unless it crosses one; then it's the shortest way around on a 1%-cell grid.
BARRIERS, BLOCKED = {}, {}
_bp = '/home/claude/planner/data/barriers.json'
if __import__('os').path.exists(_bp):
    for _k, _v in json.load(open(_bp)).items():
        if _k.startswith('_'): continue
        ui = int(_k); BARRIERS[ui] = []; cells = set()
        for b in _v:
            line = b['line']
            for (x0, y0), (x1, y1) in zip(line, line[1:]):
                BARRIERS[ui].append((x0, y0, x1, y1))
                n = int(max(abs(x1 - x0), abs(y1 - y0)) * 4) + 1
                for i in range(n + 1):
                    x, y = x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n
                    for dx in (-0.5, 0, 0.5):
                        for dy in (-0.5, 0, 0.5):
                            cx, cy = int(x + dx), int(y + dy)
                            if 0 <= cx < 100 and 0 <= cy < 100: cells.add(cy * 100 + cx)
        BLOCKED[ui] = cells
_DF = {}


def _cross(p1, p2, q1, q2):
    def o(a, b, c): return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
    return o(p1, p2, q1) * o(p1, p2, q2) < 0 and o(q1, q2, p1) * o(q1, q2, p2) < 0


def _field(ui, src):
    """Grid distance (cells) from one cell to every reachable cell of zone `ui`, avoiding barriers."""
    key = (ui, src)
    f = _DF.get(key)
    if f is not None: return f
    import heapq
    blocked = BLOCKED[ui]
    dist = {src: 0.0}; pq = [(0.0, src)]; R2 = math.sqrt(2)
    while pq:
        d0, c = heapq.heappop(pq)
        if d0 > dist.get(c, 1e18): continue
        cx, cy = c % 100, c // 100
        for dx, dy, w in ((1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1), (1, 1, R2), (1, -1, R2), (-1, 1, R2), (-1, -1, R2)):
            nx, ny = cx + dx, cy + dy
            if not (0 <= nx < 100 and 0 <= ny < 100): continue
            n = ny * 100 + nx
            if n in blocked: continue
            nd = d0 + w
            if nd < dist.get(n, 1e18):
                dist[n] = nd; heapq.heappush(pq, (nd, n))
    _DF[key] = dist
    return dist


def terrain_secs(a, b):
    """Travel seconds around known barriers, or None if the straight line is clear."""
    ui = A2U.get(a[3])
    if ui is None or ui != A2U.get(b[3]) or ui not in BARRIERS: return None
    pa, pb = (a[4], a[5]), (b[4], b[5])
    if not any(_cross(pa, pb, (x0, y0), (x1, y1)) for x0, y0, x1, y1 in BARRIERS[ui]): return None
    ca = min(99, int(a[5])) * 100 + min(99, int(a[4]))
    cb = min(99, int(b[5])) * 100 + min(99, int(b[4]))
    cells = _field(ui, ca).get(cb)
    straight = math.hypot(pa[0] - pb[0], pa[1] - pb[1])
    if cells is None or straight < 1e-6: return None
    yards = math.hypot(a[1] - b[1], a[2] - b[2])
    return yards * (cells / straight) * PATH_FACTOR / RUN_SPEED


# ---------------- flight paths ----------------
# Known flight masters (from the character's flight map, logged by the addon) and flight times
# (InFlight's WoW Forever table, overridden by flights you've actually taken). A leg can be ridden,
# or ridden to a flight master, flown, and ridden from the landing point - whichever is faster.
FLY_OVERHEAD = 25.0          # talk to the flight master, take off, land
FLY_MIN_GROUND = 150.0       # legs shorter than this (sec) are never worth a flight
FLIGHT = {'nodes': {}, 'names': {}, 'time': {}, 'unknown': {}}
_TM = {}                     # (a, b) -> (from node, to node) when the fastest way is a flight


def u2a(ui):
    for a, u in A2U.items():
        if u == ui and has_geo(a): return a
    return None


def node_point(n):
    """A taxi node (continent-map position) as a planner point, with the zone it's in."""
    cm = MAPS.get(int(n['map']))
    if not cm or 'x0' not in cm: return None
    u, v = float(n['x']), float(n['y'])
    wa = float(cm['x0']) + v * (float(cm['x1']) - float(cm['x0']))
    wb = float(cm['y0']) + u * (float(cm['y1']) - float(cm['y0']))
    cont = int(cm['cont'])
    best = None
    zname = n['name'].split(',')[-1].strip() if ',' in n['name'] else None
    for ui, m in MAPS.items():
        if 'x0' not in m or int(m.get('type', 0)) != 3 or int(m.get('cont', -1)) != cont: continue
        x0, x1, y0, y1 = (float(m[k]) for k in ('x0', 'x1', 'y0', 'y1'))
        vv, uu = (wa - x0) / (x1 - x0), (wb - y0) / (y1 - y0)
        if 0 <= uu <= 1 and 0 <= vv <= 1:
            area = abs((x1 - x0) * (y1 - y0))
            if zname and str(m.get('name', '')).startswith(zname): area = -1   # the zone the flight master is listed in
            a = u2a(ui)
            if a is not None and (best is None or area < best[0]): best = (area, a, uu * 100, vv * 100)
    if not best: return None
    return (cont, wa, wb, best[1], round(best[2], 2), round(best[3], 2))


def setup_flights(known, faction, measured=None):
    """known: node ids the character can fly to; measured: {(a, b): secs} from logged flights."""
    FLIGHT['nodes'].clear(); FLIGHT['names'].clear(); FLIGHT['time'].clear(); FLIGHT['unknown'].clear(); _TM.clear()
    # Flight masters and single flight legs from Mapzeroth (legs, so a trip only passes through
    # flight points you know); names from your own flight map where the logger has them.
    logged = json.load(open('/home/claude/planner/data/taxi_nodes.json'))
    names = json.load(open('/home/claude/planner/data/inflight.json')).get(faction, {})
    horde = {i for i, j, s in MZ.flight_legs()} | {j for i, j, s in MZ.flight_legs()}
    for nid, (ui, x, y, w) in MZ.taxi_nodes().items():
        if nid not in horde and nid not in known: continue     # the other faction's flight masters
        a = u2a(ui)
        if a is None: continue
        pt = (w[0], w[1], w[2], a, round(x * 100, 2), round(y * 100, 2))
        (FLIGHT['nodes'] if nid in known else FLIGHT['unknown'])[nid] = pt
        nm = (logged.get(str(nid)) or {}).get('name') or (names.get(str(nid)) or {}).get('name') or f'flight point {nid}'
        FLIGHT['names'][nid] = nm.split(',')[0]
    ids = list(FLIGHT['nodes'])
    INF = 1e9
    T = {(i, j): (0 if i == j else INF) for i in ids for j in ids}
    for i, j, s in MZ.flight_legs():
        if (i, j) in T: T[(i, j)] = min(T[(i, j)], s)
    for (i, j), s in (measured or {}).items():
        if (i, j) in T: T[(i, j)] = float(s)
    for k in ids:
        for i in ids:
            for j in ids:
                if T[(i, k)] + T[(k, j)] < T[(i, j)]: T[(i, j)] = T[(i, k)] + T[(k, j)]
    FLIGHT['time'] = {k: v for k, v in T.items() if v < INF and k[0] != k[1]}


_TC = {}
sys.path.insert(0, '/home/claude/planner/mz')
import network as MZ          # Mapzeroth's travel network (roads, borders, zeppelins, boats)


def ground(a, b):
    """Seconds on foot (plus boats/zeppelins): Mapzeroth's road-priced network, and around any
    barrier we know of inside a zone."""
    ua, ub = A2U.get(a[3]), A2U.get(b[3])
    if ua is None or ub is None:
        return 3600.0 if a[0] != b[0] else _d(a, b)
    g = MZ.ground(a[:3], b[:3], ua, ub, RUN_SPEED)
    t = terrain_secs(a, b)
    return max(g, t) if t is not None else g


_GN = {}
def _to_nodes(p, rev=False):
    key = (p[:4], rev)
    v = _GN.get(key)
    if v is None:
        v = {n: (ground(q, p) if rev else ground(p, q)) for n, q in FLIGHT['nodes'].items() if q[0] == p[0]}
        _GN[key] = v
    return v


def travel(a, b):
    """Seconds between two located points (frame tuple + (zone, x, y)): ride, or ride-fly-ride."""
    key = (a[:4], b[:4])
    v = _TC.get(key)
    if v is None:
        v = ground(a, b)
        if FLIGHT['time'] and a[0] == b[0] and v > FLY_MIN_GROUND:
            ga, gb = _to_nodes(a), _to_nodes(b, rev=True)
            best = None
            for i, ti in ga.items():
                if ti >= v: continue
                for j, tj in gb.items():
                    f = FLIGHT['time'].get((i, j))
                    if f is None: continue
                    c = ti + FLY_OVERHEAD + f + tj
                    if c < v and (best is None or c < best[0]): best = (c, i, j)
            if best:
                v = best[0]; _TM[key] = (best[1], best[2])
        _TC[key] = v
    return v


def flight_for(a, b):
    travel(a, b)
    return _TM.get((a[:4], b[:4]))


# ---------------- hearthstone ----------------
HEARTH = {'loc': None, 'name': '', 'cd': 3600.0, 'ready': 0.0, 'cast': 10.0}


# ---------------- data helpers ----------------
DROP = {}
_txt = open('/home/claude/qdb/QuestieDB/support/Forever/DropTables/classicItemDrops.lua').read()
_cur = None
for line in _txt.splitlines():
    m = re.match(r'\s*\[(\d+)\] = \{', line)
    if m: _cur = int(m[1]); DROP[_cur] = {}; continue
    m = re.match(r'\s*\[(\d+)\] = ([\d.]+),', line)
    if m and _cur is not None: DROP[_cur][int(m[1])] = float(m[2]) / 100


import os as _os
_CORR = json.load(open('/home/claude/planner/data/corrections.json')) if _os.path.exists('/home/claude/planner/data/corrections.json') else {}


def measured_drop(item, npc):
    """Drop rate measured in your own play, if we've looted enough of that mob (smoothed)."""
    r = (_CORR.get('drops') or {}).get(f"{item}:{npc}")
    if r and r['corpses'] >= 3:
        return (r['drops'] + 0.5) / (r['corpses'] + 1)
    return None


def real_count(qid, name, nobj):
    """Objective count as the game reported it (overrides QuestieDB's description text)."""
    c = (_CORR.get('counts') or {}).get(str(qid)) or {}
    if name and name.lower() in c: return c[name.lower()]
    ci = (_CORR.get('counts_idx') or {}).get(str(qid)) or {}
    if nobj == 1 and '1' in ci: return ci['1']
    return None


PROGRESS = {}   # qid -> [(objective text lower, have, need, finished)] from your saved quest log
CLUSTER = {}   # id(cluster centre) -> (radius_yards, [(zone, x, y), ...]) for in-game area pointing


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
        rad = max([math.hypot(q[1] - c[1], q[2] - c[2]) for q in members] + [30.0])
        CLUSTER[id(c)] = (min(rad, 250.0), [(q[3], round(q[4], 1), round(q[5], 1)) for q in members[:8]])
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
        self.escort, self.reason = False, ''
        self.total = None
        self.alts = _LAST_ALTS if (kind in ('kill', 'object') and _LAST_ALTS and loc is _LAST_ALTS[0][0] and len(_LAST_ALTS) > 1) else None
        self.mob_level, self.kills = mob_level, kills


VIRTUAL = {}   # qid -> {'xp': ..} for virtual quests such as a dungeon run
BUYREQ = {}    # qid -> [(item name, count, 'v' vendor / 'a' auction house)]
_NOBUY = re.compile(r"Mark of Honor|Token|Signet|Insignia|Credit|Badge|Medal|Crest|Commendation|Writ|Orders|Letter|Note\b|Head\b|Scroll of|Tablet|Shard of|Fragment of|Essence of", re.I)

def friendly(nid):
    return __import__('common').FACTION in str((N.get(str(nid)) or {}).get('friendlyToFaction') or '')

def buyable(it):
    if aslist(it.get('vendors')): return 'v'
    name = it.get('name') or ''
    if it.get('class') == 12 or _NOBUY.search(name): return None
    if it.get('class') in (0, 2, 4, 7) or (it.get('class') is None and it.get('subClass') is not None): return 'a'
    return None
DUNGEON_QS = set()   # quests whose objectives are completed by the dungeon run


def build_dungeon(cfg_d, zones):
    """A dungeon you've chosen to run: one virtual 'run' stop at the entrance (fixed time and XP),
    plus the dungeon's quests: real pickups outside, objectives done during the run, real turn-ins."""
    z, x, y = cfg_d['entrance']
    here = frame(z, x, y) + (z, x, y)
    run_id = -1
    VIRTUAL[run_id] = {'xp': cfg_d['run_xp']}
    run = Stop(run_id, 'dungeon', here, cfg_d['minutes'] * 60,
               f"Run {cfg_d['name']} and finish its quests (~{cfg_d['minutes']} min incl. finding a group)"
               + (f". {cfg_d['extra']}" if cfg_d.get('extra') else ""))
    run.qs = list(cfg_d['quests'])
    units = {run_id: [run, Stop(run_id, 'turnin', here, 0, f"Finish {cfg_d['name']}")]}
    for qid in cfg_d['quests']:
        d = Q[str(qid)]
        npcs, objs, items = starters(d)
        fn, fo = finishers(d)
        p = None
        for n in npcs: p = p or (pts('npc', n, zones) or [None])[0]
        end = None
        for n in fn: end = end or (pts('npc', n, zones) or [None])[0]
        if p is None or end is None: continue
        units[qid] = [Stop(qid, 'pickup', p, T_NPC, f"Pick up '{d['name']}' from {giver_name(npcs, objs, zones)} (dungeon quest)"),
                      Stop(qid, 'turnin', end, T_NPC, f"Turn in '{d['name']}' to {giver_name(fn, fo, zones)}")]
        DUNGEON_QS.add(qid)
    return units


def progress_for(qid, name):
    """(have, need, finished) for the objective mentioning `name`, from your saved quest log."""
    for text, have, need, fin in PROGRESS.get(qid, []):
        if name and name.lower() in text:
            return have, need, fin
    return None


def giver_name(npcs, objs, zones):
    for x in npcs:
        if pts('npc', x, zones): return N.get(str(x), {}).get('name', '?')
    for x in objs:
        if pts('obj', x, zones): return O.get(str(x), {}).get('name', '?')
    return '?'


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
        stops.append(Stop(qid, 'pickup', p, T_NPC, f"Pick up '{d['name']}' from {giver_name(npcs, objs, zones)}"))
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
                k = real_count(qid, n.get('name'), 1) or count_for(text, n.get('name'))
                pr = progress_for(qid, n.get('name')) if in_log else None
                ktot = k
                if pr:
                    if pr[2]: continue                      # already done
                    ktot = pr[1]                            # label shows the game's total...
                    k = max(1, pr[1] - pr[0])               # ...but only what's left is planned
                lvl = npc_level(eid)
                if __import__('common').FACTION in str(n.get('friendlyToFaction') or ''):
                    stops.append(Stop(qid, 'talk', c, T_NPC * 2, f"Talk to {n.get('name')}", target=n.get('name')))
                else:
                    stops.append(Stop(qid, 'kill', c, k * T_KILL + (T_NAMED if ktot == 1 else 0), f"Kill {ktot} {n.get('name')}", lvl, k, target=n.get('name')))
                    stops[-1].npc = int(eid); stops[-1].total = ktot
            elif kind_idx == 2:  # use object
                ob = O.get(str(eid), {})
                c, cnt = densest(pts('obj', eid, zones))
                if not c: return None, f"no spawns for {ob.get('name')}"
                k = real_count(qid, ob.get('name'), 1) or count_for(text, ob.get('name'))
                pr = progress_for(qid, ob.get('name')) if in_log else None
                ktot = k
                if pr:
                    if pr[2]: continue
                    ktot = pr[1]
                    k = max(1, pr[1] - pr[0])
                stops.append(Stop(qid, 'object', c, k * T_OBJECT, f"Use {ktot}x {ob.get('name')}", target=ob.get('name')))
                stops[-1].total = ktot
            else:                # collect item
                it = IT.get(str(eid), {})
                nobj = sum(1 for g in (1, 2, 3) for oo in aslist(pos(objv, g)) if oo)
                k = real_count(qid, it.get('name'), nobj) or count_for(text, it.get('name'))
                pr = progress_for(qid, it.get('name')) if in_log else None
                ktot = k
                if pr:
                    if pr[2]: continue
                    ktot = pr[1]
                    k = max(1, pr[1] - pr[0])
                if len(aslist(it.get('npcDrops'))) > 25 or re.search(r'\b(Cloth|Linen|Wool|Silk)\b', it.get('name', '')):
                    stops.append(Stop(qid, 'note', stops[-1].loc if stops else None, 0,
                                      f"{k} {it.get('name')} (drops from many mobs; collect along the way or buy)"))
                    continue
                best = None
                for src in aslist(it.get('npcDrops')):
                    c, cnt = densest(pts('npc', src, zones))
                    if not c: continue
                    known = DROP.get(int(eid), {}).get(int(src))
                    mine = measured_drop(int(eid), int(src))
                    if mine is not None:
                        rate, how = max(mine, 0.05), f"{mine:.0%} drop, measured"
                    elif known:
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
                    cost = kills * T_KILL + (T_NAMED if (rate >= 1.0 and kills == 1) else 0)
                    if best is None or cost < best[0]:
                        label = (f"Kill {N[str(src)]['name']} for {it.get('name')} ({how})" if rate >= 1.0 and ktot == 1
                                 else f"Loot {ktot} {it.get('name')} from {N[str(src)]['name']} (~{kills} kills, {how})")
                        st = Stop(qid, 'kill', c, cost, label, npc_level(src), kills, target=it.get('name'))
                        st.npc, st.rate, st.items = int(src), rate, k
                        st.total = ktot
                        best = (cost, st)
                for src in aslist(it.get('objectDrops')):
                    c, cnt = densest(pts('obj', src, zones))
                    if not c: continue
                    cost = k * T_OBJECT
                    if best is None or cost < best[0]:
                        best = (cost, Stop(qid, 'object', c, cost, f"Collect {ktot} {it.get('name')} ({O[str(src)]['name']})", target=it.get('name')))
                        best[1].total = ktot
                if not best:
                    # Not dropped or gathered here: bought (a vendor nearby, or the auction house /
                    # a bank alt for crafted goods). Impossible items (honor marks, tokens) stay out.
                    how = buyable(it)
                    if not how: return None, f"no source for {it.get('name')}"
                    BUYREQ.setdefault(qid, []).append((it.get('name'), ktot, how))
                    vend = None
                    if how == 'v':
                        near = stops[-1].loc if stops else None
                        for vid in aslist(it.get('vendors')):
                            if not friendly(vid): continue
                            for p_ in pts('npc', vid, zones):
                                dd = (math.hypot(p_[1] - near[1], p_[2] - near[2]) if near and p_[0] == near[0] else 0)
                                if vend is None or dd < vend[0]: vend = (dd, p_, vid)
                    if vend:
                        stops.append(Stop(qid, 'buy', vend[1], 20, f"Buy {ktot} {it.get('name')} from {N[str(vend[2])]['name']}", target=it.get('name')))
                    else:
                        here = stops[-1].loc if stops else None
                        if here is None:
                            for x in fn: here = here or (pts('npc', x, zones) or [None])[0]
                        if here is None: return None, f"no source for {it.get('name')}"
                        where = "from a vendor" if how == 'v' else "from the auction house or a bank alt"
                        stops.append(Stop(qid, 'buy', here, 0, f"Bring {ktot} {it.get('name')} ({where})", target=it.get('name')))
                    stops[-1].total = ktot
                    continue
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
    log_done = in_log and PROGRESS.get(qid) and all(f for (_, _, _, f) in PROGRESS[qid])
    if not log_done and len([s for s in stops if s.kind not in ('pickup', 'note')]) == 0 and not d.get('triggerEnd') \
            and not d.get('sourceItemId') and re.search(r"\b(retrieve|kill|collect|slay|destroy|gather|obtain|recover)\b", " ".join(text).lower()):
        here = stops[-1].loc if stops else None
        if here is None:
            for x in fn: here = here or (pts('npc', x, zones) or [None])[0]
        if here is not None:
            stops.append(Stop(qid, 'unknown', here, 240, "Objective not mapped in the database - follow quest text (~4 min guess)"))
    if not log_done and len(stops) == (0 if in_log else 1) and d.get('triggerEnd'):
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
            stops.append(Stop(qid, 'event', here, 240, f"Complete the escort right away (~4 min): {(text[0] if text else '')[:90]}"))
            stops[-1].escort = True
    elif not has_work and re.search(r"\b(defend|survive|ambush|wait|observe|ritual|summon)\b", joined):
        here = stops[-1].loc if stops else None
        if here is not None:
            stops.append(Stop(qid, 'event', here, 150, "Event (~2.5 min)"))
    end = None
    for x in fn: end = end or (pts('npc', x, zones) or [None])[0]
    for x in fo: end = end or (pts('obj', x, zones) or [None])[0]
    if end is None: return None, "turn-in outside the planned zones"
    stops.append(Stop(qid, 'turnin', end, T_NPC, f"Turn in '{d['name']}' to {giver_name(fn, fo, zones)}"))
    return stops, None


def quest_xp(qid, level):
    if qid in VIRTUAL:
        return VIRTUAL[qid]['xp']
    base = XP.get(int(qid))
    if not base:   # new quest without XP data: estimate from its level
        ql = Q[str(qid)].get('questLevel') or level
        base = (ql, 80 * ql)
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
        need_objs[q] = sum(1 for s in stops if s.kind not in ('pickup', 'turnin', 'note')) + (1 if q in DUNGEON_QS else 0)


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
    zone_seen, zone_prev, reentries = set(), None, 0
    h_ready, hearths = HEARTH['ready'], set()
    for idx, s in enumerate(route):
        if s.kind == 'pickup':
            pick_idx.setdefault(s.q, idx)
        if s.escort and s.q in need_pickup and pick_idx.get(s.q) != idx - 1:
            ok = False       # escort must come right after its pickup
        if s.kind == 'pickup':
            picked.add(s.q)
        elif s.kind == 'turnin':
            if s.q in need_pickup and s.q not in picked: ok = False
            if progress.get(s.q, 0) < need_objs.get(s.q, 0): ok = False
        else:
            if s.q in need_pickup and s.q not in picked: ok = False
            progress[s.q] = progress.get(s.q, 0) + 1
            if s.kind == 'dungeon':
                for dq in s.qs:
                    if dq in need_pickup and dq not in picked: ok = False   # bring the quests with you
                    progress[dq] = progress.get(dq, 0) + 1
        loc, factor = s.loc, 1.0
        if s.alts and 'alts' not in DISABLE:
            # Pick the spawn camp that's best for getting here AND for heading on to the next stop.
            nxt = route[idx + 1].loc if idx + 1 < len(route) else None
            loc, factor = min(s.alts, key=lambda a: travel(cur, a[0]) + s.work * a[1]
                              + (travel(a[0], nxt) if nxt is not None else 0))
        tr = travel(cur, loc)
        if HEARTH['loc'] is not None and t >= h_ready and 'hearth' not in DISABLE:
            via = HEARTH['cast'] + travel(HEARTH['loc'], loc)
            if via + 60 < tr:
                tr = via; h_ready = t + HEARTH['cd']; hearths.add(idx)
        zid = A2U.get(loc[3], loc[3])
        if zid != zone_prev:
            if zid in zone_seen: reentries += 1
            zone_seen.add(zid); zone_prev = zid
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
        if AMBIENT_KPM and s.kind != 'dungeon' and loc[3] != UC_AREA:
            amb = int((tr + work) / 60.0 * AMBIENT_KPM * mob_xp(L, L) * (1 + KILL_XP_BONUS))
            bonus = min(amb, rested); rested -= bonus
            g += amb + bonus
        if kill_count:
            kx = int(kill_count * mob_xp(s.mob_level, L) * (1 + KILL_XP_BONUS))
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
    if END['loc'] is not None:
        t += travel(cur, END['loc'])
    LAST['score'] = t + EARLY_XP * (xp_time / max(gained, 1)) + ZONE_REENTRY * reentries
    LAST['reentries'] = reentries
    LAST['hearths'] = hearths
    LAST['h_ready'] = h_ready
    LAST['end'] = dict(level=L, xp=X, rested=rested, cur=cur)
    return t, gained, ok, timeline


def insert_quest(route, stops, start, level, xp, prereq):
    """Cheapest insertion keeping the quest's stops in order. Returns new route or None."""
    best = None
    r = list(route)
    lo = 0
    # Insert stops one by one at the cheapest position after the previous one.
    for s in stops:
        cand = None
        hi = len(r)
        if s.escort and s.q in need_pickup:
            hi = lo          # escort starts the moment you accept it
        if s.q in DUNGEON_QS:
            # Dungeon quests: pick up before the run, turn in after it.
            run_at = next((k for k, x in enumerate(r) if x.kind == 'dungeon'), None)
            if run_at is not None:
                if s.kind == 'pickup': hi = run_at
                else: lo = max(lo, run_at + 1)
        for i in range(lo, hi + 1):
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


ALT = {'best': None}   # closest losing direction from reverse_sections, for the "Route A vs B" note
ALT_NOTE = 600.0       # mention an alternative that's at most this many seconds slower


def _blocks(route):
    out, a = [], 0
    for k in range(1, len(route) + 1):
        if k == len(route) or math.hypot(route[k].loc[1] - route[a].loc[1], route[k].loc[2] - route[a].loc[2]) > AREA_R \
                or route[k].loc[0] != route[a].loc[0]:
            out.append((a, k)); a = k
    return out


def reverse_sections(route, start, level, xp, prereq, rounds=3):
    """Try running whole sections of the route in the opposite direction (e.g. fly north and work
    south instead of working north). Keeps any reversal that's feasible and faster."""
    simulate(route, start, level, xp, prereq)
    best = LAST['score']
    ALT['best'] = None
    for _ in range(rounds):
        bl = _blocks(route)
        cand = None
        for i in range(len(bl)):
            for j in range(i + 1, len(bl)):
                a, b = bl[i][0], bl[j][1]
                seg = []
                for (x, y) in reversed(bl[i:j + 1]): seg += route[x:y]
                trial = route[:a] + seg + route[b:]
                t, g, ok, _ = simulate(trial, start, level, xp, prereq)
                sc = LAST['score']
                if not ok: continue
                if sc < best - 1 and (cand is None or sc < cand[0]):
                    cand = (sc, trial, (a, b))
                elif sc >= best - 1 and sc - best <= ALT_NOTE and (b - a) >= 4:
                    s0, s1 = route[a], route[b - 1]
                    d = (sc - best, place_name(*s0.loc[3:6]), place_name(*s1.loc[3:6]))
                    if ALT['best'] is None or d[0] < ALT['best'][0]: ALT['best'] = d
        if not cand: break
        best, route = cand[0], cand[1]
        ALT['best'] = None
    return route


AREA_R = 250.0       # yards: "same area" for grouping objectives
AREA_SLACK = 75.0    # seconds of total time we'll accept to finish an area in one visit


def consolidate_zones(route, start, level, xp, prereq, passes=6):
    """Move whole same-zone blocks next to each other so each zone is done in one visit,
    whenever the route stays valid and its score (time + re-entry penalty) improves."""
    for _ in range(passes):
        tl = simulate(route, start, level, xp, prereq, detail=True)[3]
        best = LAST['score']
        zones = [A2U.get(e[5][3], e[5][3]) for e in tl]
        blocks, a = [], 0
        for k in range(1, len(route) + 1):
            if k == len(route) or zones[k] != zones[a]:
                blocks.append((a, k)); a = k
        improved = False
        for (a, b) in blocks:
            blk, rest = route[a:b], route[:a] + route[b:]
            cand = None
            cuts = sorted({0, len(rest)} | {x if x <= a else x - (b - a) for (x, _) in blocks if x not in (a,)})
            for c in cuts:
                if c == a: continue
                trial = rest[:c] + blk + rest[c:]
                t, g, ok, _ = simulate(trial, start, level, xp, prereq)
                if ok and LAST['score'] < best - 1 and (cand is None or LAST['score'] < cand[0]):
                    cand = (LAST['score'], trial)
            if cand:
                best, route, improved = cand[0], cand[1], True
                break
        if not improved: break
    return route


DISABLE = set()   # names of optional passes to skip (for comparisons)
WAY_R = 150.0     # yards from your travel line that still counts as "on the way"
WAY_SLACK = 25.0  # seconds of extra total time accepted to do something on the way


def _seg_dist(p, a, b):
    ax, ay, bx, by, px, py = a[1], a[2], b[1], b[2], p[1], p[2]
    dx, dy = bx - ax, by - ay
    L2 = dx * dx + dy * dy
    u = 0.0 if L2 == 0 else max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / L2))
    return math.hypot(ax + u * dx - px, ay + u * dy - py)


def on_the_way(route, start, level, xp, prereq):
    """For each trip between two stops, do later objectives whose area lies along that path."""
    i = 0
    tried = set()
    while i < len(route) - 1:
        base = simulate(route, start, level, xp, prereq, detail=True)
        tl = base[3]
        a, b = tl[i][5], tl[i + 1][5]
        moved = False
        if a[0] == b[0] and travel(a, b) > 45:
            for j in range(i + 2, len(route)):
                s = route[j]
                if s.kind not in ('kill', 'object') or (id(s), i) in tried: continue
                tried.add((id(s), i))
                locs = [x[0] for x in s.alts] if s.alts else [s.loc]
                if not any(l[0] == a[0] and _seg_dist(l, a, b) <= WAY_R for l in locs): continue
                trial = route[:i + 1] + [s] + route[i + 1:j] + route[j + 1:]
                t, g, ok, _ = simulate(trial, start, level, xp, prereq)
                if ok and t <= base[0] + WAY_SLACK:
                    s.reason = 'way'
                    route, moved = trial, True
                    break
        if not moved: i += 1
    return route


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
            radius = AREA_R if s.kind in ('kill', 'object') else 150.0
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


def attach_dungeon(route, pool, units, start, level, xp, prereq):
    """Dungeon block at the end of the zone: pick up its quests along the way (after their
    prerequisites), then run it, then turn the quests in, nearest first."""
    dqs = [q for q in units if q > 0]
    for q in dqs:
        route = insert_quest(route, [pool[q][0]], start, level, xp, prereq)   # pickup only
    run, finish = pool[-1]
    route = route + [run, finish]
    turnins = [pool[q][1] for q in dqs]
    cur = run.loc
    while turnins:
        nxt = min(turnins, key=lambda s: travel(cur, s.loc))
        route.append(nxt); turnins.remove(nxt); cur = nxt.loc
    return route


def plan(level, xp, start, log_ids, completed, race, cls, zones, horizon_level, dungeon=None):
    prereq, pool, skipped = {}, {}, {}
    cands = {}
    for k, d in Q.items():
        qid = int(k)
        if qid in completed: continue
        if ONLY and qid not in ONLY: continue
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

    required = set()
    if dungeon:
        for q in dungeon['quests']:
            pool.pop(q, None); skipped.pop(q, None)
        units = build_dungeon(dungeon, zones)
        for q, st in units.items():
            pool[q] = st
            prereq[q] = ([], []) if q < 0 else (
                [] if any(p in completed for p in [int(x) for x in aslist(Q[str(q)].get('preQuestSingle'))]) else
                [int(x) for x in aslist(Q[str(q)].get('preQuestSingle'))],
                [p for p in [int(x) for x in aslist(Q[str(q)].get('preQuestGroup'))] if p not in completed])
            required.add(q)
        # Quests the dungeon quests depend on can't be pruned either.
        stack = list(required)
        while stack:
            anyof, allof = prereq.get(stack.pop(), ([], []))
            for p in allof + anyof[:1]:
                if p in pool and p not in required:
                    required.add(p); stack.append(p)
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
        order = sorted(ids, key=lambda q: (q >= 0, -quest_xp(q, level) / max(60, sum(s.work for s in pool[q]) + 60)))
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

    dungeon_units = {q for q in pool if q < 0 or q in DUNGEON_QS}
    if dungeon:
        z, x, y = dungeon['entrance']
        END['loc'] = frame(z, x, y) + (z, x, y)
    active = closure(set(pool)) - dungeon_units
    for x in set(pool) - dungeon_units - active:
        pre = [p for p in prereq[x][0] + prereq[x][1]]
        skipped.setdefault(x, "its earlier quest " + ", ".join(f"'{Q[str(p)]['name']}'" for p in pre if str(p) in Q)
                           + " isn't plannable here")
    route = build(active)
    # Judge quests without rested XP: the rested pool gets used up either way, so it shouldn't make
    # this zone's quests look better than later ones.
    _rest = REST['pool']; REST['pool'] = 0
    for _ in range(30):
        t, g, ok, _ = simulate(route, start, level, xp, prereq)
        rate = g / max(t, 1)
        worst = None
        for q in list(active):
            if q in required or q in dungeon_units: continue
            keep = closure(active - {q})
            r2 = [s for s in route if s.q in keep]
            t2, g2, ok2, _ = simulate(r2, start, level, xp, prereq)
            dt, dg = t - t2, g - g2
            q_rate = dg / max(dt, 1)
            if worst is None or q_rate < worst[0]:
                worst = (q_rate, q, dt, dg)
        bar = min(rate, CUTOFF['rate']) if CUTOFF['rate'] is not None else rate
        if worst and worst[0] < PRUNE * bar:
            q = worst[1]
            after = closure(active - {q})
            dropped = sorted(active - after - {q})
            names = [Q[str(x)]['name'] for x in dropped if x > 0]
            chain = f" incl. follow-ups {', '.join(names)}" if names else ""
            what = "your route's finishing rate" if (CUTOFF['rate'] is not None and bar == CUTOFF['rate']) else "this zone's average"
            skipped[q] = (f"not worth it: ~{worst[3]} XP (before rested) for {worst[2] / 60:.0f} extra min{chain} "
                          f"({worst[0] * 3600:.0f} XP/hr vs {what} {bar * 3600:.0f})")
            for x in dropped:
                skipped[x] = f"needs '{Q[str(q)]['name']}', which was cut"
            active = after
            route = build(active)
        else:
            break
    REST['pool'] = _rest
    route = improve(route, start, level, xp, prereq)
    if 'consolidate' not in DISABLE: route = consolidate_zones(route, start, level, xp, prereq)
    if 'reverse' not in DISABLE: route = reverse_sections(route, start, level, xp, prereq)
    if 'finish' not in DISABLE: route = finish_areas(route, start, level, xp, prereq)
    if 'way' not in DISABLE: route = on_the_way(route, start, level, xp, prereq)
    if 'order' not in DISABLE: route = order_areas(route, start, level, xp, prereq)
    if dungeon:
        END['loc'] = None
        route = attach_dungeon(route, pool, dungeon_units, start, level, xp, prereq)
    return route, skipped, prereq


def render(route, start, level, xp, prereq, skipped, log_ids):
    t, g, ok, tl = simulate(route, start, level, xp, prereq, detail=True)
    lines = []
    prev = None
    step = 0
    for (tt, tr, L, X, s, loc) in tl:
        z, x, y = loc[3], loc[4], loc[5]
        where = place_name(z, x, y)
        label = s.label if s.kind in ('pickup', 'turnin') or s.q < 0 else f"{s.label}  [{Q[str(s.q)]['name']}]"
        if prev and prev[0] == where and tr < 20:
            lines[-1][3].append(label)
            lines[-1][1] = tt; lines[-1][2] = (L, X)
        else:
            step += 1
            lines.append([step, tt, (L, X), [label], where, tr])
        prev = (where,)
    return lines, t, g, ok




FP_NEAR = 250.0      # yards: an unknown flight master this close to a stop gets a "get the flight path" step


def _travel_steps(prev, loc, hearth, tt, tr, L, X):
    """Hearth / fly steps for the leg prev -> loc."""
    out = []
    def step_at(pt, acts):
        z, x, y = pt[3], pt[4], pt[5]
        return {"zone": z, "map": A2U[z], "zoneName": ZONES[z][0], "x": round(x, 1), "y": round(y, 1),
                "t": tt - tr, "travel": 0, "level": L, "xpc": X, "actions": acts}
    if hearth:
        hl = HEARTH['loc']
        out.append(step_at(prev, [{"k": "hearth", "q": 0, "text": f"Use your Hearthstone ({HEARTH['name']})",
                                    "quest": "", "map": A2U[hl[3]]}]))
        prev = hl
    f = flight_for(prev, loc)
    if f:
        i, j = f; a, b = FLIGHT['nodes'][i], FLIGHT['nodes'][j]
        out.append(step_at(a, [{"k": "fly", "q": 0, "text": f"Fly from {FLIGHT['names'][i]} to {FLIGHT['names'][j]}",
                                "quest": "", "map": A2U[a[3]], "x": a[4], "y": a[5],
                                "lmap": A2U[b[3]], "lx": b[4], "ly": b[5], "dest": FLIGHT['names'][j]}]))
    return out


def export_steps(route, start, level, xp, prereq):
    t, g, ok, tl = simulate(route, start, level, xp, prereq, detail=True)
    hearths = set(LAST['hearths'])
    steps = []
    prev = start
    got = set()
    for idx, (tt, tr, L, X, s, loc) in enumerate(tl):
        legs = _travel_steps(prev, loc, idx in hearths, tt, tr, L, X)
        prev = loc
        if legs:
            steps += legs
        for nid, q in FLIGHT['unknown'].items():
            if nid in got or q[0] != loc[0]: continue
            if math.hypot(q[1] - loc[1], q[2] - loc[2]) <= FP_NEAR:
                got.add(nid)
                fp = {"k": "fp", "q": 0, "text": f"Get the {FLIGHT['names'][nid]} flight path (talk to the flight master)",
                      "quest": "", "map": A2U[q[3]], "x": q[4], "y": q[5], "node": nid}
                steps.append({"zone": q[3], "map": A2U[q[3]], "zoneName": ZONES[q[3]][0], "x": round(q[4], 1),
                              "y": round(q[5], 1), "t": tt - tr / 2, "travel": 0, "level": L, "xpc": X, "actions": [fp]})
        if s.q < 0 and s.kind == 'turnin': continue   # virtual "finish dungeon" marker
        z, x, y = loc[3], loc[4], loc[5]
        act = {"k": s.kind, "q": s.q, "text": s.label, "quest": Q[str(s.q)]['name'] if s.q > 0 else "Dungeon"}
        if s.reason == 'way': act["tag"] = "on the way"
        if s.total: act["n"] = s.total
        info = CLUSTER.get(id(loc))
        if info and s.kind in ('kill', 'object'):
            act["r"] = round(info[0]); act["spots"] = [[A2U.get(z, z), x, y] for (z, x, y) in info[1]]
        if getattr(s, 'qs', None): act["qs"] = s.qs
        if s.target: act["target"] = s.target
        if steps and not legs and steps[-1]["zone"] == z and math.hypot(steps[-1]["x"] - x, steps[-1]["y"] - y) < 1.5 and tr < 20 \
                and steps[-1]["actions"][0]["k"] not in ("fly", "hearth", "fp"):
            steps[-1]["actions"].append(act); steps[-1]["t"] = tt; steps[-1]["level"] = L; steps[-1]["xpc"] = X
        else:
            steps.append({"zone": z, "map": A2U[z], "zoneName": ZONES[z][0], "x": round(x, 1), "y": round(y, 1),
                          "t": tt, "travel": tr, "level": L, "xpc": X, "actions": [act]})
    return steps, t, g


OUTSIDE = ("starts outside the planned zones", "turn-in outside the planned zones")


def run_phases(cfg):
    start = frame(*cfg['start']) + tuple(cfg['start'])
    log_ids = set(cfg['log'])
    completed = set(cfg['completed'])
    phases = cfg.get('phases') or [{'zones': cfg['zones']}]
    level, xpv, rested = cfg['level'], cfg['xp'], cfg.get('rested', 0)
    steps, all_q, skipped, t, g, ok, offset, rates, alts = [], [], {}, 0.0, 0, True, 0.0, [], []
    h0 = HEARTH['ready']
    phs = []
    for ph in phases:
        REST['pool'] = rested
        _TC.clear(); VIRTUAL.clear(); DUNGEON_QS.clear()
        route, sk, prereq = plan(level, xpv, start, log_ids, completed, cfg['race'], cfg['class'],
                                 ph['zones'], cfg['horizon_level'], ph.get('dungeon'))
        ph_start, ph_args = start, (level, xpv, prereq)
        pt, pg, pok, _ = simulate(route, start, level, xpv, prereq)
        end = LAST['end']
        ph_steps, _, _ = export_steps(route, start, level, xpv, prereq)
        for st in ph_steps: st['t'] += offset
        steps += ph_steps
        offset += pt; t += pt; g += pg; ok = ok and pok
        _r = REST['pool']; REST['pool'] = 0
        _t0, _g0, _, _ = simulate(route, start, level, xpv, prereq)
        REST['pool'] = _r
        rates.append(_g0 / max(_t0, 1))
        all_q += [s.q for s in route]
        for k, v in sk.items():
            if k not in skipped or skipped[k] in OUTSIDE: skipped[k] = v
        turned = {s.q for s in route if s.kind == 'turnin'}
        picked = {s.q for s in route if s.kind == 'pickup'}
        completed = completed | turned
        log_ids = (log_ids | picked) - turned
        level, xpv, rested, start = end['level'], end['xp'], end['rested'], end['cur']
        simulate(route, ph_start, *ph_args)
        phs.append((route, ph_start, ph_args, HEARTH['ready']))
        HEARTH['ready'] = max(0.0, LAST['h_ready'] - pt)
        if ALT['best']: alts.append(ALT['best'])
    for q in set(all_q): skipped.pop(q, None)
    HEARTH['ready'] = h0
    return dict(steps=steps, quests=sorted(set(all_q)), skipped=skipped, t=t, g=g, ok=ok, rates=rates, alts=alts, phases=phs)


if __name__ == "__main__":
    cfg = json.load(open(sys.argv[1]))
    RUN_SPEED = cfg.get('speed', RUN_SPEED)
    T_KILL = cfg.get('t_kill', T_KILL)
    T_NPC = cfg.get('t_npc', T_NPC)
    T_NAMED = cfg.get('t_named', T_NAMED)
    KILL_XP_BONUS = cfg.get('kill_xp_bonus', KILL_XP_BONUS)
    AMBIENT_KPM = cfg.get('ambient_kpm', AMBIENT_KPM)
    PRUNE = cfg.get('prune', PRUNE)
    ONLY.update(cfg.get('only_quests', []))
    ZONE_REENTRY = cfg.get('zone_reentry', ZONE_REENTRY)
    DISABLE = set(cfg.get('disable', []))
    PROGRESS.update({int(k): [tuple(x) for x in v] for k, v in (cfg.get('progress') or {}).items()})
    EARLY_XP = cfg.get('early_xp', EARLY_XP)
    INCIDENTAL_PER_MIN = cfg.get('incidental', INCIDENTAL_PER_MIN)
    if cfg.get('known_fps'):
        meas = {(int(a), int(b)): s for a, b, s in cfg.get('flight_times', [])}
        setup_flights(set(cfg['known_fps']), cfg.get('faction', 'Horde'), meas)
    h = cfg.get('hearth')
    if h:
        HEARTH['loc'] = frame(*h['loc']) + tuple(h['loc'])
        HEARTH['name'] = h.get('name', '')
        HEARTH['cd'] = h.get('cd', HEARTH['cd'])
        HEARTH['ready'] = h.get('ready_in', 0.0)
    # Pass 1: each zone group judged against its own average. The last group's rate is what an hour
    # spent anywhere earns once the good stuff is used up; pass 2 judges every quest against that.
    CUTOFF['rate'] = None
    res = run_phases(cfg)
    if cfg.get('global_cutoff', True):
        for _ in range(2):
            bar = res['rates'][-1]
            CUTOFF['rate'] = bar
            res = run_phases(cfg)
            if abs(res['rates'][-1] - bar) < 0.05 * bar: break
    notes = []
    for (dt, a, b) in res['alts']:
        notes.append(f"Close call: doing {a} -> {b} in the opposite order is only ~{dt / 60:.0f} min slower.")
    if FLIGHT['time'] and cfg.get('compare_flights', True):
        saved = dict(FLIGHT); FLIGHT.update(nodes={}, time={}, unknown=dict(FLIGHT['unknown']))
        _TC.clear(); _TM.clear(); _GN.clear()
        tn = 0.0
        for (rt, st0, args, hr) in res['phases']:
            HEARTH['ready'] = hr
            tn += simulate(rt, st0, *args)[0]
        FLIGHT.update(saved); _TC.clear(); _TM.clear(); _GN.clear()
        d = tn - res['t']
        if d > 60: notes.append(f"Flying where it helps saves ~{d / 60:.0f} min over riding everywhere.")
    json.dump(res['steps'], open(cfg.get('steps_out', 'steps.json'), 'w'))
    print(json.dumps({"lines": [], "total_sec": res['t'], "xp": res['g'], "feasible": res['ok'],
                      "cutoff_xph": (CUTOFF['rate'] or 0) * 3600, "notes": notes, "phase_xph": [r * 3600 for r in res['rates']],
                      "skipped": {str(k): v for k, v in res['skipped'].items()}, "quests": res['quests']}))
