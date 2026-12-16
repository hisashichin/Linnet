#!/usr/bin/env python3
"""Derive the bundled map from Natural Earth's public-domain 1:50m map units.

Usage: python3 Scripts/prepare_map_data.py path/to/ne_50m_admin_0_map_units.geojson
Normal builds never download data. See Docs/MAP_DATA.md for source and hashes.
"""
import hashlib
import json
from pathlib import Path
import sys

source = Path(sys.argv[1])
target = Path(__file__).resolve().parent.parent / "Sources/NatureAtlasApp/Resources/world-regions.json"
features = json.loads(source.read_bytes())["features"]
regions = {}
for feature in features:
    properties = feature["properties"]
    code = properties["ISO_A2_EH"]
    if not (len(code) == 2 and code.isalpha()):
        code = "NE:" + properties["GU_A3"]
    region = regions.setdefault(code, dict(code=code, name=properties["NAME_EN"], polygons=[]))
    geometry = feature["geometry"]
    polygons = geometry["coordinates"] if geometry["type"] == "MultiPolygon" else [geometry["coordinates"]]
    for polygon in polygons:
        # Retain islands and interior rings; do not simplify the downloaded geometry.
        region["polygons"].append([[[round(lon, 5), round(lat, 5)] for lon, lat in ring] for ring in polygon])
result = sorted(regions.values(), key=lambda region: region["code"])
target.write_text(json.dumps(result, ensure_ascii=False, separators=(",", ":")) + "\n")
print(json.dumps(dict(regions=len(result), polygons=sum(len(r["polygons"]) for r in result),
                      points=sum(len(ring) for r in result for p in r["polygons"] for ring in p),
                      bytes=target.stat().st_size, source_sha256=hashlib.sha256(source.read_bytes()).hexdigest(),
                      derived_sha256=hashlib.sha256(target.read_bytes()).hexdigest()), indent=2))
