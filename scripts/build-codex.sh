#!/bin/bash
# builds the Codex plugin from this tree, generated each time and never committed.
#   Codex roles inherit the OpenAI GPT session and target Codex 0.180.0 (Multi-Agent v2).
#   build-codex.sh <out-dir>                 the plugin tree: manifest, skills, role files, hooks
#   build-codex.sh --no-hooks <out-dir>      same tree without hooks/ or hook-only agents/ (for hooks-free staging)
#   build-codex.sh --root <path> <out-dir>   resolve <plugin-root> directly to <path> instead of leaving it symbolic
#   build-codex.sh --install <codex-home>    the same tree into <codex-home>/plugins/cache/kru/kru/local,
#                                            and the role files into <codex-home>/agents. accepts --no-hooks and
#                                            --force; an install matching this version, hook mode and current roles
#                                            writes nothing and exits 0
#   build-codex.sh --check <dir>             scan a built tree: manifest, skill names, role TOML, hooks (unless
#                                            built with --no-hooks), leftover Claude Code names, plugin-root paths
#   build-codex.sh --live-check <dir>        verify a built tree against the installed Codex CLI (`codex app-server`)
#   build-codex.sh --verify                  build standard and --no-hooks trees into temp dirs, check both (and
#                                            run --live-check when `codex` is on PATH or CODEX_BIN is set), remove
#   build-codex.sh --help                    this text, on stdout
# exit: 0 done · 1 failed: a broken source tree, an output path it won't replace, a role file it
# didn't write in the way, --check problems, a missing or old python3 · 64 bad flags or arguments.
# needs bash and python3 3.11+ (tomllib). the same input builds the same bytes. a build goes into a
# temp sibling and moves into place whole, so a failed run leaves the previous tree as it was and a
# rerun replaces the tree it made and nothing else. every mapping is explained, with the Codex source
# line it rests on, in codex/PORTING.md.
set -u
repo=$(cd "$(dirname "$0")/.." && pwd)
python3 -c 'import sys; sys.exit(sys.version_info < (3, 11))' 2>/dev/null || {
  echo "build-codex: needs python3 3.11 or newer (for tomllib); found: $(python3 --version 2>&1 || echo none)" >&2
  exit 1
}
KRU_REPO=$repo exec python3 - "$@" <<'PY'
import json, os, re, select, shutil, subprocess, sys, tempfile, time, tomllib
from pathlib import Path
from urllib.parse import urlsplit

REPO = Path(os.environ["KRU_REPO"])
MARKER = ".kru-codex-build"          # a tree this script made; the only kind it replaces
ROLE_MARK = "# kru-codex-build"      # first line of a role file this script made
PLUGIN_ID = ("kru", "kru")           # plugin@marketplace, the key config.toml lists it under
ROOT_TOKEN = "<plugin-root>"         # stands for the plugin directory until an install knows it

# ---------------------------------------------------------------------------------------------
# the rewrite rules: every Claude Code name that becomes a Codex one, in one place. the build
# applies them and --check reads the same tables, so a name added to the repo with no rule here
# fails verify instead of shipping.
# ---------------------------------------------------------------------------------------------

# a backticked tool name, as the model sees it. Codex 0.180.0 Multi-Agent v2 tool names:
# exec_command (shell), apply_patch (edits), spawn_agent / followup_task / send_message /
# wait_agent / interrupt_agent / list_agents (sub-agents), explorer (built-in read-only role),
# update_plan (the worklist), request_user_input (user questions), web_search (web search).
# Codex has no read, grep or fetch tool, so those go through the shell.
TOOL_NAMES = {
    "Agent": "`spawn_agent`",
    "Bash": "`exec_command`",
    "Edit": "`apply_patch`",
    "Write": "`apply_patch`",
    "Read": "READ",                  # becomes the verb: "`Read` the file" -> "read the file"
    "Grep": "`rg`",
    "Glob": "`rg --files`",
    "WebFetch": "`curl`",
    "WebSearch": "`web_search`",
    "AskUserQuestion": "`request_user_input`",
    "SendMessage": "`followup_task`",
    "TaskCreate": "`update_plan`",
    "TaskUpdate": "`update_plan`",
    "TaskList": "`update_plan`",
    "TaskGet": "`update_plan`",
    "TodoWrite": "`update_plan`",
    "TaskOutput": "`wait_agent`",
    "TaskStop": "`interrupt_agent`",
    "Explore": "`explorer`",
}
# names with no Codex counterpart a rule could name; --check fails when one is left behind
CLAUDE_ONLY = set(TOOL_NAMES) | {"Skill", "NotebookEdit", "ToolSearch", "Task"}
# skills about other platforms use these words as their own vocabulary (Cloudflare's `Agent` and
# `Workflow` classes), so the tool-name rules skip them
OWN_VOCABULARY = ("skills/workers-best-practices/", "skills/agents-sdk/", "skills/cloudflare/",
                  "skills/durable-objects/", "skills/nextjs-on-cloudflare/")
