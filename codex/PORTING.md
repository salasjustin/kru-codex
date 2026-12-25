# The Codex build

`scripts/build-codex.sh` generates a Codex plugin from this tree. Nothing it writes is committed, so the build cannot fall behind the Claude Code plugin: both come from the same skills, seat files and hook scripts. `scripts/verify.sh` builds into a temp dir and checks the result on every run.

This file says what each part becomes, every rewrite rule, and what does not carry over. How to build and install it is in the root `README.md`. Source lines were first traced against Codex `rust-v0.172.0` (`path:lines` under `codex-rs/`) and updated and live-verified against Codex `0.180.0`: the offline and live checks below, plus scripted sessions against a local stand-in model that ran the hooks, the seats and the skill list. *What newer Codex releases brought* holds the verdict on each change and the version the next look starts from.

```
scripts/build-codex.sh [--no-hooks] [--root <path>] <out-dir>  build the plugin tree
scripts/build-codex.sh --install <codex-home> [--no-hooks] [--force]
                                                               build into <codex-home>/plugins/cache/kru/kru/local and write
                                                               the roles into <codex-home>/agents; config.toml is not touched
scripts/build-codex.sh --check <dir>                           the offline checks verify runs on a build
scripts/build-codex.sh --live-check <dir>                      verify a built tree with the installed Codex CLI
scripts/build-codex.sh --verify                                build standard and --no-hooks trees, check both (and
                                                               live-check when codex is on PATH), remove
```

## Layout

| kru path | Codex path | why |
|---|---|---|
| `.claude-plugin/plugin.json` | `.codex-plugin/plugin.json` | A plugin's manifest is looked for at `.codex-plugin/plugin.json` first, then `.claude-plugin/plugin.json` (`exec-server-protocol/src/protocol.rs:56-60`). The manifest takes `name`, `version`, `description`, `keywords`, `skills`, `mcpServers`, `apps`, `hooks`, `interface` (`core-plugins/src/manifest.rs:50-73`) and, read separately, `commands` (`:75-79`). It has no agents field. Paths must start with `./` and may not contain `..` (`:616-637`). The build writes `skills` and `hooks` only. |
| `skills/<name>/` | `skills/<name>/` | Same folder, same `SKILL.md`. Frontmatter is cut to `name` and `description`, the two keys Codex reads (`skills/src/parser.rs:6-14`). A skill's name is its plugin's name plus a colon plus its own name, so `kru:lead` stays `kru:lead` (`ext/skills/src/loader/namespace.rs:11-19,176-181`). |
| `skills/<name>/` with `disable-model-invocation: true` | `skills/<name>/` plus `skills/<name>/agents/openai.yaml` | See *Manual-only skills*. |
| `agents/<seat>.md` | `roles/<seat>.toml` in the plugin, copied to `<codex-home>/agents/<seat>.toml` by `--install` | A Codex agent role is a TOML file (`agent-roles/src/agent_role_config.rs:20-28`). Roles load from `<config folder>/agents` (`agent-roles/src/loader.rs:75-81`), any `*.toml` below it (`agent-roles/src/discovery.rs:27-33`). A plugin's own `agents/` is not read for roles, which is why the installer copies them. |
| `agents/<seat>.md` | `agents/<seat>.md`, cut to `name`, `description` and `tools` (omitted under `--no-hooks`) | Not for Codex. The hook scripts look here for a seat's existence, its `tools:` line and its return-pass heading. The manifest names no agents path, so Codex does not load them. |
| `hooks/hooks.json` | `hooks/hooks.json`, generated (omitted under `--no-hooks`) | See *Hooks*. Under `--no-hooks`, the manifest omits `hooks` and neither `hooks/` nor `agents/` is written. |
| `hooks/*.sh` (not `*.test.sh`) | `hooks/*.sh`, byte for byte | The scripts run unchanged. |
| (new) `hooks/codex-adapter.sh` | `hooks/codex-adapter.sh` | The one reshaping layer between Codex's hook payloads and those scripts. |
| `references/`, `ROSTER.md`, `SOURCES.md`, `TRACKER.md`, `PREFERENCES.md`, `scripts/kru-store.sh`, `scripts/kru-merge-lines.sh`, `scripts/asset/`, `LICENSE`, `NOTICE`, `VERSION` | same paths | Skills and hooks point at them. `--check` fails when a plugin-root path that exists in the source is missing from the build. |
| `.claude/`, `brand/`, `evals/`, the other `scripts/`, tests | not shipped | They serve this repository, not an installed plugin. |

