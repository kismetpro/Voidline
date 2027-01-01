from __future__ import annotations

import json
import tempfile
import unittest
from datetime import date
from pathlib import Path

from check_osv_inventory import missing_inventories
from check_osv_results import (
    classify_vulnerability,
    maintenance_review,
    resolved_rust_packages,
    summarize,
    validate_exceptions,
)


class InventoryTests(unittest.TestCase):
    @staticmethod
    def source(path):
        return {
            "source": {"path": path},
            "packages": [{"package": {"name": "example", "version": "1.0"}}],
        }

    def test_supports_cyclonedx_locations_and_explicit_python_extractor(self):
        sbom = "android.cdx.json"
        lock = "tool/requirements-ci.txt"
        inputs = [sbom, "requirements.txt:" + lock]
        for path in (sbom, Path(sbom).resolve().as_posix()):
            for suffix in ("", ":classes.jar:lib"):
                report = {"results": [self.source(path + suffix), self.source(lock)]}
                self.assertEqual([], missing_inventories(report, inputs))

    def test_partial_scan_cannot_cover_a_missing_input(self):
        inputs = ["app/windows/pubspec.lock", "Cargo.lock", "android.cdx.json"]
        report = {
            "results": [
                self.source("app/pubspec.lock"),
                self.source("Cargo.lock:other"),
                self.source("android.cdx.json.bak:lib"),
                self.source("android.cdx.json:"),
                {"source": {"path": inputs[0]}, "packages": []},
                {"source": {"path": inputs[1]}, "packages": [{"package": {}}]},
            ]
        }
        self.assertEqual(inputs, missing_inventories(report, inputs))


class SeverityTests(unittest.TestCase):
    def test_calculates_high_cvss_vector(self) -> None:
        vulnerability = {
            "severity": [
                {
                    "type": "CVSS_V3",
                    "score": "CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H",
                }
            ]
        }
        severity, score = classify_vulnerability(vulnerability)
        self.assertEqual("critical", severity)
        self.assertEqual(9.8, score)

    def test_uses_database_severity_label(self) -> None:
        severity, score = classify_vulnerability({"database_specific": {"severity": "HIGH"}})
        self.assertEqual("high", severity)
        self.assertIsNone(score)

    def test_unclassified_is_unknown(self) -> None:
        self.assertEqual(("unknown", None), classify_vulnerability({}))


