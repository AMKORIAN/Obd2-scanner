#!/usr/bin/env python3
"""Packs Transport for NSW's speed zones into KlugerDrive/Resources/speedzones.bin.

Usage: speedzones.py speed_zones.geojson schoolzones.json speedzones.bin [yyyymmdd]
Both files come from https://opendata.transport.nsw.gov.au/dataset/speed-zones (Creative Commons Attribution).

Layout, little-endian: "KSZ1", u32 date, u16 number of school times, then 4 x u16 minutes for each;
u32 number of tiles, then i32 key, u32 offset for each, sorted by key; u32 length of what follows; then the tiles.
A tile is a run of lines: u8 kind << 4 | speed / 10, (school only) u8 time, varint points, zigzag varint x, y steps from the
tile's corner in 1e-5 degrees.
"""
import json, math, re, struct, sys
from collections import Counter, defaultdict

CELL, WEST, SOUTH, UNIT = 0.05, 140.0, -38.0, 1e5
STEP = 1500 / 111320                    # Long straights are cut up, so that a line is always found from the tile it starts in.
KINDS = {"Default": 0, "Ordinary Permanent": 1, "School": 2, "High Pedestrian": 3, "Shared": 4, "Variable": 5}


def features(path):
    """One at a time: the whole file would need gigabytes of memory."""
    dec, buf, started, end = json.JSONDecoder(), "", False, False
    with open(path, encoding="utf-8") as f:
        while True:
            more = f.read(1 << 22)
            end = not more
            buf += more
            if not started:
                i = buf.find('"features"')
                if i < 0 or buf.find("[", i) < 0:
                    if end: raise SystemExit("no features found")
                    continue
                buf, started = buf[buf.find("[", i) + 1:], True
            pos = 0
            while True:
                while pos < len(buf) and buf[pos] in " \r\n\t,": pos += 1
                if pos < len(buf) and buf[pos] == "]": return
                try: o, pos = dec.raw_decode(buf, pos)
                except ValueError: break
                yield o
            buf = buf[pos:]
            if end: raise SystemExit("the file stops half-way")


def simplify(p, tol=4.0):
    if len(p) < 3: return p
    k = math.cos(math.radians(p[0][1]))
    q = [(x * 111320 * k, y * 111320) for x, y in p]
    keep, stack = {0, len(p) - 1}, [(0, len(p) - 1)]
    while stack:
        a, b = stack.pop()
        (ax, ay), (bx, by) = q[a], q[b]
        dx, dy = bx - ax, by - ay
        l2, worst, at = dx * dx + dy * dy, tol, None
        for i in range(a + 1, b):
            px, py = q[i][0] - ax, q[i][1] - ay
            f = max(0, min(1, (px * dx + py * dy) / l2)) if l2 else 0
            d = math.hypot(px - f * dx, py - f * dy)
            if d > worst: worst, at = d, i
        if at is not None:
            keep.add(at); stack += [(a, at), (at, b)]
    return [p[i] for i in sorted(keep)]


def cut(p):
    out = [p[0]]
    for a, b in zip(p, p[1:]):
        n = max(1, math.ceil(max(abs(b[0] - a[0]), abs(b[1] - a[1])) / STEP))
        out += [(a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n) for i in range(1, n + 1)]
    return out


def cell(x, y): return int((x - WEST) / CELL), int((y - SOUTH) / CELL)


def varint(n):
    n = (n << 1) ^ (n >> 63)
    return plain(n)


def plain(n):
    o = bytearray()
    while n > 127: o.append(n & 127 | 128); n >>= 7
    o.append(n)
    return bytes(o)


def minutes(s, afternoon):
    m = re.search(r"(\d{1,2})(?:[:.](\d{2}))?", s or "")
    if not m: return None
    h, mm = int(m[1]), int(m[2] or 0)
    if afternoon and h < 12: h += 12
    return h * 60 + mm if h < 24 and mm < 60 else None


def inside(x, y, ring):
    hit, j = False, len(ring) - 1
    for i in range(len(ring)):
        (xi, yi), (xj, yj) = ring[i][:2], ring[j][:2]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi: hit = not hit
        j = i
    return hit


