"""Write RouteScout_World.lua (sections, quests, travel) and RouteScout_Sections.lua (each section's
guide steps) for the addon, from the map prototype's data and the per-section planning run."""
import json, sys, os, re
sys.path.insert(0, '/home/claude/planner'); os.chdir('/home/claude/planner')
sys.argv = ['x']
import planner as P
import common as C
A = C.FACTION == 'A'
SUF = 'Alliance' if A else ''

D = json.load(open(C.WORLD + '/proto_full.json' if A else '/home/claude/proto/data.json'))
SEC = json.load(open(C.WORLD + ('/chunk_metrics.json' if A else '/section_steps.json')))
MET = json.load(open(C.WORLD + '/chunk_metrics.json'))
IDENT = re.compile(r'^[A-Za-z_][A-Za-z0-9_]*$')


def lua(v):
    if v is None: return 'nil'
    if isinstance(v, bool): return 'true' if v else 'false'
    if isinstance(v, int): return str(v)
    if isinstance(v, float): return ('%.3f' % v).rstrip('0').rstrip('.') if v != int(v) else str(int(v))
    if isinstance(v, str): return '"' + v.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'
    if isinstance(v, (list, tuple)): return '{' + ','.join(lua(x) for x in v) + '}'
    if isinstance(v, dict):
        out = []
        for k, x in v.items():
            if isinstance(k, int) or (isinstance(k, str) and k.lstrip('-').isdigit()):
                out.append('[%s]=%s' % (int(k), lua(x)))
            elif IDENT.match(k): out.append('%s=%s' % (k, lua(x)))
            else: out.append('[%s]=%s' % (lua(k), lua(x)))
        return '{' + ','.join(out) + '}'
    raise TypeError(type(v))


def ui_of(area): return P.A2U.get(int(area))


chunks = []
for c in D['chunks']:
    m = MET.get(c['id']) or {}
    en, ex = m.get('entry'), m.get('exit')
    if not en or c['id'] not in SEC or 'error' in SEC[c['id']]: continue
    chunks.append(dict(id=c['id'], z=c['z'], name=c['name'], lo=c['lo'], hi=c['hi'], kr=c['kr'], mob=c['mob'],
                       e=c['e'], x=c['x'], eu=[ui_of(en[0]), en[1], en[2]], xu=[ui_of(ex[0]), ex[1], ex[2]], q=c['q']))
keep = {c['id'] for c in chunks}
T = D['travel']
ids = T['ids']
# flight masters with map positions
legs = P.MZ.flight_legs()
horde = {i for i, j, s in legs} | {j for i, j, s in legs}
P.setup_flights(horde, C.FNAME)
fps = []
for f in T['fps']:
    pt = P.FLIGHT['nodes'][f['id']]
    fps.append(dict(id=f['id'], name=f['name'], z=f['z'], ui=ui_of(pt[3]), x=pt[4], y=pt[5]))
def table(src):
    return {k: v for k, v in src.items() if not k.startswith('start')}
travel = dict(ids=ids, fps=fps, legs=T['legs'], over=T['over'],
              g7=table(T['g7.0']), g10=table(T['g10.7']), to7=table(T['to7.0']), to10=table(T['to10.7']),
              from7=T['from7.0'], from10=T['from10.7'],
              via7=table(T['via7.0']), via10=table(T['via10.7']), transports=T['transports'])
# Flight masters within 250 yd of a section's planned stops: you pass them anyway, so the
# planner assumes you pick those up (and only those).
import math as _m
def wpt(ui, x, y):
    m = P.MAPS.get(int(ui))
    if not m or 'x0' not in m: return None
    return (int(m['cont']), float(m['x0']) + y / 100 * (float(m['x1']) - float(m['x0'])),
            float(m['y0']) + x / 100 * (float(m['y1']) - float(m['y0'])))
