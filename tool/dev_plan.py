"""Select the Dev jobs without running a compiler or evaluating user commands."""

from __future__ import annotations

import json
import os
import re
from pathlib import Path

WIDGETS = [f"test-{index}" for index in range(4)]
WINDOWS_RECIPE = Path(__file__).with_name("flutter_windows_engine_manifest.json")
TIME_ADAPTER = "crates/humantime-compat/"
COMPAT_PATHS = (TIME_ADAPTER, "crates/paste-compat/")
CARGO_LOCKS = {
    "cargo": "Cargo.lock",
    "quiche": "third_party/quiche-0.30.2/Cargo.lock",
    "smoltcp": "third_party/smoltcp-0.14.0/Cargo.lock",
    "netstack": "third_party/ts_netstack_smoltcp-0.7.1/Cargo.lock",
    "boring-sys": "third_party/boring-sys-4.22.0/Cargo.lock",
}
UPGRADE_LOCKS = {
    **CARGO_LOCKS,
    "flutter": "apps/voidline_gui/pubspec.lock",
    "windows": "apps/voidline_gui/windows/pubspec.lock",
}
WINDOWS_UPGRADE_INPUTS = {
    "tool/prepare_windows_flutter_upgrade.py",
    "tool/fixtures/flutter_windows_engine/timer-unittests.patch",
    UPGRADE_LOCKS["flutter"],
}
WINDOWS_FLUTTER_INPUTS = {
    ".github/actions/setup-flutter/action.yml",
    ".github/workflows/dev.yml",
    "apps/voidline_gui/pubspec.yaml",
    UPGRADE_LOCKS["flutter"],
    "tool/flutter_windows_engine_manifest.json",
    "tool/prepare_windows_plugin_junctions.ps1",
    "tool/flutter_windows_backend.dart",
    "apps/voidline_gui/test/flutter_windows_backend_test.dart",
}
MANUAL_JOBS = (
    "scan_history",
    "update_goldens",
    "format_dart",
    "update_pub_lock",
    "update_android_lock",
    "upgrade_dependencies",
    "prepare_patch_release",
)
ABIS = ("arm64-v8a", "armeabi-v7a", "x86_64")


def full_plan() -> dict:
    return {
        "policy": True,
        "proton": True,
        "rust": ["clippy", "test"],
        "flutter": ["analyze", *WIDGETS, "linux-golden", "preview"],
        "windows": True,
    }


def vendored_manifests(paths: list[str] | None) -> list[str]:
    """Select the committed standalone locks separately from upgrade candidates."""
    roots = {name: Path(lock).parent for name, lock in CARGO_LOCKS.items() if name != "cargo"}
    shared = {
        ".github/actions/setup-rust/action.yml",
        ".github/workflows/dev.yml",
        "rust-toolchain.toml",
        "tool/check_cargo_upgrade.py",
        "tool/dev_plan.py",
        "tool/test_vendored_rust.sh",
    }
    if paths is None or shared.intersection(paths):
        selected = set(roots)
    else:
        selected = {
            name for name, root in roots.items() if any(Path(p).is_relative_to(root) for p in paths)
        }
        # Only the time adapter remains in the standalone netstack graph.
        if "smoltcp" in selected or any(p.startswith(TIME_ADAPTER) for p in paths):
            selected.add("netstack")
    return [(root / "Cargo.toml").as_posix() for name, root in roots.items() if name in selected]


def change_plan(
    paths: list[str] | None, *, pull_request: bool = False, batch: bool = False
) -> dict:
    rust = flutter = android = paths is None
    proton = paths is None or any(
        path.startswith(("tool/proton_poc/", "tool/test_proton_"))
        or path in {".github/workflows/dev.yml", "tool/requirements-ci.txt"}
        for path in paths
    )
    for path in paths or []:
        if path.startswith(("apps/voidline_gui/android/", "tool/build_android_")):
            android = True
        elif path.startswith("crates/voidline-android/"):
            android = rust = True
        elif path.startswith(
            ("apps/voidline_gui/", "third_party/material_", "third_party/lucide_")
        ):
            flutter = True
        elif path.startswith(("crates/", "Cargo.", "rust-toolchain.", "third_party/")):
            rust = True
        elif path.startswith(("docs/", "fastlane/", "tool/")) or path.endswith(".md"):
            continue
        else:
            rust = flutter = android = True
    if pull_request:
        return {**full_plan(), "android": "host" if android else "none"}
    if batch:
        changed = set(paths or [])
        macos_native = paths is None or any(
            path.startswith(
                (
                    "apps/voidline_gui/macos/",
                    "tool/macos-maintenance/",
                    "tool/test_macos_desktop_contracts.",
                    "tool/test_macos_native_contracts.",
                    "tool/test_macos_maintenance.",
                    ".github/actions/test-macos-swift/",
                )
            )
            for path in changed
        )
        windows = paths is None or any(
            path.startswith(
                (
                    "apps/voidline_gui/windows/",
                    "apps/voidline_gui/native/",
                    "third_party/material_",
                    "third_party/lucide_",
                )
            )
            or path in WINDOWS_FLUTTER_INPUTS
            for path in changed
        )
        windows_upgrade = paths is None or any(
            path in WINDOWS_UPGRADE_INPUTS
            or path.startswith("tool/fixtures/flutter_windows_engine/3.50.4/")
            for path in changed
        )
        compat_changed = any(path.startswith(COMPAT_PATHS) for path in changed)
        upgrades = [
            name
            for name, lock in CARGO_LOCKS.items()
            if Path(lock).with_suffix(".toml").as_posix() in changed
            or "tool/check_cargo_upgrade.py" in changed
            or (compat_changed and name == "cargo")
            or (name == "netstack" and any(path.startswith(TIME_ADAPTER) for path in changed))
        ]
        return {
            "policy": True,
            "proton": proton,
            "macos_native": macos_native,
            "upgrades": upgrades,
            "vendored": vendored_manifests(paths),
            "rust": ["clippy", "test", "build"] if rust else [],
            "flutter": ["analyze", *WIDGETS, "linux-golden", "preview"] if flutter else [],
            "windows": windows,
            "windows_upgrade": windows_upgrade,
            "android": "arm64-v8a" if android else "none",
        }
    return {
        "policy": True,
        "proton": proton,
        "rust": ["clippy"] if rust else [],
        "flutter": ["analyze", "preview"] if flutter else [],
        "android": "arm64-v8a" if android else "none",
    }


