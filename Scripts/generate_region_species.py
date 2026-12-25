#!/usr/bin/env python3
"""Makes Sources/NatureAtlasApp/Resources/region-species.json: which birds are recorded in which country, for ordering the
bird model's candidates without an eBird API key.

From the eBird Observation Dataset as the Cornell Lab of Ornithology publishes it on GBIF (CC BY 4.0, which allows passing it on
with its source named; eBird's own API lists may not be). One question a country, which GBIF answers with the names and how many
records each has; nothing else is downloaded, about 7 MB in all. Answers are kept in --answers, so a run cut short goes on.

  python3 -I Scripts/generate_region_species.py --answers <folder> --taxonomy <eBird taxonomy .csv> [<an earlier one> ...]

A name is matched to eBird's species code by the taxonomies given, the first that has it. Names of no species (hybrids, "sp.",
domestic forms) are left out. A species with few records in a country is kept apart (after the "|"): possible, not likely.
"""
import argparse, concurrent.futures, csv, datetime, hashlib, json, pathlib, subprocess, sys, time, urllib.parse

ROOT = pathlib.Path(__file__).resolve().parent.parent
DATASET = "4fa7b334-ce0d-4e88-aaae-2e0c138d049e"
API = "https://api.gbif.org/v1/"
# Fewer records than this, and less than this share of the country's: an escaped bird, a rare guest, a slip of the finger.
FEW, SHARE = 10, 1e-5

parser = argparse.ArgumentParser(); parser.add_argument("--answers", required=True, type=pathlib.Path)
parser.add_argument("--taxonomy", required=True, nargs="+", type=pathlib.Path); args = parser.parse_args()
args.answers.mkdir(parents=True, exist_ok=True)

def ask(name, path, **query):
    file = args.answers / (name + ".json")
    if file.exists():
        return json.loads(file.read_text())
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    for attempt in range(5):
        try:
            # The system's curl, which has the Mac's certificates (python.org's Python may have none).
            data = subprocess.run(["/usr/bin/curl", "-fsS", "--max-time", "90", "-A", "region-species-table/1.0", url], check=True, capture_output=True).stdout
            value = json.loads(data); file.write_bytes(data); time.sleep(0.3); return value
        except Exception as error:
            if attempt == 4: raise
            print("再试", name, error, file=sys.stderr); time.sleep(3 * (attempt + 1))

def counts(answer):
    return {item["name"]: item["count"] for item in answer["facets"][0]["counts"]}

about = ask("dataset", "dataset/" + DATASET)
assert "licenses/by/4.0" in about["license"], "许可变了：" + about["license"]
countries = counts(ask("countries", "occurrence/search", datasetKey=DATASET, limit=0, facet="country", facetLimit=400))
with concurrent.futures.ThreadPoolExecutor(3) as pool:
    names = dict(zip(countries, pool.map(lambda code: counts(ask("country-" + code, "occurrence/search", datasetKey=DATASET, country=code, limit=0,
                                                                facet="verbatimScientificName", facetLimit=9000)), countries)))
codes = {}
for table in args.taxonomy:
    with open(table, encoding="utf-8-sig") as file:
        for row in csv.DictReader(file):
            name = {key.lower(): value for key, value in row.items()}
            if name["category"] == "species": codes.setdefault(name["sci_name"].lower(), name["species_code"])
species, lists, unknown = {}, {}, {}
for country, found in sorted(names.items()):
    total = sum(found.values()); often, seldom = set(), set()
    for name, count in found.items():
        code = codes.get(name) or codes.get(" ".join(name.split()[:2]) if len(name.split()) == 3 and "/" not in name and " x " not in name else "")
        if code is None: unknown[name] = unknown.get(name, 0) + count; continue
        (seldom if count < FEW and count < total * SHARE * 10 and total > 5000 else often).add(species.setdefault(code, len(species)))
    seldom -= often
    lists[country] = (sorted(often), sorted(seldom))
order = sorted(species, key=species.get)
def packed(numbers):
    # Steps from one number to the next, base 36: a third of the size.
    digits, text, last = "0123456789abcdefghijklmnopqrstuvwxyz", [], 0
    for number in numbers:
        step, word = number - last, ""
        while True:
            step, rest = divmod(step, 36); word = digits[rest] + word
            if not step: break
        text.append(word); last = number
    return " ".join(text)
result = {"source": "eBird Observation Dataset, Cornell Lab of Ornithology, via GBIF.org", "doi": "10.15468/aomfnb", "license": "CC BY 4.0", "published": about["pubDate"][:10],
          "retrieved": datetime.date.today().isoformat(), "species": " ".join(order), "countries": {c: packed(a) + ("|" + packed(b) if b else "") for c, (a, b) in lists.items()}}
out = ROOT / "Sources/NatureAtlasApp/Resources/region-species.json"
data = (json.dumps(result, ensure_ascii=False, indent=0, sort_keys=True) + "\n").encode(); out.write_bytes(data)
print(f"{len(lists)} 个国家和地区，{len(order)} 种，{len(data) // 1024} KB，sha256 {hashlib.sha256(data).hexdigest()}")
print("没有对上的名字", len(unknown), sorted(unknown.items(), key=lambda x: -x[1])[:12])
