"""Build recipes.lua for RNEI from the RuneScape Wiki's `recipe` bucket.

Usage:
    python tools/build_recipes.py            # download (if not cached) + build
    python tools/build_recipes.py --refresh  # re-download, then build

Politeness: the whole bucket (~16k rows) is fetched in a handful of paged
requests, one at a time with a pause between them, using a descriptive
User-Agent as the wiki asks (https://runescape.wiki/w/Help:APIs). The raw
download is cached in tools/cache/ so rebuilding never re-downloads.

Data licence: RuneScape Wiki content is CC BY-NC-SA 3.0. The plugin shows an
attribution line next to recipe data.
"""
import html
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
CACHE = os.path.join(HERE, "cache", "recipe_bucket.json")
OUT = os.path.join(ROOT, "recipes.lua")

API = "https://runescape.wiki/api.php"
USER_AGENT = "RNEI-recipe-export/1.0 (RuneScape plugin; one-off bulk export of the recipe bucket)"
PAUSE_SECONDS = 2.0


def query(limit, offset):
    lua = (
        "bucket('recipe')"
        ".select('page_name','page_name_sub','production_json')"
        ".orderBy('page_name_sub','asc')"
        f".limit({limit}).offset({offset}).run()"
    )
    url = API + "?" + urllib.parse.urlencode(
        {"action": "bucket", "format": "json", "query": lua})
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    if "error" in data:
        raise RuntimeError(str(data["error"]))
    return data.get("bucket", [])


def download():
    rows = []
    limit = 5000
    offset = 0
    while True:
        try:
            page = query(limit, offset)
        except Exception as e:  # big pages may hit the 2s query limit
            if limit > 500:
                print(f"limit {limit} failed ({e}); retrying with 500")
                limit = 500
                time.sleep(PAUSE_SECONDS)
                continue
            raise
        rows.extend(page)
        print(f"offset {offset}: {len(page)} rows (total {len(rows)})")
        if len(page) < limit:
            break
        offset += limit
        time.sleep(PAUSE_SECONDS)
    os.makedirs(os.path.dirname(CACHE), exist_ok=True)
    with open(CACHE, "w", encoding="utf-8") as f:
        json.dump(rows, f)
    return rows


# ---------------------------------------------------------------------------
# Conversion to a compact Lua table
# ---------------------------------------------------------------------------
def num(v):
    try:
        f = float(str(v).replace(",", ""))
        return int(f) if f.is_integer() else f
    except (TypeError, ValueError):
        return None


def lua_str(s):
    s = str(s)
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "") + '"'


def lua_val(v):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, list):
        return "{" + ",".join(lua_val(x) for x in v) + "}"
    if isinstance(v, dict):
        parts = []
        for k, x in v.items():
            if x is None or x == "" or x == []:
                continue
            parts.append(f"{k}={lua_val(x)}")
        return "{" + ",".join(parts) + "}"
    return lua_str(v)


def clean(text):
    """Strip wiki markup for in-game display. '<' must go: the client parses
    <...> as text formatting tags."""
    t = str(text or "")
    t = re.sub(r"\[\[(?:[^|\]]*\|)?([^\]]*)\]\]", r"\1", t)   # [[a|b]] -> b, [[a]] -> a
    t = re.sub(r"\{\{[^}]*\}\}", "", t)                       # {{templates}}
    t = re.sub(r"<[^>]*>", "", t)                             # html tags
    t = html.unescape(t)
    t = t.replace("'''", "").replace("''", "")
    t = t.replace("<", "(").replace(">", ")")
    # the game font may lack typographic characters; use plain ASCII
    for u, r in (("–", "-"), ("—", "-"), ("‘", "'"), ("’", "'"),
                 ("“", '"'), ("”", '"'), ("…", "..."), ("×", "x")):
        t = t.replace(u, r)
    return re.sub(r"\s+", " ", t).strip()


def item_list(entries):
    out = []
    for e in entries or []:
        name = clean(e.get("name") or e.get("page") or "")
        if not name:
            continue
        q = num(e.get("quantity"))
        out.append([name, q if q is not None else str(e.get("quantity") or "")])
    return out


def convert(rows):
    recipes = []
    bad = 0
    for row in rows:
        raw = row.get("production_json")
        if not raw:
            continue
        try:
            p = json.loads(raw)
        except json.JSONDecodeError:
            bad += 1
            continue
        outputs = item_list(p.get("outputs"))
        if not outputs:
            continue
        skills = []
        for s in p.get("skills") or []:
            if s.get("name"):
                skills.append([clean(s["name"]), num(s.get("level")), num(s.get("experience"))])
        members = str(p.get("members") or "").lower()
        # some recipes give lists ("tools": [...], "facilities": [...]) instead
        def joined(v):
            if isinstance(v, list):
                return ", ".join(clean(x) for x in v if x)
            return clean(v)
        facility = clean(p.get("facility")) or joined(p.get("facilities"))
        tool = clean(p.get("tool")) or joined(p.get("tools"))
        # process: a spell / ritual / action, e.g. "Bones to Bananas", or a
        # link like "Penance egg paint#Blue|Penance Egg Paint (Blue)"
        proc_raw = str(p.get("process") or "").strip()
        proc_page, proc_name = "", ""
        if proc_raw:
            target, _, shown = proc_raw.partition("|")
            proc_page = clean(target.split("#")[0])
            proc_name = clean(shown or target.split("#")[0])
        recipes.append({
            "o": outputs,                                   # outputs  {name, qty}
            "m": item_list(p.get("materials")),             # materials {name, qty}
            "f": facility,                                  # facility e.g. Anvil
            "t": tool,                                      # tool e.g. Hammer
            "p": proc_name,                                 # process e.g. Bake Pie
            "pp": proc_page if proc_page != proc_name else "",  # process wiki page
            "s": skills,                                    # skills {name, level, xp}
            "q": clean(p.get("quest")),                     # quest requirement
            "x": clean(p.get("method")),                    # method / notes
            "mem": True if members == "yes" else (False if members == "no" else None),
            "pg": clean(row.get("page_name_sub") or row.get("page_name")),
        })
    return recipes, bad


def write_lua(recipes):
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Generated by tools/build_recipes.py - do not edit by hand.\n")
        f.write("-- Recipe data from the RuneScape Wiki (runescape.wiki), CC BY-NC-SA 3.0.\n")
        f.write(f"-- {len(recipes)} recipes, built {time.strftime('%Y-%m-%d')}.\n")
        f.write("-- Fields: o=outputs m=materials {name,qty}; f=facility t=tool;\n")
        f.write("--         s=skills {name,level,xp}; q=quest x=method mem=members pg=wiki page;\n")
        f.write("--         p=process (spell / ritual) pp=its wiki page if different\n")
        f.write("return {\n")
        for r in recipes:
            f.write(lua_val(r) + ",\n")
        f.write("}\n")


def main():
    if "--refresh" in sys.argv or not os.path.exists(CACHE):
        rows = download()
    else:
        with open(CACHE, encoding="utf-8") as f:
            rows = json.load(f)
        print(f"using cached download ({len(rows)} rows); pass --refresh to re-download")
    recipes, bad = convert(rows)
    write_lua(recipes)
    size = os.path.getsize(OUT) / 1024 / 1024
    print(f"wrote {OUT}: {len(recipes)} recipes, {size:.1f} MB ({bad} rows with bad JSON skipped)")


if __name__ == "__main__":
    main()
