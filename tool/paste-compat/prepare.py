"""Prepare a review patch on an Actions runner. Only Cargo writes the lockfiles."""

import argparse
import json
import os
from pathlib import Path

import tomllib

BRIDGE = Path(__file__).resolve().parent
PASTEY_SHA256 = "7a28d003a040eac4d70a6c40185593e79451f27a6e870dcdfb90b53fa7b2083b"


def prepare(root: Path) -> None:
    manifest = root / "Cargo.toml"
    source = manifest.read_text(encoding="utf-8")
    patches = tomllib.loads(source)["patch"]["crates-io"]
    header = "[patch.crates-io]\n"
    if "paste" in patches or source.count(header) != 1:
        raise ValueError("Expected a single patch table without a paste override")
    relative = Path(os.path.relpath(BRIDGE, root)).as_posix()
    line = f'paste = {{ path = "{relative}" }}\n'
    manifest.write_text(source.replace(header, header + line), encoding="utf-8")


def verify(root: Path, metadata: Path) -> None:
    packages = json.loads(metadata.read_text(encoding="utf-8"))["packages"]
    bridges = [Path(p["manifest_path"]).resolve() for p in packages if p["name"] == "paste"]
    if bridges != [BRIDGE / "Cargo.toml"]:
        raise ValueError("Cargo did not replace every registry copy of paste")
    lock = tomllib.loads((root / "Cargo.lock").read_text(encoding="utf-8"))
    if any(p["name"] == "paste" and "source" in p for p in lock["package"]):
        raise ValueError("The registry paste crate is still locked")
    digests = [p.get("checksum") for p in lock["package"] if p["name"] == "pastey"]
    if digests != [PASTEY_SHA256]:
        raise ValueError("Expected the reviewed pastey 0.2.4 release")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--verify", type=Path)
    args = parser.parse_args()
    if args.verify:
        verify(args.root, args.verify)
    else:
        prepare(args.root)
