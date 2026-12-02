from pathlib import Path

import numpy as np
import pytest

from filmsim.neutral import (
    WB_STEP,
    Cast,
    Shot,
    box_pixels,
    card_cast,
    group_shots,
    neutralizing_wb_shift,
)
from filmsim.pipeline import wb_shift_gains


def test_group_shots_attaches_companions_by_stem():
    stem = "FilmSim 20261203-120000-001"
    names = [
        f"{stem}.DNG",
        f"{stem} preview.PNG",
        f"{stem} iphone.HEIC",
        "FilmSim 20261203-120005-002.DNG",  # nothing saved with it
        "FilmSim 20261203-120009-003 iphone.heic",  # no DNG
        "IMG_0001.HEIC",
    ]
    shots = group_shots([Path(n) for n in names])
    assert shots == [
        Shot(Path(f"{stem}.DNG"), Path(f"{stem} preview.PNG"), Path(f"{stem} iphone.HEIC")),
        Shot(Path("FilmSim 20261203-120005-002.DNG")),
    ]


def test_box_pixels_takes_the_fractions_of_the_image():
    img = np.zeros((100, 200, 3))
    img[40:60, 90:110] = 1.0
    px = box_pixels(img, (0.45, 0.4, 0.55, 0.6))
    assert px.shape == (20 * 20, 3)
    assert np.all(px == 1.0)


def test_box_pixels_keeps_at_least_one_pixel_and_rejects_outside_boxes():
    assert box_pixels(np.ones((10, 10, 3)), (0.5, 0.5, 0.51, 0.51)).shape == (1, 3)
    with pytest.raises(ValueError):
        box_pixels(np.ones((10, 10, 3)), (0.6, 0.5, 0.4, 0.7))


def test_card_cast_of_a_tinted_card():
    rng = np.random.default_rng(0)
    card = np.array([0.5 * 2**0.2, 0.5, 0.5 * 2**-0.3]) * rng.normal(1, 0.01, (500, 1))
    cast = card_cast(card)
    assert cast.red_green == pytest.approx(0.2, abs=1e-3)
    assert cast.blue_green == pytest.approx(-0.3, abs=1e-3)
    assert cast.spread < 1e-6  # a common brightness factor does not tint the card
    assert cast.clipped == 0.0


def test_card_cast_reports_uneven_and_clipped_cards():
    card = np.array([[0.2, 0.2, 0.2]] * 50 + [[1.0, 1.0, 0.6]] * 50)
    cast = card_cast(card, clip=0.99)
    assert cast.spread > 0.3
    assert cast.clipped == pytest.approx(0.5)


def test_card_cast_of_a_black_card_is_nan():
    assert np.isnan(card_cast(np.zeros((4, 3))).red_green)


def test_neutralizing_wb_shift_brings_the_card_to_neutral():
    """The recipe's WB gains with the returned shifts make the card's R = G = B."""
    rng = np.random.default_rng(1)
    for _ in range(100):
        rg, bg = rng.uniform(-0.3, 0.3, 2)
        r_shift, b_shift = neutralizing_wb_shift(Cast(rg, bg, 0.0, 0.0))
        card = np.array([2**rg, 1.0, 2**bg]) * wb_shift_gains(r_shift, b_shift, WB_STEP)
        np.testing.assert_allclose(card, 1.0, err_msg=f"rg={rg} bg={bg}")


def test_neutral_card_needs_no_shift():
    assert neutralizing_wb_shift(Cast(0.0, 0.0, 0.0, 0.0)) == (0.0, 0.0)
