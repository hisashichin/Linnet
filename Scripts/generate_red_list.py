#!/usr/bin/env python3
"""Writes the app's table of the IUCN Red List's birds by eBird's species, from the Red List itself.

eBird and the Red List name many birds differently and rename them at different times, so nothing is looked up by name in the
app: each of eBird's species is joined here, by its code, to the Red List's own number for the bird. In this order:

  1. AviList's row for eBird's code carries the number (BirdLife's, which the Red List uses).
  2. The Red List has the bird under the same name.
  3. It has it in the same family under another genus: the same epithet (whatever its ending) by the same author and year.
     Anything found so is printed, to be read through.

A species joined to none is one eBird has split off and the Red List does not assess by itself. The species it is counted under is
given where that is written down: by the Red List (its synonyms, or an answer of its API, in WITHIN), or by AviList, whose reasons
say of a split "X is treated as a species separate from Y", when that names one bird of the Red List only, or by eBird, which gives
the parts of a species it splits the letters of its code (strher, strher1), when only one of that genus is in the Red List and
AviList's reasons, if it gives any, name it too. Those are printed too.
Nothing else is guessed: the rest are said to be not assessed. Usage:

    python3 -I Scripts/generate_red_list.py path/to/eBird-taxonomy.csv
"""
import collections, csv, hashlib, io, json, re, sys, unicodedata, zipfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Sources/LinnetApp/Resources/red-list-birds.json"
CATEGORIES = {"Least Concern": "LC", "Near Threatened": "NT", "Vulnerable": "VU", "Endangered": "EN", "Critically Endangered": "CR",
              "Extinct in the Wild": "EW", "Extinct": "EX", "Data Deficient": "DD"}
# Counted under another species, as the Red List's API answered for the names (2026-12); its synonyms give the others.
WITHIN = {"Alcippe davidi": "Alcippe morrisonia", "Alcippe hueti": "Alcippe morrisonia", "Anser serrirostris": "Anser fabalis", "Anthus japonicus": "Anthus rubescens",
          "Larus vegae": "Larus smithsonianus", "Parus cinereus": "Parus major", "Pica serica": "Pica pica", "Saxicola maurus": "Saxicola torquatus", "Saxicola stejnegeri": "Saxicola torquatus",
          # Under these the Red List gives the split's English name as well.
          "Pericrocotus speciosus": "Pericrocotus flammeus", "Ailuroedus maculosus": "Ailuroedus melanotis"}
# What AviList or the code points at is not, or may not be, where the Red List has them; read through 2026-12-30. Better said to be
# not assessed than given another bird's category.
UNSURE = {"Stiphrornis mabirae", "Cyanoramphus hochstetteri", "Pitta abbotti", "Pitta forsteni", "Coracina mindorensis", "Coracina guillemardi", "Rhipidura semicollaris",
          "Rhipidura torrida", "Rhipidura louisiadensis", "Larus mongolicus", "Pachycephala calliope", "Pachycephala chlorura", "Turdus murinus", "Turdus mindorensis",
          "Turdus pritzbueri", "Turdus samoensis", "Turdus thomassoni", "Turdus xanthopus", "Turdus bougainvillei", "Turdus erythropleurus"}
# Assessed after the version read here, as its API answers: name, category, page.
LATER = {"Cinnyris ornatus": ("LC", "288178466/292575519")}


def source(folder):
    about = json.loads((ROOT / "ThirdParty" / folder / "SOURCE.json").read_text(encoding="utf-8")); path = ROOT / "ThirdParty" / folder / about["files"][0]["path"]
    if hashlib.sha256(path.read_bytes()).hexdigest() != about["files"][0]["sha256"]: sys.exit(f"{path.name}: another file than SOURCE.json names; update SOURCE.json for a new release first.")
    return about, path


