# FP-003 D-052 archive reconciliation overlay v0.3.0

**Status:** DRAFT / NOT PROFESSIONALLY APPROVED. No ticket is reopened, no archive source is edited, and no Plane state or E01 status is changed.

**Candidate authority:** proposed Product and Decision Law v1.22.0 in PR #373, subject to independent Master Gate review and adoption. Owner drafting direction is recorded by Plane WELL-23 receipt `87f398bd-25b5-43da-9933-430a0b301b0a`. Legal approval remains an independent gate.

**Accepted planning source:** `FP-003_DELIVERY_v1.0.0.zip`, SHA-256 `7f235248296121c97610df2ab2a8479ad016b90a240222015a74b629bfac6389`.

**Impact index:** `FP-003_E01_PROOF_IMPACT_INDEX_v0.1.0.json`, SHA-256 `266df7191a1fea5f355896a5aadf2b23fd4bc55e8fc458307b0285f3d70f838a`. Its 206 rows have pending-decision tags across the index; 98 rows specifically include D-052. This overlay does not treat tags as proof that the underlying source clause changes.

The accepted delivery archive and all historical planning evidence remain unchanged. The v0.3.0 proof inventory is [`FP003_D052_PROOF_IMPACT_INVENTORY_v0.3.0.json`](FP003_D052_PROOF_IMPACT_INVENTORY_v0.3.0.json). This version supersedes v0.2.0 as current correction and proof-reconciliation instructions; v0.2.0 and the overlapping v0.1.0 documents remain immutable history. Option A is not approved. Option B remains selected and is gated on independent review and fresh approvals.

## 1. Corrected semantic boundary

The archive is accepted planning evidence, not adopted law. It contains the earlier first-answer cutoff formulation. The proposed governing successor corrects that formulation as follows:

1. **VS03 first-answer claim and current-authority fence.** The first valid saved answer claims and holds the original paid credit under DEC-313. It does not end ordinary refund eligibility or set the cutoff. A refund request alone does not block that claim. An already binding refund or applicable current commercial restriction does block a conflicting new claim or exercise. Retain this guard's first-introduction and race proof in VS03-T02.
2. **VS04 final-submission ordinary cutoff.** Ordinary refund eligibility ends only when the final valid questionnaire submission for that original paid component is durably accepted. A binding ordinary refund competing with final submission is arbitrated at that acceptance boundary. Keep the accepted submission, its required commercial guard and durable fulfilment obligation in VS04-T02 as one reachable capability.
3. **VS06 integrated correction and right consequences.** Keep integrated correction, monetary-outcome reconciliation, component-right closure, same-credit lifecycle, sibling preservation and non-resurrection proof in VS06. Do not move the whole commercial interlock out of VS03 or move integrated right consequences into the final-submission ticket.

The first-answer/current-right fence and the final-submission/cutoff arbitration are related but distinct claims. Stable overlay routes preserve original FP-003 IDs while splitting their proof assertions: `FP003-AC-011/V03-first-introduction-current-right-fence`, `FP003-AC-011/V03-race-current-right-fence`, and `FP003-AC-011/V04-final-submission-refund-cutoff`; the same split applies to AC-029, RACE-01 and the linked C1/IA-004 composition. VS06 retains the integrated route. These suffixes are overlay locators, not replacement FP-003 identifiers.

## 2. Held-credit ordinary refund lifecycle

