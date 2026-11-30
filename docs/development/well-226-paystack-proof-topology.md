# WELL-226 Paystack proof topology

This is a proof-only change. Commerce and Entitlements remain the owners of payment and rights; the topology does not change their runtime behaviour. The existing `--ci` invocation still runs the complete sequence in one disposable database.

| Original proof | Required lane |
| --- | --- |
| Diagnostic migration roundtrip; exhausted and legacy claims; webhook commit failure and webhook-first; concurrent confirmation; fresh BEAM restart; 404/429/503 verification; shared cooldown, fencing and rollback; provider identity and schema; failure evidence; Initialize diagnostics and write failure | Paystack fast proof |
| Discarded Verify worker after held TLS response, durable lease expiry and subsequent scheduler observation | Paystack worker recovery |
| Coordinated Repo and Oban outage across the payment due time, scheduled recovery and subsequent scheduler observation | Paystack PostgreSQL recovery |
| Unexpected Repo exit, automatic OTP recovery, scheduled payment recovery and subsequent scheduler observation | Paystack unexpected Repo recovery |
| TEST fixture exclusion and disabled provider in DEV | DEV environment exclusion |
| Disabled production checkout | PROD environment exclusion |

The fast lane preserves the original order and retains the legacy fixture dependency. The three recovery lanes each create their own approved Plan, payer, purchase and claimed reference in a separately migrated database. Each uses the same loopback-only TLS and network namespace launcher. No recovery lane manually enqueues recovery. The existing scenario bodies retain their payment, consequence, held-right and no-extra-credit assertions.

Application coverage requires all six jobs, verifies the four same-attempt proof artifacts against the current candidate, checks unique database allocation markers, and compares completed scenario markers against the independent ordered inventory. A scenario marker is written only after its proof returns. A failed process produces no successful evidence. The existing eight-shard inventory remains independent and required. Foundation Integrity continues to require the routed Application CI workflow.

This document describes the intended proof topology. It does not certify local proof, CI timings or provider behaviour. See the PR and Plane for exact-candidate evidence and the HIGH proof-menu disposition.
