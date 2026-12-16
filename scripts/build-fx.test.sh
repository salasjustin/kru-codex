#!/bin/bash
# tests for the fx target of build-codex.sh (--target fx): the tree is repeatable, every skill and
# seat has its place in the shape fx v0.0.18 reads, the install writes only what it owns, and the
# check catches what the build must never leave. run: bash scripts/build-fx.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
build="$here/build-codex.sh"
fxb() { bash "$build" --target fx "$@"; }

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
fxb "$out" >/dev/null 2>&1; c=$?
check "the build exits 0 and leaves a tree" '[ "$c" -eq 0 ] && [ -d "$out/skills" ] && [ -d "$out/agents" ]' "exit $c"
check "the build passes its own check" 'fxb --check "$out" >/dev/null 2>&1'
check "a build with no --target is still the Codex plugin, with no fx folders" '[ -f "$sandbox/codex-probe" ] || { bash "$build" "$sandbox/codex-probe" >/dev/null 2>&1; [ -f "$sandbox/codex-probe/.codex-plugin/plugin.json" ] && [ ! -e "$sandbox/codex-probe/kru" ] && [ ! -e "$sandbox/codex-probe/AGENTS.section.md" ]; }'
fxb "$sandbox/second" >/dev/null 2>&1; c=$?
check "a second build into a fresh folder exits 0 and is byte-identical to the first" '[ "$c" -eq 0 ] && diff -r "$out" "$sandbox/second" >/dev/null' "exit $c: $(diff -rq "$out" "$sandbox/second" 2>&1 | head -3)"

# skills: kru-<skill> folders under skills/, each named kru:<skill>, one quoted description line
want=$(ls "$root/skills" | wc -l | tr -d ' ')
check "every skill folder is built as kru-<skill>, and again in the support folder" '[ "$(ls "$out/skills" | wc -l | tr -d " ")" = "$want" ] && [ "$(ls "$out/kru/skills" | wc -l | tr -d " ")" = "$want" ] && for s in $(ls "$root/skills"); do [ -f "$out/skills/kru-$s/SKILL.md" ] && [ -f "$out/kru/skills/$s/SKILL.md" ] || exit 1; done'
check "each skill is named kru:<skill> with a one-line quoted description fx reads as written" 'for s in $(ls "$root/skills"); do f="$out/skills/kru-$s/SKILL.md"; [ "$(sed -n 1p "$f")" = "---" ] && [ "$(sed -n 2p "$f")" = "name: kru:$s" ] && sed -n 3p "$f" | grep -Eq "^description: \".+\"$" && [ "$(sed -n 4p "$f")" = "---" ] || { echo "$s"; exit 1; }; done'
bs=$(printf '\\')
check "no description holds a backslash escape or a control character fx would show or refuse" 'd=$(for f in "$out"/skills/*/SKILL.md; do sed -n 3p "$f"; done) && [ "$(printf "%s\n" "$d" | grep -c .)" -eq "$want" ] && ! printf "%s\n" "$d" | grep -qF -- "$bs" && ! printf "%s\n" "$d" | LC_ALL=C grep -q "[[:cntrl:]]"'
manual=$(grep -rl --include=SKILL.md '^disable-model-invocation: true' "$root/skills" | wc -l | tr -d ' ')
check "exactly the manual-only skills say so in their description" '[ "$(grep -l "^description: \"Manual only: run it only when the user calls \$kru:" "$out"/skills/*/SKILL.md | wc -l | tr -d " ")" = "$manual" ] && grep -q "^description: \"Manual only: run it only when the user calls \$kru:reflect by name" "$out/skills/kru-reflect/SKILL.md" && ! grep -q "^description: \"Manual only" "$out/skills/kru-lead/SKILL.md"'
check "no skill folder carries a Codex policy file" '[ -z "$(find "$out" -name openai.yaml)" ]'
check "reflect and text-fix say they need a Claude Code session and stop there" 'for n in reflect text-fix; do grep -q "needs a Claude Code session" "$out/skills/kru-$n/SKILL.md" && grep -q "an fx session has no Claude login" "$out/skills/kru-$n/SKILL.md" && [ "$(wc -l < "$out/skills/kru-$n/SKILL.md")" -lt 12 ] || exit 1; done'
check "slash commands, tool names and the dispatch tool are rewritten for fx" '! grep -rq "CLAUDE_PLUGIN_ROOT\|subagent_type" "$out/skills" && ! grep -rqE "/kru:[a-z]" "$out/skills/kru-lead" && grep -q "<plugin-root>/references/routing.md" "$out/skills/kru-lead/SKILL.md" && grep -q "fresh \`subagent\` call" "$out/skills/kru-lead/references/dispatch-brief.md"'
check "fx has no worklist tool, so the worklist names become plain words" '! grep -rq "update_plan\|\`TodoWrite\`\|\`TaskCreate\`" "$out/skills" "$out/agents"'
check "a skill folder's own files travel with it" '[ "$(find "$root/skills" -type f | wc -l)" = "$(find "$out/kru/skills" -type f | wc -l)" ] && [ "$(find "$out/skills" -type f | wc -l)" = "$(find "$out/kru/skills" -type f | wc -l)" ]'
check "the support folder holds the files the skills point at, and no hook is wired" '[ -f "$out/kru/references/routing.md" ] && [ -f "$out/kru/ROSTER.md" ] && [ -f "$out/kru/scripts/kru-store.sh" ] && [ ! -e "$out/hooks/hooks.json" ] && [ ! -e "$out/kru/hooks/hooks.json" ] && [ ! -e "$out/.codex-plugin" ]'

