# FP-003 D-052 delivery reconciliation v0.1.0

**Status:** DRAFT. This document plans bounded reconciliation and revalidation. It reopens no tickets, implements nothing and changes no Plane state.<br>
**Candidate:** working-tree amendment to `docs/governance/product/00_PLATFORM_v1.22.0.md` and `01_DECISIONS_v1.22.0.md` on PR #373 (base head `8ffc6c16`)

## 1. Old-to-new comparison

| Topic | Old v1.22.0 (receipt a32dcad1) | Revised (receipt 87f398bd) |
|---|---|---|
| Ordinary Assessment cutoff | first valid durably accepted scored answer | final valid durably accepted questionnaire submission |
| First answer | sets the cutoff and claims the credit | claims and holds the credit only |
| 30-day expiry and release | cutoff persists across release and reclaim | releases with no cutoff, refund or forfeiture |
| Time-based expiry of paid credit | not explicit | none; closeout only by delivery, a governed path or lawful closeout |
| Arbitration | first answer vs committed refund | final submission vs committed refund; restrict and reconcile when indeterminate |
| Refusal grounds | implicit | named constraints only; no discretionary grounds |
| Statutory cooling-off | general DEC-315 preservation | explicit precedence; no assumed exclusion; honoured after delivery; participation does not extinguish it |
| Early commencement | not addressed | optional, separate, EN/AF, before the event, right party, recorded |
| Commerce evidence | not explicit | minimum owner attestations only; no answers or scores |
| Disclosure | not explicit | checkout disclosure, pre-submission warning, optional authorization |

## 2. FP-003 impact
- No FP-003 delivery package, requirement or ticket in this repository encodes the cutoff (no `*fp003*` files; Delivery Atlas v0.4.31 FP-003 §668–720 has no cutoff text). The accepted package, if held elsewhere, stays immutable.
- Future FP-003 planning must use the operating requirements in this folder.

## 3. FP-002 impact
- **Code:** no first-answer guard exists. `test/support/commerce/fixture_refunds.ex:882` makes the Assessment eligible with no answer-state check. That is consistent with both rules today. No change is needed in this PR.
- **Refund qualification (WELL-221 / `commerce.fixture_refunds.json`):** no cutoff wording. A future ticket must add the final-submission boundary and the constraints in R1.3.
- **Copy:**
  - `commerce.refund.family` is a draft stub.
  - `FP002_REFUND_HISTORY_CANDIDATE_v0.1.0` carries no cutoff and excludes statutory statements, so it is unaffected.
  - `LUX-ECTA-001` stays HARD BLOCKED. Its successor candidate is in this folder.
- **Working documents still carrying the OLD first-answer rule** (non-authoritative; update only when next semantically revised):
  - `jit/operations_pilot/NEWYOU_OPERATIONS_SUPPORT_PILOT_PREJIT_CONTRACT_WORKING_v0.1.1.md:285-307`
  - `jit/operations_pilot/README.md:71`
  - `jit/operations_pilot/…UPSTREAM_DELTA_REGISTER_WORKING_v0.1.1.md:16`
  - `jit/operations_pilot/…COMPRESSION_AUDIT_WORKING_v0.1.1.md:36`
  - `jit/operations_pilot/…SOURCE_COMPACT_VERIFICATION_WORKING_v0.1.1.md:48`
  - `jit/operations_pilot/deep/…Control_Document_v0.32.0.md`: lines 1106, 3359, 3371, 3838–3839, 3956, 10173, 10381
  - Analytics "starter = first answer" (`jit/analytics_measurement/…v0.1.1.md:91`). This is a measurement event, not a refund rule, so it is unaffected.

## 4. Approval and binding inventory (sha256 of the v1.22.0 bytes)

| Consumer | Kind | Action |
|---|---|---|
| `lib/new_you/content/product_authority.ex:7,12` | runtime pin | update to the final digests |
| `docs/governance/CURRENT_GOVERNANCE_ROUTER.json:25,32` | router pin | update |
| `tools/check_email_change_message_evidence.py:33,46` | checker pin | update |
| `tools/check_magic_login_evidence.py:290-291` | checker pin | update |
| `tools/check_password_reset_message_evidence.py:119,123` | checker pin | update |
| `lib/new_you/content/{magic_login_message,password_reset_message}.ex` | path reference only | none |
| `test/new_you/content/{product_authority,recovery_browser_copy,primary_email_change_message}_test.exs`, `tests/test_password_reset_message_content_evidence.py`, `tests/test_well110_recovery_evidence.py` | tests | run; update only expected-digest constants that are bound to the router |
| `copy/evidence/FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.4.0.json:144-145`, `WELL183_RECOVERY_PHASE9_BROWSER_COPY_CANDIDATE_v0.4.0.json:40-41` | **immutable** approval and candidate evidence | **do not edit**; revalidate |

## 5. Proposed bounded revalidation (after the final bytes are frozen)
1. Freeze the final v1.22.0 bytes and record their new digests.
2. Show by diff that the amendment touches only §§21A.6, 21A.10, 21R.6, the scope lines, Last updated, DEC-045's note and DEC-331. None of the Recovery-cited sections (account recovery and email change) change.
3. Write a **new** revalidation receipt, for example `FP001_RECOVERY_v0.4.0_AUTHORITY_REVALIDATION_v1.22.0-D052.json`. It binds the old digests in the v0.4.0 evidence to the new digests, with the section-scoped diff proof. The v0.4.0 files stay unchanged.
4. Update the live pins (§4) to the new digests. Each checker that compares the v0.4.0 evidence's pinned digest with the current authority must accept that difference **only** through the new receipt, by an exact-digest pair match. It is not a wildcard or a skip. Whole-document validation is kept.
5. Run the focused tests, `mix check` and `check.deep` in disposable TEST, then push once for hosted CI.

If the checkers cannot accept a revalidation receipt without new logic, step 4 becomes a bounded tooling change in this PR. It must be reviewed under Master Gate and is not WELL-216.
