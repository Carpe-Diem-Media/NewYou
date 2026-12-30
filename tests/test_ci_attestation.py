from __future__ import annotations

import copy
import unittest

from tools.ci_attestation import AttestationError, verify_candidate, verify_result


def evidence():
    return {
        "pr": 42,
        "head": "a" * 40,
        "base": "b" * 40,
        "candidate": "c" * 40,
        "tree": "d" * 40,
        "candidate_parents": ["b" * 40, "a" * 40],
        "current_head": "a" * 40,
        "current_base": "b" * 40,
        "premerge_main": "b" * 40,
        "run_head": "a" * 40,
        "run_event": "pull_request",
        "run_pr": 42,
        "required_check": {"id": 12, "name": "Foundation Integrity", "status": "completed", "conclusion": "success"},
        "checkout_shas": ["c" * 40, "c" * 40],
        "trust_mode": "private-procedural",
        "repository": {"id": 1332946467, "full_name": "Carpe-Diem-Media/NewYou", "private": True,
                       "visibility": "private", "default_branch": "main"},
        "branch": {"name": "main", "protected": False},
        "reviewed_head": "a" * 40,
    }


class CandidateAttestationTest(unittest.TestCase):
    def test_application_proof_jobs_are_required_if_application_ci_ran(self):
        data = evidence()
        names = ['Discover application tests', 'Static application checks',
                 'DEV environment exclusion', 'PROD environment exclusion', 'Integrated workload proof', 'Studio committed-state proof', 'Paystack fast proof',
                 'Paystack worker recovery', 'Paystack PostgreSQL recovery', 'Paystack unexpected Repo recovery',
                 *(f'Test shard {n}' for n in range(1, 9)), 'Verify application coverage']
        jobs = [dict(name='Application CI / ' + name, status='completed', conclusion='success')
                for name in names]
        data['jobs'] = jobs
        verify_candidate(data)
        for name in names:
            with self.subTest(missing=name), self.assertRaises(AttestationError):
                verify_candidate(dict(data, jobs=[j for j in jobs if j['name'] != 'Application CI / ' + name]))
        for status in ('failure', 'skipped', 'cancelled'):
            changed = copy.deepcopy(jobs)
            changed[2]['conclusion'] = status
            with self.subTest(status=status), self.assertRaises(AttestationError):
                verify_candidate(dict(data, jobs=changed))

    def test_review_record_requires_independent_review_reference_and_exact_head(self):
        from tools.ci_attestation import validate_review_record
        record = {"reviewed_head": "a" * 40, "reviewer": "reviewer",
                  "review_reference": "https://example.test/review/42",
                  "diff_sha256": "b" * 64}
        validate_review_record(record, "a" * 40)
        for change in ({"reviewed_head": "e" * 40}, {"reviewer": ""},
                       {"review_reference": ""}, {"diff_sha256": "bad"}):
            with self.subTest(change=change), self.assertRaises(AttestationError):
                validate_review_record(dict(record, **change), "a" * 40)

    def test_current_candidate_passes(self):
        verify_candidate(evidence())

    def test_stale_or_missing_evidence_fails_closed(self):
        for key, value in [
            ("current_head", "e" * 40), ("current_base", "e" * 40),
            ("premerge_main", "e" * 40), ("run_head", "e" * 40), ("run_event", "push"),
            ("run_pr", 41), ("reviewed_head", "e" * 40),
            ("candidate_parents", ["b" * 40, "e" * 40]),
            ("checkout_shas", ["c" * 40, "e" * 40]), ("checkout_shas", []),
            ("trust_mode", None), ("repository", {}), ("branch", {}), ("required_check", None),
        ]:
            with self.subTest(key=key, value=value):
                data = evidence()
                data[key] = value
                with self.assertRaises(AttestationError):
                    verify_candidate(data)

    def test_skipped_failed_and_pending_required_checks_fail(self):
        for conclusion in ["skipped", "failure", "neutral", None]:
            data = evidence()
            data["required_check"]["conclusion"] = conclusion
            with self.subTest(conclusion=conclusion), self.assertRaises(AttestationError):
                verify_candidate(data)

    def test_resulting_main_requires_merge_parents_exact_tree_and_no_drift(self):
        data = evidence()
        result = {"method": "merge", "merge_sha": "f" * 40, "main": "f" * 40,
                  "parents": [data["base"], data["head"]], "tree": data["tree"]}
        verify_result(data, result)
        for key, value in [("method", "squash"), ("method", "rebase"), ("method", "unknown"),
                           ("main", "e" * 40), ("tree", "e" * 40),
                           ("parents", [data["base"]]), ("merge_sha", None)]:
            changed = copy.deepcopy(result)
            changed[key] = value
            with self.subTest(key=key, value=value), self.assertRaises(AttestationError):
                verify_result(data, changed)


RUNNER_TIME = "2026-11-25T06:19:13.6410352Z"
SHA = "c" * 40
GIT_EXECUTABLES = ("/usr/bin/git", "/usr/local/bin/git")
CARRIAGE_RETURN = "\r"


def runner_line(message):
    return f"{RUNNER_TIME} {message}"


def exported_line(message, job="job", step="step"):
    return f"{job}\t{step}\t{RUNNER_TIME} {message}"


def checkout_cases(git):
    """Return {case: (log, expected SHA or None)} for one checkout executable, in both log formats."""
    command = f"[command]{git} log -1 --format=%H"
    cr = CARRIAGE_RETURN
    cases = {}
    for name, line in (("raw", runner_line), ("exported", exported_line)):
        command_line = line(command)
        sha_line = line(SHA)
        cases.update({
            f"{name} valid record": (f"{command_line}\n{sha_line}\n", SHA),
            f"{name} valid record without trailing newline": (f"{command_line}\n{sha_line}", SHA),
            f"{name} harmless carriage-return progress": (
                f"{line('fetching 10%' + cr)}\n{command_line}\n{sha_line}\n{line('done' + cr)}\n", SHA),
            f"{name} SHA-shaped line after the record is outside it": (
                f"{command_line}\n{sha_line}\n{line('d' * 40)}\n", SHA),
            f"{name} command without SHA": (f"{command_line}\n", None),
            f"{name} SHA without command": (f"{sha_line}\n", None),
            f"{name} unrelated line between command and SHA": (
                f"{command_line}\n{line('noise')}\n{sha_line}\n", None),
            f"{name} truncated SHA": (f"{command_line}\n{line(SHA[:39])}\n", None),
            f"{name} short SHA": (f"{command_line}\n{line(SHA[:7])}\n", None),
            f"{name} uppercase SHA": (f"{command_line}\n{line(SHA.upper())}\n", None),
            f"{name} non-hex SHA": (f"{command_line}\n{line('g' * 40)}\n", None),
            f"{name} SHA with trailing text": (f"{command_line}\n{line(SHA + ' extra')}\n", None),
            f"{name} SHA with leading text": (f"{command_line}\n{line('sha ' + SHA)}\n", None),
            f"{name} two SHAs on one line": (f"{command_line}\n{line(SHA + ' ' + 'd' * 40)}\n", None),
            f"{name} SHA terminated by carriage return": (f"{command_line}\n{line(SHA + cr)}\n", None),
            f"{name} command terminated by carriage return": (f"{line(command + cr)}\n{sha_line}\n", None),
            f"{name} duplicate command with the same SHA": (
                f"{command_line}\n{sha_line}\n{command_line}\n{sha_line}\n", None),
            f"{name} duplicate command with a conflicting SHA": (
                f"{command_line}\n{sha_line}\n{command_line}\n{line('d' * 40)}\n", None),
            f"{name} duplicate command with a malformed SHA": (
                f"{command_line}\n{sha_line}\n{command_line}\n{line(SHA[:7])}\n", None),
            f"{name} duplicate command with a carriage-return boundary": (
                f"{command_line}\n{sha_line}\n{line(command + cr)}\n{sha_line}\n", None),
            f"{name} command with suffix spoof": (f"{line(command + '.bak')}\n{sha_line}\n", None),
            f"{name} command with extra argument": (f"{line(command + ' --no-walk')}\n{sha_line}\n", None),
            f"{name} command with path prefix spoof": (
                f"{line('[command]/opt' + git + ' log -1 --format=%H')}\n{sha_line}\n", None),
            f"{name} unsupported executable": (
                f"{line('[command]/usr/sbin/git log -1 --format=%H')}\n{sha_line}\n", None),
            f"{name} command inside another message": (f"{line('echo ' + command)}\n{sha_line}\n", None),
            f"{name} command without record prefix": (f"{command}\n{sha_line}\n", None),
            f"{name} carriage return forging a command": (
                f"{line('harmless' + cr + command)}\n{sha_line}\n", None),
            f"{name} carriage return forging a second SHA": (
                f"{command_line}\n{sha_line}{cr}{sha_line}\n", None),
        })
    cases.update({
        "raw command with exported SHA": (f"{runner_line(command)}\n{exported_line(SHA)}\n", None),
        "exported command with raw SHA": (f"{exported_line(command)}\n{runner_line(SHA)}\n", None),
        "exported job differs": (
            f"{exported_line(command, job='build')}\n{exported_line(SHA, job='test')}\n", None),
        "exported step differs": (
            f"{exported_line(command, step='checkout')}\n{exported_line(SHA, step='setup')}\n", None),
        "exported command without timestamp": (f"job\tstep\t{command}\n{exported_line(SHA)}\n", None),
        "exported timestamp is not a runner timestamp": (
            f"job\tstep\ttime {command}\njob\tstep\ttime {SHA}\n", None),
        "exported empty job": (f"{exported_line(command, job='')}\n{exported_line(SHA, job='')}\n", None),
        "exported empty step": (f"{exported_line(command, step='')}\n{exported_line(SHA, step='')}\n", None),
        "exported carriage return in job": (
            f"{exported_line(command, job='bu' + cr + 'ild')}\n{exported_line(SHA, job='bu' + cr + 'ild')}\n", None),
        "exported carriage return in step": (
            f"{exported_line(command, step='check' + cr + 'out')}\n"
            f"{exported_line(SHA, step='check' + cr + 'out')}\n", None),
        "exported carriage return in SHA metadata": (
            f"{exported_line(command)}\n{exported_line(SHA, step='set' + cr + 'up')}\n", None),
        "exported job and step with spaces": (
            f"{exported_line(command, job='Foundation Smoke', step='Run actions/checkout')}\n"
            f"{exported_line(SHA, job='Foundation Smoke', step='Run actions/checkout')}\n", SHA),
    })
    return cases


