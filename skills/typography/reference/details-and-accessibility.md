# Details and accessibility

Link underlines, selection, form text and decorative text.

## Underlines

Only links are underlined. A link's underline takes the font's own metrics:

```css
a {
  text-underline-position: from-font;
  text-decoration-thickness: from-font;
}
```

Or tune manually, with the project's link ink steps:

```css
a {
  text-decoration-thickness: 1px;
  text-underline-offset: 3px;
  text-decoration-color: var(--link-underline);
  transition: text-decoration-color 200ms ease-out;
}

a:hover {
  text-decoration-color: var(--link-underline-hover);
}
```

An abbreviation, a defined term or an action drawn as text takes no underline of its own, dotted or otherwise (`ui-patterns` → `reference/text-and-icons.md`). A list made only of links follows that entry too.

## Selection

- `::target-text` styles the phrase a shared link scrolls to.
- The Custom Highlight API styles ranges you pick yourself, like search matches, without extra markup.

## Forms and editable text

- `::placeholder` styles the hint in an empty field. A placeholder is never the label (`accessibility-review` → `reference/forms.md`).
- `caret-color` colors the blinking insertion bar. A fully custom caret is hard to build and rarely worth it.
- A field's text is at least `16px`, so iOS Safari never zooms on focus: `modern-css` → `reference/defensive.md` (*A form field's text is at least 16px*). A design that wants a smaller input on desktop sizes it up on mobile only, with `text-base sm:text-sm`, and the mobile input then differs from the desktop one.

## Decorative text

| Property | Effect |
| --- | --- |
| `::first-letter` | Drop cap, widely supported |
| `::first-line` | Styles only the first line |
| `initial-letter` | Sizes the drop cap; Safari needs `-webkit-initial-letter`, no Firefox yet |
| `background-clip: text` | Clips a background or gradient to the letter shapes |
| `-webkit-text-stroke` | Outlines the letters; works across modern browsers despite the prefix |
| `text-shadow` | Like `box-shadow` but follows the character shapes |

If `-webkit-text-stroke` draws lines inside the letters, the font has overlapping contours. Variable fonts often keep them unmerged, so use the static cut for stroked text.
