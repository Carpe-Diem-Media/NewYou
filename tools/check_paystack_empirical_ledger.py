"""Validate the Paystack FP-002 empirical ledger (stdlib only).

Checks the v1.0.3 stage table against the v1.0.2 routing matrix and the deep v0.11.0 case headings,
recomputes the summary counts, verifies frozen file hashes, and scans the ledger for secret-like values.

Usage: python3 tools/check_paystack_empirical_ledger.py
"""

import hashlib
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASE = ROOT / "docs/delivery/jit/paystack_validation"
MANIFEST_V102 = BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.2.md"
MANIFEST_V103 = BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.3.md"
DEEP = BASE / "deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md"
README = BASE / "README.md"
LEDGER_FILES = [
    MANIFEST_V103,
    BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.3.md",
    BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.3.md",
    README,
]

VOCAB = {"NOT_EXECUTED", "PASS", "PASS-SCOPED", "FAIL", "INCONCLUSIVE", "GOVERNED_NA"}
EXECUTED = {"PASS", "PASS-SCOPED", "FAIL", "INCONCLUSIVE"}

SECRET_PATTERNS = [
    (re.compile(r"\b(?:sk|rk|pk)_(?:test|live)_[A-Za-z0-9]{6,}"), "Paystack key material"),
    (re.compile(r"authorization_code", re.IGNORECASE), "reusable authorization code"),
    (re.compile(r"https?://checkout\.paystack\S*", re.IGNORECASE), "checkout URL"),
    (re.compile(r"\b\d{13,19}\b"), "PAN-like digit run"),
    (re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+\.[A-Za-z]{2,}\b"), "email address"),
    (re.compile(r"\bBearer\s+[A-Za-z0-9._-]{8,}", re.IGNORECASE), "bearer token"),
]


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def v102_routing():
    routing = {}
    for line in MANIFEST_V102.read_text(encoding="utf-8").splitlines():
        m = re.match(r"\| `(PAYSTACK-EV-[0-9A-Z]+)` ", line)
        if not m:
            continue
        stages = re.findall(r"([A-Z][A-Z0-9_]+)=NOT_EXECUTED", line)
        routing[m.group(1)] = stages
    return routing


def v103_rows():
    rows = []
    for line in MANIFEST_V103.read_text(encoding="utf-8").splitlines():
        m = re.match(r"\| `(PAYSTACK-EV-[0-9A-Z]+)` \| ([^|]+) \| `([^`]+)` \| `([^`]+)` \|", line)
        if m:
            rows.append(m.groups())
    return rows


def summary_values(text):
    values = {}
    for line in text.splitlines():
        m = re.match(r"\| (.+?) \| \*{0,2}([0-9]+(?: / [0-9]+)?)\*{0,2} \|$", line)
        if m:
            values[m.group(1)] = m.group(2)
    return values


def main():
    errors = []

    routing = v102_routing()
    if len(routing) != 59:
        errors.append(f"v1.0.2 routing has {len(routing)} cases, expected 59")
    expected_slots = {(c, st) for c, sts in routing.items() for st in sts}
    if len(expected_slots) != 85:
        errors.append(f"v1.0.2 routing has {len(expected_slots)} stage slots, expected 85")

    rows = v103_rows()
    got_slots = [(c, st) for c, _, st, _ in rows]
    if len(rows) != 85 or len(set(got_slots)) != 85:
        errors.append(f"v1.0.3 table has {len(rows)} rows ({len(set(got_slots))} unique), expected 85")
    if set(got_slots) != expected_slots:
        missing = sorted(expected_slots - set(got_slots))
        extra = sorted(set(got_slots) - expected_slots)
        errors.append(f"stage slots differ from v1.0.2: missing={missing} extra={extra}")

    for case, _, stage, disp in rows:
        if disp not in VOCAB:
            errors.append(f"{case} {stage}: unknown disposition {disp}")

    deep_cases = set(re.findall(r"^### (PAYSTACK-EV-[0-9A-Z]+)", DEEP.read_text(encoding="utf-8"), re.MULTILINE))
    if len(deep_cases) != 59:
        errors.append(f"deep v0.11.0 has {len(deep_cases)} PAYSTACK-EV headings, expected 59")
    if deep_cases != set(routing):
        errors.append(f"deep headings differ from manifest cases: {sorted(deep_cases ^ set(routing))}")

    cases = {c for c, _, _, _ in rows}
    executed_cases = {c for c, _, _, d in rows if d in EXECUTED}
    executed_slots = [1 for _, _, _, d in rows if d in EXECUTED]
    fully = 0
    for c in cases:
        dispositions = [d for cc, _, _, d in rows if cc == c]
        if all(d in {"PASS", "GOVERNED_NA"} for d in dispositions):
            fully += 1

    expected = {
        "Cases with any executed stage": f"{len(executed_cases)} / 59",
        "Fully satisfied cases": f"{fully} / 59",
        "Executed stage slots": f"{len(executed_slots)} / 85",
    }
    text = MANIFEST_V103.read_text(encoding="utf-8")
    for disp in sorted(VOCAB):
        expected[f"Stage dispositions: `{disp}`"] = str(sum(1 for _, _, _, d in rows if d == disp))

    got = summary_values(text)
    for label, value in expected.items():
        found = None
        for key, val in got.items():
            if key.startswith(label):
                found = val.replace("**", "")
        if found is None:
            errors.append(f"summary row missing: {label}")
        elif found != value:
            errors.append(f"summary mismatch for {label}: file={found} derived={value}")

    # Current digests at 5f8968fe. The v1.0.2 bundle README records older digests, because
    # path-reference edits landed after the bundle was recorded (see README §Hashes).
    frozen = {
        MANIFEST_V102: "b5692c56e36c0989d0582064f9b9f7e965fbd23a2bf1a692c7bcfd127ce1c1c8",
        DEEP: "7a94df2acc7bba3c0593af0910235991a830a021e7f0dddbb3018085d2625e15",
    }
    for path, digest in frozen.items():
        if sha256(path) != digest:
            errors.append(f"frozen file hash changed: {path.relative_to(ROOT)}")

    for path in LEDGER_FILES:
        if not path.exists():
            errors.append(f"missing ledger file: {path.relative_to(ROOT)}")
            continue
        body = path.read_text(encoding="utf-8")
        for pattern, label in SECRET_PATTERNS:
            for m in pattern.finditer(body):
                errors.append(f"{path.relative_to(ROOT)}: possible {label}: {m.group(0)[:24]}")

    print(f"cases={len(cases)} slots={len(rows)} executed_cases={len(executed_cases)} "
          f"fully_satisfied={fully} executed_slots={len(executed_slots)}")
    if errors:
        for e in errors:
            print("FAIL:", e)
        return 1
    print("PASS: ledger reconciles with v1.0.2 routing, deep v0.11.0 headings, frozen hashes and redaction scan")
    return 0


if __name__ == "__main__":
    sys.exit(main())
