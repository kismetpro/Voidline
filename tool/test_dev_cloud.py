from __future__ import annotations

import json
import os
import tempfile
import tomllib
import unittest
from pathlib import Path
from unittest.mock import patch

import dev_plan
import prepare_windows_flutter_upgrade as windows_upgrade
from check_cargo_upgrade import check_locked_versions, check_paste_replacement, check_upgrade

ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = ROOT / ".github/workflows"


class CloudTaskTests(unittest.TestCase):
    def test_committed_standalone_tests_follow_sources_locks_and_shared_patches(self):
        def manifest(name):
            return Path(dev_plan.CARGO_LOCKS[name]).with_suffix(".toml").as_posix()

        quiche, smoltcp, netstack = map(manifest, ("quiche", "smoltcp", "netstack"))
        native = manifest("boring-sys")
        cases = (
            ([dev_plan.CARGO_LOCKS["quiche"]], [quiche]),
            ([dev_plan.CARGO_LOCKS["boring-sys"]], [native]),
            (["third_party/boring-sys-4.22.0/build/staging.rs"], [native]),
            ([smoltcp], [smoltcp, netstack]),
            (["third_party/smoltcp-0.14.0/src/socket/tcp.rs", netstack], [smoltcp, netstack]),
            (["crates/paste-compat/src/lib.rs"], []),
            (["crates/humantime-compat/src/lib.rs"], [netstack]),
            (["tool/test_vendored_rust.sh"], [quiche, smoltcp, netstack, native]),
            (None, [quiche, smoltcp, netstack, native]),
            (["Cargo.lock", "docs/guide.md"], []),
        )
        for paths, expected in cases:
            with self.subTest(paths=paths):
                self.assertEqual(dev_plan.change_plan(paths, batch=True)["vendored"], expected)
                self.assertNotIn("vendored", dev_plan.change_plan(paths, pull_request=True))
        self.assertEqual(
            dev_plan.change_plan([dev_plan.CARGO_LOCKS["quiche"]], batch=True)["upgrades"], []
        )

    def test_each_cargo_manifest_selects_only_its_own_upgrade_on_batch_push(self):
        ci = (WORKFLOWS / "ci.yml").read_text()
        for target, lock in dev_plan.CARGO_LOCKS.items():
            manifest = Path(lock).with_suffix(".toml").as_posix()
            self.assertTrue((ROOT / lock).is_file())
            self.assertTrue((ROOT / manifest).is_file())
            self.assertEqual(dev_plan.change_plan([manifest], batch=True)["upgrades"], [target])
            self.assertNotIn("upgrades", dev_plan.change_plan([manifest], pull_request=True))
            self.assertNotIn("upgrades", dev_plan.change_plan([manifest]))
            if target != "cargo":
                self.assertIn(f"bash tool/test_vendored_rust.sh {manifest}", ci)
        self.assertEqual(dev_plan.change_plan(["Cargo.lock"], batch=True)["upgrades"], [])
        plan = dev_plan.change_plan(["tool/check_cargo_upgrade.py"], batch=True)
        self.assertCountEqual(plan["upgrades"], dev_plan.CARGO_LOCKS)

    def test_manual_refresh_includes_independent_rust_and_flutter_graphs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            output = root / "output"
            env = {
                "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_OUTPUT": str(output),
                "GITHUB_STEP_SUMMARY": str(root / "summary"),
                "DEV_INPUTS": '{"upgrade_dependencies":true}',
            }
            with patch.dict(os.environ, env):
                dev_plan.main()
            values = dict(line.split("=", 1) for line in output.read_text().splitlines())
            matrix = json.loads(values["dependency_matrix"])
            self.assertEqual(len(matrix), 7)
            locks = {row["target"]: row["lockfile"] for row in matrix}
            self.assertEqual(locks, dev_plan.UPGRADE_LOCKS)
            self.assertEqual(json.loads(values["android_maintenance"]), ["gradle", "gradle-agp"])

    def test_android_lock_refresh_preserves_current_toolchain_and_requires_dispatch(self):
        cases = (
            ("workflow_dispatch", False, ["current"]),
            ("workflow_dispatch", True, ["current", "gradle", "gradle-agp"]),
            ("push", True, []),
            ("pull_request", True, []),
        )
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for event, upgrade, expected in cases:
                output = root / f"{event}-{upgrade}"
                env = {
                    "GITHUB_EVENT_NAME": event,
                    "GITHUB_REF": "refs/heads/batch/android",
                    "GITHUB_OUTPUT": str(output),
                    "GITHUB_STEP_SUMMARY": str(root / "summary"),
                    "RUNNER_TEMP": directory,
                    "DEV_INPUTS": json.dumps(
                        {"update_android_lock": True, "upgrade_dependencies": upgrade}
                    ),
                }
                with patch.dict(os.environ, env):
                    dev_plan.main()
                values = dict(line.split("=", 1) for line in output.read_text().splitlines())
                self.assertEqual(json.loads(values.get("android_maintenance", "[]")), expected)

    def test_compat_changes_exercise_each_consumer(self):
        for name in ("paste", "humantime"):
            for path in ("Cargo.toml", "src/lib.rs"):
                plan = dev_plan.change_plan([f"crates/{name}-compat/{path}"], batch=True)
                self.assertIn("test", plan["rust"])
                if name == "paste":
                    self.assertEqual(plan["upgrades"], ["cargo"])
                    self.assertEqual(plan["vendored"], [])
                    continue
                self.assertEqual(plan["upgrades"], ["cargo", "netstack"])
                self.assertEqual(len(plan["vendored"]), 1)
                self.assertIn("ts_netstack", plan["vendored"][0])

    def test_windows_checks_follow_both_locks_and_shared_dependencies(self):
        for path in (
            dev_plan.UPGRADE_LOCKS["flutter"],
            dev_plan.UPGRADE_LOCKS["windows"],
            "apps/voidline_gui/pubspec.yaml",
            "apps/voidline_gui/native/desktop_plugins.cmake",
            "third_party/material_expressive-0.10.1/pubspec.yaml",
            "tool/flutter_windows_engine_manifest.json",
            ".github/actions/setup-flutter/action.yml",
        ):
            with self.subTest(path=path):
                self.assertTrue((ROOT / path).is_file())
                self.assertTrue(dev_plan.change_plan([path], batch=True)["windows"])
        self.assertTrue(dev_plan.change_plan(None, batch=True)["windows"])

    def test_windows_engine_upgrade_tracks_candidate_inputs_only_on_batch_push(self):
        for path in (
            "tool/prepare_windows_flutter_upgrade.py",
            "tool/fixtures/flutter_windows_engine/timer-unittests.patch",
            f"{windows_upgrade.PATCHES}/timer.patch",
            f"{windows_upgrade.PATCHES}/windows-build-tools.patch",
            "apps/voidline_gui/pubspec.lock",
        ):
            self.assertTrue((ROOT / path).is_file())
            self.assertTrue(dev_plan.change_plan([path], batch=True)["windows_upgrade"])
            self.assertNotIn("windows_upgrade", dev_plan.change_plan([path], pull_request=True))
            self.assertNotIn("windows_upgrade", dev_plan.change_plan([path]))
        self.assertFalse(dev_plan.change_plan(["docs/guide.md"], batch=True)["windows_upgrade"])

    def test_windows_candidate_stops_after_the_recipe_changes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            recipe = root / "recipe.json"
            (root / "changed-paths").write_bytes(b"tool/prepare_windows_flutter_upgrade.py\0")
            for version, enabled in (("3.44.7", True), (windows_upgrade.VERSION, False)):
                recipe.write_text(json.dumps({"flutter_version": version}))
                for event in ("push", "workflow_dispatch"):
                    output = root / f"{version}-{event}"
                    env = {
                        "GITHUB_REF": "refs/heads/batch/windows",
                        "GITHUB_EVENT_NAME": event,
                        "GITHUB_OUTPUT": str(output),
                        "GITHUB_STEP_SUMMARY": str(root / "summary"),
                        "RUNNER_TEMP": directory,
                        "DEV_INPUTS": json.dumps({"upgrade_dependencies": event != "push"}),
                    }
                    with (
                        patch.dict(os.environ, env),
                        patch.object(dev_plan, "WINDOWS_RECIPE", recipe),
                    ):
                        dev_plan.main()
                    values = dict(line.split("=", 1) for line in output.read_text().splitlines())
                    self.assertIs(json.loads(values["windows_upgrade"]), enabled)

    def test_native_macos_inputs_select_both_hosts_on_batch_push(self):
        action = ".github/actions/test-macos-swift/action.yml"
        swift = (ROOT / action).read_text()
        for script in ("desktop_contracts", "native_contracts", "maintenance"):
            path = f"tool/test_macos_{script}.sh"
            self.assertIn(f"bash {path}", swift)
            self.assertTrue(dev_plan.change_plan([path], batch=True)["macos_native"])
        for path in (
            action,
            "apps/voidline_gui/macos/Runner/DesktopContracts.swift",
            "apps/voidline_gui/macos/NetworkExtensions/Shared/Protocol.swift",
            "tool/macos-maintenance/Tests.swift",
        ):
            self.assertTrue((ROOT / path).is_file())
            self.assertTrue(dev_plan.change_plan([path], batch=True)["macos_native"])
            self.assertNotIn("macos_native", dev_plan.change_plan([path], pull_request=True))
        self.assertFalse(dev_plan.change_plan(["README.md"], batch=True)["macos_native"])
        self.assertTrue(dev_plan.change_plan(None, batch=True)["macos_native"])
        for name in ("ci.yml", "dev.yml"):
            workflow = (WORKFLOWS / name).read_text()
            self.assertIn("uses: ./.github/actions/test-macos-swift", workflow)
            self.assertIn("macos-26", workflow)
            self.assertIn("runner: macos-26-intel", workflow)

    def test_proton_wheels_and_offline_checks_follow_transport_changes(self):
        for path in (
            "tool/proton_poc/requirements.lock",
            "tool/proton_poc/socks_transport.py",
            "tool/test_proton_transport_security.py",
            ".github/workflows/dev.yml",
        ):
            for batch in (False, True):
                self.assertTrue(dev_plan.change_plan([path], batch=batch)["proton"])
        self.assertFalse(dev_plan.change_plan(["docs/guide.md"])["proton"])
        self.assertTrue(dev_plan.change_plan(None)["proton"])
        self.assertTrue(dev_plan.change_plan([], pull_request=True)["proton"])

    def test_batch_builds_and_tests_only_the_changed_components(self):
        docs = dev_plan.change_plan(["docs/guide.md"], batch=True)
        self.assertTrue(docs["policy"])
        self.assertEqual((docs["rust"], docs["flutter"], docs["android"]), ([], [], "none"))
        ui = dev_plan.change_plan(["apps/voidline_gui/lib/app.dart"], batch=True)
        self.assertEqual(ui["flutter"], dev_plan.full_plan()["flutter"])
        self.assertFalse(ui["windows"])
        self.assertEqual(ui["rust"], [])
        windows = dev_plan.change_plan(["apps/voidline_gui/windows/runner/main.cpp"], batch=True)
        self.assertTrue(windows["windows"])
        backend = dev_plan.change_plan(["tool/flutter_windows_backend.dart"], batch=True)
        self.assertTrue(backend["windows"])
        self.assertEqual(backend["flutter"], [])
        rust = dev_plan.change_plan(["crates/voidline-engine/src/lib.rs"], batch=True)
        self.assertEqual(rust["rust"], ["clippy", "test", "build"])
        self.assertEqual(rust["flutter"], [])
        both = dev_plan.change_plan(None, batch=True)
        self.assertEqual(both["rust"], rust["rust"])
        self.assertEqual(both["flutter"], ui["flutter"])
        self.assertEqual(both["android"], "arm64-v8a")

    def test_android_batch_fans_out_but_ready_pr_keeps_its_host_gate(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "changed-paths").write_bytes(b"apps/voidline_gui/android/app/main.kt\0")
            for event, expected in (
                ("push", ["arm64-v8a", "host"]),
                ("pull_request", ["host"]),
                ("workflow_dispatch", ["arm64-v8a"]),
            ):
                output = root / event
                env = {
                    "GITHUB_REF": "refs/heads/batch/mobile",
                    "GITHUB_EVENT_NAME": event,
                    "GITHUB_OUTPUT": str(output),
                    "GITHUB_STEP_SUMMARY": str(root / "summary"),
                    "RUNNER_TEMP": directory,
                    "DEV_INPUTS": '{"android":"arm64-v8a"}',
                }
                with patch.dict(os.environ, env):
                    dev_plan.main()
                values = dict(line.split("=", 1) for line in output.read_text().splitlines())
                self.assertEqual(json.loads(values["android_tasks"]), expected)
                self.assertEqual(values["android"], expected[0])

    def test_fast_pushes_do_not_require_unrelated_toolchains(self):
        for path, rust, flutter, android in (
            ("docs/guide.md", False, False, "none"),
            ("tool/test_example.py", False, False, "none"),
            ("apps/voidline_gui/lib/app.dart", False, True, "none"),
            ("apps/voidline_gui/android/app/build.gradle.kts", False, False, "arm64-v8a"),
            ("crates/voidline-core/src/lib.rs", True, False, "none"),
            ("crates/voidline-android/src/lib.rs", True, False, "arm64-v8a"),
            ("proto/new.proto", True, True, "arm64-v8a"),
        ):
            with self.subTest(path=path):
                plan = dev_plan.change_plan([path])
                self.assertTrue(plan["policy"])
                self.assertEqual(bool(plan["rust"]), rust)
                self.assertEqual(bool(plan["flutter"]), flutter)
                self.assertEqual(plan["android"], android)

    def test_missing_base_is_conservative_and_pr_never_drops_full_checks(self):
        plan = dev_plan.change_plan(None)
        self.assertEqual(plan["rust"], ["clippy"])
        self.assertIn("preview", plan["flutter"])
        self.assertEqual(plan["android"], "arm64-v8a")
        for paths in (None, ["README.md"], ["apps/voidline_gui/android/gradle.properties"]):
            plan = dev_plan.change_plan(paths, pull_request=True)
            for job, tasks in dev_plan.full_plan().items():
                self.assertEqual(plan[job], tasks)
            self.assertEqual(plan["android"], "none" if paths == ["README.md"] else "host")

    def test_defaults_and_combined_dispatch_have_no_duplicate_builds(self):
        self.assertEqual(dev_plan.manual_plan({}), dev_plan.full_plan())
        plan = dev_plan.manual_plan(
            {
                "cloud_build": True,
                "rust": "build",
                "android": "x86_64",
                "test_dart": True,
                "analyze_dart": True,
                "update_goldens": True,
            }
        )
        self.assertEqual(plan["rust"], ["build"])
        self.assertEqual(plan["android"], "x86_64")
        self.assertCountEqual(plan["flutter"], ["preview", "analyze", *dev_plan.WIDGETS])
        for task in dev_plan.MANUAL_JOBS:
            plan = dev_plan.manual_plan({task: True})
            self.assertEqual((plan["rust"], plan["flutter"]), ([], []))

    def test_focus_only_accepts_a_package_or_a_relative_test_path(self):
        plan = dev_plan.manual_plan({"test_dart": True, "focus": "test/ui/home_test.dart"})
        self.assertEqual(plan["flutter"], ["focused"])
        plan = dev_plan.manual_plan({"rust": "test", "focus": "voidline-core"})
        self.assertEqual(plan["rust"], ["test"])
        for inputs in (
            {"focus": "test/app_test.dart"},
            {"test_dart": True, "focus": "test/../outside_test.dart"},
            {"test_dart": True, "focus": "--update-goldens"},
            {"rust": "test", "focus": "voidline-core --release"},
            {"rust": "test", "test_dart": True, "focus": "voidline-core"},
            {"android": "all"},
            {"rust": "unknown"},
        ):
            with self.subTest(inputs=inputs), self.assertRaises(ValueError):
                dev_plan.manual_plan(inputs)

    def test_cloud_tooling_and_formatting_are_independent(self):
        self.assertEqual(
            dev_plan.manual_plan({"tooling": True}),
            {"policy": True, "rust": [], "flutter": [], "android": "none"},
        )
        self.assertEqual(dev_plan.manual_plan({"rust": "format"})["rust"], ["format"])
        plan = dev_plan.manual_plan({"tooling": True, "rust": "format", "format_dart": True})
        self.assertTrue(plan["policy"])
        self.assertEqual(plan["rust"], ["format"])

    def test_github_outputs_support_deleted_files_and_embedded_newlines(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "changed-paths").write_bytes(b"crates/old\0apps/voidline_gui/bad\nname.dart\0")
            env = {
                "GITHUB_EVENT_NAME": "push",
                "GITHUB_REF": "refs/heads/feat/example",
                "GITHUB_OUTPUT": str(root / "output"),
                "GITHUB_STEP_SUMMARY": str(root / "summary"),
                "RUNNER_TEMP": directory,
                "DEV_INPUTS": "null",
            }
            with patch.dict(os.environ, env):
                dev_plan.main()
            output = (root / "output").read_text()
            values = dict(line.split("=", 1) for line in output.splitlines())
            self.assertEqual(json.loads(values["rust"]), ["clippy"])
            self.assertIn("analyze", json.loads(values["flutter"]))
            self.assertNotIn("name.dart", output)


