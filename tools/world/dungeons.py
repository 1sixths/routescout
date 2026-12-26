"""Dungeons as options for the path planner: for each 5-player dungeon, its quests for your faction
(objectives inside the dungeon, or started inside it), where each is picked up and turned in, the
entrance, and its level range. Output: <WORLD>/dungeons.json
"""
import json, re, sys, collections
sys.path.insert(0, '/home/claude/planner')
import common as C
from common import Q, N, O, IT, aslist, pos, avail, starters, finishers

MAPS = {int(k): v for k, v in json.load(open('/home/claude/planner/data/maps.json')).items()}
A2U = {int(k): v for k, v in json.load(open('/home/claude/planner/data/area2ui.json')).items()}
RACE, CLS = (77 if C.FACTION == 'A' else 16), 256
NOT_DUNGEON = re.compile(r"Molten Core|Onyxia|Blackwing|Zul'Gurub|Ahn'Qiraj|Naxxramas|Alterac Valley|Arathi Basin|"
                         r"Warsong|Deeprun Tram|Hall of Legends|Champions' Hall|Darkmoon|Brawl|Molten Front")


def geo(z):
    m = MAPS.get(A2U.get(z, -1))
    return bool(m and 'x0' in m and int(m.get('type', 0)) == 3)


CURF = C.FACTION        # faction whose friendliness friendly() tests (scan() switches it for the other faction)


def friendly(nid):
    f = str((N.get(str(nid)) or {}).get('friendlyToFaction') or '')
    return f == '' or CURF in f


def spawns(kind, eid):
    src = N if kind == 'npc' else O
    s = (src.get(str(eid)) or {}).get('spawns') or {}
    if isinstance(s, list): s = {str(i + 1): v for i, v in enumerate(s)}
    return {int(z): [p for p in aslist(v) if p and len(p) >= 2 and p[0] is not None and p[0] >= 0] for z, v in s.items() if v}


# Dungeon list (QuestieDB's Forever data: name, other area ids, entrance).
src = open('/home/claude/qdb/QuestieDB/support/Forever/Zones/dungeons.lua').read()
src = src[:src.index('if Expansions.Current')]
DUN = {}
RAID_AREAS = set()      # raids, battlegrounds and other places that aren't 5-player dungeons
for m in re.finditer(r'\[(\d+)\]\s*=\s*\{"([^"]+)",(nil|\{[\d,\s]*\}),(\d+),\{\{(\d+),\s*([\d.]+),\s*([\d.]+)\}', src):
    aid, name, alts, parent, z, x, y = m.groups()
    ids = {int(aid)} | ({int(a) for a in re.findall(r'\d+', alts)} if alts != 'nil' else set())
    if NOT_DUNGEON.search(name):
        RAID_AREAS |= ids
        continue
    key = name
    d = DUN.setdefault(key, dict(name=name, ids=set(), entrance=None))
    d['ids'] |= ids
    if d['entrance'] is None and A2U.get(int(z)):
        d['entrance'] = [A2U[int(z)], float(x), float(y)]
BYAREA = {a: k for k, d in DUN.items() for a in d['ids']}


def first_pos(kind, ids):
    for x in ids:
        if kind == 'npc' and not friendly(x): continue
        for z, pts in spawns(kind, x).items():
            if geo(z) and pts and A2U.get(z):
                return [A2U[z], round(pts[0][0], 1), round(pts[0][1], 1)]
    return None


def place_of(kind, eid):
    """The dungeon (name), or 'RAID', that most of an NPC's / object's spawn points are in, else None."""
    zs = spawns(kind, eid)
    w = {z: max(len(p), 1) for z, p in zs.items()}     # spawns known only as [-1,-1] still count once
    n = sum(w.values())
    if not n: return None
    cnt = collections.Counter()
    for z, c_ in w.items():
        if z in BYAREA: cnt[BYAREA[z]] += c_
        elif z in RAID_AREAS: cnt['RAID'] += c_
    if not cnt: return None
    k, c = cnt.most_common(1)[0]
    return k if c * 2 >= n else None


def item_place(item_id):
    """Where an item drops: the dungeon (or 'RAID') that at least half of the NPCs / objects it drops from
    (those with known spawns) are in. Items that drop all over the world have no place."""
    it = IT.get(str(item_id)) or {}
    srcs = [('npc', n) for n in aslist(it.get('npcDrops'))] + [('obj', o) for o in aslist(it.get('objectDrops'))]
    cnt = collections.Counter(); total = 0
    for kind, e in srcs:
        if not spawns(kind, e): continue
        total += 1
        pl = place_of(kind, e)
        if pl: cnt[pl] += 1
    if not total or not cnt: return None
    k, c = cnt.most_common(1)[0]
    return k if c * 2 >= total else None


