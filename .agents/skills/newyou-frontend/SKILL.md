---
name: newyou-frontend
description: Use for NewYou frontend components, layout, CSS, theme changes, and browser interactions.
---

# NewYou frontend

Use [the governance router](../../../docs/governance/CURRENT_GOVERNANCE_ROUTER.json)
to find the current Frontend Experience System. Read [DESIGN.md](../../../DESIGN.md)
for approved visual decisions and [the implementation guide](../../../docs/development/design_system.md)
for recipes, theme compatibility and proof. Inspect the affected
[components](../../../lib/new_you_web/components/design),
[runtime tokens](../../../assets/css/design-tokens.css), markup and tests.

## Implement with one visual authority

- NewYou owns visual decisions. Native CSS custom properties own runtime tokens,
  derived values and themes. Tailwind v4 compiles token-backed utilities and
  supports local composition. Consult `tailwind-design-system` for compiler
  and utility mechanics when needed. Use project roles, HEEx and the existing
  theme selector in place of the skill's sample palette and React conventions.
- Phoenix and HEEx own markup and component contracts. LiveView owns
  application interaction. Use native HTML semantics and reuse established
  NewYou components before introducing more. Retain Heroicons.
- Preserve existing DaisyUI and default visual utilities only for existing
  consumers. Use the canonical system for new work and migrate legacy consumers
  incrementally. Automatic.css and Chelekom Styled are references.
- For a real interaction gap, assess native HTML, Phoenix or LiveView, and
  existing NewYou components before comparing Chelekom Headless with a custom
  interaction. Consider one component at a time. Check version compatibility,
  generated CSS and hooks, keyboard and focus behaviour, LiveView updates and
  accessible states before adoption. Evaluate sources as needed. Neither
  Chelekom nor DaisyUI requires an MCP server.
- Make routine layout, token-derived calculation and interaction choices within
  approved contracts. Escalate changes to brand values, unapproved theme or
  feedback roles, action hierarchy, or other visual decisions that need authority.

Use the generated Phoenix skill when working with Phoenix or LiveView APIs.
Use the generated Ash skill for Ash-backed work. Verify material API behaviour
against installed or version-matched official sources. Use generic
`frontend-design` only when a task calls for a substantial new visual
composition. Apply NewYou's approved visual rules.

## Verify the affected interface

Preserve applicable English and Afrikaans copy, semantics and content
eligibility. Use `mix design.check` and focused component and
[browser proof](../../../test/assets) for the affected routes and states.
Cover keyboard and focus, contrast, reflow and text enlargement, reduced motion,
and applicable no-script, theme and assistive-technology behaviour. Use the
[project Hallmark policy](../../../docs/development/design_system.md#hallmark).
Hand off final verification to [`code-change-verification`](../code-change-verification/SKILL.md).