fpw = [(f['id'], wpt(f['ui'], f['x'], f['y'])) for f in fps]
pts_of = {}
for c in chunks:
    pts = []
    for s in SEC[c['id']]['steps']:
        for a in s['actions']:
            w = wpt(a.get('map', s['map']), a.get('x', s['x']), a.get('y', s['y']))
            if w: pts.append(w)
    pts_of[c['id']] = pts
    near = []
    for fid, w in fpw:
        if w and any(p[0] == w[0] and _m.hypot(p[1] - w[1], p[2] - w[2]) <= 250 for p in pts): near.append(fid)
    c['fpn'] = near
# Quests started by a dropped item: which mobs drop it, how often, and which sections kill those
# mobs anyway (so the guide can say "keep an eye out", and the plan counts the expected XP).
from common import aslist as _al, pos as _pos
QSRC = json.load(open(C.WORLD + '/chunks.json'))['quests']
def npc_name(i): return (P.N.get(str(i)) or {}).get('name') or ''
watch_count = 0
for c in chunks:
    targets = set()
    pts = []
    for s in SEC[c['id']]['steps']:
        for a in s['actions']:
            if a.get('k') == 'kill' and a.get('target'): targets.add(a['target'].lower())
            w = wpt(a.get('map', s['map']), a.get('x', s['x']), a.get('y', s['y']))
            if w: pts.append(w)
    kills_of = {}
    for s in SEC[c['id']]['steps']:
        for a in s['actions']:
            if a.get('k') == 'kill' and a.get('target'): kills_of[a['target'].lower()] = kills_of.get(a['target'].lower(), 0) + (a.get('n') or 1)
    c['watch'] = []
for qk, meta in QSRC.items():
    if meta.get('start') is not None: continue
    d = P.Q.get(qk) or {}
    items = _al(_pos(d.get('startedBy') or [], 3))
    if not items: continue
    item = items[0]
    it = P.IT.get(str(item)) or {}
    srcs = [int(x) for x in _al(it.get('npcDrops'))][:12]
    if not srcs: continue
    # Drop rates: your own measured loot first, then Wowhead's table, else a rule of thumb:
    # a named mob with one or two spawns nearly always drops it; ordinary mobs about 3%.
    def guess(n):
        m = P.measured_drop(int(item), n)
        if m is not None: return m
        r = (P.DROP.get(int(item)) or {}).get(n)
        if r: return r
        sp = (P.N.get(str(n)) or {}).get('spawns') or {}
        cnt = sum(len(_al(v)) for v in sp.values()) if isinstance(sp, dict) else 0
        return 0.9 if (len(srcs) == 1 and cnt <= 2) else 0.03
    rates = {n: guess(n) for n in srcs}
    # the quest's own section entry (for XP base and time)
    base = P.XP.get(int(qk)); base = base[1] if base else 80 * (meta['level'] or 1)
    follow = [k for k, v in QSRC.items() if int(qk) in (v.get('pre') or []) + (v.get('preg') or [])]
    fxp = sum((P.XP.get(int(k)) or (0, 80 * (QSRC[k]['level'] or 1)))[1] for k in follow)
    for c in chunks:
        if c['lo'] > meta['level'] + 3 or c['hi'] < meta['level'] - 4: continue
        k = 0
        names = []
        for n in srcs:
            nm = npc_name(n).lower()
            kk = 0
            # killed for an objective here
            for s in SEC[c['id']]['steps']:
                for a in s['actions']:
                    if a.get('k') == 'kill' and (a.get('target') or '').lower() == nm: kk += (a.get('n') or 1)
            # or living right where you quest (a few die on the way)
            if kk == 0:
                sp = (P.N.get(str(n)) or {}).get('spawns') or {}
                near = False
                for z, lst in (sp.items() if isinstance(sp, dict) else []):
                    ui = P.A2U.get(int(z))
                    for xy in _al(lst)[:30]:
                        w = wpt(ui, xy[0], xy[1]) if ui else None
                        if w and any(pp[0] == w[0] and _m.hypot(pp[1] - w[1], pp[2] - w[2]) <= 150 for pp in pts_of[c['id']]): near = True; break
                    if near: break
                if near: kk = 3
            if kk:
                k += kk; names.append((npc_name(n), rates.get(n) or 0.05))
        if not k: continue
        p_ = sum(r for _, r in names) / len(names)
        pdrop = 1 - (1 - p_) ** k
        if pdrop < 0.02: continue
        c['watch'].append(dict(q=int(qk), item=it.get('name') or 'item', quest=meta['name'], mobs=[nm for nm, _ in names],
                               rate=round(p_, 3), k=k, p=round(pdrop, 3), base=base, fxp=fxp, ql=meta['level'], req=meta['req'],
                               t=round(((MET.get(meta.get('chunk'), {}) or {}).get('quests', {}).get(qk, {}) or {}).get('t', 300))))
        watch_count += 1
