#!/bin/bash
# the Antigravity build runs every hook through this, never a script directly. it reshapes
# Antigravity's payload into the one the hook scripts read, runs the script as it is, and reshapes
# what comes back — so a rule lives in one script and the builds cannot drift apart.
#   agy-adapter.sh <Event> <hook> [script args...] <plugin root>      payload on stdin, like any hook
#
# what changes on the way in (Antigravity sends camelCase protojson):
#   conversationId -> session_id · continuationActive -> stop_hook_active · transcriptPath, cwd and
#   hookEventName -> their snake_case names · toolCall.{name,args} -> tool_name, tool_input, with the
#   tool name as Claude Code spells it (run_command -> Bash, read_file -> Read, ...)
#   invoke_subagent   its args carry the subagent name and the prompt, under whatever case the key has,
#                     and become the Agent call's {subagent_type, prompt, description}. codex-adapter
#                     reads that call as a spawn_agent, so the call goes to it in that shape
#   lastUserInput     -> prompt, for the PreInvocation event: Antigravity has no UserPromptSubmit, and
#                     `record-prompt` (a PreInvocation hook here) writes each prompt into the shadow
#   transcriptPath    Antigravity's transcript is its own format (snake_case JSONL with PascalCase
#                     args), so the two transcript gates read the shadow transcript codex-adapter
#                     writes. this adapter hands the reshaped payload to codex-adapter and does not
#                     write a second shadow: the shell-read rename and the shadow code are its own
#   the plugin root   hooks.json names it "." (the hook runs in the directory that holds hooks.json,
#                     and ${CLAUDE_PLUGIN_ROOT} is not substituted), which a script would take as a
#                     relative path. the adapter sits in <root>/hooks, so it hands the scripts that
# what changes on the way out:
#   a Stop hook's {"decision":"block"}  -> {"decision":"continue"}, Antigravity's word for it
#   a PreToolUse permissionDecision deny or ask -> decision deny or ask; an updatedInput -> overwrite,
#                     with decision allow beside it, and the prompt put back under the key it came from
#   a PreToolUse hook that exits 2 with a message on stderr (the way a script blocks a call) -> a deny
#                     whose reason is that message, since the decision on stdout is what Antigravity reads
# silence stays silence: Antigravity allows a call whose hook prints nothing, and treats `{}` or a
# decision with an empty value as a deny. so every path that means "no opinion" — a script that printed
# nothing, or something this cannot map — prints nothing at all and exits 0.
# fail open: no jq, an unknown hook or an unwritable store means the hook did nothing, and a script
# that crashes is a hook that did nothing too.
event=${1:-}; hook=${2:-}
[ -n "$event" ] && [ -n "$hook" ] || exit 0
shift 2
command -v jq >/dev/null 2>&1 || exit 0
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
codex="$here/codex-adapter.sh"
[ -f "$codex" ] || exit 0
root=$(cd "$here/.." && pwd)
args=("$@")
last=$((${#args[@]} - 1))
[ "$last" -ge 0 ] && [ "${args[$last]}" = . ] && args[$last]=$root
input=$(cat) || exit 0

# a key may come in any case (Antigravity's transcript uses PascalCase), and a value may be a JSON
# string inside a string
case "$event" in PreInvocation) cevent=UserPromptSubmit ;; *) cevent=$event ;; esac
tool_args='(.toolCall.args // {}) | if type == "string" then (try fromjson catch {}) else . end | if type == "object" then . else {} end'
norm=$(printf '%s' "$input" | jq -c --arg ev "$cevent" '
  def unq: if type == "string" and test("^\".*\"$"; "s") then (try fromjson catch .) else . end;
  def norm: ascii_downcase | gsub("[_-]"; "");
  def pick($names): . as $a | first($names[] as $n | $a | to_entries[] | select((.key | norm) == $n) | .value | unq) // null;
  def claude: ({run_command: "Bash", read_file: "Read", write_file: "Write", write_to_file: "Write",
                edit_file: "Edit", replace_file_content: "Edit", notebook_edit: "NotebookEdit",
                invoke_subagent: "spawn_agent"})[.] // .;
  ('"$tool_args"') as $a
  | (.toolCall.name // "") as $name
  | ($name | claude) as $tool
  | (if $tool == "spawn_agent" then
       {agent_type: ($a | pick(["subagenttype", "subagent", "subagentname", "agentname", "agent", "name"]) // ""),
        message: ($a | pick(["prompt", "message", "task", "instructions", "query"]) // ""),
        task_name: ($a | pick(["description", "taskname", "title"]) // "")}
     elif $tool == "Bash" then
       $a + (($a | pick(["command", "commandline", "cmd"])) as $c | if $c == null then {} else {command: $c} end)
     elif $tool == "Read" or $tool == "Write" or $tool == "Edit" or $tool == "NotebookEdit" then
       $a + (($a | pick(["filepath", "absolutepath", "path", "targetfile", "file"])) as $p | if $p == null then {} else {file_path: $p} end)
     else $a end) as $input
  | {session_id: (.conversationId // ""), stop_hook_active: (.continuationActive // false),
     cwd: (.cwd // .workspacePaths[0]? // ""), hook_event_name: $ev, transcript_path: (.transcriptPath // null)}
    + (if $name != "" then {tool_name: $tool, tool_input: $input} else {} end)
    + (if $ev == "UserPromptSubmit" then {prompt: (.lastUserInput // "")} else {} end)' 2>/dev/null) || exit 0
[ -n "$norm" ] || exit 0
# a turn with no user input has no prompt to record
[ "$hook" = record-prompt ] && [ -z "$(printf '%s' "$norm" | jq -r '.prompt // empty' 2>/dev/null)" ] && exit 0

err=$(mktemp 2>/dev/null) || exit 0
trap 'rm -f "$err"' EXIT
out=$(printf '%s' "$norm" | bash "$codex" "$cevent" "$hook" "${args[@]}" 2>"$err")
rc=$?

if [ "$event" = PreToolUse ] && [ "$rc" -eq 2 ]; then
  jq -nc --arg r "$(cat "$err")" --arg h "$hook" '{decision: "deny", reason: (if $r == "" then "blocked by the kru hook " + $h else $r end)}' 2>/dev/null
  exit 0
fi

if [ -n "$out" ]; then
  orig=$(printf '%s' "$input" | jq -c "$tool_args" 2>/dev/null)
  [ -n "$orig" ] || orig='{}'
  printf '%s' "$out" | jq -c --arg ev "$event" --argjson orig "$orig" '
    def norm: ascii_downcase | gsub("[_-]"; "");
    def prompt_key: first(["prompt", "message", "task", "instructions", "query"][] as $n | $orig | keys[] | select(norm == $n)) // "prompt";
    if $ev == "PreToolUse" then
      (.hookSpecificOutput // {}) as $h
      | ($h.permissionDecision // "") as $d
      | ($h.updatedInput.message // null) as $m
      | prompt_key as $k
      | ($orig[$k] | type == "string" and test("^\".*\"$"; "s")) as $quoted
      | if $d == "deny" or $d == "ask" or $m != null then
          {decision: (if $d == "deny" or $d == "ask" then $d else "allow" end)}
          + (if ($h.permissionDecisionReason // "") != "" then {reason: $h.permissionDecisionReason} else {} end)
          + (if $m != null then {overwrite: ($orig + {($k): (if $quoted then ($m | tojson) else $m end)})} else {} end)
        else empty end
    elif $ev == "Stop" then
      if .decision == "block" then {decision: "continue"} + (if (.reason // "") != "" then {reason: .reason} else {} end) else empty end
    else empty end' 2>/dev/null
fi
[ -s "$err" ] && cat "$err" >&2
exit 0
