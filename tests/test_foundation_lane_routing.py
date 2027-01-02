from __future__ import annotations

import hashlib
import os
import subprocess
import tempfile
import textwrap
import unittest
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from unittest.mock import patch

from tools.foundation_integrity_routing import (
    classify_changed_paths,
    classify_deep_application_changes,
    classify_deep_event,
    classify_event,
    classify_hex_audit_changes,
    classify_path,
    main,
)


ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github/workflows"


def _route(paths: list[str]) -> dict[str, bool]:
    return classify_changed_paths(paths)


class ApplicationAndEngineeringRoutingTests(unittest.TestCase):
    """Application and engineering changes retain the fast route."""

    def test_acer_pilot_cannot_dispatch_from_a_push_or_run_recovery_on_acer(self):
        caller = (WORKFLOWS / "acer-benchmark.yml").read_text()
        self.assertIn("on:\n  pull_request:\n    branches: [main]", caller)
        self.assertNotIn("  workflow_call:", caller)
        self.assertIn("    if: >-\n      false &&", caller)
        self.assertIn("    name: Application CI\n", caller)
        pilot = (WORKFLOWS / "acer-application.yml").read_text()
        self.assertIn("python3 -m tools.ci_pair bind", caller)
        self.assertIn("  application-ci:\n    needs: bind", caller)
        self.assertIn("pair: ${{ needs.bind.outputs.pair }}", caller)
        self.assertIn("CI_PAIR: ${{ inputs.pair }}", pilot)
        shards = pilot.split("  shards:\n", 1)[1].split("  coverage:\n", 1)[0]
        self.assertIn("runs-on: ubuntu-latest", shards)
        self.assertIn("uses: ./.github/actions/application-test-setup", shards)
        self.assertIn("matrix: ${{ fromJSON(needs.discover.outputs.matrix) }}", shards)
        self.assertIn('tools.exunit_ci execute application-evidence "$SEED" "$FILES"', shards)

    def test_application_ci_builds_browser_assets_before_fast_gate(self):
        workflow = (WORKFLOWS / 'application-ci.yml').read_text()
        setup = (WORKFLOWS.parent / "actions/application-test-setup/action.yml").read_text()
        shards = workflow.split("  shards:\n", 1)[1].split("  coverage:\n", 1)[0]
        self.assertIn('run: python3 tools/ci/hosted_build_guard.py assets --state-dir "$CI_BUILD_GUARD_DIR"', setup)
        self.assertLess(shards.index("application-test-setup"), shards.index("tools.exunit_ci execute"))

    def test_tailwind_download_is_verified_before_install(self):
        setup = (WORKFLOWS.parent / "actions/application-test-setup/action.yml").read_text()
        before_build = setup.split("    - name: Build browser assets", 1)[0]
        self.assertIn("    - name: Install verified Tailwind", before_build)
        step = before_build.split("    - name: Install verified Tailwind", 1)[1]
        self.assertIn("if: inputs.assets == 'true'", step)
        script = textwrap.dedent(step.split("run: |\n", 1)[1])
        self.assertIn('config :tailwind,\n  version: "4.3.3"', (ROOT / "config/config.exs").read_text())
        digest = "dc61b3ac6b8c9ca874c0cc4c57b2409791a64c5540404ca5f5367360babc313a"
        self.assertIn(digest, script)
        # Exercise the actual installer offline, replacing only the published digest.
        script = script.replace(digest, hashlib.sha256(b"fixture").hexdigest())
        for payload, status, success in [("fixture", 0, True), ("wrong", 0, False), ("fixture", 60, False)]:
            with self.subTest(payload=payload, status=status), tempfile.TemporaryDirectory() as tmp:
                stub = f'curl() {{ echo "$@" > args; printf %s {payload}; return {status}; }}\n'
                result = subprocess.run(["bash", "-c", stub + script], cwd=tmp, capture_output=True)
                self.assertEqual(result.returncode == 0, success, result.stderr)
                args = (Path(tmp) / "args").read_text().split()
                self.assertEqual(args[args.index("--proto") + 1], "=https")
                self.assertEqual(args[args.index("--proto-redir") + 1], "=https")
                self.assertNotIn("--insecure", args)
                self.assertNotIn("-k", args)
                self.assertIn("https://github.com/tailwindlabs/tailwindcss/releases/download/v4.3.3/tailwindcss-linux-x64", args)
                binary = Path(tmp) / "_build/tailwind-linux-x64-4.3.3"
                self.assertEqual(binary.exists(), success)
                if success:
                    self.assertEqual(binary.read_bytes(), b"fixture")
                    self.assertTrue(binary.stat().st_mode & 0o100)

    def test_application_source_runs_application_ci_without_full(self):
        decision = _route(["lib/new_you/accounts.ex"])
        self.assertEqual({"application_changes": True}, decision)

    def test_root_engineering_files_run_engineering_checks_without_full(self):
        for path in [".tool-versions", ".gitattributes", ".devcore/project.conf"]:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))
                self.assertEqual({"application_changes": True}, _route([path]))

    def test_known_engineering_document_paths_run_application_ci_without_full(self):
        for path in [
            "docs/development/example.md",
            "docs/superpowers/specs/example.md",
            "docs/delivery/execution/FP-001/specs/example.md",
        ]:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))
                self.assertEqual({"application_changes": True}, _route([path]))

    def test_design_authority_and_tracked_hallmark_records_run_application_ci(self):
        for path in ["DESIGN.md", ".hallmark/log.json", ".hallmark/preflight.json"]:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))
                self.assertEqual({"application_changes": True}, _route([path]))
                self.assertFalse(classify_deep_application_changes([path]))

        for path in ["DESIGN-unknown.md", ".hallmark/unclassified.json"]:
            with self.subTest(path=path):
                self.assertEqual("unknown", classify_path(path))
                with self.assertRaises(ValueError):
                    _route([path])

    def test_engineering_tooling_and_ci_are_classified_intentionally(self):
        for path in [
            "mix.exs",
            "mix.lock",
            ".credo.exs",
            ".ex_dna.exs",
            "tools/architecture/ash_write_boundary.ex",
            "tools/local_verification.py",
            "tools/hosted_verification.py",
            "tools/parallel_admission.py",
            ".github/workflows/application-ci.yml",
            "config/test.exs",
            "priv/repo/migrations/20261022104847_initialize_extensions_1.exs",
        ]:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))

    def test_dual_lease_tool_routes_required_application_and_hex_checks(self):
        path = "tools/dual_verification_lease.py"
        self.assertEqual("application", classify_path(path))
        self.assertEqual({"application_changes": True}, _route([path]))
        self.assertTrue(classify_hex_audit_changes([path]))
        self.assertFalse(classify_deep_application_changes([path]))
        with self.assertRaises(ValueError):
            _route(["tools/dual_verification_lease_unknown.py"])

    def test_ex_dna_config_routes_like_credo_config(self):
        path = ".ex_dna.exs"
        self.assertEqual("application", classify_path(path))
        self.assertEqual(classify_path(".credo.exs"), classify_path(path))
        self.assertEqual(_route([".credo.exs"]), _route([path]))
        self.assertEqual(
            classify_deep_application_changes([".credo.exs"]),
            classify_deep_application_changes([path]),
        )
        self.assertEqual(
            classify_hex_audit_changes([".credo.exs"]), classify_hex_audit_changes([path])
        )
        for near_miss in [".ex_dna.ex", "ex_dna.exs", ".ex_dna.exs.bak"]:
            with self.subTest(path=near_miss):
                self.assertEqual("unknown", classify_path(near_miss))
                with self.assertRaises(ValueError):
                    _route([near_miss])

    def test_ex_dna_pr_range_selects_application_deep_and_hex_lanes(self):
        paths = [".credo.exs", ".ex_dna.exs", "mix.exs", "mix.lock"]
        self.assertEqual({"application_changes": True}, _route(paths))
        self.assertTrue(classify_deep_application_changes(paths))
        self.assertTrue(classify_hex_audit_changes(paths))

    def test_phase8_proof_workflow_routes_application_ci(self):
        self.assertEqual(
            {"application_changes": True}, _route([".github/workflows/phase8-proof.yml"])
        )

    def test_cache_warmer_is_explicitly_routed_and_unknown_workflows_fail(self):
        path = ".github/workflows/application-cache.yml"
        self.assertEqual("application", classify_path(path))
        self.assertEqual({"application_changes": True}, _route([path]))
        self.assertFalse(classify_deep_application_changes([path]))
        self.assertTrue(classify_hex_audit_changes([path]))
        with self.assertRaises(ValueError):
            _route([".github/workflows/application-cache-unknown.yml"])

    def test_attestation_collector_selects_engineering_and_hex_checks(self):
        path = "tools/ci_attestation.py"
        self.assertEqual("application", classify_path(path))
        self.assertEqual({"application_changes": True}, _route([path]))
        self.assertFalse(classify_deep_application_changes([path]))
        self.assertTrue(classify_hex_audit_changes([path]))

    def test_founder_attestation_tools_select_engineering_ci(self):
        for path in ["tools/newyou_attest.py", "tools/newyou-attest", "tests/test_newyou_attest.py"]:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))
                self.assertEqual({"application_changes": True}, _route([path]))

    def test_content_evidence_checkers_run_application_ci(self):
        for path in [
            "tools/check_magic_login_evidence.py",
            "tools/check_password_reset_message_evidence.py",
            "tools/check_email_change_message_evidence.py",
            "tools/check_well157_email_applicability.py",
            "tools/check_paystack_empirical_ledger.py",
        ]:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))
                self.assertEqual({"application_changes": True}, _route([path]))
                self.assertFalse(classify_deep_application_changes([path]))