# seats: one profile each, on its Gemini 4 model (FX_KIND_MODEL), with effort checked against FX_MODEL_EFFORTS
check "every seat is a profile folder with a profile.json and a prompt.md" '[ "$(ls "$out/agents" | wc -l | tr -d " ")" = "$(ls "$root/agents" | wc -l | tr -d " ")" ] && for s in $(ls "$out/agents"); do [ -f "$out/agents/$s/profile.json" ] && [ -f "$out/agents/$s/prompt.md" ] || exit 1; done'
check "every profile name is one fx takes: lowercase letters, digits, - or _, up to 64" 'for s in $(ls "$out/agents"); do printf "%s" "$s" | grep -Eq "^[a-z0-9_-]{1,64}$" || exit 1; done'
check "a profile sets only keys fx reads, and never a permission mode" 'for f in "$out"/agents/*/profile.json; do jq -e "(keys - [\"description\",\"model\",\"effort\",\"tools\",\"prompt\"]) == [] and has(\"description\") and .prompt == \"append\"" "$f" >/dev/null || exit 1; done'
model_is() { jq -e --arg m "$2" '.model == $m' "$out/agents/$1/profile.json" >/dev/null; }
effort_is() { if [ -z "$2" ]; then jq -e 'has("effort") | not' "$out/agents/$1/profile.json" >/dev/null; else jq -e --arg e "$2" '.effort == $e' "$out/agents/$1/profile.json" >/dev/null; fi; }
deep_seats="better-auth-specialist chariot-specialist cloudflare-builder express-builder fly-platform-engineer go-fullstack-builder hono-builder nextjs-builder node-developer nowpayments-specialist paypal-specialist postgres-architect python-developer quickbooks-specialist react-router-builder sanity-builder sqlite-architect stripe-specialist sveltekit-builder tanstack-start-builder turso-specialist vercel-platform-engineer zapier-specialist zig-developer react-ui-builder svelte-ui-builder hono-ui-builder web-components-builder extension-builder motion-designer"
neon_seats="code-reviewer test-writer planner architecture-reviewer"
light_seats="conversion-copywriter ux-auditor visual-reviewer accessibility-reviewer dispatch-auditor toolchain-engineer vercel-perf-optimizer"
group_is() { # <model> <seats...>: every named seat has that one model, and no other profile does
  local m=$1; shift
  for s in "$@"; do model_is "$s" "$m" || { echo "$s is not on $m"; return 1; }; done
  local got want; got=$(grep -l "\"model\": \"$m\"" "$out"/agents/*/profile.json | xargs -n1 dirname | xargs -n1 basename | sort | tr '\n' ' ')
  want=$(printf '%s\n' "$@" | sort | tr '\n' ' ')
  [ "$got" = "$want" ] || { echo "profiles on $m: $got"; return 1; }
}
check "the four seat kinds sit on their Gemini 4 models (hydrogen, neon, carbon)" 'group_is gemini-4-hydrogen $deep_seats && group_is gemini-4-neon $neon_seats && group_is gemini-4-carbon $light_seats'
check "no profile is on a Claude model or any model outside the three Gemini 4 models" '! grep -rlE "\"model\": \"anthropic/[^\"]*\"" "$out/agents" | grep -q . && for f in "$out"/agents/*/profile.json; do case "$(jq -r .model "$f")" in gemini-4-hydrogen|gemini-4-neon|gemini-4-carbon) ;; *) echo "$f"; exit 1;; esac; done'
check "a pin the model takes carries over unchanged (medium stays medium on Gemini 4), and none is invented" 'effort_is planner high && effort_is architecture-reviewer high && effort_is code-reviewer high && effort_is ux-auditor high && effort_is dispatch-auditor medium && effort_is toolchain-engineer medium && effort_is vercel-perf-optimizer medium && effort_is react-ui-builder "" && effort_is test-writer ""'
check "every profile's effort is one its Gemini 4 model accepts" 'for f in "$out"/agents/*/profile.json; do e=$(jq -r ".effort // empty" "$f"); [ -n "$e" ] || continue; m=$(jq -r .model "$f"); case "$m:$e" in gemini-4-hydrogen:low|gemini-4-hydrogen:medium|gemini-4-hydrogen:high|gemini-4-hydrogen:xhigh|gemini-4-neon:low|gemini-4-neon:medium|gemini-4-neon:high|gemini-4-neon:xhigh|gemini-4-carbon:low|gemini-4-carbon:medium|gemini-4-carbon:high) ;; *) echo "$f: $m/$e"; exit 1;; esac; done'
build_lines=$(fxb "$sandbox/lines" 2>&1 | grep "effort '" || true; rm -rf "$sandbox/lines")
check "Gemini 4 accepts every current seat effort pin without rounding" '[ -z "$build_lines" ]' "$build_lines"
ro='["read_file","grep_files","glob_files","shell","web_fetch","web_search","skill","capability_search","mcp_select_tool","read_tool_result"]'
check "a review-only seat gets a tool list with no write_file, edit_file or subagent, and a builder every tool but subagent and ask_user_question" 'for s in code-reviewer architecture-reviewer ux-auditor visual-reviewer accessibility-reviewer; do jq -e --argjson ro "$ro" ".tools == \$ro" "$out/agents/$s/profile.json" >/dev/null || { echo "$s"; exit 1; }; done; jq -e ".tools == [\"*\",\"!subagent\",\"!ask_user_question\"]" "$out/agents/react-ui-builder/profile.json" >/dev/null && jq -e ".tools == [\"*\",\"!subagent\",\"!ask_user_question\"]" "$out/agents/test-writer/profile.json" >/dev/null && ! jq -r ".tools[]" "$out/agents/code-reviewer/profile.json" | grep -qE "write_file|edit_file|subagent|install_skill"'
fx_ro=$(for f in "$out"/agents/*/profile.json; do jq -e ".tools[0] == \"read_file\"" "$f" >/dev/null && basename "$(dirname "$f")"; done | sort | tr "\n" " ")
bash "$build" "$sandbox/codex-ro" >/dev/null 2>&1
codex_ro=$(grep -l "^sandbox_mode" "$sandbox"/codex-ro/roles/*.toml | xargs -n1 basename | sed "s/\.toml\$//" | sort | tr "\n" " ")
check "the read-only seats are the ones the Codex build gives a read-only sandbox" '[ -n "$fx_ro" ] && case " $fx_ro" in *" code-reviewer "*) ;; *) false;; esac && [ "$fx_ro" = "$codex_ro" ]' "fx [$fx_ro] codex [$codex_ro]"
check "a review-only seat is also told in its prompt not to write, since shell stays" 'grep -q "reports and does not edit: write no file" "$out/agents/code-reviewer/prompt.md" && ! grep -q "reports and does not edit: write no file" "$out/agents/react-ui-builder/prompt.md"'
check "a prompt starts with the build mark and names a seat's own rules" 'for f in "$out"/agents/*/prompt.md; do [ "$(sed -n 1p "$f")" = "<!-- kru-codex-build -->" ] || exit 1; done; grep -q "adversarial code reviewer" "$out/agents/code-reviewer/prompt.md"'
roster_rows=$(awk '/^## Model tiers$/ {on=1; next} on && /^## / {exit} on' "$out/kru/ROSTER.md" | grep '^| ' | grep -v '^| seat kind ')
check "the built ROSTER.md has one model row per seat kind and says the effort is the profile's" '[ "$(printf "%s\n" "$roster_rows" | grep -c .)" -eq 4 ] && grep -q "carries over as \`effort\` of its agent profile" "$out/kru/ROSTER.md"' "$roster_rows"
model_re='claude-(opus|sonnet|haiku|fable)|\b(Opus|Sonnet|Haiku|Fable)\b'
grep -rEq "$model_re" "$out"; scan=$?
check "no Claude model name is anywhere in the build" '[ "$scan" -eq 1 ]' "grep exit $scan"

# the rules a hook keeps elsewhere, as far as a sentence keeps them
sec="$out/AGENTS.section.md"
check "the instruction section opens and closes on its marker lines and carries the lead-first rule" '[ "$(sed -n 1p "$sec")" = "<!-- kru-codex-build:start -->" ] && [ "$(tail -n 1 "$sec")" = "<!-- kru-codex-build:end -->" ] && grep -q "load \`\$kru:lead\`" "$sec" && grep -q "\`subagent\` tool" "$sec" && grep -q "Not kept in fx" "$sec"'

# the check fails on each thing it guards, and says which
edit() { sed "$1" "$2" > "$sandbox/x" && cp "$sandbox/x" "$2"; }
mutate() { # <label> <text the check must print> <edit, run inside a copy of the built tree>
  rm -rf "$sandbox/leak"; cp -R "$out" "$sandbox/leak"
  (cd "$sandbox/leak" && eval "$3")
  msg=$(fxb --check "$sandbox/leak" 2>&1); c=$?
  report "$1" "$([ "$c" -ne 0 ] && printf '%s' "$msg" | grep -qF -- "$2" && echo true || echo false)" "exit $c, wanted [$2] in: $msg"
}
mutate "a plugin-root variable left in a skill fails the check" "CLAUDE_PLUGIN_ROOT left" 'printf "%s\n" "run \${CLAUDE_PLUGIN_ROOT}/x" >> skills/kru-lead/SKILL.md'
mutate "a Claude tool name left in a skill fails the check" 'Claude Code tool name `Bash` left' 'printf "%s\n" "then use the \`Bash\` tool" >> skills/kru-lead/SKILL.md'
mutate "a Claude tool name left in a seat prompt fails the check" 'Claude Code tool name `Agent` left' 'printf "%s\n" "start it with \`Agent\`" >> agents/code-reviewer/prompt.md'
mutate "a Claude model name left in a skill fails the check" "Claude model name 'claude-opus' left" 'printf "%s\n" "pin claude-opus-5-5" >> skills/kru-lead/SKILL.md'
mutate "a subagent_type left fails the check" "skills/kru-lead/SKILL.md: subagent_type left" 'printf "%s\n" "set subagent_type to x" >> skills/kru-lead/SKILL.md'
mutate "a skill whose name is not kru:<folder> fails the check" "skills/kru-lead: name is ['name: lead'], not kru:lead" 'edit "s/^name: kru:lead\$/name: lead/" skills/kru-lead/SKILL.md'
mutate "a description that is not one quoted line fails the check" "skills/kru-lead: description is not one quoted line" 'edit "s/^description: \"/description: /" skills/kru-lead/SKILL.md'
mutate "a manual-only skill with no notice fails the check" "skills/kru-reflect: the manual-only notice does not match the source" 'edit "s/Manual only: run it only when the user calls \$kru:reflect by name, never on your own. //" skills/kru-reflect/SKILL.md'
mutate "a skill dropped from the build fails the check" "skills differ from the source: ['kru-lead']" 'rm -rf skills/kru-lead'
mutate "a profile that is not JSON fails the check" "agents/code-reviewer/profile.json: does not parse as JSON" 'printf "%s\n" "{ not json" > agents/code-reviewer/profile.json'
mutate "a profile with a permission mode fails the check" "key fx would ignore or refuse: ['permission_mode']" 'jq ". + {permission_mode: \"full-access\"}" agents/code-reviewer/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/code-reviewer/profile.json'
mutate "a profile pinned off the model table fails the check" "agents/code-reviewer/profile.json: model 'gemini-4-carbon' / effort 'high' is not the table's" 'jq ".model = \"gemini-4-carbon\"" agents/code-reviewer/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/code-reviewer/profile.json'
mutate "a profile on a model outside Gemini 4 fails the check" "agents/code-reviewer/profile.json: model 'zz/unlisted' is not one of the allowed Gemini 4 models" 'jq ".model = \"zz/unlisted\"" agents/code-reviewer/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/code-reviewer/profile.json'
mutate "a profile with an effort its model rejects fails the check" "effort 'minimal' is not one gemini-4-neon accepts (low, medium, high, xhigh)" 'jq ".effort = \"minimal\"" agents/code-reviewer/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/code-reviewer/profile.json'
mutate "a reviewer that can write fails the check" "agents/code-reviewer/profile.json: tools" 'jq ".tools += [\"write_file\"]" agents/code-reviewer/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/code-reviewer/profile.json'
mutate "a builder that can dispatch fails the check" "agents/react-ui-builder/profile.json: tools" 'jq "del(.tools)" agents/react-ui-builder/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/react-ui-builder/profile.json'
mutate "a profile with no description fails the check" "agents/code-reviewer/profile.json: needs a description" 'jq ".description = \"\"" agents/code-reviewer/profile.json > "$sandbox/x" && cp "$sandbox/x" agents/code-reviewer/profile.json'
mutate "a profile folder missing fails the check" "profiles differ from the seats: ['test-writer']" 'rm -rf agents/test-writer'
mutate "a prompt without the build mark fails the check" "agents/planner/prompt.md: missing, or without the build's first line" 'edit "1d" agents/planner/prompt.md'
mutate "an instruction section that lost its end marker fails the check" "AGENTS.section.md: missing, or not between its two marker lines" 'edit "\$d" AGENTS.section.md'
mutate "a ROSTER.md model row moved off its Gemini 4 model fails the check" "ROSTER.md: model section is not the one MODEL_TABLE gives" 'edit "s#^\(| Planning and architecture review | .*\)gemini-4-neon#\1gemini-4-carbon#" kru/ROSTER.md'
mutate "a plugin-root path that resolves in the source but not in the build fails the check" "<plugin-root>/README.md exists in the source but not in the build" 'printf "%s\n" "see <plugin-root>/README.md" >> skills/kru-lead/SKILL.md'
msg=$(fxb --check "$sandbox/other" 2>&1); c=$?
check "--check of a folder that is not there exits 1 and names it" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "$sandbox/other"' "exit $c [$msg]"
bash "$build" "$sandbox/codex-tree" >/dev/null 2>&1
msg=$(fxb --check "$sandbox/codex-tree" 2>&1); c=$?
check "--check of a Codex tree is refused as not an fx tree" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "is not an fx tree"' "exit $c [$msg]"
msg=$(bash "$build" --check "$out" 2>&1); c=$?
check "the Codex --check refuses an fx tree" '[ "$c" -eq 1 ]' "exit $c [$msg]"

# a seat in no kind of the model table fails the fx build too
src="$sandbox/src"; mkdir -p "$src"
git -C "$root" ls-files -z | tar -C "$root" --null -T - -cf - | tar -C "$src" -xf -
sed 's/^name: stripe-specialist$/name: zz-new-seat/' "$root/agents/stripe-specialist.md" > "$src/agents/zz-new-seat.md"
msg=$(bash "$src/scripts/build-codex.sh" --target fx "$sandbox/unlisted" 2>&1); c=$?
check "a new seat missing from the model table fails the fx build" '[ "$c" -ne 0 ] && printf "%s" "$msg" | grep -q "agents/zz-new-seat.md is in no seat kind" && [ ! -e "$sandbox/unlisted" ]' "$msg"
rm -f "$src/agents/zz-new-seat.md"
# a seat whose name fx would refuse fails the build and says so
sed 's/^name: stripe-specialist$/name: Zz.New/' "$root/agents/stripe-specialist.md" > "$src/agents/Zz.New.md"
sed -i 's/"zapier-specialist", "zig-developer",/"zapier-specialist", "zig-developer", "Zz.New",/' "$src/scripts/build-codex.sh"
msg=$(bash "$src/scripts/build-codex.sh" --target fx "$sandbox/badname" 2>&1); c=$?
check "a seat name outside fx's profile names fails the fx build and says so" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "is not a profile name fx takes"' "exit $c [$msg]"
rm -rf "$src"

# the install
home="$sandbox/home"
mkdir -p "$home/.fx/skills/my-own" "$home/.fx/agents/mine"
printf -- '---\nname: my-own\ndescription: "x"\n---\n' > "$home/.fx/skills/my-own/SKILL.md"
printf '{"description": "mine"}\n' > "$home/.fx/agents/mine/profile.json"
printf '# my rules\nkeep me\n' > "$home/.fx/AGENTS.md"
nseats=$(ls "$root/agents" | wc -l | tr -d ' ')
msg=$(fxb --install "$home" 2>&1)
fxh="$home/.fx"
check "install puts every skill under .fx/skills and every seat under .fx/agents" '[ "$(ls -d "$fxh"/skills/kru-* | wc -l | tr -d " ")" = "$want" ] && [ "$(ls "$fxh/agents" | wc -l | tr -d " ")" = "$(( $(ls "$root/agents" | wc -l) + 1 ))" ]'
check "install leaves a skill and a profile it did not write alone" '[ -f "$fxh/skills/my-own/SKILL.md" ] && [ -f "$fxh/agents/mine/profile.json" ]'
check "install puts the support files in .fx/kru and resolves the plugin root to that path" '[ -f "$fxh/kru/references/routing.md" ] && grep -q "$fxh/kru/references/routing.md" "$fxh/skills/kru-lead/SKILL.md" && ! grep -rq "<plugin-root>" "$fxh/skills" "$fxh/agents" "$fxh/AGENTS.md"'
check "install adds the kru section to AGENTS.md and keeps the rest of the file" 'head -2 "$fxh/AGENTS.md" | grep -q "^# my rules$" && grep -q "^keep me$" "$fxh/AGENTS.md" && [ "$(grep -c "kru-codex-build:start" "$fxh/AGENTS.md")" = 1 ] && grep -q "$fxh/kru" "$fxh/AGENTS.md"'
check "install names what it wrote" 'printf "%s" "$msg" | grep -q "installed kru .* for fx" && printf "%s" "$msg" | grep -qE "profiles  $nseats( |\$)"' "$msg"
check "install leaves no staging folder behind" '[ ! -e "$fxh/.kru-stage" ] && [ -z "$(ls -A "$fxh" | grep -v "^\(skills\|agents\|kru\|AGENTS.md\)$")" ]' "$(ls -A "$fxh")"
cp -R "$fxh" "$sandbox/home-first"
fxb --install "$home" >/dev/null 2>&1
check "a second install changes nothing, AGENTS.md included" 'diff -r "$sandbox/home-first" "$fxh" >/dev/null' "$(diff -rq "$sandbox/home-first" "$fxh" 2>&1 | head -3)"
# the up-to-date fast path: a sentinel in the support folder, which every install replaces whole,
# survives an install that had nothing to do and is gone after --force
printf 'x' > "$fxh/kru/.sentinel"
msg=$(fxb --install "$home" 2>&1); c=$?
check "a second fx install at the same version writes nothing and says so" '[ "$c" -eq 0 ] && [ -f "$fxh/kru/.sentinel" ] && printf "%s" "$msg" | grep -q "already installed"' "exit $c [$msg]"
fxb --install "$home" --force >/dev/null 2>&1; c=$?
check "--force builds an fx install over a tree at the same version" '[ "$c" -eq 0 ] && [ ! -e "$fxh/kru/.sentinel" ]' "exit $c"
printf 'x' > "$fxh/kru/.sentinel"
rm -rf "$fxh/skills/kru-lead"
fxb --install "$home" >/dev/null 2>&1
check "an fx install with a skill folder missing builds and puts it back" '[ -f "$fxh/skills/kru-lead/SKILL.md" ] && [ ! -e "$fxh/kru/.sentinel" ]'
printf 'x' > "$fxh/kru/.sentinel"
edit '/kru-codex-build:start/,/kru-codex-build:end/d' "$fxh/AGENTS.md"
fxb --install "$home" >/dev/null 2>&1
check "an fx install with the AGENTS.md section gone builds and puts it back" 'grep -q "kru-codex-build:start" "$fxh/AGENTS.md" && [ ! -e "$fxh/kru/.sentinel" ]'
# stale, owned things go; the user's stay
mkdir -p "$fxh/skills/kru-gone" "$fxh/agents/gone-seat"
printf -- '---\nname: kru:gone\ndescription: "x"\n---\n' > "$fxh/skills/kru-gone/SKILL.md"
printf '<!-- kru-codex-build -->\n\nold\n' > "$fxh/agents/gone-seat/prompt.md"; printf '{"description":"x"}\n' > "$fxh/agents/gone-seat/profile.json"
fxb --install "$home" >/dev/null 2>&1
check "an install removes a skill and a profile it wrote that the source no longer has, and no other" '[ ! -e "$fxh/skills/kru-gone" ] && [ ! -e "$fxh/agents/gone-seat" ] && [ -d "$fxh/skills/my-own" ] && [ -d "$fxh/agents/mine" ]'
# a foreign folder in the way stops the install with nothing written
ihome="$sandbox/ihome"; mkdir -p "$ihome/.fx/agents/code-reviewer" "$ihome/.fx/skills/kru-lead"
printf '{"description": "mine"}\n' > "$ihome/.fx/agents/code-reviewer/profile.json"
printf -- '---\nname: lead\ndescription: "mine"\n---\n' > "$ihome/.fx/skills/kru-lead/SKILL.md"
cp -R "$ihome" "$sandbox/ihome-before"
msg=$(fxb --install "$ihome" 2>&1); c=$?
check "install over a foreign profile and skill folder exits 1 and names both" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -qF "$ihome/.fx/agents/code-reviewer" && printf "%s" "$msg" | grep -qF "$ihome/.fx/skills/kru-lead"' "exit $c [$msg]"
check "a refused install writes nothing" 'diff -r "$sandbox/ihome-before" "$ihome" >/dev/null' "$(diff -rq "$sandbox/ihome-before" "$ihome" 2>&1 | head -3)"
# the section markers in an existing AGENTS.md are held to a start line then an end line
bhome="$sandbox/bhome"; mkdir -p "$bhome/.fx"; printf 'a\n<!-- kru-codex-build:end -->\nb\n' > "$bhome/.fx/AGENTS.md"
msg=$(fxb --install "$bhome" 2>&1); c=$?
check "an AGENTS.md with a lone end marker stops the install with a message" '[ "$c" -eq 1 ] && printf "%s" "$msg" | grep -q "section markers are not a start line followed by an end line"' "exit $c [$msg]"
check "that refusal comes before any write: no skills, profiles or support folder, and the file as it was" '[ ! -e "$bhome/.fx/skills" ] && [ ! -e "$bhome/.fx/agents" ] && [ ! -e "$bhome/.fx/kru" ] && [ ! -e "$bhome/.fx/.kru-stage" ] && [ "$(cat "$bhome/.fx/AGENTS.md")" = "$(printf "a\n<!-- kru-codex-build:end -->\nb")" ]' "$(ls -A "$bhome/.fx")"

# --fx-home installs directly into $FX_HOME without appending /.fx and leaves auth files untouched
fxdir="$sandbox/custom-fx-home"
mkdir -p "$fxdir"
printf '{"access_token":"keep"}\n' > "$fxdir/google-auth.json"
msg=$(fxb --fx-home "$fxdir" 2>&1)
check "--fx-home installs directly into the given folder without appending .fx and preserves google-auth.json" '[ ! -e "$fxdir/.fx" ] && [ -f "$fxdir/google-auth.json" ] && [ "$(ls -d "$fxdir"/skills/kru-* | wc -l | tr -d " ")" = "$want" ] && [ -f "$fxdir/agents/code-reviewer/profile.json" ] && grep -q "$fxdir/kru/references/routing.md" "$fxdir/skills/kru-lead/SKILL.md" && printf "%s" "$msg" | grep -q "FX_HOME set to $fxdir"' "$msg"

# exit codes: 64 for a bad --target, usage names the fx flags
bash "$build" --target nope "$sandbox/t" >/dev/null 2>&1; c=$?
check "a --target that is not fx or codex exits 64" '[ "$c" -eq 64 ]' "exit $c"
bash "$build" --target >/dev/null 2>&1; c=$?
check "--target with no value exits 64" '[ "$c" -eq 64 ]' "exit $c"
check "--help names the fx target" 'bash "$build" --help | grep -q -- "--target fx"'

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
