from pathlib import Path

import colour
import numpy as np

from filmsim.cube import CubeLUT
from filmsim.flog2 import FLOG2
from filmsim.gamut import BT709, BT2020, F_GAMUT, apply_matrix, conversion_matrix
from filmsim.standard import CONTRAST, bake_lut, render, tone_curve

COMMITTED = Path(__file__).parents[2] / "ios/FilmSim/LUTs/Standard_65grid.cube"
STOPS = np.arange(-10.0, 8.0, 0.25)


def lch(srgb: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    lab = colour.XYZ_to_Lab(colour.sRGB_to_XYZ(srgb))
    hue = np.degrees(np.arctan2(lab[..., 2], lab[..., 1])) % 360
    return lab[..., 0], np.hypot(lab[..., 1], lab[..., 2]), hue


def colorchecker_linear() -> np.ndarray:
    """The 24 ColorChecker patches under D65, scene-linear F-Gamut."""
    shape = colour.SpectralShape(400, 700, 10)
    cmfs = colour.MSDS_CMFS["CIE 1931 2 Degree Standard Observer"].copy().align(shape)
    d65 = colour.SDS_ILLUMINANTS["D65"].copy().align(shape)
    sds = colour.SDS_COLOURCHECKERS["ColorChecker N Ohta"].values()
    xyz = np.array(
        [
            colour.sd_to_XYZ(
                sd.copy().align(shape), cmfs=cmfs, illuminant=d65, method="Integration"
            )
            / 100
            for sd in sds
        ]
    )
    return xyz @ BT2020.from_xyz().T


def test_mid_grey_stays_at_18_percent():
    assert abs(tone_curve(0.18) - 0.18) < 1e-12
    out = render(np.full(3, 0.18))
    np.testing.assert_allclose(colour.cctf_decoding(out, function="sRGB"), 0.18, atol=1e-9)


def test_tone_curve_rises_from_black_towards_white():
    y = tone_curve(0.18 * 2.0**STOPS)
    assert tone_curve(0.0) == 0.0
    assert np.all(np.diff(y) > 0)
    assert np.all(y < 1)
    assert y[STOPS == 5.0][0] > 0.95  # five stops over mid-grey is nearly white


def test_mid_tone_slope_follows_the_contrast():
    """d log(display) / d log(scene) at mid-grey is c (1 - 0.18)."""
    h = 1e-4
    slope = (np.log(tone_curve(0.18 * np.exp(h))) - np.log(tone_curve(0.18 * np.exp(-h)))) / (2 * h)
    assert abs(slope - CONTRAST * (1 - 0.18)) < 1e-6


def test_greys_stay_neutral_from_black_to_white():
    out = render(np.repeat((0.18 * 2.0**STOPS)[:, None], 3, axis=1))
    np.testing.assert_allclose(out[:, 0], out[:, 1], atol=1e-12)
    np.testing.assert_allclose(out[:, 2], out[:, 1], atol=1e-12)


def test_colorchecker_hues_barely_move():
    """No colour of its own: against the chart's own colours (no tone curve), hues move little."""
    lin = colorchecker_linear()
    plain = colour.cctf_encoding(
        np.clip(apply_matrix(lin, conversion_matrix(F_GAMUT, BT709)), 0, 1), function="sRGB"
    )
    _, c0, h0 = lch(plain)
    _, c1, h1 = lch(render(lin))
    coloured = c0 > 15
    dh = np.abs((h1 - h0 + 180) % 360 - 180)[coloured]
    assert dh.mean() < 3.0
    assert dh.max() < 8.0
    ratio = np.median(c1[coloured] / c0[coloured])
    assert 1.0 < ratio < 1.25  # the contrast adds a little saturation, as on any camera


def test_bright_colours_fade_towards_white_keeping_their_hue():
    red = colorchecker_linear()[14]
    lightness, chroma, hue = lch(np.stack([render(red * 2.0**s) for s in (0, 2, 4)]))
    assert np.all(np.diff(lightness) > 0)
    assert np.all(np.diff(chroma) < 0)
    assert np.ptp(hue) < 10


def test_committed_lut_matches_the_model():
    """ios/FilmSim/LUTs/Standard_65grid.cube must be re-baked when the model changes."""
    committed = CubeLUT.load(COMMITTED)
    fresh = bake_lut(size=committed.size)
    np.testing.assert_allclose(committed.table, fresh.table, atol=2e-6)


def test_lut_takes_flog2_codes():
    lut = CubeLUT.load(COMMITTED)
    grey = lut.apply(np.full(3, FLOG2.encode(0.18)))
    np.testing.assert_allclose(colour.cctf_decoding(grey, function="sRGB"), 0.18, atol=0.005)