`--install` puts the plugin at `<codex-home>/plugins/cache/kru/kru/local`: installed plugins live at `plugins/cache/<marketplace>/<plugin>/<version>` (`core-plugins/src/store.rs:112-120`), and a version folder named `local` is the one picked when present (`core-plugin-common/src/installed.rs:10-11,47-68`).

A plugin only loads when the config names it: plugins come from the `plugins` table of the config layers and nowhere else (`core-plugins/src/marketplace_policy.rs:298-316`, `core-plugins/src/loader.rs:182-187`), as `[plugins."<name>@<marketplace>"]` with `enabled` (`config/src/types.rs:1170-1178,1198-1201`; the key is split on its last `@`, `core-plugin-common/src/plugin_id.rs:26-46`). The installer leaves `config.toml` alone and prints the two lines to add:

```toml
[plugins."kru@kru"]
enabled = true
```

## Skills

Every `skills/<name>/` is built. Files in a skill folder other than `SKILL.md` are copied, with the rules below applied to the Markdown ones. A skill name is at most 64 characters and a description is required (`skills/src/parser.rs:82-85`); `--check` enforces both and that the folder name equals the frontmatter `name`.

### Manual-only skills

A skill with `disable-model-invocation: true` becomes a skill, not a command, with `agents/openai.yaml` beside its `SKILL.md`:

```yaml
policy:
  allow_implicit_invocation: false
```

Why a skill and not a command:

- A skill can be kept from implicit use. The file is `agents/openai.yaml` (`ext/skills/src/loader/mod.rs:22-23`), its `policy.allow_implicit_invocation` is read by `skills/src/metadata.rs:53-56,93-98`, and a skill without it is implicit by default (`skills/src/model.rs:23-28`). Explicit selection by `$name` does not consult the field (`skills/src/selection.rs:44-112`).
- A command is not a separate thing in 0.172. The manifest's `commands` paths are migrated into skills named `source-command-<name>` (`core-plugins/src/command_migration.rs:14,339-341`, `core-plugins/src/command_migration/plugin.rs:25-53`), nothing in the migration marks them manual-only, and a migrated command is dropped when it uses `$ARGUMENTS`, `!` shell lines or `@` file references (`command_migration.rs:418-427`) or runs past 4,000 bytes (`command_migration/plugin.rs:17`). Commands would fail kru's manual skills on two counts: nothing would keep them manual-only, and most of the 33 run past 4,000 bytes and would be dropped.

A skill is called with `$name`, `$kru:name` for a plugin skill (`skills/src/mentions.rs:41,79-86`; `:226-228` lets a name hold a colon).

### Rewrite rules

All of them live in the tables at the top of `scripts/build-codex.sh`, which `--check` reads too. A name added to the repo with no rule here fails `verify`.

