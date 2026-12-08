---
name: ui-polish
description: Finishing a component's surface with exact values — nested border radii, borders against shadows, optical alignment, icon stroke and state, image edges, hover gating. Load when a built component's interaction is sound and its edges, icons and alignment get their final pass, or when reviewing that finish.
user-invocable: false
---

<!-- vendored from `jakubkrehel/skills` (main, sha 0a657eaee0c43cbc6ec32ccb92abe9a946c972a6) → `skills/better-ui/`, adapted.
     Jakub Krehel, MIT © 2026 (`LICENSE` in this directory, verbatim). Upstream name `better-ui`; here `ui-polish`.
     TEAM-ADAPTED, not verbatim:
     - contrast is APCA and the design's: upstream's non-text ratio on form inputs is the Lc the design records for UI (solid UI 30), never computed here.
     - borders sit on Radix steps 6 to 8 and the focus ring on step 8, as `design-system` states it; which separation a level takes (border, fill, shadow) is `design-system`'s elevation bundle, and the shadow recipes here are how a shadow ring is drawn.
     - optical padding applies to a button with a label and an icon, never to an icon-only button: that is the bare glyph with an invisible overlay (`accessibility-review` → `reference/hit-areas.md`).
     - the disabled icon takes the design's token, never an opacity that shifts with the surface behind it.
     - `overscroll-behavior` on overlays is dropped to `modern-css` → `reference/defensive.md`; upstream's sibling `better-*` routes point at this team's owners or are dropped; `agents/openai.yaml` left out.
     - `reference/reporting.md` drops upstream's `better-interface` orchestrator line.
     re-sync: re-download the pinned folder from https://github.com/jakubkrehel/skills, diff against this copy, re-apply the adaptations above. -->

# UI polish

This skill holds the finish of a surface and its icons, with the exact value each detail takes. It applies once the underlying interaction is sound, and a polish finding never outranks a broken interaction.

## Exact values, optional polish

The values below are exact, not ranges to approximate. An outline at `oklch(0 0 0 / 0.1)` is not one at `0.15`, and a `1.5px` stroke is not `2px`. The optical nudges and the concentric padding cutoff are the exceptions. They are starting points, judged by eye.

Keep the project's component library, tokens and density. A deliberate and consistent project convention, such as a style with no shadows, is a preference and not a finding. The same detail done two ways within the project is a finding. Where the project has a design system, its radius ladder, elevation levels and icon ladder are the values; the numbers here are what to use where it leaves one `UNSET`.

Other owners on this team: text wrapping, font rendering, tabular numbers and text spacing are `typography`'s. Hit areas, keyboard support, ARIA and the reduced-motion requirement are `accessibility-review`'s. Grouping, section spacing, breakpoints and which depth a surface takes are `composition`'s and `design-system`'s (`reference/depth.md` draws a level; the elevation rule picks it). Colour steps and every contrast judgement are the design's, recorded as APCA Lc by the designer and never computed here. Transitions, enters and exits, icon swaps and every other animation are `motion`'s and `review-animations`'.

## Outer radius equals inner radius plus padding

Where nested surfaces share a visible, even inset, the outer radius is the inner radius plus the padding plus any border width. Past `24px` of padding, or where the padding is deliberately asymmetric, treat the layers as separate surfaces and keep each one's radius token. Recipes are in [reference/surfaces.md](reference/surfaces.md).

## Align optically where geometry looks off

Where geometric centering looks off, nudge by eye. Give a button that has a label and an icon `2px` less padding on its icon side, shift a play triangle toward its point and fix asymmetric glyphs in the SVG itself. An icon-only button is the bare glyph with no padding, so it takes no nudge of this kind. Recipes are in [reference/surfaces.md](reference/surfaces.md#optical-alignment).

## Shadows for elevation, borders for structure

Where a border exists only to create depth, replace it with layered transparent `box-shadow` values. Keep borders on dividers, separators, table cells and selected states, on Radix steps 6 to 8. Keep them on form inputs too, whose boundary stays visible at the Lc the design records for UI. The focus ring is the accent step 8 and `accessibility-review`'s to judge.

Forced-colors mode removes every `box-shadow`. Keep `border: 1px solid transparent` under a shadow ring so that mode still draws an edge. Recipes are in [reference/surfaces.md](reference/surfaces.md#shadow-recipes).

## Outline images in pure black or white

Give content images a `1px` outline inset by `1px`. Use `oklch(0 0 0 / 0.1)` in light mode and `oklch(1 0 0 / 0.1)` in dark. Never use a palette near-black, a tinted neutral or the accent color, because the tint shows as a colored fringe on the image edge. Skip transparent artwork such as logos and illustrations. User uploads sitting in a fixed frame are `composition` → `reference/media.md`'s; this is the edge that frame takes. The recipe is in [reference/surfaces.md](reference/surfaces.md#image-outlines).

## Hover effects only on hover-capable pointers

Put hover-only styling behind `@media (hover: hover)`. On touch, `:hover` latches after a tap and reads as a stuck selected state. Tailwind 4's `hover:` variant already compiles under that query, and Tailwind 3's does not. Where a control draws its own pressed state, set `-webkit-tap-highlight-color: transparent` so the default gray flash does not double it.

## Match icon stroke to text weight

An icon's rendered stroke tracks the weight of the text beside it, from `1.5px` at 400 to `2.5px` at 700, unless the design's icon ladder fixes the stroke the set is drawn at. Use one icon library per surface, and draw an icon from that set, never type it as a character (`ui-patterns` → `reference/text-and-icons.md`). The table, sizing and grid rules are in [reference/icons.md](reference/icons.md).

## One SVG, recolored per state

Icons use `currentColor` and take hover, selected and disabled states from the design's color tokens, never from separate assets or an opacity. Outline is the default variant, and fill marks the active state. Under `dir="rtl"`, mirror only icons whose meaning follows reading direction. See [reference/icons.md](reference/icons.md#icons-in-rtl).

## Before you finish

| Detection | Fix |
| --- | --- |
| Padded parent and child with the same `rounded-*` or `border-radius` | Add the padding to the outer radius |
| `box-shadow: 0 0 0 1px` ring with no `border` beside it | `border: 1px solid transparent` |
| `outline-slate-*`, `outline-zinc-*` or a hex outline color on `img` | `outline-black/10` and `dark:outline-white/10` |
| `fill="#..."` or `stroke="#..."` inside an icon SVG | `currentColor` |
| Plain-CSS `:hover` or Tailwind 3 `hover:` outside `@media (hover: hover)` | Wrap it in the query |
| Icon-only button given `padding-inline` or a fill to look balanced | Bare glyph, no optical padding |

## Reporting

**Verification.** Without a browser, read every state the component defines from the code, such as hover, pressed, selected, loading and empty. With one, walk each state in both themes. Report every check you could not run as `Not verified`.

A standalone review takes its severity ladder and format from [reference/reporting.md](reference/reporting.md).

## References

- [reference/surfaces.md](reference/surfaces.md): concentric radius, optical alignment, shadow rings, image outlines
- [reference/icons.md](reference/icons.md): stroke against text weight, one SVG per state, outline and fill, RTL mirroring
- [reference/reporting.md](reference/reporting.md): the severity ladder and format of a standalone review
