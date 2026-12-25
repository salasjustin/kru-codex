#!/bin/bash
# the Codex build runs every hook through this, never a script directly. it reshapes Codex's
# payload into the one the hook scripts read, runs the script as it is, and reshapes what comes
# back — so a rule lives in one script and the two builds cannot drift apart.
#   codex-adapter.sh <Event> <hook> [script args...]      payload on stdin, like any hook
#
# what changes on the way in:
#   spawn_agent       {agent_type, message, task_name} -> the Agent call's {subagent_type, prompt, description},
#                        under any namespace: Multi-Agent v2 names the tool `collaborationspawn_agent`
#   a shell read of a lead, designer, brainstorm or brief SKILL.md -> a Read of that file, for
#                        require-lead and record-read only; every other hook sees the Bash call
#   transcript_path   -> a shadow transcript of the shape the two transcript gates scan. Codex's own
#                        transcript is a different format, so `record-prompt` (a UserPromptSubmit
#                        hook) writes each prompt into the shadow, a `$kru:<skill>` mention as the
#                        command line a /kru:<skill> would have left, and `record-read` (a PostToolUse
#                        hook on Bash) adds each skill-file read once the call has run
# what it answers itself, because Codex differs from Claude Code there:
#   a sealed brief    Codex encrypts a spawn's `message` on its way to the seat, so no hook can read
#                        it, and a line added to the ciphertext would break it. check-handoff and
#                        log-dispatch leave such a call alone, and `seat-context` (a SubagentStart
#                        hook) hands the seat the lines check-handoff would have supplied
#   `seat-edits`      (a PreToolUse hook on apply_patch) refuses a file edit from a seat whose tools
#                        line has no edit tool: a Codex role cannot take a tool away or narrow the sandbox
# what changes on the way out:
#   an updatedInput from check-handoff gets permissionDecision "allow" beside it, which Codex
#   requires and Claude Code does not, and its prompt goes back into spawn_agent's `message`
#   hook messages on stdout JSON (`additionalContext`, `systemMessage`, `reason`) and stderr are
#   rewritten from Claude Code tool/skill terms (`Read`, `Grep`, `Glob`, `Bash`, `/kru:`,
#   `run_in_background`) to Codex 0.180 terms (`exec_command`, `apply_patch`, `$kru:`,
#   `spawn_agent`, `wait_agent`)
# everything else — exit status and every other JSON field — passes through untouched.
# fail open: no jq, an unknown hook or an unwritable store means the hook did nothing.
event=${1:-}; hook=${2:-}
[ -n "$event" ] && [ -n "$hook" ] || exit 0
shift 2
command -v jq >/dev/null 2>&1 || exit 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$here/../scripts/kru-store.sh" 2>/dev/null || exit 0
input=$(cat) || exit 0

