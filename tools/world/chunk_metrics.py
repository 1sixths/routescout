"""Step 1b: plan each chunk on its own with the existing zone planner and record time, XP per quest,
entry and exit points. Output: world/chunk_metrics.json"""
import json, sys, os, math, time, multiprocessing as mp
sys.path.insert(0, '/home/claude/planner'); os.chdir('/home/claude/planner')
sys.argv = ['planner']
import planner as P
import common as C
_nl = P.npc_level
def _capped(nid):
    v = _nl(nid)
    return None if (v is None or v > 100) else v      # 9999 = scales with the player
P.npc_level = _capped

W = json.load(open(C.WORLD + '/chunks.json'))
QS, CH = W['quests'], W['chunks']
ALLIANCE = {'Ironforge', 'Stormwind City', 'Darnassus', 'Elwynn Forest', 'Dun Morogh', 'Teldrassil',
            'Westfall', 'Loch Modan', 'Darkshore', 'Redridge Mountains', 'Wetlands', 'Duskwood'}
HORDE = {'Orgrimmar', 'Undercity', 'Thunder Bluff', 'Durotar', 'Mulgore', 'Tirisfal Glades', 'Silverpine Forest'}
OTHER = HORDE if C.FACTION == 'A' else ALLIANCE
# every zone gets planned if it has quests from your faction's givers (Forever adds Horde quests to
# 'Alliance' zones like Duskwood); only the other faction's capital cities stay out
CITY = {'Orgrimmar', 'Undercity', 'Thunder Bluff'} if C.FACTION == 'A' else {'Ironforge', 'Stormwind City', 'Darnassus'}
RACE = 77 if C.FACTION == 'A' else 16


def pace(level):
    speed = 6.8 if level < 40 else 10.7          # no mount before 40 (measured: Hullyboe 6.8, Skum 10.7)
    t_kill = 20 + max(0, level - 14) * 0.43      # Hullyboe ~20 s at 14, Skum ~33 s at 44
    return speed, t_kill