class GovernanceRoutingTests(unittest.TestCase):
    """Governance changes run Smoke without selecting Full on a PR."""

    def test_current_platform_authority_skips_application_ci_and_full(self):
        path = "docs/governance/product/00_PLATFORM_v1.13.0.md"
        self.assertEqual("governance", classify_path(path))
        self.assertEqual({"application_changes": False}, _route([path]))

    def test_delivery_contracts_are_application_paths(self):
        path = "docs/delivery/jit/identity/example.md"
        self.assertEqual("application", classify_path(path))
        self.assertEqual({"application_changes": True}, _route([path]))

    def test_governed_authority_document_skips_application_ci_and_full(self):
        decision = _route(["docs/history/02_OPEN_WORK_v1.2.90.md"])
        self.assertEqual({"application_changes": False}, decision)

    def test_governance_audit_code_skips_application_ci_and_full(self):
        for path in [
            "tools/foundation_integrity_audit.py",
            "tools/foundation_integrity_routing.py",
            "tests/test_foundation_full.py",
        ]:
            with self.subTest(path=path):
                self.assertEqual("governance", classify_path(path))
                self.assertEqual({"application_changes": False}, _route([path]))

    def test_foundation_full_workflow_is_classified_without_pr_selection(self):
        self.assertEqual("governance", classify_path(".github/workflows/foundation-full.yml"))
        self.assertEqual("governance", classify_path(".github/workflows/foundation-integrity.yml"))
        self.assertEqual({"application_changes": False}, _route([".github/workflows/foundation-full.yml"]))


