# NewYou participant experience · discovery round 1

Q86–Q95 accepted by the founder as prototype design direction. Clinical content and release approval remain separate.

## What is settled

Health, wellness and usable meals lead. Guidance style can change independently of the food, and an assessment does not replace eligibility. The programme Today experience is already defined in Product §21H.4. Extending it across the participant workspace is a design proposal.

Health Records owns the facts, their sources and verification. Safety & Eligibility owns restrictions and clearance. Plans & Nutrition owns adjustments. Habits, Journals & Progress owns routine tracking and private reflections. Professional Care owns scoped care relationships and professional cases. The interface can bring those records together without creating another owner.

Under Product §§21A, 21C.14–15 and 21F.12–22, a log does not trigger ordinary recalculation. Qualifying adjustments use a monthly review and approved trends. Safety intervention can occur immediately. A paused plan retains its history with a prominent warning and blocks new adjustments. Journals are private by default, separate from structured check-ins and not continuously monitored. §21L.10 reserves professional review for a controlled pilot with capacity, consent, scoped access, separate pricing and turnaround information.

## Accepted choices

| ID | Decision | Recommendation | Alternative and trade-off |
|---|---|---|---|
| Q86 | Home after sign-in | Use Today across products. A required action takes precedence, then the next meal, one selected habit and any due check-in. | Opening My week is faster for meal browsing but can bury an important action. |
| Q87 | Mobile navigation | Today, My week, Track, Progress and More. Put Shopping one tap from Today and My week. Pin active care requests to Today. | A permanent Shopping tab favours grocery trips over regular check-ins. |
| Q88 | Health profile | Group facts by goals, measurements, health and everyday routine. Show last update, source and verification on detail. Resume incomplete intake at the first outstanding section. | A single questionnaire is simpler initially but makes later corrections harder. |
| Q89 | Sensitive updates | Show a change summary before submitting profile edits. After submission show the current safety outcome and next action. Never delay an urgent safety path behind a routine edit. | A generic saved message hides whether the plan remains usable. |
| Q90 | Daily wellness | Let people pin a small selection of hydration, rest, movement or other supported habits. Keep the full catalogue in Track. | Showing every tracker daily adds work for someone focused on meals. |
| Q91 | Progress | Start with a seven-day recap and a 30-day view. Show consistency, energy and sleep first. Keep measurement charts available on demand. | A single weight-led chart gives little context and encourages frequent checking. |
| Q92 | Review timing | Replace the prototype’s next-week plan preview with a saved preference for the next eligible review. Show what was recorded, when review is due if known, and whether access is available. | A separate what-if preview is possible but could look like an issued replacement. |
| Q93 | Temperament | Offer a short optional guidance suggestion with a reason and a visible style switch. Respect explicit choices and offer the same controls without an assessment. | A full assessment report on Today displaces the daily task. |
| Q94 | Professional support | Give active cases a single status page with the next action, access scope, submitted material and outcome. Keep a safety hold distinct from a paid review request. | A conversation-first screen can imply an always-available service. |
| Q95 | Private reflections | Offer a separate journal entry from Track. Use synthetic entries in the demo and a separate preview for explicitly sharing a selected entry. | An inline note on a health check-in makes it unclear who can read it. |

## Evidence and limits

Compared worktree 21a2c97ad76fb213a10a7adc05a492b7666411b7 with verified main 3e055ffaf90510a631525fe3d1eeed1a83001e61. Governance and experience contracts matched. Reviewed Product v1.22.0, Architecture v1.1.1, Domain Map v1.2.0, Roadmap v1.2.5, experience decisions v0.7.0, design decisions 01–03 and the participant prototype. The current demo uses My week, Shopping and Check-in. Its next-week comparison is session-only.

Plane WELL-23, WELL-24, WELL-25 and WELL-34 are Backlog delivery gates. WELL-297 is an experimental TEST-only intake item in review. None is a production implementation assignment.

Ash evaluation for this round: retain the governed owning Domain action and policy boundaries. No runtime mechanism is selected here. Defer AshPostgres persistence, AshPhoenix forms, AshOban scheduling, state transitions, Signals for cross-domain reactions and Temporal Resources for history until the corresponding delivery scope is ready. No dependency, schema, clinical threshold, sales policy, reminder schedule or access rule is proposed. Approval of these interface choices does not approve clinical content or change the roadmap.

## Prototype walkthrough · Q86–Q95

Open NewYou-Participant.html and choose Explore a sample day. To include checkout and screening, choose Try checkout instead. From NewYou-Operations.html, use Plans → Participant preview → Open participant journey. The two files have separate in-memory sessions. Within one tab, Back to admin and Resume participant journey preserve your place.

1. Today shows a synthetic Monday. Log breakfast to advance to lunch. Open Shopping list or My week to inspect the same meals. The photo is illustrative.
2. In Track, pin Movement and record a partial completion. Add water and select sleep and energy. Switch Progress between seven and thirty days. Historical entries are illustrative. Only the final day uses the current session. A saved check-in records a preference without recalculation. The sample purchase has no ongoing adjustments.
3. Open More → Health profile. Change a sample measurement and review the source history. Simulate a safety pause. Today prioritises the hold, My week retains the previous plan as history and My Care shows the review separately from the practitioner service. Reset the demo to try another scenario.
4. Open More → My Care. Preview the scope before granting demo access. In Track → Private journal add a sample entry, preview sharing and grant access to that entry. Revoke access or simulate a response to close the case. No messages are sent. The three-working-day example is illustrative.
5. Use More → Guidance & temperament to change how meals appear. The sample assessment suggestion appears with the bundle. Both examples retain the same controls, meals and portions.

The bilingual examples demonstrate interactions only. They do not implement authentication, durable history, health-data processing, live care, clinical assessment, billing or production access control. Reloading resets the session.
