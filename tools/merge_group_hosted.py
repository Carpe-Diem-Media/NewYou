"""Read-only hosted half of the isolated WELL-571 dual required-check pilot.

The default workflow token cannot authenticate complete native membership.
Only the independently installed App owns the live queue authority check.
The runner still checks its own immutable event and accessible source, review,
rule, ref and inventory facts. No private credential or check write is used.
"""
from __future__ import annotations

from datetime import datetime, timezone
import subprocess
import time

from tools import merge_group_broker_contract as contract, merge_group_ci as q, merge_group_policy as p

APP_ENV = "NEWYOU_QUEUE_AUTHORITY_APP"
WAIT_SECONDS = 180
POLL_SECONDS = 5
# The observed default token permits identity only, not queue entries.
QUEUE_ID_QUERY = """
query($owner:String!, $name:String!, $branch:String!) {
 repository(owner:$owner,name:$name) {
  databaseId nameWithOwner
  mainQueue: mergeQueue(branch:"main") { id }
  mergeQueue(branch:$branch) { id }
 }
}
"""


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def configured_app(env):
    # Explicit non-secret, owner-configured App identity. In particular, no
    # placeholder or workflow-provided default is considered an installed App.
    return contract.app_config(q.strict_json(env.get(APP_ENV, "")))


def now_utc():
    return datetime.now(timezone.utc)


class HostedProvider(q.GitHub):
    """Only authenticated runner-visible data; no full membership query."""

    def queue(self):
        raise ValueError("hosted token does not establish complete native membership")

    def queue_id(self):
        try:
            value = q.strict_json(subprocess.check_output(
                ["gh", "api", "graphql", "-f", "query=" + QUEUE_ID_QUERY,
                 "-f", "owner=Carpe-Diem-Media", "-f", "name=NewYou", "-f", "branch=" + q.PILOT],
                text=True, stderr=subprocess.DEVNULL, timeout=30))
        except (subprocess.SubprocessError, OSError) as exc:
            raise ValueError("minimal native queue identity unavailable") from exc
        require(not value.get("errors"), "minimal native queue identity unavailable")
        repo = value["data"]["repository"]
        require(repo.get("databaseId") == q.REPO_ID and repo.get("nameWithOwner") == q.REPO
                and "mainQueue" in repo and repo["mainQueue"] is None
                and isinstance(repo.get("mergeQueue"), dict)
                and set(repo["mergeQueue"]) == {"id"} and q.text(repo["mergeQueue"]["id"]),
                "wrong or missing live pilot queue identity")
        return repo["mergeQueue"]["id"]

    def api(self, *args):
        # Bound pilot reviews and files fit a complete first page (strictly
        # fewer than 100). Unknown pagination never turns into a positive read.
        require(len(args) == 1 and isinstance(args[0], str) and args[0].startswith(f"repos/{q.REPO}/"),
                "unexpected hosted queue REST read")
        return self.fresh(args[0])

    def pages(self, path):
        rows = self.api(f"repos/{q.REPO}/{path}")
        require(isinstance(rows, list) and len(rows) < 100, "bounded pilot provider list incomplete")
        return rows

    def checks(self, group):
        require(q.valid_sha(group), "wrong group check selector")
        return self.api(f"repos/{q.REPO}/commits/{group}/check-runs"
                        "?check_name=NewYou%20Queue%20Authority&filter=all&per_page=100")


def provider_commit(provider, sha):
    commit = provider.commit(sha)
    require(commit.get("sha") == sha and q.valid_sha(commit.get("commit", {}).get("tree", {}).get("sha"))
            and isinstance(commit.get("parents"), list), "immutable provider commit unavailable")
    parents = [row.get("sha") for row in commit["parents"]]
    require(all(q.valid_sha(v) for v in parents), "provider commit parents unavailable")
    return sha, commit["commit"]["tree"]["sha"], parents


def genuine_event(payload, env, checked, provider, read_commit=q.checkout_commit):
    """Authenticate early identity only, never label it queue authorization."""
    configured_app(env)
    identity = q.event_identity(payload, env, checked)
    current_job = {"route": q.ROUTE_JOB, "foundation-integrity": q.FOUNDATION_JOB}.get(env.get("GITHUB_JOB"))
    require(current_job is not None, "genuine event capture/recheck is not the expected hosted job")
    start = q.run_context(identity, provider, required_job=current_job)
    event = contract.event_from_actual(payload, env, checked, start.isoformat())
    require(provider.ref(identity["group_ref"].removeprefix("refs/")) == identity["sha"],
            "genuine native group ref absent or stale")
    root = provider.ref("heads/" + q.PILOT)
    q.merge_spine(root, checked, read_commit)
    actual_run = provider.run(event["run"])
    active = q.active_job_observation(actual_run, provider, required_job=current_job)
    contract.verify_event(event, actual_run, provider_commit(provider, event["sha"]), active, current_job)
    return event


def pinned(payload, env, checked, value):
    """Immutable identity guard for application/Studio jobs with no check write."""
    app = configured_app(env)
    binding = contract.validate_broker_binding(q.strict_json(value), app["id"])
    identity = q.event_identity(payload, env, checked)
    require(all(p.same(binding[k], v) for k, v in identity.items() if k != "kind")
            and binding["entries"][-1]["source_head"] == checked[2][1],
            "checkout/run differs from the exact broker-approved group")
    return binding


def current_proof(provider, app, event, clock=now_utc):
    return contract.select_pending(provider.checks(event["sha"]), app, event, clock())


