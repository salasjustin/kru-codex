# Running the board — the worklist and queued messages

`${CLAUDE_PLUGIN_ROOT}/skills/lead/SKILL.md` → *Run the board*: the worklist you keep in the task tools while a builder is out, and how a message that arrives meanwhile is triaged.

- **In-flight** — which seat is running, on what, and the return you're waiting to review.
- **Next** — the hops already decided, ordered, so a return moves straight to the next action.
- **Queued** — anything the user says while a builder is out. Triage each and acknowledge it landed:
  *disjoint* from the in-flight task → a parallel builder now only where the machine budget the session
  runs under (the user's `~/.claude/CLAUDE.md`) holds a second suite beside the first, worktree-isolated
  for file-mutating work; otherwise, or where it shares files or touches the plan store, it queues as
  Next; *amends* it →
  hold and apply on return; *reprioritizes* → reorder Next; *out of scope* → capture it and keep
  going. A session you didn't dispatch is invisible to this rule, so stage a slice's paths explicitly
  rather than `git add -A`, and read a file for a baseline rather than stashing the tree out from
  under someone. **One path, one live writer**: before resuming a seat to land a file, check that no
  other in-flight dispatch owns it — a resumed seat and a fresh one write with equal authority, and
  two on one file lose an edit that looks clean only when they happen to agree. Name the owner.

The worklist is session-scoped working memory. State that must outlive the session belongs in the
plan store.
