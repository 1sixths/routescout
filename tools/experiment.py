"""Compare route shapes for Skum without touching the shipped planner."""
import json, sys
sys.path.insert(0, '/home/claude/planner')
import planner_exp as P
from common import Q

base = json.load(open('cfg_lock.json'))
ZONES_ALL = base['zones']


def run(level, xp, rested, start, log, completed, zones, prune):
    P.RUN_SPEED, P.T_KILL, P.REST['pool'], P.PRUNE = base['speed'], base['t_kill'], rested, prune
    P._TC.clear()
    route, sk, pre = P.plan(level, xp, start, set(log), set(completed), base['race'], base['class'], zones, base['horizon_level'])
    t, g, ok, tl = P.simulate(route, start, level, xp, pre, detail=True)
    t45 = next((e[0] for e in tl if e[2] >= 45), None)
    zones_seq = []
    for e in tl:
        z = P.ZONES[e[5][3]][0]
        if not zones_seq or zones_seq[-1] != z: zones_seq.append(z)
    return dict(route=route, t=t, xp=g, ok=ok, t45=t45, end=dict(L=P.LAST['level'], X=P.LAST['X'], rested=P.LAST['rested'], cur=P.LAST['cur']),
                quests={s.q for s in route}, turned={s.q for s in route if s.kind == 'turnin'}, zones=zones_seq, tl=tl)


start = P.frame(*base['start']) + tuple(base['start'])
which = sys.argv[1]
if which == 'mixed':
    r = run(base['level'], base['xp'], base['rested'], start, base['log'], base['completed'], ZONES_ALL, 0.8)
    print(json.dumps(dict(total=round(r['t'] / 60), xp=r['xp'], t45=round(r['t45'] / 60) if r['t45'] else None, zones=r['zones'])))
else:
    a = run(base['level'], base['xp'], base['rested'], start, base['log'], base['completed'], [16591], 0.8)
    left_log = [q for q in base['log'] + [s.q for s in a['route'] if s.kind == 'pickup'] if q not in a['turned']]
    b = run(a['end']['L'], a['end']['X'], a['end']['rested'], a['end']['cur'], left_log, base['completed'] + sorted(a['turned']),
            [z for z in ZONES_ALL if z != 16591], 0.8)
    t45 = a['t45'] if a['t45'] else (a['t'] + b['t45'] if b['t45'] else None)
    print(json.dumps(dict(riverglades_min=round(a['t'] / 60), riverglades_xp=a['xp'], end_level=a['end']['L'],
                          rest_min=round(b['t'] / 60), rest_xp=b['xp'], total=round((a['t'] + b['t']) / 60), xp=a['xp'] + b['xp'],
                          t45=round(t45 / 60) if t45 else None, zones=a['zones'] + b['zones'],
                          rg_quests=sorted(Q[str(q)]['name'] for q in a['turned']))))