| Situation | Required outcome and proof composition |
|---|---|
| Ordinary refund requested before first save | A request is not a commitment. If no separate restriction applies, the original right can still be claimed. A binding refund already committed before first save prevents conflicting claim/exercise. |
| Binding refund competes with first save | Retain the VS03 current-commercial-authority fence and both causal orders, including rollback/lost acknowledgement and current-right checks. A save-first result claims/holds the original credit but leaves ordinary eligibility open. |
| First save accepted, refund requested and committed before final submission | The held, unconsumed original credit remains ordinarily refundable. If the refund is binding first, conflicting final submission and fulfilment are restricted while the monetary outcome is unresolved; a confirmed qualifying refund closes only the affected right under Product §21R.2. |
| Refund commitment competes with final submission | VS04-T02 proves both commit orders at the real acceptance boundary. Submission-first establishes the cutoff and prevents a new ordinary refund commitment for that component. Refund-first prevents conflicting final acceptance/fulfilment while unresolved. Keep submission, guard and durable obligation atomic in scope. |
| Pending, failed or ambiguous monetary outcome | Restrict the affected action as required and reconcile with owner-authoritative evidence. Do not infer a completed refund, right mutation, new credit, conflicting fulfilment or invented terminal state. A failed outcome does not itself close the right. |
| Confirmed qualifying component refund | Commerce establishes the monetary outcome; owning Entitlements applies the affected-right consequence under §21R.2. Independently valid sibling rights remain intact, subject to mandatory remedies. |
| Ordinary unfinished expiry, release, reclaim or stale replay | Under DEC-313, expiry releases only the same still-outstanding credit to `available_unused`; it does not set a cutoff, refund or forfeiture. A right already closed by refund or another governed closeout cannot be restored by stale answer, submission, expiry, release, reclaim or replay. No duplicate credit or conflicting fulfilment. |
| Timely accepted submission waiting for fulfilment | U-004 is about D-051 unfinished-attempt expiry. The ordinary deadline does not expire timely accepted submission or automatically release, cancel or forfeit its outstanding paid fulfilment obligation. Preserve DEC-330 and DEC-313. |
| Statutory cancellation or technical remedy | Keep statutory cancellation/cooling-off independent and controlling where applicable. Once legally effective, later participant action or delayed settlement cannot defeat the established right; restrict conflicting later exercise, submission or fulfilment to the extent required by the applicable remedy. Approved legal authority determines effectiveness, scope and classification. Keep technical-failure, delay, deficient-service, duplicate-collection and other mandatory remedies distinct from the ordinary pre-submission cutoff. |

No provider protocol, shared write, arbitrary terminal state, persistence shape or transaction mechanism is selected here. Commerce receives only minimum necessary owner-authoritative evidence, not private answers or temperament scores.

### MG-D052-01 — Amount-level correction qualification and targeted proof

A prior refund, reversal or make-whole applies to the same amount or obligation already satisfied. It does not bar every later lawful refund against the same collection. Determine the remaining refundable amount for the original Assessment component from the immutable accepted order allocation and authoritative correction history. Do not satisfy the same amount or obligation twice. Keep unsettled competing corrections restricted and in owner reconciliation until their actual allocation and monetary outcome are known.

| Targeted case | Required proof composition |
|---|---|
| Original valid Assessment purchase after duplicate-collection make-whole | Preserve the original Assessment right when the duplicate collection's verified excess has been made whole. Do not treat correction of the duplicate collection as satisfaction of the original Assessment amount. |
| Valid Assessment component after an independent sibling-component refund | Apply the refund consequence only to the allocated sibling component; preserve the Assessment right and its remaining lawful refund eligibility. |
| Remaining lawful refundable value after a partial correction | Recompute only from the immutable accepted allocation and authoritative correction history; allow only the lawful remaining amount and prevent repeated satisfaction of the corrected amount. |
| Independent accepted purchases | Resolve each accepted purchase and its own allocation separately; payer, product, price or timing similarity alone does not merge obligations. |
| Unresolved competing correction | Restrict conflicting monetary action and reconcile with Commerce evidence. Do not infer whole-collection ineligibility, refund success or an entitlement change. |

Route these cases to the existing `FP003-AC-079` integrated correction and sibling-right assertion in VS06-T02 and the IA-004 integrated correction journey. Keep `FP003-AC-029` / MG-005 first-save claim/current-right proof in VS03, and retain the final-submission ordinary refund commitment race at VS04. This extension does not move the current-right fence or cutoff between their owning boundaries, add a new FP-003 identifier, or prescribe provider or accounting mechanics. DEC-299, DEC-300, DEC-314 and Product §21R.2 remain in force.

## 3. Proof and dependency impact

### VS03 → VS04 → VS06 proof split

