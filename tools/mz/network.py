"""Mapzeroth's WoW Forever travel network (MIT licence, by tr0tsky), adapted for RouteScout.

Ground travel between any two points = walk to a nearby network node, the network's shortest way
(road-priced walks inside zones, border crossings between zones, city gates, elevators, zeppelins
and boats), walk to the goal - or a direct walk when that's shorter. Flights come from Mapzeroth's
single-leg flight network (see flight_table)."""
import json, math, heapq, os, pickle
D = json.load(open('/home/claude/planner/mz/mapzeroth.json'))
MAPS = {int(k): v for k, v in json.load(open('/home/claude/planner/data/maps.json')).items()}
import os as _o
FACTION = 'Alliance' if _o.environ.get('RS_FACTION', 'H') == 'A' else 'Horde'
DEFAULT_FACTOR = 1.15
MAPF = {int(k): v for k, v in (D['geometry'].get('mapFactors') or {}).items()}
MAPF.update({int(k): v for k, v in (D.get('pathFactors') or {}).items()})


def world(ui, x, y):
    """(continent, worldA, worldB) for uiMap `ui` at x, y in 0..1"""
    m = MAPS.get(int(ui))
    if not m or 'x0' not in m: return None
    wa = float(m['x0']) + y * (float(m['x1']) - float(m['x0']))
    wb = float(m['y0']) + x * (float(m['y1']) - float(m['y0']))
    return (int(m['cont']), wa, wb)


NODES = {}
for group in D['nodes'].values():
    for n in group:
        w = world(n['mapID'], n['x'], n['y'])
        if w: NODES[n['id']] = dict(ui=int(n['mapID']), x=n['x'], y=n['y'], w=w, kind=n.get('kind'))
IDS = sorted(NODES)
IDX = {k: i for i, k in enumerate(IDS)}


def ok_faction(e):
    f = (e.get('requirements') or {}).get('faction')
    return f in (None, FACTION)


# Edge methods that count as a named transport (everything else - walks, borders, city gates,
# elevators (method 'walk' edges) - is plain travel). Mapzeroth's edges carry no names, only node ids.
TRANSPORT_METHODS = ('ship', 'zeppelin', 'transition')
_STOP_FIX = {'BOOTYBAY': 'Booty Bay', 'ZEPHRAS': 'Zephras Isle', 'VALANAAR': 'Valanaar', 'FORGOTTENCOAST': 'Forgotten Coast'}


def stop_name(node_id):
    """Readable stop name from a DOCK_/ZEPPELIN_/PORTAL_ node id (the first word group is the place)."""
    parts = node_id.split('_')[1:]
    key = parts[0] if parts else node_id
    return _STOP_FIX.get(key, key.title())


def transport_info(method, a, b):
    """Stable identity of one transport leg: method plus from/to node ids, positions and names."""
    def end(i):
        n = NODES[i]
        return dict(id=i, ui=n['ui'], x=round(n['x'] * 100, 1), y=round(n['y'] * 100, 1), name=stop_name(i))
    fa, tb = end(a), end(b)
    return dict(method=method, name='%s to %s' % (fa['name'], tb['name']), **{'from': fa, 'to': tb})


def factor(ui): return MAPF.get(int(ui), DEFAULT_FACTOR)


def adjacency(speed, refs=False):
    """Edges as (to, seconds); with refs=True as (to, seconds, transport-edge-or-None)."""
    adj = [[] for _ in IDS]
    g = D['geometry']
    gid = g['ids']
    for kind in ('walk', 'gate'):
        for row in g.get(kind) or []:
            a = gid[row[0] - 1]
            for i in range(1, len(row), 2):
                b, dtf = gid[row[i] - 1], row[i + 1]
                if a in IDX and b in IDX:
                    s = dtf / speed
                    adj[IDX[a]].append((IDX[b], s) + ((None,) if refs else ())); adj[IDX[b]].append((IDX[a], s) + ((None,) if refs else ()))
    for e in D['edges']:
        if e['method'] == 'taxi' or not ok_faction(e): continue
        if e['method'] in ('portal', 'tram'): continue
        a, b = e['from'], e['to']
        if a not in IDX or b not in IDX: continue
        s = float(e.get('cost') or 0)
        tr = ((e['method'], a, b),) if refs and e['method'] in TRANSPORT_METHODS else ((None,) if refs else ())
        adj[IDX[a]].append((IDX[b], s) + tr)
        if not e.get('oneway'): adj[IDX[b]].append((IDX[a], s) + (((e['method'], b, a),) if refs and e['method'] in TRANSPORT_METHODS else ((None,) if refs else ())))
    return adj


_MAT = {}


def matrix(speed):
    """All-pairs shortest ground seconds between network nodes (cached on disk)."""
    key = round(speed, 2)
    if key in _MAT: return _MAT[key]
    path = f'/home/claude/planner/mz/ground_{key}' + ('_A' if FACTION == 'Alliance' else '') + '.pkl'
    if os.path.exists(path):
        _MAT[key] = pickle.load(open(path, 'rb')); return _MAT[key]
    adj = adjacency(speed)
    n = len(IDS)
    M = []
    for s in range(n):
        dist = [math.inf] * n; dist[s] = 0.0
        pq = [(0.0, s)]
        while pq:
            d0, u = heapq.heappop(pq)
            if d0 > dist[u]: continue
            for v, w in adj[u]:
                nd = d0 + w
                if nd < dist[v]: dist[v] = nd; heapq.heappush(pq, (nd, v))
        M.append([round(x, 1) if x < math.inf else -1 for x in dist])
    pickle.dump(M, open(path, 'wb'))
    _MAT[key] = M
    return M


