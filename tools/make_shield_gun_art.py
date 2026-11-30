#!/usr/bin/env python3
"""Draw the Shield Gun's art into px/sprites/shield_gun/ and its glow table into
px/lib/shield_glow.lua (the same files every run).

shield.png          100x100: the land the shield raises, a ring 15 pixels thick
                    (pixel centres between radius 35 and 50), from Project X's
                    blue at the rim to pink at its inner edge.
shield_glow.png     square frames, one for each edge pixel of the ring: the glow
                    beyond that pixel, along its ray from the centre (pink inside
                    the ring, blue outside), Project X's fade. A frame shows while
                    its edge pixel is land.
shield_gun_aiming.png  30x30: the held gun, WA's Bazooka in Orange's blue with the
                    shield's ring on it, drawn 16 times larger and averaged down.
"""
import math
from pathlib import Path

import numpy as np
from PIL import Image

PX = Path(__file__).resolve().parent.parent / "px"
ART = PX / "sprites" / "shield_gun"

BLUE = np.array([92, 26, 255.0])  # Project X's shield colour
PINK = np.array([200, 60, 230.0])

# The shield's land.
SIZE = 100
INNER, OUTER = 35.0, 50.0  # pixel centres in (INNER, OUTER] are land
RIM = OUTER - 0.5           # the outermost pixels' radius, at full blue
THICK = 15
# Project X's fade, alpha a pixel at a time away from the ring (from its art).
FADE = [124, 97, 70, 48, 30, 17, 9, 5, 1]


def save(rgba, path):
    Image.fromarray(np.clip(np.round(rgba), 0, 255).astype(np.uint8), "RGBA").save(path, optimize=True)


def radius(x, y, centre):
    return math.hypot(x + 0.5 - centre, y + 0.5 - centre)


def fade_at(t):
    """The glow's alpha t pixels past the ring's edge (1 = the first pixel)."""
    if t <= 0 or t >= len(FADE) + 1:
        return 0
    if t <= 1:
        return FADE[0]
    i, f = int(t) - 1, t - int(t)
    after = FADE[i + 1] if i + 1 < len(FADE) else 0
    return round(FADE[i] * (1 - f) + after * f)


def land():
    img = np.zeros((SIZE, SIZE, 4))
    ring = np.zeros((SIZE, SIZE), bool)
    c = SIZE / 2
    for y in range(SIZE):
        for x in range(SIZE):
            r = radius(x, y, c)
            if INNER < r <= OUTER:
                ring[y, x] = True
                t = min(1, max(0, (RIM - r) / (THICK - 1)))
                img[y, x, :3] = BLUE * (1 - t) + PINK * t
                img[y, x, 3] = 255
    save(img, ART / "shield.png")
    return ring


