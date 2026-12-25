#!/bin/bash
# tests for build-codex.sh: the build is repeatable, the install writes only what it owns, and the
# check catches what the build must never leave. run: bash scripts/build-codex.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
build="$here/build-codex.sh"

sandbox=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$sandbox"' EXIT
pass=0 fail=0
report() {
  if [ "$2" = true ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL: %s\n  %s\n' "$1" "$3"
  fi
}
# run the body in a subshell so `exit 1` inside a check loop cannot abort $(...) before `echo false`
check() { report "$1" "$( (eval "$2") && echo true || echo false)" "${3:-}"; }

out="$sandbox/out"
bash "$build" "$out" >/dev/null 2>&1
check "builds a tree with a manifest" 'jq -e ".name == \"kru\" and .skills == \"./skills/\"" "$out/.codex-plugin/plugin.json" >/dev/null'
check "the build passes its own check" 'bash "$build" --check "$out" >/dev/null 2>&1'

cp -R "$out" "$sandbox/first"
bash "$build" "$out" >/dev/null 2>&1
check "a rebuild is byte-identical" 'diff -r "$sandbox/first" "$out" >/dev/null'

want=$(ls "$root/skills" | wc -l | tr -d ' ')
check "every skill folder is built" '[ "$(ls "$out/skills" | wc -l | tr -d " ")" = "$want" ]'
manual=$(grep -rl --include=SKILL.md '^disable-model-invocation: true' "$root/skills" | wc -l | tr -d ' ')
check "exactly the manual-only skills carry the implicit-use policy" '[ "$(ls "$out"/skills/*/agents/openai.yaml | wc -l | tr -d " ")" = "$manual" ] && grep -q "allow_implicit_invocation: false" "$out/skills/reflect/agents/openai.yaml"'
check "every seat is a role" '[ "$(ls "$out/roles" | wc -l | tr -d " ")" = "$(ls "$root/agents" | wc -l | tr -d " ")" ]'
check "no role claims a sandbox Codex would ignore, and the edit gate covers apply_patch" '! grep -rq "^sandbox_mode" "$out/roles" \
  && jq -e "[.hooks.PreToolUse[] | select(.matcher == \"apply_patch\") | .hooks[].command | select(test(\"PreToolUse seat-edits \"))] | length == 1" "$out/hooks/hooks.json" >/dev/null'
check "a seat start hook supplies what a sealed brief cannot carry" 'jq -e "[.hooks.SubagentStart[].hooks[].command | select(test(\"SubagentStart seat-context \"))] | length == 1" "$out/hooks/hooks.json" >/dev/null'
check "the Codex roster uses the session GPT model" 'grep -q "Every seat inherits the OpenAI GPT model" "$out/ROSTER.md"'
# grep exits 1 for "no match" and 2 for an error: `! grep` would pass on both, so the clean read is
# exit 1 exactly, paired with planted names the same pattern must find
model_re='claude-(opus|sonnet|haiku|fable)|\b(Opus|Sonnet|Haiku|Fable)\b'
grep -rEq "$model_re" "$out"; scan=$?
check "no Claude model name is anywhere in the build" '[ "$scan" -eq 1 ]' "grep exit $scan"
mkdir -p "$sandbox/planted"; printf 'pin claude-opus-5-5\n' > "$sandbox/planted/id"; printf 'ask Sonnet\n' > "$sandbox/planted/word"
check "the Claude model scan finds a planted model id and a planted model word" 'grep -rEl "$model_re" "$sandbox/planted" | wc -l | grep -q "^ *2$"'
check "the built ROSTER.md drops the Claude pricing rationale" '! grep -qE "premium tier|Why full model IDs|Why pinned instead of inherit" "$out/ROSTER.md"'
grep -Eq 'claude-(opus|sonnet|haiku|fable)' "$out/ROSTER.md"; scan=$?
check "the built ROSTER.md holds no Claude model id" '[ "$scan" -eq 1 ]' "grep exit $scan"
# Codex seats inherit the session's model, so no gateway or Gemini 4 id belongs anywhere in the build.
gw_re='deepseek/deepseek-v4\.1-flash|moonshotai/kimi-k3|zai/glm-5\.3|gemini-4-(neon|hydrogen|carbon)'
grep -rEq "$gw_re" "$out"; scan=$?
check "no gateway or Gemini 4 model id leaks anywhere in the Codex build" '[ "$scan" -eq 1 ]' "grep exit $scan"
mkdir -p "$sandbox/planted-ids"
printf 'on deepseek/deepseek-v4.1-flash\n' > "$sandbox/planted-ids/deepseek"; printf 'on moonshotai/kimi-k3.1-pro\n' > "$sandbox/planted-ids/kimi"
printf 'on zai/glm-5.3-flash\n' > "$sandbox/planted-ids/glm"; printf 'on gemini-4-carbon\n' > "$sandbox/planted-ids/gemini"
check "the model id scan finds each planted gateway id and a planted Gemini 4 id" 'grep -rEl "$gw_re" "$sandbox/planted-ids" | wc -l | grep -q "^ *4$"'
check "a Claude id in a source skill reads as the session GPT model in the built one" 'grep -qE "claude-opus-[0-9]+-[0-9]+" "$root/skills/roster/hire.md" && grep -qF "the session GPT model" "$out/skills/roster/hire.md"'

check "reflect and text-fix ship full Codex-native workflows (not Claude stubs)" '
  ! grep -q "needs a Claude Code session" "$out/skills/reflect/SKILL.md" \
  && ! grep -q "needs a Claude Code session" "$out/skills/text-fix/SKILL.md" \
  && grep -qF "\`spawn_agent\`" "$out/skills/reflect/SKILL.md" \
  && grep -qF "\`wait_agent\`" "$out/skills/reflect/SKILL.md" \
  && grep -qF "\`followup_task\`" "$out/skills/reflect/SKILL.md" \
  && grep -qF "fork_turns" "$out/skills/reflect/SKILL.md" \
  && grep -qF "\`codex exec\`" "$out/skills/reflect/SKILL.md" \
  && grep -qF "skills/comment-fix/SKILL.md" "$out/skills/text-fix/SKILL.md" \
  && grep -qF "skills/prose-fix/SKILL.md" "$out/skills/text-fix/SKILL.md"
'
check "lead, ROSTER.md and SOURCES.md use Codex 0.180 Multi-Agent v2 native names" '
  grep -qF "your stack is Codex itself" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`followup_task\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`send_message\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`interrupt_agent\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`list_agents\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`request_user_input\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "Built-ins: \`explorer\`" "$out/ROSTER.md" \
  && grep -qF "developers.openai.com/codex" "$out/SOURCES.md" \
  && ! grep -qF "claude-code-guide" "$out/SOURCES.md" \
  && ! grep -qF "bundled Claude Code" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`followup_task\`" "$out/skills/lead/references/dispatch-brief.md" \
  && grep -qF "\`explorer\`" "$out/roles/code-reviewer.toml"
'
check "lead Step 0 and dispatch-brief explicitly read repo docs/skills and pass them to subagents" '
  grep -qF "does not auto-load \`.agents/rules/*.md\` or \`.claude/CLAUDE.md\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "\`.agents/rules/kru.md\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "root \`AGENTS.md\` and \`CLAUDE.md\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "nested \`AGENTS.md\`/\`CLAUDE.md\`" "$out/skills/lead/SKILL.md" \
  && grep -qF "check \`.agents/skills/\` (or legacy \`.claude/skills/\`) for project skills" "$out/skills/lead/SKILL.md" \
  && grep -qF "subagent brief" "$out/skills/lead/SKILL.md" \
  && ! grep -qF "already in your context" "$out/skills/lead/SKILL.md" \
  && grep -qF "subagents do not auto-load" "$out/skills/lead/references/dispatch-brief.md" \
  && grep -qF "repo doc and skill paths" "$out/skills/lead/references/dispatch-brief.md" \
  && ! grep -qF "loads into every seat on its own" "$out/skills/lead/references/dispatch-brief.md" \
  && ! grep -qF "every rule an always-loaded CLAUDE.md carries" "$out/skills/lead/references/dispatch-brief.md"
'
setup_cli_re='\bclaude[[:space:]]+(mcp|plugin)\b|\bCLAUDE_CODE_ENABLE_TODO_TOOLS\b'
grep -rqE "$setup_cli_re" "$out/skills/setup"; setup_cli_scan=$?
check "setup uses cross-harness .agents/ layout without Claude-only CLI commands" '
  grep -qF "skills/setup/references/layout.md" "$out/skills/setup/SKILL.md" \
  && grep -qF "\`codex mcp list\`" "$out/skills/setup/SKILL.md" \
  && grep -qF "24,000-byte cap" "$out/skills/setup/SKILL.md" \
  && grep -qF "writable_roots" "$out/skills/setup/SKILL.md" \
  && grep -qF ".agents/rules/kru.md" "$out/skills/setup/references/layout.md" \
  && grep -qF "@../AGENTS.md" "$out/skills/setup/references/layout.md" \
  && grep -qF ".codex/config.toml" "$out/skills/setup/references/layout.md" \
  && grep -qF "24,000 bytes" "$out/skills/setup/references/layout.md" \
  && grep -qF "harness-neutral" "$out/skills/setup/sheet.md" \
  && grep -qF "Read .agents/rules/kru.md for Kru seats, skills, MCPs, and verify gates." "$out/skills/setup/sheet.md" \
  && grep -qF "shell or runtime config" "$out/skills/setup/references/grants.md" \
  && grep -qF "[sandbox_workspace_write]" "$out/skills/setup/references/grants.md" \
  && ! grep -qF "additionalDirectories" "$out/skills/setup/references/grants.md" \
  && ! grep -qF "Check both." "$out/skills/setup/references/grants.md" \
  && ! grep -qF "to that \`env\`" "$out/skills/setup/references/grants.md" \
  && [ "$setup_cli_scan" -eq 1 ]
' "cli scan exit $setup_cli_scan"
v1_re='`(send_input|close_agent|Explore)`'
grep -rEq "$v1_re" "$out/skills" "$out/roles" "$out/references" "$out/ROSTER.md" "$out/SOURCES.md" "$out/TRACKER.md" "$out/PREFERENCES.md"; scan=$?
check "no legacy v1 multi-agent tool name or Explore leaks anywhere in the built tree" '[ "$scan" -eq 1 ]' "grep exit $scan"
mkdir -p "$sandbox/planted-v1"
printf 'use `send_input`\n' > "$sandbox/planted-v1/a"; printf 'use `close_agent`\n' > "$sandbox/planted-v1/b"; printf 'use `Explore`\n' > "$sandbox/planted-v1/c"
check "the v1/Explore scan finds all three planted terms" 'grep -rEl "$v1_re" "$sandbox/planted-v1" | wc -l | grep -q "^ *3$"'
check "a shell call that ran reaches the adapter's record-read on PostToolUse" 'jq -e "[.hooks.PostToolUse[] | select(.matcher == \"Bash\") | .hooks[].command | select(test(\"codex-adapter\\\\.sh\\\" PostToolUse record-read \"))] | length == 1" "$out/hooks/hooks.json" >/dev/null'
check "spawn_agent hooks wire check-handoff on PreToolUse and log-dispatch on PostToolUse" '
  jq -e "[.hooks.PreToolUse[] | select(.matcher == \"spawn_agent$\") | .hooks[].command | select(test(\"codex-adapter\\\\.sh\\\" PreToolUse check-handoff \"))] | length == 1" "$out/hooks/hooks.json" >/dev/null \
  && jq -e "[.hooks.PostToolUse[] | select(.matcher == \"spawn_agent$\") | .hooks[].command | select(test(\"codex-adapter\\\\.sh\\\" PostToolUse log-dispatch \"))] | length == 1" "$out/hooks/hooks.json" >/dev/null
'
check "plugin-root and tool names are rewritten" '! grep -rq "CLAUDE_PLUGIN_ROOT" "$out/skills" && grep -q "<plugin-root>/references/routing.md" "$out/skills/lead/SKILL.md"'

# --no-hooks and --root builds (combined and standalone)
nh="$sandbox/no-hooks"
bash "$build" --no-hooks --root /opt/kru-codex "$nh" >/dev/null 2>&1; c=$?
check "--no-hooks --root builds cleanly and passes --check" '[ "$c" -eq 0 ] && bash "$build" --check "$nh" >/dev/null 2>&1' "exit $c"
check "--no-hooks omits hooks/, agents/ and manifest.hooks while keeping all skills and roles" '
  [ ! -e "$nh/hooks" ] && [ ! -e "$nh/agents" ] \
  && jq -e "has(\"hooks\") | not" "$nh/.codex-plugin/plugin.json" >/dev/null \
  && grep -qx "hooks=0" "$nh/.kru-codex-build" \
  && grep -qx "root=/opt/kru-codex" "$nh/.kru-codex-build" \
  && [ "$(ls "$nh/skills" | wc -l | tr -d " ")" = "$want" ] \
  && [ "$(ls "$nh/roles" | wc -l | tr -d " ")" = "$(ls "$root/agents" | wc -l | tr -d " ")" ] \
  && grep -qF "/opt/kru-codex/references/routing.md" "$nh/skills/lead/SKILL.md" \
  && ! grep -rq "<plugin-root>" "$nh/skills" "$nh/roles"
'
nh_only="$sandbox/no-hooks-only"
bash "$build" --no-hooks "$nh_only" >/dev/null 2>&1; c=$?
check "standalone --no-hooks uses the hooks-free root note and passes --check" '[ "$c" -eq 0 ] && bash "$build" --check "$nh_only" >/dev/null 2>&1 && grep -q "holds .skills/. and .references/." "$nh_only/skills/reflect/SKILL.md" && ! grep -q "and .hooks/." "$nh_only/skills/reflect/SKILL.md"' "exit $c"
root_only="$sandbox/root-only"
bash "$build" --root /opt/kru-hooks "$root_only" >/dev/null 2>&1; c=$?
check "standalone --root resolves paths while keeping hooks" '[ "$c" -eq 0 ] && bash "$build" --check "$root_only" >/dev/null 2>&1 && [ -d "$root_only/hooks" ] && grep -qx "hooks=1" "$root_only/.kru-codex-build" && grep -qF "/opt/kru-hooks/references/routing.md" "$root_only/skills/lead/SKILL.md"' "exit $c"
rm -rf "$sandbox/nh-leak"; cp -R "$nh" "$sandbox/nh-leak"
mkdir -p "$sandbox/nh-leak/hooks"
msg=$(bash "$build" --check "$sandbox/nh-leak" 2>&1); c=$?
check "--check rejects hooks/ inside a hooks-free build" '[ "$c" -ne 0 ] && grep -qF "hooks-free build must not contain hooks/" <<< "$msg"' "exit $c [$msg]"
rm -rf "$sandbox/nh-leak"; cp -R "$nh" "$sandbox/nh-leak"
mkdir -p "$sandbox/nh-leak/agents"
msg=$(bash "$build" --check "$sandbox/nh-leak" 2>&1); c=$?
check "--check rejects agents/ inside a hooks-free build" '[ "$c" -ne 0 ] && grep -qF "hooks-free build must not contain agents/" <<< "$msg"' "exit $c [$msg]"
rm -rf "$sandbox/nh-leak"; cp -R "$nh" "$sandbox/nh-leak"
jq '.hooks = "./hooks/hooks.json"' "$sandbox/nh-leak/.codex-plugin/plugin.json" > "$sandbox/x" && cp "$sandbox/x" "$sandbox/nh-leak/.codex-plugin/plugin.json"
msg=$(bash "$build" --check "$sandbox/nh-leak" 2>&1); c=$?
check "--check rejects manifest.hooks inside a hooks-free build" '[ "$c" -ne 0 ] && grep -qF "hooks-free build manifest must not set hooks" <<< "$msg"' "exit $c [$msg]"
rm -rf "$sandbox/nh-leak"; cp -R "$nh" "$sandbox/nh-leak"
sed 's/^hooks=.*/hooks=bogus/' "$sandbox/nh-leak/.kru-codex-build" > "$sandbox/x" && cp "$sandbox/x" "$sandbox/nh-leak/.kru-codex-build"
msg=$(bash "$build" --check "$sandbox/nh-leak" 2>&1); c=$?
check "--check rejects an invalid hooks marker value" '[ "$c" -ne 0 ] && grep -qF "marker has invalid hooks value" <<< "$msg"' "exit $c [$msg]"

# the check fails on each thing it guards, and says which: a bare non-zero exit would stay green
# if the check died for some other reason
edit() { sed "$1" "$2" > "$sandbox/x" && cp "$sandbox/x" "$2"; }
mutate() { # <label> <text the check must print> <edit, run inside a copy of the built tree>
  rm -rf "$sandbox/leak"; cp -R "$out" "$sandbox/leak"
  (cd "$sandbox/leak" && eval "$3")
  msg=$(bash "$build" --check "$sandbox/leak" 2>&1); c=$?
  report "$1" "$([ "$c" -ne 0 ] && printf '%s' "$msg" | grep -qF -- "$2" && echo true || echo false)" "exit $c, wanted [$2] in: $msg"
}
mutate "a plugin-root variable left in a skill fails the check" "CLAUDE_PLUGIN_ROOT left" 'printf "%s\n" "run \${CLAUDE_PLUGIN_ROOT}/x" >> skills/lead/SKILL.md'
mutate "a Claude tool name left in a skill fails the check" 'Claude Code tool name `Bash` left' 'printf "%s\n" "then use the \`Bash\` tool" >> skills/lead/SKILL.md'
mutate "a Claude model name left in a skill fails the check" "Claude model name 'claude-opus' left" 'printf "%s\n" "pin claude-opus-5-5" >> skills/lead/SKILL.md'
mutate "a subagent_type left in a skill fails the check" "skills/lead/SKILL.md: subagent_type left" 'printf "%s\n" "set subagent_type to x" >> skills/lead/SKILL.md'
mutate "a role that is not TOML fails the check" "code-reviewer.toml: does not parse as TOML" 'printf "%s\n" "not = = toml" >> roles/code-reviewer.toml'
mutate "a skill whose name differs from its folder fails the check" "skill folder lead: frontmatter name is 'leader'" 'edit "s/^name: lead\$/name: leader/" skills/lead/SKILL.md'
mutate "a role with an empty description fails the check" "code-reviewer.toml: needs name = file name, a description and developer_instructions" 'edit "s#^description = .*#description = \"\"#" roles/code-reviewer.toml'
mutate "a role file missing fails the check" "role count differs from the seat count" 'rm roles/test-writer.toml'
mutate "a manifest without its hooks key fails the check" "manifest has no hooks" 'jq "del(.hooks)" .codex-plugin/plugin.json > "$sandbox/x" && cp "$sandbox/x" .codex-plugin/plugin.json'
mutate "a manifest path that is not ./ fails the check" "manifest skills path 'skills/' is not a ./ path" 'jq ".skills = \"skills/\"" .codex-plugin/plugin.json > "$sandbox/x" && cp "$sandbox/x" .codex-plugin/plugin.json'
mutate "a skill dropped from the build fails the check" "skills differ from the source: ['lead']" 'rm -rf skills/lead'
mutate "a manual-only skill without its policy file fails the check" "skill reflect: implicit-use policy file does not match the source" 'rm "skills/reflect/"agents/*.yaml'
mutate "a hook command the check cannot read fails the check" "unreadable command" 'edit "s/codex-adapter\\.sh/codex-adaptor.sh/" hooks/hooks.json'
mutate "a hook whose script is not in the tree fails the check" "no hooks/lead-first.sh in the tree" 'rm hooks/lead-first.sh'
mutate "a plugin-root path that resolves in the source but not in the build fails the check" "<plugin-root>/README.md exists in the source but not in the build" 'printf "%s\n" "see <plugin-root>/README.md" >> skills/lead/SKILL.md'
mutate "a changed provider in the roster fails the check" "ROSTER.md: expected OpenAI GPT session guidance" 'edit "s/OpenAI GPT model/other model/" ROSTER.md'
mutate "a missing ROSTER.md fails the check" "ROSTER.md: missing" 'rm ROSTER.md'
mutate "a stubbed reflect skill fails the check" "skills/reflect/SKILL.md: still stubbed for Claude Code" 'printf "%s\n" "needs a Claude Code session" >> skills/reflect/SKILL.md'
mutate "a Claude CLI command left in setup fails the check" "skills/setup/SKILL.md: Claude-only CLI/switch 'claude mcp' left" 'printf "%s\n" "run claude mcp list" >> skills/setup/SKILL.md'
mutate "a Claude plugin command left in setup reference fails the check" "skills/setup/references/grants.md: Claude-only CLI/switch 'claude plugin' left" 'printf "%s\n" "run claude plugin configure kru" >> skills/setup/references/grants.md'
mutate "CLAUDE_CODE_ENABLE_TODO_TOOLS left in setup fails the check" "skills/setup/SKILL.md: Claude-only CLI/switch 'CLAUDE_CODE_ENABLE_TODO_TOOLS' left" 'printf "%s\n" "set CLAUDE_CODE_ENABLE_TODO_TOOLS=1" >> skills/setup/SKILL.md'
mutate "a missing Step 0 explicit read rule fails the check" "skills/lead/SKILL.md: missing Codex-native does not auto-load" 'edit "s/does not auto-load/auto-loads/" skills/lead/SKILL.md'
mutate "a missing dispatch-brief explicit read rule fails the check" "skills/lead/references/dispatch-brief.md: missing Codex-native subagents do not auto-load" 'edit "s/subagents do not auto-load/subagents auto-load/" skills/lead/references/dispatch-brief.md'
mutate "a missing setup layout.md @../AGENTS.md rule fails the check" "skills/setup/references/layout.md: missing layout rule @../AGENTS.md" 'edit "s/@\.\.\/AGENTS\.md/AGENTS.md/g" skills/setup/references/layout.md'
mutate "a missing setup SKILL.md codex mcp rule fails the check" "skills/setup/SKILL.md: missing Codex-native \`codex mcp list\`" 'edit "s/codex mcp list/mcp list/g" skills/setup/SKILL.md'
mutate "a missing setup sheet.md harness-neutral rule fails the check" "skills/setup/sheet.md: missing setup sheet rule harness-neutral" 'edit "s/harness-neutral/neutral/g" skills/setup/sheet.md'
mutate "a missing setup grants.md KRU_STORE_REPO guidance fails the check" "skills/setup/references/grants.md: missing Codex KRU_STORE_REPO guidance" 'edit "s/shell or runtime config/other config/g" skills/setup/references/grants.md'
mutate "dangling Claude settings wording in grants.md fails the check" "skills/setup/references/grants.md: dangling Claude settings wording left" 'printf "\nCheck both.\n" >> skills/setup/references/grants.md'
mutate "a SOURCES.md with claude-code-guide fails the check" "SOURCES.md: expected Codex harness chain without claude-code-guide" 'printf "%s\n" "use claude-code-guide" >> SOURCES.md'
# only the marker's provider line changes, so the tree-level provider gate is the one thing that can fail it
check "the Codex tree the provider case starts from is there and passes its check" '[ -f "$out/.kru-codex-build" ] && grep -qx "provider=openai" "$out/.kru-codex-build" && bash "$build" --check "$out" >/dev/null 2>&1'
mutate "a Codex tree whose marker names the gateway provider fails the check and says so" "expected an OpenAI Codex tree" 'edit "s/^provider=.*/provider=gateway/" .kru-codex-build'
mutate "a Codex tree whose marker omits provider fails the check and says so" "expected an OpenAI Codex tree" 'edit "/^provider=/d" .kru-codex-build'

# a new upstream seat builds and checks with no model table needed
src="$sandbox/src"; mkdir -p "$src"
git -C "$root" ls-files -z | tar -C "$root" --null -T - -cf - | tar -C "$src" -xf -
sed 's/^name: stripe-specialist$/name: zz-new-seat/' "$root/agents/stripe-specialist.md" > "$src/agents/zz-new-seat.md"
msg=$(bash "$src/scripts/build-codex.sh" "$sandbox/newseat" 2>&1); c=$?
check "a new upstream seat builds cleanly and inherits the session model" '[ "$c" -eq 0 ] && [ -f "$sandbox/newseat/roles/zz-new-seat.toml" ] && ! grep -qE "^(model|model_provider|model_reasoning_effort|model_providers|openai_base_url) =" "$sandbox/newseat/roles/zz-new-seat.toml" && bash "$src/scripts/build-codex.sh" --check "$sandbox/newseat" >/dev/null 2>&1' "exit $c [$msg]"

# a source ROSTER.md whose model-section anchors moved fails the build and names them, so the Claude
# model table is never shipped as it is
rsrc="$sandbox/rsrc"; mkdir -p "$rsrc"
git -C "$root" ls-files -z | tar -C "$root" --null -T - -cf - | tar -C "$rsrc" -xf -
rout="$sandbox/rout"
roster_anchor_fails() { # <label> <sed edit of ROSTER.md>
  sed "$2" "$root/ROSTER.md" > "$rsrc/ROSTER.md"
  if cmp -s "$rsrc/ROSTER.md" "$root/ROSTER.md"; then report "$1" false "[$2] left ROSTER.md as the source has it"; return; fi
  msg=$(bash "$rsrc/scripts/build-codex.sh" "$rout" 2>&1); c=$?
  report "$1" "$([ "$c" -eq 1 ] && printf '%s' "$msg" | grep -qF "ROSTER.md: the model section needs one '## Model tiers' heading followed by one paragraph starting 'Fable N is the premium tier'" && [ ! -e "$rout" ] && echo true || echo false)" "exit $c [$msg]"
}
roster_anchor_fails "a source ROSTER.md without the closing paragraph fails the build and says so" 's/^Fable [0-9.]* is the premium tier/The premium tier/'
roster_anchor_fails "a source ROSTER.md without the model heading fails the build and says so" 's/^## Model tiers$/## Models/'
# a heading at any level between the anchors fails too: the swap would drop it from the shipped ROSTER.md
sed 's/^## Model tiers$/&\n### Effort/' "$root/ROSTER.md" > "$rsrc/ROSTER.md"
if cmp -s "$rsrc/ROSTER.md" "$root/ROSTER.md"; then report "a ### heading between the model anchors fails the build and says so" false "the ### edit left ROSTER.md as the source has it"
else
  msg=$(bash "$rsrc/scripts/build-codex.sh" "$rout" 2>&1); c=$?
  report "a ### heading between the model anchors fails the build and says so" "$([ "$c" -eq 1 ] && printf '%s' "$msg" | grep -qF "ROSTER.md: a heading sits between '## Model tiers' and the paragraph starting 'Fable N is the premium tier'" && [ ! -e "$rout" ] && echo true || echo false)" "exit $c [$msg]"
fi
# the swap runs to the end of the closing paragraph, not its first line: a hard-wrapped tail is swapped out too
sed 's/^Fable [0-9.]* is the premium tier.*$/&\nzz-wrapped-tail pins every seat to claude-opus-5-5./' "$root/ROSTER.md" > "$rsrc/ROSTER.md"
if cmp -s "$rsrc/ROSTER.md" "$root/ROSTER.md"; then report "a hard-wrapped closing paragraph is swapped out whole" false "the wrap edit left ROSTER.md as the source has it"
else
  bash "$rsrc/scripts/build-codex.sh" "$rout" >/dev/null 2>&1; c=$?
  check "a hard-wrapped closing paragraph is swapped out whole" '[ "$c" -eq 0 ] && ! grep -q "zz-wrapped-tail" "$rout/ROSTER.md" && ! grep -q "claude-opus" "$rout/ROSTER.md"' "exit $c"
fi
# the closing anchor takes any Fable version, not only the one upstream names today
sed 's/^Fable [0-9.]* is the premium tier/Fable 6 is the premium tier/' "$root/ROSTER.md" > "$rsrc/ROSTER.md"
if cmp -s "$rsrc/ROSTER.md" "$root/ROSTER.md"; then report "a closing paragraph naming another Fable version is swapped out" false "the version edit left ROSTER.md as the source has it"
else
  rm -rf "$rout"; bash "$rsrc/scripts/build-codex.sh" "$rout" >/dev/null 2>&1; c=$?
  check "a closing paragraph naming another Fable version is swapped out" '[ "$c" -eq 0 ] && ! grep -q "premium tier" "$rout/ROSTER.md"' "exit $c"
fi
cp "$root/ROSTER.md" "$rsrc/ROSTER.md"
bash "$rsrc/scripts/build-codex.sh" "$rout" >/dev/null 2>&1; c=$?
check "the same copy with ROSTER.md put back builds" '[ "$c" -eq 0 ]' "exit $c"
# an unmatched REWORDS anchor fails the build instead of silently shipping Claude wording
rm -rf "$rout"
sed 's/your stack is Claude Code itself/your stack is something else/' "$root/skills/lead/SKILL.md" > "$rsrc/skills/lead/SKILL.md"
msg=$(bash "$rsrc/scripts/build-codex.sh" "$rout" 2>&1); c=$?
check "an unmatched REWORDS anchor fails the build and names the file" '[ "$c" -eq 1 ] && [ ! -e "$rout" ] && grep -qF "unmatched REWORDS anchor" <<< "$msg" && grep -qF "skills/lead/SKILL.md" <<< "$msg"' "exit $c [$msg]"
rm -rf "$rsrc" "$rout"

# the install
home="$sandbox/codex-home"
mkdir -p "$home/agents"
printf 'model = "gpt-example"\n' > "$home/config.toml"
printf 'name = "mine"\ndescription = "x"\ndeveloper_instructions = "x"\n' > "$home/agents/mine.toml"
msg=$(bash "$build" --install "$home" 2>&1)
plugin="$home/plugins/cache/kru/kru/local"
check "install puts the plugin where Codex keeps an installed one" '[ -f "$plugin/.codex-plugin/plugin.json" ]'
check "install puts the roles in the home's agents folder" '[ "$(ls "$home"/agents/*.toml | wc -l | tr -d " ")" = "$(( $(ls "$root/agents" | wc -l) + 1 ))" ]'
check "install leaves config.toml and a role it did not write alone" '[ "$(cat "$home/config.toml")" = "model = \"gpt-example\"" ] && [ -f "$home/agents/mine.toml" ]'
check "install resolves the plugin root to the install path" 'grep -q "$plugin/references/routing.md" "$plugin/skills/lead/SKILL.md" && ! grep -rq "<plugin-root>" "$plugin/skills" "$plugin/roles"'
check "install names the config entry and does not write it" 'printf "%s" "$msg" | grep -q "plugins.\"kru@kru\"" && ! grep -q plugins "$home/config.toml"'
check "install says the hooks need approving again after a changed build" 'printf "%s" "$msg" | grep -qi "approve the hooks again"'
check "an installed tree passes the check" 'bash "$build" --check "$plugin" >/dev/null 2>&1'
msg=$(bash "$build" --install "$home" 2>&1)
check "a second install is a no-op in effect" '[ "$(ls "$home"/agents/*.toml | wc -l | tr -d " ")" = "$(( $(ls "$root/agents" | wc -l) + 1 ))" ]'

# the up-to-date fast path: an install whose tree is already there at this version writes nothing. a
# sentinel inside the plugin tree is the proof: every build replaces that tree whole, so a sentinel
# that survives means no build ran.
printf 'x' > "$plugin/.sentinel"
msg=$(bash "$build" --install "$home" 2>&1); c=$?
check "a second install at the same version writes nothing and exits 0" '[ "$c" -eq 0 ] && [ -f "$plugin/.sentinel" ]' "exit $c [$msg]"
check "it says the version is already installed and names --force" 'printf "%s" "$msg" | grep -q "kru .* is already installed" && printf "%s" "$msg" | grep -q -- "--force"' "$msg"
check "the marker carries the version the tree was built from" 'grep -qx "version=$(cat "$root/VERSION")" "$plugin/.kru-codex-build"' "$(cat "$plugin/.kru-codex-build")"
bash "$build" --install "$home" --force >/dev/null 2>&1; c=$?
check "--force builds over a tree at the same version" '[ "$c" -eq 0 ] && [ ! -e "$plugin/.sentinel" ]' "exit $c"
# switching between hooks and --no-hooks rebuilds even at the same version
printf 'x' > "$plugin/.sentinel"
msg=$(bash "$build" --install "$home" --no-hooks 2>&1); c=$?
check "--install --no-hooks rebuilds a hooks install at the same version and drops hooks/ and plugin agents/ while keeping home roles" '[ "$c" -eq 0 ] && [ ! -e "$plugin/.sentinel" ] && [ ! -e "$plugin/hooks" ] && [ ! -e "$plugin/agents" ] && [ "$(ls "$home"/agents/*.toml | wc -l | tr -d " ")" = "$(( $(ls "$root/agents" | wc -l) + 1 ))" ] && grep -qx "hooks=0" "$plugin/.kru-codex-build" && grep -qF "Installed hooks-free" <<< "$msg" && bash "$build" --check "$plugin" >/dev/null 2>&1' "exit $c [$msg]"
printf 'x' > "$plugin/.sentinel"
msg=$(bash "$build" --install "$home" --no-hooks 2>&1); c=$?
check "a second --install --no-hooks is a no-op" '[ "$c" -eq 0 ] && [ -f "$plugin/.sentinel" ]' "exit $c [$msg]"
bash "$build" --install "$home" >/dev/null 2>&1; c=$?
check "reinstalling with hooks restores hooks/" '[ "$c" -eq 0 ] && [ -d "$plugin/hooks" ] && grep -qx "hooks=1" "$plugin/.kru-codex-build"' "exit $c"
bash "$build" --force >/dev/null 2>&1; c=$?
check "--force without an install exits 64" '[ "$c" -eq 64 ]' "exit $c"

# A legacy install can have the same version and the same old pin in both copies.
native() { bash "$build" "$@"; }
printf 'preserve\n' > "$home/auth.json"
edit '/^provider=/d' "$plugin/.kru-codex-build"
printf '\nmodel = "zai/glm-5.3"\n' >> "$plugin/roles/planner.toml"
cp "$plugin/roles/planner.toml" "$home/agents/planner.toml"
msg=$(native --check "$plugin" 2>&1); c=$?
check "a legacy gateway tree fails validation with expected messages" '[ "$c" -eq 1 ] && grep -qF "expected an OpenAI Codex tree" <<< "$msg" && grep -qF "planner.toml: Codex roles must inherit model" <<< "$msg"' "exit $c [$msg]"
check "a same-version reinstall migrates legacy roles" 'native --install "$home" >/dev/null 2>&1 && native --check "$plugin" >/dev/null 2>&1'
check "login files are preserved" 'grep -qx preserve "$home/auth.json"'
python3 - "$root/agents" "$home/agents" "$plugin/roles" <<'PY'
from pathlib import Path
import sys, tomllib
source, installed, roles = map(Path, sys.argv[1:])
for seat in source.glob("*.md"):
    name = seat.stem + ".toml"
    raw = (installed / name).read_bytes()
    assert raw == (roles / name).read_bytes(), name
    role = tomllib.loads(raw.decode())
    assert not {"model", "model_provider", "model_reasoning_effort", "model_providers", "openai_base_url"}.intersection(role), name
    assert role["name"] == seat.stem and role["developer_instructions"].strip(), name
    assert "sandbox_mode" not in role, name
PY
c=$?
check "all installed Codex roles inherit their session" '[ "$c" -eq 0 ]'
printf 'x' > "$plugin/.sentinel"
check "the same Codex profile skips the rebuild" 'native --install "$home" >/dev/null 2>&1 && [ -f "$plugin/.sentinel" ]'
# copying a home to a new path invalidates the marker root, so --install must rebuild and rewrite paths
moved="$sandbox/moved-home"
cp -R "$home" "$moved"
printf 'x' > "$moved/plugins/cache/kru/kru/local/.sentinel"
check "reinstalling into a copied CODEX_HOME rebuilds for the new root" 'native --install "$moved" >/dev/null 2>&1 && [ ! -e "$moved/plugins/cache/kru/kru/local/.sentinel" ] && grep -qF "$moved/plugins/cache/kru/kru/local/references/routing.md" "$moved/plugins/cache/kru/kru/local/skills/lead/SKILL.md"'
# a non-UTF-8 .toml file (such as macOS ._*.toml metadata) in agents/ is ignored rather than crashing
printf '\xff\xfe\x00' > "$moved/agents/._meta.toml"
msg=$(native --install "$moved" 2>&1); c=$?
check "a non-UTF-8 stray .toml file in agents/ does not crash install" '[ "$c" -eq 0 ] && ! grep -q Traceback <<< "$msg" && [ -f "$moved/agents/._meta.toml" ]' "exit $c [$msg]"
for key in model model_provider model_reasoning_effort model_providers openai_base_url; do
  mutate "Codex rejects an explicit $key" "planner.toml: Codex roles must inherit $key" "printf '\n%s = \"pinned\"\n' '$key' >> roles/planner.toml"
done
printf '\nmodel = "zai/glm-5.3"\n' >> "$home/agents/planner.toml"
check "an interrupted switch repairs the installed role" 'native --install "$home" >/dev/null 2>&1 && cmp -s "$home/agents/planner.toml" "$plugin/roles/planner.toml"'

bad="$sandbox/wrong-home"
mkdir "$bad"
printf 'dummy login, not a credential\n' > "$bad/auth.json"
cp "$bad/auth.json" "$sandbox/wrong-auth"
for cfg in 'openai_base_url = "https://example.invalid/v1"' 'model_provider = "gateway"' 'model = "zai/glm-5.3"'; do
  printf '%b\n' "$cfg" > "$bad/config.toml"
  cp "$bad/config.toml" "$sandbox/wrong-config"
  msg=$(native --install "$bad" 2>&1); c=$?
  check "refuse non-OpenAI settings before writing roles" '[ "$c" -eq 1 ] && [ ! -e "$bad/agents" ] && grep -q "OpenAI GPT session" <<< "$msg" && ! grep -Eq "\bfx\b|Vercel AI Gateway" <<< "$msg"' "$msg"
  check "refused [$cfg]: no plugin folder, and config.toml and the login file are as they were" '[ ! -e "$bad/plugins" ] && cmp -s "$bad/config.toml" "$sandbox/wrong-config" && cmp -s "$bad/auth.json" "$sandbox/wrong-auth"'
done
refused() { # <label> <config.toml text> <text the message holds>...
  local label=$1 want missing=""
  printf '%b\n' "$2" > "$bad/config.toml"
  cp "$bad/config.toml" "$sandbox/wrong-config"
  shift 2
  msg=$(native --install "$bad" 2>&1); c=$?
  for want in "wrong-home/config.toml" "$@"; do
    grep -qF -- "$want" <<< "$msg" || missing="$missing [missing: $want]"
  done
  check "$label" '[ "$c" -eq 1 ] && [ -z "$missing" ]' "exit $c [$msg]$missing"
  check "$label, and the home is left as it was" '[ ! -e "$bad/plugins" ] && [ ! -e "$bad/agents" ] && cmp -s "$bad/config.toml" "$sandbox/wrong-config" && cmp -s "$bad/auth.json" "$sandbox/wrong-auth"'
}
refused "a non-OpenAI model_provider is refused" 'model_provider = "gateway"' \
  '`model_provider` is "gateway"' 'set it to "openai"'
refused "a non-GPT model is refused" 'model = "zai/glm-5.3"' \
  '`model` is "zai/glm-5.3"' 'starts with gpt-'
refused "a lookalike OpenAI host is refused" 'openai_base_url = "https://user:hunter2@api.openai.com.example.com/v1?key=hunter2"' \
  '`openai_base_url` points at the host "api.openai.com.example.com"' "remove the key"
check "the refusal prints no credentials from the URL" '[ -n "$msg" ] && ! grep -q "hunter2" <<< "$msg"' "$msg"
refused "a backslash URL is refused" 'openai_base_url = "https://user:hunter2@api.openai.com\\\\@evil.example/v1"' \
  '`openai_base_url` is not a URL with a host' "remove the key"
check "the backslash refusal prints no credentials from the URL" '[ -n "$msg" ] && ! grep -q "hunter2" <<< "$msg"' "$msg"
refused "a hostless openai_base_url is refused" 'openai_base_url = "/v1"' \
  '`openai_base_url` is not a URL with a host' "remove the key"
refused "a malformed port on an OpenAI host is refused" 'openai_base_url = "https://api.openai.com:abc/v1"' \
  '`openai_base_url` is not a URL with a host' "remove the key"
refused "a non-string openai_base_url is refused" 'openai_base_url = 123' \
  '`openai_base_url` is not a string' "remove the key"
refused "a non-string model_provider is refused" 'model_provider = 123' \
  '`model_provider` is not a string' 'set it to "openai"'
refused "a non-string model is refused" 'model = 123' \
  '`model` is not a string' 'starts with gpt-'
refused "an http OpenAI endpoint is refused" 'openai_base_url = "http://api.openai.com/v1"' \
  '`openai_base_url` does not use https for the host "api.openai.com"' "remove the key"
refused "a top-level profile is refused" 'profile = "old"\n[profiles.old]\nmodel_provider = "vercel"' \
  'Remove `profile` from config.toml' '`--profile old`'
refused "an unsafe top-level profile name falls back to <name>" 'profile = "../escape"' \
  'Remove `profile` from config.toml' '`--profile <name>`'
refused "an unparsable config.toml is refused" 'not = = toml' "cannot parse" "Fix its TOML"
regional="$sandbox/regional-home"
mkdir "$regional"
printf 'openai_base_url = "https://us.api.openai.com/v1"\n' > "$regional/config.toml"
msg=$(native --install "$regional" 2>&1); c=$?
check "a regional OpenAI endpoint installs" '[ "$c" -eq 0 ] && [ -f "$regional/agents/planner.toml" ]' "exit $c [$msg]"
# the defaults check runs before the up-to-date fast path, so this reinstall into the home just built is
# a full read of the config without a second build, proven live by the bad-config refusal right below it
printf 'model_provider = "openai"\nopenai_base_url = "https://api.openai.com/v1"\n' > "$regional/config.toml"
cp "$regional/config.toml" "$sandbox/regional-config"
msg=$(native --install "$regional" 2>&1); c=$?
check "explicit model_provider = openai and https://api.openai.com/v1 install and leave config.toml alone" '[ "$c" -eq 0 ] && cmp -s "$regional/config.toml" "$sandbox/regional-config"' "exit $c [$msg]"
printf 'model_provider = "gateway"\n' > "$regional/config.toml"
cp -R "$regional" "$sandbox/regional-before-bad"
msg=$(native --install "$regional" 2>&1); c=$?
check "an already-installed home still refuses a bad config.toml before the up-to-date fast path" '[ "$c" -eq 1 ] && grep -qF -- "is \"gateway\"" <<< "$msg" && grep -qF -- "model_provider" <<< "$msg" && diff -r "$sandbox/regional-before-bad" "$regional" >/dev/null' "exit $c [$msg]"

# what the fast path must not skip: a role file gone, a stale role file of ours, a changed version
printf 'x' > "$plugin/.sentinel"
rm "$home/agents/code-reviewer.toml"
bash "$build" --install "$home" >/dev/null 2>&1
check "an install with a role file missing builds and puts it back" '[ -f "$home/agents/code-reviewer.toml" ] && [ ! -e "$plugin/.sentinel" ]'
printf 'x' > "$plugin/.sentinel"
printf '# kru-codex-build\nname = "gone-seat"\n' > "$home/agents/gone-seat.toml"
bash "$build" --install "$home" >/dev/null 2>&1
check "an install with a stale role file of ours builds and removes it" '[ ! -e "$home/agents/gone-seat.toml" ] && [ ! -e "$plugin/.sentinel" ]'
vsrc="$sandbox/vsrc"; mkdir -p "$vsrc"
git -C "$root" ls-files -z | tar -C "$root" --null -T - -cf - | tar -C "$vsrc" -xf -
printf '99.99.99\n' > "$vsrc/VERSION"
printf 'x' > "$plugin/.sentinel"
msg=$(bash "$vsrc/scripts/build-codex.sh" --install "$home" 2>&1); c=$?
check "an install at a different version builds" '[ "$c" -eq 0 ] && [ ! -e "$plugin/.sentinel" ] && grep -qx "version=99.99.99" "$plugin/.kru-codex-build"' "exit $c [$msg]"
bash "$build" --install "$home" >/dev/null 2>&1

mkdir -p "$sandbox/other" && printf 'x' > "$sandbox/other/file"
bash "$build" "$sandbox/other" >/dev/null 2>&1; c=$?
check "a directory the script did not build is refused, not wiped" '[ "$c" -ne 0 ] && [ -f "$sandbox/other/file" ]'

# a failed build changes nothing: the previous tree stays whole, no temp folder is left, and a rerun
# after the cause is gone succeeds
fsrc="$sandbox/fsrc"; cp -R "$src" "$fsrc"; rm "$fsrc/agents/zz-new-seat.md"
fbuild="$fsrc/scripts/build-codex.sh"
fout="$sandbox/fbuilds/out"
bash "$fbuild" "$fout" >/dev/null 2>&1
cp -R "$fout" "$sandbox/fprev"
mkdir "$fsrc/skills/zz-broken"
msg=$(bash "$fbuild" "$fout" 2>&1); c=$?
check "a build that fails says which skill and exits 1" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "skills/zz-broken: no SKILL.md"' "exit $c [$msg]"
check "a failed build leaves the previous tree intact" 'diff -r "$sandbox/fprev" "$fout" >/dev/null' "$(diff -rq "$sandbox/fprev" "$fout" 2>&1 | head -3)"
check "a failed build leaves no temp folder beside the tree" '[ "$(ls -A "$sandbox/fbuilds")" = "out" ]' "$(ls -A "$sandbox/fbuilds")"
rmdir "$fsrc/skills/zz-broken"
bash "$fbuild" "$fout" >/dev/null 2>&1; c=$?
check "a rerun after removing the cause succeeds" '[ "$c" -eq 0 ] && bash "$fbuild" --check "$fout" >/dev/null 2>&1' "exit $c"
mkdir "$fsrc/skills/zz-broken"
bash "$fbuild" "$sandbox/fbuilds/fresh" >/dev/null 2>&1; c=$?
check "a failed first build leaves neither a tree nor a temp folder" '[ "$c" -eq 1 ] && [ "$(ls -A "$sandbox/fbuilds")" = "out" ]' "exit $c [$(ls -A "$sandbox/fbuilds")]"
rmdir "$fsrc/skills/zz-broken"

# an install refused for a foreign role file writes nothing: the message names the file, the plugin
# dir and the other roles are absent, and what was there is as it was
ihome="$sandbox/ihome"; mkdir -p "$ihome/agents"
printf 'name = "code-reviewer"\n# mine\n' > "$ihome/agents/code-reviewer.toml"
printf '# kru-codex-build\nname = "gone-seat"\n' > "$ihome/agents/gone-seat.toml"
printf 'name = "mine"\n' > "$ihome/agents/mine.toml"
cp -R "$ihome" "$sandbox/ihome-before"
msg=$(bash "$build" --install "$ihome" 2>&1); c=$?
check "install over a foreign role file exits non-zero and names the file" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "$ihome/agents/code-reviewer.toml"' "exit $c [$msg]"
check "a refused install writes nothing" '[ ! -e "$ihome/plugins" ] && diff -r "$sandbox/ihome-before" "$ihome" >/dev/null' "$(diff -rq "$sandbox/ihome-before" "$ihome" 2>&1 | head -3)"
rm -rf "$ihome"; mkdir -p "$ihome"
bash "$build" --install "$ihome" >/dev/null 2>&1
printf 'name = "code-reviewer"\n# mine\n' > "$ihome/agents/code-reviewer.toml"
printf '# kru-codex-build\nname = "gone-seat"\n' > "$ihome/agents/gone-seat.toml"
cp -R "$ihome" "$sandbox/ihome-before2"
bash "$build" --install "$ihome" >/dev/null 2>&1; c=$?
check "a refused install over an earlier one leaves the plugin, the roles and a stale role as they were" '[ "$c" -eq 1 ] && diff -r "$sandbox/ihome-before2" "$ihome" >/dev/null' "exit $c $(diff -rq "$sandbox/ihome-before2" "$ihome" 2>&1 | head -3)"

# exit codes: 0 done, 1 failed, 64 usage
help=$(bash "$build" --help 2>"$sandbox/helperr"); c=$?
check "--help prints the usage to stdout and exits 0" '[ "$c" -eq 0 ] && printf "%s" "$help" | grep -q "^usage:" && [ ! -s "$sandbox/helperr" ]' "exit $c"
check "--help is Codex-only and does not mention --target, --fx-home, --fx-provider, fx or agy" '! printf "%s" "$help" | grep -Eq -- "--target|--fx-home|--fx-provider|\bfx\b|\bagy\b"' "$help"
bash "$build" --target agy "$sandbox/t" >/dev/null 2>&1; c=$?
check "--target agy exits 64 and creates nothing" '[ "$c" -eq 64 ] && [ ! -e "$sandbox/t" ]' "exit $c"
bash "$build" --target fx "$sandbox/t" >/dev/null 2>&1; c=$?
check "--target fx exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --target=agy "$sandbox/t" >/dev/null 2>&1; c=$?
check "--target=agy exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --fx-home "$sandbox/t" >/dev/null 2>&1; c=$?
check "--fx-home exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --fx-provider google --verify >/dev/null 2>&1; c=$?
check "--fx-provider exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --install --fx-home >/dev/null 2>&1; c=$?
check "--install with a flag-shaped path exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --root --no-hooks "$sandbox/t" >/dev/null 2>&1; c=$?
check "--root with a flag-shaped value exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --root /opt/x --install "$home" >/dev/null 2>&1; c=$?
check "--root with --install exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --no-hooks --check "$out" >/dev/null 2>&1; c=$?
check "--no-hooks with --check exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --no-hooks --live-check "$out" >/dev/null 2>&1; c=$?
check "--no-hooks with --live-check exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --no-hooks --verify >/dev/null 2>&1; c=$?
check "--no-hooks with --verify exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --root /opt/x --check "$out" >/dev/null 2>&1; c=$?
check "--root with --check exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --no-hooks --help >/dev/null 2>&1; c=$?
check "--no-hooks with --help exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --live-check --nope >/dev/null 2>&1; c=$?
check "--live-check with a flag-shaped path exits 64" '[ "$c" -eq 64 ]' "exit $c"
msg=$(CODEX_BIN=/nonexistent/codex bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check without codex exits 1 with a clear message" '[ "$c" -eq 1 ] && grep -qF "live-check requires" <<< "$msg" && ! grep -q Traceback <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN=/nonexistent/codex bash "$build" --verify 2>&1); c=$?
check "--verify fails when CODEX_BIN is explicitly set to a missing binary" '[ "$c" -eq 1 ] && grep -qF "CODEX_BIN is set but not executable" <<< "$msg"' "exit $c [$msg]"

# stub CODEX_BIN tests exercising live_check() protocol handling (including pipelined multi-line writes)
stub="$sandbox/stub-codex"
cat > "$stub" <<'SH'
#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
mode = os.environ.get("STUB_MODE", "ok")
args = sys.argv[1:]
if args == ["--version"]:
    if mode == "bad-ver":
        print("version error on stdout")
        sys.exit(2)
    print("codex-cli 0.180.0-stub")
    sys.exit(0)
if "--print-startup-config" in args:
    if mode == "bad-config":
        print("bad config on stderr", file=sys.stderr)
        sys.exit(1)
    print('{"appServerVersion":"0.180.0-stub"}')
    sys.exit(0)
if args[:2] == ["app-server", "--stdio"]:
    if mode == "crash":
        print("app-server crashed on startup", file=sys.stderr)
        sys.exit(1)
    for _ in range(4):
        if not sys.stdin.readline():
            break
    home = Path(os.environ["CODEX_HOME"])
    plugin = home / "plugins" / "cache" / "kru" / "kru" / "local"
    skills = [{"name": f"kru:{d.name}"} for d in sorted((plugin / "skills").iterdir()) if d.is_dir()]
    if mode == "missing-skill":
        skills = [s for s in skills if s["name"] != "kru:reflect"]
    errors = ["broken skill"] if mode == "skill-error" else []
    # write all 3 responses in one chunk to verify unbuffered select/read handling
    out = "".join(json.dumps(m) + "\n" for m in (
        {"jsonrpc": "2.0", "id": 1, "result": {"ok": True}},
        {"jsonrpc": "2.0", "id": 2, "result": {"data": [{"skills": skills, "errors": errors}]}},
        {"jsonrpc": "2.0", "id": 3, "result": {"thread": {"id": "t1"}}},
    ))
    sys.stdout.write(out)
    sys.stdout.flush()
    sys.exit(0)
sys.exit(1)
SH
chmod +x "$stub"
msg=$(CODEX_BIN="$stub" bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check succeeds against a pipelined codex app-server stub (with hooks)" '[ "$c" -eq 0 ] && grep -qF "live-check ok (codex-cli 0.180.0-stub, with hooks," <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" bash "$build" --live-check "$nh" 2>&1); c=$?
check "--live-check succeeds against a hooks-free tree" '[ "$c" -eq 0 ] && grep -qF "live-check ok (codex-cli 0.180.0-stub, hooks-free," <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" STUB_MODE=bad-ver bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check reports stdout details on --version failure" '[ "$c" -eq 1 ] && grep -qF "version error on stdout" <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" STUB_MODE=bad-config bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check reports stderr details on --strict-config failure" '[ "$c" -eq 1 ] && grep -qF "bad config on stderr" <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" STUB_MODE=crash bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check reports stderr details when app-server exits early" '[ "$c" -eq 1 ] && grep -qF "app-server crashed on startup" <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" STUB_MODE=skill-error bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check fails when skills/list reports errors" '[ "$c" -eq 1 ] && grep -qF "skills/list reported errors" <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" STUB_MODE=missing-skill bash "$build" --live-check "$out" 2>&1); c=$?
check "--live-check fails when a skill is missing from discovery" '[ "$c" -eq 1 ] && grep -qF "codex discovered" <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" bash "$build" --live-check "$sandbox/other" 2>&1); c=$?
check "--live-check refuses a directory this script did not build" '[ "$c" -eq 1 ] && grep -qF "is not a tree this script built" <<< "$msg"' "exit $c [$msg]"
msg=$(CODEX_BIN="$stub" bash "$build" --verify 2>&1); c=$?
check "--verify runs live-check on both standard and hooks-free trees when CODEX_BIN is set" '[ "$c" -eq 0 ] && grep -qF "live-check ok (codex-cli 0.180.0-stub, with hooks," <<< "$msg" && grep -qF "live-check ok (codex-cli 0.180.0-stub, hooks-free," <<< "$msg"' "exit $c [$msg]"
mkdir -p "$sandbox/old-agy" && printf 'root=/tmp/x\ntarget=agy\nversion=0.1.0\n' > "$sandbox/old-agy/.kru-codex-build"
msg=$(bash "$build" --check "$sandbox/old-agy" 2>&1); c=$?
check "--check refuses an older non-Codex build marker" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "is not a Codex tree"' "exit $c [$msg]"
bash "$build" --nope >/dev/null 2>&1; c=$?
check "a bad flag exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" >/dev/null 2>&1; c=$?
check "no arguments exits 64" '[ "$c" -eq 64 ]' "exit $c"
printf 'x' > "$sandbox/afile"
msg=$(bash "$build" "$sandbox/afile" 2>&1); c=$?
check "an output path that is a file exits 1 with one line, no traceback" '[ "$c" -eq 1 ] && ! printf "%s" "$msg" | grep -q Traceback && printf "%s" "$msg" | grep -qF "$sandbox/afile" && [ "$(printf "%s\n" "$msg" | wc -l | tr -d " ")" = 1 ] && [ "$(cat "$sandbox/afile")" = x ]' "exit $c [$msg]"
msg=$(bash "$build" --check "$sandbox/afile" 2>&1); c=$?
check "--check of a file exits 1 with no traceback" '[ "$c" -eq 1 ] && ! printf "%s" "$msg" | grep -q Traceback' "exit $c [$msg]"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
