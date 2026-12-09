#!/usr/bin/env bash
# Download the 29 RuneScape skill icons (25x25 PNG) from the RuneScape Wiki
# into resources/skills/<skill>.png, one at a time with a pause.
# Already-downloaded icons are skipped. Run: bash tools/fetch_skill_icons.sh
cd "$(dirname "$0")/../resources/skills" 2>/dev/null || { mkdir -p "$(dirname "$0")/../resources/skills"; cd "$(dirname "$0")/../resources/skills" || exit 1; }
UA="RNEI-skill-icons/1.0 (RuneScape plugin; one-off download of 29 skill icons)"
SKILLS="Attack Defence Strength Constitution Ranged Prayer Magic Cooking Woodcutting Fletching Fishing Firemaking Crafting Smithing Mining Herblore Agility Thieving Slayer Farming Runecrafting Hunter Construction Summoning Dungeoneering Divination Invention Archaeology Necromancy"
for s in $SKILLS; do
    out="$(echo "$s" | tr 'A-Z' 'a-z').png"
    if [ -s "$out" ]; then echo "have $out"; continue; fi
    code=$(curl -sS -L -A "$UA" -o "$out" -w "%{http_code}" "https://runescape.wiki/images/${s}-icon.png")
    echo "$code $out"
    [ "$code" = "200" ] || rm -f "$out"
    sleep 1
done