def schools(path):
    """Rings with their hours, by rough position."""
    usual, grid, n = (480, 570, 870, 960), defaultdict(list), Counter()
    with open(path, encoding="utf-8") as f: rows = json.load(f)
    for r in rows:
        r = r if isinstance(r, dict) else {}
        r = {**r, **(r.get("properties") or {})}
        g = r.get("geometry") or r.get("SHAPE") or r.get("shape") or next((v for v in r.values() if isinstance(v, dict) and "coordinates" in v), None)
        if not g: continue
        t = tuple(minutes(r.get(k), pm) for k, pm in (("START_TIME_AM", 0), ("END_TIME_AM", 0), ("START_TIME_PM", 1), ("END_TIME_PM", 1)))
        if None in t or not t[0] < t[1] < t[2] < t[3]: n["unreadable hours, so the usual ones"] += 1; t = usual
        n["zones"] += 1
        if t != usual: n["unusual hours"] += 1
        for poly in ([g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]):
            ring = poly[0]
            xs, ys = [p[0] for p in ring], [p[1] for p in ring]
            for cx in range(int(min(xs) * 100) - 1, int(max(xs) * 100) + 2):
                for cy in range(int(min(ys) * 100) - 1, int(max(ys) * 100) + 2): grid[cx, cy].append((ring, t))
    print("schools:", dict(n))
    return usual, grid


def main(src, school, dst, date="0"):
    usual, grid = schools(school)
    times, tiles, n = [usual], defaultdict(bytearray), Counter()
    for f in features(src):
        g, p = f.get("geometry"), f["properties"]
        m = re.match(r"\s*(\d+)", str(p.get("Speed") or ""))
        if not g or not m: n["skipped"] += 1; continue
        speed, kind = int(m[1]), KINDS.get(p.get("Type"), 1)
        if speed % 10 or not 10 <= speed <= 110: n["odd speed"] += 1; continue
        for line in ([g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]):
            line = [(c[0], c[1]) for c in line]
            if len(line) < 2 or not (140.9 < line[0][0] < 154 and -37.7 < line[0][1] < -27.8): n["outside"] += 1; continue
            head = bytes([kind << 4 | speed // 10])
            if kind == 2:
                hours = usual
                for x, y in (line[len(line) // 2], line[0], line[-1]):
                    found = next((t for r, t in grid.get((int(x * 100), int(y * 100)), []) if inside(x, y, r)), None)
                    if found: hours = found; n["school lines matched"] += 1; break
                if hours not in times: times.append(hours)
                head += bytes([times.index(hours)])
                n["school lines"] += 1
            pts, i = cut(simplify(line)), 0
            n["lines"] += 1; n["points"] += len(pts)
            while i < len(pts) - 1:
                c, j = cell(*pts[i]), i + 1
                while j < len(pts) - 1 and cell(*pts[j]) == c: j += 1
                out, x0, y0 = tiles[c], round((WEST + c[0] * CELL) * UNIT), round((SOUTH + c[1] * CELL) * UNIT)
                out += head + plain(j - i + 1)
                for x, y in pts[i:j + 1]:
                    xi, yi = round(x * UNIT), round(y * UNIT)
                    out += varint(xi - x0) + varint(yi - y0)
                    x0, y0 = xi, yi
                i = j
    keys = sorted((cx * 1000 + cy, bytes(tiles[cx, cy])) for cx, cy in tiles)
    with open(dst, "wb") as o:
        o.write(b"KSZ1" + struct.pack("<IH", int(date), len(times)))
        for t in times: o.write(struct.pack("<4H", *t))
        o.write(struct.pack("<I", len(keys)))
        at = 0
        for k, b in keys: o.write(struct.pack("<iI", k, at)); at += len(b)
        o.write(struct.pack("<I", at))
        for _, b in keys: o.write(b)
    print(dict(n), "tiles:", len(keys), "biggest:", max(len(b) for _, b in keys), "bytes:", at, "hours:", times)


main(*sys.argv[1:])
