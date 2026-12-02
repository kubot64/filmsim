"""How far the as-shot white balance leaves a white or grey card from neutral (#71).

Examples:
    uv run python scripts/neutral_card.py samples/iphone-2026-12-03-card/
    uv run python scripts/neutral_card.py --box 0.3,0.6,0.5,0.8 --sheet samples/.../FilmSim*.DNG

Shoot with white paper or a grey card in the middle of the frame (Debug build; Settings →
開発用 → DNG, and if wanted the preview frame and the iPhone photo too). Per DNG it prints the
card's log2 R/G and B/G (0 is neutral; R/G above 0 and B/G below 0 is warm) on:

- photo: the DNG developed with CIRAWFilter and its as-shot white balance, as the app does
- preview: the preview frame saved with it ("<stem> preview.PNG"), if any
- iphone: the photo the iPhone processed itself ("<stem> iphone.HEIC"), if any

and the recipe WB R / WB B that would bring the photo's card to neutral. A card that is uneven
(spread above 0.05 stops: it does not fill the box, or the light falls on it unevenly) or
clipped is marked, as its value is not the card's colour.

The box is (left, top, right, bottom) as fractions of the upright picture cut to `--focal`, like
the app keeps it. `--sheet` writes out/neutral_card/<stem>.jpg with the box drawn on each source,
to check that the card fills it.

CIRAWFilter and Core Image do the decoding (filmsim.ciraw), so macOS only.
"""

from __future__ import annotations

import argparse
from pathlib import Path

import numpy as np
import rawpy
from PIL import Image, ImageDraw

from filmsim.ciraw import load_image_linear_ci, load_raw_linear_ciraw
from filmsim.neutral import (
    CLIP_LEVEL,
    Cast,
    box_pixels,
    card_cast,
    group_shots,
    neutralizing_wb_shift,
)
from filmsim.preview_frame import crop_to_focal, rotate_upright, srgb_to_linear

RESEARCH = Path(__file__).resolve().parent.parent
SHEET_DIR = RESEARCH / "out" / "neutral_card"
UNEVEN_STOPS = 0.05
CLIPPED_SHARE = 0.01
SHEET_HEIGHT = 480


def parse_box(text: str) -> tuple[float, float, float, float]:
    values = tuple(float(v) for v in text.split(","))
    if len(values) != 4:
        raise argparse.ArgumentTypeError("box is left,top,right,bottom")
    return values  # type: ignore[return-value]


def load_sources(shot, focal: float) -> tuple[dict[str, np.ndarray], int]:
    """Upright linear images by source, cut to `focal` mm (0: whole frame), and the ISO."""
    photo, info = load_raw_linear_ciraw(shot.dng)
    images = {"photo": photo}
    if shot.preview:
        with rawpy.imread(str(shot.dng)) as raw:
            flip = raw.sizes.flip
        with Image.open(shot.preview) as im:
            codes = np.asarray(im.convert("RGB"))
        images["preview"] = rotate_upright(srgb_to_linear(codes), flip)
    if shot.iphone:
        images["iphone"] = load_image_linear_ci(shot.iphone)
    if focal:
        images = {k: crop_to_focal(v, focal) for k, v in images.items()}
    return images, info["exif"].get("iso")


def flags(cast: Cast) -> str:
    out = []
    if cast.spread > UNEVEN_STOPS:
        out.append("uneven")
    if cast.clipped > CLIPPED_SHARE:
        out.append("clipped")
    return ",".join(out)


def cells(cast: Cast | None) -> str:
    if cast is None:
        return f"{'—':>6} {'—':>6}"
    return f"{cast.red_green:+6.3f} {cast.blue_green:+6.3f}"


def write_sheet(stem: str, images: dict[str, np.ndarray], box) -> Path:
    """The sources side by side, each with the box outlined. Display P3 shown as sRGB: for
    checking where the card is, not its colour."""
    tiles = []
    for img in images.values():
        peak = float(np.percentile(img, 99.5)) or 1.0
        v = np.clip(img / peak, 0, 1)
        codes = np.where(v <= 0.0031308, v * 12.92, 1.055 * v ** (1 / 2.4) - 0.055)
        tile = Image.fromarray((codes * 255 + 0.5).astype(np.uint8))
        tile = tile.resize((round(tile.width * SHEET_HEIGHT / tile.height), SHEET_HEIGHT))
        left, top, right, bottom = box
        ImageDraw.Draw(tile).rectangle(
            (left * tile.width, top * tile.height, right * tile.width, bottom * tile.height),
            outline=(255, 0, 255),
            width=2,
        )
        tiles.append(tile)
    sheet = Image.new("RGB", (sum(t.width for t in tiles), SHEET_HEIGHT))
    x = 0
    for t in tiles:
        sheet.paste(t, (x, 0))
        x += t.width
    SHEET_DIR.mkdir(parents=True, exist_ok=True)
    path = SHEET_DIR / f"{stem}.jpg"
    sheet.save(path, quality=90)
    return path


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+", type=Path, help="DNGs and their companions, or folders")
    ap.add_argument(
        "--box",
        type=parse_box,
        default=(0.45, 0.45, 0.55, 0.55),
        help="left,top,right,bottom fractions of the kept picture (default: the middle tenth)",
    )
    ap.add_argument(
        "--focal", type=float, default=35, help="mm to cut to, like the app; 0 for the whole frame"
    )
    ap.add_argument("--sheet", action="store_true", help="write out/neutral_card/<stem>.jpg")
    args = ap.parse_args()
    files = [f for p in args.paths for f in (sorted(p.iterdir()) if p.is_dir() else [p])]
    shots = group_shots(files)
    if not shots:
        raise SystemExit("no DNG")

    print(
        f"{'shot':34s} {'ISO':>6} {'as-shot':>13} {'preview':>13} {'iphone':>13}"
        f" {'WB→neutral':>13}  notes"
    )
    print(f"{'':34s} {'':>6}" + f" {'R/G':>6} {'B/G':>6}" * 3 + f" {'R':>6} {'B':>6}")
    for shot in shots:
        images, iso = load_sources(shot, args.focal)
        clip = {"photo": None, "preview": CLIP_LEVEL, "iphone": CLIP_LEVEL}
        casts = {k: card_cast(box_pixels(v, args.box), clip[k]) for k, v in images.items()}
        r, b = neutralizing_wb_shift(casts["photo"])
        notes = [f"{k} {f}" for k, c in casts.items() if (f := flags(c))]
        if args.sheet:
            notes.append(str(write_sheet(shot.dng.stem, images, args.box).relative_to(RESEARCH)))
        print(
            f"{shot.dng.stem:34s} {iso if iso is not None else '?':>6}"
            f" {cells(casts['photo'])} {cells(casts.get('preview'))} {cells(casts.get('iphone'))}"
            f" {r:+6.1f} {b:+6.1f}  {'  '.join(notes)}"
        )


if __name__ == "__main__":
    main()
