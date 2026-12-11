# agy target look-back — filed, not fixed

From the reflect over origin/main..HEAD. Full write-ups: /tmp/lookback-shell.md, /tmp/lookback-tests.md.

Product calls / version-dependent:
- `scripts/build-codex.sh` AGY_MATCHERS and `hooks/agy-adapter.sh` tool map: Antigravity 1.5.3 reads files with `view_file` and searches with `grep_search`; the build targets 1.5.27 names (`read_file`, `grep_files`). Decide the supported version, or map both.
- Typed skill names (no `$kru:` prefix) are never recorded by `record-prompt`, so a lead loaded by typing it stays invisible to the gate.
- `log-return` is not wired on agy: the audit ledger never clears and each dispatch re-nudges with the whole ledger.
- `claim()` in build-codex.sh dies with "pick an empty directory" when `--install` meets a tree from `agy plugin install`; advice doesn't fit.
- The 24,000-byte cap counts 2 bytes higher than Antigravity does (counts the blank line after the frontmatter).

Test gaps (scripts/build-agy.test.sh, hooks/agy-adapter.test.sh):
- No test sends `continuationActive:true`, so the `stop_hook_active` mapping can be deleted green.
- Build tests run with `2>&1`, so warnings moving back to stdout would pass.
- Record-read wiring has only a positive case; no case shows a `read_file` of another file leaves the gate shut.
- Matcher test pins strings and the count of 11, not which hook sits under which event.
- Byte-vs-character cap boundary uses ASCII bodies only.
- Unconfirmed: the "Antigravity's own transcript" fixture may not be parseable by the gate scan, so it can't go red.
- `edit_file`, `replace_file_content`, `write_to_file`, `notebook_edit`, alternate arg keys and the `workspacePaths` fallback are untested.
- Expected values copied from live source data; an `antigravity` binary on PATH changes results; `sed -i` and `tar --null` are GNU-only.