class MixedAndUnknownRoutingTests(unittest.TestCase):
    """Mixed changes route quickly and unknown paths fail the route job."""

    def test_mixed_application_and_governance_runs_both(self):
        decision = _route(["lib/new_you/accounts.ex", "docs/history/02_OPEN_WORK_v1.2.90.md"])
        self.assertEqual({"application_changes": True}, decision)

    def test_hosted_browser_build_guard_selects_application_ci(self):
        self.assertEqual({"application_changes": True}, _route(["tools/ci/hosted_build_guard.py"]))

    def test_disposable_test_runner_selects_application_ci(self):
        self.assertEqual({"application_changes": True}, _route(["tools/disposable_test.sh"]))

    def test_unknown_paths_fail_closed_without_selecting_full(self):
        for path in ["new-surface/authority.md", "tools/unclassified.py", "vendor/blob.bin"]:
            with self.subTest(path=path):
                self.assertEqual("unknown", classify_path(path))
                with self.assertRaises(ValueError):
                    _route([path])

    def test_knowledge_and_codeowners_paths_select_engineering_checks(self):
        for path in ("tools/capability_knowledge.py", "tests/test_capability_knowledge.py",
                     "tools/knowledge_capture.py", "tools/knowledge_symbols.exs", ".github/CODEOWNERS"):
            with self.subTest(path=path):
                self.assertEqual({"application_changes": True}, _route([path]))

    def test_unclassified_document_paths_fail_closed_without_selecting_full(self):
        for path in ["docs/unclassified-area/example.md", "docs/something-new/foo.md"]:
            with self.subTest(path=path):
                self.assertEqual("unknown", classify_path(path))
                with self.assertRaises(ValueError):
                    _route([path])


