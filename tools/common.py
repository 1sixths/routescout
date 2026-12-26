import json, re, os
FACTION = os.environ.get('RS_FACTION', 'H')            # 'H' = Horde, 'A' = Alliance
FNAME = 'Alliance' if FACTION == 'A' else 'Horde'
WORLD = '/home/claude/planner/world' + ('_A' if FACTION == 'A' else '')
os.makedirs(WORLD, exist_ok=True)
D = '/home/claude/planner/data/'
Q = json.load(open(D+'quests.json')); N = json.load(open(D+'npcs.json'))
O = json.load(open(D+'objects.json')); IT = json.load(open(D+'items.json'))
XP = {}
for fn in ['xpDB-classic.lua', 'xpDB-traces.lua']:
    for m in re.finditer(r'\[(\d+)\] = \{(\d+), (\d+)\}', open('/home/claude/qdb/QuestieDB/support/Forever/QuestXP/'+fn).read()):
        XP[int(m[1])] = (int(m[2]), int(m[3]))

def pos(v, i):
    """1-based positional read from a Lua array decoded as list or sparse dict."""
    if v is None: return None
    if isinstance(v, list): return v[i-1] if len(v) >= i else None
    return v.get(str(i))

def aslist(v):
    if v is None: return []
    if isinstance(v, list): return v
    return [v[k] for k in sorted(v, key=int)]

TAUREN, HUNTER = 32, 4
def avail(d, race=TAUREN, cls=HUNTER):
    r = (d.get('requiredRaces') or 0) & 0xFFFFFFFF; c = d.get('requiredClasses') or 0
    return (r == 0 or r & race) and (c == 0 or c & cls)

def starters(d):
    sb = d.get('startedBy')
    return aslist(pos(sb, 1)), aslist(pos(sb, 2)), aslist(pos(sb, 3))
def finishers(d):
    fb = d.get('finishedBy')
    return aslist(pos(fb, 1)), aslist(pos(fb, 2))

def spawns(kind, eid, zone):
    src = N if kind == 'npc' else O
    s = (src.get(str(eid)) or {}).get('spawns') or {}
    if isinstance(s, list): s = {str(i+1): v for i, v in enumerate(s)}
    return [tuple(p) for p in aslist(s.get(str(zone))) if p and len(p) >= 2 and p[0] is not None and p[0] >= 0]
