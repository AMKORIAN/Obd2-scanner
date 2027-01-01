#!/usr/bin/env python3
"""Turns Transport for NSW's camera map data into KlugerDrive/Resources/cameras.json.

Usage: cameras.py speed_cameras_data.csv cameras.json yyyymmdd
The file is behind https://www.transport.nsw.gov.au/roadsafety/topics-tips/speeding/enforcement-cameras/speed-camera-locations-map
© State of New South Wales (Transport for NSW), Creative Commons Attribution 4.0.
"""
import csv, json, sys
from collections import Counter

src, dst, date = sys.argv[1:]
out, seen, n = [], set(), Counter()
with open(src, encoding="utf-8-sig", newline="") as f:
    for r in csv.DictReader(f):
        col = lambda end: next((v or "" for k, v in r.items() if k and k.endswith(end)), "").strip()
        n["rows"] += 1
        try: la, lo = float(col("latitude")), float(col("longitude"))
        except ValueError: n["no position"] += 1; continue
        if not (-37.7 < la < -27.8 and 140.9 < lo < 154): n["outside"] += 1; continue
        red = "red" in col("speedCameraType").lower()
        key = (round(la, 4), round(lo, 4), red)
        if key in seen: n["repeated"] += 1; continue
        seen.add(key)
        n["red-light" if red else "fixed"] += 1
        out.append({"la": round(la, 5), "lo": round(lo, 5), "red": red, "school": col("schoolZone").upper() == "TRUE", "road": col("speedCameraRoadName").rstrip(", "), "place": col("AddressSuburb")})
with open(dst, "w", encoding="utf-8") as o:
    json.dump({"date": int(date), "cameras": out}, o, ensure_ascii=False, separators=(",", ":"))
print(dict(n))
