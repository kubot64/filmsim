import numpy as np
import pytest

from filmsim.cube import CubeLUT


def test_identity_lut_is_identity():
    lut = CubeLUT.identity(17)
    rng = np.random.default_rng(0)
    img = rng.random((8, 8, 3))
    np.testing.assert_allclose(lut.apply(img), img, atol=1e-12)


def test_parse_cube_text(tmp_path):
    # 2x2x2 LUT that swaps R and B; red varies fastest in .cube order
    lines = ['TITLE "swap"', "LUT_3D_SIZE 2"]
    for b in (0, 1):
        for g in (0, 1):
            for r in (0, 1):
                lines.append(f"{b} {g} {r}")
    p = tmp_path / "swap.cube"
    p.write_text("\n".join(lines) + "\n")
    lut = CubeLUT.load(p)
    assert lut.title == "swap"
    np.testing.assert_allclose(lut.apply(np.array([1.0, 0.0, 0.0])), [0.0, 0.0, 1.0])
    np.testing.assert_allclose(lut.apply(np.array([0.25, 0.5, 0.75])), [0.75, 0.5, 0.25])


def test_load_handles_bom_input_range_and_unknown_headers(tmp_path):
    p = tmp_path / "bom.cube"
    body = "\n".join(
        [
            'TITLE "bom"',
            "LUT_3D_INPUT_RANGE 0.0 2.0",
            "CUSTOM_TAG value",
            "LUT_3D_SIZE 2",
        ]
        + ["0.5 0.5 0.5"] * 8
    )
    p.write_bytes(b"\xef\xbb\xbf" + body.encode("utf-8"))
    lut = CubeLUT.load(p)
    assert lut.title == "bom"
    np.testing.assert_allclose(lut.domain_min, [0.0, 0.0, 0.0])
    np.testing.assert_allclose(lut.domain_max, [2.0, 2.0, 2.0])


def test_load_rejects_small_size_and_degenerate_domain(tmp_path):
    small = tmp_path / "small.cube"
    small.write_text("LUT_3D_SIZE 1\n0 0 0\n")
    with pytest.raises(ValueError):
        CubeLUT.load(small)

    bad_domain = tmp_path / "bad_domain.cube"
    bad_domain.write_text("DOMAIN_MIN 1 1 1\nDOMAIN_MAX 1 1 1\nLUT_3D_SIZE 2\n" + "0 0 0\n" * 8)
    with pytest.raises(ValueError):
        CubeLUT.load(bad_domain)
