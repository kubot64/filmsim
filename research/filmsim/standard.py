"""The standard look: a plain S-shaped tone curve and nothing else (#91).

The App Store build ships no Fujifilm LUT (ADR 0010), so without this the only built-in look
would be the Portra 400VC negative. This one adds no colour of its own: no hue rotation, no
per-colour saturation, no film or print model. Scene-linear F-Gamut goes through one tone curve
per channel, then to sRGB primaries and the sRGB encoding, baked into a .cube with the same
interface as the official LUTs (F-Log2 / F-Gamut in, sRGB codes out; ADR 0006).

Choices, measured in research/notes/standard-look.md:

- The curve is applied per channel in F-Gamut (BT.2020 primaries), before going to sRGB. Of the
  three ways tried on the ColorChecker, it moved hues least among the per-channel ones (mean 2.3°)
  and let bright saturated colours fade towards white keeping their hue. A curve on luminance that
  scales RGB kept hues exactly in range but clipped bright reds and skin into yellow and orange.
- Mid-grey stays at 18% (sRGB code 0.46), where every other look puts it, so the exposure anchor
  and the brightness match hold whatever look is chosen.
- `CONTRAST` sets the mid-tone slope: 1.5 gives 1.23 (log display over log scene at mid-grey),
  about the mid-tone contrast of the other built-in looks, so switching looks does not change it.
"""

from __future__ import annotations

import colour
import numpy as np

from filmsim.cube import CubeLUT
from filmsim.flog2 import FLOG2
from filmsim.gamut import BT709, F_GAMUT, MIDDLE_GREY, apply_matrix, conversion_matrix

CONTRAST = 1.5
TITLE = "Standard (tone curve only)"


def tone_curve(e: np.ndarray, contrast: float = CONTRAST) -> np.ndarray:
    """Scene-linear to display-linear: e^c / (e^c + k), with k keeping mid-grey at 18%.

    0 stays 0, it rises monotonically and approaches 1 without reaching it, so highlights roll
    off instead of clipping. The same form as the print curve of the negative looks (negative.py).
    """
    e = np.clip(np.asarray(e, dtype=np.float64), 0.0, None)
    k = MIDDLE_GREY**contrast * (1 / MIDDLE_GREY - 1)
    p = e**contrast
    return p / (p + k)


def render(linear: np.ndarray, contrast: float = CONTRAST) -> np.ndarray:
    """Scene-linear F-Gamut (..., 3) to sRGB code values in [0, 1]."""
    y = apply_matrix(tone_curve(linear, contrast), conversion_matrix(F_GAMUT, BT709))
    return colour.cctf_encoding(np.clip(y, 0.0, 1.0), function="sRGB")


def bake_lut(size: int = 65) -> CubeLUT:
    """F-Log2 / F-Gamut codes in, sRGB codes out, at the official LUTs' 65 grid."""
    grid = CubeLUT.identity(size).table
    return CubeLUT(size, render(FLOG2.decode(grid)), np.zeros(3), np.ones(3), TITLE)