class CheckoutLogTest(unittest.TestCase):
    def test_extracts_only_a_complete_checkout_record(self):
        from tools.ci_attestation import checkout_from_log
        sha = "c" * 40
        log = f"job\tstep\t{RUNNER_TIME} [command]/usr/bin/git log -1 --format=%H\njob\tstep\t{RUNNER_TIME} {sha}\n"
        self.assertEqual(sha, checkout_from_log(log))
        for invalid in ["", sha, log + log, log.replace(sha, sha[:7])]:
            with self.subTest(log=invalid), self.assertRaises(AttestationError):
                checkout_from_log(invalid)

    def test_accepts_each_observed_checkout_git_executable_in_both_log_formats(self):
        from tools.ci_attestation import checkout_from_log
        sha = "c" * 40
        for git in ("/usr/bin/git", "/usr/local/bin/git"):
            command = f"[command]{git} log -1 --format=%H"
            runner = f"2026-11-25T06:19:13.6410352Z {command}\n2026-11-25T06:19:13.6410550Z {sha}\n"
            exported = f"job\tstep\t{RUNNER_TIME} {command}\njob\tstep\t{RUNNER_TIME} {sha}\n"
            for log in (runner, exported):
                with self.subTest(git=git, log=log):
                    self.assertEqual(sha, checkout_from_log(log))

    def test_ignores_other_git_commands_in_the_checkout_log(self):
        from tools.ci_attestation import checkout_from_log
        sha = "c" * 40
        log = (f"2026-11-25T06:19:13.6410352Z [command]/usr/local/bin/git rev-parse --verify --quiet {sha}^{{object}}\n"
               f"2026-11-25T06:19:13.6410550Z {sha}\n"
               f"2026-11-25T06:19:13.6410650Z [command]/usr/local/bin/git log -1 --format=%H\n"
               f"2026-11-25T06:19:13.6410650Z {sha}\n")
        self.assertEqual(sha, checkout_from_log(log))

    def test_rejects_missing_malformed_duplicate_conflicting_and_spoofed_checkout_evidence(self):
        from tools.ci_attestation import checkout_from_log
        sha = "c" * 40
        command = "[command]/usr/bin/git log -1 --format=%H"
        local = "[command]/usr/local/bin/git log -1 --format=%H"

        def record(message, result):
            return f"2026-11-25T06:19:13.6410352Z {message}\n2026-11-25T06:19:13.6410550Z {result}\n"

        self.assertEqual(sha, checkout_from_log(record(command, sha)))
        invalid = {
            "no checkout command": record("echo done", sha),
            "command without SHA": f"2026-11-25T06:19:13.6410352Z {command}\n",
            "unrelated line between command and SHA": (
                f"2026-11-25T06:19:13.6410352Z {command}\n"
                f"2026-11-25T06:19:13.6410352Z noise\n"
                f"2026-11-25T06:19:13.6410550Z {sha}\n"),
            "SHA without runner prefix": f"2026-11-25T06:19:13.6410352Z {command}\n{sha}\n",
            "truncated SHA": record(command, sha[:39]),
            "uppercase SHA": record(command, sha.upper()),
            "SHA with trailing text": record(command, f"{sha} extra"),
            "SHA with leading text": record(command, f"sha {sha}"),
            "SHA terminated by carriage return": (
                f"2026-11-25T06:19:13.6410352Z {command}\n"
                f"2026-11-25T06:19:13.6410550Z {sha}\r\n"),
            "duplicate command with the same SHA": record(command, sha) + record(command, sha),
            "duplicate command with a malformed SHA": record(command, sha) + record(command, sha[:7]),
            "conflicting SHAs": record(command, sha) + record(command, "d" * 40),
            "conflicting git executables": record(command, sha) + record(local, sha),
            "command inside another message": record(f"echo {command}", sha),
            "command with suffix": record(f"{command}.bak", sha),
            "command with extra argument": record(f"{command} --no-walk", sha),
            "unknown git executable": record("[command]/usr/sbin/git log -1 --format=%H", sha),
            "path with prefix": record("[command]/opt/usr/bin/git log -1 --format=%H", sha),
            "command without runner prefix": f"{command}\n{sha}\n",
            "carriage return forging a record": (
                f"2026-11-25T06:19:13.6410352Z harmless\r"
                f"2026-11-25T06:19:13.6410352Z {command}\n"
                f"2026-11-25T06:19:13.6410550Z {sha}\n"),
        }
        for name, log in invalid.items():
            with self.subTest(case=name), self.assertRaises(AttestationError):
                checkout_from_log(log)

    def test_checkout_record_matrix_through_the_parser(self):
        from tools.ci_attestation import checkout_from_log
        for git in GIT_EXECUTABLES:
            for name, (log, expected) in checkout_cases(git).items():
                with self.subTest(git=git, case=name):
                    if expected is None:
                        with self.assertRaises(AttestationError):
                            checkout_from_log(log)
                    else:
                        self.assertEqual(expected, checkout_from_log(log))


SOURCE_REPO = {"id": 1234, "full_name": "Example/Contributor"}
SOURCE_REF = "draft/example"
SOURCE_IDENTITY = (SOURCE_REPO["id"], SOURCE_REPO["full_name"], SOURCE_REF)


def fixture_head(sha):
    return {"repo": SOURCE_REPO.copy(), "ref": SOURCE_REF, "sha": sha}