# Codex mentions a skill as $name, and a plugin's skills carry the plugin name as a prefix
SLASH_SKILL = (re.compile(r"(?<![\w/.:$-])/kru:([a-z][a-z0-9-]*)"), r"$kru:\1")
SKILL_TOOL = (re.compile(r"`Skill`( tool| call)?"), "`$skill` mention")
FIELD_NAMES = [("subagent_type", "agent_type")]
# targeted Codex-native rewords. every pair must match in its source file or the build stops, so an
# upstream edit that moves a passage is caught during sync instead of shipping Claude wording.
REWORDS = {
    "ROSTER.md": [
        ("It delegates to the specialists below and to built-in agents (`Explore`, `Plan`) and skills (the built-in code-review skill),",
         "It delegates to the specialists below and to Codex built-in roles (`explorer`, `worker`) and `codex review`,"),
        ("Built-ins: `Explore` (codebase mapping), `Plan` (architecture).",
         "Built-ins: `explorer` (read-only codebase mapping), `worker` (bounded execution)."),
    ],
    "skills/lead/SKILL.md": [
        ("The lead never runs the bundled Claude Code `design` skill (designer loads), mockups, or a design step.",
         "The lead never runs mockups or a design step (designer loads)."),
        ("It binds you too, and your stack is Claude Code itself. Subagent dispatch and context isolation,\nworktrees, model selection, skill invocation, parallel tool calls",
         "It binds you too, and your stack is Codex itself. Multi-Agent v2 dispatch (`spawn_agent` with\n`agent_type`, `task_name` and `fork_turns`, `followup_task`, `send_message`, `wait_agent`,\n`interrupt_agent`, `list_agents`), built-in `explorer` sweeps, live worklists (`update_plan`),\n`apply_patch`, `exec_command`, `request_user_input`, OpenAI GPT session inheritance, and\n`$kru:<skill>` invocation"),
        ("Keep a running worklist in the task tools (`TaskCreate` ·\n`TaskUpdate`, or `TodoWrite` where those are off).",
         "Keep a running worklist with `update_plan`. Use `spawn_agent` with `agent_type: \"explorer\"`\nfor read-only codebase sweeps, `followup_task` to continue an idle seat, `send_message` to\nsteer a running one, `wait_agent` to collect results, `interrupt_agent` to stop one, and\n`list_agents` to inspect active seats."),
        ("A repo that has run **`skills/setup/SKILL.md`** carries its **answers** in `.agents/rules/kru.md` (imported by `.claude/CLAUDE.md` and pointed to from `AGENTS.md`; older repos carry them directly in `.claude/CLAUDE.md`) — already in your context before you loaded this skill, written in the repo's own voice and stamped with the plugin version they came from.",
         "Codex auto-loads `AGENTS.md` and `.agents/skills/` inside a repo, but does not auto-load `.agents/rules/*.md` or `.claude/CLAUDE.md`, and sessions rooted outside a repo do not auto-load its docs. Before planning, editing, or dispatching, read the target repo's `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`), root `AGENTS.md` and `CLAUDE.md` (if present), the nearest nested `AGENTS.md`/`CLAUDE.md` in any touched app or package, and check `.agents/skills/` (or legacy `.claude/skills/`) for project skills; pass relevant repo doc and skill paths in every subagent brief (`spawn_agent`)."),
    ],
    "skills/lead/references/dispatch-brief.md": [
        ("A rule restated from a file the seat already loads — its prompt's shared blocks, a CLAUDE.md, a skill it carries — is that paraphrase: cut it and leave the pointer.",
         "A rule restated from a file the seat loads or a doc path the brief points at — its prompt's shared blocks, a repo doc or skill path, a skill it carries — is that paraphrase: cut it and leave the pointer."),
        ("every rule an always-loaded CLAUDE.md carries — the working repo's, or the user's own `~/.claude/CLAUDE.md`: its machine budget, its comment standard, its dependency policy, whatever it states). Point at it or say nothing — and a CLAUDE.md section, repo or user, loads into every seat on its own, so there saying nothing is the whole move.",
         "every rule a repo instruction file carries — `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`), root/nested `AGENTS.md`/`CLAUDE.md`, or user-level rules: its machine budget, its comment standard, its dependency policy, whatever it states). Point at the file path. A seat starts with the root `AGENTS.md` and the `.agents/skills/` names of the repo the session is rooted in; subagents do not auto-load `.agents/rules/kru.md`, `.claude/`, a `CLAUDE.md`, a nested `AGENTS.md`, or any file of a repo the session sits outside, so pass those repo doc and skill paths in every brief instead of leaving them implicit or paraphrasing their text."),
        ("`hooks/check-handoff.sh` carries that channel into every team-seat brief, so your dispatch arrives with it and your seven items stay seven.",
         "kru's hooks hand that channel to every team seat, so your seven items stay seven."),
        ("the plugin's hooks log every seat dispatch to a session ledger,",
         "the plugin's hooks log every seat dispatch whose brief they can read to a session ledger,"),
        ("The mechanical halves — a coordinate, a verbatim or re-typed always-loaded rule, a hedge on a term, `planner`'s `brief.md` — are `hooks/check-handoff.sh`'s: it refuses the dispatch, its reason names the clause, and you fix the brief and dispatch again.",
         "The mechanical halves — a coordinate, a verbatim or re-typed always-loaded rule, a hedge on a term, `planner`'s `brief.md` — are yours to check too: Codex usually encrypts `message` before a hook sees it. Where the text is readable, `hooks/check-handoff.sh` refuses the dispatch, its reason names the clause, and you fix the brief and dispatch again."),
        ("Two it supplies rather than refuses when a brief lacks them: item 7's report path and the learnings channel. The reading halves no grep runs are yours:",
         "Two reach the seat without you when a brief lacks them: item 7's report path and the learnings channel. The checks:"),
        ("1. **Coordinates** — the hook's (item 2). A refusal on one is a coordinate you asserted; re-anchor it to its symbol,",
         "1. **Coordinates** (item 2). Reread the draft for each `file:line`: one you asserted gets re-anchored to its symbol,"),
    ],
    "skills/lead/references/grill-and-plan.md": [
        ("(`hooks/check-handoff.sh` refuses a `planner` brief that names no `brief.md`)",
         "(its brief names that file's path)"),
    ],
    "skills/setup/SKILL.md": [
        ("holds the store grants at user scope (`additionalDirectories`, `Read`/`Edit`, the Bash `rm` rule)",
         "holds the store grant in Codex's `config.toml` (`writable_roots`)"),
        ("A seat's source chain names an MCP server or a plugin, and both are enabled **per project** — so a repo\nthat never enabled one leaves that seat holding the tool names and none of the tools. Run\n`claude mcp list` and `claude plugin list`, diff against what the step-1 seats reach for\n(**`${CLAUDE_PLUGIN_ROOT}/SOURCES.md`**), and wire the gap.\n\n**Scope is the server's blast radius, not habit.** A server encoding a fact about *this* project —\nSentry, Stripe, an auth provider, a queue — is project-scoped: `claude mcp add --scope local`, and\n`claude plugin enable --scope project` (`--scope local` in a shared repo, so it stays out of the\ncommit). The cache is one shared copy, so a per-project entry costs a line of JSON rather than disk.\nUser scope is for a server genuinely reached from every engagement, and that set stays small — today\n`kru`, `context7`, `typescript-lsp`, `chrome-devtools`. **Count the footprint before promoting one**:\na config byte-identical across twenty repos is the duplication the project rule prevents, not an\ninstance of it, and a server sitting in one repo's list out of twenty is a project fact wearing a\nuser-scope coat.\n\n**The lead's board is user-scoped too.** The task tools it tracks work in ship off on newer models,\nand their one switch is `CLAUDE_CODE_ENABLE_TODO_TOOLS=1` in `~/.claude/settings.json` → `env`. Check\n`env`; unset, hand the user the line `${CLAUDE_PLUGIN_ROOT}/hooks/check-task-tools.sh` prints — it\nlands on their next restart.",
         "A seat's source chain names an MCP server or a plugin, so a workspace or Codex home that never wired\none leaves that seat holding the tool names and none of the tools. Run `codex mcp list` and inspect\n`config.toml` (`[mcp_servers]` and `[plugins]`), diff against what the step-1 seats reach for\n(**`${CLAUDE_PLUGIN_ROOT}/SOURCES.md`**), and wire the gap out-of-repo in workspace or user Codex\nconfig (`codex mcp add` / `config.toml`) — never commit plugins or local settings into the repo\n(`${CLAUDE_PLUGIN_ROOT}/skills/setup/references/layout.md`).\n\n**Scope is the server's blast radius, not habit.** Keep project-specific servers (Sentry, Stripe, an\nauth provider, a queue) scoped to the workspace config handling that project rather than global\n`~/.codex/config.toml`. Keep shared user-level servers small — today `context7`, `typescript-lsp`,\n`chrome-devtools`."),
    ],
    "skills/setup/references/grants.md": [
        ("In `~/.claude/settings.json`:\n\nThe rows spell the default root; substitute what `home` printed when it differs.\n\n| grant | covers |\n|---|---|\n| `\"additionalDirectories\": [\"~/.kru\"]` | reads outside the working dir; under `acceptEdits` it also auto-approves `mkdir`/`touch`/`rm`/`mv`/`cp` there |\n| `Read(~/.kru/**)` · `Edit(~/.kru/**)` (covers Write too) | a todo appended, a defect file written, a brief rewritten |\n| `Bash(rm <home>/.kru/management/*/issues/*)` | the deletion the contract *mandates* — the defect file a landed fix closes (`skills/lead/references/reconcile.md`) |\n\nThree things decide whether those last rules ever fire:\n\n- **A Bash rule matches the command text, not the file it resolves to.** `planner` and\n  `dispatch-auditor` carry no `Write` tool, so every store write of theirs is a shell command — and\n  the rule has to be written in the form the seat actually types. Expand `<home>`: `~` in a Bash rule\n  matches a literal tilde, and a seat writing an absolute path walks straight past it.\n- **A grant against a path the files left silently covers nothing.** `TRACKER.md` carries why the\n  resolver's path and no other, and `${CLAUDE_PLUGIN_ROOT}/references/store.md` carries the\n  surfaces that move it.\n- **A cloud session reads none of this.** User settings stay on the machine, so on that surface the\n  same grants go in the repo's own `.claude/settings.json` — and the project half needs none of\n  them, because the resolver puts it inside the clone, where the working-dir grant already reaches.\n  With a store repo set (below), the project half lives under the home on the vm too, so the grants\n  cover it there.",
         "In `config.toml` in `~/.codex`, or in\n`CODEX_HOME` when that is set:\n\n```toml\n[sandbox_workspace_write]\nwritable_roots = [\"<what home printed>\"]\n```\n\nWithout it, the `workspace-write` sandbox can read the store but can't save to it, so a todo, a brief or\na defect file stops at an approval or fails. Create the folder first if it's missing: on Linux, Codex\nskips a root that doesn't exist. When the table is already there, add the path to its list. It applies\nfrom the next session; `codex --add-dir <path>` grants the same for one session. Four limits:\n\n- **A named permissions profile ignores this table.** When the session uses one, add\n  `\"<what home printed>\" = true` under `[permissions.<name>.workspace_roots]` instead. A built-in such as\n  `:workspace` can't be edited: make a profile with `extends = \":workspace\"`, add the path there and set\n  `default_permissions` to its name.\n- **A store kept in git still asks before a commit.** Codex keeps `.git` read-only inside a writable\n  root, so files save there and the commit runs outside the sandbox.\n- **A grant against a path the files left silently covers nothing.** `TRACKER.md` carries why the\n  resolver's path and no other, and `${CLAUDE_PLUGIN_ROOT}/references/store.md` carries the\n  surfaces that move it.\n- **A cloud session reads none of this.** `config.toml` stays on the machine."),
        ("either the plugin's *Store repo* option\n(`claude plugin configure kru`) or `~/.claude/settings.json` → `env` carries it, so both ends sync\none store. Check both. Unset in both and the user runs cloud sessions: offer it. On a yes, add\n`\"KRU_STORE_REPO\": \"<owner>/<store-repo>\"` to that `env`",
         "the `KRU_STORE_REPO` environment variable in your shell or runtime config carries it, so both ends sync\none store. If `KRU_STORE_REPO` is unset and the user runs cloud sessions: offer it. On a yes, export\n`KRU_STORE_REPO=\"<owner>/<store-repo>\"` in your shell or runtime config"),
        ("a `CLAUDE.md` line would be the cache bar",
         "a sheet line would be the cache bar"),
    ],
    "skills/reflect/SKILL.md": [
        ("4. **Dispatch in waves, parallel inside a wave.** Every seat in a wave goes out in a single message; the next wave waits.",
         "4. **Dispatch in waves, parallel inside a wave.** Spawn every seat in a wave in one turn via `spawn_agent` (`agent_type`, `task_name`, `message`, `fork_turns: \"none\"`) and collect returns with `wait_agent` (use `followup_task` if a seat omits its `Look-back:` line); the next wave waits."),
        ("This binds however reflect is invoked: a `claude -p` caller has only the last message, as `.result`.",
         "This binds however reflect is invoked: a headless `codex exec` caller has only the last message."),
    ],
    "SOURCES.md": [
        ("| **Orchestration / harness mechanics** (the `lead` skill's own stack: subagent dispatch + context isolation, worktrees, the task tools (`TaskCreate` · `TodoWrite`), `SendMessage`/resume semantics, model tiers, plugin-root resolution, skill invocation, parallel tool calls, hooks/permissions) → **`lead`** | **`claude-code-guide`** (built-in agent) → the **Claude Code + Agent SDK docs** (`code.claude.com/docs`; hooks at `code.claude.com/docs/en/hooks`) → the **`claude-api` skill** for model ids/pricing/tool-use/caching → **`writing-for-agents`** for any document handed to an agent | The one seat whose stack isn't a framework: everything the lead *does* is harness behavior, so *official sources first* binds it like any builder. Reach for this before asserting a harness fact (what a subagent can spawn, what `SendMessage` reuses, what a worktree isolates, what `${CLAUDE_PLUGIN_ROOT}` resolves to on web) and before a **model-tier choice** in a dispatch — \"cheap for mechanical checks, capable for judgment\" is a routing decision with prices behind it, and `claude-api` holds the current ids and rates. `claude-code-guide` is a built-in, same category as `Explore`/`Plan`: **check for a running or recent one and continue it via `SendMessage`** rather than spawning a second. A gate that needs judgment a grep can't hold reaches for the hooks reference's `type: \"prompt\"` (a fast model answers) or `type: \"agent\"` hook before any outside classifier, and starts on trial like any new scan, its verdicts logged before they refuse (`skills/roster/learn.md` → the refusal log). Why a row rather than cached prose in the skill: these docs move, and a cached mechanic goes stale silently while reading identical to a checked one — the failure the corollary above describes. A handoff brief is also an agent document, which is what puts `writing-for-agents` in this chain and not only in the row below. |",
         "| **Orchestration / harness mechanics** (the `lead` skill's own stack: Multi-Agent v2 dispatch (`spawn_agent`, `followup_task`, `send_message`, `wait_agent`, `interrupt_agent`, `list_agents`, `fork_turns`), built-in `explorer`/`worker` roles, `update_plan`, `apply_patch`, `exec_command`, `request_user_input`, OpenAI GPT session inheritance, plugin-root resolution, `$kru:<skill>` invocation, hooks/permissions) → **`lead`** | the **Codex docs** (`developers.openai.com/codex` — subagents, skills, hooks, config, auth) → **`codex features list` / `codex --help`** for installed runtime flags and capabilities → **`writing-for-agents`** for any document handed to an agent | The one seat whose stack isn't a framework: everything the lead *does* is harness behavior, so *official sources first* binds it like any builder. Reach for this before asserting a harness fact (what `spawn_agent` accepts, what `fork_turns` isolates, when to use `followup_task` vs `send_message`, how plugins, roles and hooks load, how OpenAI GPT session inheritance works). Why a row rather than cached prose in the skill: Codex's runtime moves, and a cached mechanic goes stale silently while reading identical to a checked one — the failure the corollary above describes. A handoff brief is also an agent document, which is what puts `writing-for-agents` in this chain and not only in the row below. |"),
    ],
}
# a Claude model name never reaches the output: ROSTER.md's model section is replaced
# (roster_models); elsewhere an id becomes "the session GPT model", and a model's display name
# (Opus, Sonnet, Haiku, Fable, with or without a version) becomes "a model"
CLAUDE_MODEL_ID = re.compile(r"claude-(opus|sonnet|haiku|fable)-[0-9][0-9.-]*")
CLAUDE_MODEL_NAME = re.compile(r"\b(?:Claude )?(?:Opus|Sonnet|Haiku|Fable)(?: [0-9]+(?:\.[0-9]+)*)?\b")
CLAUDE_MODEL_LEFT = re.compile(r"claude-(?:opus|sonnet|haiku|fable)|\b(?:Opus|Sonnet|Haiku|Fable)\b")
ROOT_NOTE_HOOKS = ("`<plugin-root>` below is the kru plugin directory: the one that holds `skills/`, "
                   "`references/` and `hooks/`.\n\n")
