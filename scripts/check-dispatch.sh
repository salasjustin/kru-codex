#!/bin/bash
# the handoff gate (hooks/check-handoff.sh) as a check a runner calls on its own,
# before it holds a dispatch for a person to approve. the gate is a pretooluse hook,
# the earliest hook on the dispatch tool — but a runner can hold the call for a person
# ahead of that, and then the refusal lands after the one moment a person read that
# brief, and the approval and the turn that followed it buy nothing. this runs the same
# scans on the same payload, so the refusal can reach the agent instead.
#
# the gate itself is the one that refuses a real dispatch; this never replaces it. a
# clean brief here still meets the hook, which is what supplies the learnings channel
# and the report path (the gate's tail) — those are additions this check cannot make.
#
# usage: printf '%s' "$payload" | bash scripts/check-dispatch.sh [plugin root]
#   the plugin root defaults to the directory above this script's own, so no caller
#   has to know the gate's path or arguments.
#   stdin   the pretooluse payload for the dispatch tool: an object whose tool_input
#           holds subagent_type and prompt, and a cwd naming an existing directory.
#           session_id is read when present.
#   stdout  nothing, on every path.
#   stderr  the gate's refusal line on 2; what stopped the check on 3; nothing on 0.
#   exit 0  the gate would not refuse this brief.
#   exit 2  refused. stderr holds the gate's own reason, the text its seat reads.
#   exit 3  the check could not run. not a pass: a caller may still let the dispatch
#           through, but never as a brief the gate cleared.
#
# the scans are the gate's, so a refusal here is a refusal there, with one exception
# held on purpose: the gate logs a refusal to the refusal log and the session ledger
# (skills/roster/learn.md sweeps the first for misfires, dispatch-auditor grades the
# second), and a check that logged would count one brief twice and push older lines
# out of the refusal log's cap. so this points KRU_HOME at a scratch directory and
# drops it on the way out — which is also why a caller needs no hygiene rule of its own.
root=${1:-}
[ -n "$root" ] || root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)
hook="$root/hooks/check-handoff.sh"

# a precondition the gate fails open on (exit 0, dispatch allowed) because it could not
# scan the brief, or is switched off, is a 3 here instead: fail-open is right for a gate
# in the call's path and wrong for a check whose 0 a runner reads as a verdict. a brief
# the gate has no rule for (a seat the plugin does not ship, dispatch-auditor) stays a 0,
# as it is there.
stop() { printf 'check-dispatch: %s\n' "$1" >&2; exit 3; }

command -v jq >/dev/null 2>&1 || stop "jq is not on PATH, so the gate cannot read a brief"
[ -n "$root" ] && [ -d "$root/agents" ] || stop "no agents directory under '${root:-.}': not a kru plugin root"
[ -r "$hook" ] || stop "no readable gate at $hook"
[ -r "$root/scripts/kru-store.sh" ] || stop "no readable store helper at $root/scripts/kru-store.sh"
# the gate reads KRU_NO_GATE as "allow everything", so the brief would go unchecked.
# the store helper fills it from the /plugin option, so it is read after sourcing that.
( . "$root/scripts/kru-store.sh" >/dev/null 2>&1; [ -z "${KRU_NO_GATE:-}" ] ) ||
  stop "the gate is switched off (KRU_NO_GATE, or CLAUDE_PLUGIN_OPTION_KRU_NO_GATE from /plugin), so it refuses nothing here"

input=$(cat) || stop "could not read the payload on stdin"
[ -n "$input" ] || stop "no payload on stdin"
printf '%s' "$input" | jq -e . >/dev/null 2>&1 || stop "the payload on stdin is not valid JSON"
# a payload whose shape drifted would otherwise read as a clean brief, the one verdict
# this check must never give by accident — so every field the scans read is required
# here, where the gate treats a missing one as nothing to check.
read_field() { printf '%s' "$input" | jq -r "if (.tool_input | type) == \"object\" then (.tool_input.$1 // \"\") else \"\" end" 2>/dev/null; }
seat=$(read_field subagent_type)
[ -n "$seat" ] || stop "the payload names no .tool_input.subagent_type"
[ -n "$(read_field prompt)" ] || stop "the payload carries no .tool_input.prompt"
# without a cwd it can enter, the gate skips every scan of the repo's own files
cwd=$(printf '%s' "$input" | jq -r 'if (.cwd | type) == "string" then .cwd else "" end' 2>/dev/null)
[ -n "$cwd" ] && [ -d "$cwd" ] || stop "the payload names no .cwd that is an existing directory, so the gate would skip its scans of the repo"

scratch=$(mktemp -d 2>/dev/null) || stop "could not make a scratch directory for the gate's log"
trap 'rm -rf "$scratch"' EXIT INT TERM
# an ordinary brief scans in well under a second; the cap is for a pathological one,
# since a check that hangs stalls the very dispatch it is checking. it matches the
# timeout hooks.json gives the real hook, so a brief that outlasts one outlasts both.
cap=10
limit=()
command -v timeout >/dev/null 2>&1 && limit=(timeout "$cap")

# the gate's stdout is its updatedInput for the real dispatch, which a pre-check has
# nothing to apply it to: dropped here, and the hook writes it again on the real call.
reason=$(
  export KRU_HOME="$scratch"
  # belt and braces: the gate's two logs both hang off KRU_HOME, so the scratch root
  # already covers them; these three pick the store's backend and one project's store path.
  unset KRU_STORE_REPO KRU_STORE_URL KRU_PROJECT_STORE
  printf '%s' "$input" | "${limit[@]}" bash "$hook" "$root" 2>&1 >/dev/null
)
status=$?

# bash exits 2 on a syntax error too, so a gate that no longer parses would otherwise
# read as a refusal in words of its own. a 2 counts only with the gate's own line, and
# only at the start of a line: bash quotes the offending line in a syntax error, so an
# unanchored match would read a broken gate's quote of the refusal as a refusal.
refusal="kru handoff gate refused the dispatch"
case $status in
  0) exit 0 ;;
  2)
    case $reason in
      "$refusal"* | *"
$refusal"*) printf '%s\n' "$reason" >&2; exit 2 ;;
      *) stop "the gate exited 2 without a refusal line: ${reason:-no output}" ;;
    esac
    ;;
  124) stop "the gate did not finish within $cap seconds" ;;
  *) stop "the gate exited $status: ${reason:-no output}" ;;
esac
