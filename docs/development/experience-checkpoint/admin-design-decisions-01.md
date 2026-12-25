# NewYou operator experience · Session 1

12 December 2026 · Working design record alongside [the capability map](admin-reconnaissance-2026-12-12.md). These choices guide prototypes. They do not create implementation tickets, permissions or release authority.

**Current priority** · [Health, nutrition and plans lead the experience. Temperament supports how guidance is presented.](admin-design-decisions-02.md)

## Accepted in the first round

1. Combine Shopify’s organisation, Linear’s efficient workflows and Stripe’s presentation of complex information with NewYou’s existing visual identity.
2. Use a collapsible grouped sidebar, favourites and relevant counters. Use horizontal navigation inside each area. Group destinations under Workspace, People, Wellness, Experiences, Publishing, Business, Engagement, Insights and System.
3. Start with one combined Command Centre and allow focused workspaces and saved views. Defer freely arranged widgets.
4. Use side panels for quick inspection, split views for repeated queue work, pages for substantial edits and small dialogs for confirmation.
5. Introduce permission-aware search and keyboard navigation first. Add commands only when the corresponding governed action exists.
6. Make routine configuration self-service where allowed. Preserve versioning, reviews and specialist controls.
7. Prototype the shell, Command Centre, Work and participant support together with synthetic cases. Follow with Content Studio and Commerce.

## Accepted in the second round

8. Keep the sidebar order stable. Expand the selected workspace and collapse unrelated authorised groups. “All my work” restores the combined view.
9. Allow pins, saved filters, column selection, density, remembered workspace and a personal reset. Defer widget configuration.
10. Give major sections an overview where operators have meaningful indicators. Open smaller tools directly.
11. Default to light mode with dark and system preferences.
12. Build an interactive synthetic prototype before backend integration. Use [Shadcn UI Kit](https://shadcnuikit.com/dashboard/default) as a visual reference within the existing NewYou design language.

## Prototype scope

Open the local prototype (`NewYou-Operations.html`). The original approved shell (`NewYou-Operations-v1.html`) is preserved. The second prototype (`NewYou-Operations-v2.html`) extends Command Centre and Work with participant records, Content Studio and Commerce. Role previews illustrate access boundaries with fictional records. The real application must enforce policies on the server for searches, counts, individual fields, direct links and actions, and handle revoked permissions. A workspace changes focus only.

Preferences are local to this browser and example operator when storage is available. Work changes reset on reload. No account, message, payment, access right or participant record is changed. The standalone file is a design review artifact. The LiveView implementation remains a separate delivery step.

## Participant support

Use a synthetic participant who can read the purchased report but cannot open their plan. Start in the Command Centre, open the issue, inspect permitted access evidence, route the issue and return to the same queue. Compare Support and Finance views of the same case. Verify that permissions, safe references and status explanations remain consistent throughout.

Search for NY-1042 and follow the participant access link. Check the case timeline, add a fictional internal note and route the issue to Entitlements. Switch to Finance to inspect the accepted order without the Support note.

## Content Studio

Open Library and choose Rest and temperament. Edit the English and Afrikaans variants, change the shared cover and switch between article and homepage previews. Save changes for this session or request a bilingual review. Compare the request with the published version in the version history. The example stops at review and does not publish. Images reuse the journal, sunrise and stretch photographs from the NewYou layout library.

## Commerce

Open Orders and inspect order 5810. Under Offers, increase the proposed bundle total to R369.00 and adjust the assessment allocation to R170.00, leaving R199.00 for the plan. Check the difference and submit the local request. The original order remains at R349.00. These prices are examples. The prototype can withdraw a request and retain its draft. It cannot approve or activate offers.

## Design choices to review

The bilingual example asks for both introductions before sending one combined review. The price editor uses a future date relative to 12 December 2026 in South African time. Both choices illustrate a workflow and do not establish production policy. Displayed notes, review requests and draft changes are local to the open document and disappear on refresh.
