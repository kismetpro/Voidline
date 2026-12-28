"""Committed source checks run on the Actions checkout."""

import importlib.util
import tempfile
import unittest
from pathlib import Path

from dev_changes import check_sources


class DevChangesTests(unittest.TestCase):
    def test_check_only_existing_changed_sources_without_executing_them(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "unchanged.py").write_text("def broken(:")
            (root / "new.py").write_text("raise RuntimeError()")
            (root / "good.json").write_text("{}")
            changes = b"removed.py\0new.py\0good.json\0"
            self.assertEqual(check_sources(root, changes), [])

    def test_report_multiple_errors_including_names_with_newlines(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "bad\nfile.py").write_text("def broken(:")
            (root / "bad.json").write_text('{"missing": }')
            (root / "bad-encoding.py").write_bytes(b"\xff")
            errors = check_sources(root, b"bad\nfile.py\0bad.json\0bad-encoding.py\0")
            self.assertEqual(len(errors), 3)
            self.assertIn("SyntaxError", errors[0])
            self.assertIn("JSONDecodeError", errors[1])
            self.assertIn("UnicodeDecodeError", errors[2])

    @unittest.skipUnless(importlib.util.find_spec("yaml"), "PyYAML installed in Dev policy")
    def test_invalid_yaml_in_second_document(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "broken.yml").write_text("first: true\n---\non: [\n")
            self.assertIn("Error", check_sources(root, b"broken.yml\0")[0])