sid=$(printf '%s' "$input" | jq -r '.session_id // empty' 2>/dev/null)
sid=${sid//[^A-Za-z0-9_-]/_}
shadow_dir="$(kru_path tmp)/codex-transcripts"
shadow=""
[ -n "$sid" ] && shadow="$shadow_dir/$sid.jsonl"

if [ "$hook" = record-prompt ]; then
  [ -n "$shadow" ] || exit 0
  mkdir -p "$shadow_dir" 2>/dev/null || exit 0
  # a session that never ends leaves its shadow behind; keep the dir bounded
  find "$shadow_dir" -type f -mtime +7 -delete 2>/dev/null
  # a mention of a skill this plugin ships is that skill's run, tagged as its slash command would be
  skills=$(cd "$here/../skills" 2>/dev/null && for d in */; do [ -f "$d/SKILL.md" ] && printf '%s\n' "${d%/}"; done)
  printf '%s' "$input" | jq -c --arg skills "$skills" '
    (.prompt // "") as $p
    | ($skills | split("\n")) as $known
    | ([$p | scan("(?<![A-Za-z0-9_$])\\$kru:([a-z][a-z0-9-]*)(?![A-Za-z0-9_-])") | .[0]
          | select(. as $n | $known | index([$n]))]
        | unique | map("<command-name>/kru:" + . + "</command-name>") | join("")) as $cmd
    | {type: "user", message: {content: ($cmd + $p)}}' >> "$shadow" 2>/dev/null
  exit 0
fi

# the seat file named by a payload's agent_type; empty for an agent that is not one of kru's
seat_file() {
  local seat
  seat=$(printf '%s' "$input" | jq -r '.agent_type // empty' 2>/dev/null)
  case "$seat" in ''|*[!a-z0-9-]*) return ;; esac
  [ -f "$here/../agents/$seat.md" ] && printf '%s' "$here/../agents/$seat.md"
}

if [ "$hook" = seat-edits ]; then
  [ -n "$KRU_NO_GATE" ] && exit 0
  file=$(seat_file)
  [ -n "$file" ] || exit 0
  tools=$(grep -m1 '^tools:' "$file") || exit 0
  printf '%s' "$tools" | grep -qE '\b(Edit|Write|NotebookEdit)\b' && exit 0
  printf 'kru seat gate: %s reports and leaves the files to a builder. Put this change in your return as a finding, with the file and the fix. A report file goes through exec_command, at the path you were given.\n' "$(basename "$file" .md)" >&2
  exit 2
fi

# ciphertext is one long token with no spaces; a brief someone wrote never is
if [ "$hook" = check-handoff ] || [ "$hook" = log-dispatch ]; then
  if printf '%s' "$input" | jq -e '(.tool_input.message? // "") | type == "string" and test("^gAAAA[A-Za-z0-9_=-]{40,}$")' >/dev/null 2>&1; then
    [ -n "$sid" ] && mkdir -p "$shadow_dir" 2>/dev/null && : > "$shadow_dir/$sid.sealed" 2>/dev/null
    exit 0
  fi
fi

# check-handoff's supplied lines, taken from its answer to a stand-in brief that trips none of its
# scans, so their text lives in that script alone. a readable brief already carries them
if [ "$hook" = seat-context ]; then
  [ -n "$sid" ] && [ -e "$shadow_dir/$sid.sealed" ] || exit 0
  file=$(seat_file)
  [ -n "$file" ] || exit 0
  stand_in='read-only: brief.md'
  printf '%s' "$input" | jq -c --arg seat "$(basename "$file" .md)" --arg p "$stand_in" '{
      session_id, cwd, hook_event_name: "PreToolUse", tool_name: "Agent",
      tool_input: {subagent_type: $seat, prompt: $p, description: ((.agent_id // "")[-8:])}}' 2>/dev/null |
    bash "$here/check-handoff.sh" "$@" 2>/dev/null |
    jq -c --arg p "$stand_in" '(.hookSpecificOutput.updatedInput.prompt // "" | ltrimstr($p) | ltrimstr("\n\n")) as $add
      | select($add != "")
      | {hookSpecificOutput: {hookEventName: "SubagentStart",
          additionalContext: ("Supplied for your brief; where the brief names its own path, use that one.\n\n" + $add)}}' 2>/dev/null
  exit 0
fi

# a shell read counts as a Read only as one command with one path, bare or in balanced quotes: no
# separator, redirect, expansion or escape anywhere, since a false match lets a command past the gates.
# require-lead still decides whether the path is the plugin's own contract. only require-lead and
# record-read see the rename: brainstorm-guard exempts a read-only Bash call but gates a Read
norm=$(printf '%s' "$input" | jq -c --arg shadow "$shadow" --arg hook "$hook" '
  (.tool_input.command? // "" | if type == "string" then . else "" end) as $cmd
  | "skills/(lead|designer|brainstorm|brief)/SKILL\\.md" as $file
  | "[^\\s\\x27\"`$\\\\|;&<>()]*" as $bare
  | "[^\\n\\x27\"`$\\\\|;&<>()]*" as $quoted
  | ("^\\s*(cat|head|tail|nl|bat|sed -n ([0-9,]+p|\\x27[0-9,]+p\\x27|\"[0-9,]+p\"))[ \\t]+"
      + "(\\x27(?<sq>" + $quoted + $file + ")\\x27|\"(?<dq>" + $quoted + $file + ")\"|(?<bare>" + $bare + $file + "))\\s*$") as $read_re
  | ([$cmd | capture($read_re)][0]) as $read
  | if (.tool_name // "" | endswith("spawn_agent")) then
      .tool_input = {
        subagent_type: (.tool_input.agent_type // ""),
        prompt: (.tool_input.message // ""),
        description: (.tool_input.task_name // "")
      }
    elif .tool_name == "Bash" and $read != null and ($hook == "require-lead" or $hook == "record-read") then
      .tool_name = "Read"
      | .tool_input = {file_path: ($read.sq // $read.dq // $read.bare)}
    else . end
  | if $shadow != "" and .hook_event_name == "PreToolUse" then .transcript_path = $shadow else . end' 2>/dev/null) || exit 0
[ -n "$norm" ] || exit 0

# PostToolUse fires only for a call that ran, so a read some PreToolUse hook refused is never recorded
if [ "$hook" = record-read ]; then
  [ -n "$shadow" ] || exit 0
  mkdir -p "$shadow_dir" 2>/dev/null || exit 0
  printf '%s' "$norm" | jq -c 'select(.tool_name == "Read" and .tool_input.file_path != null)
    | {type: "assistant", message: {content: [{type: "tool_use", name: "Read", input: {file_path: .tool_input.file_path}}]}}' >> "$shadow" 2>/dev/null
  exit 0
fi

script="$here/$hook.sh"
[ -f "$script" ] || exit 0

if [ -n "$shadow" ] && [ "$event" = PreToolUse ]; then
  case "$hook" in require-lead|brainstorm-guard)
    mkdir -p "$shadow_dir" 2>/dev/null && { [ -e "$shadow" ] || : > "$shadow"; } 2>/dev/null ;;
  esac
fi

err=$(mktemp 2>/dev/null) || exit 0
trap 'rm -f "$err"' EXIT
out=$(printf '%s' "$norm" | bash "$script" "$@" 2>"$err")
rc=$?

if [ "$hook" = check-handoff ] && [ -n "$out" ]; then
  orig=$(printf '%s' "$input" | jq -c '.tool_input // {}' 2>/dev/null)
  fixed=$(printf '%s' "$out" | jq -c --argjson orig "${orig:-null}" '
    if .hookSpecificOutput.updatedInput != null and $orig != null then
      .hookSpecificOutput |= (.permissionDecision = "allow"
        | .updatedInput = ($orig + {message: (.updatedInput.prompt // $orig.message)}))
    else . end' 2>/dev/null) && [ -n "$fixed" ] && out=$fixed
fi

codex_msg_jq='
def codex_msg:
  gsub("Read \\$\\{CLAUDE_PLUGIN_ROOT\\}/skills/setup/SKILL\\.md \\((?<p>[^)]+)\\)"; "invoke $kru:setup (or read " + .p + ")")
  | gsub("invoke kru:lead \\(or Read (?<p>[^)]+)\\)"; "invoke $kru:lead (or read " + .p + " via exec_command)")
  | gsub("Read (?<p>[^\\n]+?/skills/lead/SKILL\\.md) \\(or invoke the kru:lead skill;"; "read " + .p + " via exec_command (or invoke $kru:lead;")
  | split("the Read tool, or Bash with ") | join("exec_command with ")
  | gsub("Dispatch the kru:dispatch-auditor subagent exactly once, in the foreground \\(run_in_background false\\) so it has returned before you answer"; "Spawn the dispatch-auditor role once via spawn_agent (agent_type \"dispatch-auditor\") and collect it with wait_agent before you answer")
  | gsub("invoke kru:designer"; "invoke $kru:designer")
  | gsub("or kru:designer"; "or $kru:designer")
  | gsub("answering a /kru: command"; "answering a $kru: skill")
  | gsub("plain read-only Bash commands"; "plain read-only exec_command calls")
  | gsub("Read, Grep and Glob still need the load\\."; "apply_patch and non-read-only exec_command calls still need the load.")
  | gsub("Read, Grep and Glob need the load too\\."; "apply_patch and non-read-only exec_command calls need the load too.")
  | gsub("(?<![A-Za-z0-9_/:$-])/kru:(?<s_name>[a-z][a-z0-9-]*)"; "$kru:" + .s_name);
'

if [ -n "$out" ]; then
  rewritten=$(printf '%s' "$out" | jq -c "$codex_msg_jq"'
    if type == "object" then
      (if (.hookSpecificOutput.additionalContext? | type) == "string" then .hookSpecificOutput.additionalContext |= codex_msg else . end)
      | (if (.systemMessage? | type) == "string" then .systemMessage |= codex_msg else . end)
      | (if (.reason? | type) == "string" then .reason |= codex_msg else . end)
    else . end' 2>/dev/null) && [ -n "$rewritten" ] && out=$rewritten
  printf '%s\n' "$out"
fi
if [ -s "$err" ]; then
  rewritten_err=$(jq -Rrs "$codex_msg_jq"'codex_msg' < "$err" 2>/dev/null)
  if [ -n "$rewritten_err" ]; then
    printf '%s\n' "$rewritten_err" >&2
  else
    cat "$err" >&2
  fi
fi
exit "$rc"
