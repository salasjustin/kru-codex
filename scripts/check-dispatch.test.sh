#!/bin/bash
# table tests for check-dispatch.sh: the exit code a caller reads (0 the gate would not
# refuse, 2 refused, 3 the check could not run), which stream carries what, and that a
# pre-check leaves nothing in the store. run: bash scripts/check-dispatch.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
root=$(dirname "$here")
script="$here/check-dispatch.sh"

# a home of its own, so a stray write to the real store shows up as a failure here
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
mkdir -p "$sandbox/home" "$sandbox/plain" "$sandbox/repo"

# the /plugin options reach the gate through the store helper, so a developer's own
# would switch it in every case below; a case that wants one passes it in envs
strip=(-u KRU_HOME -u KRU_PROJECT -u KRU_PROJECT_STORE -u KRU_STORE_URL -u KRU_STORE_REPO -u KRU_NO_GATE -u CLAUDE_PLUGIN_ROOT)
for var in $(compgen -e | grep '^CLAUDE_PLUGIN_OPTION_'); do strip+=(-u "$var"); done

pass=0 fail=0
out=""; err=""; code=0
envs=()
run() { # payload, optional plugin-root argument; envs holds extra VAR=value pairs
  local payload=$1 arg=${2-}
  local -a cmd=(bash "$script")
  [ -n "$arg" ] && cmd+=("$arg")
  out=$(printf '%s' "$payload" |
    env "${strip[@]}" HOME="$sandbox/home" ${envs[@]+"${envs[@]}"} \
      "${cmd[@]}" 2> "$sandbox/err")
  code=$?
  err=$(cat "$sandbox/err")
  envs=()
}

ok() { # "true" when the case held, name, wanted (optional)
  if [ "$1" = true ]; then pass=$((pass + 1)); else
    fail=$((fail + 1))
    printf 'FAIL: %s (exit %s)\n  wanted: %s\n  out: %s\n  err: %s\n' "$2" "$code" "${3:-see the case}" "$out" "$err"; fi
}

brief() { # seat, prompt
  jq -nc --arg s "$1" --arg p "$2" --arg c "$sandbox/repo" \
    '{session_id:"test", cwd:$c, tool_input:{subagent_type:$s, prompt:$p, description:"t"}}'
}

# a brief the scans have nothing to say about: anchors by name, no hedge, and the
# learnings channel and report path, which the gate would otherwise add, already in it
clean="Make SiteHeader stick: it positions its nav absolutely, so the nav leaves the flow on scroll. Use the layout token's top offset. Journal preferences to inbox.md. Report: write your return to reports/header.md"

case_is() { # name, want code, payload, needle in stderr (optional), plugin root (optional)
  local name=$1 want=$2 payload=$3 needle=${4:-} arg=${5-}
  run "$payload" "$arg"
  local good=true
  [ "$code" -eq "$want" ] || good=false
  # stdout is the gate's updatedInput, which a pre-check has nothing to apply it to
  [ -z "$out" ] || good=false
  [ -n "$needle" ] && ! printf '%s' "$err" | grep -qF "$needle" && good=false
  [ "$want" -eq 0 ] && [ -n "$err" ] && good=false
  ok "$good" "$name" "exit $want, stderr containing '${needle:-(anything)}', empty stdout"
}

# a scratch plugin root: the real store helper beside a gate the case writes
mkroot() { # name, gate script body; prints the root
  local d="$sandbox/root-$1"
  mkdir -p "$d/agents" "$d/scripts" "$d/hooks"
  cp "$root/scripts/kru-store.sh" "$d/scripts/kru-store.sh"
  printf '#!/bin/bash\n%s\n' "$2" > "$d/hooks/check-handoff.sh"
  printf '%s' "$d"
}

ui=react-ui-builder

case_is "a clean brief passes with both streams empty" 0 "$(brief $ui "$clean")"
case_is "a brief the gate only adds to still passes" 0 \
  "$(brief $ui "Make SiteHeader stick: its nav is positioned absolutely, so it leaves the flow on scroll.")"
case_is "a coordinate is refused with the gate's own reason" 2 \
  "$(brief $ui "Fix the sticky header in src/components/Header.tsx:42. inbox.md")" \
  "coordinates instead of named anchors"
case_is "a hedged term is refused" 2 \
  "$(brief $ui "The nav drops on scroll, which may mean the header is absolute. Fix it. inbox.md")" \
  "hedged term"
case_is "a planner brief with no brief.md is refused" 2 \
  "$(brief planner "Plan the header work and publish the tickets. inbox.md")" \
  "planner brief names no brief.md"