class SemanticRootRoutingTests(unittest.TestCase):
    """CI ownership follows semantic roots; Full remains nightly-only."""

    def test_governance_and_history_roots_skip_pr_application_ci_and_full(self):
        paths = [
            "docs/governance/product/PROJECT_NORTH_STAR_AND_MVP_v1.3.0.md",
            "docs/governance/product/00_PLATFORM_v1.13.0.md",
            "docs/governance/product/01_DECISIONS_v1.13.0.md",
            "docs/governance/architecture/03_ARCHITECTURE_v1.1.1.md",
            "docs/governance/domain/04_DOMAIN_MAP_v1.2.0.md",
            "docs/governance/roadmap/05_ROADMAP_v1.2.5.md",
            "docs/governance/supporting/PLATFORM_OPERATING_MODEL_v1.3.0.md",
            "docs/governance/supporting/ENGINEERING_STANDARDS_v1.0.1.md",
            "docs/governance/supporting/DELIVERY_GOVERNANCE_STANDARD_v1.1.0.md",
            "docs/governance/CURRENT_GOVERNANCE_ROUTER.json",
            "docs/history/CURRENT_AUTHORITY_MANIFEST_v1.0.0.json",
            "docs/history/02_OPEN_WORK_v1.2.90.md",
            "docs/history/platform/archive/00_PLATFORM_v1.12.0.md",
            "docs/history/delivery-packs/live_replay/deep/archive/previous.md",
        ]
        for path in paths:
            with self.subTest(path=path):
                self.assertEqual("governance", classify_path(path))
                self.assertEqual(
                    {"application_changes": False},
                    _route([path]),
                )

    def test_delivery_development_and_python_regressions_skip_full(self):
        paths = [
            "docs/delivery/jit/identity/IDENTITY_JIT.md",
            "docs/delivery/feature-contracts/FP-001/FEATURE_CONTRACT.md",
            "docs/delivery/proof/FP-001/TRACER_BULLET.md",
            "docs/delivery/execution/p8-05-registration-jit-spec.md",
            "docs/delivery/content-evidence/verification-messages/evidence.json",
            "docs/delivery/CURRENT_DELIVERY_ROUTER.json",
            "docs/README.md",
            "tests/test_application_regression.py",
            "tests/test_delivery_contract_regression.py",
            "tests/test_foundation_smoke.py",
            "tests/test_foundation_lane_routing.py",
            "lib/new_you/accounts.ex",
            "priv/repo/migrations/20261101000000_example.exs",
        ]
        for path in paths:
            with self.subTest(path=path):
                self.assertEqual("application", classify_path(path))
                self.assertEqual(
                    {"application_changes": True},
                    _route([path]),
                )

    def test_deep_application_lane_is_limited_to_code_and_dependency_inputs(self):
        for path in [
            "docs/delivery/jit/identity/IDENTITY_JIT.md",
            "tests/test_application_regression.py",
            "test/new_you/accounts_test.exs",
        ]:
            with self.subTest(path=path):
                self.assertFalse(classify_deep_application_changes([path]))

        for path in [
            "lib/new_you/accounts.ex",
            "priv/repo/migrations/20261101000000_example.exs",
            "mix.exs",
            "mix.lock",
            ".tool-versions",
        ]:
            with self.subTest(path=path):
                self.assertTrue(classify_deep_application_changes([path]))

    def test_full_machinery_and_provenance_tests_skip_pr_full(self):
        paths = [
            "tools/foundation_integrity_routing.py",
            "tools/foundation_integrity_audit.py",
            "tools/foundation_integrity_smoke.py",
            "tools/run_foundation_full_tests.py",
            "tests/foundation_test_support.py",
            "tests/test_foundation_full.py",
            "tests/test_foundation_integrity_audit.py",
            "tests/test_historical_scope.py",
            ".github/workflows/foundation-integrity.yml",
            ".github/workflows/foundation-full.yml",
        ]
        for path in paths:
            with self.subTest(path=path):
                self.assertEqual("governance", classify_path(path))
                self.assertEqual({"application_changes": False}, _route([path]))

    def test_unknown_document_paths_fail_closed(self):
        for path in ["docs/unclassified/example.md", "docs/00_platform/legacy.md"]:
            with self.subTest(path=path):
                self.assertEqual("unknown", classify_path(path))
                with self.assertRaises(ValueError):
                    _route([path])

    def test_path_escapes_and_backslashes_fail_closed(self):
        for path in ["../lib/x.ex", "/lib/x.ex", r"lib\x.ex"]:
            with self.subTest(path=path):
                self.assertEqual("unknown", classify_path(path))

    def test_empty_change_range_fails_closed(self):
        with self.assertRaises(ValueError):
            _route([])


