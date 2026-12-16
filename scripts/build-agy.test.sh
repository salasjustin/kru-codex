#!/bin/bash
# tests for the Antigravity target of build-codex.sh (--target agy): the tree is repeatable and
# flat, every seat is in the frontmatter shape Antigravity 1.5.27 validates, the tool and model maps
# hold, hooks.json is a named hook set, a skill body over 24,000 bytes cannot ship, and the check
# catches what the build must never leave. the validate arm is tested against an agy stand-in put
# first on PATH. run: bash scripts/build-agy.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
build="$here/build-codex.sh"
agy() { bash "$build" --target agy "$@"; }

sandbox=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
pass=0 fail=0
report() {
  if [ "$2" = true ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL: %s\n  %s\n' "$1" "$3"
  fi
}
# the body runs in its own subshell so an `exit 1` in it is a false, not an empty answer; report passes only on the literal true
check() { report "$1" "$( (eval "$2") && echo true || echo false)" "${3:-}"; }

out="$sandbox/out"
msg=$(agy "$out" 2>&1); c=$?
want=$(ls "$root/skills" | wc -l | tr -d ' ')
seats=$(ls "$root/agents" | wc -l | tr -d ' ')
check "the build exits 0 and leaves a tree" '[ "$c" -eq 0 ] && [ -f "$out/plugin.json" ] && [ -f "$out/hooks.json" ] && [ -d "$out/skills" ] && [ -d "$out/agents" ]' "exit $c: $msg"
check "the build prints the skill and seat counts, and every seat is emitted" 'printf "%s" "$msg" | grep -q "($want skills, $seats seats)" && [ "$seats" -gt 0 ] && [ "$(ls "$out/agents" | wc -l | tr -d " ")" = "$seats" ]' "$msg"
check "the build passes its own check, with or without --target agy" 'agy --check "$out" >/dev/null 2>&1 && bash "$build" --check "$out" >/dev/null 2>&1'
agy "$sandbox/second" >/dev/null 2>&1; c=$?
check "a second build into a fresh folder is byte-identical to the first" '[ "$c" -eq 0 ] && diff -r "$out" "$sandbox/second" >/dev/null' "exit $c: $(diff -rq "$out" "$sandbox/second" 2>&1 | head -3)"
bash "$build" "$sandbox/codex-probe" >/dev/null 2>&1
check "a build with no --target is still the Codex plugin, with none of the agy files" '[ -f "$sandbox/codex-probe/.codex-plugin/plugin.json" ] && [ ! -e "$sandbox/codex-probe/plugin.json" ] && [ ! -e "$sandbox/codex-probe/hooks.json" ] && [ -f "$sandbox/codex-probe/hooks/hooks.json" ]'

# the plugin layout: plugin.json at the root, skills one level deep
check "plugin.json carries name, version, description and author, and the version is VERSION" 'jq -e --arg v "$(tr -d "[:space:]" < "$root/VERSION")" ".name == \"kru\" and .version == \$v and (.description | length > 0) and (.author | length > 0)" "$out/plugin.json" >/dev/null'
check "every skill is skills/<name>/SKILL.md, one level deep, and none is nested" '[ "$(ls "$out/skills" | wc -l | tr -d " ")" = "$want" ] && for s in $(ls "$root/skills"); do [ -f "$out/skills/$s/SKILL.md" ] || exit 1; done && [ -z "$(find "$out/skills" -mindepth 3 -name SKILL.md)" ]'
manual=$(grep -rl --include=SKILL.md '^disable-model-invocation: true' "$root/skills" | wc -l | tr -d ' ')
check "exactly the manual-only skills carry disable-model-invocation, with no notice in their description" '[ "$(grep -l "^disable-model-invocation: true$" "$out"/skills/*/SKILL.md | wc -l | tr -d " ")" = "$manual" ] && grep -q "^disable-model-invocation: true$" "$out/skills/reflect/SKILL.md" && ! grep -q "disable-model-invocation" "$out/skills/lead/SKILL.md" && ! grep -rq "Manual only" "$out/skills"/*/SKILL.md'
check "reflect and text-fix say they need a Claude Code session and stop there" 'for n in reflect text-fix; do grep -q "needs a Claude Code session" "$out/skills/$n/SKILL.md" && grep -q "an Antigravity session has no Claude login" "$out/skills/$n/SKILL.md" || exit 1; done'

# seats: the frontmatter Antigravity validates, with kru's effort and cacheTtl passed through
seat_head() { sed -n '2,/^---$/p' "$1" | sed '$d'; }
check "a read-only seat is name, description, a tools list, subagent, mainAgent, a model tier, effort and cacheTtl" '[ "$(seat_head "$out/agents/code-reviewer.md" | grep -v "^description:")" = "$(printf "%s\n" "name: code-reviewer" "tools:" "  - read_file" "  - grep_files" "  - run_command" "  - read_url_content" "subagent: true" "mainAgent: false" "model: pro" "effort: high" "experimental:" "  cacheTtl: \"1h\"")" ]' "$(seat_head "$out/agents/code-reviewer.md" | grep -v '^description:')"
check "a seat with no tools line gets none, so it keeps every tool" '! seat_head "$out/agents/react-ui-builder.md" | grep -q "^tools:" && seat_head "$out/agents/react-ui-builder.md" | grep -q "^subagent: true$" && seat_head "$out/agents/react-ui-builder.md" | grep -q "^mainAgent: false$"'
check "every seat is subagent true and mainAgent false, on pro or flash, and none keeps a Claude model id" '[ "$(grep -l "^subagent: true$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$seats" ] && [ "$(grep -l "^mainAgent: false$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$seats" ] && ! grep -q "^model: claude" "$out"/agents/*.md && [ "$(grep -h "^model: " "$out"/agents/*.md | grep -cE "^model: (pro|flash)$")" = "$seats" ]' "$(grep -h '^model: ' "$out"/agents/*.md | sort | uniq -c)"
opus=$(grep -l '^model: claude-opus' "$root"/agents/*.md | wc -l | tr -d ' ')
light=$(grep -lE '^model: claude-(sonnet|haiku)' "$root"/agents/*.md | wc -l | tr -d ' ')
check "the opus seats are pro and the sonnet and haiku seats flash" '[ "$(grep -l "^model: pro$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$opus" ] && [ "$(grep -l "^model: flash$" "$out"/agents/*.md | wc -l | tr -d " ")" = "$light" ] && grep -q "^model: flash$" "$out/agents/dispatch-auditor.md" && grep -q "^model: flash$" "$out/agents/test-writer.md"' "opus $opus light $light"
check "effort and cacheTtl pass through for every seat that has them" 'for f in "$root"/agents/*.md; do n=$(basename "$f"); [ "$(grep -c "^effort: " "$f")" = "$(grep -c "^effort: " "$out/agents/$n")" ] && [ "$(grep -c "cacheTtl" "$f")" = "$(grep -c "cacheTtl" "$out/agents/$n")" ] || { echo "$n"; exit 1; }; done'
check "no seat's tools names anything outside the Antigravity list" 'for f in "$out"/agents/*.md; do for t in $(seat_head "$f" | sed -n "/^tools:/,/^[a-zA-Z]/p" | grep "^  - " | sed "s/^  - //"); do case $t in read_file|write_file|edit_file|run_command|grep_files|search_web|read_url_content|invoke_subagent|notebook_edit|replace_file_content|write_to_file) ;; *) echo "$f: $t"; exit 1;; esac; done; done'

# the maps, from a copy of the source with seats written to hit each branch
src="$sandbox/src"; mkdir -p "$src"
(cd "$root" && git ls-files -z --cached --others --exclude-standard | tar --null -T - -cf -) | tar -C "$src" -xf -
sed -i 's/^model: claude-opus-5-5$/model: claude-sonnet-5-5/' "$src/agents/stripe-specialist.md"
sed -i 's/^model: .*/model: gemini-3-pro/' "$src/agents/paypal-specialist.md"
sed -i '/^model: /d' "$src/agents/node-developer.md"
sed -i 's/^model: .*/model: pro/' "$src/agents/python-developer.md"
sed -i 's/^model: .*/model: haiku/' "$src/agents/zig-developer.md"
sed -i 's/^model: .*/model: inherit/' "$src/agents/express-builder.md"
sed -i '/^model:/a tools: Read, Write, Edit, Bash, Grep, Glob, Skill, WebSearch, WebFetch, Agent, NotebookEdit, mcp__x__y' "$src/agents/hono-builder.md"
msg=$(bash "$src/scripts/build-codex.sh" --target agy "$sandbox/maps" 2>&1); c=$?
mod() { sed -n 's/^model: //p' "$sandbox/maps/agents/$1.md"; }
check "a Claude model id becomes a tier: sonnet -> flash, haiku -> flash, an id Antigravity lacks or none -> inherit, a tier stays" '[ "$c" -eq 0 ] && [ "$(mod stripe-specialist)" = flash ] && [ "$(mod zig-developer)" = flash ] && [ "$(mod paypal-specialist)" = inherit ] && [ "$(mod node-developer)" = inherit ] && [ "$(mod python-developer)" = pro ] && [ "$(mod express-builder)" = inherit ] && [ "$(mod cloudflare-builder)" = pro ]' "exit $c: $msg"
tools_of() { seat_head "$sandbox/maps/agents/$1.md" | sed -n '/^tools:/,/^[a-z]*:/p' | grep '^  - ' | sed 's/^  - //' | tr '\n' ' '; }
check "tool names map: Read Write Edit Bash Grep WebSearch WebFetch Agent NotebookEdit, with no repeat, and Glob, Skill and mcp__ tools dropped" '[ "$(tools_of hono-builder)" = "read_file write_file edit_file run_command grep_files search_web read_url_content invoke_subagent notebook_edit " ]' "[$(tools_of hono-builder)]"
check "the built tree with those seats passes its own check" 'bash "$src/scripts/build-codex.sh" --target agy --check "$sandbox/maps" >/dev/null 2>&1'
check "a backticked Claude tool name in prose becomes its Antigravity name, and the dispatch tool is invoke_subagent" '! grep -rq "\`Agent\`\|\`Bash\`\|\`Read\`\|\`WebFetch\`" "$out/skills/lead" "$out/agents" && grep -q "\`invoke_subagent\`" "$out/skills/lead/references/dispatch-brief.md"'
check "Claude Code's own surfaces keep their words: a skill about its CLI, Sky's approvalPolicy and Go's rand Read are not rewritten" 'grep -q "\`Bash\`\|session_id" "$out/skills/claude-code-delegation/SKILL.md" && grep -q "A bare \`Bash\`" "$out/skills/sky/SKILL.md" && grep -q "removes \`Read\`" "$out/skills/go/reference/versions.md"'
check "a payload key named in prose is Antigravity's, and CLAUDE_PLUGIN_ROOT is gone" '! grep -rq "CLAUDE_PLUGIN_ROOT" "$out/skills" "$out/agents" "$out/references" && ! grep -rqE "\b(tool_input|transcript_path|hook_event_name|stop_hook_active)\b" "$out/agents" "$out/references"'
check "Claude-only passages say what differs: no SubagentStop, and the model section is the tier table" 'grep -q "Antigravity has no \`SubagentStop\` event" "$out/agents/dispatch-auditor.md" && grep -q "Antigravity takes three model tiers" "$out/ROSTER.md" && ! grep -q "claude-opus-5-5" "$out/ROSTER.md" && grep -q "log-return\.sh. is not wired" "$out/ROSTER.md"'
check "the support files the skills point at are in the tree" '[ -f "$out/references/routing.md" ] && [ -f "$out/ROSTER.md" ] && [ -f "$out/scripts/kru-store.sh" ] && [ -f "$out/hooks/agy-adapter.sh" ] && [ -f "$out/hooks/codex-adapter.sh" ] && [ -f "$out/hooks/require-lead.sh" ] && [ -z "$(find "$out" -name "*.test.sh")" ]'

# hooks.json: a map of named sets, not Claude's wrapper
hj="$out/hooks.json"
check "hooks.json is one named hook set, kru, and not Claude's {hooks: ...} wrapper" 'jq -e "keys == [\"kru\"] and (.kru | keys | sort) == [\"PostToolUse\",\"PreInvocation\",\"PreToolUse\",\"SessionStart\",\"Stop\"]" "$hj" >/dev/null'
check "SessionStart and Stop entries are flat, with no matcher and no inner hooks" 'jq -e "[.kru.SessionStart[], .kru.Stop[], .kru.PreInvocation[]] | all(.type == \"command\" and (has(\"matcher\") | not) and (has(\"hooks\") | not))" "$hj" >/dev/null && jq -e ".kru.SessionStart | length == 3" "$hj" >/dev/null'
check "the tool events keep a matcher group, with invoke_subagent, run_command|read_file and the write group" 'jq -e ".kru.PreToolUse | map(.matcher) == [\"*\", \"invoke_subagent\", \"write_to_file|write_file|replace_file_content|edit_file|notebook_edit|run_command\"]" "$hj" >/dev/null && jq -e ".kru.PostToolUse | map(.matcher) == [\"invoke_subagent\", \"run_command|read_file\"]" "$hj" >/dev/null && jq -e "[.kru.PreToolUse[], .kru.PostToolUse[] | .hooks[0]] | all(.type == \"command\" and (.timeout | type == \"number\"))" "$hj" >/dev/null'
check "every command runs through the adapter, in the hook directory's own relative form" 'jq -e "[.. | .command? // empty] | length == 11 and all(test(\"^bash \\\"\\\\./hooks/agy-adapter\\\\.sh\\\" [A-Za-z]+ [a-z-]+( [a-z]+)* \\\"\\\\.\\\"\$\"))" "$hj" >/dev/null && ! grep -q "PLUGIN_ROOT\|\${" "$hj"' "$(jq -c '[.. | .command? // empty][0:3]' "$hj")"
check "record-prompt moved to PreInvocation, store-sync keeps its mode argument, and SubagentStop and log-return are not there" 'jq -e "[.kru.PreInvocation[].command | test(\"PreInvocation record-prompt\")] == [true]" "$hj" >/dev/null && grep -q "SessionStart store-sync start" "$hj" && grep -q "Stop store-sync stop" "$hj" && ! grep -q "SubagentStop\|log-return\|UserPromptSubmit\|check-task-tools" "$hj"'

# the 24,000-byte gate: a body past it fails the build, a body at it does not
mkdir -p "$src/skills/zz-big"
bigskill() { # <body bytes>
  { printf -- '---\nname: zz-big\ndescription: a skill for the size test\n---\n'; head -c $(($1 - 1)) /dev/zero | tr '\0' 'a'; echo; } > "$src/skills/zz-big/SKILL.md"
}
bigskill 24000
msg=$(bash "$src/scripts/build-codex.sh" --target agy "$sandbox/big24" 2>&1); c=$?
check "a skill body of exactly 24000 bytes builds" '[ "$c" -eq 0 ] && [ -f "$sandbox/big24/skills/zz-big/SKILL.md" ]' "exit $c: $msg"
bigskill 24001
msg=$(bash "$src/scripts/build-codex.sh" --target agy "$sandbox/big25" 2>&1); c=$?
check "a skill body of 24001 bytes fails the build, names the skill and the size, and leaves no tree" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "skills/zz-big/SKILL.md: body is 24001 bytes, over the 24000" && [ ! -e "$sandbox/big25" ]' "exit $c: $msg"
sed -i 's/^AGY_OVER_CAP = .*/AGY_OVER_CAP = {"zz-big"}/' "$src/scripts/build-codex.sh"
bash "$src/scripts/build-codex.sh" --target agy "$sandbox/warn" 2>"$sandbox/warn-stderr" >"$sandbox/warn-stdout"; c=$?
check "a listed over-cap skill builds with its warning on stderr and none on stdout" '[ "$c" -eq 0 ] && [ -f "$sandbox/warn/skills/zz-big/SKILL.md" ] && [ "$(grep -c "^build-codex: warning: " "$sandbox/warn-stderr")" = 1 ] && grep -q "warning: skills/zz-big/SKILL.md: body is 24001 bytes" "$sandbox/warn-stderr" && ! grep -q "warning" "$sandbox/warn-stdout" && grep -q "^built kru " "$sandbox/warn-stdout"' "exit $c stderr: $(cat "$sandbox/warn-stderr") stdout: $(cat "$sandbox/warn-stdout")"
bash "$src/scripts/build-codex.sh" --target agy --check "$sandbox/warn" 2>"$sandbox/warn-chk-stderr" >"$sandbox/warn-chk-stdout"; c=$?
check "a built tree with a listed over-cap skill passes --check with its warning on stderr and none on stdout" '[ "$c" -eq 0 ] && [ "$(grep -c "^build-codex: warning: " "$sandbox/warn-chk-stderr")" = 1 ] && grep -q "warning: skills/zz-big/SKILL.md: body is 24001 bytes" "$sandbox/warn-chk-stderr" && ! grep -q "warning" "$sandbox/warn-chk-stdout" && grep -q "ok, agy (" "$sandbox/warn-chk-stdout"' "exit $c stderr: $(cat "$sandbox/warn-chk-stderr") stdout: $(cat "$sandbox/warn-chk-stdout")"
rm -rf "$src/skills/zz-big"
cp "$build" "$src/scripts/build-codex.sh"
agy "$sandbox/streams" 2>"$sandbox/stderr" >"$sandbox/stdout"; c=$?
check "a clean build emits no over-cap warnings on stderr or stdout" '[ "$c" -eq 0 ] && [ "$(grep -c "^build-codex: warning: " "$sandbox/stderr")" = 0 ] && ! grep -q "warning" "$sandbox/stdout" && grep -q "^built kru " "$sandbox/stdout"' "exit $c stderr: $(cat "$sandbox/stderr") stdout: $(cat "$sandbox/stdout")"
sed -i 's/^AGY_OVER_CAP = .*/AGY_OVER_CAP = {"tdd"}/' "$src/scripts/build-codex.sh"
msg=$(bash "$src/scripts/build-codex.sh" --target agy "$sandbox/stale" 2>&1); c=$?
check "a listed skill that fits again fails the build, so the list only shrinks" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "remove .tdd. from AGY_OVER_CAP"' "exit $c: $msg"
cp "$build" "$src/scripts/build-codex.sh"
# a Claude-only passage that moved upstream is noticed
sed -i 's/^The SubagentStop hook (`hooks\/log-return.sh`) removes/The stop hook removes/' "$src/agents/dispatch-auditor.md"
msg=$(bash "$src/scripts/build-codex.sh" --target agy "$sandbox/moved" 2>&1); c=$?
check "a reworded passage the source no longer has stops the build and names the file" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "AGY_REWORDS has a passage the source no longer has" && printf "%s" "$msg" | grep -q "agents/dispatch-auditor.md"' "exit $c: $msg"
rm -rf "$src"

# the check fails on each thing it guards, and says which
edit() { sed "$1" "$2" > "$sandbox/x" && cp "$sandbox/x" "$2"; }
mutate() { # <label> <text the check must print> <edit, run inside a copy of the built tree>
  rm -rf "$sandbox/leak"; cp -R "$out" "$sandbox/leak"
  (cd "$sandbox/leak" && eval "$3")
  msg=$(agy --check "$sandbox/leak" 2>&1); c=$?
  report "$1" "$([ "$c" -ne 0 ] && printf '%s' "$msg" | grep -qF -- "$2" && echo true || echo false)" "exit $c, wanted [$2] in: $msg"
}
mutate "a seat tool that is not an Antigravity name fails the check" "agents/code-reviewer.md: tool 'Read' is not an Antigravity tool name" 'edit "s/^  - read_file\$/  - Read/" agents/code-reviewer.md'
mutate "a misspelled tool fails the check, since one can hang subagent execution" "tool 'run_comand' is not an Antigravity tool name" 'edit "s/^  - run_command\$/  - run_comand/" agents/code-reviewer.md'
mutate "a tools line that is a comma string fails the check" "agents/code-reviewer.md: tools is not a YAML list" 'printf "%s\n" "---" "name: code-reviewer" "description: x" "tools: read_file, grep_files" "subagent: true" "mainAgent: false" "model: pro" "---" "body" > agents/code-reviewer.md'
mutate "a model that is not pro, flash or inherit fails the check" "agents/code-reviewer.md: model 'claude-opus-5-5' is not pro, flash or inherit" 'edit "s/^model: pro\$/model: claude-opus-5-5/" agents/code-reviewer.md'
mutate "a tier Antigravity rejects fails the check" "model 'opus' is not pro, flash or inherit" 'edit "s/^model: flash\$/model: opus/" agents/dispatch-auditor.md'
mutate "a model off the one the source maps to fails the check" "agents/code-reviewer.md: model 'flash' is not the one the source's" 'edit "s/^model: pro\$/model: flash/" agents/code-reviewer.md'
mutate "a seat that is not a subagent fails the check" "agents/code-reviewer.md: needs subagent: true and mainAgent: false" 'edit "s/^subagent: true\$/subagent: false/" agents/code-reviewer.md'
mutate "a seat dropped from the build fails the check" "seats differ from the source: ['test-writer']" 'rm agents/test-writer.md'
mutate "a seat that lost its effort fails the check" "agents/code-reviewer.md: effort or experimental differs from the source" 'edit "/^effort: /d" agents/code-reviewer.md'
mutate "a skill body over 24000 bytes fails the check" "skills/tdd/SKILL.md: body is" "head -c 24500 /dev/zero | tr '\\0' a >> skills/tdd/SKILL.md"
mutate "a skill left out of the build fails the check" "skills differ from the source: ['lead']" 'rm -rf skills/lead'
mutate "a skill nested a level deeper fails the check" "skills differ from the source: ['kru', 'tdd']" 'mkdir skills/kru && mv skills/tdd skills/kru/tdd'
mutate "a manual-only skill that lost its flag fails the check" "skill reflect: disable-model-invocation does not match the source" 'edit "/^disable-model-invocation: true\$/d" skills/reflect/SKILL.md'
mutate "a Claude tool name left in a skill fails the check" 'Claude Code tool name `Bash` left' 'printf "%s\n" "then use the \`Bash\` tool" >> skills/lead/SKILL.md'
mutate "a Claude tool name left in a seat fails the check" 'agents/code-reviewer.md: Claude Code tool name `Agent` left' 'printf "%s\n" "start it with \`Agent\`" >> agents/code-reviewer.md'
mutate "a plugin-root variable left in a skill fails the check" "CLAUDE_PLUGIN_ROOT left" 'printf "%s\n" "run \${CLAUDE_PLUGIN_ROOT}/x" >> skills/lead/SKILL.md'
mutate "a Claude field name left in a reference fails the check" "tool_input left" 'printf "%s\n" "read tool_input here" >> references/routing.md'
mutate "a plugin-root path that resolves in the source but not in the build fails the check" "<plugin-root>/README.md exists in the source but not in the build" 'printf "%s\n" "see <plugin-root>/README.md" >> skills/lead/SKILL.md'
mutate "hooks.json that does not parse fails the check" "hooks.json:" 'printf "%s\n" "{ not json" > hooks.json'
mutate "Claude's hooks wrapper in place of a named set fails the check" "hooks.json: not a map of named hook sets with a kru set" 'printf "%s\n" "{\"hooks\": {}}" > hooks.json'
mutate "a hook command naming a script that is not in the tree fails the check" "hooks.json PreToolUse: no hooks/check-handoff.sh in the tree" 'rm hooks/check-handoff.sh'
mutate "a missing adapter fails the check" "hooks/agy-adapter.sh is not in the tree" 'rm hooks/agy-adapter.sh'
mutate "a SubagentStop entry fails the check: Antigravity has no such event" "hooks.json kru: SubagentStop is not an Antigravity event" 'jq ".kru.SubagentStop = []" hooks.json > "$sandbox/x" && cp "$sandbox/x" hooks.json'
mutate "a SessionStart entry with a matcher fails the check" "hooks.json kru.SessionStart: entries are flat" 'jq ".kru.SessionStart[0].matcher = \"startup\"" hooks.json > "$sandbox/x" && cp "$sandbox/x" hooks.json'
mutate "a command that skips the adapter fails the check" "hooks.json Stop: unreadable command" 'edit "s#hooks/agy-adapter.sh\\\\\" Stop nudge-audit#hooks/nudge-audit.sh\\\\\" Stop nudge-audit#" hooks.json'
mutate "a ROSTER.md model section back on Claude ids fails the check" "ROSTER.md: model section is not the one the seat tiers give" 'edit "s/^Antigravity takes three model tiers/Every seat is pinned to claude-opus-5-5/" ROSTER.md'
mutate "a plugin.json with no author fails the check" "plugin.json has no author" 'jq "del(.author)" plugin.json > "$sandbox/x" && cp "$sandbox/x" plugin.json'
msg=$(agy --check "$sandbox/other" 2>&1); c=$?
check "--check of a folder that is not there exits 1 and names it" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "$sandbox/other"' "exit $c [$msg]"
bash "$build" "$sandbox/codex-tree" >/dev/null 2>&1
msg=$(agy --check "$sandbox/codex-tree" 2>&1); c=$?
check "--target agy --check of a Codex tree is refused as not an agy tree" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "is not an agy tree"' "exit $c [$msg]"
msg=$(bash "$build" --target fx --check "$out" 2>&1); c=$?
check "the fx --check refuses an agy tree" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "is not an fx tree"' "exit $c [$msg]"

# antigravity's own validator: skipped with a note when there is no binary, run on errors only when there is
mkdir -p "$sandbox/bin"
if ! command -v agy >/dev/null 2>&1 && ! command -v antigravity >/dev/null 2>&1; then
  msg=$(agy --check "$out" 2>&1); c=$?
  check "with no antigravity binary the validate arm is skipped with a printed note, and the check passes" '[ "$c" -eq 0 ] && printf "%s" "$msg" | grep -q "antigravity plugin validate: skipped, no agy or antigravity binary on PATH"' "exit $c [$msg]"
fi
fake() { # <exit code> <stdout> — an agy stand-in that logs its arguments
  printf '#!/bin/bash\nprintf "%%s\\n" "$*" >> "%s/calls"\nprintf "%%s\\n" %q\nexit %s\n' "$sandbox" "$2" "$1" > "$sandbox/bin/agy"
  chmod +x "$sandbox/bin/agy"
}
fake 0 '{"findings":[{"severity":"warning","file":"skills/lead/SKILL.md","message":"the body is 43334 bytes"}]}'
msg=$(PATH="$sandbox/bin:$PATH" agy --check "$out" 2>&1); c=$?
check "with the binary on PATH, --check runs plugin validate <dir> --json and passes on an answer with warnings only" '[ "$c" -eq 0 ] && grep -qxF "plugin validate $out --json" "$sandbox/calls" && printf "%s" "$msg" | grep -q "antigravity plugin validate: ok"' "exit $c [$msg] calls: $(cat "$sandbox/calls" 2>/dev/null)"
fake 1 '{"findings":[{"severity":"error","message":"skill lead: body over 24000 bytes"}]}'
msg=$(PATH="$sandbox/bin:$PATH" agy --check "$out" 2>&1); c=$?
check "a validator exit 1 fails the check and carries its message" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "antigravity plugin validate: exit 1" && printf "%s" "$msg" | grep -q "body over 24000 bytes"' "exit $c [$msg]"
fake 0 '{"findings":[{"severity":"error","message":"a problem"}]}'
msg=$(PATH="$sandbox/bin:$PATH" agy --check "$out" 2>&1); c=$?
check "a validator that exits 0 but reports an error still fails the check" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "antigravity plugin validate: exit 0"' "exit $c [$msg]"
rm -f "$sandbox/bin/agy"

# the install
home="$sandbox/home"
mkdir -p "$home/.gemini/config/plugins/other" "$home/.gemini/skills/mine"
printf 'keep\n' > "$home/.gemini/config/plugins/other/plugin.json"; printf 'mine\n' > "$home/.gemini/skills/mine/SKILL.md"
msg=$(agy --install "$home" 2>&1); c=$?
plug="$home/.gemini/config/plugins/kru"
check "install writes the plugin into <home>/.gemini/config/plugins/kru" '[ "$c" -eq 0 ] && [ -f "$plug/plugin.json" ] && [ -f "$plug/hooks.json" ] && [ -f "$plug/skills/lead/SKILL.md" ] && [ -f "$plug/agents/code-reviewer.md" ]' "exit $c [$msg]"
check "install leaves everything else under .gemini alone" '[ "$(cat "$home/.gemini/config/plugins/other/plugin.json")" = keep ] && [ "$(cat "$home/.gemini/skills/mine/SKILL.md")" = mine ] && [ "$(ls -A "$home/.gemini/config/plugins" | tr "\n" " ")" = "kru other " ] && [ "$(ls -A "$home" | tr "\n" " ")" = ".gemini " ]'
check "install resolves the plugin root to that path, and names what it wrote and the HOME caveat" '! grep -rq "<plugin-root>" "$plug/skills" "$plug/agents" && grep -q "$plug/references/routing.md" "$plug/skills/lead/SKILL.md" && printf "%s" "$msg" | grep -q "installed kru .* for Antigravity" && printf "%s" "$msg" | grep -q "Never install into the shared ~/.gemini"' "$msg"
check "the installed tree passes the check" 'agy --check "$plug" >/dev/null 2>&1'
cp -R "$plug" "$sandbox/plug-first"
agy --install "$home" >/dev/null 2>&1; c=$?
check "a second install exits 0 and changes nothing" '[ "$c" -eq 0 ] && diff -r "$sandbox/plug-first" "$plug" >/dev/null' "$(diff -rq "$sandbox/plug-first" "$plug" 2>&1 | head -3)"
# the up-to-date fast path: a sentinel in the plugin tree, which every build replaces whole, survives
# an install that had nothing to do and is gone after --force
printf 'x' > "$plug/.sentinel"
msg=$(agy --install "$home" 2>&1); c=$?
check "a second agy install at the same version writes nothing and says so" '[ "$c" -eq 0 ] && [ -f "$plug/.sentinel" ] && printf "%s" "$msg" | grep -q "already installed"' "exit $c [$msg]"
agy --install "$home" --force >/dev/null 2>&1; c=$?
check "--force builds an agy install over a tree at the same version" '[ "$c" -eq 0 ] && [ ! -e "$plug/.sentinel" ]' "exit $c"
fhome="$sandbox/fhome"; mkdir -p "$fhome/.gemini/config/plugins/kru"; printf 'not ours\n' > "$fhome/.gemini/config/plugins/kru/plugin.json"
msg=$(agy --install "$fhome" 2>&1); c=$?
check "install over a folder this script did not build exits 1 and writes nothing" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "not a tree this script built" && [ "$(cat "$fhome/.gemini/config/plugins/kru/plugin.json")" = "not ours" ] && [ "$(ls -A "$fhome/.gemini/config/plugins/kru" | wc -l | tr -d " ")" = 1 ]' "exit $c [$msg]"

# flags
bash "$build" --target nope "$sandbox/t" >/dev/null 2>&1; c=$?
check "a --target that is not fx, agy or codex exits 64" '[ "$c" -eq 64 ]' "exit $c"
check "--help names the agy target and the HOME caveat" 'bash "$build" --help | grep -q -- "--target agy" && bash "$build" --help | grep -q "never the"'
msg=$(agy --verify 2>&1); c=$?
check "--verify builds into a temp dir, checks it and leaves nothing" '[ "$c" -eq 0 ] && printf "%s" "$msg" | grep -q "ok, agy ("' "exit $c [$msg]"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