class CargoUpgradeTests(unittest.TestCase):
    def test_external_humantime_and_paste_are_rejected_in_any_lock(self):
        for name in ("paste", "humantime"):
            with self.assertRaisesRegex(ValueError, name):
                check_locked_versions([{"name": name, "source": "registry"}])

    def test_only_the_workspace_still_needs_the_paste_adapter(self):
        for target in ("cargo", "netstack"):
            root = (ROOT / dev_plan.CARGO_LOCKS[target]).parent
            config = tomllib.loads((root / "Cargo.toml").read_text())
            names = ("paste", "humantime") if target == "cargo" else ("humantime",)
            for name in names:
                bridge = root / config["patch"]["crates-io"][name]["path"]
                self.assertEqual(bridge.resolve(), ROOT / f"crates/{name}-compat")
            packages = tomllib.loads((root / "Cargo.lock").read_text())["package"]
            time_adapters = [p for p in packages if p["name"] == "humantime"]
            self.assertEqual(len(time_adapters), 1)
            self.assertEqual(time_adapters[0]["dependencies"][0].split()[0], "jiff")
            if target == "netstack":
                self.assertNotIn("paste", config["patch"]["crates-io"])
                self.assertFalse(any(p["name"] in {"paste", "pastey"} for p in packages))
                continue
            check_paste_replacement(packages)
            with self.assertRaisesRegex(ValueError, "local paste"):
                check_paste_replacement([*packages, {"name": "paste", "source": "registry"}])
            for package in packages:
                if package["name"] == "pastey":
                    package["checksum"] = "0" * 64
            with self.assertRaisesRegex(ValueError, "pastey"):
                check_paste_replacement(packages)

    def test_verify_patches_relative_to_the_selected_manifest_and_reject_duplicates(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            stack = root / "stack"
            stack.mkdir()
            manifest = stack / "Cargo.toml"
            manifest.write_text(
                '[patch.crates-io]\nstack-v2 = { package = "stack", path = "../local" }\n'
            )
            lock = stack / "Cargo.lock"
            patched = '[[package]]\nname = "stack"\nversion = "2.0.1"\n'
            upstream = patched + 'source = "registry+https://example.org/index"\n'
            newer = upstream.replace("2.0.1", "3.0.0")
            lock.write_text(patched + newer)
            local = {
                "name": "stack",
                "version": "2.0.1",
                "source": None,
                "manifest_path": str(root / "local/Cargo.toml"),
            }
            registry = {
                **local,
                "source": "registry+https://example.org/index",
                "manifest_path": str(root / "registry/Cargo.toml"),
            }
            other_major = {**registry, "version": "3.0.0"}
            check_upgrade(manifest, [local])
            check_upgrade(manifest, [other_major, local])
            for packages in (
                [],
                [registry],
                [other_major],
                [local, registry],
                [local, local],
                [local, {**registry, "source": None}],
                [{**local, "source": registry["source"]}],
            ):
                with (
                    self.subTest(packages=packages),
                    self.assertRaisesRegex(ValueError, "local patch"),
                ):
                    check_upgrade(manifest, packages)
            for entries in (newer, upstream, patched + upstream, patched + patched):
                lock.write_text(entries)
                with (
                    self.subTest(entries=entries),
                    self.assertRaisesRegex(ValueError, "local patch"),
                ):
                    check_upgrade(manifest, [local])

    def test_committed_cargo_locks_meet_version_requirements(self):
        for lock in dev_plan.CARGO_LOCKS.values():
            with self.subTest(lock=lock):
                check_locked_versions(tomllib.loads((ROOT / lock).read_text())["package"])

    def test_standalone_cargo_locks_are_scanned_as_tooling(self):
        ci = (WORKFLOWS / "ci.yml").read_text()
        scans = ci.split('scan_locks "$RUNNER_TEMP/osv-shipping.json"', 1)[1]
        shipping, tooling = scans.split('scan_locks "$RUNNER_TEMP/osv-tooling.json"', 1)
        tooling = tooling.split("\n\n", 1)[0]
        for name, lock in dev_plan.CARGO_LOCKS.items():
            with self.subTest(lock=lock):
                self.assertEqual(lock in shipping.split(), name == "cargo")
                self.assertEqual(lock in tooling.split(), name != "cargo")

    def test_patched_rsa_does_not_hide_a_second_legacy_copy(self):
        fixed = {"name": "rsa", "version": "0.10.0"}
        legacy = {"name": "rsa", "version": "0.9.10"}
        arti = {"name": "tor-llcrypto", "version": "0.49.0", "dependencies": ["rsa"]}
        check_locked_versions([legacy, arti])
        app = {"name": "client", "version": "1.0.0", "dependencies": ["rsa 0.10.0"]}
        check_locked_versions([fixed, app])
        mixed = [fixed, legacy, {**arti, "dependencies": ["rsa 0.9.10"]}]
        check_locked_versions([*mixed, app])
        for edge in ("rsa", "rsa 0.9.10", "rsa 0.9.10 (registry+https://example.org/index)"):
            with self.subTest(edge=edge), self.assertRaisesRegex(ValueError, "client"):
                check_locked_versions([*mixed, {**app, "dependencies": [edge]}])
        for version in ("0.9.9", "0.10.0-rc.22"):
            with self.subTest(version=version), self.assertRaisesRegex(ValueError, "rsa"):
                check_locked_versions([{**legacy, "version": version}, arti])

    def test_url_and_idna_minimums_cover_duplicate_versions_in_test_locks(self):
        safe = [
            {"name": "url", "version": "2.5.4"},
            {"name": "idna", "version": "1.0.3"},
        ]
        check_locked_versions(safe)
        older = (("url", "2.5.2"), ("url", "2.5.3"), ("idna", "0.5.0"), ("idna", "1.0.1"))
        for name, version in older:
            with self.subTest(name=name, version=version), self.assertRaisesRegex(ValueError, name):
                check_locked_versions([*safe, {"name": name, "version": version}])

    def test_rustix_xattr_fix_covers_every_affected_version_in_a_mixed_lock(self):
        safe = [{"name": "rustix", "version": v} for v in ("0.38.44", "1.1.6", "1.1.7")]
        check_locked_versions(safe)
        for version in ("1.0.0", "1.1.4", "1.1.5", "1.1.6-rc.1"):
            with self.subTest(version=version), self.assertRaisesRegex(ValueError, "rustix"):
                check_locked_versions([*safe, {"name": "rustix", "version": version}])

    def test_optional_json_dependency_must_also_be_refreshed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            manifest = root / "Cargo.toml"
            manifest.write_text('[package]\nname = "fixture"\n')
            lock = root / "Cargo.lock"
            for version in ("1.0.150", "1.0.154", "1.0.157", "1.0.158-rc.1", "1.0.99"):
                lock.write_text(f'[[package]]\nname = "serde_json"\nversion = "{version}"\n')
                with self.assertRaisesRegex(ValueError, "serde_json"):
                    check_upgrade(manifest, [])
            lock.write_text('[[package]]\nname = "serde_json"\nversion = "1.0.158"\n')
            check_upgrade(manifest, [])


class CloudWorkflowTests(unittest.TestCase):
    def test_committed_standalone_checks_do_not_update_locks(self):
        workflow = (WORKFLOWS / "dev.yml").read_text()
        job = workflow.split("\n  vendored:\n", 1)[1].split("\n  flutter:\n", 1)[0]
        self.assertIn("fromJSON(needs.plan.outputs.vendored)", job)
        self.assertIn('cargo metadata --manifest-path "$MANIFEST" --locked', job)
        self.assertIn('python3 tool/check_cargo_upgrade.py "$MANIFEST"', job)
        self.assertIn('bash tool/test_vendored_rust.sh "$MANIFEST"', job)
        self.assertNotIn("cargo update", job)
        report = workflow.split("\n  batch-report:\n", 1)[1].split("\n  update-goldens:", 1)[0]
        self.assertIn("vendored", report)

    def test_windows_framework_migration_rejects_missing_duplicate_or_misplaced_pins(self):
        current = {"framework_commit": "a" * 40, "flutter_version": "3.44.7"}
        old = f"      FLUTTER_COMMIT: {'a' * 40}\n      FLUTTER_VERSION: 3.44.7\n"
        prefix = "jobs:\n  windows:\n    env:\n"
        suffix = "  linux:\n    env:\n"
        update = windows_upgrade.workflow_update
        changed = update(prefix + old + suffix, current)
        self.assertIn(windows_upgrade.FRAMEWORK, changed)
        self.assertIn(windows_upgrade.VERSION, changed)
        self.assertTrue(changed.endswith(suffix))
        for text in (
            prefix,
            prefix + old + old,
            prefix + suffix + old,
            prefix + old + "      FLUTTER_VERSION: 3.50.4\n",
            prefix + old + prefix,
            changed,
        ):
            with self.assertRaisesRegex(ValueError, "Windows SDK pin"):
                update(text, current)

    def test_windows_review_diff_only_targets_existing_migration_inputs(self):
        recipe, _ = windows_upgrade.engine.load_recipe()
        if recipe["flutter_version"] != "3.44.7":
            self.skipTest("The Windows recipe has already changed")
        recipe["flutter_version"] = windows_upgrade.VERSION
        with tempfile.TemporaryDirectory() as directory:
            candidate = Path(directory) / "recipe.json"
            candidate.write_text(json.dumps(recipe), encoding="utf-8")
            diff = windows_upgrade.review_diff(candidate)
        expected = {
            "tool/flutter_windows_engine_manifest.json",
            ".github/workflows/build.yml",
            ".github/workflows/release.yml",
            ".github/workflows/voidline-release.yml",
        }
        gui = ROOT / "apps/voidline_gui"
        if (gui / "pubspec.lock").read_bytes() != (gui / "windows/pubspec.lock").read_bytes():
            expected.add("apps/voidline_gui/windows/pubspec.lock")
        for marker in ("--- a/", "+++ b/"):
            names = [line[len(marker) :] for line in diff.splitlines() if line.startswith(marker)]
            self.assertCountEqual(names, expected)
            self.assertTrue(all((ROOT / name).is_file() for name in names))

    def test_quiche_refresh_tracks_workspace_windows_bindings(self):
        def load(path):
            return tomllib.loads((ROOT / path).read_text(encoding="utf-8"))

        workspace = load("Cargo.toml")
        version = workspace["workspace"]["dependencies"]["windows-sys"]["version"]
        root = Path(workspace["patch"]["crates-io"]["quiche"]["path"])
        target = load(root / "Cargo.toml")["target"]["cfg(windows)"]
        self.assertEqual(target["dependencies"]["windows-sys"]["version"], version)
        for lock in (Path("Cargo.lock"), root / "Cargo.lock"):
            with self.subTest(lock=lock):
                quiche = next(p for p in load(lock)["package"] if p["name"] == "quiche")
                self.assertIn(f"windows-sys {version}", quiche["dependencies"])

    def test_quiche_refresh_tracks_the_transport_boring_pins(self):
        def manifest(path):
            return tomllib.loads((ROOT / path).read_text(encoding="utf-8"))

        workspace = manifest("Cargo.toml")
        transport = manifest("crates/voidline-transport/Cargo.toml")
        patches = workspace["patch"]["crates-io"]
        quiche = manifest(Path(patches["quiche"]["path"]) / "Cargo.toml")
        native = manifest(Path(patches["boring-sys"]["path"]) / "Cargo.toml")
        version = "=" + native["package"]["version"]
        self.assertEqual(transport["dependencies"]["boring-sys"], version)
        for name in ("boring", "tokio-boring"):
            self.assertEqual(workspace["workspace"]["dependencies"][name], version)
        for name in ("boring", "boring-sys"):
            self.assertEqual(quiche["dependencies"][name]["version"], version)
        quiche_lock = Path(patches["quiche"]["path"]) / "Cargo.lock"
        for path, packages in (
            (Path("Cargo.lock"), {"boring", "boring-sys", "tokio-boring"}),
            (quiche_lock, {"boring", "boring-sys"}),
            (Path(patches["boring-sys"]["path"]) / "Cargo.lock", {"boring-sys"}),
        ):
            with self.subTest(lock=path):
                locked = [p for p in manifest(path)["package"] if p["name"] in packages]
                self.assertCountEqual([p["name"] for p in locked], packages)
                for package in locked:
                    self.assertEqual("=" + package["version"], version)
                    registry = package["name"] != "boring-sys" or path == quiche_lock
                    self.assertEqual("source" in package, registry)

    def test_local_boring_bindings_use_the_same_generator_in_both_locks(self):
        workspace = tomllib.loads((ROOT / "Cargo.toml").read_text())
        native = ROOT / workspace["patch"]["crates-io"]["boring-sys"]["path"]
        self.assertIn(native.relative_to(ROOT).as_posix(), workspace["workspace"]["exclude"])
        self.assertEqual(native / "Cargo.lock", ROOT / dev_plan.CARGO_LOCKS["boring-sys"])
        manifest = tomllib.loads((native / "Cargo.toml").read_text())
        generator = manifest["build-dependencies"]["bindgen"]
        self.assertFalse(generator["default-features"])
        self.assertEqual(generator["features"], ["runtime"])
        for root in (ROOT, native):
            with self.subTest(root=root):
                packages = tomllib.loads((root / "Cargo.lock").read_text())["package"]
                local = next(p for p in packages if p["name"] == "boring-sys")
                self.assertCountEqual(local["dependencies"], manifest["build-dependencies"])
                self.assertNotIn("fslock", local["dependencies"])
                self.assertNotIn("fs_extra", local["dependencies"])
                bindings = [p for p in packages if p["name"] == "bindgen"]
                self.assertEqual([p["version"] for p in bindings], [generator["version"]])
                self.assertNotIn("shlex 1.3.0", bindings[0]["dependencies"])

    def test_history_scan_is_manual_and_keeps_findings_on_the_runner(self):
        workflow = (WORKFLOWS / "dev.yml").read_text()
        job = workflow.split("\n  scan-history:\n", 1)[1].split("\n  policy:", 1)[0]
        self.assertIn("github.event_name == 'workflow_dispatch' && inputs.scan_history", job)
        self.assertIn("fetch-depth: 0", job)
        self.assertIn("persist-credentials: false", job)
        self.assertIn("full-history: 'true'", job)
        self.assertNotIn("secrets.", job)
        self.assertNotIn("upload-artifact", job)
        action = (WORKFLOWS.parent / "actions/scan-credentials/action.yml").read_text()
        self.assertIn("range=--all", action)
        self.assertIn("--redact=100", action)
        self.assertIn('if $full == "true" then . else .[:50] end', action)
        self.assertIn("{RuleID, Commit, File, StartLine}", action)

    def test_reviewed_locations_only_match_exact_historical_commits(self):
        scanner = WORKFLOWS.parent / "actions/scan-credentials"
        action = (scanner / "action.yml").read_text()
        history = action.split('if [[ "$FULL_HISTORY" == true ]]; then', 1)[1].split("elif", 1)[0]
        self.assertIn('--gitleaks-ignore-path "$GITHUB_ACTION_PATH/reviewed-history.txt"', history)
        self.assertEqual(action.count("--gitleaks-ignore-path"), 1)
        entries = (scanner / "reviewed-history.txt").read_text().splitlines()
        for entry in entries:
            if entry and not entry.startswith("#"):
                self.assertRegex(entry, r"^[0-9a-f]{40}:[\w./-]+:[a-z0-9-]+:[1-9][0-9]*$")

    def test_focused_engine_tests_include_native_macos_fixtures(self):
        workflow = (WORKFLOWS / "dev.yml").read_text()
        job = workflow.split("\n  macos-engine:\n", 1)[1].split("\n  rust:", 1)[0]
        self.assertIn("github.event_name == 'workflow_dispatch'", job)
        self.assertIn("inputs.rust == 'test' && inputs.focus == 'voidline-engine'", job)
        self.assertIn("runs-on: macos-", job)
        self.assertIn("cargo test --locked -p voidline-engine --lib", job)
        self.assertIn("macos_runtime::", job)
        self.assertIn("macos_system_proxy::", job)
        self.assertIn("logging::tests::", job)
        self.assertIn("unix_tun_pump::tests::", job)
        self.assertIn("vpngate::epoch_tests::", job)
        self.assertIn("vpngate_connection_tests::", job)
        self.assertIn("persist-credentials: false", job)
        self.assertNotIn("secrets.", job)

    def test_patch_version_job_only_uploads_workspace_inputs(self):
        workflow = (WORKFLOWS / "dev.yml").read_text()
        job = workflow.split("\n  prepare-patch-release:\n", 1)[1]
        job = job.split("\n  upgrade-dependencies:", 1)[0]
        condition = "github.event_name == 'workflow_dispatch' && inputs.prepare_patch_release"
        self.assertIn(condition, job)
        self.assertIn("cargo update --workspace", job)
        self.assertIn("git diff -- Cargo.toml Cargo.lock", job)
        self.assertIn("persist-credentials: false", job)
        self.assertNotIn("secrets.", job)

    def test_windows_job_compiles_the_packaged_lock_independently_of_goldens(self):
        workflow = (WORKFLOWS / "dev.yml").read_text()
        job = workflow.split("\n  windows-goldens:\n", 1)[1].split("\n  android:\n", 1)[0]
        self.assertIn("task: [goldens, windows-lock]", job)
        self.assertIn("windows-lock: ${{ matrix.task == 'windows-lock' }}", job)
        self.assertIn("if: matrix.task == 'goldens'", job)
        self.assertIn("pub get --enforce-lockfile", job)
        self.assertIn("build windows --debug --no-pub", job)
        self.assertIn("tests/Debug/voidline_zero_trust_test.exe", job)
        self.assertIn("tests/Debug/voidline_proton_verification_test.exe", job)
        self.assertNotIn("pub upgrade", job)
        setup = (ROOT / ".github/actions/setup-flutter/action.yml").read_text()
        self.assertIn("tool/flutter_windows_engine_manifest.json", setup)
        self.assertIn("bin/internal/engine.version", setup)
        self.assertIn("WINDOWS_ENGINE_COMMIT", setup)
        copy = setup.index("Copy-Item apps/voidline_gui/windows/pubspec.lock")
        self.assertLess(copy, setup.index("git init"))
        self.assertLess(copy, setup.index("hashFiles("))

    def test_dependency_upgrades_use_separate_sdk_locks_on_request(self):
        plan = dev_plan.manual_plan({"upgrade_dependencies": True})
        self.assertEqual(plan, {"rust": [], "flutter": [], "android": "none"})
        workflow = (WORKFLOWS / "dev.yml").read_text()
        job = workflow.split("\n  upgrade-dependencies:\n", 1)[1].split("\n  update-pub-lock:", 1)[
            0
        ]
        condition = "github.event_name == 'workflow_dispatch' && inputs.upgrade_dependencies"
        self.assertIn(condition, job)
        self.assertIn("cargo update --verbose", job)
        self.assertIn("cargo metadata --locked", job)
        self.assertIn("fromJSON(needs.plan.outputs.dependency_matrix)", job)
        self.assertIn("python3 tool/check_cargo_upgrade.py", job)
        self.assertIn('bash tool/test_vendored_rust.sh "$manifest"', job)
        self.assertIn("cargo check --locked --workspace --all-targets", job)
        self.assertIn("cargo test --locked -p voidline-core --lib", job)
        self.assertIn("if: endsWith(matrix.lockfile, 'pubspec.lock')", job)
        report = workflow.split("\n  batch-report:\n", 1)[1].split("\n  update-goldens:", 1)[0]
        self.assertIn("upgrade-dependencies", report)
        self.assertIn("working-directory: ${{ runner.temp }}", job)
        self.assertIn("cargo info --verbose --color never", job)
        self.assertIn("tor-llcrypto tor-key-forge ssh-key-fork-arti", job)
        self.assertIn("windows-lock: ${{ matrix.target == 'windows' }}", job)
        self.assertIn("cp pubspec.lock windows/pubspec.lock", job)
        self.assertIn("pub get --enforce-lockfile", job)
        self.assertLess(job.index("pub outdated"), job.index("git restore --worktree"))
        self.assertIn('git diff -- "$LOCKFILE"', job)
        self.assertIn("persist-credentials: false", job)

    def test_batch_regression_is_limited_to_ready_same_repo_batches(self):
        workflow = (WORKFLOWS / "batch.yml").read_text()
        self.assertIn("  pull_request:", workflow)
        self.assertIn("!github.event.pull_request.draft", workflow)
        same_repo = "github.event.pull_request.head.repo.full_name == github.repository"
        self.assertIn(same_repo, workflow)
        self.assertIn("startsWith(github.head_ref, 'batch/')", workflow)
        self.assertIn("uses: ./.github/workflows/ci.yml", workflow)
        self.assertIn("uses: ./.github/workflows/build.yml", workflow)
        self.assertIn("platform: [android, windows]", workflow)
        self.assertIn("fail-fast: false", workflow)
        self.assertIn('test "$CI_RESULT" = success', workflow)
        self.assertIn('test "$BUILD_RESULT" = success', workflow)
        self.assertNotIn("release.yml", workflow)
        self.assertNotIn("secrets: inherit", workflow)

    def test_widget_shards_cover_every_index_and_ci_gates_linux(self):
        shards = list(range(len(dev_plan.WIDGETS)))
        self.assertEqual(dev_plan.WIDGETS, [f"test-{index}" for index in shards])
        ci = (WORKFLOWS / "ci.yml").read_text()
        self.assertIn(f"shard: {shards}", ci)
        for workflow in (ci, (WORKFLOWS / "dev.yml").read_text()):
            self.assertIn(f"--total-shards={len(shards)} --shard-index=", workflow)
        gate = ci.split("\n  gate:\n", 1)[1]
        self.assertIn("      - flutter-linux\n", gate)
        self.assertIn("needs.flutter-linux.result", gate)
        self.assertIn('"$FLUTTER_LINUX"', gate)

    def test_debug_workflows_have_no_release_credentials_or_write_permissions(self):
        files = ("dev.yml", "build.yml", "android-e2e.yml", "batch.yml", "batch-history.yml")
        for filename in files:
            workflow = (WORKFLOWS / filename).read_text()
            self.assertNotIn("secrets.", workflow)
            self.assertNotIn(": write", workflow)
        linux = (WORKFLOWS / "linux.yml").read_text()
        self.assertEqual(linux.count("cache: ${{ !inputs.release }}"), 2)
        for filename in ("release.yml", "voidline-release.yml"):
            workflow = (WORKFLOWS / filename).read_text()
            self.assertNotIn("./.github/actions/setup-", workflow)
            self.assertNotIn("actions/cache@", workflow)