def wait_for_authority(provider, app, event, *, clock=now_utc, monotonic=time.monotonic, sleep=time.sleep):
    """Wait only for the initial absent check, never for success/invalid authority.

    The route event artifact has already been uploaded before this call. A
    wrong, duplicate, stale, terminal, or replaced check is an immediate hold.
    """
    begun = monotonic()
    while True:
        require(q.run_context(event, provider, required_job=q.ROUTE_JOB) == contract.when(event["run_started_at"])
                and provider.ref(event["group_ref"].removeprefix("refs/")) == event["sha"],
                "actual group changed while waiting for authority")
        listing = provider.checks(event["sha"])
        elapsed = monotonic() - begun
        require(0 <= elapsed < WAIT_SECONDS, "independent queue authority did not arrive within bounded wait")
        empty = (isinstance(listing, dict) and type(listing.get("total_count")) is int
                 and listing["total_count"] == 0 and listing.get("check_runs") == [])
        if not empty:
            return contract.select_pending(listing, app, event, clock())
        sleep(min(POLL_SECONDS, WAIT_SECONDS - elapsed))


def _admission(proof, app, event, clock):
    contract.proof_shape(proof)
    return contract.validate_authority(proof["authority"], app, event, clock())


def recheck(binding, initial, provider, app, event, *, clock=now_utc, monotonic=time.monotonic,
            read_commit=q.checkout_commit, change=q.pilot_change):
    """Independently revalidate accessible facts and the same current App witness.

    No synthetic queue rows: the App alone attests active entry IDs/order.
    Exact checkout spine, source PRs, signatures, reviews, policies and holds
    are corroborated again here before the required Foundation can succeed.
    """
    contract.match_event(binding, event, app)
    contract.proof_shape(initial)
    require(p.same(initial["authority"]["binding"], binding)
            and p.same(initial["authority"]["app"], app), "initial App proof is for another group")
    began = monotonic()
    current = current_proof(provider, app, event, clock)
    contract.recheck_pending(initial, current)
    authority = _admission(current, app, event, clock)
    witness = authority["observation"]
    start = q.run_context(binding, provider)
    root = provider.ref("heads/" + q.PILOT)
    require(root == witness["current_base"] and provider.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"],
            "live target or group ref differs from current App observation")
    require(provider.queue_id() == binding["queue_id"], "native queue identity changed")
    public = provider.broker_rules(binding["queue_id"], app["id"])
    certified = p.verify_broker_policy(binding["policy"], public, app["id"])
    verifier = lambda w, o: p.verify_broker_policy(w, o, app["id"])
    entries = binding["entries"]
    landed = len(witness["landed_prefix"])
    for position, expected in enumerate(entries):
        node = {k: expected[k] for k in ("candidate", "tree", "base", "source_head")}
        require(read_commit(node["candidate"]) ==
                (node["candidate"], node["tree"], [node["base"], node["source_head"]]) and
                provider_commit(provider, node["candidate"]) ==
                (node["candidate"], node["tree"], [node["base"], node["source_head"]]),
                "immutable native member spine differs")
        if position < landed:
            q.verify_landed_with_policy(expected, provider, start, public, certified, contract.SCOPE_KIND, verifier)
            require(change(node) == (expected["path"], expected["blob"]),
                    "landed prefix has different exact source/test blob")
            signed = provider.commit(node["source_head"])
            require(signed.get("sha") == node["source_head"]
                    and signed.get("commit", {}).get("tree", {}).get("sha") == expected["source_tree"]
                    and read_commit(node["source_head"])[1] == expected["source_tree"]
                    and q.newyou_attest.pr_account(signed.get("committer", {})) == expected["author"]
                    and signed.get("commit", {}).get("verification", {}).get("verified") is True
                    and signed["commit"]["verification"].get("reason") == "valid",
                    "landed prefix source signature/tree differs")
        else:
            found, proof = q.source_member_evidence(node, expected["pr"], expected["source_ref"], provider,
                                                    start, public, contract.SCOPE_KIND, verifier, change, read_commit)
            require(p.same(proof, certified) and
                    p.same(found, {k: v for k, v in expected.items() if k not in ("entry_id", "position")}),
                    "current source PR, review, hold or scope differs from App-authorized member")
    require(provider.queue_id() == binding["queue_id"]
            and provider.ref("heads/" + q.PILOT) == root
            and provider.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"]
            and q.run_context(binding, provider) == start, "actual native group changed during independent read")
    p.verify_broker_policy(certified, provider.broker_rules(binding["queue_id"], app["id"]), app["id"])
    final = current_proof(provider, app, event, clock)
    contract.recheck_pending(current, final)
    end = _admission(final, app, event, clock)["observation"]
    require(end["current_base"] == root and end["landed_prefix"] == witness["landed_prefix"]
            and provider.ref("heads/" + q.PILOT) == root
            and provider.ref(binding["group_ref"].removeprefix("refs/")) == binding["sha"]
            and q.run_context(binding, provider) == start
            and 0 <= monotonic() - began <= contract.TTL_SECONDS,
            "independent native observation changed or exceeded freshness budget")
    # Check TTL again after final ref reads. Same in-progress App check only.
    _admission(final, app, event, clock)
    return {"binding": binding, "status": "verified", "current_base": root,
            "landed_prefix": end["landed_prefix"], "broker": final}


def bind(payload, env, checked, provider):
    """After authentic early event artifact upload, wait then pin exact authority."""
    app = configured_app(env)
    event = genuine_event(payload, env, checked, provider)
    initial = wait_for_authority(provider, app, event)
    binding = initial["authority"]["binding"]
    receipt = recheck(binding, initial, provider, app, event)
    return binding, receipt["broker"]


def stored_initial(env):
    return contract.proof_shape(q.strict_json(env["CI_QUEUE_AUTHORITY"]))
