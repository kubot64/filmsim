"""How much brighter the photo is than the preview, per shot and per brightness level (#65).

Example:
    uv run python scripts/preview_vs_photo.py samples/iphone-2026-12-ev/

Takes DNGs and the preview frames saved next to them (Debug build, Settings → 開発用 →
プレビューのコマも保存), pairs them by name, and per pair prints the EXIF of the photo and
of the frame, the DNG's BaselineExposure, and the photo-over-frame gap in stops: the median
over mid-tone blocks, then per level of the frame's linear luminance. A gap that is the same at
every level is a gain the preview could apply; one that grows toward the shadows is a tone
difference. The photo side is CIRAWFilter's linear output (filmsim.ciraw), so macOS only.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
import rawpy
from PIL import Image

from filmsim import P3_D65
from filmsim.anchor import luminance
from filmsim.ciraw import load_raw_linear_ciraw
from filmsim.gamut import BT709
from filmsim.preview_frame import (
    block_means,
    frame_color_space,
    gap_by_level,
    match_stops,
    pair_shots,
    rotate_upright,
    srgb_to_linear,
)

EXIF_IFD = 0x8769
EXPOSURE_TIME, ISO, BIAS = 33434, 34855, 37380
# Upright portrait grid. Coarse enough that the frame and the photo line up despite the time
# between them and the lens correction CIRAWFilter applies.
ROWS, COLS = 64, 48
EDGES = [2.0**e for e in range(-10, 2)]
MID_TONES = (0.02, 0.5)


def frame_info(png: Path) -> tuple[np.ndarray, dict, str]:
    with Image.open(png) as im:
        codes = np.asarray(im.convert("RGB"))
        exif = dict(im.getexif().get_ifd(EXIF_IFD))
        space = frame_color_space(im.info)
    return codes, exif, space


def describe(exif: dict) -> str:
    t, iso, bias = exif.get(EXPOSURE_TIME), exif.get(ISO), exif.get(BIAS)
    shutter = f"1/{round(1 / float(t))}s" if t else "?"
    return (
        f"{shutter} ISO {iso if iso is not None else '?'} bias {bias if bias is not None else '?'}"
    )


def measure(dng: Path, png: Path) -> None:
    photo, info = load_raw_linear_ciraw(dng)
    with rawpy.imread(str(dng)) as raw:
        flip = raw.sizes.flip
    codes, frame_exif, space = frame_info(png)
    frame = rotate_upright(srgb_to_linear(codes), flip)
    frame_space = P3_D65 if "P3" in space else BT709
    if "srgb" not in space.lower() and "p3" not in space.lower():
        print(f"  warning: frame {space or 'has no colour space'}; decoded as sRGB anyway")

    photo_y = block_means(luminance(photo, P3_D65), ROWS, COLS)
    frame_y = block_means(luminance(frame, frame_space), ROWS, COLS)
    e = info["exif"]
    print(f"{dng.name}")
    print(
        f"  photo  1/{round(1 / e['exposure_time'])}s ISO {e['iso']} bias {e['exposure_bias']}"
        f"  BaselineExposure {info['baseline_exposure']:+.2f}"
    )
    print(f"  frame  {describe(frame_exif)}  {space}  {codes.shape[1]}x{codes.shape[0]}")

    mid = (frame_y >= MID_TONES[0]) & (frame_y < MID_TONES[1])
    if mid.any():
        gap = np.median(np.log2(photo_y[mid] / frame_y[mid]))
        print(
            f"  photo is {gap:+.2f} stops from the frame (median of {int(mid.sum())} mid-tone blocks)"
        )
    # The app measures the shot's focal-length crop; this is the whole frame, so it can differ a little.
    print(
        f"  brightness match (#92) would add {match_stops(frame, photo, P3_D65):+.2f} stops to the photo"
    )
    print("  frame Y range        blocks  photo − frame  (before the match)")
    for g in gap_by_level(frame_y, photo_y, EDGES):
        if g.blocks:
            print(f"  {g.low:8.4f}–{g.high:<8.4f}  {g.blocks:6d}  {g.stops:+6.2f} stops")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+", type=Path, help="DNGs and preview PNGs, or folders of them")
    args = ap.parse_args()
    files = [f for p in args.paths for f in (sorted(p.iterdir()) if p.is_dir() else [p])]
    pairs = pair_shots(files)
    if not pairs:
        raise SystemExit("no DNG with a matching '<name> preview.PNG'")
    for dng, png in pairs:
        measure(dng, png)


if __name__ == "__main__":
    main()
