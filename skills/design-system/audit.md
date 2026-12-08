<!-- the *Colour tokens* checks are adapted from `jakubkrehel/skills` (main, sha 0a657eaee0c43cbc6ec32ccb92abe9a946c972a6) → `skills/better-colors/token-naming.md`.
     Jakub Krehel, MIT © 2026 (`skills/composition/reference/color/LICENSE`, verbatim), recast as findings in this file's shape. -->

# audit — the rubric over a system that exists

Reads whatever the repo has — a generator, a hand-written stylesheet, a Tailwind `@theme` block — and stands alone: `create` need never have run.

Where no step rule is stated anywhere, infer one from the names far enough to locate the ladder, then **report the missing rule as a finding**. Writing an inferred rule into the file promotes one reader's guess to the authority every future value resolves against, which is the drift this pass exists to catch.

## Five findings, and no sixth

| finding | what it is | what it blocks |
|---|---|---|
| **no set** | a foundation with no closed ladder | everything downstream — the gate has nothing to resolve against |
| **no rule** | a ladder whose steps have no stated purpose | every future step choice — this is *what to build next* |
| **off-ladder** | a consumer spending a value that is no step, or a step from the wrong ladder — a fill token on a text line | nothing yet; it rots |
| **missing state** | a primitive or shell lacking a state its own rule names — a select with no disabled, a shell with no loading or empty slot | every screen that mounts it in that state; the builder invents one per screen |
| **orphan** | a step nothing spends | nothing. Report it as a **question**: either a hole in the parts, or a ladder longer than the product needs |

An **off-ladder** finding that the repo's conformance gate would already catch belongs to the gate — report the gate's absence instead, once (`${CLAUDE_PLUGIN_ROOT}/references/ui-practice.md` → *The conformance gate*).

## Colour tokens, checked in the same five findings

Read the token file against these. Each hit is one of the findings above, phrased as the next slice.

| check | finding |
|---|---|
| **Two tiers.** Primitives name a value (`--blue-600`, `--neutral-200`) and no component spends one; semantics name a job and are the only tier components spend. A theme, a white-label or an increased-contrast variant repoints the semantic tier, so a component on `--blue-600` has no seam | **off-ladder** (a primitive spent in a component) |
| **A third, component tier** (`--color-button-danger-bg`) is a documented exception: one is fine, twenty mean the semantic tier is missing roles | **no rule** for the missing roles |
| **Role inventory.** Surfaces (page, surface, raised, sunken, overlay scrim) · text (primary, secondary, disabled, inverse, on-accent) · borders (subtle, default, strong, focus ring, separator) · accent (subtle background, border, solid, solid hover, text) · per status shipped (subtle background, border, solid, text). A role with no token is built per screen. Separator and border are separate roles even when they share a value | **no rule** (a role no step is named for) |
| **Grammar.** One shape: `--color-{bg\|text\|border}-{variant}-{state}` for neutral roles, `--color-{accent\|danger\|…}-{subtle\|border\|solid\|text}-{state}` for accent and status. One word per concept: `text` not `fg`/`foreground`/`ink`, `bg` not `background`/`fill`, `border` not `stroke`/`line`, `accent` for the brand and `primary` only as "most prominent of its group". `--color-primary` beside `--color-text-primary` is the standing collision | **off-ladder** (a name outside the grammar) |
| **Anti-patterns.** Appearance at the semantic tier (`--color-blue-button`, `--color-light-gray`), a place of first use (`--color-sidebar-gray`), a numbered semantic (`--color-text-2`), a hue mixed with a state (`--color-gray-hover`) | **off-ladder**, with the role name that replaces it |
| **A token only in its role.** A `border` or `separator` token in `color:`, a `text` token in `background:`, borrowed because its value is right today and wrong at the next theme change | **off-ladder** (a step from the wrong ladder) |
| **A semantic nothing spends** | **orphan** (a question, as above) |

## Output

Findings first, **ordered by what they block**, each naming the screens or components it blocks. Then one line per foundation that is whole, so the reader can see all seven were checked.

Every finding is phrased as **the builder's next slice**, carrying the token name it would need: *the motion ladder has durations and no named transitions — nothing states which duration an entering overlay takes; add the four.*

**`nothing to add — dispatch` is one line, and is the expected answer** on a mature system. Manufacturing a finding to justify the pass wastes the caller's time.

## Done when

All seven foundations are read — the five ladders for set · rule · consumer, primitives and shells for their state sets — and every finding carries what it blocks and the slice that closes it.
