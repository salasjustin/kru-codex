# Contrast

Contrast is judged between a **foreground color**, meaning text, an icon or a UI element, and the **background color** it actually renders against, usually the nearest ancestor that paints one. Identify that background first. Judging against the page background when the element sits on a card gives the wrong answer.

Contrast is APCA, judged by the designer and recorded per pair in the design system (`skills/design-system/SKILL.md`). A builder never computes it, and no WCAG ratio is a target or a finding here (`skills/accessibility-review/SKILL.md` leaves it unassessed). The targets below are what the designer judges a pair against.

## APCA thresholds

Lc, Lightness Contrast, is APCA's measure of perceived contrast. These levels simplify APCA's full font-size and weight lookup table:

| Content type | Minimum |
| --- | --- |
| Body text, columns or blocks of text | Lc 75, preferred Lc 90 |
| Non-body text such as labels and headlines | Lc 60 |
| Large text, at least `36px` regular or `24px` bold | Lc 45 |
| Fine-detail or outline icons | Lc 45 |
| Solid icons and UI components | Lc 30 |
| Non-text that only has to be discernible, such as dividers | Lc 15 |

Disabled and placeholder text: aim for Lc 30 so they stay legible.

Lc is signed. Positive means dark text on a light background, negative means light text on a dark background. Compare the absolute value against the threshold.

## Fix a failing pair only on request

**Change lightness first.** It is the channel contrast responds to. Hue and saturation move the judged Lc far less.

Move the foreground away from the background in perceived lightness, holding hue and saturation, then re-judge the pair. Keeping hue fixed is what stops a contrast fix becoming a palette change.

```css
/* Failing: text too close to its background in lightness, under the recorded body target */
color: #7d93b0;
background: #eef2f7;

/* Fixed: darker text, same hue, clear of the target */
color: #2b3a4f;
background: #eef2f7;
```

Two constraints on the fix:

- **Mid-lightness backgrounds cap what is achievable.** On a background near OKLCH `L` `0.75`, even pure black text reaches only about Lc 60. Body text needs a background near one extreme, so a mid-range background is the thing that has to change.
- **Pushing lightness can push the color out of gamut.** Reduce saturation as needed to keep it renderable. See [color-formats.md](color-formats.md).

## Pick text polarity from the background

APCA scores black and white text on the same background differently from how the eye's crossover suggests, so the designer judges both on the actual pair rather than assuming a crossover. A higher score does not by itself meet the target.

## What to check

- **Every pair, in every appearance.** APCA scores mirrored pairs differently, so a pair passing in light mode can fail in dark.
- **Translucent surfaces.** A color on a `backdrop-filter` header or an overlay shifts with whatever scrolls behind it. Judge against the lightest and darkest content it can sit over, or make the surface opaque enough that the shift cannot break the pair.
- **Computed colors.** `color-mix()`, relative color syntax and opacity modifiers resolve at render time; judge the rendered result, not the declaration.
- **Text over images.** There is no single background color. Judge the worst region, or guarantee one with a scrim.