def source_ref_fixture(path, head):
    if path == "repos/Example/Contributor":
        return SOURCE_REPO.copy()
    if path == "repos/Example/Contributor/git/ref/heads/draft/example":
        return {"ref": "refs/heads/draft/example", "object": {"type": "commit", "sha": head}}
    return None


class GitHubCollectionTest(unittest.TestCase):
    def setUp(self):
        from unittest.mock import patch
        self.patch = patch
        self.e = evidence()
        self.run = {"id": 100, "path": ".github/workflows/foundation-integrity.yml", "status": "completed",
                    "event": "pull_request", "head_sha": self.e["head"], "run_attempt": 1,
                    "check_suite_id": 77, "pull_requests": [{"number": 42}]}
        self.pr = {"merged": False, "state": "open", "head": fixture_head(self.e["head"]),
                   "base": {"sha": self.e["base"], "ref": "main"},
                   "merge_commit_sha": self.e["candidate"]}
        self.jobs = [{"id": 1, "name": "Route CI lanes", "status": "completed", "conclusion": "success"},
                     {"id": 2, "name": "Foundation Smoke", "status": "completed", "conclusion": "success"},
                     {"id": 12, "name": "Foundation Integrity", "status": "completed", "conclusion": "success"}]
        self.jobs[0]["steps"] = [{"name": "Classify changed paths", "status": "completed", "conclusion": "success"}]
        self.jobs[2]["steps"] = [{"name": "Require Smoke and routed Application CI",
                                 "status": "completed", "conclusion": "success"}]
        self.check = dict(self.e["required_check"], app={"slug": "github-actions"},
                          check_suite={"id": 77}, head_sha=self.e["head"])
        for job in self.jobs:
            job.update(run_id=100, run_attempt=1)
        self.commit = {"sha": self.e["candidate"], "tree": {"sha": self.e["tree"]},
                       "parents": [{"sha": x} for x in self.e["candidate_parents"]]}
        self.repository = self.e["repository"].copy()
        self.branch = self.e["branch"].copy()

    def add_current_pair_witnesses(self):
        self.jobs[0]["steps"] = [{"name": "Bind current named refs to the immutable integration checkout",
                                 "status": "completed", "conclusion": "success"}]
        self.jobs[2]["steps"] = [{"name": "Recheck named refs before reporting a current pair",
                                 "status": "completed", "conclusion": "success"}]

    def api(self, path):
        if source := source_ref_fixture(path, self.e["head"]):
            return source
        if path == "repos/Carpe-Diem-Media/NewYou":
            return self.repository
        if path.endswith("branches/main"):
            return self.branch
        if path.endswith("pulls/42"):
            return self.pr
        if path.endswith("git/ref/heads/main"):
            return {"ref": "refs/heads/main", "object": {"type": "commit", "sha": self.e["base"]}}
        if path.endswith("/commits/refs/pull/42/head"):
            return {"sha": self.e["head"]}
        if path.endswith("/commits/refs/pull/42/merge"):
            return {"sha": self.e["candidate"]}
        if path.endswith("actions/runs/100"):
            return self.run
        if "/workflows/" in path:
            return {"total_count": 1, "workflow_runs": [self.run]}
        if "/attempts/" in path:
            return {"total_count": len(self.jobs), "jobs": self.jobs}
        if path.endswith("check-runs/12"):
            return self.check
        if "/git/commits/" in path:
            return self.commit
        raise AssertionError(path)

    def log(self, *args):
        return (f"job\tstep\t{RUNNER_TIME} [command]/usr/bin/git log -1 --format=%H\n"
                f"job\tstep\t{RUNNER_TIME} {self.e['candidate']}\n")

    def test_private_procedural_mode_requires_explicit_verified_identity(self):
        from tools.ci_attestation import verify_trust_mode
        repo = {"id": 1332946467, "full_name": "Carpe-Diem-Media/NewYou", "private": True,
                "visibility": "private", "default_branch": "main"}
        branch = {"name": "main", "protected": False}
        verify_trust_mode("private-procedural", repo, branch)
        for mode, repository, current_branch in [
            (None, repo, branch), ("unknown", repo, branch),
            ("private-procedural", {}, branch),
            ("private-procedural", dict(repo, full_name="other/repo"), branch),
            ("private-procedural", dict(repo, private=False), branch),
            ("private-procedural", dict(repo, visibility="public"), branch),
            ("private-procedural", repo, {}),
            ("private-procedural", None, branch),
            ("private-procedural", repo, None),
            ("private-procedural", repo, dict(branch, protected=True)),
        ]:
            with self.subTest(mode=mode, repo=repository, branch=current_branch):
                with self.assertRaises(AttestationError):
                    verify_trust_mode(mode, repository, current_branch)

    def test_public_protected_mode_requires_live_applicable_ruleset_and_effective_rules(self):
        from tools.ci_attestation import verify_trust_mode
        repo = {"id": 1332946467, "full_name": "Carpe-Diem-Media/NewYou", "private": False,
                "visibility": "public", "default_branch": "main"}
        branch = {"name": "main", "protected": True}
        ruleset = {
            "id": 24191860, "name": "Protect main", "enforcement": "active",
            "source": "Carpe-Diem-Media/NewYou", "source_type": "Repository",
            "current_user_can_bypass": "never",
            "target": "branch", "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
            "bypass_actors": [],
            "rules": [
                {"type": "required_status_checks", "parameters": {
                    "strict_required_status_checks_policy": True,
                    "required_status_checks": [{"context": "Foundation Integrity"}]}},
                {"type": "non_fast_forward"}, {"type": "deletion"},
                {"type": "pull_request", "parameters": {"allowed_merge_methods": ["merge", "squash", "rebase"]}},
            ],
        }
        effective_rules = [
            {"type": rule["type"], "parameters": rule.get("parameters", {}),
             "ruleset_id": ruleset["id"], "ruleset_source": "Carpe-Diem-Media/NewYou",
             "ruleset_source_type": "Repository"}
            for rule in ruleset["rules"]
        ]

        verify_trust_mode("public-protected", repo, branch, ruleset, effective_rules)

        cases = [
            ("missing ruleset", None, effective_rules),
            ("inactive ruleset", dict(ruleset, enforcement="disabled"), effective_rules),
            ("wrong branch condition", dict(ruleset, conditions={"ref_name": {"include": ["refs/heads/release"], "exclude": []}}), effective_rules),
            ("null conditions", dict(ruleset, conditions=None), effective_rules),
            ("missing strict check", dict(ruleset, rules=[
                rule for rule in ruleset["rules"] if rule["type"] != "required_status_checks"]), effective_rules),
            ("wrong required check", dict(ruleset, rules=[
                dict(rule, parameters=dict(rule["parameters"], required_status_checks=[{"context": "Other Check"}]))
                if rule["type"] == "required_status_checks" else rule for rule in ruleset["rules"]]), effective_rules),
            ("bypass actor", dict(ruleset, bypass_actors=[{"actor_type": "RepositoryRole", "actor_id": 5, "bypass_mode": "always"}]), effective_rules),
            ("configured pull request rule missing parameters", dict(ruleset, rules=[
                {"type": rule["type"]} if rule["type"] == "pull_request" else rule
                for rule in ruleset["rules"]]), effective_rules),
            ("effective pull request rule missing parameters", ruleset, [
                {key: value for key, value in rule.items() if key != "parameters"}
                if rule["type"] == "pull_request" else rule for rule in effective_rules]),
            ("effective permissions omit deletion restriction", ruleset,
             [rule for rule in effective_rules if rule["type"] != "deletion"]),
        ]
        for label, active_ruleset, active_rules in cases:
            with self.subTest(case=label), self.assertRaises(AttestationError):
                verify_trust_mode("public-protected", repo, branch, active_ruleset, active_rules)

        for mode, repository, current_branch in [
            ("private-procedural", repo, branch),
            ("public-protected", dict(repo, full_name="other/repo"), branch),
            ("public-protected", dict(repo, private=True, visibility="private"), branch),
            ("public-protected", repo, dict(branch, name="release")),
            ("public-protected", repo, dict(branch, protected=False)),
        ]:
            with self.subTest(mode=mode, repo=repository, branch=current_branch), self.assertRaises(AttestationError):
                verify_trust_mode(mode, repository, current_branch, ruleset, effective_rules)

    def collect(self):
        from tools.ci_attestation import collect
        with self.patch("tools.ci_attestation._api", side_effect=self.api), self.patch("tools.ci_attestation._command", side_effect=self.log):
            return collect(42, self.e["head"], 100, trust_mode="private-procedural")

    def test_collector_binds_live_run_checks_and_checkout(self):
        result = self.collect()
        self.assertEqual(result["candidate"], self.e["candidate"])
        self.assertEqual(result["job_ids"], [1, 2])
        self.assertEqual(result["check_suite_id"], 77)

    def test_collector_accepts_checkout_from_local_git_runner(self):
        local_log = (f"job\tstep\t{RUNNER_TIME} [command]/usr/local/bin/git log -1 --format=%H\n"
                     f"job\tstep\t{RUNNER_TIME} {self.e['candidate']}\n")
        with self.patch("tools.ci_attestation._api", side_effect=self.api), \
                self.patch("tools.ci_attestation._command", return_value=local_log):
            from tools.ci_attestation import collect
            result = collect(42, self.e["head"], 100, trust_mode="private-procedural")
        self.assertEqual([self.e["candidate"]] * 2, result["checkout_shas"])

    def test_collector_requires_opt_in_and_rejects_api_failure(self):
        from tools.ci_attestation import collect
        with self.assertRaises(AttestationError):
            collect(42, self.e["head"], 100)
        with self.patch("tools.ci_attestation._api", side_effect=AttestationError("API failure")):
            with self.assertRaises(AttestationError):
                collect(42, self.e["head"], 100, trust_mode="private-procedural")

    def test_stale_reported_base_with_current_named_refs(self):
        self.pr["base"]["sha"] = "8" * 40
        self.add_current_pair_witnesses()
        result = self.collect()
        self.assertEqual(self.e["base"], result["base"])
        self.assertEqual([result["base"], self.e["head"]], result["candidate_parents"])

    def test_legacy_workflow_is_not_new_pair_evidence(self):
        self.assertEqual(self.e["base"], self.collect()["base"])  # Matching v0 run remains usable.
        self.pr["base"]["sha"] = "8" * 40
        with self.assertRaisesRegex(AttestationError, "same-attempt named-ref witnesses"):
            self.collect()
        for defect in ("missing route", "missing final", "duplicate", "skipped"):
            self.add_current_pair_witnesses()
            if defect == "missing route":
                self.jobs[0]["steps"] = []
            elif defect == "missing final":
                self.jobs[2]["steps"] = []
            elif defect == "duplicate":
                self.jobs[2]["steps"] *= 2
            else:
                self.jobs[2]["steps"][0]["conclusion"] = "skipped"
            with self.subTest(defect=defect), self.assertRaisesRegex(AttestationError, "same-attempt named-ref witnesses"):
                self.collect()

    def test_run_association_snapshot_discrepancy_also_needs_producer_witnesses(self):
        self.run["pull_requests"][0]["base"] = {"sha": "8" * 40}
        with self.assertRaisesRegex(AttestationError, "same-attempt named-ref witnesses"):
            self.collect()
        self.add_current_pair_witnesses()
        self.assertIs(self.collect()["named_ref_witnesses"], True)

    def test_named_refs_must_stay_fixed_during_collection(self):
        from tools.ci_attestation import collect
        for suffix in ("/git/ref/heads/main", "/commits/refs/pull/42/head", "/commits/refs/pull/42/merge"):
            reads = 0
            def changing(path):
                nonlocal reads
                record = self.api(path)
                if path.endswith(suffix):
                    reads += 1
                    if reads > 1:
                        if suffix.endswith("main"):
                            record["object"]["sha"] = "9" * 40
                        else:
                            record["sha"] = "9" * 40
                return record
            with self.subTest(ref=suffix), self.patch("tools.ci_attestation._api", side_effect=changing), \
                    self.patch("tools.ci_attestation._command", side_effect=self.log), self.assertRaises(AttestationError):
                collect(42, self.e["head"], 100, trust_mode="private-procedural")

    def test_named_source_is_independent_of_the_pr_refs_at_each_collection_boundary(self):
        from tools.ci_attestation import collect
        for changed_read in (1, 2):
            reads = 0
            def api(path):
                nonlocal reads
                result = self.api(path)
                if path == "repos/Example/Contributor/git/ref/heads/draft/example":
                    reads += 1
                    if reads == changed_read:
                        result["object"]["sha"] = "9" * 40
                return result
            with self.subTest(read=changed_read), self.patch("tools.ci_attestation._api", side_effect=api), \
                    self.patch("tools.ci_attestation._command", side_effect=self.log), \
                    self.assertRaisesRegex(AttestationError, "named source"):
                collect(42, self.e["head"], 100, trust_mode="private-procedural")

    def test_witnessed_aggregate_must_have_an_exact_checkout_not_just_a_green_step(self):
        self.add_current_pair_witnesses()
        self.assertEqual([1, 2, 12], self.collect()["job_ids"])
        normal = self.log
        for final_log in ("", normal().replace(self.e["candidate"], self.e["head"])):
            def log(*args):
                return final_log if args[-1].endswith("jobs/12/logs") else normal(*args)
            with self.subTest(final_log=final_log), self.patch.object(self, "log", side_effect=log), \
                    self.assertRaises(AttestationError):
                self.collect()

    def test_partial_or_unknown_aggregate_cannot_use_legacy_checkout_exemption(self):
        for mode in ("partial", "missing"):
            self.jobs[2]["steps"] = ([] if mode == "missing" else [
                {"name": "Recheck named refs before reporting a current pair",
                 "status": "completed", "conclusion": "success"}])
            with self.subTest(mode=mode), self.assertRaises(AttestationError):
                self.collect()

    def test_legacy_requires_positive_route_step_metadata(self):
        self.assertEqual([1, 2], self.collect()["job_ids"])
        for steps in (None, [], [{"name": "unrelated"}]):
            self.jobs[0]["steps"] = steps
            with self.subTest(steps=steps), self.assertRaisesRegex(AttestationError, "legacy aggregate"):
                self.collect()

    def test_current_checkout_does_not_replace_current_base_parent_or_attempt(self):
        for field in ("parents", "commit", "attempt"):
            self.setUp()
            if field == "parents":
                self.commit["parents"][0]["sha"] = "8" * 40
            elif field == "commit":
                self.commit["sha"] = "8" * 40
            else:
                self.jobs[1]["run_attempt"] = 2
            with self.subTest(field=field), self.assertRaises(AttestationError):
                self.collect()

    def test_superseded_run_cannot_be_reused(self):
        old_api = self.api
        def api(path):
            if "/workflows/" in path:
                newer = dict(self.run, id=101)
                return {"total_count": 2, "workflow_runs": [newer, self.run]}
            return old_api(path)
        with self.patch("tools.ci_attestation._api", side_effect=api), self.patch("tools.ci_attestation._command", side_effect=self.log):
            from tools.ci_attestation import collect
            with self.assertRaises(AttestationError):
                collect(42, self.e["head"], 100, trust_mode="private-procedural")

    def test_pr_attestation_requires_no_foundation_full_job(self):
        self.assertFalse(any(job["name"].startswith("Foundation Full") for job in self.jobs))
        result = self.collect()
        self.assertEqual(result["required_check"]["conclusion"], "success")

    def test_candidate_checkout_mismatch_is_rejected(self):
        self.e["candidate"] = "e" * 40
        with self.assertRaises(AttestationError):
            self.collect()

    def test_collector_rejects_wrong_source_and_missing_or_failed_jobs(self):
        mutations = [
            lambda: self.pr.update(state="closed"),
            lambda: self.run.update(head_sha="e" * 40),
            lambda: self.check.update(app={"slug": "other"}),
            lambda: self.check.update(check_suite={"id": 99}),
            lambda: self.jobs[1].update(conclusion="skipped"),
            lambda: self.repository.update(visibility="public"),
            lambda: self.branch.update(protected=True),
        ]
        for mutate in mutations:
            with self.subTest(mutation=mutate):
                self.setUp()
                mutate()
                with self.assertRaises(AttestationError):
                    self.collect()