def avilist(path):
    """AviList's species: eBird's code, name, author, the Red List's number and why it is a species."""
    ns = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
    with zipfile.ZipFile(path) as book:
        strings = ["".join(t.text or "" for t in item.iter(ns + "t")) for item in ET.fromstring(book.read("xl/sharedStrings.xml")).iter(ns + "si")]
        def cell(c):
            v = c.find(ns + "v")
            if c.get("t") == "s" and v is not None: return strings[int(v.text)]
            return "".join(t.text or "" for t in c.iter(ns + "t")) if c.get("t") == "inlineStr" else v.text if v is not None else None
        header = {}
        with book.open("xl/worksheets/sheet1.xml") as sheet:
            for _, row in ET.iterparse(sheet):
                if row.tag != ns + "row": continue
                values = {re.match("[A-Z]+", c.get("r")).group(): cell(c) for c in row.iter(ns + "c")}; row.clear()
                if not header: header = {name: column for column, name in values.items() if name}; continue
                get = lambda name: values.get(header[name]) or ""
                if get("RANK") == "species" and get("SPECIES CODE CORNELL LAB"):
                    number = re.search(r"(\d+)/?$", get("BIRDLIFE DATAZONE URL"))
                    yield get("SPECIES CODE CORNELL LAB"), (get("SCIENTIFIC NAME"), get("AUTHORITY"), number and number.group(1), get("DECISION SUMMARY").replace("\xa0", " "))


def red_list(path):
    """The birds by their number: name, author, family, category and page; and which species a synonym belongs to."""
    birds, synonyms, rows = {}, collections.defaultdict(set), []
    with zipfile.ZipFile(path) as archive:
        lines = lambda name: (line.rstrip("\n").split("\t") for line in io.TextIOWrapper(archive.open(name), encoding="utf-8", newline="\n"))
        rows = list(lines("taxon.txt"))
        for f in rows:
            if f[4] == "AVES" and f[10] == "species" and f[12] == "accepted":
                birds[f[0]] = dict(name=f"{f[7]} {f[8]}", author=f[9], family=f[6], page="/".join(re.findall(r"\d+", f[15])[-2:]))
        for f in rows:
            # A synonym has its whole name only, the author after it; a subspecies' (a third small word) says nothing of the species.
            words = f[1].split()
            if f[12] == "synonym" and f[13] in birds and len(words) > 1 and not (len(words) > 2 and re.fullmatch("[a-z-]{3,}", words[2])): synonyms[" ".join(words[:2])].add(f[13])
        for f in lines("distribution.txt"):
            if f[0] in birds and f[2] == "Global": birds[f[0]]["category"] = CATEGORIES[f[5]]
    return birds, synonyms


def plain(text): return "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c)).lower()
def stem(epithet):
    e = plain(epithet).replace("-", "")
    if e.endswith(("ensis", "ense")): return re.sub("ens(is|e)$", "ens", e)
    return e[:-2] + "r" if e.endswith("er") and len(e) > 5 else re.sub("(us|um|is|es|os|on|as|ae|ii|a|e|i|o)$", "", e)
def author(text):
    year = re.search(r"1[789]\d\d|20\d\d", text)
    return set(re.findall("[a-z]{3,}", re.sub(r"\d{4}.*", "", plain(text)))), int(year.group()) if year else 0


about, archive = source("IUCN"); _, sheet = source("AviList")
birds, synonyms = red_list(archive); names = {b["name"]: number for number, b in birds.items()}; rows = dict(avilist(sheet))
with open(sys.argv[1], encoding="utf-8-sig") as file: species = {r["species_code"]: r for r in csv.DictReader(file) if r["category"] == "species"}
family = lambda code: species[code]["family"].split(" ")[0].upper()
known = lambda code: [n for n in dict.fromkeys([species[code]["sci_name"], rows.get(code, ("",))[0]]) if n]

joined = {code: rows[code][2] for code in species if code in rows and rows[code][2] in birds}
for code in species:
    if code not in joined: joined.update({code: names[n] for n in known(code)[:1] if n in names} or {code: names[n] for n in known(code) if n in names})
taken, families = set(joined.values()), collections.defaultdict(set)
for code, number in joined.items(): families[family(code)].add(birds[number]["family"])
for code in species:
    if code in joined or code not in rows: continue
    who, year = author(rows[code][1]); stems = {stem(n.split()[1]) for n in known(code)}
    hits = [n for n, b in birds.items() if n not in taken and b["family"] in families[family(code)] and stem(b["name"].split()[1]) in stems
            and author(b["author"])[0] & who and abs(author(b["author"])[1] - year) <= 5]
    if len(hits) == 1: joined[code] = hits[0]; taken.add(hits[0]); print(f"  {species[code]['sci_name']} is {birds[hits[0]]['name']}")