- **VS03-T02:** retain first-save claim/hold, current commercial restriction, claim concurrency, expiry/release/reclaim, stale-A protection and first-introduction proof of the binding-refund/current-right fence. Split AC-011, AC-029 and RACE-01 so only their cutoff-specific assertion moves. Preserve applicable A, B-R, B-D, B-C and recovery proof when actual claim, contender, durable cut, capacity or replay assertions require it.
- **VS04-T02:** add final-submission versus binding ordinary-refund arbitration, including both orders, rollback/lost acknowledgement, unresolved monetary outcomes and held-credit ordinary refund before final submission. Preserve edit/submit race, valid-complete-input boundary, frozen inputs, immutable result and durable fulfilment obligation. The existing untagged AC-012 and AC-074 witnesses and PASS_10_TRACE `witness_routing[183]` and `[196]` are directly affected. Do not move unreachable preparation in a way that splits an accepted submission from its guard or obligation.
- **VS06-T02:** integrate the VS03 claim/current-right fence, VS04 final-submission cutoff and current correction. Rebase C1 from first-save/refund to final-submission/refund while keeping both orders, rollback/lost-ACK, provider ambiguity and independent remedies. Rework C3 only to remove sticky cutoff through expiry/reclaim; preserve stale-A, same-X, restart and B-D assertions. Keep correction and sibling/right outcomes here.
- **X01:** IA-004 explicitly composes first-save/refund, correction, sibling and replay proof; rebase only its ordinary cutoff contender to final submission, retaining the VS03 and VS06 routes. IA-001, IA-002 and IA-003 retain their actual standalone, Plan-only and expiry/reclaim claims. E01 adoption and X01 final proof remain pending.

The existing ticket-level ordering remains coherent: VS03-T01 → VS03-T02 → VS03-T03; VS04-T01 requires VS03-T03; VS04-T02 requires VS04-T01 plus VS03 claim/expiry/current-fence evidence; VS04-T03 follows VS04-T02; VS04-T04 follows VS04-T03. VS06-T02 consumes the VS03-T02 and VS04-T03 receipts. Preserve these ticket-level routes alongside the inherited V03→V04→V06 slice edges; do not rely on slice edges alone or introduce a backwards dependency.

### VS04-T02 size and cohesion

The accepted ticket records a HIGH, unmeasured cumulative context estimate of 145–210k tokens. Correctly separating the VS03 current-right fence reduces the V04 scope only by removing duplicate first-save arbitration; V04 still needs the final-submission contender and its required durable fulfilment obligation. No independently safe inert preparation split is evidenced by the inspected ticket and routing records. Keep the reachable final-submission acceptance, commercial guard and durable obligation together. Re-estimate actual context at any future Ready dispatch using its bounded current inputs; the old estimate is planning guidance, not a measured execution result or a reason to split now.

### D-051 / U-004

U-004 concerns the ordinary unfinished-attempt deadline in D-051/DEC-330. It does not govern the D-052 ordinary refund cutoff. A valid submission accepted before the deadline is no longer unfinished participant work; the deadline cannot automatically release its outstanding fulfilment obligation. The proposed Product §21B.3 correction is sufficient. No upstream governance contradiction exists on this point. DEC-330 and DEC-313 remain unchanged. Reconcile repeated U-004 references in R01, E02, H01, P01 and D01 without treating those mentions as first-answer refund law.

## 4. Complete semantic impact classification

The v0.3.0 inventory includes every one of the 98 D-052-tagged index rows, original source locator, indexed clause digest, indexed harness, row disposition and stable route where needed. Ninety-four indexed clauses are present and reviewed in `FP-003_DELIVERY_v1.0.0.zip`. The remaining four X01 clauses are not members of that delivery archive; their exact source is recovered and reviewed from `FP-003_PLANNING_PACKAGE_v1.0.0.zip` (SHA-256 `cf3115971acafee0cef0853058a2c5618a7e54fef022bd67e0f2b2db91971bbd`), member `08_EXIT_CRITERIA.md`: IA-001 lines 719–741, IA-002 lines 742–764, IA-003 lines 765–787 and IA-004 lines 788–815. The four rows retain the E01 index's `source_clause_sha256` values and now record this planning-archive provenance, each raw inclusive source-range hash, and the matching digest calculated by joining the selected line contents with LF and omitting the final line terminator. The raw inclusive range hashes differ because they include that final LF. This matching calculation is observed; the E01 index does not specify its canonicalization. The accepted delivery archive, planning archive and E01 index remain unchanged.

The corrected legal review set is listed in the adjacent v0.3.0 README. Terms, operating requirements, professional review register and this overlay are v0.3.0 successors. The bilingual checkout disclosure and pre-submission warning are v0.2.0 successors. The v0.2.0 Privacy Notice and early-commencement authorization and the v0.1.0 commercial fact sheet remain the current versions of those unchanged drafts. Every item remains a draft and inactive.

