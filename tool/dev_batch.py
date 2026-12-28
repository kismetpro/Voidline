"""Build a read-only Actions index for the commits in a development batch."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
from collections import defaultdict
from pathlib import Path
from urllib.parse import urlencode

# Limit metadata requests even when a branch has many reruns or concurrent failures.
MAX_PAGES = 5
MAX_FAILED_RUNS = 20
FAILURES = {"failure", "timed_out", "action_required", "startup_failure"}


def workflow_name(name: str) -> str:
    # Dev and Batch regression run titles append the branch, event and SHA.
    return name.partition(" · ")[0]


def api(endpoint: str) -> dict:
    gh = shutil.which("gh")
    if not gh:
        raise RuntimeError("GitHub CLI unavailable")
    response = subprocess.run(  # noqa: S603
        [gh, "api", endpoint], capture_output=True, check=True, timeout=30
    )
    return json.loads(response.stdout)


def history(repository: str, branch: str, commits: list[str]) -> tuple[list[dict], bool]:
    """Keep only runs for this repository, branch and source history."""
    relevant = set(commits)
    runs = {}
    for page in range(1, MAX_PAGES + 1):
        query = urlencode({"branch": branch, "per_page": 100, "page": page})
        records = api(f"repos/{repository}/actions/runs?{query}")["workflow_runs"]
        for run in records:
            if (
                run["head_branch"] == branch
                and run["head_sha"] in relevant
                and (run.get("head_repository") or {}).get("full_name") == repository
                and run["event"] in {"push", "pull_request", "workflow_dispatch"}
            ):
                runs[run["id"]] = {
                    "id": run["id"],
                    "attempt": run["run_attempt"],
                    "sha": run["head_sha"],
                    "workflow": workflow_name(run["name"] or run["path"]),
                    "event": run["event"],
                    "status": run["conclusion"] or run["status"],
                }
        if len(records) < 100:
            return list(runs.values()), False
    return list(runs.values()), True


def job_details(repository: str, run: dict) -> list[dict]:
    endpoint = f"repos/{repository}/actions/runs/{run['id']}/jobs?filter=latest&per_page=100"
    result = api(endpoint)
    return [
        {
            "id": job["id"],
            "name": job["name"],
            "status": job["conclusion"] or job["status"],
            "failed_steps": [
                step["name"] for step in job.get("steps", []) if step["conclusion"] in FAILURES
            ],
        }
        for job in result["jobs"]
        if not job["name"].endswith("Batch history")
    ]


def collect(commits: list[str]) -> dict:
    repository = os.environ["GITHUB_REPOSITORY"]
    branch = os.environ["BRANCH"]
    base = os.environ.get("BASE", "unknown")
    source = os.environ["SOURCE"]
    current = int(os.environ["GITHUB_RUN_ID"])
    if source not in commits:
        commits.append(source)
    warnings = []
    try:
        runs, limited = history(repository, branch, commits)
        if limited:
            warnings.append("Showing at most 500 recent branch runs.")
    except (OSError, subprocess.SubprocessError, ValueError, KeyError):
        warnings.append("Run history unavailable. Check Actions directly.")
        runs = []
    # This job is still running. Show its dependencies without claiming a final conclusion.
    runs = [run for run in runs if run["id"] != current]
    runs.append(
        {
            "id": current,
            "attempt": int(os.environ["GITHUB_RUN_ATTEMPT"]),
            "sha": source,
            "workflow": workflow_name(os.environ.get("GITHUB_WORKFLOW", "Dev")),
            "event": os.environ["GITHUB_EVENT_NAME"],
            "status": "snapshot",
        }
    )
    failed = [run for run in runs if run["status"] in FAILURES]
    failed.sort(key=lambda run: run["id"], reverse=True)
    if len(failed) > MAX_FAILED_RUNS:
        warnings.append(f"Step details cover only the {MAX_FAILED_RUNS} latest failed runs.")
    for run in [runs[-1], *failed[:MAX_FAILED_RUNS]]:
        try:
            run["jobs"] = job_details(repository, run)
        except (OSError, subprocess.SubprocessError, ValueError, KeyError):
            warnings.append(f"Job metadata unavailable for run {run['id']}.")
    order = {commit: index for index, commit in enumerate(commits)}
    return {
        "repository": repository,
        "branch": branch,
        "base": base,
        "source": source,
        "tested": os.environ["GITHUB_SHA"],
        "commits": commits,
        "runs": sorted(runs, key=lambda run: (order[run["sha"]], run["id"])),
        "current_jobs": {
            key: value["result"] for key, value in json.loads(os.environ["DEV_JOBS"]).items()
        },
        "warnings": warnings,
    }


def label(value: str) -> str:
    # Job and step names are source-controlled. Keep them inside their table cells.
    return re.sub(r"[^\w .·/()+:-]", " ", value)[:140]


def render(report: dict, root: str) -> str:
    by_commit = defaultdict(list)
    failures = defaultdict(list)
    for run in report["runs"]:
        sha = run["sha"]
        url = f"{root}/actions/runs/{run['id']}"
        name = f"{label(run['workflow'])} {run['event']} #{run['attempt']}"
        by_commit[sha].append(f"[{name}]({url}) {label(run['status'])}")
        for job in run.get("jobs", []):
            if job["status"] not in FAILURES:
                continue
            for step in job["failed_steps"] or ["No failed step recorded"]:
                key = (run["workflow"], job["name"], step)
                failures[key].append(
                    {
                        "sha": sha,
                        "url": f"{url}/job/{job['id']}",
                    }
                )

    failure_groups = []
    order = {commit: index for index, commit in enumerate(report["commits"])}
    for key, occurrences in failures.items():
        occurrences.sort(key=lambda item: order.get(item["sha"], len(order)))
        failure_groups.append(
            {
                "workflow": key[0],
                "job": key[1],
                "step": key[2],
                "first_sha": occurrences[0]["sha"],
                "last_sha": occurrences[-1]["sha"],
                "count": len(occurrences),
                "occurrences": occurrences,
            }
        )

    lines = [
        "## Batch history",
        f"Base `{report['base']}` · Source `{report['source']}` · Tested `{report['tested']}`",
        "",
        "Snapshot of this run before report upload",
        "",
        " · ".join(f"{label(key)} **{status}**" for key, status in report["current_jobs"].items()),
        "",
        *[f"- {warning}" for warning in report["warnings"]],
        "",
        "### Failed steps in commit order",
        "",
    ]
    if failures:
        lines.extend(
            [
                "| Workflow / job / step | First seen | Occurrences | Job links |",
                "| --- | --- | ---: | --- |",
            ]
        )
        for group in failure_groups:
            links = ", ".join(
                f"[{item['sha'][:10]}]({item['url']})" for item in group["occurrences"]
            )
            lines.append(
                f"| {' / '.join(map(label, (group['workflow'], group['job'], group['step'])))} "
                f"| `{group['first_sha'][:10]}` | {group['count']} | {links} |"
            )
    else:
        lines.append("No failed steps in the available job metadata.")
    lines.extend(["", "### Runs", "", "| Commit | Checks and artifacts |", "| --- | --- |"])
    for sha in report["commits"]:
        checks = " · ".join(by_commit[sha]) or "No matching run found"
        lines.append(f"| [{sha[:10]}]({root}/commit/{sha}) | {checks} |")
    report["failure_groups"] = failure_groups
    return "\n".join(lines) + "\n"


def main() -> None:
    temp = Path(os.environ["RUNNER_TEMP"])
    commits = (temp / "batch-commits").read_text().splitlines()
    report = collect(commits)
    root = f"{os.environ['GITHUB_SERVER_URL']}/{report['repository']}"
    markdown = render(report, root)
    output = temp / "batch-report"
    output.mkdir(exist_ok=True)
    (output / "history.json").write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    (output / "history.md").write_text(markdown)
    if len(markdown.encode()) > 900_000:
        markdown = "Large batch. See history.md and history.json in the run artifacts.\n"
    Path(os.environ["GITHUB_STEP_SUMMARY"]).write_text(markdown)


if __name__ == "__main__":
    main()