ROOT_NOTE_NO_HOOKS = ("`<plugin-root>` below is the kru plugin directory: the one that holds `skills/` "
                      "and `references/`.\n\n")
FORCE = False                         # --force: install builds even when the installed tree is current
NO_HOOKS = False                      # --no-hooks: omit hooks/ and hook-only agents/ from the plugin tree
EXPLICIT_ROOT = None                  # --root <path>: resolve <plugin-root> to <path> directly
REWORDS_USED = set()

# the Codex build's hooks, as (event, matcher, hook, script args, timeout in s). each runs through
# hooks/codex-adapter.sh, which reshapes the payload and calls the same script the Claude Code hook
# runs, or for an ADAPTER_HOOKS entry answers itself.
# not carried: check-task-tools (Codex has no task tools to switch on)
# Codex puts the namespace in front of a hook's tool name (`collaborationspawn_agent`), and a matcher
# of plain letters is an exact match; the `$` makes this one a pattern that fits either spelling
SPAWN = "spawn_agent$"
HOOKS = [
    ("SessionStart", "startup", "setup-nudge", [], 10),
    ("SessionStart", "startup|clear|resume|compact|fork", "lead-first", [], 10),
    ("SessionStart", None, "store-sync", ["start"], 60),
    ("UserPromptSubmit", None, "record-prompt", [], 10),
    ("PreToolUse", "*", "require-lead", [], 10),
    ("PreToolUse", SPAWN, "check-handoff", [], 10),
    ("PreToolUse", "apply_patch", "seat-edits", [], 10),
    ("PreToolUse", "Write|Edit|Bash", "brainstorm-guard", [], 10),
    ("PostToolUse", SPAWN, "log-dispatch", [], 10),
    ("PostToolUse", "Bash", "record-read", [], 10),
    ("SubagentStart", None, "seat-context", [], 10),
    ("SubagentStop", None, "log-return", [], 10),
    ("Stop", None, "nudge-audit", [], 10),
    ("Stop", None, "store-sync", ["stop"], 30),
]

# what the plugin carries beyond skills/ and hooks/: files skills point at, and the files hooks read
ROOT_DOCS = ["ROSTER.md", "SOURCES.md", "TRACKER.md", "PREFERENCES.md"]
COPY_DIRS = ["references", "scripts/asset"]
RUNTIME_SCRIPTS = ["scripts/kru-store.sh", "scripts/kru-merge-lines.sh"]
LEGAL = ["LICENSE", "NOTICE", "VERSION"]

# hooks the adapter answers itself, with no script of their own; its header says what each is for
ADAPTER_HOOKS = ("record-prompt", "record-read", "seat-context", "seat-edits")

# ---------------------------------------------------------------------------------------------

def die(msg):
    print(f"build-codex: {msg}", file=sys.stderr)
    sys.exit(1)

def split_fm(text, where):
    if not text.startswith("---\n"):
        die(f"{where}: no frontmatter")
    end = text.find("\n---\n", 4)
    if end < 0:
        die(f"{where}: frontmatter not closed")
    return text[4:end], text[end + 5:]

