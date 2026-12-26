"""Where every quest in the character's log (and in the route) is turned in, for the guide's
"ready to turn in here" check. Usage: python3 turnin_table.py cfg.json steps.json out.json"""
import json, sys
sys.path.insert(0, '/home/claude/planner')
import planner as P
from common import Q, N, O, finishers, starters

cfg = json.load(open(sys.argv[1])); steps = json.load(open(sys.argv[2]))
qids = set(int(q) for q in cfg['log'])
for st in steps:
    for a in st['actions']:
        if a['q'] > 0: qids.add(a['q'])
zones = sorted({z for ph in (cfg.get('phases') or [{'zones': cfg['zones']}]) for z in ph['zones']})
out = {}
for q in sorted(qids):
    d = Q.get(str(q))
    if not d: continue
    fn, fo = finishers(d)
    for kind, ids in (('npc', fn), ('obj', fo)):
        for e in ids:
            p = (P.pts(kind, e, zones) or [None])[0]
            if p:
                name = (N if kind == 'npc' else O).get(str(e), {}).get('name', '?')
                out[q] = {"map": P.A2U[p[3]], "x": round(p[4], 1), "y": round(p[5], 1), "npc": name, "quest": d['name']}
                break
        if q in out: break
json.dump(out, open(sys.argv[3], 'w'))
print(len(out), 'turn-in locations')
