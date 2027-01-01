# Connecting the dashboard previews to NewYou

The design baseline is WELL-316. WELL-317 provides the shared shell and browser boundary. WELL-318 and WELL-319 cover the operator and participant journeys. All three previews use static sample records and transient LiveView state. Refreshing the page restores the samples. Only the browser theme persists.

## Before connecting real data

Keep these routes isolated. A new authenticated route must resolve the current actor, participant relationship, purpose and scope before loading data. Never add private records to the design guide connection. Authenticate connected mounts separately, recheck authority at each operation and exercise revocation and expiry. A filtered sidebar is a display choice.

The shell takes the visible destinations. Keep policy and business logic in the owning Ash interfaces. Carry an opaque reference to the selected record, reload the allowed projection on each change and discard stale details after navigation. Avoid putting health facts or participant identifiers in URLs, telemetry, browser storage or flash messages.

| Preview | First backend read | What a write must preserve |
|---|---|---|
| Command centre and participants | Scoped queue and participant summary | The payer and recipient can differ. Keep access and consent separate. |
| Health and safety | Current facts, provenance, verification and clearance | Corrections preserve history. A current safety restriction takes precedence over a previous plan. |
| Food and recipes | Approved food revision, preparation, edible basis, nutrient units and yield | Preserve the exact source and version. Missing values stay unknown. Discovery results require review. |
| Nutrition and plans | Approved protocol, recipe variants and readiness reasons | Recheck consent, entitlement, eligibility, feasibility and content versions before fulfilment. A worker retry must never consume another right. |
| Today and My week | Delivered version, permitted substitutions and shopping quantities | Never infer delivery from payment. Keep paused history distinct from current recommendations. |
| Track and progress | Authorised logs and review schedule | A check-in records an observation. It does not independently change the plan. Private reflections need a separate sharing decision. |
| My care | Active case, professional relationship and permitted material | Separate safety intervention from paid professional review. |

## Where to resume

Start with one authorised, read-only food and portion projection. Follow it through one recipe and an immutable plan example before wiring editing or generation. Confirm current Plane readiness and semantic contracts first. The draft catalogue in WELL-316 is planning evidence.

Use approved English and Afrikaans copy before participant release. Keep presentation style independent of nutrition. Resolve the commercial treatment of an infeasible catalogue and changed confirmed requirements under current governance before enabling fulfilment. Measure generation under representative bursts before making a capacity promise.
