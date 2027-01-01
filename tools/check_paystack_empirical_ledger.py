"""Validate the Paystack FP-002 empirical ledger (stdlib only).

Checks the v1.0.9 stage table against the v1.0.2 routing matrix and the deep v0.11.0 case headings,
validates receipt references, summary counts and hashes, and scans for secret-like values.

Usage: python3 tools/check_paystack_empirical_ledger.py
"""

import hashlib
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASE = ROOT / "docs/delivery/jit/paystack_validation"
MANIFEST_V102 = BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.2.md"
MANIFEST_V109 = BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.9.md"
DEEP = BASE / "deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md"
README = BASE / "README.md"
LEDGER_FILES = [
    MANIFEST_V109,
    BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.8.md",
    BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.8.md",
    README,
]

VOCAB = {"NOT_EXECUTED", "PASS", "FAIL", "INCONCLUSIVE", "GOVERNED_NA"}
EXECUTED = {"PASS", "FAIL", "INCONCLUSIVE"}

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
        wave = line.split("|")[3].strip().strip("`")
        routing[m.group(1)] = (wave, stages)
    return routing


RECEIPT = re.compile(
    r"https://app\.plane\.so/symphony-development/browse/WELL-\d+"
    r"#comment-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}"
    r"|https://github\.com/Carpe-Diem-Media/NewYou/pull/\d+#pullrequestreview-\d+"
)


def stage_rows(body):
    for line in body.splitlines():
        fields = [field.strip() for field in line.strip("|").split("|")]
        if len(fields) == 7 and re.fullmatch(r"`PAYSTACK-EV-[0-9A-Z]+`", fields[0]):
            case, wave, stage, disposition, _, evidence, _ = fields
            yield case.strip("`"), wave, stage.strip("`"), disposition.strip("`"), evidence


def redaction_errors(path, body):
    for number, line in enumerate(body.splitlines(), start=1):
        for pattern, category in SECRET_PATTERNS:
            if pattern.search(line):
                yield f"{path.name}:{number}: {category}"


def summary_values(text):
    values = {}
    for line in text.splitlines():
        m = re.match(r"\| (.+?) \| \*{0,2}([0-9]+(?: / [0-9]+)?)\*{0,2} \|$", line)
        if m:
            values[m.group(1)] = m.group(2)
    return values


def validate_stage_rows(rows, routing):
    expected = {(case, wave, stage) for case, (wave, stages) in routing.items()
                for stage in stages}
    actual = [(case, wave, stage) for case, wave, stage, _, _ in rows]
    if len(actual) != len(expected) or set(actual) != expected:
        yield "case, wave or stage parity differs from v1.0.2"
    for case, _, stage, disposition, evidence in rows:
        if disposition not in VOCAB:
            yield f"{case} {stage}: invalid disposition"
        elif disposition != "NOT_EXECUTED" and not RECEIPT.search(evidence):
            yield f"{case} {stage}: missing disposition receipt"


def validate_summary(body, expected, label):
    got = summary_values(body)
    for key, value in expected.items():
        if got.get(key) != value:
            yield f"{label}: missing or incorrect summary row for {key}"


def validate_digests(readme, paths):
    for path in paths:
        matches = re.findall(
            rf"^\| `{re.escape(path.name)}` \| — \| `([0-9a-f]{{64}})` \| current \|$",
            readme, re.MULTILINE,
        )
        if matches != [sha256(path)]:
            yield f"{path.name}: missing or incorrect current digest"


