# NewYou Paystack Pre-JIT — Current Working Context v1.0.9

- **Status:** WORKING / NON-AUTHORITATIVE / STAGE-RESULT RECONCILIATION (WELL-22)
- **Patch character:** EVIDENCE RECONCILIATION ONLY — no provider request, no new provider semantics, no Product or Architecture change, no EV case change
- **Repository baseline:** `c20000e5885324d6a8847e689ae3173a726f02b3`
- **Provider validation status:** `OQ-004 / FP-002 APPLICABLE SCOPE — BLOCKED ON EMPIRICAL TESTS`
- **Product authority:** DEC-314 and Product §21R.2 settle G-01. EV-049 controlled non-attribution proof passed. Conditional release confirmation remains open.
- **Deep provenance ledger:** `docs/delivery/jit/paystack_validation/deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md`

WELL-22 publishes only the [EV-005 equivalence adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-db0f96c5-26b6-4b9d-af61-1b0d89edc052) for the selected TEST non-acknowledgement and redelivery stage. The predecessor's NOT_EXECUTED row becomes PASS. See [evidence index §17](NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.8.md#17-ev-005-selected-non-acknowledgement-equivalence-20-december-2026). No new run, broader promotion, provider action or release authority.

WELL-344 published the [WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-eefbc2f8-5c83-4db7-89f2-e776e429bbc9) for EV-054 only. The enabled internal TEST path passes the Privacy/Audit contract. See [evidence index §16](NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.7.md#16-ev-054-internal-dispute-evidence-17-december-2026) for G-10 scope and outstanding release obligations. No new run took place.

WELL-339 records only the EV-021 actual HTTP-stack PASS under the [WELL-334 certification](https://app.plane.so/symphony-development/browse/WELL-334#comment-c6ff2113-e6e7-4dc2-9d63-7fb148c72ae3). See evidence index §15 for the scope and review history.

WELL-332 published 22 accepted stage decisions under the [WELL-22 adjudication](https://app.plane.so/symphony-development/browse/WELL-22#comment-bc2c7875-8116-4bb6-8023-93e7fb42b4a8). See evidence index §14 for TEST card scope and the gap register for remaining obligations. No new experiment or whole-stage exemption was added.

WELL-196 records EV-043/044 PASS and EV-055 PASS for the internal three-feed case. See evidence index §13 and [WELL-196 proof and measurements](../../../development/well-196-residual-proof.md). RUN-38 and the WELL-259 dispute limitations remain unchanged. Both compatibility reservations are spent.

## Execution summary (derived)

| Measure | v1.0.9 value |
|---|---:|
| Cases with any executed stage | 42 / 59 |
| Fully satisfied cases | 28 / 59 |
| Executed stage slots | 54 / 85 |
| Stage dispositions: `FAIL` | 0 |
| Stage dispositions: `GOVERNED_NA` | 4 |
| Stage dispositions: `INCONCLUSIVE` | 6 |
| Stage dispositions: `NOT_EXECUTED` | 27 |
| Stage dispositions: `PASS` | 48 |

## Start here

For ordinary FP-002 planning or JIT work, load these files in this order:

1. `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` — current effective semantics and invariants; unchanged.
2. `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.8.md` — open blockers split by stage reconciliation, provider mechanics, Phase 8, and release, with owner tickets.
3. `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.9.md` — routing (Wave, Execution Stage, Gate Effect) and the per-stage disposition table, with Master Gate flags in §5.
4. `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.8.md` — Paystack documentary sources, run register (`RUN-nn`), owner-attested statements and scope limits.

Superseded working files (v1.0.2 gap register, manifest, evidence index, and this README at v1.0.2) are preserved unchanged. Do not use them for current routing.

### Mandatory empirical-case locator rule

Before executing any empirical case, load its exact `### PAYSTACK-EV-...` definition from the deep v0.11.0 ledger unless the full setup, PASS and FAIL definition has been promoted into the empirical manifest. The one-line purpose in the manifest is not enough to invent a test procedure.

Use the compact contract for semantics, the v1.0.9 manifest for stage routing and disposition, and the deep ledger for detailed procedure and provenance. Escalate any conflict before executing a case.

## What v1.0.3 changed

- The v1.0.2 statement "empirical stage results recorded: NONE" is superseded. Stage dispositions now come from the most recent Master Gate disposition that names the exact case and stage. Author-only results remain `NOT_EXECUTED` and are flagged.
- Stage dispositions use the five existing values. Run observations and scope limits are recorded alongside them.
- Authority pointers were corrected to the current governance router (see evidence index §1). `CURRENT_AUTHORITY_MANIFEST_v1.0.0.json` is frozen provenance and is not a current router.
- The v1.0.2 gap register, manifest and evidence index are preserved. Their content is not rewritten.

## Evidence-recording procedure

Use this procedure whenever a new run is reconciled into this pack. Reconciliation does not authorise a new run.

1. **Check authority.** Confirm the run was authorised by the owner or Master Gate for that exact scope. A run without that authority is recorded as an observation only, and no stage is credited.
2. **Add a run record.** Add one row to the run register in the evidence index (§7), using a sanitised `RUN-nn` alias. Record exact UTC, source revision and runner digest, isolation, authorization and limits, actual operation counts, fault point, expected and observed outcomes, safe aliases, applicable stage and exact run/review links. Mark missing fields unavailable. Keep source payloads in approved private custody. Never include keys, authorisation codes, checkout URLs, card data or customer identifiers.
3. **Update a disposition only on Master Gate.** A stage moves only when a Master Gate comment names that exact case and stage. Record the disposition in the manifest table with its scope limit. An author-reported result stays `NOT_EXECUTED` until that disposition exists.
4. **Keep history.** Earlier dispositions are superseded by a later named disposition, not erased. Cite the superseded disposition in the evidence index.
5. **Flag shared identifiers and conflicts.** Where a proof identifier is cited for more than one stage, or two comments disagree, add a flag to manifest §5 and do not choose silently.
6. **Run the checker** (below) and resolve every failure before handoff.
7. **Do not repeat runs to backfill evidence.** A new run needs its own owner and Master Gate authorisation.

## Checker

```bash
python3 -I tools/check_paystack_empirical_ledger.py
```

The checker validates case, wave and stage parity, the five canonical dispositions, disposition and run receipt locators, both summaries, and the current and selected historical digests. A supplementary pattern scan reports file, line and category only. Review the sanitized evidence for sensitive content before publication.

Run the focused negative tests with `python3 -m unittest tests.test_paystack_empirical_ledger`.

## File hashes

The v1.0.2 bundle column preserves original digests. The repository column covers the files listed here, including later path-reference edits and versioned successors.

| File | v1.0.2 bundle SHA-256 | Repository SHA-256 | Status |
|---|---|---|---|
| `NEWYOU_PAYSTACK_PREJIT_CONTRACT_WORKING_v1.0.0.md` | `1ba714b884fd8952f0c3f92157ce9bc0ca9b353db2f33cf613bc75ef34e5e44e` | `1ba714b884fd8952f0c3f92157ce9bc0ca9b353db2f33cf613bc75ef34e5e44e` | unchanged |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.2.md` | `abfb419ad00fc848cb6c8f32166b1902a1a719110c2c1fb0e8e0164274c835f2` | `abfb419ad00fc848cb6c8f32166b1902a1a719110c2c1fb0e8e0164274c835f2` | preserved (superseded by v1.0.3) |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.2.md` | `efb9cec5b2875eea53bd6023ddeadba7f3e5fe5b46722a8e2695a6fd29192b96` | `b5692c56e36c0989d0582064f9b9f7e965fbd23a2bf1a692c7bcfd127ce1c1c8` | preserved; path-reference drift since bundle |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.2.md` | `6d25e419d6c20ea0aa8d2218def381ba679c2dbc1430b6441594ee1dae5b0764` | `97fd4fd18dcaee6d42466440524c3fd617d9b7ac229aba7ea5bb7da94a88c178` | preserved; path-reference drift since bundle |
| `deep/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.11.0.md` | `8399645c5c7f8ecb4e5d263b3c37379e7d710262ad9b7b388929bca3c54d0a6d` | `7a94df2acc7bba3c0593af0910235991a830a021e7f0dddbb3018085d2625e15` | unchanged content; path-reference drift since bundle |
| `docs/history/delivery-packs/paystack_validation/deep/archive/NEWYOU_PAYSTACK_VALIDATION_PREJIT_WORKING_v0.10.0.md` | `770a32bc3217443c2fbcbd47fe1919de027226fc078f83f2a556f79972814aaa` | `770a32bc3217443c2fbcbd47fe1919de027226fc078f83f2a556f79972814aaa` | archived, unchanged |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.4.md` | — | `64bf2b6170ba5f43d104bf0181c6ef07d42c95bac8690aca75a8d8270b30701f` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.5.md` | — | `716910add5362a3e2a8ed4d71b37cb8ae139b4611a3f4d2932d0d26e184a22c7` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.6.md` | — | `78e336b6cc5b61dc8b5ac2c5864528a2fa68a489674cb78212573ae3a04cab54` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.7.md` | — | `89fec813d4443a02d634222cbf2f60d661f16b1e7e49660bc010ccf469266ece` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.8.md` | — | `4c9b3e568d274c3d94866b22d91e3104300a8a2c84502319ae6664aec410586f` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EMPIRICAL_MANIFEST_WORKING_v1.0.9.md` | — | `c9049cc497dd4157ccea9214cbd1e938aa2f19da2ee631d4b6af0c9070179780` | current |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.3.md` | — | `2321834317b8ee82d9a2cec17e460dfbf6937b7e9cb9cbf8757297bd32853dde` | preserved (superseded) |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.4.md` | — | `7c8293b88f2104be38c246a9dd0712f2895089025e14d016529c906b5b1695e9` | preserved (superseded) |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.5.md` | — | `6ceb487399ffb1193b0f7bb993ebf57b154862d6c791e6b0e84ca548da4db858` | preserved (superseded) |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.6.md` | — | `56fa4ac29fbc603902b55a73331d39d58429db5918cb262603eef7f84444e7fd` | preserved (superseded) |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.7.md` | — | `efcd917edf5753b7cc6b8f13d734170ef9fdc5de388eea71e782a88be6690272` | preserved (superseded) |
| `NEWYOU_PAYSTACK_GAP_REGISTER_WORKING_v1.0.8.md` | — | `7b1a762e3a0ee68a6be6ee665653e07f34eb66acc14ff598df896205aef2f5fd` | current |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.3.md` | — | `bd766ec6da5e12bba854765bda61287c236119448956029880455c45c04c3339` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.4.md` | — | `17d45143370f84ea849b20e24f4328acace08fd10e1b0efb7eb262e7c426ae4a` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.5.md` | — | `aa33e9a8341704f45b4a62779ce5c825724379af96c2af8927244ba905f67983` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.6.md` | — | `c26bde005130599f4ff71b0741a4b19b306a908ec1d0ad00dcc4220c4f2e2b8c` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.7.md` | — | `75e352e73c47cd80684edc79f4615081c5f6ffc92861b5f8002284e77bcde113` | preserved (superseded) |
| `NEWYOU_PAYSTACK_EVIDENCE_INDEX_WORKING_v1.0.8.md` | — | `d5b5c6e0f53b40793069f23499be09e5223645221ddb5dd839ce6187f61a9242` | current |

The three current document digests above are the values at the time this README was written. Any later edit changes them, and the README must be updated in the same change.

The checker verifies the three current files against this table and pins manifests v1.0.2–v1.0.8, the v1.0.3–v1.0.7 evidence indexes and gap registers, and the deep v0.11.0 ledger. The original bundle column records provenance only.

## Recommended next empirical action

No empirical action is started by this reconciliation. Any future run needs its own owner and Master Gate authorisation.

1. Reconcile retained evidence for EV-001/009 and the remaining webhook, refund and operator assertions in the gap register. WELL-190 E1a-09 remains partial.
2. Preserve the accepted application, transport and E1c results. WELL-22 retains programme accountability. WELL-257 and WELL-260 retain their separate release obligations.
3. Inspect private custody only when needed to resolve a specific evidence question. Keep unavailable provenance explicit.

The shortest proof scope remains **Paystack + South Africa + ZAR + card only** as a recommendation, not permanent Product Law.