def scan(race, fac):
    """The dungeon quests available to `race` (faction `fac`): name -> dict(quests=[...])."""
    global CURF
    CURF = fac
    out = collections.defaultdict(lambda: dict(quests=[]))
    for k, d in Q.items():
        if not avail(d, race, CLS): continue
        if d.get('requiredSkill') or (d.get('specialFlags') or 0) & 1: continue
        ql = d.get('questLevel') or 0
        if ql <= 0 or ql > 62: continue
        npcs, objs, items = starters(d)
        if any(not friendly(x) for x in npcs): continue
        # where is the work? (objectives whose NPCs / objects, or the NPCs / objects dropping the objective
        # items, spawn inside a dungeon's area ids; failing that the quest's own zone is the dungeon)
        inside = collections.Counter()
        objv = d.get('objectives') or {}
        for kind_idx in (1, 2, 3):
            for o in aslist(pos(objv, kind_idx)):
                if not o: continue
                if kind_idx == 3: pl = item_place(o[0])
                else: pl = place_of('npc' if kind_idx == 1 else 'obj', o[0])
                if pl: inside[pl] += 1
        raid = inside.pop('RAID', 0)
        zs_ = d.get('zoneOrSort')
        if not inside and not raid:
            if zs_ in BYAREA: inside[BYAREA[zs_]] += 1      # Questie files the quest under the dungeon itself
            elif zs_ in RAID_AREAS: continue
        if raid and raid >= max(inside.values() or [0]): continue    # raid-only (or battleground)
        starts_in = None
        for x in npcs:
            for z in spawns('npc', x):
                if z in BYAREA: starts_in = BYAREA[z]
        for x in items:
            it = IT.get(str(x)) or {}
            for n in aslist(it.get('npcDrops'))[:40]:
                for z in spawns('npc', n):
                    if z in BYAREA: starts_in = starts_in or BYAREA[z]
        dun = inside.most_common(1)[0][0] if inside else starts_in
        if not dun: continue
        fn, fo = finishers(d)
        pick = None if starts_in == dun else first_pos('npc', npcs) or first_pos('obj', objs)
        turn = first_pos('npc', fn) or first_pos('obj', fo)
        if pick is None and starts_in != dun: continue          # can't tell where to get it
        if turn is None: continue                               # turned in inside / unknown: skip
        out[dun]['quests'].append(dict(q=int(k), name=d.get('name'), level=ql, req=d.get('requiredLevel') or 1,
                                       xp=C.XP.get(k) if hasattr(C, 'XP') and isinstance(C.XP, dict) else None,
                                       pick=pick, turn=turn, inside=(starts_in == dun),
                                       pre=[int(p) for p in aslist(d.get('preQuestSingle'))],
                                       preg=[int(p) for p in aslist(d.get('preQuestGroup'))]))
    CURF = C.FACTION
    return out


