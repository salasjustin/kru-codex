#!/bin/bash
# Antigravity loads at most 24,000 bytes of a skill body and drops the rest with no message.
# Body = the file minus its YAML frontmatter.
# SKILL_SIZE_ROOT points at a directory holding skills/*/SKILL.md (tests use a fixture).
set -u
root=${SKILL_SIZE_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}
limit=24000
bad=0
checked=0
# prints the closing fence's line number; exit 2: first line isn't ---, 3: CRLF fence, 4: no closing ---
fence='NR == 1 { if ($0 == "---\r") { st = 3; exit } if ($0 != "---") { st = 2; exit } next }
  $0 == "---" { closed = 1; print NR; exit }
  END { if (st) exit st; if (NR == 0) exit 2; if (!closed) exit 4 }'
for f in "$root"/skills/*/SKILL.md; do
  [ -f "$f" ] || continue
  checked=$((checked + 1))
  name=$(basename "$(dirname "$f")")
  end=$(awk "$fence" "$f")
  st=$?
  case $st in
    # tail, not awk print: print would add a newline the file's last line may lack
    0) size=$(tail -n +"$((end + 1))" "$f" | wc -c | tr -d '[:space:]') ;;
    2) echo "skill body not measured: $name has no frontmatter (first line is not ---)"; bad=1; continue ;;
    3) echo "skill body not measured: $name has CRLF line endings (convert to LF)"; bad=1; continue ;;
    4) echo "skill body not measured: $name frontmatter has no closing --- line"; bad=1; continue ;;
    *) echo "skill body not measured: $name (awk exited $st)"; bad=1; continue ;;
  esac
  if [ "$size" -eq 0 ]; then
    echo "skill body empty: $name has nothing after its frontmatter"
    bad=1
  elif [ "$size" -gt "$limit" ]; then
    echo "skill body over $limit bytes: $name is $size (move reference material to its references/)"
    bad=1
  fi
done
if [ "$checked" -eq 0 ]; then
  echo "no skills found: nothing matches $root/skills/*/SKILL.md (check SKILL_SIZE_ROOT)"
  bad=1
fi
exit $bad