def parse_fm(fm):
    """top-level keys of a frontmatter block, as strings; block scalars and wrapped values joined."""
    out, key, val = {}, None, []
    def flush():
        if key is not None:
            first, rest = val[0], [v.strip() for v in val[1:] if v.strip()]
            if first in (">", "|", ">-", "|-", ">+", "|+"):
                out[key] = " ".join(rest)
            else:
                s = " ".join([first] + rest).strip()
                if len(s) >= 2 and s[0] == s[-1] and s[0] in "'\"":
                    s = json.loads(s) if s[0] == '"' else s[1:-1].replace("''", "'")
                out[key] = s
    for line in fm.split("\n"):
        m = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if m:
            flush(); key, val = m.group(1), [m.group(2).strip()]
        elif key is not None:
            val.append(line)
    flush()
    return out

def keep_keys(fm, keys):
    """a frontmatter block cut to the named top-level keys, each with its wrapped lines."""
    out, keep = [], False
    for line in fm.split("\n"):
        m = re.match(r"^([A-Za-z0-9_-]+):", line)
        if m:
            keep = m.group(1) in keys
        if keep:
            out.append(line)
    return "\n".join(out)

def one_line(s):
    return " ".join(s.split())

def rewrite_root(text, root):
    return text.replace("${CLAUDE_PLUGIN_ROOT}", root).replace("$CLAUDE_PLUGIN_ROOT", root)

# ROSTER.md's model section pins seats to Claude ids by Claude tier, which is not how this build picks
# a seat's model. the build swaps it, from its heading through the closing "Fable N is the premium
# tier" paragraph (any Fable version), for OpenAI GPT session inheritance guidance
# (roster_model_section). both anchors must be found, once each, in order and with no heading between
# them, or the build stops: an upstream edit that moves them would otherwise ship the Claude table
ROSTER_MODEL_START = "## Model tiers\n"
ROSTER_MODEL_END = "Fable N is the premium tier"
ROSTER_MODEL_END_RE = r"Fable [0-9]+(?:\.[0-9]+)* is the premium tier"

def roster_model_section():
    return (ROSTER_MODEL_START + "\nEvery seat inherits the OpenAI GPT model and reasoning effort "
            "of the Codex session. Use ChatGPT sign-in or an OpenAI API key. Dispatch by role "
            "without a model override.\n")

def roster_models(text):
    """ROSTER.md with its Claude model-pin section replaced by OpenAI GPT inheritance text."""
    starts = [m.start() for m in re.finditer(r"(?m)^" + re.escape(ROSTER_MODEL_START), text)]
    ends = [m.start() for m in re.finditer(r"(?m)^" + ROSTER_MODEL_END_RE, text)]
    if len(starts) != 1 or len(ends) != 1 or ends[0] < starts[0]:
        die(f"ROSTER.md: the model section needs one {ROSTER_MODEL_START.strip()!r} heading followed by one "
            f"paragraph starting {ROSTER_MODEL_END!r} (found {len(starts)} and {len(ends)}); "
            "update ROSTER_MODEL_START / ROSTER_MODEL_END_RE in scripts/build-codex.sh to match ROSTER.md")
    # the paragraph ends at the first blank line, which stays behind to keep the gap before the next heading
    blank = re.compile(r"\n[ \t]*\n").search(text, ends[0])
    start, end = starts[0], (blank.start() + 1 if blank else len(text))
    between = text[start + len(ROSTER_MODEL_START):ends[0]]
    if re.search(r"(?m)^#{1,6} ", between):
        die(f"ROSTER.md: a heading sits between {ROSTER_MODEL_START.strip()!r} and the paragraph starting "
            f"{ROSTER_MODEL_END!r}; the model section would swallow it. update ROSTER_MODEL_START / "
            "ROSTER_MODEL_END_RE in scripts/build-codex.sh to match ROSTER.md")
    return text[:start] + roster_model_section() + text[end:]

# source documents the build changes before the rules apply, by path
DOC_TRANSFORMS = {"ROSTER.md": roster_models}

def rewrite_models(text):
    text = CLAUDE_MODEL_ID.sub("the session GPT model", text)
    text = CLAUDE_MODEL_NAME.sub("a model", text)
    return re.sub(r"\b([Aa])n? a model\b", r"\1 model", text)

def root_note():
    return ROOT_NOTE_NO_HOOKS if NO_HOOKS else ROOT_NOTE_HOOKS

def rewrite(text, root, rel):
    """every rule, for a markdown file the model reads."""
    for old, new in REWORDS.get(rel, []):
        if old in text:
            text = text.replace(old, new)
            REWORDS_USED.add((rel, old))
    text = rewrite_models(rewrite_root(text, root))
    text = SLASH_SKILL[0].sub(SLASH_SKILL[1], text)
    if rel.startswith(OWN_VOCABULARY):
        return text
    text = SKILL_TOOL[0].sub(SKILL_TOOL[1], text)
    def tool(m):
        new = TOOL_NAMES[m.group(1)]
        if new != "READ":
            return new
        before = m.string[max(0, m.start() - 2):m.start()]
        start = m.start() == 0 or before.endswith(("\n", ". ", "- ", "* ", "| ", "> ", "# "))
        return "Read" if start else "read"
    text = re.sub(r"`(" + "|".join(TOOL_NAMES) + r")`", tool, text)
    for old, new in FIELD_NAMES:
        text = text.replace(old, new)
    return text

def is_text(path):
    try:
        path.read_text(encoding="utf-8"); return True
    except (UnicodeDecodeError, OSError):
        return False

def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")

def tracked(f):
    return not {"node_modules", ".DS_Store"} & set(f.parts)

def copy_file(src, dst, root, rel):
    dst.parent.mkdir(parents=True, exist_ok=True)
    if is_text(src):
        text = src.read_text(encoding="utf-8")
        if rel in DOC_TRANSFORMS:
            text = DOC_TRANSFORMS[rel](text)
        text = rewrite(text, root, rel) if src.suffix == ".md" else rewrite_root(text, root)
        if root == ROOT_TOKEN and src.suffix == ".md" and ROOT_TOKEN in text and "install dir" not in text:
            text = prepend_note(text, root_note())
        write(dst, text)
        shutil.copymode(src, dst)
    else:
        shutil.copy2(src, dst)

def prepend_note(text, note):
    """after a frontmatter block when there is one, else at the top."""
    if text.startswith("---\n"):
        end = text.find("\n---\n", 4)
        if end >= 0:
            cut = end + 5
            return text[:cut] + "\n" + note.rstrip("\n") + "\n" + text[cut:]
    return note + text

# ---- skills -----------------------------------------------------------------------------------

def build_skills(out, root):
    src_root = REPO / "skills"
    for sdir in sorted(p for p in src_root.iterdir() if p.is_dir()):
        skill = sdir / "SKILL.md"
        if not skill.is_file():
            die(f"{sdir.relative_to(REPO)}: no SKILL.md")
        if (sdir / "agents").exists():
            die(f"{sdir.relative_to(REPO)}: has an agents/ folder, where Codex keeps per-skill metadata; rename it")
        for f in sorted(sdir.rglob("*")):
            if not f.is_file() or not tracked(f):
                continue
            rel = f.relative_to(REPO).as_posix()
            if f == skill:
                continue
            copy_file(f, out / rel, root, rel)
        fm_text, body = split_fm(skill.read_text(encoding="utf-8"), skill.relative_to(REPO).as_posix())
        fm = parse_fm(fm_text)
        rel = skill.relative_to(REPO).as_posix()
        manual = fm.get("disable-model-invocation", "").lower() == "true"
        body = rewrite(body, root, rel)
        head = f"---\nname: {fm['name']}\ndescription: {json.dumps(rewrite_models(one_line(fm['description'])), ensure_ascii=False)}\n---\n"
        text = head + body
        if root == ROOT_TOKEN and ROOT_TOKEN in text and "install dir" not in text:
            text = prepend_note(text, root_note())
        write(out / rel, text)
        # a skill the Claude Code plugin keeps off the model's own initiative: Codex runs it only when
        # called as $name, through the per-skill policy file
        if manual:
            write(out / "skills" / sdir.name / "agents" / "openai.yaml",
                  "policy:\n  allow_implicit_invocation: false\n")

# ---- seats -> role files ------------------------------------------------------------------------

def toml_str(s):
    return json.dumps(s, ensure_ascii=False)

