"""Synthetic policy projection and positive admin witness regression controls."""
import copy
from datetime import datetime, timedelta, timezone
from email.utils import format_datetime
import json
import unittest

from tools import merge_group_policy as p


def ruleset(rid, name, branch):
    review = {"allowed_merge_methods": ["merge"], "required_approving_review_count": 1,
              "require_code_owner_review": True, "dismiss_stale_reviews_on_push": True,
              "require_last_push_approval": True, "required_review_thread_resolution": True}
    check = {"context": "Foundation Integrity"}
    if branch == p.PILOT:
        check["integration_id"] = 15368
    rows = [{"type": "pull_request", "parameters": review},
            {"type": "required_status_checks", "parameters": {
                "do_not_enforce_on_create": False,
                "strict_required_status_checks_policy": branch == "main",
                "required_status_checks": [check]}},
            {"type": "non_fast_forward"}, {"type": "deletion"}]
    if branch == p.PILOT:
        rows.append({"type": "merge_queue", "parameters": dict(p.REST_CONFIG)})
    rule = {"id": rid, "node_id": f"rules-node-{rid}", "name": name, "source": p.REPO,
            "source_type": "Repository", "target": "branch", "enforcement": "active",
            "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH" if branch == "main"
                                                   else f"refs/heads/{p.PILOT}"], "exclude": []}},
            "rules": rows, "created_at": "2026-12-29T10:00:00+02:00",
            "updated_at": "2026-12-30T09:00:00.168+02:00",
            "bypass_actors": [], "current_user_can_bypass": "never"}
    effective = [{**copy.deepcopy(row), "ruleset_id": rid, "ruleset_source": p.REPO,
                  "ruleset_source_type": "Repository"} for row in rows]
    return rule, effective


def fixture(queue_id="queue-1"):
    main_rule, main_effective = ruleset(p.MAIN_ID, "Main strict", "main")
    pilot_rule, pilot_effective = ruleset(123, "Pilot isolated", p.PILOT)
    return dict(repo={"id": p.REPO_ID, "full_name": p.REPO, "visibility": "public",
                      "private": False, "default_branch": "main"},
                main_branch={"name": "main", "protected": True},
                main_rule=main_rule, main_effective=main_effective,
                pilot_branch={"name": p.PILOT, "protected": True},
                pilot_rule=pilot_rule, pilot_effective=pilot_effective,
                queue_id=queue_id)


def public_fixture(data=None):
    result = copy.deepcopy(data if data is not None else fixture())
    for row in (result["main_rule"], result["pilot_rule"]):
        del row["bypass_actors"]
        del row["current_user_can_bypass"]
    return result


