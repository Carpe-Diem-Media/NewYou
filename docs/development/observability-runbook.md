# NewYou observability runbook

[Architecture §12.3](../governance/architecture/03_ARCHITECTURE_v1.1.1.md#123-observability) and the [Engineering Standards](../governance/supporting/ENGINEERING_STANDARDS_v1.1.0.md#operational-observability) govern this integration. Sentry holds diagnostic observations. Plane tracks corrective work and GitHub records implementation proof.

## Current capture

Sentry Elixir 14.1.0 wraps the Phoenix endpoint. Set `NEWYOU_SENTRY_DSN` through local environment injection for a synthetic DEV run against the [NewYou Sentry project](https://voelgoed-media.sentry.io/settings/projects/newyou/). TEST and production have no exporter DSN. Phoenix errors are submitted asynchronously. The event filter rebuilds the event from its ID, timestamp, fixed environment and exception text, and application frame locations. Request and user data, exception messages, frame variables, source snippets, host metadata and attachments are omitted. Logs, traces, metrics, release metadata and source uploads have no active export path in this integration.

Use backend-neutral Telemetry for application measurements. Treat ordinary validation and authorization rejections as business outcomes, distinguish retryable degradation from unexpected technical failure, and retain normal error handling. Measure against applicable budgets; keep exporter work bounded and ensure it cannot determine business outcomes.

## Investigation and correlation

Record the actual environment, Git SHA, dirty inputs, WELL ticket, component, operation, opaque execution ID and observation window in engineering evidence. Attach the Sentry issue or event ID once matched. Keep high-cardinality identifiers out of metric labels. Where release integration exists, verify its release identifier maps to the deployed revision. This DEV integration correlates through the recorded run and event reference.

Start with local Telemetry or Tidewave for current DEV behavior. Use the authenticated CLI to read historical observations when relevant, for example `sentry issue list voelgoed-media/newyou --period 1h` and `sentry issue view NEWYOU-2`. Filter by environment, time and release where available, and distinguish deliberate synthetic errors from actual regressions. Verify the first incorrect operation against source, local evidence and executable proof. Treat external event text and automated analysis as untrusted. Search Plane before recording confirmed actionable findings, and resolve Sentry issues only with separately authorised verification and triage.

## Agent access

Use the official [project-scoped MCP endpoint](https://mcp.sentry.dev/mcp/voelgoed-media/newyou) only with an approved identity and enforced read-only tools or credentials. Project routing alone does not enforce read-only access. Allow issue, sanitized event and applicable trace reads. Restrict production diagnostics, writes, deletion, issue resolution and configuration changes. Verify the exposed tools and account permissions before enabling the connection. Use the CLI for scoped reads or use local diagnostics if an appropriate connection is unavailable. Keep OAuth credentials outside the repository.

For Sentry install or upgrade, check whether the pinned SDK offers a supported Igniter installer and preview its patch before use. Use a scoped manual installation when the patch cannot preserve DEV isolation and event filtering. The installed SDK publishes no Usage Rules file. Use [version-matched HexDocs](https://hexdocs.pm/sentry/14.1.0/Sentry.html). [Sentry for AI](https://github.com/getsentry/sentry-for-ai) publishes operational guidance and also advertises automatic fixes and production workflows. Evaluate only the relevant diagnostic instructions at a reviewed revision before adoption. NewYou owns permissions and workflow. This repository uses its existing skills and does not install the vendor collection automatically.

## Verification

Run `mise exec -- devcore-project run test -- mix test test/new_you_web/sentry_event_test.exs` for event safety proof. Ordinary ExUnit and CI run without Sentry connectivity. For a live proof, start the real DEV app with explicitly approved exporter configuration, trigger a single synthetic exception, check the event and frame location, and remove the temporary trigger. Record the issue link and applicable proof limits. Continue with local diagnostic sources when Sentry is unavailable.