case_is "a seat the plugin does not ship is nothing to check" 0 \
  "$(brief not-a-seat "Fix the header in src/components/Header.tsx:42.")"

case_is "a payload that is not JSON stops the check" 3 'not json at all' "not valid JSON"
case_is "an empty payload stops the check" 3 '' "no payload on stdin"
case_is "a payload with no tool_input stops the check" 3 '{"session_id":"test"}' "subagent_type"
case_is "a payload with no seat stops the check" 3 \
  '{"tool_input":{"prompt":"Make SiteHeader stick. inbox.md"}}' "subagent_type"
case_is "a payload with no brief stops the check" 3 \
  '{"tool_input":{"subagent_type":"react-ui-builder"}}' "no .tool_input.prompt"
# without a cwd it can enter, the gate skips its scans of the repo's own files
case_is "a payload with no cwd stops the check" 3 \
  "$(brief $ui "$clean" | jq -c 'del(.cwd)')" "no .cwd"
case_is "a payload whose cwd does not exist stops the check" 3 \
  "$(brief $ui "$clean" | jq -c --arg c "$sandbox/missing" '.cwd = $c')" "no .cwd"
case_is "a tool_input that is not an object stops the check" 3 \
  '{"tool_input":"react-ui-builder"}' "subagent_type"
case_is "a root that holds no plugin stops the check" 3 "$(brief $ui "$clean")" \
  "not a kru plugin root" "$sandbox/plain"

# the gate reads KRU_NO_GATE as "allow everything", so the brief went unchecked: a 0
# there would tell a caller the gate had passed a brief it never read
envs=(KRU_NO_GATE=1)
case_is "a disabled gate stops the check instead of passing" 3 "$(brief $ui "$clean")" "KRU_NO_GATE"
# the /plugin switch reaches the gate as KRU_NO_GATE through scripts/kru-store.sh
envs=(CLAUDE_PLUGIN_OPTION_KRU_NO_GATE=true)
case_is "a gate switched off in /plugin stops the check instead of passing" 3 "$(brief $ui "$clean")" \
  "CLAUDE_PLUGIN_OPTION_KRU_NO_GATE"

# the gate itself, or the helper it reads, is not there to run
case_is "a root with no readable gate stops the check" 3 "$(brief $ui "$clean")" \
  "no readable gate" "$(r=$(mkroot nogate 'exit 0'); rm "$r/hooks/check-handoff.sh"; printf '%s' "$r")"
case_is "a root with no readable store helper stops the check" 3 "$(brief $ui "$clean")" \
  "no readable store helper" "$(r=$(mkroot nostore 'exit 0'); rm "$r/scripts/kru-store.sh"; printf '%s' "$r")"
# the stub roots below fail the same way if the scratch root itself is broken, so a
# gate that passes shows the root is sound
case_is "a scratch root whose gate allows the brief passes" 0 "$(brief $ui "$clean")" "" \
  "$(mkroot allows 'cat >/dev/null; exit 0')"
case_is "a gate that times out stops the check" 3 "$(brief $ui "$clean")" "within 10 seconds" \
  "$(mkroot timeout 'cat >/dev/null; exit 124')"
case_is "a gate that exits any other status stops the check, quoting its stderr" 3 "$(brief $ui "$clean")" \
  "the gate exited 7: boom" "$(mkroot crash 'cat >/dev/null; echo boom >&2; exit 7')"
case_is "a gate that exits 1 with no output stops the check" 3 "$(brief $ui "$clean")" \
  "the gate exited 1: no output" "$(mkroot silent 'cat >/dev/null; exit 1')"
# bash exits 2 on a syntax error, the same status as a refusal: only the gate's own
# line makes a 2, so a gate that stopped parsing never reads as a verdict on the brief
case_is "a gate that exits 2 without its refusal line stops the check" 3 "$(brief $ui "$clean")" \
  "exited 2 without a refusal line" \
  "$(mkroot broken 'cat >/dev/null; echo "check-handoff.sh: line 9: syntax error" >&2; exit 2')"
