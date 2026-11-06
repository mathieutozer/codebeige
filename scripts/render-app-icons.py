#!/usr/bin/env python3
"""Render the app icons the supporter icon chooser offers, from the icon document they were
drawn in (Code Beige Icon.beige), into the app's asset catalog: each icon's 32x32 large icon,
layers composited, scaled to 1024 px pixel for pixel.

  python3 scripts/render-app-icons.py "~/code/Code Beige Icon/Code Beige Icon.beige"
"""
import base64, json, os, struct, sys, zlib

ICONS = {  # asset name -> icon name in the document
    "AppIcon-Diamond": "Code Beige Diamond Right",
    "AppIcon-DiamondII": "Code Beige Diamond",
    "AppIcon-Original": "Code Beige",
}
SIZE, SCALE = 32, 32
ASSETS = os.path.join(os.path.dirname(__file__), "..", "App", "Resources", "Assets.xcassets")


def png(path, w, h, px):
    raw = b"".join(b"\x00" + bytes(px[y * w * 4:(y + 1) * w * 4]) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def composite(icon):
    out = [0] * (SIZE * SIZE * 4)
    layers = [l for l in icon["large"]["layers"] if l.get("isVisible", True) not in (False, "False")]
    for layer in reversed(layers):  # the first layer is the top one
        data = base64.b64decode(layer["bitmap"]["rgba"])
        for i in range(SIZE * SIZE):
            if data[i * 4 + 3]:
                out[i * 4:i * 4 + 4] = data[i * 4:i * 4 + 4]
    return out


def scaled(pixels):
    w = SIZE * SCALE
    big = bytearray(w * w * 4)
    for y in range(w):
        row = (y // SCALE) * SIZE
        for x in range(w):
            s = (row + x // SCALE) * 4
            big[(y * w + x) * 4:(y * w + x) * 4 + 4] = bytes(pixels[s:s + 4])
    return big


def main(document):
    icons = {i["name"]: i for i in json.load(open(os.path.expanduser(document)))["icons"]}
    for asset, name in ICONS.items():
        folder = os.path.join(ASSETS, asset + ".imageset")
        os.makedirs(folder, exist_ok=True)
        png(os.path.join(folder, asset + ".png"), SIZE * SCALE, SIZE * SCALE, scaled(composite(icons[name])))
        json.dump({"images": [{"filename": asset + ".png", "idiom": "universal"}],
                   "info": {"author": "xcode", "version": 1}}, open(os.path.join(folder, "Contents.json"), "w"), indent=2)
        print("wrote", asset)


if __name__ == "__main__":
    main(sys.argv[1])