def glow(ring):
    """One frame per edge pixel, holding the glow pixels whose ray from the centre
    is nearest its own; frames' places in shield_glow.lua."""
    c = SIZE / 2
    edges = []  # (x, y, side, angle)
    for y in range(SIZE):
        for x in range(SIZE):
            if not ring[y, x]:
                continue
            r = radius(x, y, c)
            for nx, ny in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                inside = 0 <= nx < SIZE and 0 <= ny < SIZE and ring[ny, nx]
                if inside:
                    continue
                side = "outer" if radius(nx, ny, c) > r else "inner"
                ang = math.atan2(y + 0.5 - c, x + 0.5 - c)
                if (x, y, side, ang) not in edges:
                    edges.append((x, y, side, ang))
    by_side = {s: [e for e in edges if e[2] == s] for s in ("outer", "inner")}

    pad = len(FADE) + 1
    owned = {i: [] for i in range(len(edges))}
    for y in range(-pad, SIZE + pad):
        for x in range(-pad, SIZE + pad):
            if 0 <= x < SIZE and 0 <= y < SIZE and ring[y, x]:
                continue
            r = radius(x, y, c)
            if r > OUTER:
                side, a = "outer", fade_at(r - RIM)
            else:
                side, a = "inner", fade_at(INNER - r + 1)
            if a == 0:
                continue
            ang = math.atan2(y + 0.5 - c, x + 0.5 - c)
            # The edge pixel this one extends: the nearest ray, then the nearest pixel.
            best = min(by_side[side], key=lambda e: (
                round(abs(math.remainder(e[3] - ang, 2 * math.pi)), 6),
                (e[0] - x) ** 2 + (e[1] - y) ** 2))
            owned[edges.index(best)].append((x, y, a, side))

    used = [i for i in range(len(edges)) if owned[i]]
    span = max(max(max(p[0] for p in owned[i]) - min(p[0] for p in owned[i]),
                   max(p[1] for p in owned[i]) - min(p[1] for p in owned[i])) + 1 for i in used)
    F = span + (span & 1)  # even, so a frame's corners sit on whole pixels
    strip = np.zeros((F * len(used), F, 4))
    places = []
    for k, i in enumerate(used):
        x0 = min(p[0] for p in owned[i])
        y0 = min(p[1] for p in owned[i])
        for x, y, a, side in owned[i]:
            strip[k * F + y - y0, x - x0, :3] = PINK if side == "inner" else BLUE
            strip[k * F + y - y0, x - x0, 3] = a
        ex, ey = edges[i][0], edges[i][1]
        # From the shield's centre (the stamp puts art pixel i at x - 50 + i): the
        # edge pixel, and the frame's middle.
        places += [ex - SIZE // 2, ey - SIZE // 2, x0 - SIZE // 2 + F // 2, y0 - SIZE // 2 + F // 2]
    save(strip, ART / "shield_glow.png")

    rows = [", ".join(str(v) for v in places[j:j + 16]) for j in range(0, len(places), 16)]
    (PX / "lib" / "shield_glow.lua").write_text(
        "-- The Shield Gun's glow, made by tools/make_shield_gun_art.py: a frame of\n"
        "-- shield_glow.png for each edge pixel of the shield's ring, shown while that\n"
        "-- pixel is land. Four numbers a frame, from the shield's centre: the edge\n"
        "-- pixel (x, y), then the frame's middle (x, y).\n"
        "return {\n"
        f"  size = {F},\n"
        "  places = {\n"
        + "".join(f"    {row},\n" for row in rows)
        + "  },\n}\n")
    print(f"shield_glow.png: {len(used)} frames of {F}x{F}")


def held():
    """WA's Bazooka, upright with its muzzle at the top, in Orange's box (x 9..20,
    y 5..26 of 30x30), the shield's ring at his ring's place and size."""
    N, SS = 30, 16
    CX, TOP, BOTTOM = 14.5, 5.0, 26.0
    RING_C, RING_R, RING_IN = (14.5, 16.5), 5.0, 3.9
    GLOW_OUT = np.array([110, 130, 255.0])
    # Orange's blue across the tube: shadow side, body, highlight, far rim.
    RAMP = [(-1.0, (34, 42, 140)), (-0.35, (80, 100, 240)), (0.1, (94, 118, 255)),
            (0.5, (165, 188, 255)), (0.75, (120, 145, 255)), (1.0, (60, 76, 200))]
    OUTLINE = np.array([16, 18, 70.0])
    DARK = np.array([12, 14, 44.0])

    S = N * SS
    ys, xs = np.mgrid[0:S, 0:S]
    X, Y = (xs + 0.5) / SS, (ys + 0.5) / SS

    def ramp(u):
        u = np.clip(u, -1, 1)
        out = np.zeros(u.shape + (3,))
        for (u0, c0), (u1, c1) in zip(RAMP, RAMP[1:]):
            m = (u >= u0) & (u <= u1)
            t = ((u - u0) / (u1 - u0))[m][:, None]
            out[m] = np.array(c0) * (1 - t) + np.array(c1) * t
        return out

    # Half the tube's width down its length: a flared muzzle, the body, a flared back.
    hw = np.full(Y.shape, 4.0)
    hw[Y < 8.6] = 4.6
    hw[Y > 23.8] = 4.4
    inside = (np.abs(X - CX) <= hw) & (Y >= TOP) & (Y <= BOTTOM)
    # The muzzle's mouth, seen at an angle, rounds the top.
    mouth_c, mouth_rx, mouth_ry = (CX, 7.0), 3.3, 1.6
    inside &= ~((Y < 7.0) & (((X - CX) / 4.6) ** 2 + ((Y - 7.0) / 2.0) ** 2 > 1))

    rgb = ramp((X - CX) / hw)
    for y0, y1 in ((8.6, 9.6), (22.8, 23.8)):  # dark bands either side of the body
        band = (Y >= y0) & (Y < y1)
        rgb[band] *= 0.45
    rgb[Y > 23.8] *= 0.8  # the back a shade darker, as the Bazooka's
    mouth = ((X - mouth_c[0]) / mouth_rx) ** 2 + ((Y - mouth_c[1]) / mouth_ry) ** 2
    rgb[mouth <= 1] = DARK
    lip = (mouth > 1) & (Y < mouth_c[1] + 0.6) & (Y < 8.6)
    rgb[lip] = rgb[lip] * 0.6 + np.array([190, 205, 255.0]) * 0.4

    # A one-pixel outline, as WA's sprites have.
    r = int(0.85 * SS)
    core = inside.copy()
    for dy in range(-r, r + 1):
        for dx in range(-r, r + 1):
            if dx * dx + dy * dy <= r * r:
                core &= np.roll(np.roll(inside, dy, 0), dx, 1)
    rgb[inside & ~core] = OUTLINE

    # The shield's ring: blue at its rim to pink inside, a pink glow within and a
    # blue glow without, over the tube and the air beside it.
    d = np.hypot(X - RING_C[0], Y - RING_C[1])
    ring = (d >= RING_IN) & (d <= RING_R)
    t = np.clip((RING_R - d) / (RING_R - RING_IN), 0, 1)[..., None]
    inner_glow = np.clip((d - 1.8) / (RING_IN - 1.8), 0, 1) ** 1.5 * (d < RING_IN) * 0.45
    outer_glow = np.clip(1 - (d - RING_R) / 1.8, 0, 1) ** 1.5 * (d > RING_R) * 0.45

    a = inside.astype(float)
    prem = rgb * a[..., None]
    g = inner_glow[..., None]
    prem = prem * (1 - g) + PINK * g * a[..., None]
    prem[ring] = (BLUE * (1 - t) + PINK * t)[ring]
    a[ring] = 1
    prem = prem * (1 - outer_glow[..., None]) + GLOW_OUT * outer_glow[..., None]
    a = a * (1 - outer_glow) + outer_glow

    # Average SS x SS blocks, premultiplied.
    P = prem.reshape(N, SS, N, SS, 3).mean(axis=(1, 3))
    A = a.reshape(N, SS, N, SS).mean(axis=(1, 3))
    col = np.where(A[..., None] > 0, P / np.maximum(A[..., None], 1e-6), 0)
    save(np.dstack([col, A * 255]), ART / "shield_gun_aiming.png")


if __name__ == "__main__":
    glow(land())
    held()
