"""Download the item page's property icons from the RuneScape Wiki into
resources/properties/: <name>.png (full colour, the property applies) and
<name>_off.png (greyed out, it doesn't). Neither the client nor PrettyUI can
desaturate a sprite, so the grey version is drawn here.

Each icon is fitted into a transparent 32x32 square, keeping its shape.
Needs Pillow (pip install pillow). Already-downloaded icons are skipped
unless --refresh is given.

Usage:  python tools/fetch_property_icons.py [--refresh]
Images: RuneScape Wiki (runescape.wiki), CC BY-NC-SA 3.0.
"""
import io
import os
import sys
import time
import urllib.request

from PIL import Image, ImageDraw, ImageEnhance

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(os.path.dirname(HERE), "resources", "properties")
USER_AGENT = "RNEI-property-icons/1.0 (RuneScape plugin; one-off download of 6 interface icons)"
SIZE = 32

# property name (used by rnei/properties.lua) -> wiki file, or (wiki file,
# (centre x, centre y, radius)) to keep only a round part of the image
ICONS = {
    "equipable":   "Worn_Equipment_icon.png",       # equipment tab helmet
    "tradeable":   "Grand_Exchange_map_icon.png",   # GE scales
    "disassemble": "Disassemble.png",               # Invention light bulb
    "noteable":    "Note.png",                      # bank note
    "stackable":   "Woad_leaf_5.png",               # a stack of woad leaves
    # the menu's quest star, cut out of its wooden button frame
    "quest":       ("Quests_(ribbon_bar)_icon.png", (16, 15.5, 10.5)),
}


def cut_circle(image, circle):
    """Only the circle (cx, cy, r) of the image, anti-aliased, cropped to it."""
    cx, cy, radius = circle
    scale = 8   # drawn large then shrunk, for smooth edges
    mask = Image.new("L", (image.width * scale, image.height * scale), 0)
    ImageDraw.Draw(mask).ellipse(((cx - radius) * scale, (cy - radius) * scale,
                                  (cx + radius) * scale, (cy + radius) * scale), fill=255)
    mask = mask.resize(image.size, Image.LANCZOS)
    image = image.convert("RGBA")
    alpha = Image.composite(image.getchannel("A"), Image.new("L", image.size, 0), mask)
    image.putalpha(alpha)
    return image.crop(image.getbbox())


def fit(image):
    """The image centred in a SIZE x SIZE transparent square, scaled down
    (never up) to fit."""
    image = image.convert("RGBA")
    if max(image.size) > SIZE:
        image.thumbnail((SIZE, SIZE), Image.LANCZOS)
    square = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    square.alpha_composite(image, ((SIZE - image.width) // 2, (SIZE - image.height) // 2))
    return square


def greyed(image):
    """Grey, darker and half transparent: reads as "off" on any background."""
    alpha = image.getchannel("A").point(lambda a: a * 55 // 100)
    grey = ImageEnhance.Brightness(image.convert("L")).enhance(0.7).convert("RGBA")
    grey.putalpha(alpha)
    return grey


def download(wiki_file):
    req = urllib.request.Request("https://runescape.wiki/images/" + wiki_file,
                                 headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=30) as resp:
        return Image.open(io.BytesIO(resp.read()))


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    refresh = "--refresh" in sys.argv
    for name, source in ICONS.items():
        wiki_file, circle = source if isinstance(source, tuple) else (source, None)
        on_path = os.path.join(OUT_DIR, name + ".png")
        off_path = os.path.join(OUT_DIR, name + "_off.png")
        if not refresh and os.path.exists(on_path) and os.path.exists(off_path):
            print(f"have {name}")
            continue
        image = download(wiki_file)
        if circle:   # a cut-out is small: enlarge it to the others' size
            image = cut_circle(image, circle).resize((SIZE - 2, SIZE - 2), Image.LANCZOS)
        icon = fit(image)
        icon.save(on_path)
        greyed(icon).save(off_path)
        print(f"wrote {name} (from {wiki_file})")
        time.sleep(1)


if __name__ == "__main__":
    main()
