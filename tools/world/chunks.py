"""Step 1a: group every quest an Undead Warlock can do (1-60) into zone chunks.

A chunk = one zone's quests for one level band. Quests picked up in one zone but worked in another
are "bridges" (breadcrumbs and carried quests): they count only if the path visits the pickup
zone before the work zone. Output: world/chunks.json
"""
import json, sys, collections
sys.path.insert(0, '/home/claude/planner')
import common as C
from common import Q, N, O, IT, aslist, pos, avail, starters, finishers

FACTION = C.FACTION
RACE, CLS = (77 if FACTION == 'A' else 16), 256     # Alliance: any Alliance race
MAPS = {int(k): v for k, v in json.load(open('/home/claude/planner/data/maps.json')).items()}
A2U = {int(k): v for k, v in json.load(open('/home/claude/planner/data/area2ui.json')).items()}


def geo(z):
    m = MAPS.get(A2U.get(z, -1))
    return bool(m and 'x0' in m and int(m.get('type', 0)) == 3)


def zname(z):
    m = MAPS.get(A2U.get(z, -1)); return m['name'] if m else str(z)


def spawn_zones(kind, eid):
    src = N if kind == 'npc' else O
    s = (src.get(str(eid)) or {}).get('spawns') or {}
    if isinstance(s, list): s = {str(i + 1): v for i, v in enumerate(s)}
    return {int(z): len(aslist(v)) for z, v in s.items() if v}


def friendly(nid):
    f = str((N.get(str(nid)) or {}).get('friendlyToFaction') or '')
    return f == '' or FACTION in f


def quest_zones(d):
    """(start zones, work zones with weights, finish zones, has instance work)"""
    npcs, objs, items = starters(d)
    start = collections.Counter()
    for x in npcs:
        if not friendly(x): return None
        start.update(spawn_zones('npc', x))
    for x in objs: start.update(spawn_zones('obj', x))
    work = collections.Counter(); inst = False
    objv = d.get('objectives') or {}
    for kind_idx in (1, 2, 3):
        for o in aslist(pos(objv, kind_idx)):
            if not o: continue
            eid = o[0]
            if kind_idx == 1: zs = spawn_zones('npc', eid)
            elif kind_idx == 2: zs = spawn_zones('obj', eid)
            else:
                it = IT.get(str(eid)) or {}
                zs = collections.Counter()
                for n in aslist(it.get('npcDrops'))[:40]: zs.update(spawn_zones('npc', n))
                for ob in aslist(it.get('objectDrops'))[:40]: zs.update(spawn_zones('obj', ob))
            for z, c in zs.items():
                if geo(z): work[z] += c
                else: inst = True
    fin = collections.Counter()
    fn, fo = finishers(d)
    for x in fn:
        if not friendly(x): return None
        fin.update(spawn_zones('npc', x))
    for x in fo: fin.update(spawn_zones('obj', x))
    return start, work, fin, inst


def mob_level(nid):
    n = N.get(str(nid)) or {}
    lo, hi = n.get('minLevel'), n.get('maxLevel') or n.get('minLevel')
    if not lo: return None
    if lo > 100: return 0                 # scales with the player
    return (lo + hi) / 2


