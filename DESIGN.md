---
version: alpha
name: NewYou
description: Approved NewYou visual tokens, component specifications and scoped design decisions.
colors:
  primary: "#0061ef"
  primary-deep: "#0000ee"
  ink: "#2d2c2b"
  ink-strong: "#141313"
  ink-soft: "#44423f"
  ink-muted: "#4b4c4d"
  ink-meta: "#63605d"
  canvas: "#f9f4f2"
  surface: "#ffffff"
  hairline: "#e2ded9"
  hairline-cool: "#d2d5de"
  on-primary: "#ffffff"
  on-canvas: "#000000"
  orb-saffron: "#ffce00"
  orb-pink: "#ffa1cc"
  orb-aqua: "#00a4ff"
  orb-grass: "#02873e"
  orb-ultraviolet: "#3b197f"

typography:
  display-xl:
    fontFamily: "Inter, sans-serif"
    fontSize: 64px
    fontWeight: 700
    lineHeight: 1
    letterSpacing: "-1.92px"
  display-lg:
    fontFamily: "Inter, sans-serif"
    fontSize: 52px
    fontWeight: 700
    lineHeight: 1.1
    letterSpacing: "-1.56px"
  display-md:
    fontFamily: "Inter, sans-serif"
    fontSize: 40px
    fontWeight: 700
    lineHeight: 1.15
    letterSpacing: "-1.2px"
  display-sm:
    fontFamily: "Inter, sans-serif"
    fontSize: 32px
    fontWeight: 700
    lineHeight: 1.2
    letterSpacing: "-0.96px"
  heading-md:
    fontFamily: "Inter, sans-serif"
    fontSize: 32px
    fontWeight: 500
    lineHeight: 1.2
    letterSpacing: "-0.96px"
  heading-sm:
    fontFamily: "Inter, sans-serif"
    fontSize: 24px
    fontWeight: 700
    lineHeight: 1.33
    letterSpacing: "-0.6px"
  body-lg:
    fontFamily: "Inter, sans-serif"
    fontSize: 24px
    fontWeight: 400
    lineHeight: 1.2
    letterSpacing: "-0.72px"
  body-md:
    fontFamily: "Inter, sans-serif"
    fontSize: 20px
    fontWeight: 400
    lineHeight: 1.5
    letterSpacing: "-0.2px"
  body-sm:
    fontFamily: "Inter, sans-serif"
    fontSize: 18px
    fontWeight: 500
    lineHeight: 1.44
    letterSpacing: "-0.18px"
  body-xs:
    fontFamily: "Inter, sans-serif"
    fontSize: 16px
    fontWeight: 400
    lineHeight: 1.5
    letterSpacing: 0
  button-md:
    fontFamily: "Inter, sans-serif"
    fontSize: 14px
    fontWeight: 700
    lineHeight: 1.1
    letterSpacing: 0
  caption:
    fontFamily: "Inter, sans-serif"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 1.15
    letterSpacing: "-0.12px"

rounded:
  sm: "8px"
  md: "16px"
  lg: "24px"
  xl: "32px"
  full: "800px"

spacing:
  xxs: "4px"
  xs: "6px"
  sm: "8px"
  md: "12px"
  base: "16px"
  lg: "24px"
  xl: "32px"
  2xl: "48px"