def toml_block(s):
    return "'''\n" + s + "\n'''" if "'''" not in s else toml_str(s)

def build_roles(out, root):
    count = 0
    for f in sorted((REPO / "agents").glob("*.md")):
        rel = f.relative_to(REPO).as_posix()
        fm_text, body = split_fm(f.read_text(encoding="utf-8"), rel)
        fm = parse_fm(fm_text)
        name, desc = fm["name"], rewrite_models(one_line(fm["description"]))
        if name != f.stem:
            die(f"{rel}: name {name!r} differs from the file name")
        body = rewrite(body, root, rel).strip("\n")
        if root == ROOT_TOKEN and ROOT_TOKEN in body:
            body = root_note().rstrip("\n") + "\n\n" + body
        lines = [ROLE_MARK, f"name = {toml_str(name)}", f"description = {toml_str(desc)}"]
        # the launcher owns OpenAI sign-in and the selected GPT model for the entire run
        lines.append(f"developer_instructions = {toml_block(body)}")
        write(out / "roles" / f"{name}.toml", "\n".join(lines) + "\n")
        # the Claude Code seat file stays where the hook scripts look for it: they read it for the
        # seat's existence, its tools line and its return-pass heading. Codex loads no agents/ folder
        # from a plugin, so nothing here reaches the model, and --no-hooks omits it completely
        if not NO_HOOKS:
            write(out / "agents" / f.name, "---\n" + keep_keys(fm_text, ("name", "description", "tools")) + "\n---\n" + body)
        count += 1
    return count

# ---- hooks ---------------------------------------------------------------------------------------

def hooks_json():
    events = {}
    for event, matcher, hook, args, timeout in HOOKS:
        cmd = " ".join(['bash "${PLUGIN_ROOT}/hooks/codex-adapter.sh"', event, hook] + args + ['"${PLUGIN_ROOT}"'])
        group = {"hooks": [{"type": "command", "command": cmd, "timeout": timeout}]}
        if matcher:
            group = {"matcher": matcher, **group}
        events.setdefault(event, []).append(group)
    return {"description": "kru's hooks, run through hooks/codex-adapter.sh", "hooks": events}

def build_hooks(out):
    (out / "hooks").mkdir(exist_ok=True)
    for f in sorted((REPO / "hooks").glob("*.sh")):
        if f.name.endswith(".test.sh"):
            continue
        shutil.copyfile(f, out / "hooks" / f.name)
        shutil.copymode(f, out / "hooks" / f.name)
    write(out / "hooks/hooks.json", json.dumps(hooks_json(), indent=2) + "\n")

# ---- the plugin ----------------------------------------------------------------------------------

def marker_fields(marker):
    """the marker's key=value lines as a dict; a line without = is ignored."""
    out = {}
    for line in Path(marker).read_text(encoding="utf-8").split("\n"):
        if "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out

def up_to_date(tree, root):
    """true when tree is a current OpenAI Codex build for this root and VERSION; rebuilds
    pre-migration trees even at the same version."""
    if FORCE:
        return False
    marker = Path(tree) / MARKER
    if not marker.is_file():
        return False
    fields = marker_fields(marker)
    if (fields.get("target") not in (None, "codex")
            or fields.get("provider") != "openai"
            or fields.get("hooks") != ("0" if NO_HOOKS else "1")
            or fields.get("root") != root):
        return False
    return fields.get("version") == (REPO / "VERSION").read_text(encoding="utf-8").strip()

def claim(out):
    """die unless out is absent, an empty directory, or a tree this script built."""
    if not out.exists():
        return
    if not out.is_dir():
        die(f"{out} is not a directory")
    if any(out.iterdir()) and not (out / MARKER).is_file():
        die(f"{out} exists and is not a tree this script built; pick an empty directory")

def build(out, root):
    out = Path(out)
    claim(out)
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = Path(tempfile.mkdtemp(prefix=f".{out.name}.", suffix=".kru-tmp", dir=out.parent))
    old = tmp.with_name(tmp.name + ".old")
    try:
        umask = os.umask(0); os.umask(umask)
        tmp.chmod(0o777 & ~umask)            # mkdtemp makes it 0700; out gets what mkdir would give it
        roles = build_tree(tmp, root)
        if out.exists():
            out.rename(old)
        tmp.rename(out)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        shutil.rmtree(old, ignore_errors=True)
    return roles

def build_tree(out, root):
    REWORDS_USED.clear()
    version = (REPO / "VERSION").read_text().strip()
    claude = json.loads((REPO / ".claude-plugin/plugin.json").read_text())
    manifest = {
        "name": "kru",
        "version": version,
        "description": claude["description"],
        "keywords": claude["keywords"],
        "skills": "./skills/",
        "interface": {"displayName": "kru", "shortDescription": claude["description"]},
    }
    if not NO_HOOKS:
        manifest["hooks"] = "./hooks/hooks.json"
    write(out / ".codex-plugin/plugin.json", json.dumps(manifest, indent=2) + "\n")
    build_skills(out, root)
    roles = build_roles(out, root)
    if not NO_HOOKS:
        build_hooks(out)
    for name in ROOT_DOCS:
        copy_file(REPO / name, out / name, root, name)
    for d in COPY_DIRS:
        for f in sorted((REPO / d).rglob("*")):
            if f.is_file() and tracked(f):
                rel = f.relative_to(REPO).as_posix()
                copy_file(f, out / rel, root, rel)
    for s in RUNTIME_SCRIPTS:
        copy_file(REPO / s, out / s, root, s)
    for name in LEGAL:
        shutil.copyfile(REPO / name, out / name)
    missing = [f"{rel}: {old.splitlines()[0]!r}" for rel, pairs in REWORDS.items()
               for old, _ in pairs if (rel, old) not in REWORDS_USED]
    if missing:
        die("unmatched REWORDS anchor(s) (update scripts/build-codex.sh to match source):\n  "
            + "\n  ".join(missing))
    hooks_flag = "0" if NO_HOOKS else "1"
    write(out / MARKER, f"root={root}\nversion={version}\nprovider=openai\nhooks={hooks_flag}\n")
    return roles

def wrote_role(path):
    try:
        return path.is_file() and path.read_text(encoding="utf-8").startswith(ROLE_MARK + "\n")
    except (OSError, UnicodeDecodeError):
        return False

# api.openai.com and the regional hosts under it (us.api.openai.com)
OPENAI_HOST = re.compile(r"(?:[a-z0-9-]+\.)*api\.openai\.com")

def endpoint_problem(url):
    """Why an openai_base_url is not an OpenAI endpoint, or None. A URL can carry credentials, so the
    answer holds its host and nothing else of it."""
    if not isinstance(url, str):
        return "is not a string"
    try:
        parts = urlsplit(url)
        _ = parts.port
    except ValueError:
        return "is not a URL with a host"
    # URL parsers disagree on where a backslash ends the host, so the host read here may not be the one called
    if "\\" in url or not parts.hostname:
        return "is not a URL with a host"
    host = json.dumps(parts.hostname)
    if not OPENAI_HOST.fullmatch(parts.hostname):
        return f"points at the host {host}"
    return None if parts.scheme == "https" else f"does not use https for the host {host}"

def check_codex_defaults(home):
    """Catch an old gateway home before installation. Run-time flags belong to the launcher."""
    path = home / "config.toml"
    if not path.is_file():
        return
    try:
        config = tomllib.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        die(f"cannot parse {path}. Fix its TOML, then install again.")
    def shown(value):
        return json.dumps(value) if isinstance(value, str) else "not a string"
    if "profile" in config:
        # Codex itself refuses to start on this key and names the same replacement
        profile = config["profile"]
        name = profile if isinstance(profile, str) and re.fullmatch(r"[A-Za-z0-9_-]+", profile) else "<name>"
        die(f"{path}: the top-level `profile` key is no longer supported by Codex. Remove `profile` from "
            f"config.toml and start Codex with `--profile {name}` instead, which reads {home / (name + '.config.toml')}.")
    problem = endpoint_problem(config["openai_base_url"]) if "openai_base_url" in config else None
    if problem:
        die(f"{path}: `openai_base_url` {problem}. Codex requires an OpenAI GPT session: remove the key, or set "
            "it to an https URL on api.openai.com or a regional host under it.")
    provider = config.get("model_provider", "openai")
    if provider != "openai":
        die(f"{path}: `model_provider` is {shown(provider)}. Codex requires an OpenAI GPT session: remove the key "
            "or set it to \"openai\".")
    model = config.get("model")
    if model is not None and (not isinstance(model, str) or not re.fullmatch(r"gpt-[a-zA-Z0-9._-]+", model)):
        die(f"{path}: `model` is {shown(model)}. Codex requires an OpenAI GPT session: remove the key or set it "
            "to a model whose name starts with gpt-.")