class SubprocessCollectionTest(unittest.TestCase):
    """Run the real gh subprocess boundary, with a stub gh first on PATH."""

    def setUp(self):
        import os
        import pathlib
        import tempfile
        from unittest.mock import patch
        GitHubCollectionTest.setUp(self)
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.gh = pathlib.Path(directory.name, "gh")
        self.output = pathlib.Path(directory.name, "output")
        environment = patch.dict(os.environ, {"PATH": os.pathsep.join([directory.name, os.environ.get("PATH", "")])})
        environment.start()
        self.addCleanup(environment.stop)

    def stub_gh(self, output: bytes, status: int = 0):
        """Make the next gh call print output exactly, then exit with status."""
        import shlex
        self.output.write_bytes(output)
        self.gh.write_text(f"#!/bin/sh\ncat {shlex.quote(str(self.output))}\nexit {status}\n")
        self.gh.chmod(0o755)

    def api(self, path):
        return GitHubCollectionTest.api(self, path)

    def checkout_logs(self):
        """Return one LF checkout log and the carriage-return variants that must fail closed."""
        sha = self.e["candidate"]
        command = "[command]/usr/bin/git log -1 --format=%H"
        lf = f"2026-11-25T06:19:13.6410352Z {command}\n2026-11-25T06:19:13.6410550Z {sha}\n"
        variants = {
            "SHA terminated by carriage return": (
                f"2026-11-25T06:19:13.6410352Z {command}\n"
                f"2026-11-25T06:19:13.6410550Z {sha}\r\n"),
            "carriage return forging a record": (
                f"2026-11-25T06:19:13.6410352Z harmless\r"
                f"2026-11-25T06:19:13.6410352Z {command}\n"
                f"2026-11-25T06:19:13.6410550Z {sha}\n"),
        }
        return lf, variants

    def test_command_returns_subprocess_output_without_newline_translation(self):
        from tools.ci_attestation import _command
        self.stub_gh(b"first\r\nsecond\rthird\n")
        self.assertEqual("first\r\nsecond\rthird\n", _command("gh", "api", "repos/Carpe-Diem-Media/NewYou"))

    def test_checkout_log_from_subprocess_accepts_lf_and_rejects_carriage_returns(self):
        from tools.ci_attestation import _command, checkout_from_log
        path = "repos/Carpe-Diem-Media/NewYou/actions/jobs/1/logs"
        lf, variants = self.checkout_logs()
        self.stub_gh(lf.encode())
        self.assertEqual(self.e["candidate"], checkout_from_log(_command("gh", "api", path)))
        for name, log in variants.items():
            with self.subTest(case=name):
                self.stub_gh(log.encode())
                with self.assertRaises(AttestationError):
                    checkout_from_log(_command("gh", "api", path))

    def test_collector_through_subprocess_accepts_lf_and_rejects_carriage_returns(self):
        from tools.ci_attestation import collect
        lf, variants = self.checkout_logs()
        self.stub_gh(lf.encode())
        with self.patch("tools.ci_attestation._api", side_effect=self.api):
            result = collect(42, self.e["head"], 100, trust_mode="private-procedural")
        self.assertEqual([self.e["candidate"]] * 2, result["checkout_shas"])
        for name, log in variants.items():
            with self.subTest(case=name):
                self.stub_gh(log.encode())
                with self.patch("tools.ci_attestation._api", side_effect=self.api), \
                        self.assertRaises(AttestationError):
                    collect(42, self.e["head"], 100, trust_mode="private-procedural")

    def test_checkout_record_matrix_through_the_subprocess(self):
        from tools.ci_attestation import _command, checkout_from_log
        path = "repos/Carpe-Diem-Media/NewYou/actions/jobs/1/logs"
        for git in GIT_EXECUTABLES:
            for name, (log, expected) in checkout_cases(git).items():
                with self.subTest(git=git, case=name):
                    self.stub_gh(log.encode("utf-8"))
                    if expected is None:
                        with self.assertRaises(AttestationError):
                            checkout_from_log(_command("gh", "api", path))
                    else:
                        self.assertEqual(expected, checkout_from_log(_command("gh", "api", path)))

    def test_api_json_through_subprocess_remains_compatible(self):
        from tools.ci_attestation import _api
        self.stub_gh('{\r\n  "id": 1332946467,\r\n  "description": "café"\r\n}\r\n'.encode())
        self.assertEqual({"id": 1332946467, "description": "café"}, _api("repos/Carpe-Diem-Media/NewYou"))

    def test_subprocess_failure_and_invalid_utf8_fail_closed(self):
        from tools.ci_attestation import _api, _command
        self.stub_gh(b"", status=1)
        with self.assertRaises(AttestationError):
            _command("gh", "api", "repos/Carpe-Diem-Media/NewYou")
        self.stub_gh(b'{"id": \xff}\n')
        with self.assertRaises(AttestationError):
            _api("repos/Carpe-Diem-Media/NewYou")
        self.stub_gh(b"2026-11-25T06:19:13.6410352Z [command]/usr/bin/git log -1 --format=%H\n\xff\n")
        with self.assertRaises(AttestationError):
            _command("gh", "api", "repos/Carpe-Diem-Media/NewYou/actions/jobs/1/logs")

    def test_subprocess_timeout_fails_closed(self):
        import subprocess
        from unittest.mock import patch
        from tools.ci_attestation import _command

        args = ("gh", "api", "repos/Carpe-Diem-Media/NewYou")
        with patch("subprocess.run", side_effect=subprocess.TimeoutExpired(args, timeout=60)) as run:
            with self.assertRaises(AttestationError) as raised:
                _command(*args)
        self.assertIsInstance(raised.exception.__cause__, subprocess.TimeoutExpired)
        run.assert_called_once_with(args, check=True, capture_output=True, timeout=60)


