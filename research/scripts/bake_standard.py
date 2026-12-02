"""Bake the standard look (a plain tone curve, filmsim/standard.py) into a .cube.

Example:
    uv run python scripts/bake_standard.py --out ../ios/FilmSim/LUTs/Standard_65grid.cube

The LUT takes F-Log2 / F-Gamut codes and returns sRGB codes, like the official LUTs.
"""

from __future__ import annotations

import argparse
from pathlib import Path

from filmsim.standard import bake_lut


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--size", type=int, default=65)
    args = ap.parse_args()
    bake_lut(size=args.size).save(args.out)
    print(f"wrote {args.out}")


if __name__ == "__main__":
    main()
