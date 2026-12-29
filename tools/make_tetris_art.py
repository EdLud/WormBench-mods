#!/usr/bin/env python3
"""The Tetris Builder's pieces, one PNG for each way round a piece can stand.

Reads one 60x60 block of each piece from its first PNG and lays it out again in
every clockwise turn, so the light stays at the top left of each block.

    python3 tools/make_tetris_art.py            # rewrites px/sprites/tetris_builder/<piece>_<turn>.png
"""
from pathlib import Path

from PIL import Image

ART = Path(__file__).resolve().parents[1] / "px/sprites/tetris_builder"
CELL = 60
# Each piece as it comes up, rows from the top; the number of ways round that differ.
PIECES = {
    "i": (["#", "#", "#", "#"], 2),
    "j": ([".#", ".#", "##"], 4),
    "l": (["#.", "#.", "##"], 4),
    "o": (["##", "##"], 1),
    "s": ([".##", "##."], 2),
    "t": ([".#.", "###"], 4),
    "z": (["##.", ".##"], 2),
}


def clockwise(rows):
    return ["".join(row[x] for row in reversed(rows)) for x in range(len(rows[0]))]


def main():
    for name, (rows, turns) in PIECES.items():
        source = Image.open(ART / f"{name}_0.png").convert("RGBA")
        x, y = next((x, y) for y, row in enumerate(rows) for x, c in enumerate(row) if c == "#")
        block = source.crop((x * CELL, y * CELL, (x + 1) * CELL, (y + 1) * CELL))
        for turn in range(turns):
            out = Image.new("RGBA", (len(rows[0]) * CELL, len(rows) * CELL))
            for y, row in enumerate(rows):
                for x, c in enumerate(row):
                    if c == "#":
                        out.paste(block, (x * CELL, y * CELL))
            out.save(ART / f"{name}_{turn}.png", optimize=True)
            rows = clockwise(rows)


main()