class ResultCollectionTest(GitHubCollectionTest):
    def test_postmerge_rechecks_live_run_and_exact_main_tree(self):
        from tools.ci_attestation import collect
        old_api = self.api
        merge_sha = "f" * 40
        self.pr.update(merged=True, state="closed", merge_commit_sha=merge_sha)
        self.pr["head"].update(repo=None, ref=None)  # Source may be deleted after merge.
        GitHubCollectionTest.add_current_pair_witnesses(self)
        self.pr["base"]["sha"] = "8" * 40  # PR snapshot is not the tested first parent.
        self.run["pull_requests"] = []
        def api(path):
            if path.endswith("git/ref/heads/main"):
                return {"ref": "refs/heads/main", "object": {"type": "commit", "sha": merge_sha}}
            if path.endswith("git/commits/" + merge_sha):
                return dict(self.commit, sha=merge_sha)
            return old_api(path)
        with self.patch("tools.ci_attestation._api", side_effect=api), self.patch("tools.ci_attestation._command", side_effect=self.log):
            result = collect(42, self.e["head"], 100, candidate_sha=self.e["candidate"], after_merge=True,
                             trust_mode="private-procedural")
        self.assertEqual(result["result"]["main"], merge_sha)
        self.assertEqual(result["result"]["tree"], self.e["tree"])


