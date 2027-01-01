"""Keep the host tools and Android build inputs in sync across workflows."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANDROID = ROOT / "apps/voidline_gui/android"


class AndroidToolchainTests(unittest.TestCase):
    def test_sdk_versions_follow_gradle(self):
        app = (ANDROID / "app/build.gradle.kts").read_text()
        plugins = (ANDROID / "build.gradle.kts").read_text()
        ndk = re.findall(r'ndkVersion = "([\d.]+)"', app)
        tools = re.findall(r'buildToolsVersion = "([\d.]+)"', app)
        cmake = re.findall(r'cmake\.version = "([\d.]+)"', plugins)
        self.assertEqual((len(ndk), len(tools), len(cmake)), (1, 1, 1))
        self.assertIn(f'it.ndkVersion = "{ndk[0]}"', plugins)
        rust = (ROOT / "tool/build_android_rust.ps1").read_text()
        self.assertIn(f'$ndkVersion = "{ndk[0]}"', rust)
        self.assertIn(f'"cmake/{cmake[0]}/bin"', rust)
        for path in (
            ".github/actions/setup-android/action.yml",
            ".github/workflows/release.yml",
            ".github/workflows/voidline-release.yml",
            ".github/workflows/build.yml",
            "tool/install_android_sdk.ps1",
        ):
            with self.subTest(path=path):
                script = (ROOT / path).read_text()
                self.assertIn(f"ndk;{ndk[0]}", script)
                self.assertIn(f"cmake;{cmake[0]}", script)
                if not path.endswith("/build.yml"):
                    self.assertIn(f"build-tools;{tools[0]}", script)
        for path in (
            ".github/workflows/dev.yml",
            ".github/workflows/build.yml",
            ".github/workflows/release.yml",
            ".github/workflows/voidline-release.yml",
            "tool/build_android_e2e_probes.sh",
        ):
            with self.subTest(path=path):
                versions = re.findall(r"build-tools/([\d.]+)", (ROOT / path).read_text())
                self.assertEqual(set(versions), set(tools))
