#!/bin/bash
# tests for agy-adapter.sh: each case is a payload shaped like the ones Antigravity's hook events send
# (conversationId, hookEventName, transcriptPath, workspacePaths, toolCall.{id,name,args} with
# run_command / read_file / write_file / invoke_subagent, camelCase protojson), run through the adapter into the real
# hook script. what Antigravity reads back is stdout only, and a hook that prints nothing allows the
# call while `{}` denies it, so every "no opinion" case below asserts empty stdout, not just exit 0.
# run: bash hooks/agy-adapter.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
adapter="$here/agy-adapter.sh"

sandbox=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=t@t
home="$sandbox/home"
cwd="$sandbox/cwd"
mkdir -p "$home/.claude" "$cwd"
audit="$home/.kru/audit"
rundir=$root          # a hook runs in the directory that holds hooks.json, which is the plugin root

pass=0 fail=0
report() {
  if $2; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL: %s\n  %s\n' "$1" "$3"
  fi
}

# run <Event> <hook> <payload-json> [script args...] — sets $out (stdout), $err (stderr) and $code.
# the plugin root arrives as "." and is the last argument, as hooks.json passes it
run() {
  local event=$1 hook=$2 payload=$3; shift 3
  local errf="$sandbox/err"
  out=$(cd "$rundir" && printf '%s' "$payload" | env -u KRU_HOME -u KRU_PROJECT_STORE -u KRU_STORE_URL -u KRU_STORE_REPO \
    -u KRU_NO_GATE -u KRU_NO_LEAD_GATE -u KRU_NO_AUDIT -u KRU_NO_STORE_SYNC -u CLAUDE_PLUGIN_ROOT -u PLUGIN_ROOT \
    HOME="$home" bash "$adapter" "$event" "$hook" "$@" "." 2>"$errf")
  code=$?
  err=$(cat "$errf")
}
silent() { [ "$code" -eq 0 ] && [ -z "$out" ]; }
denied() { [ "$code" -eq 0 ] && printf '%s' "$out" | jq -e --arg m "$1" '.decision == "deny" and (.reason | test($m))' >/dev/null 2>&1; }

# a payload: base fields every Antigravity event carries, plus the jq object passed in
payload() { # <event> <sid> <extra-json>
  jq -nc --arg e "$1" --arg s "$2" --arg c "$cwd" --argjson x "$3" \
    '{conversationId:$s, cwd:$c, hookEventName:$e, transcriptPath:"/nonexistent/agy.jsonl", workspacePaths:[$c], modelName:"gemini", stepIdx:1, executionNum:1, invocationNum:1} + $x'
}
tool() { # <event> <sid> <tool name> <args-json>
  payload "$1" "$2" "$(jq -nc --arg n "$3" --argjson a "$4" '{toolCall:{id:"c1", name:$n, args:$a}}')"
}
edit_call() { tool PreToolUse "$1" write_file '{"TargetFile":"/tmp/a.txt","CodeContent":"hi"}'; }
bash_call() { tool PreToolUse "$1" run_command "$(jq -nc --arg c "$2" '{CommandLine:$c}')"; }
# the PostToolUse Antigravity sends once a shell call has run, which is when a read reaches the shadow
ran_call() { run PostToolUse record-read "$(tool PostToolUse "$1" run_command "$(jq -nc --arg c "$2" '{CommandLine:$c}')")"; }
prompt() { run PreInvocation record-prompt "$(payload PreInvocation "$1" "$(jq -nc --arg p "$2" '{lastUserInput:$p}')")"; }

# --- require-lead: the lead gate, fed by the shadow transcript ----------------------------------------
prompt s1 "fix the failing build"
report "record-prompt prints nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse require-lead "$(edit_call s1)"
report "an edit before the lead contract is loaded is denied, with the absolute path of the contract and not ./" \
  "$(denied 'has not loaded the lead contract' && printf '%s' "$out" | jq -e --arg p "$root/skills/lead/SKILL.md" '.reason | contains($p)' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
report "the deny names only a decision and a reason" "$(printf '%s' "$out" | jq -e 'keys == ["decision","reason"]' >/dev/null 2>&1 && echo true || echo false)" "[$out]"
run PreToolUse require-lead "$(edit_call s1)"
report "the gate fires once per session, and a call it lets through prints nothing at all" "$(silent && [ "$out" != "{}" ] && echo true || echo false)" "exit $code [$out]"

