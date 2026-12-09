#!/usr/bin/env bash
# Syntax-check every plugin Lua file and list the globals each one uses.
# Run from anywhere:  bash tools/check_lua.sh
# Any global that isn't standard Lua or part of the game API is probably a
# typo or a name used before its `local` declaration.
# Needs Lua 5.4's luac: on PATH, or set LUAC=/path/to/luac.
cd "$(dirname "$0")/.." || exit 1
LUAC="${LUAC:-$(command -v luac || echo /c/Users/owned/AppData/Local/Programs/Lua/bin/luac.exe)}"

KNOWN=" assert error ipairs pairs pcall xpcall debug print require select tonumber tostring type next setmetatable getmetatable rawget rawset string table math os coroutine utf8
 ui id config Event Mouse Keyboard PersistentDB formatStr Vector2 Vector4 GameKey Player NPCList Inventory MiniMenu HTTPRequest Plugin PluginPermissions SkillType ExecuteConsoleCommand PluginShutdown prettyui "

# generated data files are skipped (too big, no globals)
DATA=" recipes.lua shops.lua drops.lua objlist.lua "

status=0
for f in *.lua rnei/*.lua; do
    [[ "$DATA" == *" $f "* ]] && continue
    if ! "$LUAC" -p "$f"; then
        echo "SYNTAX ERROR  $f"; status=1; continue
    fi
    unknown=$("$LUAC" -l -l -p "$f" \
        | grep -oE '(GETTABUP|SETTABUP).*_ENV "[A-Za-z_][A-Za-z0-9_]*"' \
        | sed -E 's/.*_ENV "([^"]+)"/\1/' | sort -u \
        | while read -r g; do [[ "$KNOWN" == *" $g "* ]] || echo "$g"; done)
    if [ -n "$unknown" ]; then
        echo "CHECK GLOBALS $f: $(echo $unknown)"; status=1
    else
        echo "OK            $f"
    fi
done
exit $status
