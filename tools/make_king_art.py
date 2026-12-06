#!/usr/bin/env python3
"""Draw the King's art into px/sprites/king/ (the same files every run).

The King is WA's crowned worm (the 38-frame `wsv?` idle, one sheet per team
colour, its cap in that colour) sat on a throne, 1.2 times WA's size. The worm
and the throne move together, so a falling King needs no animation of its own.

king_<colour>.png  38 frames: throne + worm, facing left (drawn mirrored for right).
preview_<colour>.png  2 frames, Map Studio's look: the first frame facing left,
                   then facing right (a preview layer can't mirror).
cracks.png         3 x 38 frames: the cracks at each damage stage (stage 1 frames
                   0..37, stage 2 38..75, stage 3 76..113), inside each frame's
                   silhouette; drawn over the king sheet's same frame.
glow.png           1 frame, white: the silhouette of every frame, widened and
                   blurred; drawn added in gold.
outline_left.png   1 frame: every frame's pixels together, holes filled: the
outline_right.png  King's body and the land worms stand on, facing each way.

and px/lib/king_art.lua: the cell's size and where each outline's feet are
(the engine pins a body's bottom middle there), so the drawing lines up.

Usage: make_king_art.py [--gifs DIR] [--sheet OUT.png]
  --gifs   WA's decoded Gfx.dir GIFs (spritetool's local/decompressed/Gfx0 gifs).
  --sheet  also write a contact sheet of every file, enlarged, for review.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter, ImageSequence

PX = Path(__file__).resolve().parent.parent / "px"
ART = PX / "sprites" / "king"
GIFS = Path.home() / "worms_work/spritetool/local/decompressed/Gfx0 gifs"

# WA's alliance order (worm.alliance 0..5) and its crowned-worm sheets.
COLOURS = [("red", "r"), ("blue", "b"), ("green", "g"), ("yellow", "y"), ("purple", "p"), ("cyan", "c")]
FRAMES = 38

# The throne, drawn at WA's size, then everything scaled by SCALE.
W, H = 52, 56          # 1x cell
SCALE = 6 / 5          # 1.2: Scale3x, then a nearest pick (scale())
WORM_DX, WORM_DY = -6, 0   # where WA's 60x60 frame sits in the cell
SEAT_TOP = 43          # the worm's lowest row (42 in WA's frame) rests on it
SEAT = (10, 45)        # seat's first and last column
LEGS = [(11, 13), (42, 44)]
BACK = (32, 47)        # backrest's columns, behind the worm's tail
BACK_TOP = 14

WOOD = (112, 62, 26)
WOOD_DARK = (60, 30, 10)
WOOD_LIGHT = (160, 98, 46)
GOLD = (246, 204, 64)
GOLD_DARK = (176, 118, 20)


def load_frames(gifs, letter):
    frames = []
    for f in ImageSequence.Iterator(Image.open(gifs / f"wsv{letter}.gif")):
        rgb = np.array(f.convert("RGB")).astype(np.float64)
        # WA's background is black; the pupils are black too, so only the
        # black reached from the frame's border is background.
        black = ~(rgb != 0).any(-1)
        frames.append(np.dstack([rgb, (~reach_border(black)).astype(np.float64) * 255]))
    assert len(frames) == FRAMES, (letter, len(frames))
    return frames


def reach_border(mask):
    """The cells of mask connected (4-way) to the image's border."""
    seen = np.zeros_like(mask)
    h, w = mask.shape
    todo = [(y, x) for y in range(h) for x in (0, w - 1)] + [(y, x) for x in range(w) for y in (0, h - 1)]
    while todo:
        y, x = todo.pop()
        if 0 <= y < h and 0 <= x < w and mask[y, x] and not seen[y, x]:
            seen[y, x] = True
            todo += [(y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)]
    return seen


def cap_colour(frame):
    """The cap's brightest team colour: the most common opaque colour."""
    px = frame[frame[..., 3] > 0][:, :3]
    cols, counts = np.unique(px, axis=0, return_counts=True)
    return tuple(cols[np.argmax(counts)])


def rect(img, x0, y0, x1, y1, colour):
    img[y0:y1 + 1, x0:x1 + 1, :3] = colour
    img[y0:y1 + 1, x0:x1 + 1, 3] = 255