def difficulty(d):
    """(toughest mob level you must fight or 0 = scales with you or None = no fighting,
    kills needed of that toughest mob)"""
    objv = d.get('objectives') or {}
    text = ' '.join(d.get('objectivesText') or [])
    worst, kills = None, 0
    def take(lv, k):
        nonlocal worst, kills
        if lv is None: return
        if worst is None or lv > worst: worst, kills = lv, k
        elif lv == worst: kills += k
    for o in aslist(pos(objv, 1)):
        if o and not (str((N.get(str(o[0])) or {}).get('friendlyToFaction') or '')
                .find(FACTION) >= 0):
            k = o[1] if len(o) > 1 and isinstance(o[1], int) else 0
            take(mob_level(o[0]), k or 1)
    for o in aslist(pos(objv, 3)):
        if not o: continue
        it = IT.get(str(o[0])) or {}
        drops = aslist(it.get('npcDrops'))
        if not drops or len(drops) > 12: continue        # drops from lots of things: not a real fight requirement
        lv = [mob_level(n) for n in drops]
        lv = [x for x in lv if x is not None]
        if lv:
            lv.sort()
            take(lv[len(lv) // 2], (o[1] if len(o) > 1 and isinstance(o[1], int) else 1) * 2)
    return worst, kills


def main():
    quests = {}
    drop = collections.Counter()
    for k, d in Q.items():
        qid = int(k)
        if not avail(d, RACE, CLS): drop['race/class'] += 1; continue
        if d.get('requiredSkill') or (d.get('specialFlags') or 0) & 1: drop['profession/repeatable'] += 1; continue
        nm = d.get('name', '')
        if any(s in nm for s in ('Camping 101', 'Darkmoon', 'Tickets', '[DEPRECATED]', 'zzOLD')): drop['event/old'] += 1; continue
        ql = d.get('questLevel') or 0
        if ql <= 0 or ql > 62: drop['level'] += 1; continue
        if (d.get('zoneOrSort') or 0) < 0 and d.get('requiredClasses'): pass   # class quests stay (opt-in later)
        z = quest_zones(d)
        if z is None: drop['alliance giver'] += 1; continue
        start, work, fin, inst = z
        sz = [s for s in start if geo(s)]
        fz = [f for f in fin if geo(f)]
        if not fz: drop['no open-world turn-in'] += 1; continue
        if inst and not work: drop['dungeon'] += 1; continue
        wz = work.most_common(1)[0][0] if work else (fz[0])
        s0 = max(sz, key=lambda s: start[s]) if sz else None
        if s0 is None and start: drop['starts in instance'] += 1; continue
        f0 = max(fz, key=lambda f: fin[f])
        dl, dk = difficulty(d)
        quests[qid] = dict(name=nm, level=ql, req=d.get('requiredLevel') or 1, start=s0, work=wz, finish=f0,
                           mob=(None if dl is None else round(dl, 1)), hardKills=dk,
                           item_start=(s0 is None), dungeon_part=inst,
                           pre=[int(p) for p in aslist(d.get('preQuestSingle'))],
                           preg=[int(p) for p in aslist(d.get('preQuestGroup'))],
                           cls=bool(d.get('requiredClasses')))
    # Level bands per work zone: split the sorted quest levels where there's a gap of 4+ or the band
    # would span more than 8 levels.
    byzone = collections.defaultdict(list)
    for q, v in quests.items():
        eff = v['mob'] if v['mob'] else v['level']          # how hard it is to do, not what the quest says
        v['eff'] = round(eff, 1)
        byzone[v['work']].append((eff, q))
    chunks = {}
    for z, lst in byzone.items():
        lst.sort()
        bands, cur = [], [lst[0]]
        for lv, q in lst[1:]:
            if lv - cur[-1][0] >= 3 or lv - cur[0][0] > 6:
                bands.append(cur); cur = []
            cur.append((lv, q))
        bands.append(cur)
        for b in bands:
            lo, hi = int(b[0][0]), int(round(b[-1][0]))
            cid = f"{z}:{lo}-{hi}"
            chunks[cid] = dict(id=cid, zone=z, zoneName=zname(z), lo=lo, hi=hi, quests=[q for _, q in b])
            for _, q in b: quests[q]['chunk'] = cid
    # Bridges: picked up in a different zone than where they're worked.
    bridges = []
    for q, v in quests.items():
        if v['start'] is not None and v['start'] != v['work']:
            bridges.append(dict(q=q, name=v['name'], frm=v['start'], to=v['work'], chunk=v['chunk'],
                                breadcrumb=(v['work'] == v['finish'] and v['start'] != v['finish'])))
    json.dump(dict(quests={str(k): v for k, v in quests.items()}, chunks=chunks, bridges=bridges),
              open(C.WORLD + '/chunks.json', 'w'))
    print('kept', len(quests), 'dropped', dict(drop))
    print('chunks', len(chunks), 'bridges', len(bridges))
    for c in sorted(chunks.values(), key=lambda c: c['lo']):
        print(f"  {c['zoneName']:22s} {c['lo']:2d}-{c['hi']:2d}  {len(c['quests']):3d} quests")


main()
