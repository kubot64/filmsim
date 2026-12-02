"""How far a white balance leaves a white or grey card from neutral (#71).

A card that reflects every wavelength alike should come out with R = G = B in linear RGB whose
white is D65 (Display P3 and sRGB both are). Under a white balance that fully corrects the light,
its log2 R/G and B/G are 0; what is left is the cast the white balance kept. Measured on the
photo developed with the DNG's as-shot white balance, and, when they were saved next to it, on
the preview frame and on the photo the iPhone processed itself ("<stem>.DNG",
"<stem> preview.PNG", "<stem> iphone.HEIC").
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

import numpy as np

from filmsim.pipeline import wb_shift_gains
from filmsim.preview_frame import PREVIEW_SUFFIX

IPHONE_SUFFIX = " iphone"
# A card brighter than this in any channel (linear, 8-bit sources) is clipped and reads too neutral.
CLIP_LEVEL = 0.99


@dataclass(frozen=True)
class Shot:
    """A DNG and whichever companions were saved with it."""

    dng: Path
    preview: Path | None = None
    iphone: Path | None = None


def group_shots(paths: list[Path]) -> list[Shot]:
    """One `Shot` per DNG, with the preview PNG and iPhone HEIC of the same stem when present."""
    companions: dict[str, dict[str, Path]] = {}
    for p in paths:
        for kind, suffix, ext in (
            ("preview", PREVIEW_SUFFIX, ".png"),
            ("iphone", IPHONE_SUFFIX, ".heic"),
        ):
            if p.suffix.lower() == ext and p.stem.endswith(suffix):
                companions.setdefault(p.stem[: -len(suffix)], {})[kind] = p
    return [
        Shot(p, **companions.get(p.stem, {})) for p in sorted(paths) if p.suffix.lower() == ".dng"
    ]


def box_pixels(img: np.ndarray, box: tuple[float, float, float, float]) -> np.ndarray:
    """(N, 3) pixels inside `box`, given as (left, top, right, bottom) fractions of the image."""
    h, w = img.shape[:2]
    left, top, right, bottom = box
    if not (0 <= left < right <= 1 and 0 <= top < bottom <= 1):
        raise ValueError(f"box {box} is not inside the image")
    x0, x1 = int(left * w), max(int(left * w) + 1, round(right * w))
    y0, y1 = int(top * h), max(int(top * h) + 1, round(bottom * h))
    return np.reshape(img[y0:y1, x0:x1, :3], (-1, 3))


@dataclass(frozen=True)
class Cast:
    """The card's colour: log2 of R/G and B/G (0 for neutral, positive when that channel is
    stronger), how uneven it is (largest per-pixel standard deviation of the two, in stops), and
    the share of its pixels with a channel at the clip level."""

    red_green: float
    blue_green: float
    spread: float
    clipped: float


def card_cast(pixels: np.ndarray, clip: float | None = None) -> Cast:
    """Cast of a card from its linear (N, 3) pixels. Channel medians, so a speck or noise does
    not move it. `clip` is the clip level of the source (None when it has none)."""
    p = np.asarray(pixels, dtype=np.float64)
    r, g, b = np.median(p, axis=0)
    if min(r, g, b) <= 0:
        return Cast(float("nan"), float("nan"), float("nan"), float("nan"))
    ok = np.all(p > 0, axis=1)
    spread = max(
        float(np.std(np.log2(p[ok, 0] / p[ok, 1]))), float(np.std(np.log2(p[ok, 2] / p[ok, 1])))
    )
    clipped = float(np.mean(np.any(p >= clip, axis=1))) if clip is not None else 0.0
    return Cast(float(np.log2(r / g)), float(np.log2(b / g)), spread, clipped)


# The recipe's WB R / WB B multiply R and B by 1 + WB_STEP x shift (filmsim.pipeline).
WB_STEP = float(wb_shift_gains(1.0, 1.0)[0] - 1.0)


def neutralizing_wb_shift(cast: Cast) -> tuple[float, float]:
    """The recipe WB R / WB B shifts that would bring the card to neutral. Not clamped to the
    recipe's ±9, so a value past it shows how far the setting falls short."""
    return (
        (2.0**-cast.red_green - 1.0) / WB_STEP,
        (2.0**-cast.blue_green - 1.0) / WB_STEP,
    )