def main():
    errors = []
    for path in LEDGER_FILES:
        if not path.is_file():
            errors.append(f"{path.name}: missing ledger file")
        else:
            errors.extend(redaction_errors(path, path.read_text(encoding="utf-8")))
    if errors:
        for error in errors:
            print(error)
        return 1

    routing = v102_routing()
    if len(routing) != 59 or sum(len(stages) for _, stages in routing.values()) != 85:
        errors.append("expected 59 historical cases and 85 stage slots")

    manifest = MANIFEST_V109.read_text(encoding="utf-8")
    readme = README.read_text(encoding="utf-8")
    rows = list(stage_rows(manifest))
    errors.extend(validate_stage_rows(rows, routing))
    for number, line in enumerate(LEDGER_FILES[1].read_text(encoding="utf-8").splitlines(), 1):
        if re.match(r"^\| RUN-\d+ ", line) and not RECEIPT.search(line.rsplit("|", 2)[-2]):
            errors.append(f"{LEDGER_FILES[1].name}:{number}: missing run receipt")

    deep_cases = set(re.findall(r"^### (PAYSTACK-EV-[0-9A-Z]+)", DEEP.read_text(encoding="utf-8"), re.MULTILINE))
    if len(deep_cases) != 59:
        errors.append(f"deep v0.11.0 has {len(deep_cases)} PAYSTACK-EV headings, expected 59")
    if deep_cases != set(routing):
        errors.append(f"deep headings differ from manifest cases: {sorted(deep_cases ^ set(routing))}")

    cases = {c for c, _, _, _, _ in rows}
    executed_cases = {c for c, _, _, d, _ in rows if d in EXECUTED}
    executed_slots = [1 for _, _, _, d, _ in rows if d in EXECUTED]
    fully = 0
    for c in cases:
        dispositions = [d for cc, _, _, d, _ in rows if cc == c]
        if all(d in {"PASS", "GOVERNED_NA"} for d in dispositions):
            fully += 1

    expected = {
        "Cases with any executed stage": f"{len(executed_cases)} / 59",
        "Fully satisfied cases": f"{fully} / 59",
        "Executed stage slots": f"{len(executed_slots)} / 85",
    }
    for disp in sorted(VOCAB):
        expected[f"Stage dispositions: `{disp}`"] = str(sum(1 for _, _, _, d, _ in rows if d == disp))

    errors.extend(validate_summary(manifest, expected, MANIFEST_V109.name))
    errors.extend(validate_summary(readme, expected, README.name))
    errors.extend(validate_digests(readme, LEDGER_FILES[:-1]))

    # Preserve superseded ledger bytes independently of the current README.
    frozen = {
        BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.8.md": "4c9b3e568d274c3d94866b22d91e3104300a8a2c84502319ae6664aec410586f",
        BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.7.md": "75e352e73c47cd80684edc79f4615081c5f6ffc92861b5f8002284e77bcde113",
        BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.7.md": "efcd917edf5753b7cc6b8f13d734170ef9fdc5de388eea71e782a88be6690272",
        BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.7.md": "89fec813d4443a02d634222cbf2f60d661f16b1e7e49660bc010ccf469266ece",
        BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.6.md": "c26bde005130599f4ff71b0741a4b19b306a908ec1d0ad00dcc4220c4f2e2b8c",
        BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.6.md": "56fa4ac29fbc603902b55a73331d39d58429db5918cb262603eef7f84444e7fd",
        BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.6.md": "78e336b6cc5b61dc8b5ac2c5864528a2fa68a489674cb78212573ae3a04cab54",
        BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.5.md": "aa33e9a8341704f45b4a62779ce5c825724379af96c2af8927244ba905f67983",
        BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.5.md": "6ceb487399ffb1193b0f7bb993ebf57b154862d6c791e6b0e84ca548da4db858",
        BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.5.md": "716910add5362a3e2a8ed4d71b37cb8ae139b4611a3f4d2932d0d26e184a22c7",
        BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.4.md": "17d45143370f84ea849b20e24f4328acace08fd10e1b0efb7eb262e7c426ae4a",
        BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.4.md": "7c8293b88f2104be38c246a9dd0712f2895089025e14d016529c906b5b1695e9",
        BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.4.md": "64bf2b6170ba5f43d104bf0181c6ef07d42c95bac8690aca75a8d8270b30701f",
        BASE / "NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.3.md": "bd766ec6da5e12bba854765bda61287c236119448956029880455c45c04c3339",
        BASE / "NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.3.md": "2321834317b8ee82d9a2cec17e460dfbf6937b7e9cb9cbf8757297bd32853dde",
        BASE / "NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.3.md": "470601ad51972ba7d43a325d93290e589160bcfb58d406e7ebcbdbdcfcfdcd42",
        MANIFEST_V102: "b5692c56e36c0989d0582064f9b9f7e965fbd23a2bf1a692c7bcfd127ce1c1c8",
        DEEP: "7a94df2acc7bba3c0593af0910235991a830a021e7f0dddbb3018085d2625e15",
    }
    for path, digest in frozen.items():
        if sha256(path) != digest:
            errors.append(f"frozen file hash changed: {path.relative_to(ROOT)}")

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