def throne(velvet):
    """The throne at 1x: behind (back, seat) and in front (nothing yet)."""
    img = np.zeros((H, W, 4))
    velvet = np.array(velvet, float)
    dark_velvet = velvet * 0.55
    # Backrest: wood frame, velvet panel, gold finials.
    bx0, bx1 = BACK
    rect(img, bx0, BACK_TOP, bx1, SEAT_TOP - 1, WOOD_DARK)
    rect(img, bx0 + 1, BACK_TOP + 1, bx1 - 1, SEAT_TOP - 1, WOOD)
    rect(img, bx0 + 3, BACK_TOP + 3, bx1 - 3, SEAT_TOP - 2, dark_velvet)
    rect(img, bx0 + 4, BACK_TOP + 4, bx1 - 4, SEAT_TOP - 3, velvet)
    rect(img, bx0 + 1, BACK_TOP + 1, bx0 + 1, SEAT_TOP - 1, WOOD_LIGHT)
    for fx in (bx0, bx1 - 2):
        rect(img, fx, BACK_TOP - 3, fx + 2, BACK_TOP - 1, GOLD_DARK)
        rect(img, fx + 1, BACK_TOP - 4, fx + 1, BACK_TOP - 2, GOLD)
    # Seat: gold edge, wood block.
    sx0, sx1 = SEAT
    rect(img, sx0, SEAT_TOP, sx1, SEAT_TOP + 4, WOOD_DARK)
    rect(img, sx0 + 1, SEAT_TOP + 1, sx1 - 1, SEAT_TOP + 3, WOOD)
    rect(img, sx0, SEAT_TOP, sx1, SEAT_TOP, GOLD_DARK)
    rect(img, sx0 + 1, SEAT_TOP, sx1 - 1, SEAT_TOP, GOLD)
    # Legs down to the floor, a gold foot each.
    for lx0, lx1 in LEGS:
        rect(img, lx0, SEAT_TOP + 5, lx1, H - 2, WOOD_DARK)
        rect(img, lx0 + 1, SEAT_TOP + 5, lx1 - 1, H - 2, WOOD)
        rect(img, lx0, H - 1, lx1, H - 1, GOLD_DARK)
    return img


def over(dst, src, dx, dy):
    """src over dst (straight alpha), src's top left at (dx, dy)."""
    out = dst.copy()
    h, w = src.shape[:2]
    for y in range(h):
        ty = y + dy
        if not 0 <= ty < H:
            continue
        for x in range(w):
            tx = x + dx
            if not 0 <= tx < W or src[y, x, 3] == 0:
                continue
            out[ty, tx] = src[y, x]
    return out


def scale3x(img):
    """AdvMAME3x/Scale3x: each pixel becomes 3x3, rounding diagonal edges with
    its neighbours' own colours (never a new colour, alpha stays 0 or 255)."""
    h, w = img.shape[:2]
    rgba = np.clip(np.round(img), 0, 255).astype(np.uint32)
    key = (rgba[..., 0] << 24) | (rgba[..., 1] << 16) | (rgba[..., 2] << 8) | rgba[..., 3]
    p = np.pad(key, 1, mode="edge")
    A, B, C = p[:-2, :-2], p[:-2, 1:-1], p[:-2, 2:]
    D, E, F = p[1:-1, :-2], p[1:-1, 1:-1], p[1:-1, 2:]
    G, H, I = p[2:, :-2], p[2:, 1:-1], p[2:, 2:]
    edge = (B != H) & (D != F)
    pick = lambda cond, other: np.where(edge & cond, other, E)
    cells = [
        [pick(D == B, D),
         pick(((D == B) & (E != C)) | ((B == F) & (E != A)), B),
         pick(B == F, F)],
        [pick(((D == B) & (E != G)) | ((D == H) & (E != A)), D),
         E,
         pick(((B == F) & (E != I)) | ((H == F) & (E != C)), F)],
        [pick(D == H, D),
         pick(((D == H) & (E != I)) | ((H == F) & (E != G)), H),
         pick(H == F, F)],
    ]
    out = np.zeros((h * 3, w * 3), np.uint32)
    for dy in range(3):
        for dx in range(3):
            out[dy::3, dx::3] = cells[dy][dx]
    return np.dstack([(out >> 24) & 255, (out >> 16) & 255, (out >> 8) & 255, out & 255]).astype(np.float64)


def scale(img):
    """1.2x for pixel art: Scale3x, then each output pixel takes the 3x pixel
    under its middle. Only the art's own colours, hard edges."""
    big = scale3x(img)
    h, w = int(img.shape[0] * SCALE), int(img.shape[1] * SCALE)
    ys = ((np.arange(h) + 0.5) * 3 / SCALE).astype(int)
    xs = ((np.arange(w) + 0.5) * 3 / SCALE).astype(int)
    return big[ys][:, xs]