components:
  button-primary:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.button-md}"
    rounded: "{rounded.xl}"
    padding: "14.3px 24px"
    height: "48px"
  button-primary-hover:
    backgroundColor: "{colors.primary-deep}"
    textColor: "{colors.on-primary}"
    rounded: "{rounded.xl}"
  button-secondary:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.button-md}"
    rounded: "{rounded.full}"
    padding: "12.1px 24px"
    height: "48px"
    borderColor: "{colors.ink}"
  button-dark-pill:
    backgroundColor: "{colors.ink}"
    textColor: "{colors.on-primary}"
    typography: "{typography.button-md}"
    rounded: "{rounded.full}"
    padding: "8px 16px 8px 24px"
    height: "40px"
  button-tertiary-text:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    border: "0"
  top-nav:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body-xs}"
    height: "64px"
    padding: "16px 24px"
  nav-link:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    typography: "{typography.body-xs}"
    padding: "0"
  hero-headline:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    typography: "{typography.display-xl}"
    padding: "0"
  hero-subhead:
    backgroundColor: "transparent"
    textColor: "{colors.ink}"
    typography: "{typography.body-sm}"
    padding: "0"
  feature-chip:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body-sm}"
    rounded: "{rounded.md}"
    padding: "16px"
    height: "56px"
    borderColor: "{colors.hairline}"
  orb-tile:
    backgroundColor: "{colors.orb-saffron}"
    textColor: "{colors.ink}"
    typography: "{typography.heading-sm}"
    rounded: "{rounded.lg}"
    padding: "24px 19.2px 32px"
  testimonial-card:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.ink}"
    typography: "{typography.body-md}"
    rounded: "{rounded.md}"
    padding: "24px"
    borderColor: "{colors.hairline}"
  enterprise-band:
    backgroundColor: "{colors.primary}"
    textColor: "{colors.on-primary}"
    typography: "{typography.display-sm}"
    rounded: "{rounded.lg}"
    padding: "48px"
  text-input:
    backgroundColor: "{colors.surface}"
    textColor: "{colors.on-canvas}"
    typography: "{typography.body-xs}"
    rounded: "{rounded.sm}"
    padding: "24px 16px 8px"
    height: "58px"
    borderColor: "{colors.ink-muted}"
  faq-row:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.heading-sm}"
    padding: "24px 0"
    borderColor: "{colors.hairline}"
  footer-band:
    backgroundColor: "{colors.canvas}"
    textColor: "{colors.ink}"
    typography: "{typography.body-xs}"
    padding: "48px 24px"
  banner-link:
    backgroundColor: "{colors.orb-saffron}"
    textColor: "{colors.ink}"
    typography: "{typography.caption}"
    padding: "8px 16px"
    height: "32px"
---

# NewYou design authority

## Project authority note

Use this document for approved NewYou visual decisions. The [governance router](docs/governance/CURRENT_GOVERNANCE_ROUTER.json)
locates the Frontend Experience System. [The implementation guide](docs/development/design_system.md)
locates the executable components, runtime token aliases and proof.

- Use the canonical canvas for the page floor, charcoal ink for headings and
  body text, and white for the specified surface roles. Keep the catalogue's
  black `colors.on-canvas` in its specified input-value role.
- Reserve the catalogue's blue primary fill for the primary CTA and the defined
  enterprise band. Limit fills using `colors.primary-deep` to the primary CTA's
  explicit hover or pressed state. The secondary action remains neutral.
  Palette specimens do not grant new uses.
- Body and display use the shared Inter configuration. The catalogue records the
  current family and existing sizes, weights and geometry. The runtime font roles
  control selection and inheritance.
- The default system is flat. Keep existing radius tiers and documented
  component treatments. Use directional lighting and raised treatments only
  within the approved opt-in contracts below.
- Use the existing 1280px content cap and composition breakpoints at 744px,
  1128px and 1441px. Keep responsive behaviour tied to the actual layout.
- The 58px input height maps to `--spacing-design-input-height` as a component
  alias within the existing scale. Use the approved visible boundary for each
  field contract. The general participant input specification uses
  `colors.ink-muted`. The registration pilot and shared control contract
  resolve the approved `ink-meta` boundary where specified below. Keep the
  3:1 boundary contrast floor independently of any linter.
- Keep existing dark-mode and validation/error styling as temporary
  compatibility for states this document leaves undefined. Canonical dark,
  validation and status roles need approved foreground/background, boundary
  and focus pairings before expanded use.
  Existing DaisyUI and default Tailwind visual styling is frozen against new use.
- New implementation primitives and reusable components are JIT engineering
  when they preserve approved visual roles, values and behaviour. New visual
  values, roles or treatments require an explicit design authority decision.

## Source reference

