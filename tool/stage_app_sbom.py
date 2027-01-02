"""Stage the lockfiles used by one release artifact in a fresh Syft scan directory."""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path

from export_gradle_runtime_sbom import release_runtime_coordinates
from release_contract import ANDROID_VARIANTS, expected_artifact_names

ROOT = Path(__file__).resolve().parents[1]


def android_runtime_snapshot(lockfile: Path, variant: str) -> str:
    """Select release runtime lines for Syft without changing the Gradle lock."""
    text = lockfile.read_text(encoding="utf-8")
    abis = set(ANDROID_VARIANTS) - {"universal"}
    engines = {abi.replace("-", "_") + "_release" for abi in abis}
    required = engines if variant == "universal" else {variant.replace("-", "_") + "_release"}
    coordinates = release_runtime_coordinates(text)
    found = {item.artifact for item in coordinates if item.group == "io.flutter"}
    if not required <= found:
        raise ValueError(f"Missing Flutter engine for {variant}")
    selected = {
        f"{item.group}:{item.artifact}:{item.version}"
        for item in coordinates
        if item.group != "io.flutter" or item.artifact not in engines - required
    }
    lines = [line for line in text.splitlines() if line.partition("=")[0] in selected]
    return "\n".join(lines) + "\n"


def stage_inputs(tag: str, artifact: Path, directory: Path) -> None:
    artifacts = expected_artifact_names(tag, include_linux=True, include_macos=True)
    platform, variant = artifacts[artifact.name]
    if any(directory.iterdir()):
        raise ValueError("Expected an empty SBOM staging directory")
    gui = ROOT / "apps/voidline_gui"
    lock = gui / "pubspec.lock"
    if platform == "windows":
        lock = gui / "windows/pubspec.lock"
        shutil.copyfile(
            ROOT / "third_party/wintun-0.14.1/wintun/LICENSE.txt", directory / "WINTUN-LICENSE.txt"
        )
    elif platform == "android":
        snapshot = android_runtime_snapshot(gui / "android/app/gradle.lockfile", variant)
        (directory / "gradle.lockfile.runtime").write_text(snapshot, encoding="utf-8")
    for source in (ROOT / "Cargo.lock", ROOT / "LICENSE.md", gui / "pubspec.yaml", lock):
        shutil.copyfile(source, directory / source.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag")
    parser.add_argument("artifact", type=Path)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    stage_inputs(args.tag, args.artifact, args.directory)
