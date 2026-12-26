"""Travel pieces for the map page, so it can work out each trip from the flight paths you know at
that point: ground time between every chunk exit / start and every chunk entry, ground time to and
from every Horde flight master, and the single flight legs. On foot (7.0 yd/s) and mounted (10.7)."""
import json, sys, os
sys.path.insert(0, '/home/claude/planner'); os.chdir('/home/claude/planner')
sys.argv = ['x']
import planner as P
import common as C
PROTO = '/home/claude/proto/data.json' if C.FACTION == 'H' else C.WORLD + '/proto_full.json'
d = json.load(open(PROTO if C.FACTION == 'H' else C.WORLD + '/proto_data.json'))
def pt(z, x, y): return P.frame(z, x, y) + (z, x, y)
M = json.load(open(C.WORLD + '/chunk_metrics.json'))
ids = [c['id'] for c in d['chunks']]
src = {cid: pt(*M[cid]['exit']) for cid in ids}
src['start0'] = pt(*((85, 30.2, 71.7) if C.FACTION == 'H' else (1, 29.9, 71.2)))
src['start1'] = pt(*((16591, 58.2, 45.2) if C.FACTION == 'H' else (12, 48.2, 42.0)))
dst = {cid: pt(*M[cid]['entry']) for cid in ids}
legs = P.MZ.flight_legs()
horde = sorted({i for i, j, s in legs} | {j for i, j, s in legs})
P.FLIGHT.update(nodes={}, time={}, unknown={})
P.setup_flights(set(horde), C.FNAME)
fps = [n for n in horde if n in P.FLIGHT['nodes']]
fpt = {n: P.FLIGHT['nodes'][n] for n in fps}
TR = []; TRI = {}
def tr_index(t):
    key = (t['method'], t['from']['id'], t['to']['id'])
    if key not in TRI:
        TR.append(dict(method=t['method'], name=t['name'],
                       **{'from': [t['from']['ui'], t['from']['x'], t['from']['y'], t['from']['name']],
                          'to': [t['to']['ui'], t['to']['x'], t['to']['y'], t['to']['name']]}))
        TRI[key] = len(TR)
    return TRI[key]
def via_row(a, row_dst, sp):
    """First boat/zeppelin on the ground path from a to each destination (0 = none)."""
    ua = P.A2U.get(a[3]); res = []
    for b in row_dst:
        ub = P.A2U.get(b[3])
        if ua is None or ub is None: res.append(0); continue
        legs = P.MZ.ground_via(a[:3], b[:3], ua, ub, sp)[1]
        res.append(tr_index(legs[0]) if legs else 0)
    return res
out = dict(ids=ids, fps=[dict(id=n, name=P.FLIGHT['names'][n], z=fpt[n][3]) for n in fps],
           legs=[[i, j, round(s)] for i, j, s in legs if i in fpt and j in fpt], over=P.FLY_OVERHEAD)
for sp in (7.0, 10.7):
    P.RUN_SPEED = sp
    P._TC.clear(); P._GN.clear()
    k = str(sp)
    out['g' + k] = {s: [round(P.ground(a, dst[c])) for c in ids] for s, a in src.items()}
    out['via' + k] = {s: via_row(a, [dst[c] for c in ids], sp) for s, a in src.items()}
    out['to' + k] = {s: [round(P.ground(a, fpt[n])) for n in fps] for s, a in src.items()}
    out['from' + k] = [[round(P.ground(fpt[n], dst[c])) for c in ids] for n in fps]
    print(sp, 'done', flush=True)
out['transports'] = TR
d['travel'] = out
d['starts'][0]['fps'] = []
d['starts'][1]['fps'] = [10, 11, 13, 17, 18, 20, 21, 3203] if C.FACTION == 'H' else []
json.dump(d, open(PROTO, 'w'), separators=(',', ':'))
print(len(TR), 'transports;', len(fps), 'flight masters', len(out['legs']), 'legs; size KB', os.path.getsize(PROTO) // 1024)