The [Headspace extraction in repository history](https://github.com/Carpe-Diem-Media/NewYou/blob/3ea5fb6e28ad3ad7945825b83219ffb17d408b33/DESIGN.md)
records the original inspiration. Its brand-specific type, copy, illustrations
and page compositions are historical reference. NewYou's catalogue and the
project decisions in this document govern application work.

### Editable token contract and development reference

Owner decision, 2026-11-12: implement the proposed overhead-lighting treatment in
the development guide for visual refinement. Shared buttons may opt into
`treatment="lit"` and cards into `variant="raised"`; their default flat appearances
remain unchanged. This explicitly permits derived neutral elevation fills,
one-pixel directional borders, short downward shadows, a subtle vertical primary
CTA gradient and recessed pressed edges for those specimens. All values live in
`assets/css/design-tokens.css`, derived from the existing brand palette. The
component stylesheet owns the treatment, with native interaction states, visible
focus and solid/forced-colour fallbacks. Preserve the existing font, 48px button
height and radius roles. The guide compares flat and lit/raised examples; this
decision supersedes flat/no-shadow restrictions only for those opt-in examples,
not default production components, legacy screens or new dark/error states.
Candidate amounts remain subject to rendered contrast and owner visual review.

Owner refinement, 2026-11-14: give the Lit Primary a visible static sheen.
Raise `--action-light-strength` from 4% to 14% and use three vertical stops:
the lightened top, the unmodified semantic action colour at
`--action-shine-height: 12px`, and the existing 6% shaded base. The bright band
ends above the label, including wrapped labels at enlarged text sizes. Apply the same relationship to hover/pressed
colours. Preserve directional borders, geometry, restrained shadows and
solid/forced-colour fallbacks. This changes only the existing lit treatment;
no animation or new palette source is introduced.

Owner decision, 2026-11-12: self-host Inter and centralize font selection across the whole site. `assets/css/design-tokens.css` owns `--font-body`, initially `Inter, sans-serif`, and `--font-display`, initially `var(--font-body)`. Change `--font-body` once to update normal UI text and headings together. Override `--font-display` only for an intentional separate heading family. Canonical, default Tailwind and existing `--ny-font-*` consumers resolve these same roles. The legacy font-family values are superseded; its colors, sizes, error and dark-mode behavior are not migrated by this decision. The registered local Inter variable face supports the existing weights, including canonical 400/500/700, with `font-display: swap` and a sans-serif fallback. A replacement custom family needs its font asset registered once in this same CSS file. New font assets must carry their license.

The owner requested a token-driven NewYou style guide in WELL-112. The development-only guide may render every approved token as a labelled specimen, including palette swatches. A swatch is a reference sample, not permission to use its color as a general-purpose component surface.

`assets/css/design-tokens.css` holds editable `:root` values and maps them into the existing `design-*` Tailwind namespaces. `--primary` maps to `colors.primary`, `--primary-hover` to `colors.primary-deep`, and `--secondary` to `colors.ink`. Secondary remains the neutral outline/text role; it does not authorise a second saturated CTA. `--radius` is the 16px card radius, with the other existing radius tiers remaining separate. `--box-shadow` is `none`, preserving the flat system. `--font-body` selects the centrally configured Inter family. Existing type sizes, line heights, weights, spacing and palette values remain unchanged.

The content container is 1280px. `--gutter` and `--grid-gap` initially use the existing 24px spacing tier. A two-column grid starts at the 744px project tablet breakpoint and a three-column grid at the 1128px desktop breakpoint. Incomplete final rows may align to the start or centre while retaining the same card width. Guide-only preview widths use the project breakpoints and a 390px phone viewport; they do not add application breakpoints.

Owner-requested Phase 2, 2026-11-15, adds development-only layout candidates. `--design-layout-min` is a positive rem minimum, initially 12rem; `--design-layout-columns` is an integer from 1 to 12, initially 3; `--design-layout-narrow` is a positive rem allocation, initially 18rem; and `--design-layout-content-ratio` is greater than zero and at most one, initially 0.5. These inputs live once in `design-tokens.css`. Intrinsic fitting reads the local minimum, column limit and grid gap directly. Container and breakout specimens read the local content-width and gutter directly; their half-width cap exposes the lane relationships inside the guide. Feature lanes derive from the existing 24px and 48px spacing roles. Breakout remains opt-in within this guide; application caps, gutters, viewport breakpoints, cards and all visual defaults are preserved. No production layout migration or global section conversion is approved by these specimens.

Owner-requested Phase 3, 2026-11-15, adds bounded presentation contracts to the development guide. Heroicons use the existing 16/24/32px spacing tiers for sm/md/lg glyphs and plain/boxed neutral treatments. Card leading, inset and native-action slots retain flat defaults; raised remains opt-in. An inset derives elliptical corner radii as `max(0px, outer radius - uniform border - per-axis padding)`. Existing radius tiers do not change. Optional `--design-card-padding-inline` and `--design-card-padding-block` fall back to `--space-lg`; `--design-icon-size`, `--design-icon-padding` and `--design-icon-radius` fall back to their existing semantic roles at the consumer. These inputs accept nonnegative compatible lengths, with positive icon size. Local overrides live in canonical CSS, never caller inline styles. The labelled guide card overrides existing radius/padding tokens to make this relationship visible. No broad auto-radius, inverted corners, media/avatar framework, new shadow scale or production-page migration is introduced.


The guide's card specimen uses the approved white surface, charcoal text, hairline border, 16px radius, 24px padding and no shadow. Its headings use `heading-sm`, and its body uses `body-xs`. Plain text links use the existing charcoal navigation style with an underline and visible focus. The secondary button uses the existing outline-button definition, 48px height, 24px horizontal padding and full radius. Disabled examples preserve native disabled semantics and the existing appearance because no separate disabled palette is approved.

Editing a token updates all canonical consumers through CSS. Changes to locked visual values still require the corresponding intentional update to this file; the guide is a refinement tool and does not approve a replacement design by itself. Existing legacy screens remain on the temporary compatibility lane until deliberately migrated.

The owner's continuation on 2026-11-13 authorises hardening the editing mechanism
identified in the second-pass research. Semantic visual utilities read their
inputs at the consuming element; shared button/card lighting relationships are
re-evaluated at that component scope. This preserves all approved default values
and does not approve a new local theme, palette or global fluid-size migration.
The build-time design check validates the known literal fluid bounds/endpoints,
mix percentages and noise opacity. Viewport bounds must be positive, ordered rem
lengths; size endpoints are non-negative rem lengths and may deliberately
decrease. Percentages stay within 0..100 and noise opacity within 0..1. Each
numeric source input has one declaration. New supported expression forms require
an intentional extension to the validator, not bypassing the check. Arbitrary
runtime CSS overrides still require rendered verification.

### Color representation and refinement candidates

The owner approved extending the development reference with modern CSS color relationships, surface-treatment comparisons and fluid sizing. This intentionally extends the guide contract without replacing the flat application design or approving a new global surface role.

The `--palette-*-srgb` variables in `assets/css/design-tokens.css` are the single authored source for the exact palette in the catalogue. Existing semantic names such as `--primary`, `--secondary` and `--canvas` reference those sources. Where relative colors are supported, identity `oklch(from var(--palette-…-srgb) l c h)` conversion expresses the same color in OKLCH. The sRGB alias is the fallback. Do not change lightness, chroma, hue or alpha during this identity conversion. The palette check permits only this identity conversion and still rejects mismatches, unknown references, cycles and extra Tailwind palette roles. Changing a brand source still requires an intentional palette update here.

Development-only candidate tokens define:

- `--design-surface-tint`: 12% primary mixed with the white surface in Oklab. `--design-surface-shade`: 12% secondary ink mixed with the warm canvas. These are opaque reference pairs with measured text contrast, not new card or CTA variants.
- `--design-overlay`: 72% secondary ink mixed with transparency. It demonstrates a static scrim. It does not approve a modal implementation, an interaction-blocking layer or universal text-on-image contrast.
- `--design-gradient-soft`: a 135-degree canvas-to-tint wash, interpolated in Oklab where supported. The two-stop conventional gradient remains the fallback. It is a decorative specimen only, without a whole-background contrast claim. Tailwind exposes it as `bg-design-wash`.
- `--design-noise-image`: a local, seeded, monochrome SVG turbulence texture, tiled at 128px and composited at `--design-noise-opacity` 0.06. Noise is static, pointer-transparent and decorative. It must not carry information or reduce control/text legibility. No external texture request or animation is introduced.

Color-mix specimens fall back to existing opaque palette roles where the function is unsupported. The fallback scrim is opaque ink. The guide reports capabilities; fallback appearance is not presented as an identical mixed color.

Fluid sizing is a separate candidate comparison, not an automatic change to existing `--text-*`, `--space-*`, line-height, tracking or breakpoint contracts. `--fluid-vmin` is 30rem and `--fluid-vmax` is 75rem. Keep the lower bound below the upper bound. `--fluid` is clamped to 0 to 1. Its progression is static minimum, feature-detected trigonometric ratio, then feature-detected native `progress()`. No JavaScript controls sizing.

Independent semantic endpoints are display 2.5rem to 4rem, body 1rem to 1.125rem, section space 1rem to 3rem and gutter 1rem to 1.5rem. The display maximum is the existing 64px at the default 16px root. Rem-based endpoints intentionally grow with user font preferences; do not cap them with fixed pixels. These candidate values support direct visual comparison before a later explicit component-wide adoption. Breakpoints continue to control layout composition independently of continuous fluid sizing.

Owner-requested Phase 4, 2026-11-15, proves the actual registration template with shared components and promotes bounded container, stack, wrapping-row and auto-fit recipes. The pilot preserves exact EN/AF copy, native behavior and development-only eligibility. Its approved light palette remains explicit under legacy theme selections; other pages retain legacy styling. Existing ink-meta provides a discernible native field boundary, with radius-sm and input-height roles; associated neutral error text and aria-invalid carry validation without a new error palette. The optional container/grid inputs and 65ch readable measure are canonical CSS inputs. No copy/content/legal approval, participant release, global dark migration, breakout, fluid sizing or raised-card adoption follows from this proof.

Owner-requested Phase 5 adds semantic content/section/control spacing aliases mapped to the existing scale, opt-in prose flow and shared separators. Existing palette, type roles, button shine and default registration spacing remain intact. The legal response contract and broader participant journey remain outside this presentation extension.

Owner-requested typography pass, 2026-11-15, adds guide-only endpoint-first modular scale candidates with independent body/heading mobile and desktop bases and ratios. The existing native progress/trigonometric/static engine supplies interpolation. Candidate semantic Tailwind mappings and explicit typography-scope overrides remain separate from approved production roles. Captions and button labels retain their existing sizes; body candidates retain the existing body-xs minimum. Current production sizes, unitless leading, tracking, font selection, palette, shapes and premium CTA remain unchanged. Initial scale inputs and specimen overrides are comparison values, not visual approval or adoption.

Owner-requested contextual-spacing continuation, 2026-11-15, names card content/action gaps at their existing 16px values, independently of padding, prose and control spacing. Opt-in prose adds native figure/caption flow using existing caption typography and 8px separation, with explicit local/nested examples. No new production type, palette, geometry tier, media treatment or button appearance is approved by this extension.

Owner-requested border/divider continuation separates decorative, field-control, separator and lit-edge inputs while preserving their current width, style and color defaults. Optional purpose inputs resolve at the consumer and retain local base-width compatibility. Card inset corners subtract the selected flat/raised border width. Focus remains an outline; native state and the premium CTA shine, gradients and pressed-edge inversion remain intact. Guide comparisons and nested divider frames introduce no new approved palette, shape, type or release behavior.

Owner-requested surface continuation adds complete opaque color profiles for the existing plain, canvas, panel and raised backgrounds. Each boundary recomputes heading/body/muted/link/hover/focus roles from canonical profile inputs. Shared cards own plain/raised boundaries and retain their approved appearance; controls keep their own semantic fills. Nested surfaces reset resolved outputs. Guide comparisons do not approve new values, text over decorative treatments, a dark scheme or participant release.

Owner-requested native-form continuation extracts the existing checkbox/fieldset treatment into shared components. Native appearance, label hit area, accent and focus remain tied to the existing inputs. Optional field/choice gap and choice-label weight inputs resolve at each consumer; the pilot retains its existing age-label weight and privacy-error stack spacing. Help/error associations add no validation or business state. No new palette, type, geometry or participant-release values are approved.


### Owner-approved floating-label field specimens, 2026-11-16

WELL-112 adds an opt-in `label_placement="floating"` to shared text/email/password
fields and the development guide. Stacked fields retain their default markup and
appearance. The floating variant keeps its real label inside an uninterrupted
control border. Its in-flow label/value rows allow growth beyond the existing
58px minimum for long labels and enlarged text. Empty/unfocused labels move down
by half their line height; focus, values and autofill raise the label. The raised
scale derives from existing caption/body sizes using tan/atan2. Unsupported
transforms retain a readable in-flow label. Padding aliases reuse 16px inline
and 8px block spacing. Local inputs are `--field-padding-inline`,
`--field-padding-block`, `--field-label-size` and `--field-label-duration`,
with 160ms as the canonical default duration. Reduced motion removes transitions.
No palette, radius, lighting, CTA, validation, copy or production-form migration.
