"""Shared helpers for the RNEI build scripts: polite downloads of RuneScape
Wiki "buckets" (structured page data), wiki-text cleanup, and Lua output.

Politeness (https://runescape.wiki/w/Help:APIs): paged requests one at a
time with a pause between them, a descriptive User-Agent, and every raw
download cached in tools/cache/ so rebuilding never re-downloads.

Data licence: RuneScape Wiki content is CC BY-NC-SA 3.0.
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
CACHE_DIR = os.path.join(HERE, "cache")

API = "https://runescape.wiki/api.php"
PAUSE_SECONDS = 2.0
PAGE_SIZE = 5000
SMALL_PAGE_SIZE = 500   # fallback when a big page hits the wiki's 2 s query limit


def refresh_requested():
    return "--refresh" in sys.argv


# ---------------------------------------------------------------------------
# Downloading
# ---------------------------------------------------------------------------
def get_json(params, user_agent, timeout=60):
    url = API + "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": user_agent})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def query_bucket(bucket, fields, limit, offset, user_agent):
    selected = ",".join(f"'{f}'" for f in fields)
    lua = (f"bucket('{bucket}').select({selected})"
           f".orderBy('page_name_sub','asc').limit({limit}).offset({offset}).run()")
    data = get_json({"action": "bucket", "format": "json", "query": lua}, user_agent, timeout=90)
    if "error" in data:
        raise RuntimeError(str(data["error"]))
    return data.get("bucket", [])


def download_bucket(bucket, fields, user_agent):
    """All rows of a bucket, from tools/cache/<bucket>_bucket.json if it's
    there (unless --refresh was given), else from the wiki."""
    cache_path = os.path.join(CACHE_DIR, f"{bucket}_bucket.json")
    if not refresh_requested() and os.path.exists(cache_path):
        with open(cache_path, encoding="utf-8") as f:
            rows = json.load(f)
        print(f"{bucket}: using cached download ({len(rows)} rows); pass --refresh to re-download")
        return rows

    rows, limit, offset = [], PAGE_SIZE, 0
    while True:
        try:
            page = query_bucket(bucket, fields, limit, offset, user_agent)
        except Exception as e:
            if limit > SMALL_PAGE_SIZE:
                print(f"{bucket}: limit {limit} failed ({e}); retrying with {SMALL_PAGE_SIZE}")
                limit = SMALL_PAGE_SIZE
                time.sleep(PAUSE_SECONDS)
                continue
            raise
        rows.extend(page)
        print(f"{bucket}: offset {offset}: {len(page)} rows (total {len(rows)})")
        if len(page) < limit:
            break
        offset += limit
        time.sleep(PAUSE_SECONDS)

    os.makedirs(CACHE_DIR, exist_ok=True)
    with open(cache_path, "w", encoding="utf-8") as f:
        json.dump(rows, f)
    return rows


# ---------------------------------------------------------------------------
# Cleaning wiki values
# ---------------------------------------------------------------------------
def num(value):
    """'1,234' -> 1234, '2.5' -> 2.5, anything else -> None."""
    try:
        f = float(str(value).replace(",", ""))
        return int(f) if f.is_integer() else f
    except (TypeError, ValueError):
        return None


# The game font may lack typographic characters; use plain ASCII.
ASCII_REPLACEMENTS = (("–", "-"), ("—", "-"), ("‘", "'"), ("’", "'"),
                      ("“", '"'), ("”", '"'), ("…", "..."), ("×", "x"))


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
    for fancy, plain in ASCII_REPLACEMENTS:
        t = t.replace(fancy, plain)
    return re.sub(r"\s+", " ", t).strip()


# ---------------------------------------------------------------------------
# Lua output
# ---------------------------------------------------------------------------
def lua_str(s):
    s = str(s)
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "") + '"'


def lua_val(v):
    """A compact Lua literal. Dict entries that are None / "" / [] are left out."""
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, list):
        return "{" + ",".join(lua_val(x) for x in v) + "}"
    if isinstance(v, dict):
        parts = [f"{k}={lua_val(x)}" for k, x in v.items() if x is not None and x != "" and x != []]
        return "{" + ",".join(parts) + "}"
    return lua_str(v)


def lua_header(script, summary, field_notes):
    """The comment block at the top of a generated data file."""
    lines = [f"-- Generated by tools/{script} - do not edit by hand.",
             "-- Data from the RuneScape Wiki (runescape.wiki), CC BY-NC-SA 3.0.",
             f"-- {summary}, built {time.strftime('%Y-%m-%d')}."]
    lines += [f"-- {note}" for note in field_notes]
    return "\n".join(lines) + "\n"


def write_lua_list(path, header, entries):
    """Writes `return { entry, entry, ... }`, one entry per line."""
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(header)
        f.write("return {\n")
        for e in entries:
            f.write(lua_val(e) + ",\n")
        f.write("}\n")
    print(f"wrote {path}: {len(entries)} entries, {os.path.getsize(path) / 1024 / 1024:.1f} MB")
