# Runtime report

Record profile, selected capabilities, execution ID, exact revision and dirty inputs, environment and toolchain, time window, fixture and provider mode, workload and limits. List exact commands and outcomes. For each selected check record PASS, FAIL, INCOMPLETE, BLOCKED or N/A, with evidence or a concrete reason. Inventory discovered implemented capabilities, selected applicable checks, exclusions with reasons, blocked checks and unverified coverage. For Full, account for every applicable capability in the requested scope. An unexecuted required check prevents a Full PASS.

Record which native diagnostics, Tidewave and Sentry were used, unavailable or not applicable, with the verified target and reason for any omission. Note the native fallback and any evidence it could not supply. Tie diagnostic references to the exact revision and execution window.

For each material finding record consequence, reproduction, affected owner interface, observed evidence, competing explanations, confidence and Plane disposition. Separate intentionally triggered failures from unexpected failures. Keep diagnostic references scoped and omit sensitive payloads.

| Overall | Meaning |
| --- | --- |
| PASS | All selected applicable checks passed. |
| PASS_WITH_FINDINGS | All selected applicable checks passed and non-blocking findings remain. |
| FAIL | At least one applicable required check failed. |
| INCOMPLETE | Evidence could not establish the selected coverage, including an interrupted run. |
| BLOCKED | Safety, authority or prerequisites prevented the selected execution. |

Preserve all individual results when more than one condition applies. A runtime report covers the selected execution and cannot certify a release or PR.
