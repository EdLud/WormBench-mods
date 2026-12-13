#!/usr/bin/env python3
"""Draw Capture the Flag's flags into px/sprites/ctf/ (the same files every run).

The flag is wkFOW's waving flag (assets/test_waving_flag_30f.png in
github.com/EdLud/wkFOW): 30 frames of 40x60, stacked top to bottom, a
red-orange cloth on a wooden pole. Only the cloth is recoloured; the pole and
the black outline stay as they are.

flag_<colour>.png  30 frames, one sheet a team colour (red, blue, green, yellow,
                   purple, cyan) and a white one for the neutral flag. The cloth
                   waves to the right of the pole; the pole's foot is at x 9,
                   y 56 of each frame (lib/ctf_flags.lua draws it there).

A team's hue is its cap's in WA's crowned-worm sheets (wsv?.gif), as the King's
cap is; the cloth keeps the original's light and shade, in that hue.

Usage: make_flag_art.py [--source PNG] [--gifs DIR] [--sheet OUT.png]
  --source  wkFOW's flag sheet.
  --gifs    WA's decoded Gfx.dir GIFs (spritetool's local/decompressed/Gfx0 gifs).
  --sheet   also write a contact sheet of every colour's first frames, enlarged.
"""
import argparse
import colorsys
from pathlib import Path

import numpy as np
from PIL import Image

from make_king_art import COLOURS, GIFS, cap_colour, load_frames

PX = Path(__file__).resolve().parent.parent / "px"
ART = PX / "sprites" / "ctf"
SOURCE = Path.home() / "worms_work/clones/wkFOW/assets/test_waving_flag_30f.png"

W, H, FRAMES = 40, 60, 30
POLE_RIGHT = 10  # the pole's last column; the cloth starts right of it

# The cloth's colours in wkFOW's sheet. The two shades below are also the
# pole's, so they count as cloth only right of the pole.
CLOTH = {(253, 49, 0), (212, 2, 7), (174, 5, 10), (252, 108, 1), (254, 130, 1), (234, 17, 3)}
CLOTH_SHADE = (106, 46, 25)
CLOTH_EDGE = (26, 3, 2)


def luma(rgb):
    r, g, b = rgb
    return 0.299 * r + 0.587 * g + 0.114 * b


DARKEST = min(luma(c) for c in CLOTH | {CLOTH_SHADE})
LIGHTEST = max(luma(c) for c in CLOTH)


def ramp_for(hue):
    """Dark, middle and light cloth colours in a hue (0..1)."""
    def hls(light, sat):
        return np.array(colorsys.hls_to_rgb(hue, light, sat)) * 255
    return hls(0.20, 0.85), hls(0.47, 0.92), hls(0.74, 0.95)


NEUTRAL = (np.array((104, 104, 112)), np.array((206, 206, 212)), np.array((252, 252, 252)))


def shade(ramp, t):
    dark, mid, light = ramp
    if t < 0.5:
        return dark + (mid - dark) * (t / 0.5)
    return mid + (light - mid) * ((t - 0.5) / 0.5)


def recolour(sheet, ramp):
    out = sheet.copy()
    h, w = sheet.shape[:2]
    for y in range(h):
        for x in range(w):
            r, g, b, a = (int(v) for v in sheet[y, x])
            if a == 0:
                continue
            c = (r, g, b)
            on_cloth = x > POLE_RIGHT
            if c in CLOTH or (c == CLOTH_SHADE and on_cloth):
                t = (luma(c) - DARKEST) / (LIGHTEST - DARKEST)
                out[y, x, :3] = np.clip(np.round(shade(ramp, t)), 0, 255)
            elif c == CLOTH_EDGE and on_cloth:
                out[y, x, :3] = np.clip(np.round(ramp[0] * 0.35), 0, 255)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", type=Path, default=SOURCE)
    ap.add_argument("--gifs", type=Path, default=GIFS)
    ap.add_argument("--sheet", type=Path)
    args = ap.parse_args()

    sheet = np.array(Image.open(args.source).convert("RGBA"))
    assert sheet.shape[:2] == (H * FRAMES, W), sheet.shape
    ART.mkdir(parents=True, exist_ok=True)

    made = []
    for name, letter in COLOURS:
        cap = cap_colour(load_frames(args.gifs, letter)[0])
        hue = colorsys.rgb_to_hls(*(v / 255 for v in cap))[0]
        made.append((name, recolour(sheet, ramp_for(hue))))
    made.append(("neutral", recolour(sheet, NEUTRAL)))

    for name, img in made:
        Image.fromarray(img.astype(np.uint8), "RGBA").save(ART / f"flag_{name}.png", optimize=True)

    if args.sheet:
        scale, shown = 3, (0, 10, 20)
        out = Image.new("RGBA", (W * scale * len(shown) * len(made), H * scale), (40, 44, 52, 255))
        for i, (_, img) in enumerate(made):
            for j, f in enumerate(shown):
                frame = Image.fromarray(img[f * H:(f + 1) * H].astype(np.uint8), "RGBA")
                frame = frame.resize((W * scale, H * scale), Image.NEAREST)
                out.alpha_composite(frame, ((i * len(shown) + j) * W * scale, 0))
        out.save(args.sheet)


if __name__ == "__main__":
    main()
