"""Linearise a RAW file with Apple's CIRAWFilter, the engine the iOS app uses.

The work happens in scripts/ci_linear.swift (same filter settings as
RawDeveloper.developLinear, orientation kept, no 35mm crop), compiled into
out/bin on first use. Ordinary images (the iPhone's own HEIC, #71) go through
scripts/ci_image.swift the same way. macOS only.
"""

from __future__ import annotations

import json
import subprocess
import tempfile
from pathlib import Path

import numpy as np

RESEARCH = Path(__file__).resolve().parent.parent
BIN = RESEARCH / "out" / "bin"


def _helper(name: str) -> Path:
    """scripts/<name>.swift compiled into out/bin, rebuilt when the source is newer."""
    src, binary = RESEARCH / "scripts" / f"{name}.swift", BIN / name
    if not binary.exists() or binary.stat().st_mtime < src.stat().st_mtime:
        BIN.mkdir(parents=True, exist_ok=True)
        subprocess.run(["swiftc", "-O", "-o", str(binary), str(src)], check=True)
    return binary


def _run(args: list[str]) -> tuple[np.ndarray, dict]:
    """Runs a helper that writes H*W*3 float32 to its second argument and prints JSON."""
    with tempfile.NamedTemporaryFile(suffix=".f32") as tmp:
        args = [*args[:2], tmp.name, *args[2:]]
        out = subprocess.run(args, check=True, capture_output=True, text=True)
        info = json.loads(out.stdout)
        img = np.fromfile(tmp.name, dtype=np.float32).reshape(info["height"], info["width"], 3)
    return img, info


def load_raw_linear_ciraw(path: str | Path) -> tuple[np.ndarray, dict]:
    """Upright scene-linear Display P3 float32 image from CIRAWFilter, plus size and EXIF.

    Unlike LibRaw, CIRAWFilter applies the lens-shading gain maps and the file's
    baseline exposure, and keeps values above 1.0.
    """
    return _run([str(_helper("ci_linear")), str(path)])


def load_image_linear_ci(path: str | Path, max_long_side: int = 4032) -> np.ndarray:
    """Upright linear Display P3 float32 image of an ordinary image file, as Core Image decodes it.

    The long side is scaled down to `max_long_side` at most.
    """
    img, _ = _run([str(_helper("ci_image")), str(path), str(max_long_side)])
    return img