class ExceptionTests(unittest.TestCase):
    def test_maintenance_reviews_require_exact_advisory_version_and_live_metadata(self):
        expiry = date(2027, 3, 28)
        for identifier, name, version, review_until in (
            ("RUSTSEC-2024-0436", "paste", "1.0.15", None),
            ("RUSTSEC-2026-0542", "humantime", "2.4.0", expiry),
        ):
            package = f"{name}@{version}"
            affected = {
                "package": {"name": name, "ecosystem": "crates.io"},
                "database_specific": {"informational": "unmaintained"},
            }
            advisory = {"id": identifier, "affected": [affected]}
            self.assertEqual(review_until, maintenance_review(package, advisory, expiry))
            self.assertIsNone(maintenance_review(package, advisory, date(2027, 3, 29)))
            self.assertIsNone(maintenance_review(f"{name}@1.0.0", advisory, expiry))
            for change in (
                {"id": "NEW"},
                {"affected": []},
                {"affected": [dict(affected, database_specific={})]},
                {"severity": [{"score": 9.8}]},
                {"aliases": ["CVE-2026-12345"]},
            ):
                self.assertIsNone(maintenance_review(package, advisory | change, expiry))

    def test_rejects_expired_exception(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "osv-scanner.toml"
            config.write_text(
                '[[IgnoredVulns]]\nid="GHSA-test"\n'
                'reason="Not reachable in the shipping binary."\nignoreUntil=2025-01-01\n',
                encoding="utf-8",
            )
            errors = validate_exceptions(config, today=date(2026, 1, 1))
            self.assertEqual(1, len(errors))
            self.assertIn("expired", errors[0])

    def test_exception_is_valid_through_its_expiry_date(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "osv-scanner.toml"
            config.write_text(
                '[[IgnoredVulns]]\nid="GHSA-test"\n'
                'reason="Not reachable in the shipping binary."\nignoreUntil=2026-11-30\n',
                encoding="utf-8",
            )
            self.assertEqual([], validate_exceptions(config, today=date(2026, 11, 30)))


class SummaryTests(unittest.TestCase):
    def test_deprecated_packages_stay_visible_alongside_security_findings(self):
        entry = {"package": {"name": "example", "version": "1.0", "deprecated": True}}
        result = {"source": {"path": "requirements.lock"}, "packages": [entry]}
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "tools.json"
            report.write_text(json.dumps({"results": [result]}))
            lines, blocked = summarize(report, "Tooling", True)
            self.assertFalse(blocked)
            self.assertIn("- `example@1.0` in `requirements.lock`", lines)
            advisory = {"id": "HIGH-1", "database_specific": {"severity": "HIGH"}}
            entry["vulnerabilities"] = [advisory]
            report.write_text(json.dumps({"results": [result]}))
            lines, blocked = summarize(report, "Tooling", True)
            self.assertTrue(blocked)
            self.assertIn("- `example@1.0` in `requirements.lock`", lines)
            self.assertTrue(any("HIGH-1" in line for line in lines))

    def rust_report(self, package, vulnerability, resolved, source="Cargo.lock"):
        name, version = package.split("@")
        entry = {
            "package": {"name": name, "version": version},
            "vulnerabilities": [vulnerability],
        }
        result = {"source": {"path": source}, "packages": [entry]}
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "report.json"
            report.write_text(json.dumps({"results": [result]}), encoding="utf-8")
            return summarize(report, "Shipping", True, resolved=resolved)

    def test_inactive_lock_entry_requires_complete_cargo_resolution(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "cargo-tree.txt"
            path.write_text("voidline-transport v0.0.2 (/repo)\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "incomplete"):
                resolved_rust_packages(path)
            path.write_text(
                "voidline-transport v0.0.2 (/repo)\ncrypto-bigint v0.7.12 (*)\n",
                encoding="utf-8",
            )
            resolved = resolved_rust_packages(path)
            self.assertIn("crypto-bigint@0.7.12", resolved)
            path.write_text("malformed\n", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "unexpected"):
                resolved_rust_packages(path)

        package = "crypto-bigint@0.5.5"
        advisory = {"id": "RUSTSEC-2026-0387"}
        lines, blocked = self.rust_report(package, advisory, resolved)
        self.assertFalse(blocked)
        self.assertTrue(any("Locked only (inactive)" in line for line in lines))
        for graph in (None, set(), resolved | {package}):
            self.assertTrue(self.rust_report(package, advisory, graph)[1])
        self.assertTrue(self.rust_report(package, {"id": "NEW"}, resolved)[1])
        self.assertTrue(self.rust_report("crypto-bigint@0.5.4", advisory, resolved)[1])
        self.assertTrue(self.rust_report(package, advisory, resolved, "pubspec.lock")[1])

    def test_low_is_summary_only_and_unknown_blocks(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            report = Path(directory) / "report.json"
            report.write_text(
                json.dumps(
                    {
                        "results": [
                            {
                                "source": {"path": "Cargo.lock"},
                                "packages": [
                                    {
                                        "package": {"name": "safe-ish", "version": "1.0"},
                                        "vulnerabilities": [
                                            {
                                                "id": "LOW-1",
                                                "database_specific": {"severity": "LOW"},
                                            },
                                        ],
                                    },
                                    {
                                        "package": {"name": "chrono", "version": "0.4.45"},
                                        "vulnerabilities": [
                                            {
                                                "id": "RUSTSEC-2026-0543",
                                                "database_specific": {
                                                    "informational": "unmaintained"
                                                },
                                            },
                                        ],
                                    },
                                ],
                            }
                        ]
                    }
                ),
                encoding="utf-8",
            )
            lines, blockers = summarize(report, "Test", True)
            self.assertTrue(blockers)
            self.assertTrue(any("LOW-1" in line for line in lines))
            self.assertTrue(any("Unknown | `RUSTSEC-2026-0543`" in line for line in lines))


if __name__ == "__main__":
    unittest.main()
