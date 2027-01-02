"""Keep the host tools and Android build inputs in sync across workflows."""

import re
import unittest
from pathlib import Path

from check_gradle_upgrade import NS, additions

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
        compile_sdk = re.findall(r"compileSdk = (\d+)", app)
        self.assertEqual(compile_sdk, ["37"])
        platform = f"android-{compile_sdk[0]}.0"
        self.assertIn("targetSdk = 36", app)
        probes = (ROOT / "tool/build_android_e2e_probes.sh").read_text()
        self.assertIn(f"platforms/{platform}/android.jar", probes)
        self.assertIn("--target-sdk-version 36", probes)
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
                    self.assertIn(f"platforms;{platform}", script)
                    self.assertIn("platforms;android-36", script)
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

    def test_candidate_metadata_allows_only_new_artifacts(self):
        current = (ANDROID / "gradle/verification-metadata.xml").read_bytes()
        self.assertEqual(additions(current, current), {})
        sha = "a" * 64
        first = f'<artifact name="a.jar"><sha256 value="{sha}"/></artifact>'
        second = first.replace("a.jar", "b.jar")

        def document(artifacts):
            return (
                f'<verification-metadata xmlns="{NS[1:-1]}">'
                "<configuration><verify-metadata>true</verify-metadata>"
                "<verify-signatures>false</verify-signatures></configuration>"
                '<components><component group="org.test" name="sample" version="1">'
                f"{artifacts}</component></components></verification-metadata>"
            ).encode()

        before = document(first)
        self.assertEqual(
            additions(before, document(first + second)),
            {("org.test", "sample", "1", "b.jar"): sha},
        )
        for invalid in (
            document(second),
            document(first.replace(sha, "b" * 64)),
            document(first + first),
            document(first + second.replace(sha, "xyz")),
            document(first.replace("/>", "><also-trust/></sha256>")),
            before.replace(b">true<", b">false<"),
            before.replace(b"</configuration>", b"<trusted-artifacts/></configuration>"),
        ):
            with self.assertRaises(ValueError):
                additions(before, invalid)

    def test_gradle_generation_is_confined_to_manual_maintenance(self):
        workflows = ROOT / ".github/workflows"
        dev = (workflows / "dev.yml").read_text()
        maintenance = dev.split("\n  update-android-lock:\n", 1)[1]
        job = maintenance.split("\n  windows-flutter-upgrade:", 1)[0]
        self.assertIn("github.event_name == 'workflow_dispatch'", job)
        self.assertIn("fail-fast: false", job)
        self.assertIn("profile: maintenance", job)
        self.assertIn("--dependency-verification strict :app:assembleDebug", job)
        self.assertLess(job.index("check_gradle_upgrade.py"), job.index("git diff --binary"))
        self.assertLess(job.index("apply --cached --check"), job.index("dependencies-android-"))
        for path in workflows.glob("*.yml"):
            workflow = path.read_text().replace(job, "")
            self.assertNotIn("--write-verification-metadata", workflow)
            self.assertNotIn("--write-locks", workflow)
