#!/usr/bin/env python3
"""Run fast Voidline checks locally without compiling Rust or Flutter.

Rust and Flutter builds and tests run on GitHub Actions. Keep this helper
limited to cheap repository, syntax, and whitespace checks.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TEXT_SUFFIXES = {".md", ".py", ".rs", ".dart", ".yml", ".yaml", ".json", ".toml"}
MAX_UNTRACKED_TEXT_BYTES = 2 * 1024 * 1024


def git_executable() -> str:
    executable = shutil.which("git")
    if executable is None:
        raise SystemExit("git is required.")
    return executable


def git(*args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(  # noqa: S603
        [git_executable(), *args],
        cwd=ROOT,
        check=check,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )


def run(args: list[str]) -> None:
    print(f"$ {' '.join(args)}", flush=True)
    subprocess.run(args, cwd=ROOT, check=True)  # noqa: S603


def split_z(output: str) -> set[str]:
    return {item for item in output.split("\0") if item}


def resolve_base(requested: str | None) -> str | None:
    candidates = [requested] if requested else ["origin/main", "main"]
    for candidate in candidates:
        if candidate is None:
            continue
        result = git("rev-parse", "--verify", "--quiet", f"{candidate}^{{commit}}", check=False)
        if result.returncode == 0:
            return candidate
    if requested:
        raise SystemExit(f"Unknown Git base: {requested}")
    return None


def changed_files(base: str | None) -> set[str]:
    names = split_z(git("ls-files", "-m", "-o", "--exclude-standard", "-z").stdout)
    names |= split_z(git("diff", "--name-only", "-z").stdout)
    names |= split_z(git("diff", "--cached", "--name-only", "-z").stdout)
    if base:
        names |= split_z(git("diff", "--name-only", "-z", f"{base}...HEAD").stdout)
    return {name for name in names if (ROOT / name).is_file()}


def syntax_error(path: Path) -> str | None:
    relative = path.relative_to(ROOT)
    suffix = path.suffix.lower()
    try:
        text = path.read_text(encoding="utf-8")
    except UnicodeDecodeError as error:
        return f"{relative}: not UTF-8: {error}"
    try:
        if suffix == ".py":
            compile(text, str(relative), "exec")
        elif suffix == ".json":
            json.loads(text)
        elif suffix in {".yml", ".yaml"}:
            try:
                import yaml  # type: ignore[import-not-found]
            except ImportError:
                return None
            yaml.safe_load(text)
    except Exception as error:  # noqa: BLE001 - report the parser failure
        return f"{relative}: {type(error).__name__}: {error}"
    return None


def trailing_whitespace(path: Path) -> list[str]:
    if path.stat().st_size > MAX_UNTRACKED_TEXT_BYTES:
        return []
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except (UnicodeDecodeError, OSError):
        return []
    return [
        f"{path.relative_to(ROOT)}:{number}"
        for number, line in enumerate(lines, 1)
        if line.endswith((" ", "\t"))
    ]


def untracked_files() -> set[str]:
    return split_z(git("ls-files", "--others", "--exclude-standard", "-z").stdout)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", help="Git base to inspect; default origin/main or main")
    args = parser.parse_args()

    base = resolve_base(args.base)
    files = changed_files(base)
    print(f"Changed files: {len(files)} (base: {base or 'working tree'})")

    run([sys.executable, "tool/check_repository_policy.py"])
    run([sys.executable, "tool/check_openvpn_sources.py"])

    failures: list[str] = []
    for name in sorted(files):
        path = ROOT / name
        if path.suffix.lower() in {".py", ".json", ".yml", ".yaml"}:
            error = syntax_error(path)
            if error:
                failures.append(error)

    for name in sorted(untracked_files()):
        path = ROOT / name
        if path.suffix.lower() in TEXT_SUFFIXES:
            failures.extend(trailing_whitespace(path))

    for diff_args in (("diff", "--check"), ("diff", "--cached", "--check")):
        result = git(*diff_args, check=False)
        if result.returncode != 0:
            failures.append(result.stdout.strip())
    if base:
        result = git("diff", "--check", f"{base}...HEAD", check=False)
        if result.returncode != 0:
            failures.append(result.stdout.strip())

    if failures:
        print("\n".join(part for part in failures if part), file=sys.stderr)
        return 1

    print("Local checks passed.")
    print("Rust/Flutter build and debug run on GitHub Actions: open a PR or dispatch Dev.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