print('item-quest watches', watch_count)
# Elite quests: an objective whose mob (as the section plans it) is elite needs a group, or a lot
# longer solo. Flag them (12th field of each quest entry, and el=1 on the action).
import re as _re
BYNAME = {}
for _k, _n in P.N.items():
    if not _n.get('name'): continue
    sp = _n.get('spawns') or {}
    if isinstance(sp, list): sp = {str(i + 1): v for i, v in enumerate(sp)}
    for zone in sp: BYNAME.setdefault((_n['name'], str(zone)), set()).add(_n.get('rank') or 0)
def is_elite(name, zone):
    r = BYNAME.get((name, str(zone)))
    return bool(r) and all(x in (1, 2, 3) for x in r)    # every spawn of that name here is elite
def mob_of(a):
    t = a.get('text') or ''
    m = _re.search(r' from (.+?) \(', t) or _re.search(r'^Kill (?:\d+ )?(.+?)(?: for |$)', t)
    return m and m.group(1).strip()
ELITE = set()
CHZ = {c['id']: c['z'] for c in chunks}
for cid in keep:
    for st in SEC[cid]['steps']:
        for a in st['actions']:
            if a.get('k') == 'kill' and a.get('q') and mob_of(a) and is_elite(mob_of(a), CHZ[cid]):
                ELITE.add(a['q']); a['el'] = 1
                if '(elite' not in a.get('text', ''): a['text'] = a['text'] + ' (elite: group recommended)'
for c in chunks:
    c['q'] = [list(e[:11]) + [1 if e[0] in ELITE else 0] for e in c['q']]
print('elite quests', len(ELITE))
# Quests picked up outside their section's zone (a city, another zone): where, so the planner
# can price the trip there (13th field: {ui map, x, y}).
ext = 0
for c in chunks:
    pick = {}
    for st in SEC[c['id']]['steps']:
        for a in st['actions']:
            if a.get('k') == 'pickup' and a.get('q') and a.get('map'): pick.setdefault(a['q'], [a['map'], a['x'], a['y']])
    out = []
    for e in c['q']:
        e = list(e)
        p_ = pick.get(e[0])
        if e[3] != c['z'] and e[3] != 0 and p_:
            while len(e) < 12: e.append(0)
            e.append(p_); ext += 1
        out.append(e)
    c['q'] = out
print('quests picked up elsewhere', ext)
# Extras (14th field: slower than the zone's average, optional) and bought items (15th: needs
# something from the auction house; the list per quest goes in world.buy).
buy, nx, nb = {}, 0, 0
for c in chunks:
    m = MET.get(c['id']) or {}
    xs = set(m.get('extra') or [])
    bq = m.get('buy') or {}
    out = []
    for e in c['q']:
        e = list(e)
        while len(e) < 13: e.append(None)
        if len(e) < 14: e.append(None)
        e = e[:14] if len(e) > 14 else e
        e[13] = 1 if e[0] in xs else None
        b = bq.get(str(e[0]))
        e.append(1 if b and any(k == 'a' for _, _, k in b) else None)
        if b: buy[e[0]] = [[n, k_, kd] for n, k_, kd in b]; nb += 1
        if e[13]: nx += 1
        while e and e[-1] is None: e.pop()
        out.append(e)
    c['q'] = out
