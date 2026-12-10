"""Build items.lua (wiki-only item info, by item id) and prices.lua (Grand
Exchange prices, by item name) for RNEI from the RuneScape Wiki.

Items come from the `infobox_item` bucket. Only fields the game's own API
doesn't give are kept: tradeable, stackable, members, value, buy limit,
equip and destroy options are read from the client (config.Obj).

Prices come from the wiki's GE price module (Module:GEPrices/data.json):
one small file the wiki keeps up to date. It is the same file the plugin
can download itself later, so prices.lua uses its names as keys.

Usage:
    python tools/build_items.py            # download (if not cached) + build
    python tools/build_items.py --refresh  # re-download, then build

See wiki.py for the politeness rules and the download cache.
Data licence: RuneScape Wiki content, CC BY-NC-SA 3.0.
"""
import json
import os
import re
import urllib.request

from wiki import (CACHE_DIR, ROOT, clean, download_bucket, lua_header, lua_val, num,
                  refresh_requested)

USER_AGENT = "RNEI-items-export/1.0 (RuneScape plugin; bulk export of item infoboxes and GE prices)"
PRICES_URL = "https://runescape.wiki/w/Module:GEPrices/data.json?action=raw"

# page_name_sub is only needed to page through the bucket in order.
ITEM_FIELDS = ["page_name_sub", "item_id", "examine", "noteable", "disassembleable", "weight",
               "bankable", "lendable", "stacks_in_bank", "kept_on_death",
               "high_alchemy_value", "low_alchemy_value"]


def flag(row, field):
    """Bucket booleans: true comes back as "" (or True), false leaves the
    field out. Only true is written; missing means false."""
    value = row.get(field)
    return True if value is True or value == "" else None


# ---------------------------------------------------------------------------
# Items
# ---------------------------------------------------------------------------
LINE_BREAK = re.compile(r"<br\s*/?>|\n", re.IGNORECASE)
BULLET = re.compile(r"^(?:\*|&bull;|\u2022|-)+\s*")
# rendered footnote markers ("[source needed]") and category links
WIKI_NOISE = re.compile(r"<sup\b.*?</sup>|<ref\b.*?(?:</ref>|/>)|\[\[Category:[^\]]*\]\]",
                        re.IGNORECASE | re.DOTALL)


def examine_lines(text):
    """Examines with several parts (one per situation or item state) come
    as wiki bullets and <br> / newline breaks: one line each, joined with
    "\n" for the plugin to show on separate lines."""
    lines = []
    for part in LINE_BREAK.split(WIKI_NOISE.sub("", str(text or ""))):
        part = BULLET.sub("", part.replace("'''&bull;'''", "&bull;").strip())
        part = clean(part)
        part = BULLET.sub("", part)     # a bullet left after removing markup
        if part:
            lines.append(part)
    return "\n".join(lines)


def item_entry(row):
    """The wiki-only info of one infobox version, with short field names."""
    return {
        "e": examine_lines(row.get("examine")),    # examine text, lines split by "\n"
        "no": flag(row, "noteable"),            # noteable
        "di": clean(row.get("disassembleable")),    # disassembly: true / false / restricted / N/A
        "w": num(row.get("weight")),                # weight in kg
        "b": flag(row, "bankable"),             # bankable
        "l": flag(row, "lendable"),             # lendable
        "sb": flag(row, "stacks_in_bank"),      # stacks in the bank
        "ha": num(row.get("high_alchemy_value")),  # high alchemy value (some items, e.g. runes,
        "la": num(row.get("low_alchemy_value")),   # don't follow the 60% / 40% rule)
        "k": clean(row.get("kept_on_death")),       # kept on death: always / reclaimable / never / safe ...
    }


def build_items():
    rows = download_bucket("infobox_item", ITEM_FIELDS, USER_AGENT)
    by_id, repeated = {}, 0
    for row in rows:
        entry = {k: v for k, v in item_entry(row).items() if v is not None and v != ""}
        if not entry:
            continue
        for item_id in row.get("item_id") or []:
            item_id = num(item_id)
            if not isinstance(item_id, int):
                continue
            if item_id in by_id:
                repeated += 1    # two infobox versions claim one id: the first is kept
                continue
            by_id[item_id] = entry
    if repeated:
        print(f"infobox_item: {repeated} ids listed by more than one version (first kept)")

    path = os.path.join(ROOT, "items.lua")
    header = lua_header("build_items.py", f"{len(by_id)} item ids", [
        "[id] = { e=examine (lines split by \\n) no=noteable di=disassembly w=weight b=bankable l=lendable",
        "         sb=stacks in bank ha=high alch la=low alch k=kept on death }",
        "no / b / l / sb are only written when true; other fields missing = unknown",
    ])
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(header)
        f.write("return {\n")
        for item_id in sorted(by_id):
            f.write(f"[{item_id}]=" + lua_val(by_id[item_id]) + ",\n")
        f.write("}\n")
    print(f"wrote {path}: {len(by_id)} ids, {os.path.getsize(path) / 1024 / 1024:.1f} MB")


# ---------------------------------------------------------------------------
# Prices
# ---------------------------------------------------------------------------
def download_prices():
    """The GE price file, from tools/cache/ge_prices.json unless --refresh."""
    cache_path = os.path.join(CACHE_DIR, "ge_prices.json")
    if not refresh_requested() and os.path.exists(cache_path):
        print("ge prices: using cached download; pass --refresh to re-download")
        with open(cache_path, encoding="utf-8") as f:
            return json.load(f)
    req = urllib.request.Request(PRICES_URL, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    os.makedirs(CACHE_DIR, exist_ok=True)
    with open(cache_path, "w", encoding="utf-8") as f:
        json.dump(data, f)
    return data


def build_prices():
    data = download_prices()
    updated = data.get("%LAST_UPDATE_F%", "")
    prices = {name: price for name, price in data.items()
              if not name.startswith("%") and isinstance(price, (int, float))}

    path = os.path.join(ROOT, "prices.lua")
    header = lua_header("build_items.py", f"{len(prices)} GE prices, wiki update {updated}", [
        "u = when the wiki last updated the prices; p[item name] = price in coins",
    ])
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(header)
        f.write("local p = {\n")
        for name in sorted(prices):
            f.write("[" + lua_val(clean(name)) + "]=" + lua_val(prices[name]) + ",\n")
        f.write("}\nreturn { u = " + lua_val(updated) + ", p = p }\n")
    print(f"wrote {path}: {len(prices)} prices, {os.path.getsize(path) / 1024:.0f} KB")


if __name__ == "__main__":
    build_items()
    build_prices()