BY_UI = {}
for k, n in NODES.items(): BY_UI.setdefault(n['ui'], []).append(k)


def near_nodes(cont, wa, wb, ui, k=6):
    """Nearest network nodes on the point's own map, else on its continent."""
    cand = BY_UI.get(ui) or []
    if not cand:
        cand = [i for i, n in NODES.items() if n['w'][0] == cont]
    cand = sorted(cand, key=lambda i: (NODES[i]['w'][1] - wa) ** 2 + (NODES[i]['w'][2] - wb) ** 2)
    return cand[:k]


def ground(a, b, ui_a, ui_b, speed):
    """a, b: (cont, worldA, worldB). Seconds on foot / by boat and zeppelin."""
    direct = math.inf
    if a[0] == b[0] and ui_a == ui_b:
        direct = math.hypot(a[1] - b[1], a[2] - b[2]) * factor(ui_a) / speed
    M = matrix(speed)
    best = direct
    na = near_nodes(a[0], a[1], a[2], ui_a); nb = near_nodes(b[0], b[1], b[2], ui_b)
    fa = factor(ui_a) / speed; fb = factor(ui_b) / speed
    for i in na:
        wi = NODES[i]['w']
        if wi[0] != a[0]: continue
        ta = math.hypot(wi[1] - a[1], wi[2] - a[2]) * fa
        if ta >= best: continue
        row = M[IDX[i]]
        for j in nb:
            wj = NODES[j]['w']
            if wj[0] != b[0]: continue
            m = row[IDX[j]]
            if m < 0: continue
            c = ta + m + math.hypot(wj[1] - b[1], wj[2] - b[2]) * fb
            if c < best: best = c
    if best == math.inf and a[0] == b[0]:
        best = math.hypot(a[1] - b[1], a[2] - b[2]) * 1.25 / speed
    return best if best < math.inf else 3600.0


_PRED = {}


def _tree(speed, src):
    """Shortest-path tree from node index `src` (same weights as matrix()): (dist, pred, via-edge)."""
    key = (round(speed, 2), src)
    if key in _PRED: return _PRED[key]
    ak = ('adjref', round(speed, 2))
    if ak not in _PRED: _PRED[ak] = adjacency(speed, refs=True)
    adj = _PRED[ak]
    n = len(IDS)
    dist = [math.inf] * n; dist[src] = 0.0
    pred = [-1] * n; pe = [None] * n
    pq = [(0.0, src)]
    while pq:
        d0, u = heapq.heappop(pq)
        if d0 > dist[u]: continue
        for v, w, ref in adj[u]:
            nd = d0 + w
            if nd < dist[v]: dist[v] = nd; pred[v] = u; pe[v] = ref; heapq.heappush(pq, (nd, v))
    _PRED[key] = (dist, pred, pe)
    return _PRED[key]


def ground_via(a, b, ui_a, ui_b, speed):
    """Like ground(), but returns (seconds, [transport, ...]) - the boats / zeppelins used on the
    shortest path in order, each as transport_info(). Empty when the way is on foot."""
    direct = math.inf
    if a[0] == b[0] and ui_a == ui_b:
        direct = math.hypot(a[1] - b[1], a[2] - b[2]) * factor(ui_a) / speed
    M = matrix(speed)
    best = direct; pick = None
    na = near_nodes(a[0], a[1], a[2], ui_a); nb = near_nodes(b[0], b[1], b[2], ui_b)
    fa = factor(ui_a) / speed; fb = factor(ui_b) / speed
    for i in na:
        wi = NODES[i]['w']
        if wi[0] != a[0]: continue
        ta = math.hypot(wi[1] - a[1], wi[2] - a[2]) * fa
        if ta >= best: continue
        row = M[IDX[i]]
        for j in nb:
            wj = NODES[j]['w']
            if wj[0] != b[0]: continue
            m = row[IDX[j]]
            if m < 0: continue
            c = ta + m + math.hypot(wj[1] - b[1], wj[2] - b[2]) * fb
            if c < best: best = c; pick = (i, j)
    if pick is None:
        if best == math.inf and a[0] == b[0]:
            best = math.hypot(a[1] - b[1], a[2] - b[2]) * 1.25 / speed
        return (best if best < math.inf else 3600.0), []
    dist, pred, pe = _tree(speed, IDX[pick[0]])
    legs = []; v = IDX[pick[1]]
    while v != IDX[pick[0]] and v >= 0:
        if pe[v]: legs.append(transport_info(*pe[v]))
        v = pred[v]
    legs.reverse()
    return best, legs


def taxi_nodes():
    """{taxi node id: (uiMap, x, y, world)} for every flight master Mapzeroth knows."""
    out = {}
    for k, n in NODES.items():
        if k.startswith('TAXI_'):
            try: out[int(k[5:])] = (n['ui'], n['x'], n['y'], n['w'])
            except ValueError: pass
    return out


def flight_legs():
    """Single flight legs [(from id, to id, seconds)] usable by the Horde."""
    out = []
    for e in D['edges']:
        if e['method'] != 'taxi' or not ok_faction(e): continue
        try: out.append((int(e['from'][5:]), int(e['to'][5:]), float(e['cost'])))
        except ValueError: pass
    return out


if __name__ == '__main__':
    import time
    t = time.time()
    for sp in (7.0, 10.7):
        matrix(sp); print('matrix', sp, round(time.time() - t), 's')
    print(len(NODES), 'nodes', len(taxi_nodes()), 'flight masters', len(flight_legs()), 'Horde flight legs')
