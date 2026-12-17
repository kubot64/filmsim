"""Compare a saved preview frame with the photo developed from the same shot (#65).

Debug builds can save, next to each DNG, the camera's video frame that was on screen when the
shutter was pressed ("<stem>.DNG" and "<stem> preview.PNG"). The preview runs that frame through
the same pipeline as the photo, after Core Image linearizes its 8-bit codes. So the brightness
gap between preview and photo is the gap between the two linear inputs, measured here per block
of the picture and per brightness level of the frame.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

import numpy as np

from filmsim.anchor import luminance
from filmsim.gamut import RGBSpace

PREVIEW_SUFFIX = " preview"


def pair_shots(paths: list[Path]) -> list[tuple[Path, Path]]:
    """(DNG, preview PNG) for every DNG that has a preview frame with the same stem."""
    pngs = {
        p.stem[: -len(PREVIEW_SUFFIX)]: p
        for p in paths
        if p.suffix.lower() == ".png" and p.stem.endswith(PREVIEW_SUFFIX)
    }
    return [
        (p, pngs[p.stem]) for p in sorted(paths) if p.suffix.lower() == ".dng" and p.stem in pngs
    ]


def frame_color_space(png_info: dict) -> str:
    """The color space the app wrote into the frame ("colorSpace=<name>"), or "" if none.

    ImageIO stores the PNG description in the XMP packet (dc:description), not in a text chunk.
    """
    texts = [str(png_info.get("Description", "")), str(png_info.get("XML:com.adobe.xmp", ""))]
    for text in texts:
        if match := re.search(r"colorSpace=([^<\s]+)", text):
            return match.group(1)
    return ""


def srgb_to_linear(codes: np.ndarray) -> np.ndarray:
    """The sRGB decoding Core Image applies to a frame tagged sRGB or Display P3 (8-bit codes in)."""
    v = np.asarray(codes, dtype=np.float64) / 255.0
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def rotate_upright(img: np.ndarray, flip: int) -> np.ndarray:
    """Turn a sensor-native image like LibRaw's `sizes.flip` says the shot was held."""
    turns = {0: 0, 3: 2, 5: 1, 6: -1}  # np.rot90 quarter turns, counter-clockwise
    if flip not in turns:
        raise ValueError(f"unsupported flip {flip}")
    return np.rot90(img, turns[flip])