| rule | in | out | why |
|---|---|---|---|
| plugin root | `${CLAUDE_PLUGIN_ROOT}` | the install path (`--install`), the explicit `--root <path>`, or `<plugin-root>` with a one-line note after the frontmatter saying what it is | `PLUGIN_ROOT` and `CLAUDE_PLUGIN_ROOT` are set for a plugin's hook commands only (`hooks/src/engine/discovery.rs:312-320`), so a skill the model reads, and a shell command it runs, need a path. |
| tool names, in backticks | `Agent` | `spawn_agent` | Codex 0.180.0 Multi-Agent v2 tool names (each model's catalog entry picks the version: the GPT-6 models, `gpt-5.6-sol` and `gpt-5.6-terra` are on v2, `gpt-5.6-luna` is on v1, and `[features].multi_agent_v2` turns it on elsewhere): `spawn_agent`, `followup_task`, `send_message`, `wait_agent`, `interrupt_agent`, `list_agents`, plus `exec_command`, `apply_patch`, `update_plan`, `request_user_input`, and `web_search`. |
| | `Bash` | `exec_command` | |
| | `Edit`, `Write` | `apply_patch` | |
| | `Read` | the verb *read* | Codex has no read tool, so a file is read through the shell. |
| | `Grep`, `Glob` | `rg`, `rg --files` | the same, through the shell |
| | `WebFetch` | `curl` | the same |
| | `WebSearch` | `web_search` | Codex's native web search tool. |
| | `AskUserQuestion` | `request_user_input` | Codex's native interactive prompt tool. |
| | `SendMessage` | `followup_task` | Multi-Agent v2 follow-up task tool: sends a prompt to an existing sub-agent and triggers a turn if it is idle (`send_message` queues input on a running agent without starting a turn). |
| | `TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet`, `TodoWrite` | `update_plan` | |
| | `TaskOutput`, `TaskStop` | `wait_agent`, `interrupt_agent` | Multi-Agent v2 wait and interrupt tools. |
| | `Explore` | `explorer` | Codex's built-in read-only codebase exploration role. |
| | `Skill`, `Skill tool`, `Skill call` | `$skill` mention | Codex has no skill tool; a skill is selected by a `$name` mention. |
| permission patterns | `Bash(...)`, `Read(...)` | unchanged | They are Claude Code settings syntax, quoted by the skills that explain them. |
| slash form | `/kru:<skill>` | `$kru:<skill>` | the mention form above |
| dispatch field | `subagent_type` | `agent_type` | the `spawn_agent` argument (`multi_agents/spawn.rs:229-238`, `multi_agents_v2/spawn.rs:201-211`) |
| model ids | `claude-opus-…`, `claude-sonnet-…`, `claude-haiku-…`, `claude-fable-…` | the session GPT model | No Claude model name may appear in the output. |
| model names | `Opus`, `Sonnet`, `Haiku`, `Fable`, with or without a version or "Claude " | `a model` | the same |
| frontmatter | every key but `name`, `description` | dropped | Codex reads those two (`skills/src/parser.rs:6-14`); the rest is Claude Code's. |

Skills about other platforms use some of these words as their own vocabulary (`Agent` and `Workflow` are Cloudflare classes), so the tool-name rules skip `workers-best-practices`, `agents-sdk`, `cloudflare`, `durable-objects` and `nextjs-on-cloudflare`. The rest of the rules still apply to them.

The rules are mechanical. A skill whose subject is Claude Code itself (`update`, `eval-review`, `claude-code-delegation`) is rewritten by the same rules and can read oddly where it quotes Claude Code's own tool names or models. So can `roster`: its advice on pinning a seat's model does not apply in Codex, where roles inherit the session's.

### Native Codex skills and orchestration

`reflect` and `text-fix` ship in full as Codex-native manual skills (`allow_implicit_invocation: false`, invoked as `$kru:reflect` and `$kru:text-fix`). `REWORDS` in `scripts/build-codex.sh` rewrites the harness-specific passages in `skills/lead/SKILL.md`, `skills/lead/references/dispatch-brief.md`, `skills/lead/references/grill-and-plan.md`, `skills/setup/SKILL.md`, `skills/setup/references/grants.md`, `skills/reflect/SKILL.md`, `ROSTER.md`, and `SOURCES.md` to Codex 0.180.0 Multi-Agent v2 (`spawn_agent` with `agent_type`, `task_name`, `message` and `fork_turns`, `followup_task`, `send_message`, `wait_agent`, `interrupt_agent`, `list_agents`, built-in `explorer`/`worker` roles, `codex exec`, `codex mcp list`/`add`, and `developers.openai.com/codex`), explicit repo-doc reading in `lead` Step 0, and Codex local MCP/plugin wiring in `setup` alongside the upstream cross-harness `.agents/` layout (`skills/setup/references/layout.md`). Every anchor in `REWORDS` must match during a build or the build fails, catching upstream edits before they ship Claude wording.

## Seats

Each `agents/<seat>.md` becomes `roles/<seat>.toml`:

| field | from |
|---|---|
| `name` | the seat's `name`, which must equal the file name. A role file found by discovery must define one (`agent-roles/src/agent_role_config.rs:73-88`). |
| `description` | the seat's `description`, kept. It is required and may not be blank (`agent_role_config.rs:120-132`, `agent-roles/src/loader.rs:237-249`). |
| `developer_instructions` | the seat's body, rewritten by the rules above. Required, not blank (`agent_role_config.rs:134-157`). |
| Model and effort | Inherit both from the OpenAI GPT session. |

Not carried: `tools:` (see *What does not carry over*), `effort` as a Claude key, and `experimental`. The seat's reading limits and "report, do not edit" text stay in its body.

A role file accepts the whole config surface, but a spawned seat takes only `developer_instructions`, the model and its effort, summary and verbosity, `personality`, `service_tier`, and settings that turn skills or features off (`core/src/agent/role.rs`). It copies the parent's live permissions, so a role's `sandbox_mode` changes nothing: a review seat built with `read-only` wrote to the repo in a live session. The build writes no `sandbox_mode`.

A role's `<plugin-root>` is resolved the same way as in skills: to the install path with `--install`, else left with a note at the top of the instructions.

### Models

Codex roles omit `model`, `model_provider` and `model_reasoning_effort` so the parent selects the GPT model for every seat, unless `default_subagent_model` or `default_subagent_reasoning_effort` under `[agents]` in the Codex config overrides what they inherit; the installer does not check those two. The launcher owns the OpenAI provider and chooses ChatGPT sign-in or an API key. The installer checks the defaults in `config.toml`: it refuses a `model_provider` other than `openai`, a `model` that does not start with `gpt-`, an `openai_base_url` that is not https on `api.openai.com` or a host under it, and the top-level `profile` key. It leaves credential and configuration files alone. A marker records the provider so installs replace legacy role pins even at the same version. See [subagents](https://developers.openai.com/codex/subagents/) and [authentication](https://developers.openai.com/codex/auth/).

`--check` fails a role carrying `model`, `model_provider`, `model_reasoning_effort`, `model_providers` or `openai_base_url`, and fails when a Claude model name appears anywhere in the build (scripts, seat files and `ROSTER.md` included): `claude-opus`, `claude-sonnet`, `claude-haiku` or `claude-fable`, or a capitalised Opus, Sonnet, Haiku or Fable. In documents, `ROSTER.md`'s model section, from the *Model tiers* heading through the paragraph starting "Fable N is the premium tier" (any Fable version), is replaced by OpenAI GPT session inheritance guidance. The build fails, naming both anchors, when either anchor is missing, appears twice or comes out of order, or when a heading sits between them; and `--check` fails a built `ROSTER.md` whose model section does not match. Elsewhere in documents, a Claude model id becomes `the session GPT model`, and a display name becomes `a model`.

## Hooks

Codex runs hooks of the same wire shape as Claude Code: a command reads the event as JSON on stdin and answers with an exit status and JSON on stdout. Exit status 2 with a reason on stderr blocks a `PreToolUse` call (`hooks/src/events/pre_tool_use.rs:268-284`). The events a plugin's `hooks` file may declare (`protocol/src/hooks.rs:9-38`) include `SubagentStart` and `SubagentStop` as well as `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PreCompact`, `PostCompact`, `SessionEnd`, `Stop` and `Interrupt`. The file is `{"description": ..., "hooks": {Event: [{"matcher": ..., "hooks": [{"type": "command", "command": ..., "timeout": seconds}]}]}}` (`config/src/hook_config.rs:12-19`, `protocol/src/hooks.rs:140-172`).

Every hook command is `bash "${PLUGIN_ROOT}/hooks/codex-adapter.sh" <Event> <hook> [args] "${PLUGIN_ROOT}"`. The adapter reshapes the payload, runs `hooks/<hook>.sh` unchanged, and reshapes what comes back.

### What the adapter changes

On the way in:

| Codex sends | the script reads | source |
|---|---|---|
| a `spawn_agent` call, `tool_name: "collaborationspawn_agent"` on Multi-Agent v2 (the namespace and the name run together) and `"spawn_agent"` on v1, `tool_input` the call's arguments | `tool_input.subagent_type` from `agent_type`, `prompt` from `message`, `description` from `task_name` | name and arguments: `core/src/tools/registry.rs:1217-1234`, `multi_agents/spawn.rs:229-238`, `multi_agents_v2/spawn.rs:201-211` |
| a shell call, `tool_name: "Bash"`, `tool_input.command` | unchanged | `hook_names.rs:54-56`, `unified_exec/exec_command.rs:331-342` |
| an edit, `tool_name: "apply_patch"`, `tool_input.command` the patch text | unchanged. The matcher `Write\|Edit\|Bash` still selects it, because `Write` and `Edit` are matcher aliases of `apply_patch`. | `hook_names.rs:34-39`, `handlers/apply_patch.rs:370-375` |
| a shell command that only reads a lead, designer, brainstorm or brief `SKILL.md` (`cat`, `head`, `tail`, `nl`, `bat`, `sed -n` with a bare or quoted range), one path, bare or in single or double quotes. A `;`, `&&`, pipe, redirect, `$`, backtick, backslash or second argument anywhere means it is not a read. | for `require-lead` only, a `Read` of that file; it still checks the path is the plugin's own. Every other hook gets the `Bash` call, so `brainstorm-guard` lets it through as a read-only command | the scripts' own test for "the contract was loaded" |
| `transcript_path`, which is nullable | a shadow transcript the adapter keeps, in the shape the two transcript gates scan | `hooks/src/schema.rs:279-297` |

### A sealed brief

On Multi-Agent v2 the service encrypts the `message` of `spawn_agent`, `followup_task` and `send_message`, and Codex passes hooks the ciphertext: one `gAAAA…` token. A hook can neither read that brief nor add a line to it, since an edited token no longer decrypts. So on a sealed spawn:

- `check-handoff` and `log-dispatch` leave the call alone. The brief is not scanned and gets no ledger line, so `nudge-audit` asks for no audit of it. `skills/lead/references/dispatch-brief.md` tells the lead to run the mechanical scans on its own draft.
- `seat-context` gives the seat the lines `check-handoff` would have added, the learnings channel and a review seat's report path, as `additionalContext` at its start. It takes them from `check-handoff.sh` itself.

A readable brief, which v1 models send, gets the scan, the added lines and the ledger line as on Claude Code.

On the way out: an `updatedInput` from `check-handoff` gets `permissionDecision: "allow"` beside it, because Codex rejects an `updatedInput` without it (`hooks/src/engine/output_parser.rs:441-457`) and Claude Code did not need it; and the changed `prompt` goes back into `message` on a copy of the call's original arguments, preserving Multi-Agent v2 fields such as `fork_turns` without adding unexpected keys (`multi_agents_v2/spawn.rs:201` denies unknown fields). The adapter also rewrites hook messages on stdout JSON (`additionalContext`, `systemMessage`, `reason`) and stderr from Claude Code terms (`Read`, `Grep`, `Glob`, `Bash`, `/kru:`, `${CLAUDE_PLUGIN_ROOT}`, `run_in_background`) to Codex terms (`exec_command`, `apply_patch`, `$kru:`, `spawn_agent`, `wait_agent`). Exit status and every other JSON field pass through. Hook output is read the same way in both: `additionalContext` and `systemMessage` on `SessionStart` (`schema.rs:385-404`), `decision: "block"` with a `reason` on `Stop` and `SubagentStop` (`schema.rs:452-480`).

### The mapping

| kru hook | Claude Code event and matcher | Codex event and matcher | status |
|---|---|---|---|
| `setup-nudge` | `SessionStart` `startup` | `SessionStart` `startup` | ported |
| `lead-first` | `SessionStart` `startup\|clear\|resume\|compact\|fork` | the same; Codex's sources are `startup`, `resume`, `clear`, `compact`, `fork` (`hooks/src/events/session_start.rs:24-40`) | ported |
| `store-sync start` | `SessionStart` | `SessionStart` | ported |
| `store-sync stop` | `Stop` | `Stop` (matchers are ignored on `Stop`, `hooks/src/events/common.rs:129-149`) | ported |
| `nudge-audit` | `Stop` | `Stop` | ported |
| `check-handoff` | `PreToolUse` `Agent` | `PreToolUse` `spawn_agent$`: a matcher of plain letters must equal the whole tool name, and any other character makes it a pattern (`hooks/src/events/common.rs`), so the `$` lets it fit the namespaced name too | ported, payload and output reshaped as above; a readable brief only (*A sealed brief*) |
| `log-dispatch` | `PostToolUse` `Agent` | `PostToolUse` `spawn_agent$` | the same |
| `log-return` | `SubagentStop` | `SubagentStop`. Codex sends the role name as `agent_type`, `last_assistant_message`, `agent_transcript_path` and `stop_hook_active`, the fields the script reads (`schema.rs:606-623`). | ported; only `last_assistant_message` counts here, because the script's fallback parses Claude Code's transcript lines |
| `require-lead` | `PreToolUse` `*` | `PreToolUse` `*` | ported; its transcript scan reads the shadow transcript |
| `brainstorm-guard` | `PreToolUse` `Write\|Edit\|NotebookEdit\|Bash` | `PreToolUse` `Write\|Edit\|Bash`; `NotebookEdit` has no Codex tool | ported; its transcript scan reads the shadow transcript |
| (adapter) `record-prompt` | n/a | `UserPromptSubmit` (`schema.rs:567-584`) | new; writes the shadow transcript |
| (adapter) `record-read` | n/a | `PostToolUse` `Bash`. A finished shell call sends `tool_name: "Bash"` and `tool_input.command` (`core/src/tools/handlers/unified_exec.rs:131-149`, `core/src/tools/context.rs:496-513`, `hooks/src/schema.rs:324-343`), and a call a `PreToolUse` hook refused never runs | new; writes the shadow transcript |
| (adapter) `seat-context` | n/a | `SubagentStart` | new; see *A sealed brief* |
| (adapter) `seat-edits` | n/a | `PreToolUse` `apply_patch`, which also fires for an `apply_patch` typed into a shell call. A seat's calls carry its role as `agent_type`. | new; refuses the edit when the seat's `tools:` line has no `Edit`, `Write` or `NotebookEdit`. `KRU_NO_GATE` turns it off. |
| `check-task-tools` | `SessionStart` `startup` | none | dropped: it warns that Claude Code's task tools are switched off, and Codex has no such switch (its worklist tool is `update_plan`) |

`readonly-bash.sh` is sourced by two of the scripts and is not a hook. The tests for the ported hooks are in `hooks/codex-adapter.test.sh`, one section each, run with payloads shaped like the ones above.

### The shadow transcript

`require-lead` and `brainstorm-guard` decide from the session's transcript: whether the lead contract was loaded, whether a brainstorm is locked. The gates parse Claude Code's transcript lines. Codex's `transcript_path` is nullable (`schema.rs:287`) and its line format was not read for this build. Rather than drop the two gates, the adapter keeps the facts they read in a file of its own, `tmp/codex-transcripts/<session>.jsonl` under the kru home:

- `record-prompt`, on every `UserPromptSubmit`, appends the prompt as a user line. A `$kru:<skill>` mention of a skill the plugin ships also leaves the `<command-name>/kru:<skill></command-name>` tag a slash command would have, which is what the gates look for: `$kru:lead` and `$kru:designer` load the lead contract, `$kru:brainstorm` locks writes, and any other kru skill run is exempt from the lead gate while it is the latest prompt, as on Claude Code.
- `record-read`, on every `PostToolUse` for `Bash`, appends a `Read` line for a shell read of a skill file. It fires only after the call has run, so a read that any hook refused is never recorded.

The scripts then run unchanged on a transcript that has what they scan for. A skill loaded some other way, such as the model opening the file through a tool the adapter does not recognise, is not seen, and the lead gate then fires once, as the first call of any unloaded session does; its message says what to load. Checked in a live 0.180.0 session: a write before the read was refused, and the same write after it passed.

## What does not carry over

- **Hook trust.** A plugin's hook commands must be trusted before they run (`hooks/src/engine/command_runner.rs:230-249`). The state is stored per hook in the config (`config/src/hook_config.rs:29-38`), which the installer does not edit. The approval holds a hash of every file in the plugin, checked before each hook runs; when it differs the hook is skipped with "plugin contents changed; hook approval required" (`hooks/src/engine/plugin_trust.rs:28-49`, `hooks/src/engine/plugin_fingerprint.rs`). So every install that changed the build needs the hooks approved again in Codex, and `--install` says so.
- **Skill descriptions.** Since 0.177.0 Codex lists skills by name alone (`omit_skill_descriptions`, on by default), so a kru skill fires on its own only when its name gives it away; `$kru:<name>` and the lead's routing are unaffected. Two settings bring the descriptions back, and `--install` prints them:

  ```toml
  [features]
  omit_skill_descriptions = false
  [skills]
  max_context_tokens = 10000
  ```

  Measured on kru's 94 implicit skills: 4,422 characters by default, 27,863 with both. Without the second line, models with a 272k window cut the descriptions to fit (20,557).
- **Plugin activation.** Described under *Layout*: two lines in `config.toml`.
- **Plugin options.** The Claude plugin's settings screen (`KRU_STORE_REPO` and the four `KRU_NO_*` switches) has no counterpart; export the same variables. `scripts/kru-store.sh` already honours them.
- **The repo sheet.** `skills/setup` uses the cross-harness `.agents/` layout (`skills/setup/references/layout.md`), with `codex mcp list`/`add`, `config.toml`, and `KRU_STORE_REPO` instead of Claude-only CLI commands. The store grant is `[sandbox_workspace_write] writable_roots` instead of Claude's `additionalDirectories` and permission rules. Because Codex does not auto-load `.agents/rules/*.md` or `.claude/CLAUDE.md`, `skills/lead` Step 0 explicitly reads `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`), root `AGENTS.md`/`CLAUDE.md`, nearest nested `AGENTS.md`/`CLAUDE.md`, and `.agents/skills/` (or legacy `.claude/skills/`), and passes relevant repo doc and skill paths in every subagent brief (`skills/lead/references/dispatch-brief.md`).
- **Tool allowlists.** A Codex role can neither drop a tool nor narrow the sandbox. `seat-edits` refuses `apply_patch` from the seats whose `tools:` line has no edit tool; a shell command that writes a file is held back only by the seat's own instructions, and a hooks-free build has the instructions alone. When a review must not be able to write to the repo, start the parent session with `--sandbox read-only`: its seats inherit it, and their reports then come back in the return, since that sandbox refuses the report file.
- **Skill text about Claude Code.** Rewritten mechanically; see *Rewrite rules*.
- **Live Codex 0.180.0 verification.** `scripts/build-codex.sh --live-check <dir>` (also run by `--verify` when `codex` is on `PATH` or `CODEX_BIN` is set) installs the built tree into an ephemeral `CODEX_HOME`, runs `codex app-server --strict-config --print-startup-config`, and queries `initialize`, `skills/list`, and `thread/start` over stdio JSON-RPC. Both standard (with hooks) and `--no-hooks` builds load all 127 `kru:*` skills and 41 roles with zero errors on Codex `0.180.0`. Live hook execution inside an interactive model turn still requires approving the plugin's hooks in Codex (or running hooks-free with `--no-hooks`).

`--check` scans skills, references, the root documents, the role files and the manifests for `CLAUDE_PLUGIN_ROOT` and tool names, and confirms the Codex-native rewrites in `lead` (including `dispatch-brief.md`), `setup` (including `layout.md`, `sheet.md`, and `grants.md`, with no `claude mcp`/`claude plugin`/`CLAUDE_CODE_ENABLE_TODO_TOOLS` left), `reflect`, `text-fix`, `ROSTER.md`, and `SOURCES.md`. `hooks/` and `scripts/` are programs run as they are, and `agents/` is data they read, so they are not scanned for those two; the model-name check covers the whole tree.

## What newer Codex releases brought

Checked against **0.180.0**. Start the next look there, from the release notes at `github.com/openai/codex/releases`.

Adopted:

- Namespaced hook tool names (Multi-Agent v2): the spawn hooks now match; before, they never ran on a v2 model.
- Encrypted briefs: *A sealed brief*.
- `SubagentStart` with `additionalContext`: `seat-context`.
- `agent_type` on a seat's tool calls: `seat-edits`.
- `omit_skill_descriptions` (0.177.0): the two optional settings under *What does not carry over*.
- Root `AGENTS.md` and `.agents/skills/` names reach a seat spawned with `fork_turns: "none"`: `dispatch-brief.md` asks the lead to pass only the files that do not.

Considered, left for a need:

- `codex plugin marketplace add` and `codex plugin add`: the native install path. The build is generated and seats still need copying into `agents/`, so `--install` stays the one command.
- `codex exec --effort`, `--verbosity`, `--service-tier`, `--no-subagents`: per-run flags for a caller. Nothing in the build pins them.
- `skills.list` and `skills.read`: reading host skills through them is still under development; skills open through the shell.

Declined:

- Role `sandbox_mode`: ignored by a spawned seat, see *Seats*.
- `--dangerously-bypass-hook-trust`: skips the approval that protects the user. The checks use it in a scratch home only.

Current, no change needed:

- Seat models: still inherited. `request_user_input` still exists, now loaded on demand.
- A plugin still cannot ship roles or options.
- Automatic approval review, fresh approval for a retry outside the sandbox, stricter symlink handling in a read-only sandbox, compaction before a turn: Codex's own behaviour, which no kru file sets or describes.
