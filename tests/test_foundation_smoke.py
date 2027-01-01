from __future__ import annotations

import hashlib
import json
import shutil
import tempfile
import unittest
from pathlib import Path

from tools.foundation_integrity_smoke import run_smoke_audit, validate_recovery_browser_copy


ROOT = Path(__file__).resolve().parents[1]
GOVERNANCE_ROUTER = Path("docs/governance/CURRENT_GOVERNANCE_ROUTER.json")
DELIVERY_ROUTER = Path("docs/delivery/CURRENT_DELIVERY_ROUTER.json")
RECOVERY_COPY_ID = "FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED"


class RecoveryBrowserCopyEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.governance = json.loads((ROOT / GOVERNANCE_ROUTER).read_bytes())
        self.delivery = json.loads((ROOT / DELIVERY_ROUTER).read_bytes())
        self.route = next(
            row for row in self.delivery["delivery_contracts"]
            if row["document_id"] == RECOVERY_COPY_ID
        )
        self.relative = Path(self.route["repository_path"])
        self.packet = json.loads((ROOT / self.relative).read_bytes())

    def test_accepts_exact_active_packet(self):
        self.assertIsNone(validate_recovery_browser_copy(ROOT, self.governance, self.delivery))

    def test_rejects_wrong_context_and_terminal_or_inactive_lifecycle(self):
        for field, value in [
            ("context", "production"),
            ("state", "candidate"),
            ("state", "withdrawn"),
            ("state", "superseded"),
        ]:
            with self.subTest(field=field, value=value):
                self.assertIn("lifecycle", self.validate_change(
                    lambda packet: packet["development_approval"].update({field: value})
                ))

    def test_rejects_missing_locale_and_rehashed_different_copy(self):
        def replace_text(packet):
            value = packet["candidate"]["copy_items"][0]["locales"]["en"]
            value.update(text="Changed", utf8_bytes=7, sha256=hashlib.sha256(b"Changed").hexdigest())

        self.assertIn("locale", self.validate_change(
            lambda packet: packet["candidate"]["copy_items"][0]["locales"].pop("af")
        ))
        self.assertIn("locale", self.validate_change(
            lambda packet: packet["candidate"]["copy_items"][0]["locales"]["en"].update(sha256="0" * 64)
        ))
        self.assertIn("candidate digest", self.validate_change(replace_text))

    def test_rejects_missing_stale_conflicting_and_replaced_approval_evidence(self):
        mutations = [
            lambda receipts: receipts.pop(),
            lambda receipts: receipts[0].update(candidate_sha256="0" * 64),
            lambda receipts: receipts.append(receipts[0]),
            lambda receipts: receipts[0].update(comment_id=receipts[1]["comment_id"]),
            lambda receipts: receipts[0].update(comment_sha256="0" * 64),
        ]
        for index, mutate in enumerate(mutations):
            with self.subTest(mutation=index):
                self.assertIn("approval provenance", self.validate_change(
                    lambda packet: mutate(packet["approval_receipts"])
                ))

    def test_rejects_a_changed_independent_technical_receipt(self):
        for field, value in [
            ("comment_id", "00000000-0000-0000-0000-000000000000"),
            ("comment_sha256", "0" * 64),
            ("reviewed_candidate_sha256", "0" * 64),
            ("disposition", "APPROVED FOR RELEASE"),
            ("not_a_github_approved_review", False),
        ]:
            with self.subTest(field=field):
                self.assertIn(
                    "independent technical receipt",
                    self.validate_change(
                        lambda packet: packet["independent_technical_review"].update(
                            {field: value}
                        )
                    ),
                )

    def test_rejects_unrouted_evidence_and_stale_product_authority(self):
        self.delivery["delivery_contracts"].remove(self.route)
        self.assertIn("route", validate_recovery_browser_copy(ROOT, self.governance, self.delivery))
        self.delivery["delivery_contracts"].append(self.route)
        product = next(row for row in self.governance["governing_documents"]
                       if row["document_id"] == "PLATFORM_PRODUCT_LAW")
        product["sha256"] = "0" * 64
        self.assertIn("Product authority", validate_recovery_browser_copy(ROOT, self.governance, self.delivery))

    def test_rejects_mismatched_route_digest(self):
        self.route["sha256"] = "0" * 64
        self.assertIn("route", validate_recovery_browser_copy(ROOT, self.governance, self.delivery))

    def test_rejects_changed_approval_envelope_even_with_matching_route_digest(self):
        self.assertIsNone(self.validate_change(lambda packet: None))
        mutations = [
            (None, "packet_id", "UNRELATED_COPY_APPROVAL"),
            (None, "version", "0.2.1"),
            ("source_candidate", "filename", "unrelated.json"),
            ("source_candidate", "encoding", "ASCII"),
            ("approval_source", "work_item", "WELL-999"),
            ("approval_source", "work_item_id", "unrelated"),
            ("approval_source", "attribution", "Four independent reviewers."),
            ("approval_source", "comment_digest_format", "Unverified comment digest."),
        ]
        for section, key, value in mutations:
            with self.subTest(section=section, key=key):
                expected_message = (
                    "Recovery browser copy approval version differs from the routed successor"
                    if section is None and key == "version"
                    else "Recovery browser copy approval envelope differs from the verified artifact"
                )
                self.assertEqual(
                    expected_message,
                    self.validate_change(
                        lambda packet: (packet if section is None else packet[section]).update(
                            {key: value}
                        )
                    ),
                )

    def validate_change(self, mutate):
        mutate(self.packet)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            evidence = root / self.relative
            evidence.parent.mkdir(parents=True)
            data = (json.dumps(self.packet, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
            evidence.write_bytes(data)
            # Keep route integrity valid so each assertion reaches the affected guard.
            route_digest = self.route["sha256"]
            self.route["sha256"] = hashlib.sha256(data).hexdigest()
            try:
                return validate_recovery_browser_copy(root, self.governance, self.delivery)
            finally:
                self.route["sha256"] = route_digest
                self.packet = json.loads((ROOT / self.relative).read_bytes())


class FoundationSmokeTests(unittest.TestCase):
    def test_fixture_includes_every_current_capability_source(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            for path in (ROOT / "docs/development/knowledge").glob("*.json"):
                knowledge = json.loads(path.read_text())
                if "capability_id" not in knowledge:
                    continue
                for source in knowledge["sources"]:
                    target = root / source["path"]
                    self.assertTrue(target.is_file(), source["path"])
                    self.assertEqual((ROOT / source["path"]).read_bytes(), target.read_bytes())

    def _fixture(self, directory: str) -> Path:
        root = Path(directory)
        shutil.copy2(ROOT / "AGENTS.md", root / "AGENTS.md")
        shutil.copy2(ROOT / "DESIGN.md", root / "DESIGN.md")
        (root / "assets/css").mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / "assets/css/design-tokens.css", root / "assets/css/design-tokens.css")
        (root / ".hallmark").mkdir()
        for record in ("log.json", "preflight.json"):
            shutil.copy2(ROOT / ".hallmark" / record, root / ".hallmark" / record)
        (root / ".devcore").mkdir()
        shutil.copy2(ROOT / ".devcore/README.md", root / ".devcore/README.md")
        for relative in ("docs/governance", "docs/delivery", "docs/history"):
            shutil.copytree(ROOT / relative, root / relative)
        shutil.copytree(ROOT / "docs/superpowers", root / "docs/superpowers")
        (root / "docs").mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / "docs/README.md", root / "docs/README.md")
        shutil.copytree(ROOT / "docs/development", root / "docs/development")
        # Copy complete governed fixture trees before individual capability
        # sources, which may include files inside these directories.
        shutil.copytree(ROOT / "tools/hex_audit", root / "tools/hex_audit")
        shutil.copytree(ROOT / "priv/resource_snapshots", root / "priv/resource_snapshots")
        shutil.copytree(ROOT / "priv/static/fonts", root / "priv/static/fonts")
        shutil.copytree(ROOT / ".agents/skills", root / ".agents/skills")
        # Capability JSON is active documentation with exact source references.
        for path in (ROOT / "docs/development/knowledge").glob("*.json"):
            knowledge = json.loads(path.read_text())
            if "capability_id" not in knowledge:
                continue
            for source in knowledge["sources"]:
                target = root / source["path"]
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / source["path"], target)
        (root / ".github/workflows").mkdir(parents=True, exist_ok=True)
        shutil.copy2(
            ROOT / ".github/workflows/foundation-integrity.yml",
            root / ".github/workflows/foundation-integrity.yml",
        )
        for workflow in ("application-ci.yml", "foundation-full.yml", "nightly-hardening.yml"):
            shutil.copy2(
                ROOT / ".github/workflows" / workflow,
                root / ".github/workflows" / workflow,
            )
        return root

    def _mutate_router(self, root: Path, relative: Path, mutate) -> None:
        path = root / relative
        router = json.loads(path.read_text(encoding="utf-8"))
        mutate(router)
        path.write_text(json.dumps(router, indent=2) + "\n", encoding="utf-8")

    def test_smoke_passes_both_current_routers(self):
        report = run_smoke_audit(ROOT)
        self.assertEqual("PASS", report["status"], report["findings"])
        self.assertGreater(report["assertion_count"], 0)

    def test_nuwe_jy_requires_separate_product_evidence(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            router = json.loads((root / GOVERNANCE_ROUTER).read_bytes())
            rows = router["governing_documents"]
            amendment = next(row for row in rows if row["document_id"] == "NUWE_JY_PRODUCT_AMENDMENT")
            path = root / amendment["repository_path"]
            original = path.read_bytes()
            path.unlink()
            self.assertEqual("FAIL", run_smoke_audit(root)["status"])
            path.write_bytes(original + b"changed")
            self.assertEqual("FAIL", run_smoke_audit(root)["status"])
            path.write_bytes(original)
            rows.remove(amendment)
            (root / GOVERNANCE_ROUTER).write_text(json.dumps(router))
            self.assertEqual("FAIL", run_smoke_audit(root)["status"])

    def test_smoke_rejects_missing_delivery_router(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            (root / DELIVERY_ROUTER).unlink()

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(any("delivery router" in item["message"].lower() for item in report["findings"]))

    def test_smoke_rejects_unresolved_rooted_document_reference(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            readme = root / "docs/delivery/README.md"
            readme.write_text(
                readme.read_text(encoding="utf-8")
                + "\nBroken current link: `docs/history/missing-evidence.md`.\n",
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_active_document_references" for item in report["findings"])
            )

    def test_pr_history_snapshots_do_not_become_current_source_references(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            path = root / "docs/development/knowledge/history/pr-9999.json"
            path.parent.mkdir(parents=True, exist_ok=True)
            snapshot = {"schema_version": 1, "pr": 9999,
                        "files": [{"path": "lib/deleted.ex", "old_path": "lib/renamed.ex"}],
                        "symbols": [{"path": "lib/deleted.ex"}]}
            path.write_text(json.dumps(snapshot))
            report = run_smoke_audit(root)
            self.assertEqual("PASS", report["status"], report["findings"])
            snapshot["repository_path"] = "docs/delivery/missing-current-contract.md"
            path.write_text(json.dumps(snapshot))
            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(any("missing-current-contract.md" in item["message"]
                                for item in report["findings"]))

            path.unlink()
            current = root / "docs/development/knowledge/current.json"
            current.write_text(json.dumps({"sources": [{"path": "lib/deleted.ex"}]}))
            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])

    def test_smoke_rejects_prefixed_repository_document_reference(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            readme = root / "docs/delivery/README.md"
            readme.write_text(
                readme.read_text(encoding="utf-8")
                + "\nMalformed migration path: `deep/docs/history/example.md`.\n",
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_active_document_references" for item in report["findings"])
            )

    def test_smoke_rejects_unresolved_relative_markdown_link(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            readme = root / "docs/delivery/README.md"
            readme.write_text(
                readme.read_text(encoding="utf-8")
                + "\nBroken relative link: [missing evidence](deep/missing-evidence.md).\n",
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_active_document_references" for item in report["findings"])
            )

    def test_smoke_rejects_document_reference_path_escape(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            readme = root / "docs/delivery/README.md"
            readme.write_text(
                readme.read_text(encoding="utf-8")
                + "\nEscaping path: `docs/delivery/../history/02_OPEN_WORK_v1.2.90.md`.\n",
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_active_document_references" for item in report["findings"])
            )

    def test_governance_router_cannot_route_into_delivery_or_history(self):
        for forbidden in ("docs/delivery/feature-contracts/example.md", "docs/history/example.md"):
            with self.subTest(path=forbidden), tempfile.TemporaryDirectory() as directory:
                root = self._fixture(directory)
                self._mutate_router(
                    root,
                    GOVERNANCE_ROUTER,
                    lambda router: router["governing_documents"].append(
                        {
                            "document_id": "CROSS_ROOT",
                            "canonical_filename": Path(forbidden).name,
                            "semver": "1.0.0",
                            "repository_path": forbidden,
                            "sha256": "0" * 64,
                        }
                    ),
                )

                report = run_smoke_audit(root)
                self.assertEqual("FAIL", report["status"])
                self.assertTrue(any("governance" in item["message"].lower() for item in report["findings"]))

    def test_delivery_router_cannot_route_into_governance_or_history(self):
        for forbidden in (
            "docs/governance/product/00_PLATFORM_v1.13.0.md",
            "docs/history/02_OPEN_WORK_v1.2.90.md",
        ):
            with self.subTest(path=forbidden), tempfile.TemporaryDirectory() as directory:
                root = self._fixture(directory)
                self._mutate_router(
                    root,
                    DELIVERY_ROUTER,
                    lambda router: router["delivery_contracts"].append(
                        {
                            "document_id": "CROSS_ROOT",
                            "contract_type": "jit",
                            "repository_path": forbidden,
                            "sha256": "0" * 64,
                        }
                    ),
                )

                report = run_smoke_audit(root)
                self.assertEqual("FAIL", report["status"])
                self.assertTrue(any("delivery" in item["message"].lower() for item in report["findings"]))

    def test_delivery_router_change_does_not_change_governance_routing(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            governance_path = root / GOVERNANCE_ROUTER
            before = governance_path.read_bytes()

            def add_delivery_route(router):
                added = dict(router["delivery_contracts"][0])
                added["document_id"] = "ADDITIONAL_DELIVERY_ROUTE"
                router["delivery_contracts"].append(added)

            self._mutate_router(root, DELIVERY_ROUTER, add_delivery_route)

            report = run_smoke_audit(root)
            self.assertEqual("PASS", report["status"], report["findings"])
            self.assertEqual(before, governance_path.read_bytes())

    def test_governance_router_excludes_delivery_and_plane_state(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            self._mutate_router(
                root,
                GOVERNANCE_ROUTER,
                lambda router: router.update(
                    {"delivery_contracts": [], "execution_authority": {"provider": "Plane"}}
                ),
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(any("boundary" in item["message"].lower() for item in report["findings"]))

    def test_smoke_requires_semantic_roots_and_plane_entrypoint(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            readme = root / "docs/README.md"
            readme.write_text("Old path only: docs/00_platform/README.md\n", encoding="utf-8")

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(any("documentation entrypoint" in item["message"].lower() for item in report["findings"]))

    def test_smoke_rejects_stale_current_readme_prose_but_ignores_historical_copy(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            readme = root / "docs/README.md"
            readme.write_text(
                readme.read_text(encoding="utf-8")
                + "\nProof classification remains NOT FINALISED.\n",
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_documentation_entrypoint_current_prose" for item in report["findings"])
            )

        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            historical = root / "docs/history/platform/README_PRE_SEMANTIC_ROOTS_2026-11-01.md"
            historical.write_text(
                historical.read_text(encoding="utf-8")
                + "\nProof classification remains NOT FINALISED in this frozen snapshot.\n",
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("PASS", report["status"], report["findings"])

    def test_smoke_rejects_stale_router_instructions_and_delivery_standard(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            agents = root / "AGENTS.md"
            agents.write_text(
                agents.read_text(encoding="utf-8").replace(
                    "architecture_references", "deep_reference_documents"
                ),
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_agents_architecture_references" for item in report["findings"])
            )

        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            router = json.loads((root / GOVERNANCE_ROUTER).read_text(encoding="utf-8"))
            standard = root / next(item["repository_path"] for item in router["supporting_documents"]
                                   if item["document_id"] == "DELIVERY_GOVERNANCE_STANDARD")
            standard.write_text(
                standard.read_text(encoding="utf-8").replace(
                    "docs/delivery/CURRENT_DELIVERY_ROUTER.json", "docs/governance/CURRENT_GOVERNANCE_ROUTER.json"
                ),
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_delivery_governance_router_model" for item in report["findings"])
            )

    def test_smoke_rejects_broken_current_identity_history_references(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            router = json.loads((root / DELIVERY_ROUTER).read_text(encoding="utf-8"))
            identity_route = next(
                entry for entry in router["delivery_contracts"]
                if entry["document_id"] == "FP001_IDENTITY_ACCESS_JIT"
            )
            identity = root / identity_route["repository_path"]
            identity.write_text(
                identity.read_text(encoding="utf-8").replace(
                    "docs/history/platform/archive/identity_promotions/",
                    "archive/identity_promotions/",
                ),
                encoding="utf-8",
            )

            report = run_smoke_audit(root)
            self.assertEqual("FAIL", report["status"])
            self.assertTrue(
                any(item["check"] == "smoke_identity_historical_routes" for item in report["findings"])
            )


if __name__ == "__main__":
    unittest.main()


class SmokeJobConditionTests(unittest.TestCase):
    _fixture = FoundationSmokeTests._fixture

    def test_missing_paystack_prerequisite_fails_topology(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            workflow = root / '.github/workflows/application-ci.yml'
            original = workflow.read_text()
            workflow.write_text(original.replace('paystack-fast, paystack-worker, paystack-postgres, paystack-repo-exit, workload, studio]',
                                                 'paystack-fast, paystack-postgres, workload, studio]'))
            report = run_smoke_audit(root)
            topology = next(check for check in report['checks'] if check['name'] == 'smoke_merge_gate_topology')
            self.assertEqual('FAIL', topology['status'])

    def test_missing_coverage_prerequisite_or_guard_fails_topology(self):
        for token in (', studio]', ' || "$STUDIO" != success', ' || "$WORKLOAD" != success', ' || "$REPO_EXIT" != success'):
            with self.subTest(token=token), tempfile.TemporaryDirectory() as directory:
                root = self._fixture(directory)
                workflow = root / ".github/workflows/application-ci.yml"
                original = workflow.read_text()
                self.assertIn(token, original)
                workflow.write_text(original.replace(token, "]" if token.endswith("]") else "", 1))
                report = run_smoke_audit(root)
                topology = next(check for check in report["checks"]
                                if check["name"] == "smoke_merge_gate_topology")
                self.assertEqual("FAIL", topology["status"])

    def test_parser_step_may_be_conditional_but_smoke_job_must_always_run(self):
        with tempfile.TemporaryDirectory() as directory:
            root = self._fixture(directory)
            workflow = root / '.github/workflows/foundation-integrity.yml'
            original = workflow.read_text()
            self.assertIn("        if: steps.knowledge_parser.outputs.parser_required == 'true'", original)
            report = run_smoke_audit(root)
            topology = next(check for check in report['checks'] if check['name'] == 'smoke_merge_gate_topology')
            self.assertEqual('PASS', topology['status'])
            workflow.write_text(original.replace('  foundation-smoke:\n', '  foundation-smoke:\n    if: false\n'))
            report = run_smoke_audit(root)
            topology = next(check for check in report['checks'] if check['name'] == 'smoke_merge_gate_topology')
            self.assertEqual('FAIL', topology['status'])