class EventRoutingTests(unittest.TestCase):
    """Event ranges fail closed when routing cannot be established."""

    def _repo(self, directory: str):
        root = Path(directory)

        def git(*args: str) -> str:
            return subprocess.run(["git", *args], cwd=root, check=True, capture_output=True, text=True).stdout.strip()

        git("init", "--quiet", "-b", "main")
        git("config", "user.email", "routing@example.invalid")
        git("config", "user.name", "Routing Test")
        # This throwaway synthetic repository never uses delivery signing credentials.
        git("config", "--local", "commit.gpgsign", "false")
        (root / "lib").mkdir()
        (root / "lib/app.ex").write_text("defmodule App do\nend\n", encoding="utf-8")
        (root / "docs/governance/product").mkdir(parents=True)
        (root / "docs/governance/product/authority.md").write_text("v1\n", encoding="utf-8")
        git("add", ".")
        git("commit", "--quiet", "-m", "baseline")
        return root, git

    def test_synthetic_commits_do_not_use_ambient_signing_credentials(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            fixture = root / "fixture"
            fixture.mkdir()
            policy = root / "synthetic-gitconfig"
            policy.write_text(
                "[commit]\n\tgpgsign = true\n[gpg]\n\tformat = ssh\n"
                f'[gpg "ssh"]\n\tprogram = "{root / "absent-synthetic-signer"}"\n'
                f'[user]\n\tsigningKey = "{root / "absent-synthetic-key"}"\n',
                encoding="utf-8",
            )
            original_policy = policy.read_bytes()
            with patch.dict(os.environ, {
                "GIT_CONFIG_GLOBAL": str(policy), "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_COUNT": "0"
            }):
                repo, git = self._repo(str(fixture))
                self.assertEqual("true", git("config", "--global", "--bool", "commit.gpgsign"))
                self.assertEqual("false", git("config", "--local", "--bool", "commit.gpgsign"))
                base = git("rev-parse", "HEAD")
                self.assertNotIn("\ngpgsig ", git("cat-file", "commit", base))
                (repo / "lib/app.ex").write_text("defmodule App2 do\nend\n", encoding="utf-8")
                git("commit", "--quiet", "-am", "application change")
                head = git("rev-parse", "HEAD")
                self.assertNotIn("\ngpgsig ", git("cat-file", "commit", head))
                self.assertEqual({"application_changes": True}, classify_event("pull_request", base, head, str(repo)))
            self.assertEqual(original_policy, policy.read_bytes())

    def test_manual_dispatch_is_not_a_supported_foundation_full_event(self):
        with self.assertRaises(ValueError):
            classify_event("workflow_dispatch", "", "", str(ROOT))

    def test_unknown_push_range_fails_closed_for_all_selected_lanes(self):
        with self.assertRaises(ValueError):
            classify_deep_event("push", "", "", str(ROOT))

    def test_unreadable_and_empty_event_ranges_fail_the_route(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = self._repo(directory)
            head = git("rev-parse", "HEAD")

            with self.subTest(range="unreadable"):
                with self.assertRaises(ValueError):
                    classify_event("pull_request", "0" * 40, head, str(root))

            with self.subTest(range="empty"):
                with self.assertRaises(ValueError):
                    classify_event("pull_request", head, head, str(root))

    def test_routing_cli_fails_with_a_clear_message_on_unknown_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = self._repo(directory)
            base = git("rev-parse", "HEAD")
            (root / "unclassified-authority.txt").write_text("unknown\n", encoding="utf-8")
            git("add", "unclassified-authority.txt")
            git("commit", "--quiet", "-m", "unclassified change")
            head = git("rev-parse", "HEAD")
            error = StringIO()

            with redirect_stderr(error):
                result = main(
                    [
                        "--event",
                        "pull_request",
                        "--base-sha",
                        base,
                        "--head-sha",
                        head,
                        "--root",
                        str(root),
                    ]
                )

            self.assertEqual(2, result)
            self.assertIn("CI lane routing failed: unclassified changed path", error.getvalue())

    def test_explicit_push_range_classification_remains_available(self):
        """Explicit push ranges remain classifiable, independent of workflow triggers."""
        with tempfile.TemporaryDirectory() as directory:
            root, git = self._repo(directory)
            git("checkout", "--quiet", "-b", "feature")
            (root / "lib/app.ex").write_text("defmodule App do\n  def run, do: :ok\nend\n", encoding="utf-8")
            git("commit", "--quiet", "-am", "application change")
            pr_head = git("rev-parse", "HEAD")
            git("checkout", "--quiet", "main")
            merge_base = git("rev-parse", "HEAD")
            git("merge", "--quiet", "--no-ff", "-m", "merge PR", "feature")
            merged = git("rev-parse", "HEAD")

            pull_request = classify_event("pull_request", merge_base, pr_head, str(root))
            self.assertEqual({"application_changes": True}, pull_request)

            post_merge = classify_event("push", merge_base, merged, str(root))
            self.assertEqual({"application_changes": True}, post_merge)
            self.assertTrue(post_merge["application_changes"])

    def test_governance_push_range_skips_full(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = self._repo(directory)
            base = git("rev-parse", "HEAD")
            (root / "docs/governance/product/authority.md").write_text("v2\n", encoding="utf-8")
            git("commit", "--quiet", "-am", "governance change")
            head = git("rev-parse", "HEAD")

            self.assertEqual(
                {"application_changes": False},
                classify_event("push", base, head, str(root)),
            )

    def test_unknown_push_range_fails_route(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = self._repo(directory)
            base = git("rev-parse", "HEAD")
            (root / "unclassified-authority.txt").write_text("unknown\n", encoding="utf-8")
            git("add", "unclassified-authority.txt")
            git("commit", "--quiet", "-m", "unclassified change")
            head = git("rev-parse", "HEAD")

            with self.assertRaises(ValueError):
                classify_event("push", base, head, str(root))

    def test_pull_request_with_governance_change_skips_full_from_exact_diff(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = self._repo(directory)
            base = git("rev-parse", "HEAD")
            git("checkout", "--quiet", "-b", "governed")
            (root / "docs/governance/product/authority.md").write_text("v2\n", encoding="utf-8")
            git("commit", "--quiet", "-am", "governance change")
            head = git("rev-parse", "HEAD")
            self.assertEqual(
                {"application_changes": False},
                classify_event("pull_request", base, head, str(root)),
            )


class TopologyTests(unittest.TestCase):
    """The lane topology is physically split and wired through native reusable workflows."""

    def test_nightly_hardening_is_main_only_cold_and_separate_from_pr_checks(self):
        workflow = (WORKFLOWS / "nightly-hardening.yml").read_text(encoding="utf-8")
        self.assertIn("  schedule:", workflow)
        self.assertIn("    - cron: '0 2 * * *'\n      timezone: Africa/Johannesburg", workflow)
        self.assertNotIn("  workflow_dispatch:", workflow)
        self.assertNotIn("  push:", workflow)
        self.assertNotIn("  pull_request:", workflow)
        self.assertEqual(2, workflow.count("if: github.ref == 'refs/heads/main'"))
        self.assertIn("uses: ./.github/workflows/foundation-full.yml", workflow)
        self.assertIn("run: mix check.deep", workflow)
        self.assertNotIn("actions/cache", workflow)
        full = (WORKFLOWS / "foundation-full.yml").read_text(encoding="utf-8")
        self.assertNotIn("actions/cache", full)
        self.assertNotIn("workflow_dispatch:", full)
        integrity = (WORKFLOWS / "foundation-integrity.yml").read_text(encoding="utf-8")
        self.assertNotIn("foundation-full:", integrity)
        self.assertNotIn("nightly-hardening", integrity)

    def test_required_entry_point_keeps_name_and_has_no_full_lane(self):
        workflow = (WORKFLOWS / "foundation-integrity.yml").read_text(encoding="utf-8")
        self.assertIn("name: Foundation Integrity", workflow)
        self.assertIn("PR_NUMBER: ${{ github.event.pull_request.number }}", workflow)
        self.assertIn("uses: ./.github/workflows/application-ci.yml", workflow)
        self.assertIn("needs.route.outputs.application_changes == 'true'", workflow)
        self.assertNotIn("foundation_full", workflow)
        self.assertNotIn("foundation-full.yml", workflow)

    def test_application_ci_runs_canonical_gates_and_never_historical_full(self):
        workflow = (WORKFLOWS / "application-ci.yml").read_text(encoding="utf-8")
        self.assertIn("run: mix check.static\n", workflow)
        self.assertIn("tools.exunit_ci execute", workflow)
        self.assertIn("run: mix check.deep", workflow)
        lowered = workflow.lower()
        self.assertNotIn("foundation_full", lowered)
        self.assertNotIn("foundation_integrity", lowered)
        self.assertNotIn("redis", lowered)
        self.assertNotIn("dev_database", lowered)

    def test_application_ci_uses_isolated_test_database_contract(self):
        workflow = (WORKFLOWS / "application-ci.yml").read_text(encoding="utf-8")
        self.assertIn('TEST_DATABASE_PORT: "55433"', workflow)
        self.assertIn("TEST_DATABASE_USERNAME: new_you_test", workflow)
        self.assertIn("CREATE ROLE new_you_test LOGIN NOSUPERUSER NOCREATEDB", workflow)
        self.assertNotIn("DEV_DATABASE", workflow)

    def test_foundation_full_is_called_only_by_nightly_and_keeps_historical_checks(self):
        workflow = (WORKFLOWS / "foundation-full.yml").read_text(encoding="utf-8")
        self.assertIn("workflow_call:", workflow)
        self.assertNotIn("workflow_dispatch:", workflow)
        self.assertNotIn("pull_request:", workflow)
        self.assertNotIn("push:", workflow)
        self.assertIn("python tools/run_foundation_full_tests.py", workflow)
        self.assertIn("tools/foundation_integrity_audit.py --manifest docs/history/CURRENT_AUTHORITY_MANIFEST_v1.0.0.json --json", workflow)
        callers = [
            path.name
            for path in WORKFLOWS.glob("*.yml")
            if "uses: ./.github/workflows/foundation-full.yml"
            in path.read_text(encoding="utf-8")
        ]
        self.assertEqual(["nightly-hardening.yml"], callers)


    def test_foundation_full_provisions_pinned_beam_before_historical_tests(self):
        workflow = (WORKFLOWS / "foundation-full.yml").read_text(encoding="utf-8")
        setup_beam = (
            "      - name: Set up Erlang and Elixir from .tool-versions\n"
            "        uses: erlef/setup-beam@v1\n"
            "        with:\n"
            "          version-file: .tool-versions\n"
            "          version-type: strict\n"
        )
        self.assertEqual(1, workflow.count(setup_beam))
        self.assertLess(
            workflow.index(setup_beam),
            workflow.index("run: python tools/run_foundation_full_tests.py"),
        )


class NonExecutableDocumentationRoutingTests(unittest.TestCase):
    def test_exact_allowlist_and_pr236_regression(self):
        paths = ['AGENTS.md', '.devcore/README.md',
                 '.agents/skills/ticket-implement/SKILL.md',
                 '.agents/skills/code-change-verification/SKILL.md',
                 '.agents/skills/project-implementation/SKILL.md',
                 'docs/development/foundation-integrity-ci.md',
                 'docs/development/foundation-integrity-merge-gate.md',
                 'docs/development/knowledge/README.md',
                 'docs/development/knowledge/history/pr-236.json']
        for path in paths:
            with self.subTest(path=path):
                self.assertEqual('documentation', classify_path(path, pr_number=236))
                self.assertFalse(classify_deep_application_changes([path]))
                self.assertFalse(classify_hex_audit_changes([path]))
                self.assertEqual({'application_changes': False}, classify_changed_paths([path], pr_number=236))
        self.assertEqual({'application_changes': False}, classify_changed_paths([
            '.devcore/README.md', 'AGENTS.md', 'docs/development/knowledge/history/pr-236.json'], pr_number=236))

    def test_only_current_pr_history_record_can_use_reduced_lane(self):
        path = 'docs/development/knowledge/history/pr-236.json'
        self.assertEqual({'application_changes': False}, classify_changed_paths([path], pr_number=236))
        self.assertEqual({'application_changes': True}, classify_changed_paths([path], pr_number=237))
        self.assertEqual({'application_changes': True}, classify_changed_paths([path]))

    def test_markdown_and_json_are_not_blanket_exemptions(self):
        for path in ['docs/development/example.md', '.agents/skills/unknown/SKILL.md',
                     '.devcore/bootstrap.sh', 'docs/development/knowledge/identity.registration.json',
                     'docs/development/knowledge/history/arbitrary.json',
                     'docs/development/knowledge/history/pr-0.json',
                     'docs/development/knowledge/history/nested/pr-236.json']:
            with self.subTest(path=path):
                self.assertEqual({'application_changes': True}, classify_changed_paths([path], pr_number=236))
        for path in ['lib/app.ex', 'test/app_test.exs', 'priv/repo/migrations/x.exs',
                     'mix.exs', 'mix.lock', '.devcore/script.sh', '.github/workflows/application-ci.yml']:
            with self.subTest(path=path):
                self.assertEqual({'application_changes': True}, _route(['AGENTS.md', path]))
        with self.assertRaises(ValueError):
            _route(['AGENTS.md', 'unknown.txt'])

    def test_deleted_renamed_executable_or_symlinked_allowlisted_docs_fail_closed(self):
        for operation in ('delete', 'rename', 'executable', 'symlink'):
            with self.subTest(operation=operation), tempfile.TemporaryDirectory() as directory:
                root, git = EventRoutingTests()._repo(directory)
                (root / 'AGENTS.md').write_text('contract\n')
                git('add', '.')
                git('commit', '--quiet', '-m', 'instruction baseline')
                base = git('rev-parse', 'HEAD')
                if operation == 'delete':
                    (root / 'AGENTS.md').unlink()
                elif operation == 'rename':
                    git('mv', 'AGENTS.md', 'README.md')
                elif operation == 'executable':
                    (root / 'AGENTS.md').chmod(0o755)
                else:
                    (root / 'AGENTS.md').unlink()
                    (root / 'AGENTS.md').symlink_to('lib/app.ex')
                git('add', '-A')
                git('commit', '--quiet', '-m', operation)
                with self.assertRaises(ValueError):
                    classify_event('pull_request', base, git('rev-parse', 'HEAD'), str(root))

    def test_event_history_skip_is_bound_to_pr_number(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = EventRoutingTests()._repo(directory)
            base = git('rev-parse', 'HEAD')
            record = root / 'docs/development/knowledge/history/pr-236.json'
            record.parent.mkdir(parents=True)
            record.write_text('{}')  # Routing only; Smoke rejects invalid provenance.
            git('add', '.')
            git('commit', '--quiet', '-m', 'history')
            head = git('rev-parse', 'HEAD')
            for number, expected in ((236, False), (237, True), (None, True)):
                with self.subTest(pr_number=number):
                    self.assertEqual({'application_changes': expected},
                                     classify_event('pull_request', base, head, str(root), pr_number=number))

    def test_regular_instruction_edit_can_skip_application_ci(self):
        with tempfile.TemporaryDirectory() as directory:
            root, git = EventRoutingTests()._repo(directory)
            base = git('rev-parse', 'HEAD')
            (root / 'AGENTS.md').write_text('contract\n')
            git('add', '.')
            git('commit', '--quiet', '-m', 'non-executable instructions')
            self.assertEqual({'application_changes': False},
                             classify_event('pull_request', base, git('rev-parse', 'HEAD'), str(root)))


class HistoricalDocumentationRoutingTests(unittest.TestCase):
    def test_live_github_path_snapshots_231_233_236(self):
        # Captured using pulls/{number}/files on 2026-11-14. The previous
        # router selected Application CI for each. README remains outside the
        # reviewed allowlist, so #231 is deliberately a negative fixture.
        fixtures = {
            231: (['.agents/skills/code-change-verification/SKILL.md', 'AGENTS.md',
                   'README.md', 'docs/development/knowledge/history/pr-231.json'], True),
            233: (['.agents/skills/code-change-verification/SKILL.md',
                   '.agents/skills/ticket-implement/SKILL.md', 'AGENTS.md',
                   'docs/development/knowledge/history/pr-233.json'], False),
            236: (['.devcore/README.md', 'AGENTS.md',
                   'docs/development/knowledge/history/pr-236.json'], False),
        }
        for number, (paths, required) in fixtures.items():
            with self.subTest(pr=number):
                self.assertEqual({'application_changes': required}, classify_changed_paths(paths, pr_number=number))


if __name__ == "__main__":
    unittest.main()
