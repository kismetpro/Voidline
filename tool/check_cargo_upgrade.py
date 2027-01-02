"""Check a Cargo-generated update against the manifest used for resolution."""

import argparse
import json
import re
import tomllib
from pathlib import Path

TRACKED = {"rsa", "boring-sys", "derive-deftly", "generic-array", "paste", "humantime"}
PASTEY_SHA256 = "7a28d003a040eac4d70a6c40185593e79451f27a6e870dcdfb90b53fa7b2083b"

# RUSTSEC-2023-0071 remains open. Prevent the existing Arti constraint from
# spreading to other consumers, even when Cargo resolves a patched copy too.
LEGACY_RSA_CONSUMERS = {
    ("tor-llcrypto", "0.49.0"),
    ("tor-key-forge", "0.49.0"),
    ("ssh-key-fork-arti", "0.6.7"),
}


def check_upgrade(manifest: Path, packages: list[dict]) -> None:
    root = manifest.parent
    config = tomllib.loads(manifest.read_text(encoding="utf-8"))
    lock = tomllib.loads((root / "Cargo.lock").read_text(encoding="utf-8"))
    for name, patch in config.get("patch", {}).get("crates-io", {}).items():
        if "path" not in patch:
            continue
        expected = (root / patch["path"] / "Cargo.toml").resolve()
        package_name = patch.get("package", name)
        candidates = [p for p in packages if p["name"] == package_name]
        local = [
            p
            for p in candidates
            if p["source"] is None and Path(p["manifest_path"]).resolve() == expected
        ]
        if len(local) != 1:
            raise ValueError(f"Expected one local patch for {package_name} at {expected}")

        # Other releases can legitimately coexist with the patched version.
        # Check the lock too, since metadata may omit optional dependencies.
        version = local[0]["version"]
        resolved = [p for p in candidates if p["version"] == version]
        locked = [
            p for p in lock["package"] if p["name"] == package_name and p["version"] == version
        ]
        if len(resolved) != 1 or len(locked) != 1 or "source" in locked[0]:
            raise ValueError(f"Expected only the local patch for {package_name} {version}")

    check_locked_versions(lock["package"])
    if "paste" in config.get("patch", {}).get("crates-io", {}):
        check_paste_replacement(lock["package"])


def check_paste_replacement(locked: list[dict]) -> None:
    """Reject any registry copy of paste, even at a different version."""
    bridges = [p for p in locked if p["name"] == "paste"]
    if len(bridges) != 1 or "source" in bridges[0] or bridges[0].get("dependencies") != ["pastey"]:
        raise ValueError("Expected only the local paste compatibility exports")
    implementations = [p for p in locked if p["name"] == "pastey"]
    if len(implementations) != 1 or implementations[0].get("checksum") != PASTEY_SHA256:
        raise ValueError("Expected the reviewed pastey 0.2.4 release")


def check_rsa_consumers(locked: list[dict]) -> None:
    for package in locked:
        if package["name"] != "rsa":
            continue
        version = package["version"]
        match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", version)
        if match and tuple(map(int, match.groups())) >= (0, 10, 0):
            continue
        if version != "0.9.10":
            raise ValueError(f"Expected rsa 0.10.0 or newer, found {version}")
        consumers = set()
        for parent in locked:
            for dependency in parent.get("dependencies", []):
                # Cargo qualifies duplicate names by version and sometimes source.
                fields = dependency.split()
                if fields[0] == "rsa" and (len(fields) == 1 or fields[1] == version):
                    consumers.add((parent["name"], parent["version"]))
        unexpected = consumers - LEGACY_RSA_CONSUMERS
        if unexpected or not consumers:
            raise ValueError(f"Unexpected rsa {version} consumers: {sorted(unexpected)}")
        print(f"RUSTSEC-2023-0071 remains unresolved for rsa {version}: {sorted(consumers)}")


def check_locked_versions(locked: list[dict]) -> None:
    """Cover optional and dev dependencies even when absent from metadata."""
    check_rsa_consumers(locked)
    for package in locked:
        name = package["name"]
        if name in {"humantime", "paste"} and "source" in package:
            raise ValueError(f"Unexpected external {name} dependency")
        if name not in {"serde_json", "rustix", "idna", "url"}:
            continue
        version = package["version"]
        match = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", version)
        if not match:
            raise ValueError(f"Expected a stable {name} version, found {version}")
        release = tuple(map(int, match.groups()))
        # Recommended direct and transitive minimums from RUSTSEC-2024-0421.
        if name == "idna" and release < (1, 0, 3):
            raise ValueError(f"Expected idna 1.0.3 or newer, found {version}")
        if name == "url" and release < (2, 5, 4):
            raise ValueError(f"Expected url 2.5.4 or newer, found {version}")
        if name == "serde_json" and release < (1, 0, 158):
            raise ValueError(f"Expected serde_json 1.0.158 or newer, found {version}")
        # RUSTSEC-2026-0486 concerns the Buffer API introduced in rustix 1.0.
        if name == "rustix" and (1, 0, 0) <= release < (1, 1, 6):
            raise ValueError(f"Expected the rustix xattr fix, found {version}")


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
                print(f"{package['name']} {package['version']} requires {dep['name']} {dep['req']}")


if __name__ == "__main__":
    main()
