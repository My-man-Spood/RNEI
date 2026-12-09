"""Build recipes.lua for RNEI from the RuneScape Wiki's `recipe` bucket.

Usage:
    python tools/build_recipes.py            # download (if not cached) + build
    python tools/build_recipes.py --refresh  # re-download, then build

The whole bucket (~16k rows) is fetched in a handful of paged requests; see
wiki.py for the politeness rules and the download cache. The plugin shows an
attribution line next to recipe data (CC BY-NC-SA 3.0).
"""
import json
import os

from wiki import ROOT, clean, download_bucket, lua_header, num, write_lua_list

OUT = os.path.join(ROOT, "recipes.lua")
USER_AGENT = "RNEI-recipe-export/1.0 (RuneScape plugin; one-off bulk export of the recipe bucket)"
FIELDS = ["page_name", "page_name_sub", "production_json"]


def item_list(entries):
    """[{name, quantity}, ...] -> [[name, qty], ...]; qty stays text if not a number."""
    out = []
    for e in entries or []:
        name = clean(e.get("name") or e.get("page") or "")
        if not name:
            continue
        q = num(e.get("quantity"))
        out.append([name, q if q is not None else str(e.get("quantity") or "")])
    return out


def joined(value):
    """Some recipes give lists ("tools": [...], "facilities": [...])."""
    if isinstance(value, list):
        return ", ".join(clean(x) for x in value if x)
    return clean(value)


def skill_list(skills):
    return [[clean(s["name"]), num(s.get("level")), num(s.get("experience"))]
            for s in skills or [] if s.get("name")]


def process(production):
    """(display name, wiki page) of the recipe's process: a spell / ritual /
    action like "Bones to Bananas", or a link like
    "Penance egg paint#Blue|Penance Egg Paint (Blue)"."""
    raw = str(production.get("process") or "").strip()
    if not raw:
        return "", ""
    target, _, shown = raw.partition("|")
    page = clean(target.split("#")[0])
    return clean(shown or target.split("#")[0]), page


def members_flag(production):
    members = str(production.get("members") or "").lower()
    return {"yes": True, "no": False}.get(members)


def convert(rows):
    """Bucket rows -> (recipe dicts, number of rows with bad JSON)."""
    recipes, bad = [], 0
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
        process_name, process_page = process(p)
        recipes.append({
            "o": outputs,                                          # outputs {name, qty}
            "m": item_list(p.get("materials")),                    # materials {name, qty}
            "f": clean(p.get("facility")) or joined(p.get("facilities")),  # e.g. Anvil
            "t": clean(p.get("tool")) or joined(p.get("tools")),           # e.g. Hammer
            "p": process_name,                                     # e.g. Bake Pie
            "pp": process_page if process_page != process_name else "",
            "s": skill_list(p.get("skills")),                      # {name, level, xp}
            "q": clean(p.get("quest")),                            # quest requirement
            "x": clean(p.get("method")),                           # method / notes
            "mem": members_flag(p),
            "pg": clean(row.get("page_name_sub") or row.get("page_name")),
        })
    return recipes, bad


def main():
    recipes, bad = convert(download_bucket("recipe", FIELDS, USER_AGENT))
    header = lua_header("build_recipes.py", f"{len(recipes)} recipes", [
        "Fields: o=outputs m=materials {name,qty}; f=facility t=tool;",
        "        s=skills {name,level,xp}; q=quest x=method mem=members pg=wiki page;",
        "        p=process (spell / ritual) pp=its wiki page if different",
    ])
    write_lua_list(OUT, header, recipes)
    if bad:
        print(f"{bad} rows with bad JSON skipped")


if __name__ == "__main__":
    main()
