"""Prepare a review diff against two disposable, revision-checked Flutter checkouts."""

import difflib
import json
import os
import re
import shutil
import tempfile
from pathlib import Path

import flutter_windows_engine as engine
import flutter_windows_timer as timer

VERSION = "3.50.4"
FRAMEWORK = "fd84ba6db81a704a5cc59ea539c3ecc244c930b3"
ENGINE = "9cd60c2018612c4602571f959abc20236181c996"
PATCHES = f"tool/fixtures/flutter_windows_engine/{VERSION}"
DIA = "engine/src/flutter/tools/dia_dll.py"
WORKFLOWS = ("build.yml", "release.yml", "voidline-release.yml")


def check_timer(source: Path) -> None:
    directory = source / timer.SOURCE_PREFIX
    files = [(directory / name).read_text(encoding="utf-8") for name in timer.SOURCE_FILES]
    actual = timer.timer_header(*files, "candidate")
    parent = timer.ROOT / "target/flutter-windows-timer"
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=parent) as staging:
        fixture = Path(staging) / "run"
        timer.prepare(fixture)
        expected = (fixture / "candidate_timer.h").read_text(encoding="utf-8")
    if actual != expected:
        raise ValueError("The rebased timer differs from the reviewed regression fixture")


def prepare_recipe(sdk: Path, source: Path, output: Path) -> None:
    recipe, _ = engine.load_recipe()
    if recipe["flutter_version"] != "3.44.7":
        raise ValueError("This upgrade requires the Flutter 3.44.7 recipe")
    recipe.update(flutter_version=VERSION, framework_commit=FRAMEWORK, engine_commit=ENGINE)
    engine.verify_framework(sdk, recipe)
    if engine.git_output(source, "rev-parse", "HEAD") != ENGINE:
        raise ValueError("Unexpected Windows engine revision")
    if engine.git_output(source, "status", "--porcelain"):
        raise ValueError("Expected a clean engine checkout")
    if "'2026': 'msdia140.dll'" not in (source / DIA).read_text(encoding="utf-8"):
        raise ValueError("The upstream VS 2026 DIA mapping is missing")

    git = shutil.which("git")
    if git is None:
        raise ValueError("Git is required to rebase the Windows engine patches")
    paths = {
        "timer": f"{PATCHES}/timer.patch",
        "build_tools": f"{PATCHES}/windows-build-tools.patch",
    }
    for entry in recipe["patches"]:
        kind = entry["kind"]
        entry["path"] = paths.get(kind, entry["path"])
        patch = engine.relative_file(engine.ROOT, entry["path"])
        entry["sha256"] = engine.digest(patch.read_bytes())
        timer.run_git(git, source, "apply", "--check", str(patch))
        timer.run_git(git, source, "apply", str(patch))
        if kind == "timer":
            # Compare before the test patch adds its friend declaration.
            check_timer(source)

    # The DIA change is already upstream. Require exactly the other six files.
    sources = recipe["patched_source_lf_sha256"]
    sources.pop(DIA)
    for name in sources:
        data = engine.relative_file(source, name).read_bytes()
        sources[name] = engine.digest(data.replace(b"\r\n", b"\n"))
    output.write_text(json.dumps(recipe, indent=2) + "\n", encoding="utf-8", newline="\n")
    checked, _ = engine.load_recipe(output)
    engine.verify_source(source, checked)


def workflow_update(text: str, current: dict) -> str:
    old = (
        f"      FLUTTER_COMMIT: {current['framework_commit']}\n"
        f"      FLUTTER_VERSION: {current['flutter_version']}\n"
    )
    new = f"      FLUTTER_COMMIT: {FRAMEWORK}\n      FLUTTER_VERSION: {VERSION}\n"
    header = "\n  windows:\n"
    job = text.partition(header)[2]
    # Keep the final newline when the SDK pin ends the job.
    job = re.split(r"^  [\w-]+:\n", job, maxsplit=1, flags=re.MULTILINE)[0]
    pins = re.findall(r"^      FLUTTER_(?:COMMIT|VERSION):.*$", job, re.MULTILINE)
    unique = text.count(header) == 1 and text.count(old) == 1
    if not unique or pins != old.splitlines() or old not in job:
        raise ValueError("Expected exactly one Windows SDK pin matching the active recipe")
    return text.replace(old, new)


def review_diff(candidate: Path) -> str:
    current, _ = engine.load_recipe()
    gui = engine.ROOT / "apps/voidline_gui"
    changes = {
        # A missing newline would join the next file header to the JSON diff.
        engine.RECIPE: candidate.read_text(encoding="utf-8").removesuffix("\n") + "\n",
        gui / "windows/pubspec.lock": (gui / "pubspec.lock").read_text(encoding="utf-8"),
    }
    for name in WORKFLOWS:
        path = engine.ROOT / ".github/workflows" / name
        changes[path] = workflow_update(path.read_text(encoding="utf-8"), current)
    diff = []
    for path, updated in changes.items():
        name = path.relative_to(engine.ROOT).as_posix()
        diff.extend(
            difflib.unified_diff(
                path.read_text(encoding="utf-8").splitlines(keepends=True),
                updated.splitlines(keepends=True),
                fromfile=f"a/{name}",
                tofile=f"b/{name}",
            )
        )
    return "".join(diff)


if __name__ == "__main__":
    temp = Path(os.environ["RUNNER_TEMP"])
    candidate = temp / "engine-candidate.json"
    prepare_recipe(temp / "flutter", temp / "engine-source", candidate)
    diff = review_diff(candidate)
    (temp / "windows-flutter.patch").write_text(diff, encoding="utf-8", newline="\n")
