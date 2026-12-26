"""Data for the clickable map prototype: chunks with per-quest numbers, zone positions, travel
hubs, XP tables, and two starting states (fresh Undead, Skum now)."""
import json, sys, os
sys.path.insert(0, '/home/claude/planner'); sys.path.insert(0, '/home/claude/planner/world'); os.chdir('/home/claude/planner')
sys.argv = ['x']
import path as PA
P = PA.P
import common as C
CH, M, QS = PA.CH, PA.M, PA.QS
chunks, quests = [], {}
zones = {}
for cid, m in M.items():
    if 'error' in m: continue
    c = CH[cid]
    if c['zoneName'] in PA.CITIES: continue
    lo = c['lo']
    qsum = sum(v.get('qxp_at', 0) for v in m['quests'].values())
    cap = P.mob_xp(lo, lo) / PA.pace(lo)[1]
    kr = min(cap, max(0.0, (m['xp'] - qsum) / max(m['t'], 1)))
    ql = []
    for q, v in m['quests'].items():
        meta = QS[q]
        if meta.get('dungeon_part') or v['t'] > 45 * 60: continue
        base = P.XP.get(int(q))
        if not base: base = (meta['level'], 80 * meta['level'])
        mob = -1 if meta.get('mob') is None else round(meta['mob'])
        ql.append([int(q), meta['level'], meta['req'], meta['start'] or 0, meta['pre'], meta['preg'],
                   round(v.get('tt', 0)), round(v.get('tw', v['t'])), base[1], mob, meta.get('hardKills') or 0])
        quests[q] = meta['name']
    if len(ql) < 3: continue
    e, x = PA.entry(cid), PA.exit_(cid)
    chunks.append(dict(id=cid, z=c['zone'], name=c['zoneName'], lo=lo, hi=c['hi'], kr=round(kr, 3),
                       mob=P.mob_xp(lo, lo), e=[e[0], round(e[1]), round(e[2])], x=[x[0], round(x[1]), round(x[2])], q=ql))
    if c['zone'] not in zones:
        f = P.frame(c['zone'], 50, 50)
        zones[c['zone']] = dict(name=c['zoneName'], c=f[0], a=round(f[1]), b=round(f[2]))
hubs = []
for a, b, s in PA.TRANSPORT:
    pa, pb = PA.pt(*a), PA.pt(*b)
    hubs.append([[pa[0], round(pa[1]), round(pa[2])], [pb[0], round(pb[1]), round(pb[2])], s])
xpn = {str(k): v for k, v in PA.XPN.items() if k < 60}
# starting states
if C.FACTION == 'A':
    fresh = dict(label='Fresh gnome/dwarf (level 1, Coldridge Valley)', L=1, X=0, pos=list(PA.pt(1, 29.9, 71.2)[:3]), done=[], zones=[1], home=1, zone=1)
    skum = dict(label='Fresh human (level 1, Northshire)', L=1, X=0, pos=list(PA.pt(12, 48.2, 42.0)[:3]), done=[], zones=[12], home=12, zone=12)
else:
    fresh = dict(label='Fresh Undead (level 1, Deathknell)', L=1, X=0, pos=list(PA.pt(85, 30.2, 71.7)[:3]), done=[], zones=[85], home=85, zone=85)
    sv = json.load(open('/home/claude/learn/sv5.json'))['chars']['Skum-Forever']
    done = sorted(int(q) for q in sv['completed'])
    zs = sorted({QS[str(q)]['start'] for q in done if str(q) in QS and QS[str(q)]['start']} | {16591})
    skum = dict(label='Skum now (level 45, Rog\'mar)', L=sv['level'], X=sv['xp'], pos=list(PA.pt(16591, 58.2, 45.2)[:3]),
                done=done, zones=zs, home=85, zone=16591)
out = dict(chunks=chunks, quests=quests, zones={str(k): v for k, v in zones.items()}, hubs=hubs, xpn=xpn,
           starts=[fresh, skum], params=dict(SWITCH=900, MIN_Q=5, FLY_SPEED=PA.FLY_SPEED, FLY_OVER=PA.FLY_OVER))
json.dump(out, open(C.WORLD + '/proto_data.json', 'w'), separators=(',', ':'))
print(len(chunks), 'chunks', len(quests), 'quests', os.path.getsize(C.WORLD + '/proto_data.json') // 1024, 'KB')
