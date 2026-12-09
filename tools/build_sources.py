"""Build shops.lua and drops.lua for RNEI from the RuneScape Wiki buckets
`storeline` (shop stock) and `dropsline` (monster drops).

Usage:
    python tools/build_sources.py            # download (if not cached) + build
    python tools/build_sources.py --refresh  # re-download, then build

See wiki.py for the politeness rules and the download cache.
Data licence: RuneScape Wiki content, CC BY-NC-SA 3.0.
"""
import json
import os

from wiki import ROOT, clean, download_bucket, lua_header, lua_val, num, write_lua_list

USER_AGENT = "RNEI-sources-export/1.0 (RuneScape plugin; one-off bulk export of shop and drop buckets)"
SHOP_FIELDS = ["page_name", "page_name_sub", "sold_item", "store_sell_price", "store_currency",
               "store_stock", "store_location", "is_members_only", "is_historical"]
DROP_FIELDS = ["page_name", "page_name_sub", "item_name", "drop_json"]


def first(value):
    if isinstance(value, list):
        return value[0] if value else None
    return value


# ---------------------------------------------------------------------------
# Shops
# ---------------------------------------------------------------------------
def shop_entry(row):
    item = clean(row.get("sold_item"))
    shop = clean(row.get("page_name")).split("#")[0]
    if not item or not shop or row.get("is_historical") is True:
        return None
    stock = clean(row.get("store_stock"))
    members = row.get("is_members_only")
    return {
        "i": item,                                       # item sold
        "s": shop,                                       # shop name
        "p": num(row.get("store_sell_price")),           # price the shop sells at
        "c": clean(first(row.get("store_currency"))),    # currency, e.g. coins
        "k": num(stock) if num(stock) is not None else stock,  # stock
        "l": clean(row.get("store_location")),           # location
        "mem": members if isinstance(members, bool) else None,
    }


def build_shops():
    rows = download_bucket("storeline", SHOP_FIELDS, USER_AGENT)
    entries = [e for e in map(shop_entry, rows) if e]
    header = lua_header("build_sources.py", f"{len(entries)} entries",
                        ["Fields: i=item s=shop p=price c=currency k=stock l=location mem=members"])
    write_lua_list(os.path.join(ROOT, "shops.lua"), header, entries)


# ---------------------------------------------------------------------------
# Drops
# ---------------------------------------------------------------------------
def monster_name(name):
    """Wiki sub-pages: "Dwarf#Keldagrim" -> "Dwarf (Keldagrim)"."""
    base, _, variant = name.partition("#")
    return f"{base} ({variant})" if variant else base


def read_drops(rows):
    """[(item, monster, rarity, quantity), ...] and the number of rows with bad JSON."""
    drops, bad = [], 0
    for row in rows:
        monster = clean(row.get("page_name"))
        item = clean(row.get("item_name"))
        if not monster or not item or "(historical)" in monster.lower():
            continue
        rarity, quantity = "", ""
        if row.get("drop_json"):
            try:
                details = json.loads(row["drop_json"])
                rarity = clean(details.get("Rarity"))
                quantity = clean(details.get("Drop Quantity"))
                if details.get("Dropped from"):
                    monster = clean(details["Dropped from"])
            except json.JSONDecodeError:
                bad += 1
        drops.append((item, monster_name(monster), rarity, quantity))
    return drops, bad


def group_drops(drops):
    """Compact layout: monster names stored once, drops grouped by item:
        monsters = [name, ...]
        by_item["Bones"] = [[monster index (1-based), rarity?, quantity?], ...]
    quantity is left out when it's "1", rarity when unknown."""
    monsters, index_of, by_item = [], {}, {}
    for item, monster, rarity, quantity in drops:
        if monster not in index_of:
            monsters.append(monster)
            index_of[monster] = len(monsters)
        entry = [index_of[monster]]
        has_quantity = quantity and quantity != "1"
        if rarity and rarity.lower() != "unknown":
            entry.append(rarity)
        elif has_quantity:
            entry.append(None)   # keeps quantity in third place
        if has_quantity:
            entry.append(quantity)
        by_item.setdefault(item, []).append(entry)
    return monsters, by_item


def build_drops():
    drops, bad = read_drops(download_bucket("dropsline", DROP_FIELDS, USER_AGENT))
    if bad:
        print(f"dropsline: {bad} rows with bad JSON")
    monsters, by_item = group_drops(drops)

    path = os.path.join(ROOT, "drops.lua")
    header = lua_header("build_sources.py",
                        f"{len(drops)} drops of {len(by_item)} items from {len(monsters)} monsters", [
                            "n = monster names; d[item] = { {monster index, rarity?, quantity?}, ... }",
                            "(rarity/quantity missing = unknown / 1)",
                        ])
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(header)
        f.write("local n = {\n")
        for name in monsters:
            f.write(lua_val(name) + ",\n")
        f.write("}\nlocal d = {\n")
        for item, entries in by_item.items():
            f.write("[" + lua_val(item) + "]=" + lua_val(entries) + ",\n")
        f.write("}\nreturn { n = n, d = d }\n")
    print(f"wrote {path}: {len(drops)} drops, {os.path.getsize(path) / 1024 / 1024:.1f} MB")


if __name__ == "__main__":
    build_shops()
    build_drops()
