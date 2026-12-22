"""Tests for the lightweight local development helper."""

from __future__ import annotations

import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import dev_local


class DevLocalTests(unittest.TestCase):
    def test_split_z_drops_empty_entries(self) -> None:
        self.assertEqual(dev_local.split_z("a\0b\0\0"), {"a", "b"})

    def test_syntax_error_reports_invalid_python_and_json(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bad_python = root / "bad.py"
            bad_python.write_text("def broken(:\n", encoding="utf-8")
            bad_json = root / "bad.json"
            bad_json.write_text('{"missing": }', encoding="utf-8")
            good = root / "good.py"
            good.write_text("value = 1\n", encoding="utf-8")
            with patch.object(dev_local, "ROOT", root):
                self.assertIn("SyntaxError", dev_local.syntax_error(bad_python) or "")
                self.assertIn("JSONDecodeError", dev_local.syntax_error(bad_json) or "")
                self.assertIsNone(dev_local.syntax_error(good))

    @unittest.skipUnless(importlib.util.find_spec("yaml"), "PyYAML is optional locally")
    def test_syntax_error_reports_invalid_yaml(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bad = root / "bad.yml"
            bad.write_text("on: [\n", encoding="utf-8")
            with patch.object(dev_local, "ROOT", root):
                self.assertIn("Error", dev_local.syntax_error(bad) or "")

    def test_trailing_whitespace_lists_file_lines(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            target = root / "note.md"
            target.write_text("clean\ntrailing \n", encoding="utf-8")
            with patch.object(dev_local, "ROOT", root):
                self.assertEqual(dev_local.trailing_whitespace(target), ["note.md:2"])

    def test_changed_files_include_modified_and_untracked_files(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with patch.object(dev_local, "ROOT", root):
                dev_local.git("init", "-q")
                dev_local.git("config", "user.name", "Test")
                dev_local.git("config", "user.email", "test@example.com")
                tracked = root / "tracked.txt"
                tracked.write_text("before\n", encoding="utf-8")
                dev_local.git("add", "tracked.txt")
                dev_local.git("commit", "-q", "-m", "initial")
                dev_local.git("branch", "-M", "main")
                tracked.write_text("after\n", encoding="utf-8")
                (root / "new.txt").write_text("new\n", encoding="utf-8")
                self.assertEqual(dev_local.changed_files(None), {"tracked.txt", "new.txt"})
                self.assertEqual(dev_local.resolve_base(None), "main")


if __name__ == "__main__":
    unittest.main()