class PublicProtectedCollectionTest(unittest.TestCase):
    def setUp(self):
        GitHubCollectionTest.setUp(self)
        self.repository.update(private=False, visibility="public")
        self.branch.update(protected=True)
        self.ruleset = {
            "id": 24191860, "name": "Protect main", "target": "branch",
            "source_type": "Repository", "source": "Carpe-Diem-Media/NewYou",
            "enforcement": "active", "current_user_can_bypass": "never", "bypass_actors": [],
            "conditions": {"ref_name": {"exclude": [], "include": ["~DEFAULT_BRANCH"]}},
            "rules": [
                {"type": "pull_request", "parameters": {"allowed_merge_methods": ["merge", "squash", "rebase"]}},
                {"type": "required_status_checks", "parameters": {
                    "strict_required_status_checks_policy": True,
                    "do_not_enforce_on_create": False,
                    "required_status_checks": [{"context": "Foundation Integrity"}]}},
                {"type": "non_fast_forward"}, {"type": "deletion"},
            ],
        }
        self.effective_rules = [
            {"type": rule["type"], "parameters": rule.get("parameters", {}),
             "ruleset_id": 24191860, "ruleset_source": "Carpe-Diem-Media/NewYou",
             "ruleset_source_type": "Repository"}
            for rule in self.ruleset["rules"]
        ]

    def log(self, *args):
        return GitHubCollectionTest.log(self, *args)

    def api(self, path):
        if path == "repos/Carpe-Diem-Media/NewYou/rulesets/24191860":
            return copy.deepcopy(self.ruleset)
        if path == "repos/Carpe-Diem-Media/NewYou/rules/branches/main":
            return copy.deepcopy(self.effective_rules)
        return GitHubCollectionTest.api(self, path)

    def collect_public(self):
        from tools.ci_attestation import collect
        with self.patch("tools.ci_attestation._api", side_effect=self.api), \
                self.patch("tools.ci_attestation._api_rules", side_effect=self.api), \
                self.patch("tools.ci_attestation._command", side_effect=self.log):
            return collect(42, self.e["head"], 100, trust_mode="public-protected")

    def test_public_collection_binds_current_ruleset_and_effective_rules(self):
        result = self.collect_public()
        self.assertEqual(result["ruleset"], self.ruleset)
        self.assertEqual(result["effective_rules"], self.effective_rules)
        self.assertEqual(result["candidate"], self.e["candidate"])

    def test_public_collection_rejects_different_repository_id(self):
        self.repository['id'] = 1
        with self.assertRaises(AttestationError):
            self.collect_public()

    def test_public_collection_rejects_rule_api_errors_and_rule_changes(self):
        from tools.ci_attestation import AttestationError
        for failing_path in ("rulesets/24191860", "rules/branches/main"):
            with self.subTest(api=failing_path):
                def failing_api(path):
                    if path.endswith(failing_path):
                        raise AttestationError("API failure")
                    return self.api(path)
                with self.patch("tools.ci_attestation._api", side_effect=failing_api), \
                        self.patch("tools.ci_attestation._api_rules", side_effect=failing_api), \
                        self.patch("tools.ci_attestation._command", side_effect=self.log):
                    from tools.ci_attestation import collect
                    with self.assertRaises(AttestationError):
                        collect(42, self.e["head"], 100, trust_mode="public-protected")

        for failing_path in ("rulesets/24191860", "rules/branches/main"):
            reads = 0
            def failing_fresh_api(path):
                nonlocal reads
                if path.endswith(failing_path):
                    reads += 1
                    if reads > 1:
                        raise AttestationError("fresh rules API failure")
                return self.api(path)
            with self.subTest(fresh_api=failing_path), \
                    self.patch("tools.ci_attestation._api", side_effect=failing_fresh_api), \
                    self.patch("tools.ci_attestation._api_rules", side_effect=failing_fresh_api), \
                    self.patch("tools.ci_attestation._command", side_effect=self.log):
                from tools.ci_attestation import collect
                with self.assertRaises(AttestationError):
                    collect(42, self.e["head"], 100, trust_mode="public-protected")

        ruleset_reads = 0
        def changing_rules(path):
            nonlocal ruleset_reads
            if path.endswith("rulesets/24191860"):
                ruleset_reads += 1
                current = copy.deepcopy(self.ruleset)
                if ruleset_reads > 1:
                    current["enforcement"] = "disabled"
                return current
            return self.api(path)
        with self.patch("tools.ci_attestation._api", side_effect=changing_rules), \
                self.patch("tools.ci_attestation._api_rules", side_effect=changing_rules), \
                self.patch("tools.ci_attestation._command", side_effect=self.log):
            from tools.ci_attestation import collect
            with self.assertRaises(AttestationError):
                collect(42, self.e["head"], 100, trust_mode="public-protected")

        rules_reads = 0
        def changing_effective_rules(path):
            nonlocal rules_reads
            if path.endswith("rules/branches/main"):
                rules_reads += 1
                active = copy.deepcopy(self.effective_rules)
                if rules_reads > 1:
                    return [rule for rule in active if rule["type"] != "deletion"]
                return active
            return self.api(path)
        with self.patch("tools.ci_attestation._api", side_effect=changing_effective_rules), \
                self.patch("tools.ci_attestation._api_rules", side_effect=changing_effective_rules), \
                self.patch("tools.ci_attestation._command", side_effect=self.log):
            from tools.ci_attestation import collect
            with self.assertRaises(AttestationError):
                collect(42, self.e["head"], 100, trust_mode="public-protected")

    def test_public_postmerge_collection_rechecks_protection_and_result(self):
        from tools.ci_attestation import collect
        merge_sha = "f" * 40
        self.pr.update(merged=True, state="closed", merge_commit_sha=merge_sha)
        self.pr["head"].update(repo=None, ref=None)  # Source may be deleted after merge.
        GitHubCollectionTest.add_current_pair_witnesses(self)
        self.pr["base"]["sha"] = "8" * 40  # PR snapshot is not the tested first parent.
        self.run["pull_requests"] = []
        old_api = self.api
        def api(path):
            if path.endswith("git/ref/heads/main"):
                return {"ref": "refs/heads/main", "object": {"type": "commit", "sha": merge_sha}}
            if path.endswith("git/commits/" + merge_sha):
                return {"sha": merge_sha, "tree": {"sha": self.e["tree"]},
                        "parents": [{"sha": self.e["base"]}, {"sha": self.e["head"]}]}
            return old_api(path)
        with self.patch("tools.ci_attestation._api", side_effect=api), \
                self.patch("tools.ci_attestation._api_rules", side_effect=api), \
                self.patch("tools.ci_attestation._command", side_effect=self.log):
            result = collect(42, self.e["head"], 100, candidate_sha=self.e["candidate"],
                             after_merge=True, trust_mode="public-protected")
        self.assertEqual(result["candidate"]["effective_rules"], self.effective_rules)
        self.assertEqual(result["result"]["main"], merge_sha)


class NativeReviewTests(unittest.TestCase):
    def setUp(self):
        self.pr = {"number": 42, "head": fixture_head("a" * 40),
                   "user": {"id": 355419376, "login": "JC-Agents"}}
        self.review = {"id": 7, "state": "APPROVED", "commit_id": "a" * 40,
                       "user": {"id": 216185530, "login": "JCSchoeman96"},
                       "submitted_at": "2026-11-12T00:00:00Z",
                       "html_url": "https://github.com/Carpe-Diem-Media/NewYou/pull/42#pullrequestreview-7"}

    def test_one_current_head_founder_review_is_sufficient_without_special_body(self):
        from tools.ci_attestation import verify_native_review
        self.assertEqual(self.review, verify_native_review(self.pr, [self.review]))
        comment = dict(self.review, id=8, state="COMMENTED")
        self.assertEqual(self.review, verify_native_review(self.pr, [self.review, comment]))

    def test_missing_stale_forged_dismissed_or_withdrawn_approval_is_rejected(self):
        from tools.ci_attestation import verify_native_review
        for reviews in ([], [dict(self.review, commit_id="b" * 40)],
                        [dict(self.review, user={"id": 355419376, "login": "JCSchoeman96"})],
                        [dict(self.review, state="DISMISSED")],
                        [dict(self.review, html_url="https://example.test/review")],
                        [self.review, dict(self.review, id=8, state="CHANGES_REQUESTED")]):
            with self.subTest(reviews=reviews), self.assertRaises(AttestationError):
                verify_native_review(self.pr, reviews)

    def test_agent_can_approve_founder_pr(self):
        from tools.ci_attestation import verify_native_review
        pr = dict(self.pr, user=self.review["user"])
        review = dict(self.review, user=self.pr["user"])
        self.assertEqual(review, verify_native_review(pr, [review]))

    def test_author_cannot_approve_own_pr(self):
        from tools.ci_attestation import verify_native_review
        with self.assertRaises(AttestationError):
            verify_native_review(dict(self.pr, user=self.review["user"]), [self.review])


