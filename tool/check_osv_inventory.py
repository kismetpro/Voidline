"""Require OSV-Scanner to report packages for every requested lockfile."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any


def missing_inventories(report: dict[str, Any], inputs: list[str]) -> list[str]:
    sources = set()
    for result in report["results"]:
        for entry in result.get("packages", []):
            package = entry.get("package", {})
            if package.get("name") and package.get("version"):
                sources.add(result["source"]["path"])
                break

    missing = []
    for lock in inputs:
        path = Path(lock.removeprefix("requirements.txt:"))
        names = {path.as_posix(), path.resolve().as_posix()}
        if names & sources:
            continue
        # OSV-Scanner appends the first CDX location after the SBOM path.
        if path.name.endswith(".cdx.json") and any(
            source.startswith(name + ":") and len(source) > len(name) + 1
            for name in names
            for source in sources
        ):
            continue
        missing.append(lock)
    return missing


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report", type=Path)
    parser.add_argument("inputs", nargs="+")
    args = parser.parse_args()
    report = json.loads(args.report.read_text(encoding="utf-8"))
    missing = missing_inventories(report, args.inputs)
    for lock in missing:
        print(f"::error::No package inventory for {lock}", file=sys.stderr)
    return int(bool(missing))


if __name__ == "__main__":
    raise SystemExit(main())
