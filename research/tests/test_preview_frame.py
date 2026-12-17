from pathlib import Path

import numpy as np
import pytest

from filmsim import P3_D65
from filmsim.preview_frame import (
    PREVIEW_SATURATION,
    block_means,
    color_gaps,
    crop_to_focal,
    frame_color_space,
    gap_by_level,
    match_stops,
    pair_shots,
    rotate_upright,
    scale_saturation,
    srgb_to_linear,
)


def test_pair_shots_matches_dng_and_preview_by_stem():
    names = [
        "FilmSim 20261201-120000-001.DNG",
        "FilmSim 20261201-120000-001 preview.PNG",
        "FilmSim 20261201-120005-002.DNG",  # no preview frame
        "FilmSim 20261201-120009-003 preview.png",  # no DNG
        "IMG_0001.HEIC",
    ]
    pairs = pair_shots([Path(n) for n in names])
    assert pairs == [
        (Path("FilmSim 20261201-120000-001.DNG"), Path("FilmSim 20261201-120000-001 preview.PNG"))
    ]


def test_srgb_to_linear_known_codes():
    np.testing.assert_allclose(srgb_to_linear(np.array([0, 255])), [0.0, 1.0])
    # Code 118 is about 18% grey; code 10 is on the linear segment.
    assert srgb_to_linear(np.array(118)) == pytest.approx(0.1812, abs=1e-4)
    assert srgb_to_linear(np.array(10)) == pytest.approx(10 / 255 / 12.92)


def test_rotate_upright_follows_libraw_flip():
    img = np.array([[1, 2], [3, 4]])
    np.testing.assert_array_equal(rotate_upright(img, 0), img)
    np.testing.assert_array_equal(rotate_upright(img, 6), [[3, 1], [4, 2]])  # 90° clockwise
    np.testing.assert_array_equal(rotate_upright(img, 5), [[2, 4], [1, 3]])  # 90° counter-clockwise
    np.testing.assert_array_equal(rotate_upright(img, 3), [[4, 3], [2, 1]])
    with pytest.raises(ValueError):
        rotate_upright(img, 1)


def test_block_means_covers_the_whole_image():
    img = np.arange(5 * 7, dtype=float).reshape(5, 7)
    out = block_means(img, 2, 3)
    assert out.shape == (2, 3)
    # Rows split 0-1 | 2-4, columns 0-1 | 2-3 | 4-6.
    assert out[0, 0] == pytest.approx(img[:2, :2].mean())
    assert out[1, 2] == pytest.approx(img[2:, 4:].mean())
    assert block_means(img, 1, 1)[0, 0] == pytest.approx(img.mean())


def test_block_means_line_up_across_sizes():
    big = np.repeat(np.repeat(np.arange(12.0).reshape(3, 4), 8, axis=0), 8, axis=1)
    small = big[::4, ::4]  # 6 x 8, the same picture
    np.testing.assert_allclose(block_means(big, 3, 4), block_means(small, 3, 4))


def test_gap_by_level_reads_a_constant_and_a_level_dependent_gap():
    frame = np.array([0.01, 0.02, 0.1, 0.2, 0.5])
    photo = frame * 4  # two stops brighter everywhere
    gaps = gap_by_level(frame, photo, [0.005, 0.05, 1.0])
    assert [g.blocks for g in gaps] == [2, 3]
    assert [g.stops for g in gaps] == pytest.approx([2.0, 2.0])
    # Dark blocks one stop brighter in the photo, bright blocks the same: the gap shows per level.
    photo = np.where(frame < 0.05, frame * 2, frame)
    assert [g.stops for g in gap_by_level(frame, photo, [0.005, 0.05, 1.0])] == pytest.approx(
        [1.0, 0.0]
    )


def test_gap_by_level_leaves_empty_levels_nan():
    gaps = gap_by_level(np.array([0.5]), np.array([0.5]), [0.0, 0.1, 1.0])
    assert gaps[0].blocks == 0 and np.isnan(gaps[0].stops)
    assert gaps[1].stops == pytest.approx(0.0)


def test_frame_color_space_reads_the_xmp_description_imageio_writes():
    xmp = (
        '<rdf:Description rdf:about=""><dc:description><rdf:Alt>'
        '<rdf:li xml:lang="x-default">colorSpace=kCGColorSpaceDisplayP3</rdf:li>'
        "</rdf:Alt></dc:description></rdf:Description>"
    )
    assert frame_color_space({"XML:com.adobe.xmp": xmp}) == "kCGColorSpaceDisplayP3"
    assert frame_color_space({"Description": "colorSpace=kCGColorSpaceSRGB"}) == "kCGColorSpaceSRGB"
    assert frame_color_space({}) == ""


