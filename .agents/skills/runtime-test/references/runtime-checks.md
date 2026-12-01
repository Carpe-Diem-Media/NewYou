# Runtime checks

Use the current [knowledge maps](../../../../docs/development/knowledge/README.md), targeted Floorplan queries where available, route inspection, Ash introspection, `test/proof/` and `tools/` to select checks for implemented capabilities.

1. Verify the environment and discover implemented capabilities and proof prerequisites.
2. Reuse applicable engineering checks, including ExUnit, architecture and dependency checks. Record exact inputs for reused evidence.
3. Check startup, supervision, configured provider mode and database connectivity.
4. Inspect BEAM memory, schedulers, process counts and selected queue pressure using read-only native facts. Profile or trace only for a concrete question.
5. Inspect query latency, pool pressure, locks and transactions with Ecto/DBConnection Telemetry or scoped PostgreSQL diagnostics. Compare like workloads.
6. Exercise authorised Ash interfaces for success, expected rejection and durable effects. Check lifecycle guards, terminal behavior, idempotency and side effects.
7. Exercise implemented Phoenix and LiveView journeys, reconnects, loading and errors, and both supported languages where applicable.
8. Check Oban outcomes, backlog, retry and duplicate handling against actual job and obligation state.
9. Exercise allowed and denied synthetic access, safe data handling and diagnostic minimisation. Use repository-supported checks for security evidence.
10. Compare selected workloads with governing budgets or comparable baselines. Record sample size and limitations; avoid inventing thresholds.
11. Use approved restart, recovery and fault harnesses only within the Deep profile isolation and authorisation checks.
12. Correlate local Telemetry and applicable Sentry observations with the execution, accounting for intentional failures and sampling. Reproduce material anomalies with focused proof.
13. Reconcile findings in Plane and publish the report. Mark unexercised checks explicitly.