def bleed(rgba, steps=4):
    """Give transparent pixels their nearest opaque neighbour's colour (alpha
    stays 0), so a filtered draw at an edge never pulls in black."""
    out = rgba.copy()
    known = out[..., 3] > 0
    for _ in range(steps):
        grown = known.copy()
        acc = np.zeros(out.shape[:2] + (3,))
        n = np.zeros(out.shape[:2])
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            src = np.roll(np.roll(out[..., :3], dy, 0), dx, 1)
            ok = np.roll(np.roll(known, dy, 0), dx, 1)
            acc += src * ok[..., None]
            n += ok
        fill = ~known & (n > 0)
        out[fill, :3] = acc[fill] / n[fill, None]
        grown |= fill
        known = grown
    return out


def crack_paths(mask, seed, count=12):
    """Crack polylines into the King's silhouette (output pixels), from edge
    points spread around it (each the farthest from those already taken)."""
    rng = np.random.default_rng(seed)
    h, w = mask.shape
    pad = np.pad(mask, 1)
    edge = mask & ~(pad[2:, 1:-1] & pad[:-2, 1:-1] & pad[1:-1, 2:] & pad[1:-1, :-2])
    edge[int(SEAT_TOP * SCALE):] = False  # none from the legs
    ys, xs = np.nonzero(edge)
    pts = np.stack([xs, ys], 1).astype(float)
    cy, cx = np.nonzero(mask)
    centre = np.array([cx.mean(), cy.mean()])
    starts = [pts[np.argmin(pts[:, 1])]]  # the first from the cap's top
    while len(starts) < count:
        d = np.min([np.hypot(*(pts - s).T) for s in starts], 0)
        starts.append(pts[np.argmax(d)])
    paths = []
    for start in starts:
        p = start.copy()
        heading = np.arctan2(*(centre - p)[::-1]) + rng.normal(0, 0.35)
        path = [p.copy()]
        for _ in range(int(rng.integers(10, 16))):
            heading += rng.normal(0, 0.45)
            q = p + 1.5 * np.array([np.cos(heading), np.sin(heading)])
            x, y = int(round(q[0])), int(round(q[1]))
            if not (0 <= x < w and 0 <= y < h and mask[y, x]):
                break
            p = q
            path.append(p.copy())
            if len(path) == 6:  # one branch a crack
                b, bh = p.copy(), heading + rng.choice([-1, 1]) * rng.uniform(0.7, 1.1)
                branch = [b.copy()]
                for _ in range(int(rng.integers(3, 6))):
                    b = b + 1.5 * np.array([np.cos(bh), np.sin(bh)])
                    branch.append(b.copy())
                paths.append(branch)
        paths.append(path)
    return paths


def draw_cracks(paths, shape):
    """A dark crack line with a lit edge below it, as an RGBA layer."""
    h, w = shape
    dark = np.zeros((h, w), bool)
    for path in paths:
        for a, b in zip(path, path[1:]):
            steps = int(np.ceil(np.abs(b - a).max() * 2)) + 1
            for t in np.linspace(0, 1, steps):
                x, y = (a + (b - a) * t).round().astype(int)
                if 0 <= x < w and 0 <= y < h:
                    dark[y, x] = True
    lit = np.zeros_like(dark)
    lit[1:, 1:] = dark[:-1, :-1]
    lit &= ~dark
    layer = np.zeros((h, w, 4))
    layer[lit] = (255, 240, 210, 150)
    layer[dark] = (28, 14, 10, 250)
    return layer


def fill_holes(mask):
    return ~reach_border(~mask)


def glow_of(union, pad):
    h, w = union.shape
    m = Image.fromarray((union * 255).astype(np.uint8)).crop((-pad, -pad, w + pad, h + pad))
    m = m.filter(ImageFilter.MaxFilter(5)).filter(ImageFilter.GaussianBlur(4))
    a = np.array(m).astype(np.float64)
    a = np.clip(a * 1.4, 0, 255)
    return np.dstack([np.full_like(a, 255)] * 3 + [a])


def save(rgba, path):
    Image.fromarray(np.clip(np.round(rgba), 0, 255).astype(np.uint8), "RGBA").save(path, optimize=True)