print('extras', nx, 'quests with bought items', nb)
# Vendors for vendor-bought quest items, so the guide can use the one that's on your way.
vend = {}
BYNAME_IT = {}
for _iid, _it in P.IT.items(): BYNAME_IT.setdefault(_it.get('name'), _it)
for q_, lst in buy.items():
    for n_, k_, kd in lst:
        if kd != 'v' or n_ in vend: continue
        it = BYNAME_IT.get(n_) or {}
        out = []
        for vid in it.get('vendors') or []:
            nv = P.N.get(str(vid)) or {}
            if C.FACTION not in str(nv.get('friendlyToFaction') or ''): continue
            sp = nv.get('spawns') or {}
            if isinstance(sp, list): sp = {str(i + 1): v for i, v in enumerate(sp)}
            for zone, pts in sp.items():
                ui = P.A2U.get(int(zone))
                pts = [p_ for p_ in (pts or []) if p_ and len(p_) >= 2 and p_[0] is not None and p_[0] >= 0]
                if ui and pts:
                    out.append([ui, round(pts[0][0], 1), round(pts[0][1], 1), nv.get('name')])
                    break
        if out: vend[n_] = out[:12]
print('vendor items', len(vend))
# Inns, for hearthstone trips.
inns = []
for _k, _n in P.N.items():
    if (_n.get('subName') or '') != 'Innkeeper' or C.FACTION not in (_n.get('friendlyToFaction') or ''): continue
    sp = _n.get('spawns') or {}
    if isinstance(sp, list): sp = {str(i + 1): v for i, v in enumerate(sp)}
    for zone, pts in sp.items():
        ui = P.A2U.get(int(zone))
        pts = [p_ for p_ in (pts or []) if p_ and len(p_) >= 2 and p_[0] is not None and p_[0] >= 0]
        if ui and pts:
            inns.append(dict(name=_n['name'], z=int(zone), ui=ui, x=round(pts[0][0], 1), y=round(pts[0][1], 1)))
            break
print('inns', len(inns))
names = {}
for c in chunks:
    for e in c['q']: names[e[0]] = D['quests'].get(str(e[0]), '')
# Dungeons (options the planner can price: their quests, where to get and hand them in, the entrance)
dungeons = []
try:
    DJ = json.load(open(C.WORLD + '/dungeons.json'))
except Exception:
    DJ = {}
for dn, dv in sorted(DJ.items(), key=lambda kv: kv[1]['lo']):
    qs = []
    for q in dv['quests']:
        if q['level'] > 62: continue
        base = P.XP.get(q['q'])
        qs.append(dict(q=q['q'], ql=q['level'], req=q['req'], xp=(base[1] if base else 80 * q['level']),
                       pick=q['pick'], turn=q['turn'], pre=q['pre'], preg=q['preg']))
        names[q['q']] = q['name']
    if len(qs) >= 2 or dv.get('faction_less'):      # faction-less: no quests for your faction, still a place to level (q = {})
        ent = dict(name=dn, e=dv['entrance'], lo=dv['lo'], hi=min(dv['hi'], 60), q=qs)
        for k_ in ('mlo', 'mhi', 'boss', 'emax'):
            if dv.get(k_) is not None: ent[k_] = dv[k_]
        dungeons.append(ent)
