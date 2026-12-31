#!/usr/bin/env python3
"""Route repository changes to the application CI lane.

Every changed path is classified into exactly one category:

* ``documentation``: exact allowlisted non-executable instructions/docs and
  legacy PR history. Always-on Smoke validates instruction contracts and
  current governance routing.
* ``application``: application source, delivery contracts, development docs,
  agent instructions, application tests and normal engineering files. These
  run Application CI.
* ``governance``: durable governance, frozen history/provenance, and the
  Foundation Full/Smoke routing machinery. These rely on always-on Foundation
  Smoke and do not select Application CI by location alone.
* ``unknown``: anything unclassified. Unknown paths fail the route job.

Live delivery-state changes are not repository paths after WELL-66: Ready/In
Progress/Blocked/Done, dependencies and sequencing live in Plane. Therefore the
classifier does not need a special "status-only" GitHub lane.

Pull requests are routed from their exact diff. The classifier also supports
push ranges for callers that explicitly use them; Foundation Integrity does
not run on main pushes. Governance paths rely on always-on Foundation Smoke.
Unknown paths, empty ranges and unreadable ranges fail closed by failing the
route job. Ordinary application changes run Application CI and Foundation
Smoke. Superseded PR workflow runs are cancelled by the workflow concurrency
policy. Scheduled nightly hardening runs Foundation Full and
``mix check.deep`` against ``main`` at 02:00 Africa/Johannesburg. GitHub may
delay or drop scheduled starts, so this is the configured target time rather
than a guaranteed runner start time.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from pathlib import PurePosixPath


# Only reviewed instruction and operational documentation paths qualify.
# Source-linked capability maps and unknown skills/docs retain engineering CI.
DOCUMENTATION_FILES = frozenset({
    "AGENTS.md",
    ".devcore/README.md",
    ".agents/skills/ticket-implement/SKILL.md",
    ".agents/skills/code-change-verification/SKILL.md",
    ".agents/skills/project-implementation/SKILL.md",
    "docs/development/foundation-integrity-ci.md",
    "docs/development/foundation-integrity-merge-gate.md",
    "docs/development/knowledge/README.md",
})


# --- Application / normal engineering --------------------------------------

APPLICATION_FILES = frozenset(
    {
        "tools/ci_attestation.py",
        "tools/newyou_attest.py",
        "tools/newyou-attest",
        "tools/capability_knowledge.py",
        "tools/knowledge_capture.py",
        "tools/knowledge_symbols.exs",
        ".github/CODEOWNERS",
        "tests/test_capability_knowledge.py",
        "tools/hex_security_audit.py",
        "tools/ci/prepare_cached_dependencies.sh",
        "tools/ci/cache_manifest.py",
        "tools/ci/studio_hosted_test.py",
        "tools/check_magic_login_evidence.py",
        "tools/check_password_reset_message_evidence.py",
        "tools/check_email_change_message_evidence.py",
        "tools/check_well157_email_applicability.py",
        "tools/check_paystack_empirical_ledger.py",
        ".github/workflows/hex-security-audit.yml",
        "mix.exs",
        "mix.lock",
        ".formatter.exs",
        ".tool-versions",
        ".gitignore",
        ".gitattributes",
        ".credo.exs",
        ".ex_dna.exs",
        "README.md",
        "DESIGN.md",
        ".hallmark/log.json",
        ".hallmark/preflight.json",
        "AGENTS.md",
        "docs/README.md",
        ".github/workflows/application-ci.yml",
        ".github/workflows/application-cache.yml",
        ".github/workflows/application-timing.yml",
        ".github/actions/application-test-setup/action.yml",
        "tools/exunit_ci.py",
        "tools/ci_pair.py",
        "tools/merge_group_ci.py",
        "tools/merge_group_policy.py",
        "tools/merge_group_attestation.py",
        ".github/workflows/draft-source.yml",
        "tools/local_verification.py",
        "tools/hosted_verification.py",
        "tools/parallel_admission.py",
        "tools/full_verification_lease.py",
        "tools/disposable_test.sh",
        "tools/exunit_timing.py",
        "tools/ci/exunit-bootstrap.json",
        "tools/ci/fixtures/exunit_events.exs",
        ".github/workflows/phase8-proof.yml",
    }
)

APPLICATION_PREFIXES = (
    ".agents/",
    ".devcore/",
    "assets/",
    "config/",
    "docs/delivery/",
    "docs/development/",
    "docs/superpowers/",
    "lib/",
    "priv/",
    "test/",
    "tests/",
    "tools/architecture/",
    "tools/hex_audit/",
)

# The fast Application CI lane runs for every classified engineering change.
# Dialyzer is reserved for changes that can alter the Elixir application or its
# dependency graph; documentation, agent guidance and regression-test edits do
# not need that slower lane by location alone.
DEEP_APPLICATION_FILES = frozenset({"mix.exs", "mix.lock", ".tool-versions"})
DEEP_APPLICATION_PREFIXES = ("lib/", "priv/")


# --- Governance, history and provenance machinery --------------------------


class RoutingError(ValueError):
    """Raised when a change range cannot be routed safely."""

GOVERNANCE_FILES = frozenset(
    {
        "tools/__init__.py",
        "tools/foundation_integrity_audit.py",
        "tools/foundation_integrity_routing.py",
        "tools/foundation_integrity_smoke.py",
        "tools/run_foundation_full_tests.py",
        ".github/workflows/foundation-integrity.yml",
        ".github/workflows/foundation-full.yml",
        ".github/workflows/nightly-hardening.yml",
        "tests/foundation_test_support.py",
        "tests/test_foundation_full.py",
        "tests/test_foundation_integrity_audit.py",
        "tests/test_historical_scope.py",
    }
)

# Directory ownership is the default. These exact paths implement governance,
# Foundation routing and frozen provenance rather than application behavior.
GOVERNANCE_PREFIXES = (
    "docs/governance/",
    "docs/history/",
    "tools/foundation_integrity_",
)


def classify_path(path: str, *, pr_number: int | None = None) -> str:
    """Classify paths; documentation eligibility still requires Smoke validation."""

    normalized = path.removeprefix("./")
    parts = PurePosixPath(normalized).parts
    if not normalized or normalized.startswith("/") or "\\" in normalized or ".." in parts:
        return "unknown"
    if (normalized in DOCUMENTATION_FILES or
            (pr_number is not None and pr_number > 0
             and normalized == f"docs/development/knowledge/history/pr-{pr_number}.json")):
        return "documentation"
    if normalized in GOVERNANCE_FILES or normalized.startswith(GOVERNANCE_PREFIXES):
        return "governance"
    if normalized in APPLICATION_FILES or normalized.startswith(APPLICATION_PREFIXES):
        return "application"
    return "unknown"


def is_application_path(path: str) -> bool:
    """Return True only for normal engineering paths."""

    return classify_path(path) == "application"


def classify_changed_paths(paths: list[str], *, pr_number: int | None = None) -> dict[str, bool]:
    """Route a list of changed paths.

    * Empty change ranges and unknown paths fail closed by rejecting the route.
    * Governance paths do not select Application CI by location alone.
    * Application or engineering paths select Application CI.
    """

    normalized = [path for path in paths if path]
    if not normalized:
        raise RoutingError("change range is empty; refusing to skip routed CI")
    categories = {classify_path(path, pr_number=pr_number) for path in normalized}
    if "unknown" in categories:
        unknown = sorted(path for path in normalized if classify_path(path, pr_number=pr_number) == "unknown")
        raise RoutingError(f"unclassified changed path(s): {', '.join(unknown)}")
    return {"application_changes": "application" in categories}


def classify_deep_application_changes(paths: list[str]) -> bool:
    """Return whether changed paths need the slower Dialyzer lane."""

    for path in paths:
        normalized = path.removeprefix("./")
        if classify_path(normalized) != "application":
            continue
        if normalized in DEEP_APPLICATION_FILES or normalized.startswith(DEEP_APPLICATION_PREFIXES):
            return True
    return False


def _changed_paths(event_name: str, base_sha: str, head_sha: str, cwd: str) -> list[str]:
    separator = "..." if event_name == "pull_request" else ".."
    result = subprocess.run(
        ["git", "diff", "--no-renames", "--name-only", "-z", f"{base_sha}{separator}{head_sha}"],
        cwd=cwd,
        capture_output=True,
        check=True,
    )
    return [os.fsdecode(path) for path in result.stdout.split(b"\0") if path]


def _validated_event_paths(event_name: str, base_sha: str, head_sha: str, cwd: str,
                           pr_number: int | None = None) -> list[str]:
    if event_name not in {"pull_request", "push", "merge_group"}:
        raise RoutingError(f"unsupported routing event: {event_name or '<missing>'}")
    if not base_sha or not head_sha:
        raise RoutingError(f"{event_name} change range is missing a base or head SHA")
    try:
        if event_name == "merge_group":
            if pr_number is not None:
                raise RoutingError("native group routing must not supply a singular PR number")
            if any(len(sha) != 40 or any(char not in "0123456789abcdef" for char in sha)
                   for sha in (base_sha, head_sha)):
                raise RoutingError("merge-group range requires exact commit SHAs")
            subprocess.run(["git", "merge-base", "--is-ancestor", base_sha, head_sha],
                           cwd=cwd, capture_output=True, check=True)
        paths = _changed_paths(event_name, base_sha, head_sha, cwd)
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RoutingError(f"could not read {event_name} change range") from exc
    if not paths:
        raise RoutingError(f"{event_name} change range is empty; refusing to skip routed CI")
    # Extension/path allowlisting does not permit an executable, symlink,
    # deletion or rename to silently use the reduced documentation route.
    try:
        comparison = base_sha
        if event_name == "pull_request":
            comparison = subprocess.run(
                ["git", "merge-base", base_sha, head_sha], cwd=cwd,
                capture_output=True, text=True, check=True,
            ).stdout.strip()
        for path in paths:
            if classify_path(path, pr_number=pr_number) != "documentation":
                continue
            modes = []
            for revision in (comparison, head_sha):
                entry = subprocess.run(
                    ["git", "ls-tree", "-z", revision, "--", path], cwd=cwd,
                    capture_output=True, check=True,
                ).stdout
                modes.append(entry.split(b" ", 1)[0] if entry else None)
            if modes[1] != b"100644" or modes[0] not in (None, b"100644"):
                raise RoutingError(f"unsafe documentation mode or deletion: {path}")
    except (OSError, subprocess.CalledProcessError) as exc:
        raise RoutingError("could not validate documentation file modes") from exc
    return paths


def classify_event(event_name: str, base_sha: str, head_sha: str, cwd: str = ".", *,
                   pr_number: int | None = None) -> dict[str, bool]:
    """Classify a GitHub event, failing closed when its range is unknown."""

    return classify_changed_paths(
        _validated_event_paths(event_name, base_sha, head_sha, cwd, pr_number), pr_number=pr_number
    )


def classify_deep_event(event_name: str, base_sha: str, head_sha: str, cwd: str = ".", *,
                        pr_number: int | None = None) -> bool:
    """Classify whether an event needs the slower Application CI lane.

    Missing, unreadable, empty or unclassified ranges fail the route job. The
    event classifier validates these conditions before selecting any lane.
    """

    paths = _validated_event_paths(event_name, base_sha, head_sha, cwd, pr_number)
    classify_changed_paths(paths, pr_number=pr_number)
    return classify_deep_application_changes(paths)


def classify_hex_audit_changes(paths: list[str]) -> bool:
    """Select security evidence for dependencies, reachability and gate machinery."""
    return not paths or any(
        path in {"mix.exs", "mix.lock", ".tool-versions"}
        or path.startswith(("lib/", "config/", "tools/", ".github/workflows/", "tests/"))
        or path == "test/new_you_web/security/authentication_reachability_test.exs"
        for path in paths
    )


def classify_hex_audit_event(event: str, base: str, head: str, root: str = ".") -> bool:
    """Unknown ranges fail closed. Nightly execution does not use PR routing."""
    if event not in {"pull_request", "push", "merge_group"} or not base or not head:
        return True
    try:
        return classify_hex_audit_changes(_changed_paths(event, base, head, root))
    except (OSError, subprocess.CalledProcessError):
        return True


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--event", default=os.environ.get("GITHUB_EVENT_NAME", ""))
    parser.add_argument("--base-sha", default=os.environ.get("BASE_SHA", ""))
    parser.add_argument("--head-sha", default=os.environ.get("HEAD_SHA", ""))
    parser.add_argument("--root", default=".")
    parser.add_argument("--pr-number", type=int, default=os.environ.get("PR_NUMBER") or None)
    args = parser.parse_args(argv)

    try:
        decision = classify_event(args.event, args.base_sha, args.head_sha, args.root, pr_number=args.pr_number)
        deep_application_changes = classify_deep_event(
            args.event, args.base_sha, args.head_sha, args.root, pr_number=args.pr_number
        )
    except RoutingError as exc:
        print(f"CI lane routing failed: {exc}", file=sys.stderr)
        return 2
    print(f"application_changes={str(decision['application_changes']).lower()}")
    print(f"deep_application_changes={str(deep_application_changes).lower()}")
    print(f"hex_audit_changes={str(classify_hex_audit_event(args.event, args.base_sha, args.head_sha, args.root)).lower()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
