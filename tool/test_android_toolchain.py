"""Keep the host tools and Android build inputs in sync across workflows."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ANDROID = ROOT / "apps/voidline_gui/android"


class AndroidToolchainTests(unittest.TestCase):
    def test_android_host_jdk_and_app_bytecode_targets(self):
        for path in (
            ".github/actions/setup-android/action.yml",
            ".github/workflows/android-e2e.yml",
            ".github/workflows/build.yml",
            ".github/workflows/release.yml",
            ".github/workflows/voidline-release.yml",
        ):
            with self.subTest(path=path):
                workflow = (ROOT / path).read_text()
                self.assertEqual(workflow.count("uses: actions/setup-java@"), 1)
                step = workflow.split("uses: actions/setup-java@", 1)[1]
                java = re.split(r"\n +-[ ]", step, maxsplit=1)[0]
                self.assertIn("distribution: temurin", java)
                self.assertEqual(re.findall(r"java-version: '([^']+)'", java), ["25.0.5.1+2"])
                if not path.endswith("/build.yml"):
                    self.assertIn("verify-signature: 'true'", java)
                if path.endswith("release.yml"):
                    self.assertIn("force-download: 'true'", java)
                if path.endswith(("action.yml", "release.yml")):
                    self.assertIn('config --jdk-dir "$JAVA_HOME"', workflow)
        app = (ANDROID / "app/build.gradle.kts").read_text()
        self.assertIn("sourceCompatibility = JavaVersion.VERSION_17", app)
        self.assertIn("targetCompatibility = JavaVersion.VERSION_17", app)
        self.assertIn("jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17", app)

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
        windows = (ROOT / "tool/build_windows_rust_release.ps1").read_text()
        self.assertIn(f'"cmake/{cmake[0]}/bin"', windows)
        self.assertIn(f'"ndk/{ndk[0]}"', windows)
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
                if path.endswith("/build.yml"):
                    self.assertIn(f'"cmake/{cmake[0]}/bin/$tool"', script)
                else:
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
