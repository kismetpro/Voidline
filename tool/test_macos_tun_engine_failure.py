import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import macos_tun_engine_failure


class EngineFailureTests(unittest.TestCase):
    def test_only_the_scoped_synthetic_engine_log_is_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory)
            for path, stage in [
                ("engine-state/config.json.voidline-data", "runtime"),
                ("engine-state", "unrelated"),
                ("live-warp/config.json.voidline-data", "live"),
            ]:
                log = fixture / path / "logs/engine.jsonl"
                log.parent.mkdir(parents=True)
                fields = {"stage": stage, "detail": "discarded"}
                log.write_text(json.dumps({"fields": fields}), encoding="utf-8")

            output = io.StringIO()
            with patch.object(Path, "home", return_value=fixture), patch("time.sleep"):
                with redirect_stdout(output):
                    macos_tun_engine_failure.report(fixture, fixture / "voidline-engine")
            self.assertEqual(
                output.getvalue().splitlines(),
                ["{'stage': 'runtime'}", "macOS did not publish an Engine crash report"],
            )