out = scan(RACE, C.FACTION)
OTHER = scan(77 if C.FACTION == 'H' else 16, 'A' if C.FACTION == 'H' else 'H')   # only for fallback level estimates
def finalize(out):
    res = {}
    for name, v in out.items():
        qs = v['quests']
        if len(qs) < 2 or not DUN[name]['entrance']: continue
        lv = sorted(q['level'] for q in qs)
        hi = lv[(3 * len(lv)) // 4]
        qs = [q for q in qs if q['level'] <= hi + 8]          # way above the dungeon: not for the people running it
        if len(qs) < 2: continue
        lv = sorted(q['level'] for q in qs)
        lo, hi = lv[len(lv) // 4], lv[(3 * len(lv)) // 4]
        if hi > 60: continue
        res[name] = dict(name=name, entrance=DUN[name]['entrance'], lo=lo, hi=hi, quests=qs)
    return res


res = finalize(out)
OTHER_RES = finalize(OTHER)         # dungeons with quests for the other faction


# ---- Monster levels, final boss, elite max; faction-less dungeons -----------------------------------------
import math
FOREVER_ONLY = {"The Hall of Thanes", "Ruins of Lordaeron", "Excavation Site: Wetlands", "City of Dalaran", "The Drowned City",
                "Krol'dok Stronghold", "Alcaz Prison", "Blackmaw Hold", "The Shaper's Terrace"}
KNOWN_BOSS = {"Ragefire Chasm": "Taragaman the Hungerer", "The Deadmines": "Edwin VanCleef", "Wailing Caverns": "Mutanus the Devourer",
              "Shadowfang Keep": "Archmage Arugal", "Blackfathom Deeps": "Aku'mai", "The Stockade": "Bazil Thredd",
              "Gnomeregan": "Mekgineer Thermaplugg", "Razorfen Kraul": "Charlga Razorflank", "Scarlet Monastery": "High Inquisitor Whitemane",
              "Razorfen Downs": "Amnennar the Coldbringer", "Uldaman": "Archaedas", "Zul'Farrak": "Chief Ukorz Sandscalp",
              "Maraudon": "Princess Theradras", "The Temple of Atal'Hakkar": "Shade of Eranikus", "Blackrock Depths": "Emperor Dagran Thaurissan",
              "Blackrock Spire": "General Drakkisath", "Scholomance": "Darkmaster Gandling", "Stratholme": "Baron Rivendare",
              "Dire Maul": "King Gordok"}
# Entrances inside the other faction's capital (ui map ids: Stormwind 1453, Orgrimmar 1454, Ironforge 1455, Thunder Bluff 1456,
# Darnassus 1457, Undercity 1458): that faction can't walk in.
ENEMY_CAPITAL = {'H': {1453: 'Stormwind City', 1455: 'Ironforge', 1457: 'Darnassus'},
                 'A': {1454: 'Orgrimmar', 1458: 'Undercity', 1456: 'Thunder Bluff'}}
MIN_LEVELLED = 5        # fewer NPCs with a known level than this: estimate the range from the quests instead


def raw_spawn_count(v, ids):
    """Spawn points (a placeholder [-1,-1] counts as one) of an NPC inside the area ids; an NPC with no spawn data at all
    counts once if its zoneID is one of the ids."""
    sp = v.get('spawns')
    if isinstance(sp, list): sp = {str(i + 1): p for i, p in enumerate(sp)}
    if sp:
        return sum(max(len(p), 1) for z, p in sp.items() if p and int(z) in ids)
    return 1 if v.get('zoneID') in ids else 0


def lvl(v, key='maxLevel'):
    """NPC level, or None when unknown (missing, or the 9999 placeholder)."""
    x = v.get(key)
    if x is None and key == 'maxLevel': x = v.get('minLevel')
    return x if x is not None and 0 < x < 100 else None


def hostile_to(v, fac):
    return fac not in str(v.get('friendlyToFaction') or '')


def pctl(vals, p, hi=False):
    vals = sorted(vals)
    n = len(vals)
    return vals[min(n - 1, math.ceil(p * n) - 1)] if hi else vals[min(n - 1, int(p * n))]


# objective kill targets -> highest level of a quest (any faction) that asks to kill them
OBJ_LVL, OBJ_CNT = {}, collections.Counter()
for k_, d_ in Q.items():
    for o_ in aslist(pos(d_.get('objectives') or {}, 1)):
        if o_ and o_[0] is not None:
            OBJ_LVL[o_[0]] = max(OBJ_LVL.get(o_[0], 0), d_.get('questLevel') or 0)
            OBJ_CNT[o_[0]] += 1


def quest_levels(name):
    """Quest levels of the dungeon for both factions (trimmed like the lo/hi above), as a stand-in for monster levels."""
    out_l = []
    for src_ in (out, OTHER):
        qs_ = (src_.get(name) or {}).get('quests') or []
        if not qs_: continue
        lv_ = sorted(q['level'] for q in qs_)
        h_ = lv_[(3 * len(lv_)) // 4]
        out_l += [q['level'] for q in qs_ if q['level'] <= h_ + 8]
    return out_l


def meta_for(name):
    ids = DUN[name]['ids']
    rows = []
    for nid, v in N.items():
        if not v.get('name'): continue
        w = raw_spawn_count(v, ids)
        if w: rows.append((int(nid), v, w))
    if not rows: return None, 'no NPC spawn data in its area ids'
    mob = [(nid, v, w) for nid, v, w in rows if hostile_to(v, C.FACTION) and lvl(v, 'minLevel') is not None]
    info = {}
    if len(mob) >= MIN_LEVELLED:
        lows = [v['minLevel'] for nid, v, w in mob for _ in range(w)]
        highs = [lvl(v) for nid, v, w in mob for _ in range(w)]
        mlo, mhi = pctl(lows, .05), pctl(highs, .95, True)
        els = [lvl(v) for nid, v, w in mob if (v.get('rank') or 0) in (1, 2, 3)]
        emax = max(els) if els else mhi
        info['basis'] = 'npc'
    else:
        ql = quest_levels(name)
        if not ql: return None, 'no NPC levels and no quests to estimate from'
        mlo, mhi = pctl(ql, .05), pctl(ql, .95, True)
        emax = mhi
        info['basis'] = 'quests (%d NPCs with levels)' % len(mob)
    info.update(mlo=mlo, mhi=mhi, emax=emax)
    # final boss
    want = KNOWN_BOSS.get(name)
    boss = None
    if want:
        cand = [(nid, v, w) for nid, v, w in rows if v['name'] == want]
        if not cand: cand = [(int(nid), v, 1) for nid, v in N.items() if v.get('name') == want]
        if cand:
            nid, v, w = max(cand, key=lambda t: (lvl(t[1]) or 0, t[2]))
            boss = dict(id=nid, name=v['name'], lvl=lvl(v) or mhi, guess=False)
    if boss is None:
        pool = [(nid, v, w) for nid, v, w in rows if (v.get('rank') or 0) >= 1 and not v.get('friendlyToFaction')] or \
               [(nid, v, w) for nid, v, w in rows if (v.get('rank') or 0) >= 1]
        # rank 3 (boss) first, then the highest known level, then the kill target of the highest-level quest, rare-elites last
        first = collections.Counter(v['name'].split()[0] for nid, v, w in rows)
        # rank 3 (boss) first; then kill target of the highest-level quest; then a distinctively named NPC (its first word isn't shared
        # with other NPCs here) with a title ("X the Y"), then highest known level, rare-elites (rank 2) last, then lowest id
        pool.sort(key=lambda t: (t[1].get('rank') == 3, OBJ_LVL.get(t[0], 0), first[t[1]['name'].split()[0]] == 1, ' the ' in t[1]['name'], lvl(t[1]) or 0,
                                 t[1].get('rank') != 2, OBJ_CNT.get(t[0], 0), -t[0]), reverse=True)
        if pool:
            nid, v, w = pool[0]
            boss = dict(id=nid, name=v['name'], lvl=lvl(v) or mhi, guess=True)
            info['pick'] = 'rank %s, kill-objective of quest lvl %s, NPC level known: %s, of %d candidates' % (v.get('rank'), OBJ_LVL.get(nid), lvl(v) is not None, len(pool))
    info['boss'] = boss
    return info, None


notes = []
META = {}
for name in sorted(DUN):
    if name not in res and name not in OTHER_RES:
        if name in FOREVER_ONLY: notes.append(f"SKIP {name}: no quests for either faction; {meta_for(name)[1] or 'ok'}")
        continue
    info, why = meta_for(name)
    if info is None:
        notes.append(f"SKIP {name}: {why}"); continue
    META[name] = info
EC = ENEMY_CAPITAL[C.FACTION]
for name in list(res):
    if name not in META: notes.append(f"NO META {name}"); continue
    if DUN[name]['entrance'][0] in EC:
        notes.append(f"EXCLUDE {name}: has quests but entrance is inside {EC[DUN[name]['entrance'][0]]}"); del res[name]; continue
    m = META[name]
    res[name].update(mlo=m['mlo'], mhi=m['mhi'], boss=m['boss'], emax=m['emax'])
for name, m in META.items():
    if name in res or name not in OTHER_RES: continue
    ent = DUN[name]['entrance']
    if not ent:
        notes.append(f"EXCLUDE {name}: no entrance map position"); continue
    if ent[0] in EC:
        notes.append(f"EXCLUDE {name}: entrance inside {EC[ent[0]]} (enemy capital)"); continue
    res[name] = dict(name=name, entrance=ent, lo=m['mlo'], hi=m['mhi'], quests=[], faction_less=True,
                     mlo=m['mlo'], mhi=m['mhi'], boss=m['boss'], emax=m['emax'])
    notes.append(f"ADD {name}: no quests for this faction, entrance map {ent[0]} outside the enemy capitals")
json.dump(res, open(C.WORLD + '/dungeons.json', 'w'), indent=0)
for n, v in sorted(res.items(), key=lambda kv: kv[1]['lo']):
    b = v['boss']
    print(f"{n:28s} {v['lo']:2d}-{v['hi']:2d}  {len(v['quests']):2d} quests  ({sum(1 for q in v['quests'] if q['inside'])} start inside)"
          f"  mob {v['mlo']}-{v['mhi']} emax {v['emax']}  boss {b and (b['name'], b['id'], b['lvl'], b['guess'])}  [{META[n]['basis']}]"
          + ('  FACTIONLESS' if v.get('faction_less') else ''))
print('\n'.join(notes))
