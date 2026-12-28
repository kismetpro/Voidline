"""Check committed sources using the same NUL-delimited Git diff as Dev planning."""

from __future__ import annotations

import json
import sys
from pathlib import Path


def check_sources(root: Path, changes: bytes) -> list[str]:
    errors = []
    for name in changes.decode(errors="surrogateescape").split("\0"):
        path = root / name
        if path.suffix.lower() not in {".py", ".json", ".yaml", ".yml"}:
            continue
        if path.is_symlink() or not path.is_file():
            continue  # Removed files, symlinks and the old side of a rename.
        try:
            source = path.read_text(encoding="utf-8")
            if path.suffix.lower() == ".py":
                compile(source, name, "exec")
            elif path.suffix.lower() == ".json":
                json.loads(source)
            else:
                import yaml

                list(yaml.safe_load_all(source))
        except Exception as error:  # Report all invalid files in a single run.
            errors.append(f"{name!r}: {type(error).__name__}: {error}")
    return errors


if __name__ == "__main__":
    changes = Path(sys.argv[1])
    if not changes.exists():
        print("::warning::No diff available. Changed-file syntax checks did not run.")
    else:
        failures = check_sources(Path.cwd(), changes.read_bytes())
        for failure in failures:
            print(failure, file=sys.stderr)
        sys.exit(int(bool(failures)))
