"""Download icons for recipe processes (spells, rituals...) from the RuneScape
Wiki into resources/processes/<slug>.png.

Usage:  python tools/fetch_process_icons.py

Polite: first asks the wiki API which candidate files exist (50 titles per
request), then downloads only those, one at a time with a pause. Icons already
on disk are skipped. Uses the cached recipe download (tools/cache), so run
build_recipes.py first.
"""
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_recipes import convert, API  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_DIR = os.path.join(ROOT, "resources", "processes")
USER_AGENT = "RNEI-process-icons/1.0 (RuneScape plugin; one-off download of spell/process icons)"
PAUSE = 1.0
SKIP = {"use", "decanting"}  # generic actions, no icon


def slug(name):
    """Same rule as itembrowser.lua processSlug()."""
    return re.sub(r"[^a-z0-9]+", "_", name.lower()).strip("_")


def base_name(name):
    """'Enchant Crossbow Bolt (Opal)' -> 'Enchant Crossbow Bolt'"""
    return re.sub(r"\s*\([^)]*\)\s*$", "", name)


def get_json(params):
    url = API + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        return json.loads(resp.read().decode("utf-8"))


def existing_files(titles):
    """title -> image url, for the titles that exist (50 per request)."""
    found = {}
    for i in range(0, len(titles), 50):
        batch = titles[i:i + 50]
        data = get_json({"action": "query", "format": "json", "prop": "imageinfo",
                         "iiprop": "url", "titles": "|".join(batch)})
        q = data.get("query", {})
        # the API normalises titles (underscores, capitalisation): map back
        norm = {n["to"]: n["from"] for n in q.get("normalized", [])}
        for page in q.get("pages", {}).values():
            info = page.get("imageinfo")
            if info:
                found[norm.get(page["title"], page["title"])] = info[0]["url"]
        time.sleep(PAUSE)
    return found


def main():
    with open(os.path.join(HERE, "cache", "recipe_bucket.json"), encoding="utf-8") as f:
        recipes, _ = convert(json.load(f))
    # process display name -> wiki page name (icon files follow the page name)
    procs = {}
    for r in recipes:
        if r["p"] and r["p"].lower() not in SKIP:
            procs[r["p"]] = r["pp"] or r["p"]
    os.makedirs(OUT_DIR, exist_ok=True)
    # look up each page and, for "X (variant)" pages, the plain "X" too; the
    # plugin tries <slug(page)>.png first, then <slug(base)>.png
    names = set()
    for page in procs.values():
        names.add(page)
        if base_name(page) != page:
            names.add(base_name(page))
    have = lambda n: os.path.exists(os.path.join(OUT_DIR, slug(n) + ".png"))
    todo = {}
    for page in names:
        if have(page) or have(base_name(page)):
            continue
        todo[page] = os.path.join(OUT_DIR, slug(page) + ".png")
    print(f"{len(procs)} processes, {len(todo)} icons to look up")
    if not todo:
        return
    # candidate file names, in order of preference
    cands = {page: [f"File:{page} icon.png", f"File:{page}.png"] for page in todo}
    found = existing_files(sorted({c for cs in cands.values() for c in cs}))
    got, missing = 0, []
    for page, out in sorted(todo.items()):
        url = next((found[c] for c in cands[page] if c in found), None)
        if not url:
            missing.append(page)
            continue
        req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = resp.read()
        if not data.startswith(b"\x89PNG"):
            missing.append(page + " (not a png)")
            continue
        with open(out, "wb") as f:
            f.write(data)
        got += 1
        time.sleep(PAUSE)
    # a variant whose base icon was found isn't really missing
    missing = [m for m in missing if not have(base_name(m))]
    print(f"downloaded {got}; no icon found for {len(missing)}:")
    for m in missing:
        print("   ", m)


if __name__ == "__main__":
    main()
