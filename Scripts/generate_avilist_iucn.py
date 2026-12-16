#!/usr/bin/env python3
"""Reads AviList's extended spreadsheet and writes the app's table of IUCN Red List categories.

Each AviList species that carries an IUCN category (AviList gives one where BirdLife's species, which the Red List
assesses, matches the AviList species) is written under its scientific name. "CR (PE)" and "CR (PEW)" (possibly
extinct, possibly extinct in the wild) are kept as CR. Usage:

    python3 -I Scripts/generate_avilist_iucn.py [path/to/AviList-…-extended-version.xlsx]
"""
import hashlib
import json
import re
import sys
import zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = json.loads((ROOT / "ThirdParty/AviList/SOURCE.json").read_text())
XLSX = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "ThirdParty/AviList" / SOURCE["files"][0]["path"]
OUT = ROOT / "Sources/NatureAtlasApp/Resources/avilist-iucn.json"
NS = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
CATEGORIES = {"LC", "NT", "VU", "EN", "CR", "EW", "EX", "DD"}

digest = hashlib.sha256(XLSX.read_bytes()).hexdigest()
if digest != SOURCE["files"][0]["sha256"]:
    sys.exit(f"{XLSX.name}: checksum {digest} differs from SOURCE.json; update SOURCE.json for a new release first.")

with zipfile.ZipFile(XLSX) as book:
    strings = ["".join(t.text or "" for t in item.iter(NS + "t")) for item in ET.fromstring(book.read("xl/sharedStrings.xml")).iter(NS + "si")]

    def cell(element):
        value = element.find(NS + "v")
        if element.get("t") == "s" and value is not None:
            return strings[int(value.text)]
        if element.get("t") == "inlineStr":
            return "".join(t.text or "" for t in element.iter(NS + "t"))
        return value.text if value is not None else None

    header, rows = {}, []
    with book.open("xl/worksheets/sheet1.xml") as sheet:
        for _, row in ET.iterparse(sheet):
            if row.tag != NS + "row":
                continue
            values = {re.match(r"[A-Z]+", c.get("r")).group(): cell(c) for c in row.iter(NS + "c")}
            row.clear()
            if not header:
                header = {name: column for column, name in values.items() if name}
                continue
            rows.append(values)

rank, name, category = header["RANK"], header["SCIENTIFIC NAME"], header["IUCN RED LIST CATEGORY"]
species = {}
for row in rows:
    if row.get(rank) != "species" or not row.get(name) or not row.get(category):
        continue
    code = row[category].split(" ")[0]
    if code not in CATEGORIES:
        sys.exit(f"{row[name]}: unknown IUCN category {row[category]!r}")
    species[row[name]] = code

table = {
    "source": SOURCE["citation"],
    "version": "AviList " + SOURCE["version"],
    "license": SOURCE["license"],
    "categories": dict(sorted(species.items())),
}
OUT.write_text(json.dumps(table, ensure_ascii=False, separators=(",", ":")) + "\n")
print(f"{len(species)} species with an IUCN category → {OUT.relative_to(ROOT)} ({OUT.stat().st_size // 1024} KB)")