# bash quotes the offending line, so a syntax error on the gate's own refusal line
# carries that text: it is a refusal only where it starts a line, not where bash quotes it
case_is "a gate whose syntax error quotes the refusal line stops the check" 3 "$(brief $ui "$clean")" \
  "exited 2 without a refusal line" \
  "$(mkroot quoted 'cat >/dev/null; echo "check-handoff.sh: line 9: syntax error near \`kru handoff gate refused the dispatch to x\`" >&2; exit 2')"
case_is "a gate that warns before its refusal line still refuses" 2 "$(brief $ui "$clean")" \
  "kru handoff gate refused the dispatch to $ui" \
  "$(mkroot warns 'cat >/dev/null; echo "warning: no learnings channel" >&2; echo "kru handoff gate refused the dispatch to '"$ui"' — stub." >&2; exit 2')"
case_is "a gate that exits 2 with its refusal line refuses" 2 "$(brief $ui "$clean")" \
  "kru handoff gate refused the dispatch to $ui" \
  "$(mkroot refuses 'cat >/dev/null; echo "kru handoff gate refused the dispatch to '"$ui"' — stub." >&2; exit 2')"

# a valid root argument is the one the gate runs from
seen="$sandbox/root-arg-seen"
argroot=$(mkroot arg "cat >/dev/null; printf '%s' \"\$1\" > '$seen'; exit 0")
case_is "an explicit plugin root is handed to the gate" 0 "$(brief $ui "$clean")" "" "$argroot"
good=true
[ "$(cat "$seen" 2>/dev/null)" = "$argroot" ] || good=false
ok "$good" "the gate's first argument is that root" "$argroot in $seen"

# without jq the gate cannot read a brief, and that is no pass. the payload is built
# before PATH narrows, since brief itself needs jq
mkdir -p "$sandbox/bin"
for tool in bash dirname mktemp cat rm timeout; do ln -sf "$(command -v $tool)" "$sandbox/bin/$tool"; done
nojq_payload=$(brief $ui "$clean")
envs=(PATH="$sandbox/bin")
case_is "a PATH with no jq stops the check" 3 "$nojq_payload" "jq is not on PATH"

# a refusal logs to the refusal log and the session ledger on a real dispatch; a check
# that logged would count one brief twice and push older lines out of the refusal log's
# cap. the direct gate run is the positive control: it does write both under the same
# payload, so the absence checks below prove the check's scratch store, not a gate that
# logs nothing
refusal=$(brief $ui "Fix the sticky header in src/components/Header.tsx:42. inbox.md")
hook_err=$(printf '%s' "$refusal" |
  env "${strip[@]}" HOME="$sandbox/home" KRU_HOME="$sandbox/hook" \
    bash "$root/hooks/check-handoff.sh" "$root" 2>&1 > /dev/null)
good=true
[ -s "$sandbox/hook/refusals.jsonl" ] || good=false
[ -s "$sandbox/hook/audit/test.jsonl" ] || good=false
ok "$good" "the gate run directly logs the refusal and the session ledger" \
  "non-empty refusals.jsonl and audit/test.jsonl under $sandbox/hook"

run "$refusal"
good=true
[ "$code" -eq 2 ] || good=false
[ -e "$sandbox/home/.kru" ] && good=false
ok "$good" "a refusal writes nothing under the default store root" "exit 2, no $sandbox/home/.kru"

envs=(KRU_HOME="$sandbox/caller")
run "$refusal"
good=true
[ "$code" -eq 2 ] || good=false
[ -e "$sandbox/caller/refusals.jsonl" ] && good=false
[ -e "$sandbox/caller/audit" ] && good=false
ok "$good" "a caller's own KRU_HOME is not written to either" "exit 2, nothing under $sandbox/caller"

# a passing brief can still trip the gate's shadow scans, which log on its exit-0 path
shadowed=$(brief $ui "$clean The fix is to set position sticky.")
printf '%s' "$shadowed" |
  env "${strip[@]}" HOME="$sandbox/home" KRU_HOME="$sandbox/hook-shadow" \
    bash "$root/hooks/check-handoff.sh" "$root" > /dev/null 2>&1
good=true
grep -q '"shadow":true' "$sandbox/hook-shadow/refusals.jsonl" 2>/dev/null || good=false
ok "$good" "the gate run directly logs a shadow hit for a passing brief" \
  "a shadow:true line in $sandbox/hook-shadow/refusals.jsonl"

envs=(KRU_HOME="$sandbox/caller-shadow")
case_is "a brief that trips a shadow scan still passes" 0 "$shadowed"
good=true
[ -e "$sandbox/caller-shadow" ] && good=false
ok "$good" "a shadow hit writes nothing to the caller's KRU_HOME" "no $sandbox/caller-shadow"

# the reason a seat reads is the gate's text, not this script's paraphrase
run "$refusal"
good=true
[ "$err" = "$hook_err" ] || good=false
ok "$good" "the refusal line matches the gate's own, word for word"

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