class PilotPolicyTest(unittest.TestCase):
    def test_fresh_authenticated_http_metadata_rejects_cached_stale_or_ambiguous(self):
        now = datetime(2026, 12, 31, 5, 38, 0, tzinfo=timezone.utc)
        headers = {"Date": format_datetime(now, usegmt=True),
                   "Cache-Control": "private, max-age=60, s-maxage=60",
                   "X-GitHub-Request-Id": "request-1"}
        def response(h, first="HTTP/2.0 200 OK", body=b'{"valid":true}'):
            return ("\r\n".join([first, *(f"{k}: {v}" for k, v in h.items())])+"\r\n\r\n").encode()+body
        self.assertEqual(p.checked_http_json(response(headers), now), {"valid": True})
        self.assertEqual(p.checked_http_json(response({**headers, "Age": "0"}), now), {"valid": True})
        cases = [
            response({**headers, "Date": format_datetime(now-timedelta(seconds=61), usegmt=True)}),
            response({**headers, "Date": format_datetime(now+timedelta(seconds=5), usegmt=True)}),
            response({**headers, "Cache-Control": "public, max-age=60"}),
            response({**headers, "Age": "1"}),
            response({**headers, "X-Cache": "HIT"}),
            response({k:v for k,v in headers.items() if k!="Date"}),
            response({k:v for k,v in headers.items() if k!="X-GitHub-Request-Id"}),
            response({**headers, "date": headers["Date"]}),
            response(headers, first="HTTP/2.0 304 Not Modified"),
            response(headers, body=b'{"x":1,"x":2}'),
            response(headers, body=b'{"x":NaN}'),
        ]
        for raw in cases:
            with self.subTest(raw=raw), self.assertRaises(ValueError):
                p.checked_http_json(raw, now)

    def test_public_omission_never_creates_admin_claim(self):
        data = fixture()
        witness = p.capture(**data, admin=True, actor=p.ADMIN)
        public = p.capture(**public_fixture(data))
        self.assertEqual(public["schema"], p.PUBLIC_KIND)
        self.assertNotIn("admin", public)
        for key in ("main", "pilot"):
            self.assertNotIn("bypass_actors", public[key])
            self.assertNotIn("current_user_can_bypass", public[key])
            self.assertNotIn("admin_sha256", public[key])
        self.assertEqual(p.verify_policy(witness, public), witness)
        with self.assertRaises(ValueError):
            p.verify_policy(public, public)
        with self.assertRaises(ValueError):
            p.verify_policy(None, public)

    def test_wrong_or_unavailable_admin_evidence_fails(self):
        for key, mutation in (
            ("wrong caller", lambda d: d.update(actor={"login": "JC-Agents", "id": 355419376})),
            ("missing bypass", lambda d: d["main_rule"].pop("bypass_actors")),
            ("missing caller", lambda d: d["pilot_rule"].pop("current_user_can_bypass")),
            ("nonempty bypass", lambda d: d["pilot_rule"].update(bypass_actors=[{"actor_id": 1}])),
            ("caller can bypass", lambda d: d["pilot_rule"].update(current_user_can_bypass="always")),
        ):
            with self.subTest(key=key):
                data = fixture()
                data.update(admin=True, actor=dict(p.ADMIN))
                mutation(data)
                with self.assertRaises(ValueError):
                    p.capture(**data)

    def test_visible_privileged_contradictions_are_not_discarded(self):
        data = public_fixture()
        data["main_rule"]["bypass_actors"] = []
        data["pilot_rule"]["current_user_can_bypass"] = "never"
        self.assertEqual(p.capture(**data), p.capture(**public_fixture()))
        for key,value in (("bypass_actors", [{"actor_id": 1}]), ("bypass_actors", None),
                          ("current_user_can_bypass", "always"), ("current_user_can_bypass", None)):
            with self.subTest(key=key,value=value):
                altered = public_fixture()
                altered["pilot_rule"][key] = value
                with self.assertRaisesRegex(ValueError, "contradictory"):
                    p.capture(**altered)

    def test_same_visible_rule_change_revision_invalidates_prior_witness(self):
        data = fixture()
        witness = p.capture(**data, admin=True, actor=p.ADMIN)
        public = public_fixture(data)
        public["pilot_rule"]["updated_at"] = "2026-12-30T07:00:00.168Z"
        self.assertEqual(p.verify_policy(witness, p.capture(**public)), witness)
        public["pilot_rule"]["updated_at"] = "2026-12-30T07:00:00.169Z"
        with self.assertRaisesRegex(ValueError, "stale"):
            p.verify_policy(witness, p.capture(**public))
        public["pilot_rule"]["updated_at"] = "2026-12-30T07:00:00.168Z"
        public["queue_id"] = "replacement-queue"
        with self.assertRaisesRegex(ValueError, "stale"):
            p.verify_policy(witness, p.capture(**public))

    def test_unknown_projection_missing_revision_and_effective_drift_fail(self):
        cases = (
            lambda d: d["pilot_rule"].pop("updated_at"),
            lambda d: d["pilot_rule"].update(unknown_policy="not ignored"),
            lambda d: d["pilot_rule"].update(updated_at="2026-12-30T07:00:00.168"),
            lambda d: d["pilot_rule"].update(updated_at="2026-12-30T07:00:00.1680001Z"),
            lambda d: d["pilot_effective"][0].update(ruleset_id=999),
            lambda d: d["pilot_effective"][0]["parameters"].update(require_review_thread_resolution=False),
            lambda d: d["main_rule"]["rules"].append({"type": "merge_queue"}),
            lambda d: d["pilot_branch"].update(protected=False),
        )
        for mutation in cases:
            data = public_fixture()
            mutation(data)
            with self.subTest(mutation=mutation), self.assertRaises(ValueError):
                p.capture(**data)

    def test_witness_hash_identity_and_admin_values_must_be_exact(self):
        witness = p.capture(**fixture(), admin=True, actor=p.ADMIN)
        public = p.capture(**public_fixture())
        for mutate in (
            lambda w: w["admin"].update(id=1),
            lambda w: w["pilot"].update(admin_sha256="0"*64),
            lambda w: w["pilot"].update(bypass_actors=[{"actor_id": 1}]),
            lambda w: w["pilot"].update(current_user_can_bypass="always"),
            lambda w: w["main"].update(projection_sha256="f"*64),
            lambda w: w["main"].pop("updated_at"),
        ):
            altered = copy.deepcopy(witness)
            mutate(altered)
            with self.subTest(mutate=mutate), self.assertRaises(ValueError):
                p.verify_policy(altered, public)


if __name__ == "__main__":
    unittest.main()
