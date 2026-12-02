"""Rewrite the transform fixtures the Swift tests compare against (filmsim/fixtures.py).

Example:
    uv run python scripts/write_fixtures.py
"""

from __future__ import annotations

import json

from filmsim import fixtures


def main() -> None:
    fresh = fixtures.build()
    if fixtures.PATH.exists():
        # Cases that differ only by a ulp keep their committed text (fixtures.keep_unchanged).
        fresh = fixtures.keep_unchanged(fresh, json.loads(fixtures.PATH.read_text()))
    fixtures.PATH.parent.mkdir(parents=True, exist_ok=True)
    fixtures.PATH.write_text(fixtures.dumps(fresh))
    print(f"wrote {fixtures.PATH}")


if __name__ == "__main__":
    main()
