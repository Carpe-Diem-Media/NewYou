"""Pin the exact pull-request integration candidate before verification. Read-only."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.parse import quote


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def event():
    return json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())


def checkout(repo=None):
    """Use the commit object's real parents, even in the depth-two shard checkout."""
    data = subprocess.check_output(["git", "show", "-s", "--format=%H%n%T%n%P", "HEAD"],
                                   text=True, cwd=repo).splitlines()
    sha, tree, parents = data
    return sha, tree, parents.split()


def snapshot(payload, env, checked):
    """Bind trusted workflow identity and immutable checkout; live refs are checked separately."""
    pr = payload["pull_request"]
    # The isolated pilot prequalification also runs only on a GitHub-hosted
    # runner; the existing main/non-pilot PR configuration stays unchanged.
    if pr["base"]["ref"] == "well-571-merge-queue-pilot":
        require(env.get("GITHUB_ACTIONS") == "true" and env.get("RUNNER_ENVIRONMENT") == "github-hosted",
                "pilot PR prequalification requires GitHub-hosted execution")
    number = payload["number"]
    repo = env["GITHUB_REPOSITORY"]
    base, head = pr["base"], pr["head"]
    sha, tree, parents = checked
    require(type(number) is int and number > 0 and number == pr["number"]
            and env["GITHUB_EVENT_NAME"] == "pull_request"
            and env["GITHUB_REF"] == f"refs/pull/{number}/merge", "not the PR integration context")
    require(base["repo"]["full_name"] == repo
            and base["repo"]["id"] == int(env["GITHUB_REPOSITORY_ID"]),
            "PR repository differs from workflow repository")
    require(len(parents) == 2 and sha == env["GITHUB_SHA"] and parents[1] == head["sha"],
            "checkout is not the two-parent workflow candidate for this PR head")
    require(all(isinstance(x, str) and re.fullmatch("[0-9a-f]{40}", x)
                for x in [sha, tree, *parents, base["sha"]]), "invalid commit identity")
    run, attempt = int(env["GITHUB_RUN_ID"]), int(env["GITHUB_RUN_ATTEMPT"])
    require(run > 0 and attempt > 0, "missing workflow run or attempt")
    for side in (base, head):
        require(isinstance(side["ref"], str) and side["ref"]
                and isinstance(side["repo"]["full_name"], str) and side["repo"]["full_name"]
                and type(side["repo"]["id"]) is int and side["repo"]["id"] > 0,
                "missing named branch or repository")
    return {"kind": "integration-pair-v1", "repository": repo, "pr": number,
            "sha": sha, "tree": tree, "base": parents[0], "head": parents[1],
            "repository_id": base["repo"]["id"], "head_repository_id": head["repo"]["id"],
            "base_ref": base["ref"], "head_repository": head["repo"]["full_name"],
            "head_ref": head["ref"], "event_base": base["sha"], "run": run, "attempt": attempt}


def read_pr(repo, number):
    path = f"repos/{quote(repo, safe='/')}/pulls/{number}"
    return json.loads(subprocess.check_output(["gh", "api", path], text=True, timeout=30))


def check_pr(binding, current):
    # A retarget between same-tip branches need not move any commit or pull ref.
    # The API identifies the PR and named branches; only the named *Git ref*
    # supplies the current base SHA (the PR metadata's base SHA may lag).
    base, head = current["base"], current["head"]
    require(current["state"] == "open" and type(current["number"]) is int
            and current["number"] == binding["pr"] and head["sha"] == binding["head"],
            "stale PR identity: wrong state, number, or head")
    for side, repo, repo_id, ref in (
        (base, binding["repository"], binding["repository_id"], binding["base_ref"]),
        (head, binding["head_repository"], binding["head_repository_id"], binding["head_ref"]),
    ):
        require(type(side["repo"]["id"]) is int and side["repo"]["id"] == repo_id
                and side["repo"]["full_name"] == repo and side["ref"] == ref,
                "stale PR identity: repository or branch changed")


def read_ref(repo, ref):
    """Read only exact Git references, using the workflow's existing contents:read token."""
    path = f"repos/{quote(repo, safe='/')}/git/ref/{quote(ref, safe='/')}"
    result = json.loads(subprocess.check_output(["gh", "api", path], text=True, timeout=30))
    require(result["ref"] == "refs/" + ref and result["object"]["type"] == "commit",
            f"unexpected Git reference: {ref}")
    return result["object"]["sha"]