def install(home):
    home = Path(home).resolve()
    check_codex_defaults(home)
    plugin = home / "plugins" / "cache" / PLUGIN_ID[1] / PLUGIN_ID[0] / "local"
    agents = home / "agents"
    # every refusal before the first write: a role file in the way stops the install with the plugin
    # and the agents folder as they were
    want = [agents / f"{f.stem}.toml" for f in sorted((REPO / "agents").glob("*.md"))]
    taken = [t for t in want if t.exists() and not wrote_role(t)]
    if taken:
        die("these exist and are not role files this script wrote; move them aside:\n"
            + "\n".join(f"  {t}" for t in taken))
    # nothing to do when this home already holds a build of this version and provider, every role file
    # matches it byte for byte and no stale one is left over. anything else takes the full path, which
    # replaces a half-written install and removes the stale role files.
    stale = [p for p in sorted(agents.glob("*.toml")) if p not in want and wrote_role(p)] \
        if agents.is_dir() else []
    # an interrupted migration can leave old pins in an otherwise current home
    def matches_role(t):
        role = plugin / "roles" / t.name
        return t.is_file() and role.is_file() and t.read_bytes() == role.read_bytes()
    if not stale and up_to_date(plugin, str(plugin)) and all(matches_role(t) for t in want):
        print(f"kru {(REPO / 'VERSION').read_text().strip()} is already installed in {home}")
        print(f"  plugin  {plugin}")
        print(f"  roles   {len(want)} files in {agents}")
        print("Nothing was written. Pass --force to build it again, which a source change that keeps")
        print("the same version needs.")
        return
    roles = build(plugin, str(plugin))
    agents.mkdir(parents=True, exist_ok=True)
    fresh = {f.name for f in (plugin / "roles").glob("*.toml")}
    for old in agents.glob("*.toml"):
        if old.name not in fresh and wrote_role(old):
            old.unlink()
    for f in sorted((plugin / "roles").glob("*.toml")):
        shutil.copyfile(f, agents / f.name)
    print(f"installed kru {(REPO / 'VERSION').read_text().strip()}")
    print(f"  plugin  {plugin}")
    print(f"  roles   {roles} files in {agents}")
    print(f"config.toml is left as it is. To turn the plugin on, add to {home}/config.toml:")
    print(f'  [plugins."{PLUGIN_ID[0]}@{PLUGIN_ID[1]}"]')
    print("  enabled = true")
    print("Optional: Codex lists skills by name alone. To show what each one is for, so Codex can pick a")
    print("kru skill you did not name, add these too (about 6,000 more tokens in every session):")
    print("  [features]")
    print("  omit_skill_descriptions = false")
    print("  [skills]")
    print("  max_context_tokens = 10000")
    if NO_HOOKS:
        print("Installed hooks-free (--no-hooks): no hooks were written.")
    else:
        print("If this install changed the build, approve the hooks again in Codex: it stops running a")
        print("plugin's hooks when any of the plugin's files change.")

# ---- check ---------------------------------------------------------------------------------------