def run(cid):
    c = CH[cid]
    lvl = c['lo']
    P.RUN_SPEED, P.T_KILL = pace(lvl)
    P.T_NPC, P.T_NAMED, P.AMBIENT_KPM, P.KILL_XP_BONUS = 30, 150, 0.15, 0.0
    P.PRUNE = 0.6; P.ZONE_REENTRY = 0; P.CUTOFF['rate'] = None
    P.ONLY.clear(); P.ONLY.update(int(q) for q in c['quests'])
    P._TC.clear(); P.VIRTUAL.clear(); P.DUNGEON_QS.clear(); P.REST['pool'] = 0
    P.HEARTH['loc'] = None
    P.END['loc'] = None
    z = c['zone']
    # Every zone this chunk's quests start, are worked or end in (same continent), so quests that
    # turn in next door aren't dropped.
    cont = P.frame(z, 50, 50)[0]
    zones = [z]
    for q in c['quests']:
        v = QS[str(q)]
        for zz in (v['start'], v['finish']):
            if zz and zz not in zones and P.has_geo(zz) and P.frame(zz, 50, 50)[0] == cont: zones.append(zz)
    # Start at the chunk's first pickup if it has one in this zone, else the zone centre.
    st = None
    for q in c['quests']:
        v = QS[str(q)]
        if v['start'] == z:
            npcs, objs, _ = P.starters(P.Q[str(q)])
            for n in npcs:
                p = P.pts('npc', n, [z])
                if p: st = p[0]; break
        if st: break
    if st is None:
        st = P.frame(z, 50, 50) + (z, 50, 50)
    carried = [int(q) for q in c['quests'] if QS[str(q)]['start'] not in zones]
    completed = set(int(k) for k in QS if int(k) not in P.ONLY)
    try:
        # Run 1 (usual pruning) says which quests are slower than this zone's average; run 2 keeps
        # everything, so those come out as optional extras the addon can still choose.
        P.PRUNE = 0.6
        _, sk1, _ = P.plan(lvl, 0, st, carried, completed, RACE, 256, zones, c['hi'] + 2)
        extras = sorted(int(q) for q, v in sk1.items() if str(v).startswith('not worth') or 'which was cut' in str(v))
        P.PRUNE = 0.0
        P.BUYREQ.clear()
        route, sk, prereq = P.plan(lvl, 0, st, carried, completed, RACE, 256, zones, c['hi'] + 2)
        P.PRUNE = 0.6
        t, g, ok, tl = P.simulate(route, st, lvl, 0, prereq, detail=True)
    except Exception as e:
        return cid, dict(error=str(e))
    per = {}
    for (tt, tr, L, X, s, loc) in tl:
        if s.q <= 0: continue
        d = per.setdefault(s.q, dict(t=0.0, tt=0.0, tw=0.0))
        d['t'] += tr; d['tt'] += tr
    # work time per quest from the stops (at an even level: the map scales it for mob vs your level)
    for s in route:
        if s.q > 0:
            d = per.setdefault(s.q, dict(t=0.0, tt=0.0, tw=0.0))
            d['t'] += s.work; d['tw'] += s.work
    for q in per:
        per[q]['qxp_at'] = P.quest_xp(q, lvl)
    # The section's guide steps (same format the in-game guide uses), grouped by area.
    steps, _, _ = P.export_steps(route, st, lvl, 0, prereq)
    U2A = {}
    for area, ui in P.A2U.items(): U2A.setdefault(ui, area)
    merged = []
    for s_ in steps:
        for a in s_['actions']:
            a.setdefault('map', s_['map']); a.setdefault('x', s_['x']); a.setdefault('y', s_['y'])
            if a.get('spots'): a['spots'] = a['spots'][:4]
        w = P.frame(U2A[s_['map']], s_['x'], s_['y'])
        gm = merged[-1] if merged else None
        if gm and gm['_w'][0] == w[0] and math.hypot(gm['_w'][1] - w[1], gm['_w'][2] - w[2]) <= 250:
            gm['actions'] += s_['actions']; gm['t'] = s_['t']
        else:
            s2 = {k: s_[k] for k in ('map', 'zoneName', 'x', 'y', 't', 'actions')}; s2['_w'] = w
            merged.append(s2)
    for gm in merged: gm.pop('_w', None)
    first = tl[0][5] if tl else st
    last = tl[-1][5] if tl else st
    return cid, dict(t=t, xp=g, ok=ok, n=len(per), steps=merged, quests={str(k): v for k, v in per.items()},
                     skipped={str(k): v for k, v in sk.items()},
                     extra=extras, buy={str(k): v for k, v in P.BUYREQ.items() if k in per},
                     entry=[first[3], round(first[4], 1), round(first[5], 1)],
                     exit=[last[3], round(last[4], 1), round(last[5], 1)])


if __name__ == '__main__':
    ids = [cid for cid, c in CH.items() if c['zoneName'] not in CITY and len(c['quests']) >= 3]
    if os.environ.get('ONLY_PROTO'):
        keep = {c['id'] for c in json.load(open('/home/claude/proto/data.json'))['chunks']}
        ids = [i for i in ids if i in keep]
    print(len(ids), 'chunks to plan', flush=True)
    t0 = time.time()
    out = {}
    with mp.Pool(min(8, os.cpu_count() or 2)) as pool:
        for cid, res in pool.imap_unordered(run, ids):
            out[cid] = res
            if len(out) % 10 == 0: print(len(out), round(time.time() - t0), flush=True)
    json.dump(out, open(os.environ.get('OUT', C.WORLD + '/chunk_metrics.json'), 'w'))
    bad = [k for k, v in out.items() if 'error' in v]
    print('done', len(out), 'errors', len(bad), bad[:5], round(time.time() - t0), 's')