def block_means(img: np.ndarray, rows: int, cols: int) -> np.ndarray:
    """Mean of each cell of a rows x cols grid over the whole 2-D image.

    Cells split the pixels as evenly as they can, so images of different sizes cover the same
    parts of the picture cell for cell.
    """
    h, w = img.shape[:2]
    r = np.add.reduceat(img, np.arange(rows) * h // rows, axis=0)
    r = np.add.reduceat(r, np.arange(cols) * w // cols, axis=1)
    heights = np.diff(np.append(np.arange(rows) * h // rows, h))
    widths = np.diff(np.append(np.arange(cols) * w // cols, w))
    return r / np.outer(heights, widths)


# The live preview scales the frame's saturation by this before the look (#92). The iPhone's video
# is more saturated than the RAW develop: the photo had 0.7-0.9 of the frame's chroma on 15 pairs
# (research/notes/preview-vs-photo-match.md). 0.9 lowered ΔE on all 14 usable pairs; 0.85 and
# below made some worse. Same as PreviewColor.saturation in FilmSimCore.
PREVIEW_SATURATION = 0.9


def scale_saturation(rgb: np.ndarray, k: float, space: RGBSpace) -> np.ndarray:
    """Moves linear RGB towards (k < 1) or away from its own grey of the same luminance."""
    rgb = np.asarray(rgb, dtype=np.float64)
    y = luminance(rgb, space)[..., None]
    return y + (rgb - y) * k


# The main camera is a 24mm equivalent; FocalLength crops a centered 3:2 from it (SensorCrop).
WIDE_EQUIVALENT_MM = 24.0


def crop_to_focal(img: np.ndarray, millimeters: float) -> np.ndarray:
    """The centered 3:2 a focal length keeps, as SensorCrop.rectThreeByTwo cuts it.

    Works on the long side, so an upright portrait image crops like the sensor-native one.
    The long side keeps 24/mm of itself (all of it at 24mm or wider), shrunk to fit.
    """
    h, w = img.shape[:2]
    long_side, short_side = max(h, w), min(h, w)
    keep_long = long_side * min(1.0, WIDE_EQUIVALENT_MM / millimeters)
    keep_short = keep_long * 2 / 3
    if keep_short > short_side:
        keep_short = short_side
        keep_long = min(long_side, keep_short * 3 / 2)
    rows, cols = (keep_long, keep_short) if h >= w else (keep_short, keep_long)
    top, left = round((h - rows) / 2), round((w - cols) / 2)
    return img[top : top + round(rows), left : left + round(cols)]


@dataclass(frozen=True)
class ColorGap:
    """Photo against frame over mid-tone blocks: log2 ratio shifts of R/G and B/G, and the
    photo's chroma (distance from its own grey) as a share of the frame's."""

    red_green: float
    blue_green: float
    saturation: float


def color_gaps(
    frame_rgb: np.ndarray, photo_rgb: np.ndarray, space: RGBSpace, mid: tuple[float, float]
) -> ColorGap:
    """`frame_rgb` and `photo_rgb` are (..., 3) linear block means of the same picture, the photo
    already at the frame's brightness. Blocks whose frame luminance is outside `mid` are left out,
    and saturation looks only at blocks with some colour (chroma above 0.08)."""
    f = np.reshape(frame_rgb, (-1, 3)).astype(np.float64)
    p = np.reshape(photo_rgb, (-1, 3)).astype(np.float64)
    fy, py = luminance(f, space), luminance(p, space)
    ok = (fy >= mid[0]) & (fy < mid[1]) & np.all(f > 0, axis=1) & np.all(p > 0, axis=1)
    if not ok.any():
        return ColorGap(float("nan"), float("nan"), float("nan"))
    f, p, fy, py = f[ok], p[ok], fy[ok], py[ok]
    rg = float(np.median(np.log2((p[:, 0] / p[:, 1]) / (f[:, 0] / f[:, 1]))))
    bg = float(np.median(np.log2((p[:, 2] / p[:, 1]) / (f[:, 2] / f[:, 1]))))
    fc = np.linalg.norm(f / fy[:, None] - 1, axis=1)
    pc = np.linalg.norm(p / py[:, None] - 1, axis=1)
    coloured = fc > 0.08
    sat = float(np.median(pc[coloured] / fc[coloured])) if coloured.any() else float("nan")
    return ColorGap(rg, bg, sat)


# The photo is brought to the preview's brightness by at most this many stops either way.
MATCH_LIMIT_STOPS = 4.0
# Grid for the brightness match (short side x long side): block means first, so noise and the
# small shift between the frame and the photo do not move the median.
MATCH_GRID = (48, 64)


def match_stops(frame_linear: np.ndarray, photo_linear: np.ndarray, space: RGBSpace) -> float:
    """Stops to add to the photo so its median brightness is the preview frame's (#92).

    Both are linear (H, W, 3) images of the same picture, in `space`; sizes may differ. The
    median of block-mean luminance is compared, so a highlight or a dark corner does not
    decide it. 0 when either is black. Clamped to +/-MATCH_LIMIT_STOPS.
    """
    medians = []
    for img in (frame_linear, photo_linear):
        y = luminance(np.asarray(img, dtype=np.float64), space)
        short, long = MATCH_GRID
        rows, cols = (short, long) if y.shape[0] <= y.shape[1] else (long, short)
        rows, cols = min(rows, y.shape[0]), min(cols, y.shape[1])
        medians.append(float(np.median(block_means(y, rows, cols))))
    frame_median, photo_median = medians
    if frame_median <= 0 or photo_median <= 0:
        return 0.0
    stops = float(np.log2(frame_median / photo_median))
    return float(np.clip(stops, -MATCH_LIMIT_STOPS, MATCH_LIMIT_STOPS))


@dataclass(frozen=True)
class LevelGap:
    """Blocks whose frame luminance falls in [low, high): how many, and the photo's median gap."""

    low: float
    high: float
    blocks: int
    stops: float  # median log2(photo / frame); positive means the photo is brighter


def gap_by_level(frame_y: np.ndarray, photo_y: np.ndarray, edges: list[float]) -> list[LevelGap]:
    """Photo-over-frame brightness gap in stops, binned by the frame's linear luminance."""
    frame_y, photo_y = np.ravel(frame_y), np.ravel(photo_y)
    ok = (frame_y > 0) & (photo_y > 0)
    stops = np.full(frame_y.shape, np.nan)
    stops[ok] = np.log2(photo_y[ok] / frame_y[ok])
    out = []
    for low, high in zip(edges[:-1], edges[1:], strict=True):
        sel = ok & (frame_y >= low) & (frame_y < high)
        n = int(sel.sum())
        out.append(LevelGap(low, high, n, float(np.median(stops[sel])) if n else float("nan")))
    return out