def stack(frames):
    return np.concatenate(frames, 0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--gifs", type=Path, default=GIFS)
    ap.add_argument("--sheet", type=Path)
    args = ap.parse_args()
    ART.mkdir(parents=True, exist_ok=True)

    sheets, union = {}, None
    for name, letter in COLOURS:
        frames = load_frames(args.gifs, letter)
        chair = throne(cap_colour(frames[0]))
        out = []
        for f in frames:
            cell = over(chair, f, WORM_DX, WORM_DY)
            out.append(scale(cell))
        sheets[name] = out
        for o in out:
            m = o[..., 3] >= 128
            union = m if union is None else union | m
        save(stack([bleed(o) for o in out]), ART / f"king_{name}.png")
        save(stack([bleed(out[0]), bleed(out[0][:, ::-1])]), ART / f"preview_{name}.png")

    oh, ow = union.shape
    # Cracks: one set of paths over the union, each stage adds more; clipped to
    # each frame's own silhouette.
    paths = crack_paths(union, seed=17)
    # A crack and its branch are adjacent in paths: stage n keeps whole ones.
    stages = [paths[:5], paths[:11], paths]
    cracks = []
    for stage in stages:
        layer = draw_cracks(stage, (oh, ow))
        for o in sheets["red"]:
            inside = (o[..., 3] >= 128)[..., None]
            cracks.append(layer * inside)
    save(stack(cracks), ART / "cracks.png")

    solid = fill_holes(union)
    outline = np.zeros((oh, ow, 4))
    outline[solid] = (255, 255, 255, 255)
    save(outline, ART / "outline_left.png")
    save(outline[:, ::-1], ART / "outline_right.png")
    write_geometry(solid, cracks_frames=len(cracks))

    glow = glow_of(union, pad=8)
    save(glow, ART / "glow.png")
    print(f"king cell {ow}x{oh}, {FRAMES} frames; glow {glow.shape[1]}x{glow.shape[0]}")

    if args.sheet:
        contact(sheets, cracks, glow, outline, args.sheet)


def feet(solid):
    """As the engine's gfx::feet_platform: the bottom opaque row, its first and
    last column; a body's x, y is (x0 + x1) // 2 on that row."""
    rows = np.nonzero(solid.any(1))[0]
    y = int(rows.max())
    cols = np.nonzero(solid[y])[0]
    x0, x1 = int(cols.min()), int(cols.max())
    return y, (x0 + x1) // 2, x0, x1


def write_geometry(solid, cracks_frames):
    oh, ow = solid.shape
    y, left, l0, l1 = feet(solid)
    _, right, r0, r1 = feet(solid[:, ::-1])
    top = int(np.nonzero(solid.any(1))[0].min())
    lua = PX / "lib" / "king_art.lua"
    lua.write_text(
        "-- Generated by tools/make_king_art.py: the King's cell and where its body's feet are.\n"
        "return {\n"
        f"  w = {ow}, h = {oh}, -- a frame of king_<colour>.png, cracks.png, outline_*.png\n"
        f"  frames = {FRAMES},\n"
        f"  crack_stages = {cracks_frames // FRAMES},\n"
        f"  feet_y = {y}, -- the outline's bottom row\n"
        f"  feet_x = {{ left = {left}, right = {right} }}, -- the body's x in the cell, facing each way\n"
        f"  -- the feet's first and last column from the body's x, facing each way\n"
        f"  feet_span = {{ left = {{ {l0 - left}, {l1 - left} }}, right = {{ {r0 - right}, {r1 - right} }} }},\n"
        f"  top = {top}, -- the outline's top row\n"
        "}\n")


def contact(sheets, cracks, glow, outline, path):
    oh, ow = outline.shape[:2]
    gh, gw = glow.shape[:2]
    pad = (gw - ow) // 2
    bg = np.array([60, 70, 96, 255.0])
    cols = 8
    rows = []

    def tile(rgba, glow_alpha=0.0, mirror=False):
        t = np.tile(bg, (gh, gw, 1))
        if glow_alpha:
            g = glow[..., 3:4] / 255 * glow_alpha
            t[..., :3] = np.clip(t[..., :3] + g * np.array([255, 200, 50]), 0, 255)
        a = rgba[..., 3:4] / 255
        region = t[pad:pad + oh, pad:pad + ow]
        region[..., :3] = rgba[..., :3] * a + region[..., :3] * (1 - a)
        return t[:, ::-1] if mirror else t

    for name in sheets:
        rows.append([tile(sheets[name][i * FRAMES // cols]) for i in range(cols)])
    rows.append([tile(sheets["blue"][0], glow_alpha=g) for g in (0.4, 0.7, 1.0)]
                + [tile(outline)]
                + [tile(sheets["blue"][0], 0.7, mirror=True)] + [np.tile(bg, (gh, gw, 1))] * 3)
    crack_row = []
    for s in range(3):
        base = sheets["blue"][0].copy()
        c = cracks[s * FRAMES]
        a = c[..., 3:4] / 255
        base[..., :3] = c[..., :3] * a + base[..., :3] * (1 - a)
        crack_row.append(tile(base, 0.7))
    crack_row += [np.tile(bg, (gh, gw, 1))] * (cols - 3)
    rows.append(crack_row)
    img = np.concatenate([np.concatenate(r, 1) for r in rows], 0)
    im = Image.fromarray(img.astype(np.uint8), "RGBA")
    im = im.resize((im.width * 3, im.height * 3), Image.NEAREST)
    im.save(path)
    print("contact sheet", path)


if __name__ == "__main__":
    main()
