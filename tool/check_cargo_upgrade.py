"""Check a Cargo-generated update against the manifest used for resolution."""

import argparse
import json
import re
import tomllib
from pathlib import Path

TRACKED = {"rsa", "boring-sys", "derive-deftly", "generic-array", "paste", "humantime"}


def check_upgrade(manifest: Path, packages: list[dict]) -> None:
    root = manifest.parent
    config = tomllib.loads(manifest.read_text(encoding="utf-8"))
    for name, patch in config.get("patch", {}).get("crates-io", {}).items():
        if "path" not in patch:
            continue
        expected = (root / patch["path"] / "Cargo.toml").resolve()
        actual = {
            Path(p["manifest_path"]).resolve()
            for p in packages
            if p["name"] == patch.get("package", name)
        }
        if actual != {expected}:
            raise ValueError(f"Expected only the local patch for {name} at {expected}")

    # Check the lock as well as the active graph. The qlog feature is optional.
    lock = tomllib.loads((root / "Cargo.lock").read_text(encoding="utf-8"))
    for package in lock["package"]:
        if package["name"] == "serde_json":
            version = package["version"]
            match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", version)
            if not match or tuple(map(int, match.groups())) < (1, 0, 158):
                raise ValueError(f"Expected serde_json 1.0.158 or newer, found {version}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("metadata", type=Path)
    args = parser.parse_args()
    packages = json.loads(args.metadata.read_text(encoding="utf-8"))["packages"]
    check_upgrade(args.manifest, packages)
    for package in packages:
        for dep in package["dependencies"]:
            if dep["name"] in TRACKED and dep["kind"] != "dev":
                print(f'{package["name"]} {package["version"]} requires {dep["name"]} {dep["req"]}')


if __name__ == "__main__":
    main()
