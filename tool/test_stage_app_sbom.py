import tempfile
import unittest
from pathlib import Path

from release_contract import expected_artifact_names
from stage_app_sbom import ROOT, android_runtime_snapshot, stage_inputs


class AppInventoryTests(unittest.TestCase):
    def test_lock_selection_for_every_installer(self):
        gui = ROOT / "apps/voidline_gui"
        artifacts = expected_artifact_names("v1.2.3", include_linux=True, include_macos=True)
        for name, (platform, variant) in artifacts.items():
            with self.subTest(name=name), tempfile.TemporaryDirectory() as directory:
                context = Path(directory)
                stage_inputs("v1.2.3", Path(name), context)
                windows = platform == "windows"
                expected = (gui / "windows" if windows else gui) / "pubspec.lock"
                self.assertEqual((context / "pubspec.lock").read_bytes(), expected.read_bytes())
                self.assertEqual((context / "WINTUN-LICENSE.txt").is_file(), windows)
                snapshot = context / "gradle.lockfile.runtime"
                self.assertEqual(snapshot.is_file(), platform == "android")
                if platform == "android":
                    text = snapshot.read_text(encoding="utf-8")
                    self.assertIn("io.flutter:flutter_embedding_release:", text)
                    self.assertIn("androidx.webkit:webkit:", text)
                    self.assertNotIn("junit:junit:", text)
                    self.assertNotIn("flutter_embedding_debug", text)
                    for abi in ("arm64_v8a", "armeabi_v7a", "x86_64"):
                        self.assertEqual(
                            f"io.flutter:{abi}_release:" in text,
                            variant == "universal" or abi == variant.replace("-", "_"),
                        )

    def test_rejects_incomplete_universal_inventory(self):
        with tempfile.TemporaryDirectory() as directory:
            lock = Path(directory) / "gradle.lockfile"
            lock.write_text("io.flutter:x86_64_release:1=releaseRuntimeClasspath\n")
            with self.assertRaisesRegex(ValueError, "Missing Flutter engine"):
                android_runtime_snapshot(lock, "universal")
