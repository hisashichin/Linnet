#!/usr/bin/env python3
"""Make Sources/NatureAtlasApp/Resources/world-provinces.json from Natural Earth's 1:10m states and provinces (public
domain). Development tool; the app never runs Python. See Docs/MAP_DATA.md.

  prepare_province_data.py UNZIPPED/ne_10m_admin_1_states_provinces OUTPUT.json 0.03

The borders are simplified keeping their topology: rings are cut at junctions (vertices where the set of rings sharing a
point changes) and each shared arc is simplified once, in one direction, so neighbours keep exactly the same border.
"""
import struct, json, sys, math
base, out, tol = sys.argv[1], sys.argv[2], float(sys.argv[3])
f = open(base + '.dbf', 'rb').read()
n, hlen, rlen = struct.unpack('<IHH', f[4:12]); fields = []; pos = 32
while f[pos] != 0x0D:
    fields.append((f[pos:pos+11].split(b'\0')[0].decode(), f[pos+16])); pos += 32
recs = []
for i in range(n):
    off = hlen + i * rlen + 1; r = {}
    for name, flen in fields:
        r[name] = f[off:off+flen].decode('utf-8', 'replace').strip().strip('\x00'); off += flen
    recs.append(r)
s = open(base + '.shp', 'rb').read(); pos = 100; shapes = []
while pos < len(s):
    num, clen = struct.unpack('>II', s[pos:pos+8]); pos += 8
    c = s[pos:pos+clen*2]; pos += clen*2
    st = struct.unpack('<i', c[:4])[0]
    if st not in (5, 15): shapes.append([]); continue
    np_, nt = struct.unpack('<ii', c[36:44])
    parts = list(struct.unpack('<%di' % np_, c[44:44+4*np_]))
    pts = struct.unpack('<%dd' % (2*nt), c[44+4*np_:44+4*np_+16*nt])
    pts = [(round(pts[2*k], 6), round(pts[2*k+1], 6)) for k in range(nt)]
    shapes.append([pts[parts[k]:(parts[k+1] if k+1 < np_ else nt)] for k in range(np_)])
def area(r): return abs(sum(r[i][0]*r[i-1][1] - r[i-1][0]*r[i][1] for i in range(len(r)))) / 2
# Rings to keep (outer and inner alike; tiny islands dropped).
rings = []  # (record index, points without the closing duplicate)
for ri, (r, rs) in enumerate(zip(recs, shapes)):
    code = r.get('iso_3166_2', '')
    if not code or '-' not in code: continue
    for ring in rs:
        if ring and ring[0] == ring[-1]: ring = ring[:-1]
        if len(ring) >= 3 and area(ring) >= tol * tol * 4: rings.append((ri, ring))
owners = {}
for k, (_, ring) in enumerate(rings):
    for p in ring: owners.setdefault(p, set()).add(k)
def dp(pts):
    if len(pts) < 3: return pts
    keep = [False]*len(pts); keep[0] = keep[-1] = True; stack = [(0, len(pts)-1)]
    while stack:
        a, b = stack.pop(); ax, ay = pts[a]; bx, by = pts[b]; dx, dy = bx-ax, by-ay; L = math.hypot(dx, dy)
        best, bi = 0, -1
        for i in range(a+1, b):
            px, py = pts[i]
            d = abs(dy*px - dx*py + bx*ay - by*ax) / L if L > 1e-12 else math.hypot(px-ax, py-ay)
            if d > best: best, bi = d, i
        if best > tol and bi > 0: keep[bi] = True; stack += [(a, bi), (bi, b)]
    return [p for p, k in zip(pts, keep) if k]
cache = {}
def simplify_arc(arc):
    key = tuple(arc) if arc[0] <= arc[-1] else tuple(reversed(arc))
    if key not in cache: cache[key] = dp(list(key))
    out = cache[key]
    return out if arc[0] <= arc[-1] else list(reversed(out))
result = {}
for k, (ri, ring) in enumerate(rings):
    m = len(ring)
    junction = [owners[ring[i]] != owners[ring[i-1]] or owners[ring[i]] != owners[ring[(i+1) % m]] for i in range(m)]
    starts = [i for i in range(m) if junction[i]]
    if not starts:
        simp = dp(ring + [ring[0]])[:-1]
    else:
        simp = []
        for j, a in enumerate(starts):
            b = starts[(j+1) % len(starts)]
            arc = [ring[(a + t) % m] for t in range(((b - a) % m or m) + 1)]
            simp += simplify_arc(arc)[:-1]
    if len(simp) >= 3:
        result.setdefault(ri, []).append([[round(x, 3), round(y, 3)] for x, y in simp])
res = []
for ri, rs in result.items():
    r = recs[ri]; code = r['iso_3166_2']
    res.append({'code': code, 'country': code.split('-')[0], 'name': r.get('name', ''), 'nameZh': r.get('name_zh', ''), 'rings': rs})
json.dump(res, open(out, 'w'), ensure_ascii=False, separators=(',', ':'))
print(len(res))
