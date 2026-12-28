"""Offline fixtures for batch history and failure grouping on Actions."""

import os
import unittest
from unittest.mock import patch

import dev_batch

REPO = "example/project"
BRANCH = "batch/desktop"
FIRST = "a" * 40
LAST = "b" * 40
ENV = {
    "GITHUB_REPOSITORY": REPO,
    "BRANCH": BRANCH,
    "BASE": "main-base",
    "SOURCE": LAST,
    "GITHUB_SHA": "c" * 40,
    "GITHUB_RUN_ID": "11",
    "GITHUB_RUN_ATTEMPT": "2",
    "GITHUB_WORKFLOW": f"Dev · {BRANCH} · pull_request · {LAST}",
    "GITHUB_EVENT_NAME": "pull_request",
    "DEV_JOBS": '{"flutter":{"result":"failure"},"android":{"result":"skipped"}}',
}


def record(number, **updates):
    return {
        "id": number,
        "run_attempt": 1,
        "head_sha": FIRST,
        "head_branch": BRANCH,
        "head_repository": {"full_name": REPO},
        "name": f"Dev · {BRANCH} · push · {FIRST}",
        "event": "push",
        "conclusion": "failure",
        "status": "completed",
        **updates,
    }


@patch.dict(os.environ, ENV)
class BatchHistoryTests(unittest.TestCase):
    def test_branch_repository_and_ancestry_filter(self):
        records = [
            record(1, head_sha="d" * 40),
            record(2, head_branch="other"),
            record(3, head_repository={"full_name": "other/fork"}),
            record(4, head_repository=None),
            record(5, event="schedule"),
            record(6, conclusion="cancelled"),
            record(7, conclusion=None, status="queued"),
        ]
        with patch.object(dev_batch, "api", return_value={"workflow_runs": records}) as mock:
            runs, limited = dev_batch.history(REPO, BRANCH, [FIRST])
        self.assertIn("branch=batch%2Fdesktop", mock.call_args.args[0])
        self.assertFalse(limited)
        self.assertEqual([run["status"] for run in runs], ["cancelled", "queued"])

    def test_group_repeated_failures_and_keep_tested_sha_separate(self):
        history = {"workflow_runs": [record(11, head_sha=LAST), record(9)]}
        job = {
            "id": 123,
            "name": "Flutter | widgets",
            "conclusion": "failure",
            "steps": [{"name": "Test widgets", "conclusion": "failure"}],
        }
        with patch.object(
            dev_batch, "api", side_effect=[history, {"jobs": [job]}, {"jobs": [job]}]
        ):
            report = dev_batch.collect([FIRST, LAST])
        self.assertEqual([run["id"] for run in report["runs"]], [9, 11])
        self.assertEqual(report["runs"][-1]["status"], "snapshot")
        self.assertEqual(report["runs"][-1]["attempt"], 2)
        self.assertEqual(report["tested"], ENV["GITHUB_SHA"])
        self.assertEqual(report["source"], LAST)
        self.assertEqual(report["base"], "main-base")
        self.assertEqual(report["current_jobs"]["android"], "skipped")
        markdown = dev_batch.render(report, "https://github.com/example/project")
        self.assertEqual(markdown.count("Test widgets"), 1)
        self.assertIn("| First seen | Occurrences | Job links |", markdown)
        self.assertEqual(report["failure_groups"][0]["workflow"], "Dev")
        self.assertEqual(report["failure_groups"][0]["first_sha"], FIRST)
        self.assertEqual(report["failure_groups"][0]["count"], 2)
        self.assertNotIn("Flutter | widgets", markdown)
        self.assertLess(markdown.index("/runs/9/job/123"), markdown.index("/runs/11/job/123"))

    def test_missing_history_does_not_turn_into_success(self):
        with patch.object(dev_batch, "api", side_effect=OSError):
            report = dev_batch.collect([FIRST])
        self.assertEqual(len(report["warnings"]), 2)
        self.assertEqual(report["commits"], [FIRST, LAST])
        self.assertEqual(report["base"], "main-base")
        self.assertEqual(report["current_jobs"]["flutter"], "failure")
        markdown = dev_batch.render(report, "https://github.com/example/project")
        self.assertIn("No matching run found", markdown)
        self.assertNotIn("success", markdown)