prompt s2 'build it with $kru:lead please'
run PreToolUse require-lead "$(edit_call s2)"
report "a \$kru:lead mention in the prompt loads the contract, and the allow is silence" "$(silent && [ -z "$err" ] && echo true || echo false)" "exit $code [$out] [$err]"

prompt s3 "start on the build"
run PreToolUse require-lead "$(bash_call s3 "cat $root/skills/lead/SKILL.md")"
c1=$code; o1=$out
ran_call s3 "cat $root/skills/lead/SKILL.md"
run PreToolUse require-lead "$(edit_call s3)"
report "a shell read of skills/lead/SKILL.md that ran loads the contract" "$([ "$c1" -eq 0 ] && [ -z "$o1" ] && silent && echo true || echo false)" "exits $c1/$code [$o1] [$out]"

# a native read_file goes through the hooks the built hooks.json wires to it, matched as Antigravity
# matches them, so a read the wiring misses leaves the gate shut
agyb="$sandbox/agy-build"
bash "$root/scripts/build-codex.sh" --target agy "$agyb" >/dev/null 2>&1
posted() { # <sid> <tool name> <args-json>: every PostToolUse hook whose matcher takes the tool
  local p h hooks
  p=$(tool PostToolUse "$1" "$2" "$3")
  hooks=$(jq -r --arg t "$2" '.kru.PostToolUse[] | .matcher as $m | select($m == "*" or ($t | test("^(" + $m + ")$")))
    | .hooks[].command | capture("PostToolUse (?<h>[a-z-]+)").h' "$agyb/hooks.json" 2>/dev/null)
  for h in $hooks; do run PostToolUse "$h" "$p"; done
}
prompt s3r "start on the build"
run PreToolUse require-lead "$(tool PreToolUse s3r read_file "$(jq -nc --arg p "$root/skills/lead/SKILL.md" '{AbsolutePath:$p}')")"
c1=$code; o1=$out
posted s3r read_file "$(jq -nc --arg p "$root/skills/lead/SKILL.md" '{AbsolutePath:$p}')"
run PreToolUse require-lead "$(edit_call s3r)"
report "a read_file of skills/lead/SKILL.md, wired as hooks.json wires it, loads the contract" "$([ -f "$agyb/hooks.json" ] && [ "$c1" -eq 0 ] && [ -z "$o1" ] && silent && echo true || echo false)" "exits $c1/$code [$o1] [$out]"

# the live case above proves the read is wired; a read of any other file must leave the gate shut
prompt s3n "start on the build"
posted s3n read_file "$(jq -nc '{AbsolutePath:"/elsewhere/README.md"}')"
posted s3n read_file "$(jq -nc --arg p "$root/skills/tdd/SKILL.md" '{AbsolutePath:$p}')"
run PreToolUse require-lead "$(edit_call s3n)"
report "a read_file of a file that is not a lead contract, one under the plugin root too, leaves the gate shut" "$([ -f "$agyb/hooks.json" ] && denied 'has not loaded the lead contract' && echo true || echo false)" "exit $code [$out]"

prompt s4 "look around"
run PreToolUse require-lead "$(bash_call s4 "git status")"
c1=$code; o1=$out
run PreToolUse require-lead "$(edit_call s4)"
report "a read-only shell command is exempt and leaves the gate armed" "$([ "$c1" -eq 0 ] && [ -z "$o1" ] && denied 'has not loaded' && echo true || echo false)" "[$o1] [$out]"

prompt s5 "go"
run PreToolUse require-lead "$(bash_call s5 "cat $root/skills/lead/SKILL.md; touch x")"
report "a command after a semicolon is not a read of the contract" "$(denied 'has not loaded the lead contract' && echo true || echo false)" "exit $code [$out]"

# the gate reads the shadow transcript and not Antigravity's own, which is another format
agytx="$sandbox/agy-transcript.jsonl"
printf '%s\n' '{"type":"USER_INPUT","content":"<command-name>/kru:lead</command-name>"}' > "$agytx"
run PreToolUse require-lead "$(payload PreToolUse s6 "$(jq -nc --arg t "$agytx" '{transcriptPath:$t, toolCall:{id:"c1", name:"write_file", args:{TargetFile:"/tmp/a"}}}')")"
report "a lead load that is only in Antigravity's own transcript does not open the gate" "$(denied 'has not loaded the lead contract' && echo true || echo false)" "exit $code [$out]"

# a turn with no user input writes nothing to the shadow
prompt s7 ""
shadow_s7=$(find "$home" -name 's7.jsonl')
report "a PreInvocation with no user input records no prompt" "$([ -z "$shadow_s7" ] && silent && echo true || echo false)" "found [$shadow_s7]"

# a session id is a file name in the shadow dir and nothing more
prompt '../escape' 'build it with $kru:lead please'
inside=$(find "$home/.kru" -path '*/codex-transcripts/*' -name '*escape*' | wc -l | tr -d ' ')
report "a session id with slashes stays one file inside the shadow dir" "$([ "$inside" = 1 ] && [ -z "$(find "$home" -name '*escape*' -not -path '*/codex-transcripts/*')" ] && echo true || echo false)" "inside $inside"

# --- brainstorm-guard: no writes between the brainstorm load and the unlock -----------------------------
prompt b1 'let us brainstorm: $kru:brainstorm a new cli'
run PreToolUse brainstorm-guard "$(edit_call b1)"
report "an edit after a brainstorm load is denied" "$(denied 'brainstorm writes nothing' && echo true || echo false)" "exit $code [$out]"
run PreToolUse brainstorm-guard "$(bash_call b1 "echo hi > note.txt")"
report "a shell write is denied too" "$(denied 'brainstorm writes nothing' && echo true || echo false)" "exit $code [$out]"
run PreToolUse brainstorm-guard "$(bash_call b1 "ls")"
report "a read-only shell command passes in silence" "$(silent && echo true || echo false)" "exit $code [$out]"
prompt b1 "go"
run PreToolUse brainstorm-guard "$(edit_call b1)"
report "the user's go unlocks the writes" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse brainstorm-guard "$(edit_call b-none)"
report "a session that never brainstormed is untouched" "$(silent && echo true || echo false)" "exit $code [$out]"

# --- check-handoff: the brief gate on invoke_subagent ----------------------------------------------------
spawn() { # <sid> <subagent> <prompt>: args as Antigravity names them, PascalCase
  tool PreToolUse "$1" invoke_subagent "$(jq -nc --arg t "$2" --arg m "$3" '{SubagentName:$t, Prompt:$m, Description:"review-pass", Extra:"keep"}')"
}
run PreToolUse check-handoff "$(spawn h1 code-reviewer "Review the diff. The bug is at src/app.ts:42. See inbox.md")"
report "a brief with a file:line coordinate is denied" "$(denied 'handoff gate refused the dispatch to code-reviewer' && echo true || echo false)" "exit $code [$out]"

run PreToolUse check-handoff "$(spawn h2 code-reviewer "Review the diff in the working tree, and say what breaks. kru-review inbox.md")"
report "a clean brief to a seat passes in silence" "$(silent && echo true || echo false)" "exit $code [$out]"

run PreToolUse check-handoff "$(spawn h3 code-reviewer "Review the diff in the working tree, and say what breaks.")"
ok=true
[ "$code" -eq 0 ] || ok=false
printf '%s' "$out" | jq -e '
  .decision == "allow"
  and (.overwrite.Prompt | startswith("Review the diff") and test("learnings channel"))
  and .overwrite.SubagentName == "code-reviewer" and .overwrite.Extra == "keep" and .overwrite.Description == "review-pass"
  and (keys | sort) == ["decision", "overwrite"]' >/dev/null 2>&1 || ok=false
report "a supplied line comes back as allow with an overwrite of the original args, the prompt under its own key" "$ok" "exit $code [$out]"

run PreToolUse check-handoff "$(tool PreToolUse h3 invoke_subagent "$(jq -nc '{subagent:"code-reviewer", prompt:"\"Review the diff in the working tree, and say what breaks.\""}')")"
printf '%s' "$out" | jq -e '.decision == "allow" and (.overwrite.prompt | fromjson | test("learnings channel"))' >/dev/null 2>&1 && ok=true || ok=false
report "a prompt that came as a JSON-encoded string goes back the same way" "$ok" "exit $code [$out]"

run PreToolUse check-handoff "$(spawn h4 worker "Do the thing at src/app.ts:42")"
report "a subagent that is not a kru seat passes in silence" "$(silent && echo true || echo false)" "exit $code [$out]"

# --- log-dispatch and nudge-audit: the dispatch ledger and the stop that reads it ---------------------------
run PostToolUse log-dispatch "$(tool PostToolUse l1 invoke_subagent '{"SubagentName":"better-auth-specialist","Prompt":"wire the session cookie","Description":"auth"}')"
ok=true
{ silent && [ -f "$audit/l1.jsonl" ]; } || ok=false
tail -1 "$audit/l1.jsonl" 2>/dev/null | jq -e '.seat == "better-auth-specialist" and .desc == "auth" and (.prompt | test("session cookie")) and .block_o == true' >/dev/null 2>&1 || ok=false
report "an invoke_subagent call lands in the session ledger as that seat, and prints nothing" "$ok" "exit $code [$out], ledger: $(cat "$audit/l1.jsonl" 2>/dev/null)"

run PostToolUse log-dispatch "$(tool PostToolUse l2 invoke_subagent '{"SubagentName":"worker","Prompt":"x"}')"
report "a subagent that is not a seat logs nothing" "$([ ! -e "$audit/l2.jsonl" ] && echo true || echo false)" "ledger present"

run Stop nudge-audit "$(payload Stop l1 '{"continuationActive":false,"terminationReason":"done","fullyIdle":true}')"
printf '%s' "$out" | jq -e '.decision == "continue" and (.reason | test("dispatch audit pending")) and (keys | sort) == ["decision","reason"]' >/dev/null 2>&1 && ok=true || ok=false
report "a Stop hook's block is spelled continue, with its reason, and block appears nowhere" "$([ "$ok" = true ] && ! printf '%s' "$out" | grep -q '"block"' && echo true || echo false)" "exit $code [$out]"
run Stop nudge-audit "$(payload Stop l1 '{"continuationActive":false}')"
report "the same dispatch count is not nudged twice" "$(silent && echo true || echo false)" "exit $code [$out]"
run Stop nudge-audit "$(payload Stop l3 '{"continuationActive":false}')"
report "a session with no dispatches stops in silence" "$(silent && echo true || echo false)" "exit $code [$out]"

# a Stop that is itself a continuation must not be nudged again; l4 has an un-nudged dispatch, and the
# plain Stop after it proves the ledger is live
run PostToolUse log-dispatch "$(tool PostToolUse l4 invoke_subagent '{"SubagentName":"better-auth-specialist","Prompt":"wire the session cookie","Description":"auth"}')"
run Stop nudge-audit "$(payload Stop l4 '{"continuationActive":true,"fullyIdle":true}')"
report "a Stop with continuationActive true reaches the hook as stop_hook_active, which does not nudge again" "$(silent && echo true || echo false)" "exit $code [$out]"
run Stop nudge-audit "$(payload Stop l4 '{"continuationActive":false}')"
report "the same ledger nudges once the stop is not a continuation" "$(printf '%s' "$out" | jq -e '.decision == "continue"' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"

# mutation: a copy of the hooks with the continuationActive mapping removed nudges the same Stop, so the l4 case can go red
mplug="$sandbox/mplug"; mkdir -p "$mplug"; cp -R "$root/hooks" "$root/scripts" "$mplug/"
sed -i 's/stop_hook_active: (\.continuationActive \/\/ false)/stop_hook_active: false/' "$mplug/hooks/agy-adapter.sh"
run PostToolUse log-dispatch "$(tool PostToolUse l5 invoke_subagent '{"SubagentName":"better-auth-specialist","Prompt":"wire the session cookie","Description":"auth"}')"
adapter="$mplug/hooks/agy-adapter.sh"; rundir=$mplug
run Stop nudge-audit "$(payload Stop l5 '{"continuationActive":true}')"
adapter="$here/agy-adapter.sh"; rundir=$root
report "mutation: without the continuationActive mapping a continuation Stop is nudged" "$(! cmp -s "$mplug/hooks/agy-adapter.sh" "$adapter" && printf '%s' "$out" | jq -e '.decision == "continue"' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"

# --- SessionStart: output this adapter cannot map is dropped, never passed on or turned into {} ----------
direct=$(printf '%s' "$(jq -nc --arg c "$cwd" '{session_id:"c1", source:"startup", cwd:$c, hook_event_name:"SessionStart"}')" | env -u KRU_HOME -u KRU_NO_LEAD_GATE HOME="$home" bash "$root/hooks/lead-first.sh" "$root")
run SessionStart lead-first "$(payload SessionStart c1 '{}')"
report "lead-first prints context when run bare, and the adapter, which cannot map it, prints nothing" "$([ -n "$direct" ] && silent && echo true || echo false)" "bare [$direct] adapter [$out] exit $code"
run SessionStart store-sync "$(payload SessionStart d1 '{}')" start
report "store-sync with no store repo does nothing" "$(silent && [ ! -d "$home/.kru/.git" ] && echo true || echo false)" "exit $code [$out]"

# --- the adapter itself, against hook scripts that behave in every way a script can -------------------------
plug="$sandbox/plug"
mkdir -p "$plug"
cp -R "$root/hooks" "$root/scripts" "$plug/"
hk() { # <name> <script body>
  printf '#!/bin/bash\ncat >/dev/null\n%s\n' "$2" > "$plug/hooks/$1.sh"
}
hk crash 'echo "{}"; echo "it broke" >&2; exit 1'
hk emptyjson 'echo "{}"'
hk garbage 'echo "not json at all"'
hk allow 'echo "{\"hookSpecificOutput\":{\"hookEventName\":\"PreToolUse\",\"permissionDecision\":\"allow\"}}"'
hk denyjson 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"nope\"}}"'
hk askjson 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"ask\",\"permissionDecisionReason\":\"sure?\"}}"'
hk askbare 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"ask\"}}"'
hk exit2 'echo "blocked: no writes" >&2; exit 2'
hk exit2quiet 'exit 2'
hk stopblock 'echo "{\"decision\":\"block\",\"reason\":\"keep going\"}"'
hk stopblockbare 'echo "{\"decision\":\"block\"}"'
hk stopother 'echo "{\"systemMessage\":\"synced\"}"'
hk echoroot 'echo "{\"hookSpecificOutput\":{\"permissionDecision\":\"deny\",\"permissionDecisionReason\":\"root=${!#} n=$#\"}}"'
hk stderrok 'echo "a warning" >&2'
adapter="$plug/hooks/agy-adapter.sh"; rundir=$plug
pre=$(tool PreToolUse x1 run_command '{"CommandLine":"ls"}')
stop=$(payload Stop x1 '{"continuationActive":false}')

run PreToolUse emptyjson "$pre"
report "a script that prints {} makes the adapter print nothing, never {}" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse garbage "$pre"
report "a script that prints something that is not JSON makes it print nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse allow "$pre"
report "an allow with no updatedInput is silence, not a decision" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse crash "$pre"
report "a script that crashes is a hook that did nothing: no output, exit 0, its stderr still shown" "$(silent && printf '%s' "$err" | grep -q 'it broke' && echo true || echo false)" "exit $code [$out] [$err]"
run PreToolUse denyjson "$pre"
report "a permissionDecision deny becomes decision deny with its reason" "$(printf '%s' "$out" | jq -e '. == {decision:"deny", reason:"nope"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && echo true || echo false)" "exit $code [$out]"
run PreToolUse askjson "$pre"
report "a permissionDecision ask becomes decision ask with its reason" "$(printf '%s' "$out" | jq -e '. == {decision:"ask", reason:"sure?"}' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
run PreToolUse askbare "$pre"
report "an ask with no reason carries no empty reason" "$(printf '%s' "$out" | jq -e '. == {decision:"ask"}' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
run PreToolUse exit2 "$pre"
report "a PreToolUse script that exits 2 with a message is a deny carrying that message, exit 0" "$(printf '%s' "$out" | jq -e '. == {decision:"deny", reason:"blocked: no writes\n"} or . == {decision:"deny", reason:"blocked: no writes"}' >/dev/null 2>&1 && [ "$code" -eq 0 ] && [ -z "$err" ] && echo true || echo false)" "exit $code [$out] [$err]"
run PreToolUse exit2quiet "$pre"
report "an exit 2 with no message is still a deny, with a reason that names the hook" "$(denied 'exit2quiet' && echo true || echo false)" "exit $code [$out]"
run Stop exit2 "$stop"
report "an exit 2 on a Stop hook is not turned into a decision" "$(silent && echo true || echo false)" "exit $code [$out]"
run Stop stopblock "$stop"
report "a Stop block with a reason becomes continue with that reason" "$(printf '%s' "$out" | jq -e '. == {decision:"continue", reason:"keep going"}' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
run Stop stopblockbare "$stop"
report "a Stop block with no reason becomes a bare continue" "$(printf '%s' "$out" | jq -e '. == {decision:"continue"}' >/dev/null 2>&1 && echo true || echo false)" "exit $code [$out]"
run Stop stopother "$stop"
report "a Stop hook's other output is dropped" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse stopblock "$pre"
report "a block outside a Stop hook is not mapped" "$(silent && echo true || echo false)" "exit $code [$out]"
run PostToolUse denyjson "$(tool PostToolUse x1 run_command '{"CommandLine":"ls"}')"
report "a PostToolUse hook's decision is not mapped: it has no such field" "$(silent && echo true || echo false)" "exit $code [$out]"
run PreToolUse stderrok "$pre"
report "stderr from a script that allowed the call passes through" "$(silent && printf '%s' "$err" | grep -q 'a warning' && echo true || echo false)" "exit $code [$out] [$err]"

run PreToolUse echoroot "$pre"
report "a plugin root of . reaches the script as the plugin directory, resolved from the adapter's own place" "$(denied "root=$plug n=1" && echo true || echo false)" "exit $code [$out]"
run PreToolUse echoroot "$pre" extra
report "script arguments keep their place before the root" "$(denied "root=$plug n=2" && echo true || echo false)" "exit $code [$out]"
out=$(cd "$plug" && printf '%s' "$pre" | HOME="$home" bash "$adapter" PreToolUse echoroot "/given/root" 2>/dev/null); code=$?
report "a root that is not . is left as given" "$(denied "root=/given/root n=1" && echo true || echo false)" "exit $code [$out]"

# fail open
run PreToolUse not-a-hook "$pre"
report "an unknown hook is a no-op: no output, no error, exit 0" "$([ "$code" -eq 0 ] && [ -z "$out" ] && [ -z "$err" ] && echo true || echo false)" "exit $code [$out] [$err]"
run PreToolUse "" "$pre"
report "no hook name is a no-op" "$(silent && echo true || echo false)" "exit $code [$out]"
out=$(cd "$plug" && printf '%s' "$pre" | PATH=/nonexistent HOME="$home" "$(command -v bash)" "$adapter" PreToolUse denyjson "." 2>&1); code=$?
report "with no jq the hook does nothing: no output, exit 0" "$([ "$code" -eq 0 ] && [ -z "$out" ] && echo true || echo false)" "exit $code [$out]"
out=$(printf '%s' "not json" | HOME="$home" bash "$adapter" PreToolUse denyjson "." 2>/dev/null); code=$?
report "a payload that is not JSON is a no-op" "$([ "$code" -eq 0 ] && [ -z "$out" ] && echo true || echo false)" "exit $code [$out]"
mv "$plug/hooks/codex-adapter.sh" "$plug/hooks/codex-adapter.sh.off"
run PreToolUse denyjson "$pre"
report "with the codex adapter it hands the payload to missing, the hook does nothing" "$(silent && echo true || echo false)" "exit $code [$out]"
mv "$plug/hooks/codex-adapter.sh.off" "$plug/hooks/codex-adapter.sh"
roh="$sandbox/ro-home"; mkdir -p "$roh" && : > "$roh/.kru" && chmod 400 "$roh/.kru"
out=$(cd "$plug" && printf '%s' "$(payload PreInvocation u1 '{"lastUserInput":"hi"}')" | HOME="$roh" bash "$adapter" PreInvocation record-prompt "." 2>/dev/null); code=$?
report "an unwritable store is a no-op" "$([ "$code" -eq 0 ] && [ -z "$out" ] && echo true || echo false)" "exit $code [$out]"
adapter="$here/agy-adapter.sh"; rundir=$root

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