def check_refs(binding, read):
    repo, number = binding["repository"], binding["pr"]
    refs = [(repo, "heads/" + binding["base_ref"], binding["base"]),
            (binding["head_repository"], "heads/" + binding["head_ref"], binding["head"]),
            (repo, f"pull/{number}/head", binding["head"]),
            (repo, f"pull/{number}/merge", binding["sha"])]
    for repository, ref, expected in refs:
        actual = read(repository, ref)
        require(actual == expected,
                f"stale integration candidate: {repository} {ref} expected {expected}, observed {actual}; "
                "a new current pair needs new evidence")


def same_json(actual, expected):
    # Ordinary Python equality considers true == 1; evidence JSON must not.
    return json.dumps(actual, sort_keys=True) == json.dumps(expected, sort_keys=True)


def match_pinned(binding, value):
    # Strict shape/types as well as values: a source receipt, old schema, or another
    # run attempt cannot be upgraded into integration evidence at aggregation time.
    pinned = json.loads(value)
    require(same_json(pinned, binding),
            "checkout/run does not match the previously pinned integration receipt")


def bound_checkout():
    payload, checked = event(), checkout()
    if os.environ.get("GITHUB_EVENT_NAME") == "merge_group":
        from tools import merge_group_hosted
        return merge_group_hosted.pinned(payload, os.environ, checked, os.environ["CI_PAIR"])
    binding = snapshot(payload, os.environ, checked)
    match_pinned(binding, os.environ["CI_PAIR"])
    return binding


def group_hosted_context(env):
    """Early job guard; actual capture must also call bound_checkout()."""
    if env.get("GITHUB_EVENT_NAME") != "merge_group":
        return False
    from tools import merge_group_broker_contract as authority, merge_group_hosted as hosted
    try:
        app = hosted.configured_app(env)
        binding = authority.validate_broker_binding(hosted.q.strict_json(env["CI_PAIR"]), app["id"])
        return (env.get("GITHUB_ACTIONS") == "true" and env.get("RUNNER_ENVIRONMENT") == "github-hosted"
                and env.get("GITHUB_SHA") == binding["sha"] and env.get("GITHUB_REF") == binding["group_ref"]
                and env.get("GITHUB_REPOSITORY") == binding["repository"]
                and env.get("GITHUB_REPOSITORY_ID") == str(binding["repository_id"])
                and env.get("GITHUB_RUN_ID") == str(binding["run"])
                and env.get("GITHUB_RUN_ATTEMPT") == str(binding["attempt"]))
    except (KeyError, TypeError, ValueError):
        return False


def main():
    parser = argparse.ArgumentParser(description="Bind or recheck the current PR integration pair")
    parser.add_argument("stage", choices=("queue-event", "bind", "recheck", "queue-receipt"))
    stage = parser.parse_args().stage
    if os.environ.get("GITHUB_EVENT_NAME") == "merge_group":
        from tools import merge_group_hosted as hosted
        provider = hosted.HostedProvider()
        payload, checked = event(), checkout()
        if stage == "queue-event":
            observed = hosted.genuine_event(payload, os.environ, checked, provider)
            print(json.dumps(observed, separators=(",", ":"), sort_keys=True))
            return
        if stage == "bind":
            binding, initial = hosted.bind(payload, os.environ, checked, provider)
        else:
            binding = hosted.pinned(payload, os.environ, checked, os.environ["CI_PAIR"])
            app = hosted.configured_app(os.environ)
            observed = hosted.genuine_event(payload, os.environ, checked, provider)
            receipt = hosted.recheck(binding, hosted.stored_initial(os.environ), provider, app, observed)
            if stage == "queue-receipt":
                print(json.dumps(receipt, separators=(",", ":"), sort_keys=True))
                return
        print(f"Native pilot group {binding['sha']} tree {binding['tree']}: "
              f"{binding['base']} with {len(binding['entries'])} ordered members", file=sys.stderr)
        if stage == "bind":
            print("authority=" + json.dumps(initial, separators=(",", ":")))
    else:
        require(stage not in ("queue-event", "queue-receipt"), "queue receipt requires a genuine merge-group event")
        binding = (snapshot(event(), os.environ, checkout()) if stage == "bind" else bound_checkout())
        check_refs(binding, read_ref)
        check_pr(binding, read_pr(binding["repository"], binding["pr"]))
        print(f"PR {binding['pr']} integration {binding['sha']} tree {binding['tree']}: "
              f"{binding['base']} + {binding['head']} (event base {binding['event_base']})",
              file=sys.stderr)
    if stage == "bind":
        print("pair=" + json.dumps(binding, separators=(",", ":")))
        print("base=" + binding["base"])
        print("head=" + binding["head"])


if __name__ == "__main__":
    main()