if len(set(joined.values())) != len(joined): sys.exit("Two of eBird's species are joined to one of the Red List's.")

# What a split was split from, in AviList's words: the sentence has to name the split itself, and one species it is separate from.
epithets = collections.defaultdict(set)
for code, number in joined.items():
    for n in known(code) + [birds[number]["name"]]: epithets[n.split()[1]].add((n.split()[0], number))
def split_from(code):
    if code not in rows: return set()
    mine, found = {n.split()[1] for n in known(code)}, set()
    for sentence in re.split(r"(?<=[a-z)\]])\.\s+(?=[A-Z][a-z]{2,} )", rows[code][3]):
        said = re.search(r"\b(?:separate|split|distinct) from ((?:[A-Z][a-z]*\.? )?[a-z]{4,})(.*)", sentence)
        if not said or not mine & set(re.findall("[a-z]+", sentence[:said.start()])): continue
        # "separate from A (…) and B" says two.
        if re.match(r"\s*(\([^)]*\))?\s*(,|and|or)\s+(?:[A-Z][a-z]*\.? )[a-z]{4,}", said.group(2)): return set()
        genus, _, epithet = said.group(1).rpartition(" ")
        found |= {number for g, number in epithets.get(epithet, ()) if g.startswith(genus.strip(". ")) and birds[number]["family"] in families[family(code)]}
    return found
def sibling(code):
    letters = lambda c: re.sub(r"\d+$", "", c); genus = known(code)[0].split()[0]
    found = {joined[c] for c in joined if letters(c) == letters(code) and species[c]["sci_name"].split()[0] == genus and family(c) == family(code)}
    reasons = rows[code][3] if code in rows else ""
    return found if len(found) == 1 and (not reasons or all(re.search(r"\b" + birds[n]["name"].split()[1] + r"\b", reasons) for n in found)) else set()
own, within, none = [], [], []
for code, row in sorted(species.items()):
    name = row["sci_name"]
    if code in joined: b = birds[joined[code]]; own.append([code, name, b["category"], b["page"]] + ([b["name"]] if b["name"] != name else [])); continue
    if name in LATER: own.append([code, name, *LATER[name]]); continue
    under = {names[WITHIN[name]]} if name in WITHIN else set().union(*(synonyms.get(n, set()) for n in known(code)))
    told = "the Red List"
    for who, find in (("AviList", split_from), ("eBird", sibling)):
        if len(under) != 1 and name not in UNSURE: under, told = find(code), who
    if len(under) == 1: b = birds[under.pop()]; print(f"  {name} is counted under {b['name']} ({told})"); within.append([code, name, b["category"], b["page"], b["name"]])
    else: none.append([code, name])
# Names a library may still have a bird under: AviList's, the Red List's own, and eBird's of the years before (given after the first file).
current = {r["sci_name"] for r in species.values()}; also = {}
def add(name, code):
    if name and name not in current: also[name] = code if also.get(name, code) == code else None
for code in species: add(rows.get(code, ("",))[0], code)
for code, number in joined.items(): add(birds[number]["name"], code)
for earlier in sys.argv[2:]:
    with open(earlier, encoding="utf-8-sig") as file:
        for r in csv.DictReader(file):
            r = {k.lower(): v for k, v in r.items() if k}
            if r["category"] == "species" and r["species_code"] in species: add(r["sci_name"], r["species_code"])
table = dict(version=about["version"], published=about["published"], source=about["citation"], license=about["license"], own=own, within=within, none=none, also={n: c for n, c in sorted(also.items()) if c},
             others=[[b["name"], b["category"], b["page"]] for n, b in sorted(birds.items(), key=lambda b: b[1]["name"]) if n not in taken and b["name"] not in current])
text = json.dumps(table, ensure_ascii=False, separators=(",", ":")).replace("],[", "],\n[") + "\n"
OUT.write_text(text, encoding="utf-8")
print(f"{len(species)} of eBird's species: {len(own)} assessed, {len(within)} counted under another, {len(none)} not assessed; {len(table['also'])} other names, {len(table['others'])} birds eBird does not separate → {OUT.relative_to(ROOT)} ({OUT.stat().st_size // 1024} KB)")
