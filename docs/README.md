# NewYou documentation

Use these roots to find the right kind of repository documentation:

- `governance/` contains durable Product, Architecture, Domain and Roadmap law, plus current supporting authority.
- `delivery/` contains current Feature, JIT, proof, execution and content-evidence contracts beneath governance.
- `development/` contains engineering, process and CI documentation.
- `history/` contains frozen provenance and historical evidence. Treat it as read-only during ordinary delivery.

Start with `governance/CURRENT_GOVERNANCE_ROUTER.json` for durable authority and `delivery/CURRENT_DELIVERY_ROUTER.json` for current delivery contracts. Read only the sources relevant to the task.

Authority remains Product Law → Architecture Law → Domain Law → governing Roadmap → applicable supporting authority → semantic Feature/JIT/proof contracts → implementation. Plane project `WELL` remains the live execution authority for work-item state, priority, blockers, dependencies, sequencing and review/merge readiness.

The repository engineering contract is [AGENTS.md](../AGENTS.md). Foundation Smoke validates current routing and merge-gate topology on every pull request. Foundation Full checks historical provenance in the nightly hardening run, nominally at 02:00 SAST. Application CI protects implementation and applicable delivery work.

For DEV diagnostics and Sentry access, see the [observability runbook](development/observability-runbook.md).
For external API access and transport diagnostics, see the [provider API diagnostics runbook](development/provider-api-diagnostics.md).

The [semantic audit index](development/audits/README.md) records dated public summaries and the procedure for authorized private audits.

Implementation maps and their review requirements live in development documentation:

- [Implementation knowledge standard](development/implementation-handoff-standard.md)
- [P8-05 registration implementation handoff](development/p8-05-registration-handoff.md)
- [P8-10 Communications implementation handoff](development/p8-10-communications-handoff.md)
- [P8-11 Audit E2 recovery addendum](development/p8-11-audit-recovery-addendum.md)
- [P8-07 explicit email verification implementation handoff](development/p8-07-verification-handoff.md)
- [P8-08 password Session implementation handoff](development/p8-08-password-session-handoff.md)
- [P8-09 magic-login implementation handoff](development/p8-09-magic-login-handoff.md)
- [P8-12 password-reset implementation handoff](development/p8-12-password-reset-handoff.md)
- [AshAuthentication v5 compatibility addendum (WELL-100)](development/ash-authentication-v5-well-100.md)
- [P8-13 privileged-support implementation handoff](development/p8-13-privileged-support-handoff.md)
- [P8-14 Identity reconciliation implementation handoff](development/p8-14-reconciliation-handoff.md)
- [P8-15 recovery capability map](development/knowledge/identity.recovery.json), with the [historical PR #217 handoff](development/p8-15-graduated-recovery-handoff.md)
- [WELL-103 ExUnit performance profile](development/well-103-exunit-performance.md)
- [Founder-development merge handoff](development/solo-founder-merge-handoff.md)

The merge procedure uses one authenticated APPROVED review from the account opposite the PR author after independent Master Gate technical review; that review supplies standing merge authorization for eligible work. Verify live protection and required CI, run the read-only native-candidate check, merge against the reviewed head, and run the native-result check. Stronger approval applies only when an actual governing or external obligation requires it. See [Foundation Integrity merge gate](development/foundation-integrity-merge-gate.md).

These maps describe source at a recorded revision. Verify current code before reuse; they are not semantic authority routes or live status ledgers.

[Capability knowledge maps](development/knowledge/README.md): machine-readable source-linked contracts and safe extension guidance.
