"""Fetch public-domain / CC0 test images from Wikimedia Commons for the Clone Cinema CI test.
Actors: paintings of imaginary sitters (tronies) — no real, identifiable living people. Plates: location photos.
Writes <out>/actors/*.jpg, <out>/plates/*.jpg and <out>/credits.txt (title, licence, URL)."""
import json, os, sys, urllib.parse, urllib.request
OUT = sys.argv[1] if len(sys.argv) > 1 else "pd"
UA = {"User-Agent": "JarvisStudiosCI/1.0 (automated test; contact via repository)"}
API = "https://commons.wikimedia.org/w/api.php"
OK = ("public domain", "pd", "cc0", "cc-zero")

def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r: return r.read()

def search(query, limit):
    q = {"action": "query", "format": "json", "generator": "search", "gsrnamespace": "6", "gsrsearch": query, "gsrlimit": str(limit),
         "prop": "imageinfo", "iiprop": "url|extmetadata|mime", "iiurlwidth": "1600"}
    data = json.loads(get(API + "?" + urllib.parse.urlencode(q)))
    pages = sorted(data.get("query", {}).get("pages", {}).values(), key=lambda p: p.get("index", 0))
    for p in pages:
        ii = (p.get("imageinfo") or [{}])[0]
        lic = ii.get("extmetadata", {}).get("LicenseShortName", {}).get("value", "").lower()
        if ii.get("mime") != "image/jpeg" or not any(k in lic for k in OK): continue
        yield p["title"], lic, ii.get("thumburl") or ii.get("url"), ii.get("descriptionurl")

def fetch(kind, queries, n):
    os.makedirs(os.path.join(OUT, kind), exist_ok=True)
    got, seen = [], set()
    for q in queries:
        try:
            for title, lic, url, page in search(q, 15):
                if title in seen: continue
                seen.add(title)
                path = os.path.join(OUT, kind, f"{len(got):02d}.jpg")
                try: open(path, "wb").write(get(url))
                except Exception as e: print("skip", title, e); continue
                got.append((path, title, lic, page)); print(kind, path, title, lic)
                if len(got) >= n: return got
        except Exception as e: print("search failed", q, e)
    return got

actors = fetch("actors", ["Johannes Vermeer tronie girl", "Vermeer Girl with a Pearl Earring", "Vermeer Study of a Young Woman",
                          "Vermeer Girl with a Red Hat", "Frans Hals tronie", "Rembrandt tronie"], 8)
plates = fetch("plates", ["palace ballroom interior photograph", "grand hall interior chandelier photograph", "cathedral nave interior photograph"], 3)
with open(os.path.join(OUT, "credits.txt"), "w") as f:
    for p, t, l, u in actors + plates: f.write(f"{os.path.basename(os.path.dirname(p))}/{os.path.basename(p)}\t{t}\t{l}\t{u}\n")
print(f"{len(actors)} actor images, {len(plates)} plates")
if len(actors) < 2 or not plates: sys.exit(1)
