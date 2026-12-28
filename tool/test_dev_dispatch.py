"""Run the cloud helper with offline Git and GitHub CLI fixtures on Actions."""

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "tool/cloud.sh"


@unittest.skipUnless(shutil.which("bash") and os.name == "posix", "Bash on a Unix runner")
class CloudDispatchTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.cli(
            "git",
            """case "$1" in
              branch) echo ci/test ;;
              remote) echo git@github.com:example/project.git ;;
              rev-parse) echo "$COMMIT" ;;
              status) echo "$DIRTY" ;;
              ls-remote) printf '%s\\trefs/heads/ci/test\\n' "$REMOTE" ;;
              *) exit 2 ;;
            esac""",
        )
        self.cli(
            "gh",
            """echo "$*" >> calls
            case "$1 $2" in
              "workflow run") echo https://github.com/example/project/actions/runs/123 ;;
              "run view") printf '%s\\tci/test\\tworkflow_dispatch\\n' "$RUN_SHA" ;;
              "run list"|"run watch") exit 0 ;;
              *) exit 2 ;;
            esac""",
        )

    def cli(self, name, body):
        path = self.root / name
        path.write_text("#!/bin/sh\nset -eu\n" + body + "\n")
        path.chmod(0o755)

    def invoke(self, *args, **overrides):
        env = dict(os.environ)
        env.update(PATH=f"{self.root}:{env['PATH']}", DIRTY="", COMMIT="a", REMOTE="a", RUN_SHA="a")
        env.update(overrides)
        result = subprocess.run(  # noqa: S603
            [shutil.which("bash"), SCRIPT, *args],
            cwd=self.root,
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        calls = self.root / "calls"
        return result, calls.read_text() if calls.exists() else ""

    def test_only_follow_the_returned_run_on_origin(self):
        result, calls = self.invoke("dev", "tooling=true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(
            "workflow run dev.yml -R example/project --ref ci/test -f tooling=true", calls
        )
        self.assertIn("run view 123 -R example/project", calls)
        self.assertIn("run watch 123 -R example/project", calls)
        self.assertNotIn("run list", calls)

    def test_no_dispatch_for_dirty_tree_or_unpushed_head(self):
        for state in ({"DIRTY": " M tracked"}, {"REMOTE": "b"}):
            result, calls = self.invoke("ci", **state)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(calls, "")

    def test_reject_a_branch_that_moved_during_dispatch(self):
        result, calls = self.invoke("build", RUN_SHA="b")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unexpected run", result.stderr)
        self.assertNotIn("run watch", calls)

    def test_status_reads_only_this_committed_revision(self):
        result, calls = self.invoke("status", DIRTY=" M tracked")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("run list -R example/project --branch ci/test --commit a ", calls)
        self.assertNotIn("workflow run", calls)
