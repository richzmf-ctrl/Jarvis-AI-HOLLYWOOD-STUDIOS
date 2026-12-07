"""Fetch public-domain / CC0 test images from Wikimedia Commons for the Clone Cinema CI test.
Actors: one public-domain portrait PAINTING per query (distinct works, no living people).
Plates: real location PHOTOGRAPHS (camera EXIF required), public domain / CC0 / CC BY / CC BY-SA, credited.
Writes <out>/actors/*.jpg, <out>/plates/*.jpg and <out>/credits.txt (title, licence, URL)."""
import json, os, sys, urllib.parse, urllib.request
OUT = sys.argv[1] if len(sys.argv) > 1 else "pd"
UA = {"User-Agent": "JarvisStudiosCI/1.0 (automated test; contact via repository)"}
API = "https://commons.wikimedia.org/w/api.php"
PD = ("public domain", "pd", "cc0", "cc-zero")
ATTRIB = PD + ("cc by", "cc-by")
NOT_PHOTO = ("painting", "drawing", "engraving", "print", "illustration", "lithograph", "etching", "watercolor", "sketch")

def get(url):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=60) as r: return r.read()

def search(query, limit, photo=False):
    q = {"action": "query", "format": "json", "generator": "search", "gsrnamespace": "6", "gsrsearch": query, "gsrlimit": str(limit),
         "prop": "imageinfo", "iiprop": "url|extmetadata|mime|size|metadata", "iiurlwidth": "1600"}
    data = json.loads(get(API + "?" + urllib.parse.urlencode(q)))
    pages = sorted(data.get("query", {}).get("pages", {}).values(), key=lambda p: p.get("index", 0))
    for p in pages:
        ii = (p.get("imageinfo") or [{}])[0]
        em = ii.get("extmetadata", {})
        lic = em.get("LicenseShortName", {}).get("value", "").lower()
        if ii.get("mime") != "image/jpeg" or not any(k in lic for k in (ATTRIB if photo else PD)): continue
        if photo:
            meta = {m.get("name"): m.get("value") for m in (ii.get("metadata") or []) if isinstance(m, dict)}
            cats = (em.get("Categories", {}).get("value", "") + " " + p["title"]).lower()
            if "Model" not in meta or any(w in cats for w in NOT_PHOTO): continue   # must be a camera photograph
            if ii.get("width", 0) < 1600 or ii.get("width", 0) < ii.get("height", 1): continue  # landscape, film-sized
        artist = em.get("Artist", {}).get("value", "")
        import re; artist = re.sub(r"<[^>]+>", "", artist).strip()[:80]
        yield p["title"], lic + (f" — {artist}" if artist else ""), ii.get("thumburl") or ii.get("url"), ii.get("descriptionurl")

def fetch(kind, queries, n, per_query, photo=False):
    os.makedirs(os.path.join(OUT, kind), exist_ok=True)
    got, seen = [], set()
    for q in queries:
        taken = 0
        try:
            for title, lic, url, page in search(q, 25, photo):
                if taken >= per_query: break
                if title in seen: continue
                seen.add(title)
                path = os.path.join(OUT, kind, f"{len(got):02d}.jpg")
                try: open(path, "wb").write(get(url))
                except Exception as e: print("skip", title, e); continue
                got.append((path, title, lic, page)); taken += 1; print(kind, path, title, lic)
                if len(got) >= n: return got
        except Exception as e: print("search failed", q, e)
    return got

# One image per query, so every "actor" is a different painted sitter (no duplicate scans of one artwork).
actors = fetch("actors", ["Vermeer Girl with a Pearl Earring", "Vermeer Study of a Young Woman", "Frans Hals Laughing Boy",
                          "Rembrandt Saskia portrait", "Greuze portrait young girl", "Petrus Christus Portrait of a Young Girl",
                          "Rembrandt self-portrait 1659", "Vigee Le Brun self-portrait"], 8, per_query=1)
plates = fetch("plates", ["palace ballroom interior", "grand hall interior chandelier", "library interior reading room",
                          "museum hall interior", "cathedral nave interior"], 4, per_query=1, photo=True)
with open(os.path.join(OUT, "credits.txt"), "w") as f:
    for p, t, l, u in actors + plates: f.write(f"{os.path.basename(os.path.dirname(p))}/{os.path.basename(p)}\t{t}\t{l}\t{u}\n")
print(f"{len(actors)} actor images, {len(plates)} plates")
if len(actors) < 2 or not plates: sys.exit(1)
