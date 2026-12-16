#!/bin/bash
# Skill body size: a body over 24,000 bytes fails naming the skill and its size;
# the frontmatter does not count toward the limit; a body at exactly the limit passes.
# A body that can't be measured (no frontmatter, unclosed, CRLF, empty) fails naming the skill,
# the limit is in bytes not characters, and a root with no skills fails.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
check="$here/check-skill-size.sh"
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
mkdir -p "$sandbox/skills/small" "$sandbox/skills/edge" "$sandbox/skills/huge" "$sandbox/skills/fm"

fixture() { # dir, body bytes, frontmatter filler bytes
  { printf -- '---\nname: %s\ndescription: %s\n---\n' "$1" "$(head -c "$3" /dev/zero | tr '\0' x)"
    head -c "$2" /dev/zero | tr '\0' y; } > "$sandbox/skills/$1/SKILL.md"
}
fixture small 100 5
fixture edge 24000 5
fixture fm 100 30000
fixture huge 24001 5

rc=0
out=$(SKILL_SIZE_ROOT="$sandbox" bash "$check" 2>&1) || rc=$?
[ "$rc" -ne 0 ] || { echo "FAIL: an oversized body should exit nonzero"; echo "$out"; exit 1; }
echo "$out" | grep -qF 'huge is 24001' || { echo "FAIL: expected the skill name and size"; echo "$out"; exit 1; }
for ok in small edge fm; do
  ! echo "$out" | grep -qF "$ok is" || { echo "FAIL: $ok should pass"; echo "$out"; exit 1; }
done

rm -r "$sandbox/skills/huge"
SKILL_SIZE_ROOT="$sandbox" bash "$check" >/dev/null 2>&1 || { echo "FAIL: all bodies within the limit should pass"; exit 1; }

expect_fail() { # case name, text the output must contain; the case is the only skill under its own root
  local rc=0 out
  out=$(SKILL_SIZE_ROOT="$sandbox/$1" bash "$check" 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || { echo "FAIL: $1 should exit nonzero"; echo "$out"; exit 1; }
  echo "$out" | grep -qF "$2" || { echo "FAIL: $1 should report '$2'"; echo "$out"; exit 1; }
}
lone() { # case name; writes stdin to its SKILL.md
  mkdir -p "$sandbox/$1/skills/$1"
  cat > "$sandbox/$1/skills/$1/SKILL.md"
}

printf 'no frontmatter here\nbody\n' | lone nofm
expect_fail nofm 'nofm'
printf -- '---\nname: unclosed\nbody\n' | lone unclosed
expect_fail unclosed 'unclosed'
printf -- '---\r\nname: crlf\r\n---\r\nbody\r\n' | lone crlf
expect_fail crlf 'crlf'
printf -- '---\nname: emptybody\n---\n' | lone emptybody
expect_fail emptybody 'emptybody'
{ printf -- '---\nname: multibyte\n---\n'; for _ in $(seq 12001); do printf '\303\251'; done; } | lone multibyte
expect_fail multibyte 'multibyte is 24002'
mkdir -p "$sandbox/emptyroot/skills"
expect_fail emptyroot 'no skills'
echo "check-skill-size.test: PASS"