Key clauses outside that tagged inventory were also inspected:

- **PASS_10_TRACE:** keep AC-010's valid first-save claim/starter assertion without cutoff; split AC-011 and AC-029 between the VS03 fence and VS04 final-submit cutoff; retain AC-062 current-right B-R proof; retain AC-075 expiry/reclaim B-D proof. Add the final-submission/refund contender to AC-012 and AC-074.
- **R01/E02/H01/P01/D01:** E02 O-091 at `SLICE.md:101` contains the old first-answer boundary and is rebased. R01's first-valid-save starter at `SLICE.md:86` and `WORK_RECEIPTS.md:19–20` remains an analytics fact, not a refund cutoff. Review the actual U-004/U-014/U-017 and PR-010 status statements at R01 `178/188/191`, E02 `244`, H01 `141/151/154`, P01 `227/237/240`, and D01 `137/147/150`; clarify U-004 as D-051 only, keep U-014 and E01 adoption pending, retain U-017 claim/starter meaning, and preserve the independent Legal gate.
- **PASS_06 cross-FP dependencies:** DEP-005 remains source-specific same-right claim/consume/release; DEP-006 remains unused-cap/annual admission; DEP-007 remains verified correction/current access/sibling preservation. Reconcile an actual clause only if it asserts first-answer cutoff; do not reclassify those IDs wholesale. Keep relevant PASS_06, PASS_09 and PASS_10 proof classes where their underlying assertions remain applicable.
- **Targeted untagged scan:** identified the records above and VS04-T02 AC-012/AC-074. The search was targeted to actual cutoff, claim, expiry, U-004, U-014, U-017, MG-005 and linked proof terms; it was not an exhaustive archive-wide textual scan. No claim of exhaustive untagged-record discovery is made.

## 5. FP-002 Commerce impact

The current `test/support/commerce/fixture_refunds.ex` helper permits an eligible Assessment allocation without an answer-state check; it does not implement or prove the revised production cutoff. No Assessment lifecycle implementation is authorized in this PR. The FP-002 owner contract and refund qualification need a future bounded reconciliation before affected Ready work: eligibility remains open through a held first-answer claim, final valid durably accepted submission closes ordinary eligibility, the binding-refund/current-right fence remains, and statutory/technical remedies stay separate. Existing refund-history candidate copy contains owed/processed component messages but no cutoff claim; preserve its existing meaning and evidence. Reassess exact copy registry/routes when that feature contract changes. No ticket is reopened or implemented here.

## 6. Option B Recovery compatibility and approval boundary

Option B is selected; Option A is rejected. Recovery v0.4.0 candidate, approval envelope and receipts stay byte-identical. Because this governing candidate has not completed independent review/freeze, no v0.5.0 Recovery candidate, approval envelope, new approval receipt or authority-pin regeneration is produced yet.

After final Product and Decision bytes are independently reviewed and frozen, prepare a separately versioned Recovery candidate with identical EN/AF wording and exact Product authority bindings. Verify each bound source byte, cited authority section, locale digest, semantic identity, route and reuse restriction. Then obtain fresh owner approvals in the four applicable capacities and separate independent technical review. Build the successor envelope only from actual approval evidence. Retain all prior artifacts unchanged.

The `CURRENT_GOVERNANCE_ROUTER.json` rows in this review candidate bind the exact proposed v1.22.0 successor paths and bytes: Product `19a2caca5575c6ec9d9c9e58a2643086c7089d81fcc51f36f06c1f1b9bf6b50a`; Decisions `403b70d0ba07218c3f1f0e416dfe3f1cfbffe7220149deeb32e9d97f1d66ec41`. The matching ProductAuthority pins are updated in this candidate so the proposed current pair can be validated. This router and pin update does not grant Recovery approval or legal approval.

The authorized narrow runtime change is separate: `RecoveryBrowserCopy.load/1` compares the approved packet's exact SHA-256 values for both current Product documents with the current governance router's `PLATFORM_PRODUCT_LAW` and `PRODUCT_DECISIONS` entries after existing ProductAuthority validation. Stale or absent bindings fail closed. Keep the exact packet digest, route, locale, DEV/TEST restriction and Foundation Smoke's independent comparison. Do not add generic successor acceptance, a digest exception or fail-open behavior.