def manual_plan(inputs: dict) -> dict:
    rust = inputs.get("rust", "none")
    android = inputs.get("android", "none")
    if rust not in ("none", "check", "clippy", "test", "build", "format"):
        raise ValueError("Choose a supported Rust task")
    if android not in ("none", "host", *ABIS):
        raise ValueError("Choose a supported Android task")
    focus = inputs.get("focus", "")
    if focus:
        if rust == "test" and not inputs.get("test_dart"):
            if not re.fullmatch(r"voidline-[a-z0-9-]+", focus):
                raise ValueError("Rust focus must be a workspace package such as voidline-core")
        elif inputs.get("test_dart") and rust != "test":
            if not re.fullmatch(r"test/(?:[\w-]+/)*[\w-]+_test\.dart", focus):
                raise ValueError("Flutter focus must be a path such as test/app_test.dart")
        else:
            raise ValueError("Select exactly one of rust=test and test_dart when using focus")
    rust_tasks = [] if rust == "none" else [rust]
    flutter = []
    if inputs.get("cloud_build"):
        if "build" not in rust_tasks:
            rust_tasks.append("build")
        flutter.append("preview")
    if inputs.get("analyze_dart"):
        flutter.append("analyze")
    if inputs.get("test_dart"):
        flutter.extend(["focused"] if focus else WIDGETS)
    plan = {"rust": rust_tasks, "flutter": flutter, "android": android}
    if inputs.get("tooling"):
        return {**plan, "policy": True}
    selected = any(map(inputs.get, MANUAL_JOBS))
    if not rust_tasks and not flutter and android == "none" and not selected:
        return full_plan()
    return plan


def main() -> None:
    event = os.environ["GITHUB_EVENT_NAME"]
    batch = event == "push" and os.environ.get("GITHUB_REF", "").startswith("refs/heads/batch/")
    inputs = json.loads(os.environ.get("DEV_INPUTS") or "{}") or {}
    if event == "workflow_dispatch":
        plan = manual_plan(inputs)
        android_maintenance = ["current"] if inputs.get("update_android_lock") else []
        if inputs.get("upgrade_dependencies"):
            plan["upgrades"] = list(UPGRADE_LOCKS)
            plan["windows_upgrade"] = True
            android_maintenance.extend(["gradle", "gradle-agp"])
        if android_maintenance:
            plan["android_maintenance"] = android_maintenance
    else:
        changes = Path(os.environ["RUNNER_TEMP"]) / "changed-paths"
        paths = (
            changes.read_bytes().decode(errors="replace").split("\0")[:-1]
            if changes.exists()
            else None
        )
        plan = change_plan(paths, pull_request=event == "pull_request", batch=batch)
    plan.update({key: True for key in MANUAL_JOBS if inputs.get(key)})
    if plan.get("windows_upgrade"):
        current = json.loads(WINDOWS_RECIPE.read_text(encoding="utf-8"))
        plan["windows_upgrade"] = current["flutter_version"] == "3.44.7"
    android = plan.get("android", "none")
    tasks = [] if android == "none" else [android]
    if batch and tasks:
        tasks.append("host")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as output:
        print(f"android_tasks={json.dumps(tasks)}", file=output)
        if targets := plan.get("upgrades"):
            matrix = [{"target": key, "lockfile": UPGRADE_LOCKS[key]} for key in targets]
            print(f"dependency_matrix={json.dumps(matrix)}", file=output)
        for name, value in plan.items():
            print(f"{name}={value if isinstance(value, str) else json.dumps(value)}", file=output)
    with Path(os.environ["GITHUB_STEP_SUMMARY"]).open("a") as summary:
        print("### Dev tasks", file=summary)
        for name, value in plan.items():
            if value and value != "none":
                label = ", ".join(value) if isinstance(value, list) else value
                if name == "android":
                    label = ", ".join(tasks)
                print(f"- {name}: {label}", file=summary)


if __name__ == "__main__":
    main()
