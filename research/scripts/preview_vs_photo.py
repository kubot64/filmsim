"""How the photo differs from the live preview, per shot (#65, #92).

Examples:
    uv run python scripts/preview_vs_photo.py samples/iphone-2026-12-01-ev/
    uv run python scripts/preview_vs_photo.py --table samples/iphone-2026-12-0*/

Takes DNGs and the preview frames saved next to them (Debug build, Settings → 開発用 →
プレビューのコマも保存) and pairs them by name. Both are cut to the shot's focal length first
(`--focal`, 35mm like the app's default), as the app measures them.

Per pair it prints the EXIF of the photo and of the frame, the DNG's BaselineExposure, the
brightness match the app adds (`match_stops`), and the photo-over-frame gap in stops before the
match, per level of the frame's linear luminance. A gap that is the same at every level is a gain;
one that grows toward the shadows is a tone difference.

`--table` prints one line per pair instead: ISO, BaselineExposure, the match, the colour gaps
after the match (R/G and B/G in log2 stops, the photo's saturation as a share of the frame's)
and the ΔE2000 median between the two through the Provia look, before and after the match.

The photo side is CIRAWFilter's linear output (filmsim.ciraw), so macOS only.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
import rawpy
from PIL import Image

from filmsim import P3_D65, CubeLUT, Recipe, render
from filmsim.anchor import luminance
from filmsim.ciraw import load_raw_linear_ciraw
from filmsim.gamut import BT709
from filmsim.metrics import delta_e_stats
from filmsim.preview_frame import (
    block_means,
    color_gaps,
    crop_to_focal,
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
RESEARCH = Path(__file__).resolve().parent.parent
PROVIA = RESEARCH / "luts" / "official" / "FLog2_to_PROVIA_65grid_V.1.00.cube"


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


def load_pair(dng: Path, png: Path, focal: float):
    """Upright linear photo and frame, both cut to `focal` mm (0: whole frame)."""
    photo, info = load_raw_linear_ciraw(dng)
    with rawpy.imread(str(dng)) as raw:
        flip = raw.sizes.flip
    codes, frame_exif, space = frame_info(png)
    if "srgb" not in space.lower() and "p3" not in space.lower():
        print(f"  warning: {png.name} has {space or 'no colour space'}; decoded as sRGB anyway")
    frame = rotate_upright(srgb_to_linear(codes), flip)
    if focal:
        photo, frame = crop_to_focal(photo, focal), crop_to_focal(frame, focal)
    return photo, frame, info, frame_exif, space, codes.shape


def blocks_rgb(img: np.ndarray) -> np.ndarray:
    return np.stack([block_means(img[..., c], ROWS, COLS) for c in range(3)], axis=-1)


def measure(dng: Path, png: Path, focal: float) -> None:
    photo, frame, info, frame_exif, space, shape = load_pair(dng, png, focal)
    frame_space = P3_D65 if "P3" in space else BT709
    photo_y = block_means(luminance(photo, P3_D65), ROWS, COLS)
    frame_y = block_means(luminance(frame, frame_space), ROWS, COLS)
    e = info["exif"]
    print(f"{dng.name}")
    print(
        f"  photo  1/{round(1 / e['exposure_time'])}s ISO {e['iso']} bias {e['exposure_bias']}"
        f"  BaselineExposure {info['baseline_exposure']:+.2f}"
    )
    print(f"  frame  {describe(frame_exif)}  {space}  {shape[1]}x{shape[0]}")

    mid = (frame_y >= MID_TONES[0]) & (frame_y < MID_TONES[1])
    if mid.any():
        gap = np.median(np.log2(photo_y[mid] / frame_y[mid]))
        print(
            f"  photo is {gap:+.2f} stops from the frame (median of {int(mid.sum())} mid-tone blocks)"
        )
    print(
        f"  brightness match (#92) would add {match_stops(frame, photo, P3_D65):+.2f} stops to the photo"
    )
    print("  frame Y range        blocks  photo − frame  (before the match)")
    for g in gap_by_level(frame_y, photo_y, EDGES):
        if g.blocks:
            print(f"  {g.low:8.4f}–{g.high:<8.4f}  {g.blocks:6d}  {g.stops:+6.2f} stops")


def table_row(dng: Path, png: Path, focal: float, luts: dict | None) -> str:
    photo, frame, info, _, space, _ = load_pair(dng, png, focal)
    stops = match_stops(frame, photo, P3_D65)
    frame_b, photo_b = blocks_rgb(frame), blocks_rgb(photo)
    gap = color_gaps(frame_b, photo_b * 2.0**stops, P3_D65, MID_TONES)
    row = (
        f"{dng.stem:34s} {info['exif']['iso']:>6} {info['baseline_exposure']:+6.2f} {stops:+6.2f}"
        f" {gap.red_green:+6.3f} {gap.blue_green:+6.3f} {gap.saturation:6.2f}"
    )
    if luts is None:
        return row + "      —      —"
    look = Recipe(film_sim="provia")
    preview = render(frame_b, look, luts, input_space=P3_D65)
    before = delta_e_stats(preview, render(photo_b, look, luts, input_space=P3_D65))["median"]
    after = delta_e_stats(
        preview, render(photo_b, look, luts, input_space=P3_D65, exposure_compensation_ev=stops)
    )["median"]
    return row + f" {before:6.1f} {after:6.1f}"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+", type=Path, help="DNGs and preview PNGs, or folders of them")
    ap.add_argument(
        "--focal", type=float, default=35, help="mm to cut both to; 0 for the whole frame"
    )
    ap.add_argument("--table", action="store_true", help="one line per pair")
    args = ap.parse_args()
    files = [f for p in args.paths for f in (sorted(p.iterdir()) if p.is_dir() else [p])]
    pairs = pair_shots(files)
    if not pairs:
        raise SystemExit("no DNG with a matching '<name> preview.PNG'")
    if not args.table:
        for dng, png in pairs:
            measure(dng, png, args.focal)
        return
    luts = {"provia": CubeLUT.load(PROVIA)} if PROVIA.exists() else None
    print(
        f"{'shot':34s} {'ISO':>6} {'BL':>6} {'match':>6} {'R/G':>6} {'B/G':>6} {'sat':>6} {'ΔE':>6} {'ΔE':>6}"
    )
    print(f"{'':34s} {'':>6} {'':>6} {'':>6} {'':>6} {'':>6} {'':>6} {'before':>6} {'after':>6}")
    for dng, png in pairs:
        print(table_row(dng, png, args.focal, luts))


if __name__ == "__main__":
    main()