def check(out):
    out = Path(out)
    bad = []
    def fail(msg): bad.append(msg)
    marker = out / MARKER
    if not out.is_dir():
        die(f"{out} is not a directory")
    if not marker.is_file():
        die(f"{out} is not a tree this script built")
    fields = marker_fields(marker)
    if fields.get("target") not in (None, "codex"):
        die(f"{out} is not a Codex tree this script built")
    if fields.get("provider") != "openai":
        fail("expected an OpenAI Codex tree")
    hooks_flag = fields.get("hooks", "1")
    if hooks_flag not in ("0", "1"):
        fail(f"marker has invalid hooks value {hooks_flag!r}")
    has_hooks = hooks_flag == "1"
    root = fields.get("root", "")
    if not root:
        fail("marker has no root")
    try:
        man = json.loads((out / ".codex-plugin/plugin.json").read_text())
    except Exception as e:
        die(f"manifest does not parse: {e}")
    req_keys = ("name", "version", "skills", "hooks") if has_hooks else ("name", "version", "skills")
    for key in req_keys:
        if not man.get(key):
            fail(f"manifest has no {key}")
    path_keys = ("skills", "hooks") if has_hooks else ("skills",)
    for key in path_keys:
        p = man.get(key, "")
        if not p.startswith("./") or not (out / p[2:]).exists():
            fail(f"manifest {key} path {p!r} is not a ./ path to something in the tree")
    if not has_hooks:
        if "hooks" in man:
            fail("hooks-free build manifest must not set hooks")
        if (out / "hooks").exists():
            fail("hooks-free build must not contain hooks/")
        if (out / "agents").exists():
            fail("hooks-free build must not contain agents/")
    # skills: folder name = frontmatter name, name at most 64 characters, a description, and a policy
    # file exactly where the Claude Code skill keeps the model off it
    src_skills = {p.name: p for p in (REPO / "skills").iterdir() if p.is_dir()}
    built = {p.name: p for p in (out / "skills").iterdir() if p.is_dir()}
    if set(src_skills) != set(built):
        fail(f"skills differ from the source: {sorted(set(src_skills) ^ set(built))}")
    for name, d in sorted(built.items()):
        fm = parse_fm(split_fm((d / "SKILL.md").read_text(encoding="utf-8"), name)[0])
        if fm.get("name") != name:
            fail(f"skill folder {name}: frontmatter name is {fm.get('name')!r}")
        if len(fm.get("name", "")) > 64 or not fm.get("description"):
            fail(f"skill {name}: name over 64 characters or no description")
        src_fm = parse_fm(split_fm((src_skills[name] / "SKILL.md").read_text(encoding="utf-8"), name)[0]) if name in src_skills else {}
        manual = src_fm.get("disable-model-invocation", "").lower() == "true"
        policy = d / "agents" / "openai.yaml"
        if manual != policy.is_file():
            fail(f"skill {name}: implicit-use policy file does not match the source")
    # roles
    roles = sorted((out / "roles").glob("*.toml"))
    if len(roles) != len(list((REPO / "agents").glob("*.md"))):
        fail("role count differs from the seat count")
    for f in roles:
        try:
            t = tomllib.loads(f.read_text(encoding="utf-8"))
        except Exception as e:
            fail(f"{f.name}: does not parse as TOML: {e}"); continue
        if t.get("name") != f.stem or not t.get("description", "").strip() or not t.get("developer_instructions", "").strip():
            fail(f"{f.name}: needs name = file name, a description and developer_instructions")
        src = REPO / "agents" / f"{f.stem}.md"
        if not src.is_file():
            fail(f"{f.name}: no matching seat")
        for key in ("model", "model_provider", "model_reasoning_effort", "model_providers", "openai_base_url"):
            if key in t:
                fail(f"{f.name}: Codex roles must inherit {key}")
    roster = out / "ROSTER.md"
    if not roster.is_file():
        fail("ROSTER.md: missing")
    else:
        rtext = roster.read_text(encoding="utf-8")
        if roster_model_section() not in rtext:
            fail("ROSTER.md: expected OpenAI GPT session guidance")
        if "Built-ins: `explorer`" not in rtext:
            fail("ROSTER.md: expected Codex built-ins (`explorer`, `worker`)")
    sources = out / "SOURCES.md"
    if not sources.is_file():
        fail("SOURCES.md: missing")
    else:
        stext = sources.read_text(encoding="utf-8")
        if "developers.openai.com/codex" not in stext or "claude-code-guide" in stext:
            fail("SOURCES.md: expected Codex harness chain without claude-code-guide")
    for native_skill, must_have in (
        ("lead", ("your stack is Codex itself", "`followup_task`", "does not auto-load `.agents/rules/*.md` or `.claude/CLAUDE.md`",
                  "`.agents/rules/kru.md`", "root `AGENTS.md` and `CLAUDE.md`", "nested `AGENTS.md`/`CLAUDE.md`",
                  "check `.agents/skills/` (or legacy `.claude/skills/`) for project skills", "subagent brief")),
        ("setup", ("`codex mcp list`", "skills/setup/references/layout.md", "24,000-byte cap", "`.agents/rules/*`")),
        ("reflect", ("`spawn_agent`", "`wait_agent`", "`codex exec`")),
        ("text-fix", ("skills/comment-fix/SKILL.md", "skills/prose-fix/SKILL.md")),
    ):
        spath = out / "skills" / native_skill / "SKILL.md"
        if not spath.is_file():
            fail(f"skills/{native_skill}/SKILL.md: missing")
        else:
            stext = spath.read_text(encoding="utf-8")
            if "needs a Claude Code session" in stext:
                fail(f"skills/{native_skill}/SKILL.md: still stubbed for Claude Code")
            for needle in must_have:
                if needle not in stext:
                    fail(f"skills/{native_skill}/SKILL.md: missing Codex-native {needle}")
    dispatch_file = out / "skills/lead/references/dispatch-brief.md"
    if not dispatch_file.is_file():
        fail("skills/lead/references/dispatch-brief.md: missing")
    else:
        dtext = dispatch_file.read_text(encoding="utf-8")
        for needle in ("subagents do not auto-load", "repo doc and skill paths"):
            if needle not in dtext:
                fail(f"skills/lead/references/dispatch-brief.md: missing Codex-native {needle}")
    layout_file = out / "skills/setup/references/layout.md"
    if not layout_file.is_file():
        fail("skills/setup/references/layout.md: missing")
    else:
        lytext = layout_file.read_text(encoding="utf-8")
        for needle in (
            ".agents/rules/kru.md",
            ".agents/skills/",
            "@../AGENTS.md",
            ".codex/config.toml",
            "24,000 bytes",
        ):
            if needle not in lytext:
                fail(f"skills/setup/references/layout.md: missing layout rule {needle}")
    sheet_file = out / "skills/setup/sheet.md"
    if not sheet_file.is_file():
        fail("skills/setup/sheet.md: missing")
    else:
        shtext = sheet_file.read_text(encoding="utf-8")
        for needle in (
            "harness-neutral",
            "Read .agents/rules/kru.md for Kru seats, skills, MCPs, and verify gates.",
        ):
            if needle not in shtext:
                fail(f"skills/setup/sheet.md: missing setup sheet rule {needle}")
    grants_file = out / "skills/setup/references/grants.md"
    if not grants_file.is_file():
        fail("skills/setup/references/grants.md: missing")
    else:
        gtext = grants_file.read_text(encoding="utf-8")
        if "shell or runtime config" not in gtext:
            fail("skills/setup/references/grants.md: missing Codex KRU_STORE_REPO guidance")
        if "[sandbox_workspace_write]\nwritable_roots" not in gtext:
            fail("skills/setup/references/grants.md: missing the Codex store grant")
        if "additionalDirectories" in gtext or "Check both." in gtext or "to that `env`" in gtext:
            fail("skills/setup/references/grants.md: dangling Claude settings wording left")
    claude_cli_re = re.compile(r"\bclaude\s+(?:mcp|plugin)\b|\bCLAUDE_CODE_ENABLE_TODO_TOOLS\b")
    for sf in sorted((out / "skills/setup").rglob("*.md")) if (out / "skills/setup").is_dir() else []:
        m = claude_cli_re.search(sf.read_text(encoding="utf-8"))
        if m:
            fail(f"{sf.relative_to(out).as_posix()}: Claude-only CLI/switch {m.group(0)!r} left")
    # hooks: parses, and every command names an adapter hook or a script that is in the tree
    hook_count = 0
    if has_hooks:
        try:
            hj = json.loads((out / "hooks/hooks.json").read_text())
            for event, groups in hj["hooks"].items():
                for g in groups:
                    for h in g["hooks"]:
                        hook_count += 1
                        m = re.search(r"codex-adapter\.sh\" (\w+) ([\w-]+)", h["command"])
                        if not m or m.group(1) != event:
                            fail(f"hooks.json {event}: unreadable command {h['command']!r}")
                        elif m.group(2) not in ADAPTER_HOOKS and not (out / "hooks" / f"{m.group(2)}.sh").is_file():
                            fail(f"hooks.json {event}: no hooks/{m.group(2)}.sh in the tree")
        except Exception as e:
            fail(f"hooks.json: {e}")
    # leftovers, in what Codex or the model reads: skills, references, root docs, role files and the
    # manifests. hooks/ and scripts/ are programs run as they are, and agents/ is data they read
    scan = [out / ".codex-plugin/plugin.json"] + ([out / "hooks/hooks.json"] if has_hooks else []) + roles
    scan += [out / d for d in ROOT_DOCS]
    for base in ("skills", "references"):
        scan += [f for f in sorted((out / base).rglob("*")) if f.is_file()]
    ticked = re.compile(r"`(" + "|".join(sorted(CLAUDE_ONLY)) + r")`")
    for f in scan:
        if not is_text(f):
            continue
        rel = f.relative_to(out).as_posix()
        text = f.read_text(encoding="utf-8")
        if "CLAUDE_PLUGIN_ROOT" in text:
            fail(f"{rel}: CLAUDE_PLUGIN_ROOT left")
        if rel.startswith(OWN_VOCABULARY) or not (f.suffix in (".md", ".toml")):
            continue
        for m in ticked.finditer(text):
            fail(f"{rel}: Claude Code tool name `{m.group(1)}` left")
        if "subagent_type" in text:
            fail(f"{rel}: subagent_type left")
        for old, _ in REWORDS.get(rel, []):
            if old in text:
                fail(f"{rel}: a Claude-only passage is left: {old[:50]!r}")
    # no Claude model name anywhere in the tree, scripts and seat files included
    for f in sorted(out.rglob("*")):
        if f.is_file() and is_text(f):
            m = CLAUDE_MODEL_LEFT.search(f.read_text(encoding="utf-8"))
            if m:
                fail(f"{f.relative_to(out).as_posix()}: Claude model name {m.group(0)!r} left")
    # a path under the plugin root that resolves in the source resolves in the build
    if root:
        ref = re.compile(re.escape(root) + r"/([A-Za-z0-9_][A-Za-z0-9_./-]*)")
        for f in scan:
            if not is_text(f):
                continue
            for m in ref.finditer(f.read_text(encoding="utf-8")):
                path = m.group(1).rstrip(".")
                if not has_hooks and path.startswith("hooks/"):
                    continue
                if (REPO / path).exists() and not (out / path).exists():
                    fail(f"{f.relative_to(out).as_posix()}: {root}/{path} exists in the source but not in the build")
    if bad:
        print("\n".join(sorted(set(bad))))
        print(f"build-codex: {len(set(bad))} problem(s)")
        sys.exit(1)
    print(f"build-codex: ok ({len(built)} skills, {len(roles)} roles, {hook_count} hook commands)")

def find_codex():
    env_bin = os.environ.get("CODEX_BIN", "").strip()
    if env_bin:
        return env_bin if os.path.isfile(env_bin) and os.access(env_bin, os.X_OK) else None
    return shutil.which("codex")

