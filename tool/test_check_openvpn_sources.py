"""Native source and distribution metadata must fail closed on drift."""

import hashlib
import json
import re
import tempfile
import unittest
from pathlib import Path

from check_openvpn_sources import ROOT, append_spdx, check_package, relative_path


class NativeSourcesTest(unittest.TestCase):
    def test_all_native_packages_are_build_inputs(self):
        packages = json.loads((ROOT / "tool/openvpn_sources.json").read_text(encoding="utf-8"))
        gradle = (ROOT / "apps/voidline_gui/android/app/build.gradle.kts").read_text()
        native = ROOT / "crates/voidline-openvpn"
        cargo = (native / "build.rs").read_text()
        cmake = (native / "native/CMakeLists.txt").read_text()
        for package in packages:
            directory = Path(package["directory"]).name
            with self.subTest(directory=directory):
                self.assertIn(f'"{package["name"]}-*/**"', gradle)
                self.assertIn(f'"{directory}"', cargo)
                self.assertIn(f"${{VENDOR}}/{directory}", cmake)

    def test_asio_headers_match_locked_release(self):
        packages = json.loads((ROOT / "tool/openvpn_sources.json").read_text(encoding="utf-8"))
        asio = next(package for package in packages if package["name"] == "asio")
        include = ROOT / asio["directory"] / "asio/include"
        major, minor, patch = map(int, asio["version"].split("."))
        expected = major * 100000 + minor * 100 + patch
        version = (include / "asio/version.hpp").read_text(encoding="utf-8")
        self.assertRegex(version, rf"(?m)^#define ASIO_VERSION\s+{expected}\b")

        # Follow quoted Asio includes even for platforms other than the CI host.
        headers = [include / "asio.hpp"]
        visited = set()
        while headers:
            header = headers.pop()
            if header in visited:
                continue
            visited.add(header)
            source = header.read_text(encoding="utf-8")
            for name in re.findall(r'(?m)^#\s*include\s+"(asio/[^"]+)"', source):
                self.assertTrue((include / name).is_file(), f"{header} includes missing {name}")
                headers.append(include / name)

    def test_locked_subset_and_reviewed_patch(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            directory = root / "third_party/peer"
            directory.mkdir(parents=True)
            upstream = hashlib.sha256(b"original").hexdigest()
            patched = hashlib.sha256(b"reviewed").hexdigest()
            (directory / "peer.h").write_bytes(b"reviewed")
            (directory / "SOURCE-FILES.sha256").write_text(f"{upstream}  peer.h\n")
            package = {
                "directory": "third_party/peer",
                "files": 1,
                "patches": [{"path": "peer.h", "upstream_sha256": upstream, "sha256": patched}],
            }
            self.assertEqual(check_package(root, package), [])
            (directory / "peer.h").write_bytes(b"unreviewed")
            self.assertTrue(check_package(root, package))
            (directory / "peer.h").write_bytes(b"reviewed")
            (directory / "extra.c").write_bytes(b"extra")
            self.assertTrue(check_package(root, package))

    def test_paths_and_duplicate_sbom_entries_are_rejected(self):
        for value in ["../escape", "/absolute", "C:/absolute", "folder\\escape"]:
            self.assertFalse(relative_path(value))
        package = {
            "name": "peer",
            "directory": "third_party/peer",
            "version": "1.2.3",
            "license": "MPL-2.0",
            "url": "https://example.org/peer.tar",
            "sha256": "a" * 64,
        }
        document = append_spdx({"spdxVersion": "SPDX-2.3", "SPDXID": "SPDXRef-DOCUMENT"}, [package])
        self.assertEqual(document["packages"][0]["licenseConcluded"], "MPL-2.0")
        self.assertFalse(document["packages"][0]["filesAnalyzed"])
        self.assertEqual(
            document["relationships"][0]["relatedSpdxElement"], document["packages"][0]["SPDXID"]
        )
        with self.assertRaises(ValueError):
            append_spdx(document, [package])
        with self.assertRaises(ValueError):
            append_spdx({}, [package])


if __name__ == "__main__":
    unittest.main()