def test_match_stops_brings_the_photo_to_the_frame():
    rng = np.random.default_rng(5)
    frame = rng.random((96, 128, 3)) * 0.4  # both sizes split evenly into the 48 x 64 grid
    photo = np.repeat(np.repeat(frame, 2, axis=0), 2, axis=1) * 4  # same picture, 2 stops brighter
    assert match_stops(frame, photo, P3_D65) == pytest.approx(-2.0, abs=1e-9)
    assert match_stops(photo, frame, P3_D65) == pytest.approx(2.0, abs=1e-9)


def test_match_stops_ignores_a_small_bright_patch():
    frame = np.full((48, 64, 3), 0.1)
    photo = frame.copy()
    photo[:4, :4] = 50.0  # a light source in the corner
    assert match_stops(frame, photo, P3_D65) == pytest.approx(0.0)


def test_match_stops_is_limited_and_zero_for_black():
    frame = np.full((48, 64, 3), 0.1)
    assert match_stops(frame, frame * 2.0**-9, P3_D65) == pytest.approx(4.0)
    assert match_stops(frame, frame * 2.0**9, P3_D65) == pytest.approx(-4.0)
    assert match_stops(np.zeros_like(frame), frame, P3_D65) == 0.0


def test_match_stops_handles_images_smaller_than_grid():
    frame = np.full((8, 10, 3), 0.1)
    photo = np.full((12, 16, 3), 0.4)
    assert match_stops(frame, photo, P3_D65) == pytest.approx(-2.0, abs=1e-9)


def test_scale_saturation_keeps_luminance_and_greys():
    from filmsim.anchor import luminance

    rng = np.random.default_rng(8)
    rgb = rng.random((50, 3))
    out = scale_saturation(rgb, 0.9, P3_D65)
    np.testing.assert_allclose(luminance(out, P3_D65), luminance(rgb, P3_D65), atol=1e-12)
    grey = np.full((1, 3), 0.3)
    np.testing.assert_allclose(scale_saturation(grey, 0.5, P3_D65), grey, atol=1e-12)
    np.testing.assert_allclose(scale_saturation(rgb, 1.0, P3_D65), rgb, atol=1e-12)
    # Chroma (distance from its grey) scales by k.
    y = luminance(rgb, P3_D65)[:, None]
    np.testing.assert_allclose(out - y, (rgb - y) * 0.9, atol=1e-12)


def test_preview_saturation_matches_swift():
    # Locked to PreviewColorTests.testSaturationIsTheResearchValue.
    assert PREVIEW_SATURATION == 0.9


def test_crop_to_focal_keeps_the_centered_three_by_two():
    sensor = np.zeros((3024, 4032))  # 4:3, wide side along x
    out = crop_to_focal(sensor, 35)
    assert out.shape == (round(4032 * 24 / 35 * 2 / 3), round(4032 * 24 / 35))
    # Upright portrait: the same share of the long side.
    assert crop_to_focal(sensor.T, 35).shape == out.shape[::-1]
    # At 24mm the 3:2 of a 4:3 sensor keeps the whole width.
    assert crop_to_focal(sensor, 24).shape == (2688, 4032)
    # Centered.
    img = np.arange(12 * 18).reshape(12, 18)
    assert crop_to_focal(img, 48)[0, 0] == img[3, 4]


def test_color_gaps_reads_white_balance_and_saturation():
    rng = np.random.default_rng(3)
    frame = rng.uniform(0.05, 0.3, (200, 3))
    photo = frame * np.array([1.0, 1.0, 2.0**0.2])  # bluer by 0.2 stops
    gap = color_gaps(frame, photo, P3_D65, (0.0, 1.0))
    assert gap.red_green == pytest.approx(0.0, abs=1e-12)
    assert gap.blue_green == pytest.approx(0.2, abs=1e-12)
    duller = scale_saturation(frame, 0.8, P3_D65)
    assert color_gaps(frame, duller, P3_D65, (0.0, 1.0)).saturation == pytest.approx(0.8, abs=1e-9)
    assert np.isnan(color_gaps(frame, frame, P3_D65, (5.0, 6.0)).saturation)