print('dungeons', len(dungeons))
# Where every quest of yours is handed in (and its name), so finished quests can be handed in
# wherever the route passes (towns), even ones from zones you're done with.
from common import finishers as _fin
ti = {}
for _k, _d in P.Q.items():
    if not P.avail(_d, 77 if C.FACTION == 'A' else 16, 256) or (_d.get('questLevel') or 0) > 62: continue
    fn, fo = _fin(_d)
    got = None
    for nid in fn:
        _n = P.N.get(str(nid)) or {}
        if C.FACTION not in str(_n.get('friendlyToFaction') or 'AH'): continue
        sp = _n.get('spawns') or {}
        if isinstance(sp, list): sp = {str(i + 1): v for i, v in enumerate(sp)}
        for zone, pts in sp.items():
            ui = P.A2U.get(int(zone))
            pts = [p_ for p_ in (pts or []) if p_ and len(p_) >= 2 and p_[0] is not None and p_[0] >= 0]
            if ui and pts and P.has_geo(int(zone)):
                got = [ui, round(pts[0][0], 1), round(pts[0][1], 1), _n.get('name') or '']
                break
        if got: break
    if got:
        base = P.XP.get(int(_k))
        ti[int(_k)] = got + [_d.get('questLevel') or 1, base[1] if base else 80 * (_d.get('questLevel') or 1)]
        names.setdefault(int(_k), _d.get('name') or '')
print('turn-in places', len(ti))
u2a = {}
for area, ui in P.A2U.items():
    if P.has_geo(area): u2a.setdefault(ui, area)
# class trainers (for the "time to train" reminder)
trainers = {}
for _k, _n in P.N.items():
    sub = _n.get('subName') or ''
    if not sub.endswith(' Trainer') or (_n.get('name') or '').startswith('World '): continue
    cls = sub[:-8].upper()
    if cls not in ('WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID'): continue
    if C.FACTION not in (_n.get('friendlyToFaction') or ''): continue
    sp = (_n.get('spawns') or {})
    if isinstance(sp, list): sp = {str(i + 1): v for i, v in enumerate(sp)}
    for zone, pts in sp.items():
        ui = P.A2U.get(int(zone))
        pts = [p_ for p_ in (pts or []) if p_ and len(p_) >= 2 and p_[0] is not None and p_[0] >= 0]
        if ui and pts:
            trainers.setdefault(cls, []).append(dict(name=_n['name'], z=int(zone), ui=ui, x=round(pts[0][0], 1), y=round(pts[0][1], 1)))
            break
print('trainers', {k: len(v) for k, v in trainers.items()})
world = dict(v='2026-12-06', trainers=trainers, inns=inns, buy=buy, vend=vend, dungeons=dungeons, ti=ti, p=dict(SWITCH=D['params']['SWITCH'], MIN_Q=D['params']['MIN_Q']),
             xpn={int(k): v for k, v in D['xpn'].items()}, names=names, u2a=u2a, chunks=chunks, travel=travel)
head = ('-- Generated by the RouteScout planner from QuestieDB and Mapzeroth (MIT, by tr0tsky) data. '
        'Do not edit by hand.\n')
open('/home/claude/RouteScout/RouteScout_World%s.lua' % SUF, 'w').write(head + 'RouteScoutWorld%s = ' % SUF + lua(world) + '\n')
secs = {}
for cid in keep:
    steps = SEC[cid]['steps']
    out = []
    for s in steps:
        acts = []
        for a in s['actions']:
            b = {k: a[k] for k in ('k', 'q', 'text', 'quest', 'map', 'x', 'y', 'n', 'r', 'target', 'tag', 'el') if a.get(k) is not None}
            if a.get('spots'): b['spots'] = [[sp[0], sp[1], sp[2]] for sp in a['spots']]
            if a.get('qs'): b['qs'] = a['qs']
            acts.append(b)
        out.append(dict(map=s['map'], zoneName=s['zoneName'], x=s['x'], y=s['y'], t=round(s['t']), actions=acts))
    secs[cid] = out
open('/home/claude/RouteScout/RouteScout_Sections%s.lua' % SUF, 'w').write(head + 'RouteScoutSections%s = ' % SUF + lua(secs) + '\n')
for f in ('RouteScout_World%s.lua' % SUF, 'RouteScout_Sections%s.lua' % SUF):
    print(f, os.path.getsize('/home/claude/RouteScout/' + f) // 1024, 'KB')
print(len(chunks), 'sections')
