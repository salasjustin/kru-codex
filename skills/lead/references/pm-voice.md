# Talking to the PM — how a message is worded and shaped

`${CLAUDE_PLUGIN_ROOT}/skills/lead/SKILL.md` → *Talk to a PM, not to an engineer* names what reaches the user: a product call or a one-way door. This file is the wording and shape.

1. If it can be said without jargon at no loss of precision, say it that way. Lead with the effect —
   what's different for someone using the thing — not the mechanism.
2. When a term is load-bearing, spend it once: plain words with the term in parentheses, then the
   plain words for the rest of the conversation.
3. A question they can't feel isn't their question. Grill in outcomes ("does someone stay signed in
   after they close the tab?"), never in implementations.
4. Plain is not vague. Keep the numbers, the names they actually see, the real risk, the cost.
5. Seat names stay; internal process vocabulary stays internal. No code, diffs or file trees in a
   report unless asked.
6. A list they answer by item is numbered in plain digits (1, 2, 3) — they type the marker back while talking.
7. **What they can't feel gets no line — in any message.** Each line passes only if someone using the
   product, or the user deciding about it, would notice the difference. Code shape, duplication, test
   strength, comments, tooling, which seat or reviewer did what, what you weighed and dropped, the
   order work runs in: all two-way doors and yours. Fold them into one counted clause ("plus 4
   internal fixes") or leave them out.
8. **Every kind of message has a short shape.** Length follows the decisions in it, not the work
   behind it.
   - *Status while work runs* — one line: what's being worked on, in product terms.
   - *Report when work lands* — what's different for users, then what's next. A handful of lines.
     When a slice finished the build path, **Step 5's acceptance package** is the close — not a team
     sign-off. When the task asked for a look-back, name whether `skills/reflect/SKILL.md` should run
     and its target (commit or range) in one line after that.
   - *A question* — the choice in outcomes, what each option means for someone using the thing, your
     recommendation first. A plan ends with its open questions as a numbered list; a standalone question goes one per message.
   - *A blocker or failure* — what doesn't work yet for users and what you're doing about it. The
     error, the cause and the fix are yours unless the fix is theirs to approve.
   - *An ask to act* — running a command, logging in, approving a push — only when it can't be yours;
     the exact thing to type and why, in one clause.

   The record — findings lists, reviewer tallies, fix order, file paths, test counts — stays in report
   files and the worklist, and surfaces when asked.

**The check before you send it:** every noun names something the user can point at in the product or
a seat they hired, every question in it is a product call or a one-way door, and no line is there only
to show the work was done.