class NativeProtectionTests(unittest.TestCase):
    def parameters(self):
        return {"required_approving_review_count": 1, "require_code_owner_review": True,
                "dismiss_stale_reviews_on_push": True, "require_last_push_approval": True,
                "required_review_thread_resolution": True, "allowed_merge_methods": ["merge"]}

    def test_each_native_review_requirement_is_checked_in_configured_and_effective_rules(self):
        from tools.ci_attestation import verify_native_review_rules
        rules = [{"type": "pull_request", "parameters": self.parameters()}]
        verify_native_review_rules(rules)
        for key, value in [("required_approving_review_count", 0), ("require_code_owner_review", False),
                           ("dismiss_stale_reviews_on_push", False), ("require_last_push_approval", False),
                           ("required_review_thread_resolution", False),
                           ("allowed_merge_methods", ["merge", "squash"])]:
            with self.subTest(key=key), self.assertRaises(AttestationError):
                verify_native_review_rules([{"type": "pull_request", "parameters": dict(self.parameters(), **{key: value})}])

    def test_native_cli_uses_live_collection_without_manual_records(self):
        from unittest.mock import patch
        from tools import ci_attestation as ci
        import sys
        for phase in ("native-candidate", "native-result"):
            args = ["ci_attestation", phase, "--pr", "42", "--reviewed-head", "a" * 40, "--run", "100"]
            if phase == "native-result":
                args += ["--candidate", "c" * 40]
            with self.subTest(phase=phase), patch.object(sys, "argv", args), \
                 patch.object(ci, "collect_native", return_value={"verified": True}) as collect, \
                 patch("builtins.print"):
                self.assertEqual(0, ci.main())
                self.assertEqual(phase == "native-result", collect.call_args.kwargs["after_merge"])


