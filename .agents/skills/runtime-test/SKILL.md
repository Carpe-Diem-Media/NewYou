---
name: runtime-test
description: Run an explicitly requested proactive NewYou runtime assessment with quick, full or deep coverage. Use for runtime health, synthetic journeys and resilience evidence.
---

# NewYou runtime testing

Use `/runtime-test [quick|full|deep] [scope]`. Default to `full`; a scope limits discovery and exercised behavior. For a known anomaly, use [elixir-runtime-debugging](../elixir-runtime-debugging/SKILL.md). Follow [AGENTS.md](../../../AGENTS.md) and the current authority routers.

1. **Preflight.** Read [execution profiles](references/execution-profiles.md). Record Git SHA, dirty inputs, pinned toolchain, isolated DEV/TEST target, allowed operations, workload and diagnostic window. Discover Tidewave and approved Sentry read access and verify each tool’s target before use. Stop the affected experiment if its prerequisites or isolation fail.
2. **Discover and select checks.** Use [runtime checks](references/runtime-checks.md). Inspect current routes, Ash interfaces, workers, capability maps and existing proof. Confirm each harness's prerequisites and side effects. Reuse current proof only when its revision, configuration and workload match.
3. **Exercise and observe.** Establish a baseline, run only authorised synthetic scenarios through owning interfaces, and observe durable consequences and bounded runtime signals. Use [runtime checks](references/runtime-checks.md) to combine direct native evidence, live DEV inspection in Tidewave and sanitised captured errors in Sentry. Continue with native diagnostics when either tool is unavailable.
4. **Classify and report.** Verify anomalies against source and direct evidence. Reconcile confirmed actionable findings with existing Plane work before creating any authorised follow-up. Use [the report contract](references/report-contract.md). Keep evidence from interrupted runs and assign a fresh execution ID to every retry.

This skill is investigative. Use existing approved fixtures and simulators. Keep application code, persistent configuration, shared infrastructure and governance read-only. Use approved local environment injection for an explicitly authorised DEV exporter probe. Corrective work follows the separate Plane implementation workflow. Runtime assessments are optional and supplement exact-candidate executable proof and independent review.