def live_check(out, codex_bin=None):
    """verify a built plugin tree against the installed Codex CLI (`codex app-server`)."""
    out = Path(out).resolve()
    if not out.is_dir() or not (out / MARKER).is_file():
        die(f"{out} is not a tree this script built")
    codex = codex_bin or find_codex()
    if not codex:
        die("live-check requires `codex` on PATH (or CODEX_BIN)")
    ver_run = subprocess.run([codex, "--version"], capture_output=True, text=True, timeout=10)
    if ver_run.returncode != 0:
        detail = ver_run.stderr.strip() or ver_run.stdout.strip()
        die(f"codex --version failed (exit {ver_run.returncode}): {detail}")
    codex_ver = ver_run.stdout.strip()
    want_skills = len([p for p in (out / "skills").iterdir() if p.is_dir()])
    want_roles = len(list((out / "roles").glob("*.toml")))
    tmp = Path(tempfile.mkdtemp(prefix="kru-codex-live-"))
    try:
        plugin = tmp / "plugins" / "cache" / PLUGIN_ID[1] / PLUGIN_ID[0] / "local"
        plugin.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(out, plugin)
        agents = tmp / "agents"
        agents.mkdir(parents=True, exist_ok=True)
        for role in sorted((out / "roles").glob("*.toml")):
            shutil.copyfile(role, agents / role.name)
        write(tmp / "config.toml", f'[plugins."{PLUGIN_ID[0]}@{PLUGIN_ID[1]}"]\nenabled = true\n')
        env = os.environ.copy()
        env["CODEX_HOME"] = str(tmp)
        startup = subprocess.run(
            [codex, "app-server", "--strict-config", "--print-startup-config"],
            capture_output=True, text=True, env=env, timeout=20,
        )
        if startup.returncode != 0:
            detail = startup.stderr.strip() or startup.stdout.strip()
            die(f"codex app-server --strict-config failed (exit {startup.returncode}): {detail}")
        with tempfile.TemporaryFile() as err_file:
            proc = subprocess.Popen(
                [codex, "app-server", "--stdio"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err_file,
                bufsize=0, env=env,
            )
            seen = {}
            timed_out = False
            pipe_err = None
            try:
                payload = "".join(json.dumps(req) + "\n" for req in (
                    {"jsonrpc": "2.0", "id": 1, "method": "initialize",
                     "params": {"clientInfo": {"name": "kru-codex-check", "version": "1.0"}}},
                    {"jsonrpc": "2.0", "method": "initialized", "params": {}},
                    {"jsonrpc": "2.0", "id": 2, "method": "skills/list",
                     "params": {"cwds": [str(tmp)], "forceReload": True}},
                    {"jsonrpc": "2.0", "id": 3, "method": "thread/start",
                     "params": {"cwd": str(tmp), "ephemeral": True}},
                )).encode("utf-8")
                try:
                    proc.stdin.write(payload)
                    proc.stdin.flush()
                except BrokenPipeError as e:
                    pipe_err = str(e)
                fd = proc.stdout.fileno()
                buf = bytearray()
                deadline = time.monotonic() + 20.0
                while len(seen) < 3 and pipe_err is None:
                    while b"\n" in buf:
                        raw_line, _, rest = buf.partition(b"\n")
                        buf = bytearray(rest)
                        try:
                            msg = json.loads(raw_line.decode("utf-8", errors="replace"))
                        except ValueError:
                            continue
                        if isinstance(msg, dict) and type(msg.get("id")) is int and msg["id"] in (1, 2, 3):
                            seen[msg["id"]] = msg
                            if len(seen) >= 3:
                                break
                    if len(seen) >= 3:
                        break
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        timed_out = True
                        break
                    ready, _, _ = select.select([fd], [], [], remaining)
                    if not ready:
                        timed_out = True
                        break
                    chunk = os.read(fd, 4096)
                    if not chunk:
                        break
                    buf.extend(chunk)
            finally:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=5)
            err_file.seek(0)
            stderr_tail = err_file.read().decode("utf-8", errors="replace").strip()[-400:]
            if timed_out:
                extra = f" (stderr: {stderr_tail})" if stderr_tail else ""
                die(f"codex app-server timed out waiting for initialize/skills/list/thread/start{extra}")
            if pipe_err is not None:
                extra = f" (stderr: {stderr_tail})" if stderr_tail else ""
                die(f"codex app-server closed stdin early: {pipe_err}{extra}")
            for rid, name in ((1, "initialize"), (2, "skills/list"), (3, "thread/start")):
                if rid not in seen or "error" in seen[rid]:
                    extra = f" (stderr: {stderr_tail})" if stderr_tail else ""
                    die(f"codex app-server {name} failed: {seen.get(rid)}{extra}")
        entries = seen[2].get("result", {}).get("data", [])
        skill_errors = [e for d in entries for e in d.get("errors", [])]
        if skill_errors:
            die(f"codex skills/list reported errors: {skill_errors}")
        kru_skills = {s["name"] for d in entries for s in d.get("skills", [])
                      if s.get("name", "").startswith(f"{PLUGIN_ID[0]}:")}
        if len(kru_skills) != want_skills:
            die(f"codex discovered {len(kru_skills)} kru skills, expected {want_skills}")
        for key in ("kru:lead", "kru:reflect", "kru:text-fix"):
            if key not in kru_skills:
                die(f"codex did not discover {key}")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    mode = "hooks-free" if marker_fields(out / MARKER).get("hooks") == "0" else "with hooks"
    print(f"build-codex: live-check ok ({codex_ver}, {mode}, {want_skills} skills, {want_roles} roles)")

USAGE = """\
usage: build-codex.sh [--no-hooks] [--root <path>] <out-dir>
                                              build the plugin tree into <out-dir>
       build-codex.sh --install <codex-home> [--no-hooks] [--force]
                                              build into <codex-home>/plugins/cache/kru/kru/local and
                                              write the role files into <codex-home>/agents; writes
                                              nothing when that tree matches this version, hook mode
                                              and current roles (--force rebuilds anyway)
       build-codex.sh --check <dir>           scan a built tree
       build-codex.sh --live-check <dir>      verify a built tree with the installed Codex CLI
       build-codex.sh --verify                build standard and --no-hooks trees into temp dirs,
                                              check both (and live-check if codex is on PATH), remove
exit: 0 done (an install with nothing to do included), 1 failed (source tree, output path, --check
      or --live-check problems), 64 bad flags or arguments
"""

def bad_usage(msg=None):
    if msg:
        print(f"build-codex: {msg}\nRun 'build-codex.sh --help' for more.", file=sys.stderr)
    else:
        print("build-codex: usage: build-codex.sh [--no-hooks] [--root <path>] <out-dir> | "
              "--install <codex-home> [--no-hooks] [--force] | --check <dir> | --live-check <dir> | --verify\n"
              "Run 'build-codex.sh --help' for more.", file=sys.stderr)
    sys.exit(64)

def main(argv):
    global FORCE, NO_HOOKS, EXPLICIT_ROOT
    args = argv[1:]
    pos = []
    i = 0
    while i < len(args):
        a = args[i]
        if a == "--force":
            FORCE = True
            i += 1
        elif a == "--no-hooks":
            NO_HOOKS = True
            i += 1
        elif a == "--root":
            if i + 1 >= len(args) or not args[i + 1] or args[i + 1].startswith("-"):
                bad_usage("--root requires a path")
            EXPLICIT_ROOT = args[i + 1]
            i += 2
        else:
            pos.append(a)
            i += 1
    if len(pos) == 1 and pos[0] in ("-h", "--help") and not FORCE and not NO_HOOKS and EXPLICIT_ROOT is None:
        sys.stdout.write(USAGE)
        return
    if FORCE and (len(pos) < 1 or pos[0] != "--install"):
        bad_usage("--force goes with --install (an install skips the build when the tree it\n"
                  "would write is already there at this version)")
    if EXPLICIT_ROOT is not None and (len(pos) != 1 or not pos[0] or pos[0].startswith("-")):
        bad_usage("--root goes with <out-dir>")
    if NO_HOOKS and len(pos) >= 1 and pos[0] in ("--check", "--live-check", "--verify"):
        bad_usage(f"--no-hooks does not go with {pos[0]}")
    if len(pos) == 1 and pos[0] and not pos[0].startswith("-"):
        root = EXPLICIT_ROOT if EXPLICIT_ROOT is not None else ROOT_TOKEN
        n = build(pos[0], root)
        version = (REPO / 'VERSION').read_text(encoding="utf-8").strip()
        suffix = ", hooks-free" if NO_HOOKS else ""
        print(f"built kru {version} for Codex into {pos[0]} ({n} roles{suffix})")
    elif len(pos) == 2 and pos[0] == "--install" and pos[1] and not pos[1].startswith("-"):
        install(pos[1])
    elif len(pos) == 2 and pos[0] == "--check" and pos[1] and not pos[1].startswith("-"):
        check(pos[1])
    elif len(pos) == 2 and pos[0] == "--live-check" and pos[1] and not pos[1].startswith("-"):
        live_check(pos[1])
    elif len(pos) == 1 and pos[0] == "--verify":
        if os.environ.get("CODEX_BIN", "").strip() and not find_codex():
            die(f"CODEX_BIN is set but not executable: {os.environ['CODEX_BIN']!r}")
        tmp = tempfile.mkdtemp()
        codex = find_codex()
        try:
            NO_HOOKS = False
            std = Path(tmp) / "std"
            build(std, ROOT_TOKEN)
            check(std)
            if codex:
                live_check(std, codex)
            NO_HOOKS = True
            nh = Path(tmp) / "no-hooks"
            build(nh, ROOT_TOKEN)
            check(nh)
            if codex:
                live_check(nh, codex)
        finally:
            NO_HOOKS = False
            shutil.rmtree(tmp, ignore_errors=True)
    else:
        bad_usage()

try:
    main(sys.argv)
except (OSError, subprocess.SubprocessError) as e:  # path or child failure: one line, not a traceback
    die(str(e))
PY