The current exact consumer/binding inventory is:

| Consumer or evidence | Current candidate disposition | Post-review Option B action |
|---|---|---|
| `docs/governance/CURRENT_GOVERNANCE_ROUTER.json` | Updated to the successor Product/Decision digests above. | Retain exact route after freeze. |
| `lib/new_you/content/product_authority.ex` | Updated to the exact proposed v1.22.0 Product and Decision digests above; the historical v1.21/v1.20/v1.19 chain remains pinned. | Retain these pins if the reviewed bytes are frozen unchanged; if either governing byte changes, update the exact pin after that change is reviewed. |
| `lib/new_you/content/recovery_browser_copy.ex` | Narrow post-ProductAuthority comparison of both exact current router rows added. | Keep; verify against the new approved Recovery candidate and live pins. |
| `tools/check_email_change_message_evidence.py`, `tools/check_magic_login_evidence.py`, `tools/check_password_reset_message_evidence.py` | Current Product v1.22.0 digest pins remain old. | Update each exact current authority binding; preserve historical message evidence and full-document checks. |
| `tools/foundation_integrity_smoke.py` / `tests/test_foundation_smoke.py` | Independent current-Product comparison remains. Its Recovery packet/candidate digests still bind v0.4.0 and it will reject stale authority. | Update only to the actual Recovery successor candidate, approval and envelope bytes after fresh approvals; keep the independent comparison and negative tests. |
| `docs/delivery/content-evidence/copy/evidence/WELL183_RECOVERY_PHASE9_BROWSER_COPY_CANDIDATE_v0.4.0.json` and `FP001_RECOVERY_PHASE9_BROWSER_COPY_APPROVED_v0.4.0.json` | Immutable old candidate, approval envelope and receipts; do not edit. | Create separately versioned candidate/envelope only after final bytes and actual approvals. |
| `test/new_you/content/product_authority_test.exs`, `test/new_you/content/recovery_browser_copy_test.exs`, `test/new_you/content/primary_email_change_message_test.exs`, `tests/test_password_reset_message_content_evidence.py`, `tests/test_foundation_smoke.py` | Loader predicate tests added; other tests still bind current/historical evidence as authored. | Reconcile exact current digests and test the new approval, both stale-document cases, existing locale/routing/restriction behavior and loader denial after ProductAuthority passes. |
| `test/proof/p8_05_browser.mjs`, `test/new_you_web/controllers/well183_browser_test.exs`, `docs/development/knowledge/identity.recovery.json` | Existing browser proof and capability map still identify v0.4.0/current loader source. | Rebind browser proof and source hashes to the approved successor; update the map's loader contract and source SHA against the exact reviewed head. |

The Recovery packet, message checkers, Smoke evidence pins, browser proof and affected capability map remain at their current historical bytes until the post-review Option B lifecycle permits their successor updates. ProductAuthority is pinned to the exact proposed Product and Decision bytes in this candidate. No self-certified extension or old-to-new authority exception is used.

The runtime proof demonstrates that the immutable v0.4.0 Recovery approval is rejected even when ProductAuthority successfully validates the proposed current Product pair. The test checks the stale packet's exact historical bindings against that pair, and `RecoveryBrowserCopy.load/1` denies both required locales while the routed v0.4.0 approval remains stale. Loading a new Option B successor remains unverified until its separately approved candidate and exact envelope exist after the governing bytes are frozen.

## 7. Outstanding gates and limits

- E01 adoption remains pending; U-014 remains pending until the proper adoption evidence is available.
- Independent Legal review remains separate and unresolved. The v0.3.0 register maps CPA §§16, 17, 22, 48–54 and 63–65; ECTA §23, §§42–44 and §§46–49; POPIA; and the 2026 CPA direct-marketing regulations to outstanding determinations. ECTA §45 is repealed and is not treated as an active duty. The CPA direct-marketing review remains separate from POPIA §69. This overlay and associated drafts do not claim legal, privacy, accounting, HPCSA, psychological-practice, DEC-309 methodology/IP, or release approval.
- Required owner approval receipts and separate technical review for the Recovery successor remain future Option B prerequisites.
- No Plane state transition, E01 completion, legal activation, application lifecycle implementation, repository push, merge or hosted CI is performed by this overlay.