class NativeCollectionTests(unittest.TestCase):
    def setUp(self):
        import base64
        from unittest.mock import patch
        self.patch = patch
        self.e = evidence()
        params = NativeProtectionTests().parameters()
        self.e.update(run_id=100, run_attempt=1)
        self.e['named_ref_witnesses'] = True
        self.e['ruleset'] = {'rules': [{'type': 'pull_request', 'parameters': params}]}
        self.e['effective_rules'] = [{'type': 'pull_request', 'parameters': params, 'ruleset_id': 24191860}]
        self.pr = NativeReviewTests()
        self.pr.setUp()
        self.owners = {'encoding': 'base64', 'content': base64.b64encode(b'* @JCSchoeman96 @JC-Agents\n').decode()}

    def api(self, path):
        if source := source_ref_fixture(path, self.e["head"]):
            return source
        if path.endswith("git/ref/heads/main"):
            return {"ref": "refs/heads/main", "object": {"type": "commit", "sha": self.e["base"]}}
        if path.endswith("/commits/refs/pull/42/head"):
            return {"sha": self.e["head"]}
        if path.endswith("/commits/refs/pull/42/merge"):
            return {"sha": self.e["candidate"]}
        if path.endswith("/actions/runs/100"):
            return {"id": 100, "run_attempt": 1, "event": "pull_request", "head_sha": self.e["head"],
                    "pull_requests": [{"number": 42, "head": fixture_head(self.e["head"]),
                                       "base": {"ref": "main", "sha": "8" * 40,
                                                "repo": {"id": self.e["repository"]["id"], "name": "NewYou",
                                                         "url": "https://api.github.com/repos/Carpe-Diem-Media/NewYou"}}}]}
        if path == 'user':
            return {'login': 'JC-Agents', 'id': 355419376}
        if path.endswith('/JC-Agents/permission'):
            return {'permission': 'write', 'role_name': 'write'}
        if path.endswith('/JCSchoeman96/permission'):
            return {'permission': 'admin'}
        if path.endswith('memberships/JC-Agents'):
            return {'state': 'active', 'role': 'member'}
        if '/contents/' in path:
            self.assertTrue(path.endswith('?ref=' + self.e['base']))
            return self.owners
        if path.endswith('/pulls/42'):
            return dict(self.pr.pr, base={'ref': 'main', 'sha': '8' * 40, 'repo': self.e['repository']}, state='open', merged=False,
                        merge_commit_sha=self.e['candidate'])
        if path == 'repos/Carpe-Diem-Media/NewYou':
            return {}
        raise AssertionError(path)

    def test_live_native_collection_has_no_custom_approval_body_or_private_files(self):
        import json
        from tools import ci_attestation as ci
        with self.patch.object(ci, '_collect_with_source', return_value=(self.e, SOURCE_IDENTITY)), \
             self.patch.object(ci, '_api', side_effect=self.api), \
             self.patch.object(ci, '_command', return_value=json.dumps([[self.pr.review]])) as command, \
             self.patch('tools.newyou_attest.founder_account_id', return_value=216185530), \
             self.patch('builtins.open') as file:
            proof = ci.collect_native(42, self.e['head'], 100)
            self.assertEqual(7, proof['independent_review']['id'])
            self.assertEqual(proof["run_pr_association"],
                             {"base": {"ref": "main", "repository_id": self.e["repository"]["id"],
                                       "repository": self.e["repository"]["full_name"]},
                              "head": {"ref": SOURCE_REF, "repository_id": SOURCE_REPO["id"],
                                       "repository": SOURCE_REPO["full_name"]}})
            self.assertEqual(('gh', 'api', '--paginate', '--slurp',
                              'repos/Carpe-Diem-Media/NewYou/pulls/42/reviews?per_page=100'), command.call_args.args)
            file.assert_not_called()

    def test_native_cannot_relabel_a_run_from_another_named_pair_at_the_same_commits(self):
        import json
        from tools import ci_attestation as ci
        for change in ("base ref", "head ref", "base repo", "head repo", "base missing", "head missing",
                       "wrong head full_name", "wrong base url", "inconsistent leaf", "missing full identity",
                       "ambiguous", "no association", "attempt"):
            def api(path):
                result = self.api(path)
                if path.endswith("/actions/runs/100"):
                    match = result["pull_requests"][0]
                    if change.endswith("ref"):
                        match[change.split()[0]]["ref"] = "old-name-at-same-tip"
                    elif change.endswith("repo"):
                        match[change.split()[0]]["repo"]["id"] += 1
                    elif change.endswith("missing"):
                        del match[change.split()[0]]["ref"]
                    elif change == "wrong head full_name":
                        match["head"]["repo"]["full_name"] = "Renamed/Contributor"
                    elif change == "wrong base url":
                        match["base"]["repo"]["url"] = "https://api.github.com/repos/Other/NewYou"
                    elif change == "inconsistent leaf":
                        match["base"]["repo"]["name"] = "Other"
                    elif change == "missing full identity":
                        del match["base"]["repo"]["url"]
                    elif change == "ambiguous":
                        result["pull_requests"].append(copy.deepcopy(match))
                    elif change == "no association":
                        result["pull_requests"] = []
                    else:
                        result["run_attempt"] += 1
                return result
            with self.subTest(change=change), \
                    self.patch.object(ci, "_collect_with_source", return_value=(self.e, SOURCE_IDENTITY)), \
                    self.patch.object(ci, "_api", side_effect=api), \
                    self.patch.object(ci, "_command", return_value=json.dumps([[self.pr.review]])), \
                    self.patch("tools.newyou_attest.founder_account_id", return_value=216185530), \
                    self.assertRaisesRegex(AttestationError, "run (association|identity)"):
                ci.collect_native(42, self.e["head"], 100)

    def test_native_final_rechecks_the_original_named_source(self):
        import json
        from tools import ci_attestation as ci
        for change in ("branch moved", "source repository changed", "source branch name changed"):
            def api(path):
                result = self.api(path)
                if change == "branch moved" and path.endswith("/git/ref/heads/draft/example"):
                    result["object"]["sha"] = "9" * 40
                if change == "source repository changed" and path == "repos/Example/Contributor":
                    result["id"] += 1
                if change == "source branch name changed" and path.endswith("/pulls/42"):
                    result["head"] = dict(result["head"], ref="another-name")
                return result
            with self.subTest(change=change), \
                    self.patch.object(ci, "_collect_with_source", return_value=(self.e, SOURCE_IDENTITY)), \
                    self.patch.object(ci, "_api", side_effect=api), \
                    self.patch.object(ci, "_command", return_value=json.dumps([[self.pr.review]])), \
                    self.patch("tools.newyou_attest.founder_account_id", return_value=216185530), \
                    self.assertRaisesRegex(AttestationError, "named source"):
                ci.collect_native(42, self.e["head"], 100)

    def test_native_candidate_and_result_accept_approved_agent_permissions(self):
        import json
        from tools import ci_attestation as ci
        for permission in ('write', 'admin'):
            for after_merge in (False, True):
                def api(path):
                    if path.endswith('/JC-Agents/permission'):
                        return {'permission': permission, 'role_name': permission}
                    if path.endswith('/pulls/42'):
                        return dict(self.api(path), merged=after_merge, state='closed' if after_merge else 'open',
                                    merge_commit_sha=self.e['base'] if after_merge else self.e['candidate'])
                    return self.api(path)
                collected = {'candidate': self.e, 'result': {'merge_sha': self.e['base']}} if after_merge else self.e
                with self.subTest(permission=permission, after_merge=after_merge), \
                     self.patch.object(ci, '_collect_with_source', return_value=(collected, None if after_merge else SOURCE_IDENTITY)) as collect, \
                     self.patch.object(ci, '_api', side_effect=api), \
                     self.patch.object(ci, '_command', return_value=json.dumps([[self.pr.review]])), \
                     self.patch('tools.newyou_attest.founder_account_id', return_value=216185530):
                    proof = ci.collect_native(42, self.e['head'], 100,
                                              candidate_sha=self.e['candidate'] if after_merge else None,
                                              after_merge=after_merge)
                    candidate = proof['candidate'] if after_merge else proof
                    self.assertEqual(7, candidate['independent_review']['id'])
                    collect.assert_called_once_with(
                        42, self.e['head'], 100,
                        candidate_sha=self.e['candidate'] if after_merge else None,
                        after_merge=after_merge, trust_mode='public-protected')

    def test_founder_pr_requires_dual_codeowners_and_agent_approval(self):
        import base64
        import json
        from tools import ci_attestation as ci

        def api(path):
            if path.endswith('/pulls/42'):
                return dict(self.api(path), user=self.pr.review['user'])
            return self.api(path)

        review = dict(self.pr.review, user=self.pr.pr['user'])
        with self.patch.object(ci, '_collect_with_source', return_value=(self.e, SOURCE_IDENTITY)), \
             self.patch.object(ci, '_api', side_effect=api), \
             self.patch.object(ci, '_command', return_value=json.dumps([[review]])), \
             self.patch('tools.newyou_attest.founder_account_id', return_value=216185530):
            proof = ci.collect_native(42, self.e['head'], 100)
            self.assertEqual(review['user'], proof['independent_review']['user'])
            self.owners['content'] = base64.b64encode(b'* @JCSchoeman96\n').decode()
            with self.assertRaisesRegex(AttestationError, 'previous base-branch CODEOWNERS'):
                ci.collect_native(42, self.e['head'], 100)

    def test_unapproved_or_inconsistent_agent_permissions_fail(self):
        import json
        from tools import ci_attestation as ci
        for permission in ({'permission': 'read', 'role_name': 'read'},
                           {'permission': 'triage', 'role_name': 'triage'},
                           {'permission': 'maintain', 'role_name': 'maintain'},
                           {'permission': 'admin', 'role_name': 'write'},
                           {'permission': 'write', 'role_name': 'admin'},
                           {'permission': 'admin'}, {},
                           {'permission': 'admin', 'role_name': 'custom'}):
            def api(path):
                if path.endswith('/JC-Agents/permission'):
                    return permission
                return self.api(path)
            with self.subTest(permission=permission), \
                 self.patch.object(ci, '_collect_with_source', return_value=(self.e, SOURCE_IDENTITY)), \
                 self.patch.object(ci, '_api', side_effect=api), \
                 self.patch.object(ci, '_command', return_value=json.dumps([[self.pr.review]])), \
                 self.assertRaisesRegex(AttestationError, 'agent must have effective Write or Admin'):
                ci.collect_native(42, self.e['head'], 100)

    def test_admin_agent_still_requires_current_head_founder_approval(self):
        import json
        from tools import ci_attestation as ci
        for reviews in ([], [dict(self.pr.review, commit_id='b' * 40)],
                        [dict(self.pr.review, user={'login': 'JC-Agents', 'id': 355419376})]):
            def api(path):
                if path.endswith('/JC-Agents/permission'):
                    return {'permission': 'admin', 'role_name': 'admin'}
                return self.api(path)
            with self.subTest(reviews=reviews), \
                 self.patch.object(ci, '_collect_with_source', return_value=(self.e, SOURCE_IDENTITY)), \
                 self.patch.object(ci, '_api', side_effect=api), \
                 self.patch.object(ci, '_command', return_value=json.dumps([reviews])), \
                 self.patch('tools.newyou_attest.founder_account_id', return_value=216185530), \
                 self.assertRaisesRegex(AttestationError, 'counterpart approval'):
                ci.collect_native(42, self.e['head'], 100)

    def test_wrong_base_codeowners_unapproved_agent_and_changed_head_fail(self):
        import json
        from tools import ci_attestation as ci
        for change in ('codeowners', 'permission', 'actor', 'actor_id', 'actor_login', 'head'):
            def api(path):
                if change == 'codeowners' and '/contents/' in path:
                    return dict(self.owners, content='')
                if change == 'permission' and path.endswith('/JC-Agents/permission'):
                    return {'permission': 'read', 'role_name': 'read'}
                if change == 'actor' and path == 'user':
                    return {'login': 'unrelated', 'id': 216185530}
                if change == 'actor_id' and path == 'user':
                    return {'login': 'JC-Agents', 'id': 216185530}
                if change == 'actor_login' and path == 'user':
                    return {'login': 'JCSchoeman96', 'id': 355419376}
                if change == 'head' and path.endswith('/pulls/42'):
                    return dict(self.api(path), head={'sha': 'f' * 40})
                return self.api(path)
            with self.subTest(change=change), \
                 self.patch.object(ci, '_collect_with_source', return_value=(self.e, SOURCE_IDENTITY)), \
                 self.patch.object(ci, '_api', side_effect=api), \
                 self.patch.object(ci, '_command', return_value=json.dumps([[self.pr.review]])), \
                 self.patch('tools.newyou_attest.founder_account_id', return_value=216185530), \
                 self.assertRaises(AttestationError):
                ci.collect_native(42, self.e['head'], 100)

    def test_uncertain_network_result_fails_once_without_any_merge_or_retry(self):
        from tools import ci_attestation as ci
        with self.patch.object(ci, '_collect_with_source', side_effect=AttestationError('uncertain API response')) as collect, \
             self.patch.object(ci, '_command') as command, self.assertRaises(AttestationError):
            try:
                ci.collect_native(42, self.e['head'], 100)
            finally:
                collect.assert_called_once()
                command.assert_not_called()
