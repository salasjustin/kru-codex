# Reporting

The severity ladder and the Output template for a review. The `accessibility-reviewer` seat copies the template verbatim.

**Severity.** `HIGH` prevents a task, hides content from assistive technology or creates a systemic failure. `MEDIUM` makes an interaction meaningfully harder. `LOW` is isolated polish. These are the escalation triggers, `HIGH` on sight even where the criterion is a recommendation elsewhere: a missing accessible name, a missing focus indicator and a pointer path with no keyboard path. So are motion ignoring reduced motion, loss at 320px or 200%, meaning carried by color alone, and text over an image, video, gradient or translucency with no scrim (reported as unreadable, never as a ratio). An AAA criterion, an APG convention or a 44px target is a recommendation and never `HIGH`.

## Output template

```markdown
## Accessibility Audit: [Design/Page Name]
**Standard:** WCAG 2.2 AA (contrast excluded) | **Date:** [Date]

### Summary
**Findings:** [X] | **HIGH:** [X] | **MEDIUM:** [X] | **LOW:** [X]
**Verdict:** Block | Approve
**How it was checked:** measured in a browser | static from source | mixed
**What wasn't verified:** [every check not run; always 1.4.3, 1.4.11 and 2.4.13, which are the design's]
```

Group findings under the principle each violates, ordered by severity, one row per root cause listing every location it appears in:

| Severity | Location | Before | After | Why |
| --- | --- | --- | --- | --- |

`Location` is `path/to/file:line`. `Why` names the WCAG criterion or principle and the user impact.

End with `Block` when any `HIGH` remains, `Approve` otherwise, leaving the rest in the table as work to do. Never `Approve` coverage you did not inspect. With nothing to report, state "No actionable accessibility findings" and report verification. Contrast is the design's, so an `Approve` is never a full-AA claim: the seat's report names 1.4.3, 1.4.11 and 2.4.13 as unassessed.
