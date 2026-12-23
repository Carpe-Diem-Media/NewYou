"""Exercise the actual inline source-only workflow against local synthetic GitHub records."""
from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
import textwrap
import unittest
from copy import deepcopy
from pathlib import Path
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = (ROOT / ".github/workflows/draft-source.yml").read_text()
HEAD = "1" * 40
TREE = "2" * 40
RUN = "71"
ATTEMPT = "2"


def run_block(step):
    start = WORKFLOW.index("name: " + step + "\n")
    block = WORKFLOW[start:].split("        run: |\n", 1)[1]
    return textwrap.dedent("\n".join(re.match(r"((?: {10}[^\n]*\n|\n)+)", block)[0].splitlines()))


class DraftSourceWorkflowTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.temp = Path(tmp.name)
        self.repo = {"id": 88, "full_name": "example/NewYou"}
        self.source = "lab/fp003-fixture"
        self.pr = {"number": 7, "id": 700, "state": "open", "draft": True,
                   "base": {"repo": self.repo, "ref": "main", "sha": "3" * 40},
                   "head": {"repo": self.repo, "ref": self.source, "sha": HEAD}}
        self.current = deepcopy(self.pr)
        self.ref = {"ref": "refs/heads/" + self.source, "object": {"type": "commit", "sha": HEAD}}
        self.env = {"GITHUB_EVENT_PATH": str(self.temp / "event.json"),
                    "GITHUB_REPOSITORY": self.repo["full_name"], "GITHUB_REPOSITORY_ID": "88",
                    "GITHUB_RUN_ID": RUN, "GITHUB_RUN_ATTEMPT": ATTEMPT,
                    "RUNNER_TEMP": str(self.temp), "GITHUB_OUTPUT": str(self.temp / "output")}

    def snapshot(self):
        paths = {"pulls/7": self.current, "git/ref/heads/" + self.source: self.ref,
                 "git/commits/" + HEAD: {"sha": HEAD, "tree": {"sha": TREE}}}
        prefix = "repos/" + self.repo["full_name"] + "/"

        def api(argv):
            self.assertEqual(argv[:2], ["gh", "api"])
            self.assertTrue(argv[2].startswith(prefix))
            return json.dumps(paths[argv[2].removeprefix(prefix)]).encode()

        Path(self.env["GITHUB_EVENT_PATH"]).write_text(json.dumps(
            {"number": 7, "repository": self.repo, "pull_request": self.pr}))
        source = run_block("Read current named source and PR target").split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
        with patch.dict(os.environ, self.env, clear=True), patch.object(subprocess, "check_output", api):
            exec(compile(source, "<draft source snapshot>", "exec"), {})
        return json.loads((self.temp / "draft-source.json").read_text())

    def finish(self, start="71/2", source="71/2"):
        env = {**os.environ, **self.env, "START_RUN": start, "SOURCE_RUN": source,
               "FIRST_TREE": TREE, "FINAL_TREE": TREE}
        return subprocess.run(["bash", "-c", run_block("Record exactly the checks that succeeded")],
                              env=env, cwd=self.temp, capture_output=True).returncode

    def test_main_and_stacked_targets_bind_only_exact_source_not_merge_or_advertised_base(self):
        for target in ("main", "lab/fp003-parent"):
            with self.subTest(target=target):
                self.pr["base"]["ref"] = self.current["base"]["ref"] = target
                self.current["base"]["sha"] = "4" * 40  # Base-only progress is not source proof.
                receipt = self.snapshot()
                self.assertEqual((HEAD, TREE, target, "draft-source-only", RUN, ATTEMPT),
                                 tuple(receipt[k] for k in ("head_sha", "tree_sha", "target_ref",
                                                           "mode", "run_id", "run_attempt")))
                self.assertNotIn("merge_sha", receipt)
                self.assertNotIn("checks", receipt)
                self.assertEqual(self.finish(), 0)
                final = json.loads((self.temp / "draft-source.json").read_text())
                self.assertEqual(final["checks"], {"source_checkout_tree": "passed", "foundation_routing_units": 2})

    def test_moved_named_head_or_retargeted_pr_leave_no_receipt(self):
        self.ref["object"]["sha"] = "5" * 40
        with self.assertRaisesRegex(SystemExit, "named source"):
            self.snapshot()
        self.ref["object"]["sha"] = HEAD
        self.current["base"]["ref"] = "lab/new-target"
        with self.assertRaisesRegex(SystemExit, "branch changed"):
            self.snapshot()
        self.assertFalse((self.temp / "draft-source.json").exists())

    def test_no_passing_receipt_from_prior_attempt_source_or_prior_run_start(self):
        self.snapshot()
        self.assertNotEqual(self.finish(source="71/1"), 0)
        self.assertNotEqual(self.finish(start="70/2"), 0)
        self.assertNotIn("checks", json.loads((self.temp / "draft-source.json").read_text()))

    def test_workflow_keeps_distinct_event_jobs_receipt_and_credential_boundaries(self):
        self.assertIn("\non:\n  pull_request:\n", WORKFLOW)
        self.assertNotIn("pull_request_target:", WORKFLOW)
        self.assertNotIn("workflow_call:", WORKFLOW)
        self.assertNotIn("secrets.", WORKFLOW)
        self.assertNotIn(": write", WORKFLOW)
        self.assertNotRegex(WORKFLOW, r"(?m)^\s+name: (Foundation Integrity|Foundation Smoke|Application CI)$")
        begin, rest = WORKFLOW.split("\n  source:", 1)
        source, finish = rest.split("\n  receipt:", 1)
        self.assertIn("      - &snapshot", begin)
        self.assertIn("      - *snapshot", finish)
        self.assertNotIn("checkout@", begin + finish)
        self.assertNotIn("GH_TOKEN", source)
        self.assertIn("ref: ${{ github.event.pull_request.head.sha }}", source)
        self.assertIn("persist-credentials: false", source)
        self.assertIn("result.testsRun != 2 or result.skipped", source)
        self.assertIn("needs: [start, source]", finish)
        self.assertIn("name: draft-source-only-${{ github.event.pull_request.number }}-"
                      "${{ github.event.pull_request.head.sha }}-${{ github.run_id }}-${{ github.run_attempt }}",
                      finish)


if __name__ == "__main__":
    unittest.main()
