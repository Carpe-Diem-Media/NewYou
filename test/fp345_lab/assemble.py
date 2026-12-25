"""Assemble the offline FP-003 lab from exact published commits present in the checkout."""

import argparse
import subprocess
from pathlib import Path

BASE = "caf598bbaebd28ee1723a4a0202ef53ad9ab3eaa"
DRAFTS = {
    446: "20772531b2554cc33a570f47245d756120b36d2b",
    447: "1e0f8daae067fd12d7a587610b09729c959bd682",
    448: "297c16e003141f48f606cad9dcdd0290c94793ec",
    450: "2f8f5da93ca665d2016fe16c4c1cb1acdbe3a303",
    452: "46c08a575cc20522c5fb56378bafe0623d742879",
    453: "04db24e95943f373d0be9fbc8cdca1925c2504b7",
    456: "e5a1d6843f9ed446bb76e5014777e52fd6b8faa3",
    457: "8593415afe7ed7102700203e9134fafb01a5b5ac",
    458: "a16657ba88723455a84b8eefe569f754781a68b7",
    459: "6898ca9407abaf038998a6fabff3f3f25428a12f",
    460: "e347e101d662630c233ca0f6bf3e356f19f34903",
    461: "b5f98353d9825b514137414b05e8a804adff8dbd",
    462: "9fd3428b42e05e7bc721d75e81d5628eb7faae17",
    463: "82acdb0a049d635e466ca8354ef211da71589234",
    464: "c44b70872f07f1ae68e885eee779ac0b59ea6779",
    465: "8d311a5cb0f9b17b58a24f07b650d050b2aa2887",
    466: "0226b47dcea61c752a27d45e68ec371428c9c4cc",
    467: "2ca587fb387fc7de81eefed582f699c884314c24",
    468: "860427b3a74e86cd32b941c5d2d82ebfc7a4324a",
}
SUBMISSION = "lib/new_you/temperament/submission_input.ex"
# DRAFTS preserves the historical 19-PR register; only this reviewed public
# successor replaces its earlier #467 input in the connected overlay.
NEUTRAL_467 = "ac084b34cdfcd0d9d728d1b5ecccc0310ddc4b20"
REVIEW_DOC = b'    @doc "Read the exact fictional saved revision as labels'


def git(*args):
    return subprocess.check_output(["git", *args])


def pinned_sources():
    """Use exact public inputs, never a moving branch tip. Fetch separately."""
    sources = {**DRAFTS, 467: NEUTRAL_467}
    for pr, revision in (*DRAFTS.items(), (467, NEUTRAL_467)):
        try:
            git("cat-file", "-e", f"{revision}^{{commit}}")
        except subprocess.CalledProcessError as exc:
            raise ValueError(
                f"missing exact #{pr} input {revision}; fetch the full PR history in the README"
            ) from exc
    try:
        git("merge-base", "--is-ancestor", DRAFTS[467], NEUTRAL_467)
    except subprocess.CalledProcessError as exc:
        raise ValueError("cannot establish the pinned #467 ancestry; use a full checkout") from exc
    return sources


def submission_module(score, review):
    # #467 supplies its unmodified score AND validated prepare. #468's
    # PresentedQuestions.validate_complete delegates to its ordered review.
    # Append only the additive public saved-answer review command from #468.
    tail = b"  end\nend\n"
    if not score.endswith(tail) or REVIEW_DOC in score or review.count(REVIEW_DOC) != 1:
        raise ValueError("unexpected pinned submission-module layout")
    return score.removesuffix(tail) + b"\n" + review[review.index(REVIEW_DOC):]


def overlay(destination, sources_by_pr):
    # The stacked drafts repeat earlier files. #467 supplies UnitScoring.
    # #468 retains #450's journey fixes and #456's Progress integration,
    # and supplies the reviewed PresentedQuestions.
    sources = {}
    for revision in sources_by_pr.values():
        paths = git("diff", "--name-only", BASE, revision, "--", "lib", "test")
        sources.update(dict.fromkeys(paths.decode().splitlines(), revision))

    for path, revision in sources.items():
        content = git("show", f"{revision}:{path}")
        if path == SUBMISSION:
            content = submission_module(
                git("show", f"{sources_by_pr[467]}:{path}"),
                git("show", f"{sources_by_pr[468]}:{path}"),
            )
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)


def assemble(destination, sources_by_pr):
    destination.mkdir(parents=True)
    copy = ["rsync", "-a", "--exclude=.git", "--exclude=.env*"]
    subprocess.run(
        [*copy, "--from0", "--files-from=-", "./", destination],
        input=git("ls-files", "-z"), check=True,
    )
    caches = ["deps", "_build/test"]
    if Path("priv/static/assets").is_dir():
        caches.append("priv/static/assets")
    # Mix checks Git HEAD for these sparse, locked asset dependencies. Copy
    # their objects locally without inheriting remote configuration or hooks.
    for name, repo in (("heroicons", "tailwindlabs/heroicons"), ("daisyui", "saadeghi/daisyui")):
        path = Path("deps") / name
        subprocess.run(["git", "clone", "--quiet", "--no-checkout", "--no-hardlinks",
                        path.resolve(), destination / path], check=True)
        subprocess.run(["git", "-C", destination / path, "remote", "set-url",
                        "origin", f"https://github.com/{repo}.git"], check=True)
    subprocess.run([*copy, "--relative", *caches, destination], check=True)
    overlay(destination, sources_by_pr)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    assemble(args.destination, pinned_sources())
