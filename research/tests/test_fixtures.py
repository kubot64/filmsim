import json

import numpy as np

from filmsim import fixtures


def test_committed_fixtures_match_the_code():
    """research/tests/fixtures/transforms.json must be rewritten (`make fixtures`) when a transform changes."""
    committed = json.loads(fixtures.PATH.read_text())
    fresh = fixtures.build()
    assert committed["seed"] == fresh["seed"]
    assert list(committed["transforms"]) == list(fresh["transforms"])
    for name, cases in fresh["transforms"].items():
        old = committed["transforms"][name]
        assert len(old) == len(cases), name
        for key in ("in", "params", "out"):
            if key not in cases[0]:
                continue
            # "in" is a Generator draw or a literal, so it matches exactly across machines.
            atol = 0 if key == "in" else fixtures.ULP_TOLERANCE
            np.testing.assert_allclose(
                [c[key] for c in old],
                [c[key] for c in cases],
                rtol=0,
                atol=atol,
                err_msg=name,
            )


def test_keep_unchanged_keeps_ulp_noise_and_takes_real_changes():
    committed = {
        "seed": 1,
        "transforms": {
            "t": [
                {"in": [0.5], "out": [2.029128871445696]},
                {"in": [0.25], "out": [1.0]},
            ]
        },
    }
    fresh = {
        "seed": 1,
        "transforms": {
            "t": [
                {"in": [0.5], "out": [2.0291288714456965]},  # a ulp away: keep the committed text
                {"in": [0.25], "out": [1.5]},  # the transform changed: take the new value
            ],
            "new": [{"in": [1.0], "params": [0.9], "out": [3.0]}],
        },
    }
    kept = fixtures.keep_unchanged(fresh, committed)
    assert kept["transforms"]["t"][0] == committed["transforms"]["t"][0]
    assert kept["transforms"]["t"][1] == fresh["transforms"]["t"][1]
    assert kept["transforms"]["new"] == fresh["transforms"]["new"]
    # A different seed means different inputs: nothing is kept.
    assert fixtures.keep_unchanged(fresh, {**committed, "seed": 2}) == fresh


def test_rewriting_on_this_machine_changes_nothing():
    committed = json.loads(fixtures.PATH.read_text())
    assert fixtures.keep_unchanged(fixtures.build(), committed) == committed


def test_dumps_reads_back():
    data = fixtures.build()
    assert json.loads(fixtures.dumps(data)) == data
