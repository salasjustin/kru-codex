# The Codex build

`scripts/build-codex.sh` generates a Codex plugin from this tree. Nothing it writes is committed, so the build cannot fall behind the Claude Code plugin: both come from the same skills, seat files and hook scripts. `scripts/verify.sh` builds into a temp dir and checks the result on every run.

This file says what each part becomes, every rewrite rule, and what does not carry over. How to build and install it is in the root `README.md`. Source lines are in the Codex repository at tag `rust-v0.172.0`; each is `path:lines` under `codex-rs/`. Every mapping before *The fx build* rests on reading those sources, not on a live Codex session, and each one a live session could contradict is marked **unverified**. *The fx build* has its own sources and has been run against the fx binary: its *What was run* says how far.

```
scripts/build-codex.sh <out-dir>               build the plugin tree
scripts/build-codex.sh --install <codex-home>  build into <codex-home>/plugins/cache/kru/kru/local and write
                                               the roles into <codex-home>/agents; config.toml is not touched
scripts/build-codex.sh --check <dir>           the checks verify runs on a build
scripts/build-codex.sh --verify                build into a temp dir, check it, remove it
```

## Layout

| kru path | Codex path | why |
|---|---|---|
| `.claude-plugin/plugin.json` | `.codex-plugin/plugin.json` | A plugin's manifest is looked for at `.codex-plugin/plugin.json` first, then `.claude-plugin/plugin.json` (`exec-server-protocol/src/protocol.rs:56-60`). The manifest takes `name`, `version`, `description`, `keywords`, `skills`, `mcpServers`, `apps`, `hooks`, `interface` (`core-plugins/src/manifest.rs:50-73`) and, read separately, `commands` (`:75-79`). It has no agents field. Paths must start with `./` and may not contain `..` (`:616-637`). The build writes `skills` and `hooks` only. |
| `skills/<name>/` | `skills/<name>/` | Same folder, same `SKILL.md`. Frontmatter is cut to `name` and `description`, the two keys Codex reads (`skills/src/parser.rs:6-14`). A skill's name is its plugin's name plus a colon plus its own name, so `kru:lead` stays `kru:lead` (`ext/skills/src/loader/namespace.rs:11-19,176-181`). |
| `skills/<name>/` with `disable-model-invocation: true` | `skills/<name>/` plus `skills/<name>/agents/openai.yaml` | See *Manual-only skills*. |
| `agents/<seat>.md` | `roles/<seat>.toml` in the plugin, copied to `<codex-home>/agents/<seat>.toml` by `--install` | A Codex agent role is a TOML file (`agent-roles/src/agent_role_config.rs:20-28`). Roles load from `<config folder>/agents` (`agent-roles/src/loader.rs:75-81`), any `*.toml` below it (`agent-roles/src/discovery.rs:27-33`). A plugin's own `agents/` is not read for roles, which is why the installer copies them. |
| `agents/<seat>.md` | `agents/<seat>.md`, cut to `name`, `description` and `tools` | Not for Codex. The hook scripts look here for a seat's existence, its `tools:` line and its return-pass heading. The manifest names no agents path, so Codex does not load them. |
| `hooks/hooks.json` | `hooks/hooks.json`, generated | See *Hooks*. |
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
- A command is not a separate thing in 0.172. The manifest's `commands` paths are migrated into skills named `source-command-<name>` (`core-plugins/src/command_migration.rs:14,339-341`, `core-plugins/src/command_migration/plugin.rs:25-53`), nothing in the migration marks them manual-only, and a migrated command is dropped when it uses `$ARGUMENTS`, `!` shell lines or `@` file references (`command_migration.rs:418-427`) or runs past 4,000 bytes (`command_migration/plugin.rs:17`). Commands would fail kru's manual skills on two counts: nothing would keep them manual-only, and 20 of the 32 run past 4,000 bytes and would be dropped.

A skill is called with `$name`, `$kru:name` for a plugin skill (`skills/src/mentions.rs:41,79-86`; `:226-228` lets a name hold a colon).

### Rewrite rules

All of them live in the tables at the top of `scripts/build-codex.sh`, which `--check` reads too. A name added to the repo with no rule here fails `verify`.

| rule | in | out | why |
|---|---|---|---|
| plugin root | `${CLAUDE_PLUGIN_ROOT}` | the install path (`--install`), else `<plugin-root>` with a one-line note after the frontmatter saying what it is | `PLUGIN_ROOT` and `CLAUDE_PLUGIN_ROOT` are set for a plugin's hook commands only (`hooks/src/engine/discovery.rs:312-320`), so a skill the model reads, and a shell command it runs, need a path. |
| tool names, in backticks | `Agent` | `spawn_agent` | The Codex tool names: `spawn_agent` (`core/src/tools/handlers/multi_agents/spawn.rs:34`, `multi_agents_v2/spawn.rs:37`), `send_input`, `wait_agent`, `close_agent` (`multi_agents_spec.rs:193,292,346`), `exec_command` (`unified_exec/exec_command.rs:96`), `apply_patch` (`handlers/apply_patch.rs:289`), `update_plan` (`handlers/plan_spec.rs:43`). |
| | `Bash` | `exec_command` | |
| | `Edit`, `Write` | `apply_patch` | |
| | `Read` | the verb *read* | Codex has no read tool, so a file is read through the shell. |
| | `Grep`, `Glob` | `rg`, `rg --files` | the same, through the shell |
| | `WebFetch` | `curl` | the same |
| | `SendMessage` | `send_input` | |
| | `TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet`, `TodoWrite` | `update_plan` | |
| | `TaskOutput`, `TaskStop` | `wait_agent`, `close_agent` | |
| | `Skill`, `Skill tool`, `Skill call` | `$skill` mention | Codex has no skill tool; a skill is selected by a `$name` mention. |
| permission patterns | `Bash(...)`, `Read(...)` | unchanged | They are Claude Code settings syntax, quoted by the skills that explain them. |
| slash form | `/kru:<skill>` | `$kru:<skill>` | the mention form above |
| dispatch field | `subagent_type` | `agent_type` | the `spawn_agent` argument (`multi_agents/spawn.rs:229-238`, `multi_agents_v2/spawn.rs:201-211`) |
| model ids | `claude-opus-5-5`, `claude-sonnet-5-5`, `claude-haiku-5-5` | a fixed gateway model for each, per *Models* | No Claude model name may appear in the output. |
| model names | `Opus`, `Sonnet`, `Haiku`, `Fable`, with or without a version or "Claude " | `a model` | the same |
| frontmatter | every key but `name`, `description` | dropped | Codex reads those two (`skills/src/parser.rs:6-14`); the rest is Claude Code's. |

Skills about other platforms use some of these words as their own vocabulary (`Agent` and `Workflow` are Cloudflare classes), so the tool-name rules skip `workers-best-practices`, `agents-sdk`, `cloudflare`, `durable-objects`, `wrangler` and `nextjs-on-cloudflare`. The rest of the rules still apply to them.

The rules are mechanical. A skill whose subject is Claude Code itself (`update`, `eval-review`, `sky`, `claude-code-delegation`) is rewritten by the same rules and can read oddly where it quotes Claude Code's own tool names or models.

### Nested passes

`reflect` and `text-fix` run through a nested `claude -p` session. A Codex session has no Claude login, so the nested call cannot run there. In this build both skills keep their name and description and their body is replaced by one notice: the pass needs a Claude Code session, say so and stop, do not attempt the call.

## Seats

Each `agents/<seat>.md` becomes `roles/<seat>.toml`:

| field | from |
|---|---|
| `name` | the seat's `name`, which must equal the file name. A role file found by discovery must define one (`agent-roles/src/agent_role_config.rs:73-88`). |
| `description` | the seat's `description`, kept. It is required and may not be blank (`agent_role_config.rs:120-132`, `agent-roles/src/loader.rs:237-249`). |
| `developer_instructions` | the seat's body, rewritten by the rules above. Required, not blank (`agent_role_config.rs:134-157`). |
| `sandbox_mode = "read-only"` | the seats whose description says *does not edit*, *no edits* or *Reports only*: the five reviewers and auditors (`accessibility-reviewer`, `architecture-reviewer`, `code-reviewer`, `ux-auditor`, `visual-reviewer`). `sandbox_mode` is a config field (`config/src/config_toml.rs:235`) and a role file carries the whole config surface alongside its three own keys (`agent_role_config.rs:20-28`); the value is spelled `read-only` (`protocol/src/config_types.rs:102-112`). |
| `model`, `model_reasoning_effort` | the table below (`config_toml.rs:179,414`). |

Not carried: `tools:` (the role file's keys read above include no tool allowlist), `effort` as a Claude key, and `experimental`. The seat's reading limits and "report, do not edit" text stay in its body.

A role's `<plugin-root>` is resolved the same way as in skills: to the install path with `--install`, else left with a note at the top of the instructions.

### Models

A Codex session runs on five allowed models, never a Claude one and never any other. The table is `MODEL_TABLE` in `scripts/build-codex.sh`, in one place: four seat kinds, each on one gateway model (`{"*": model}`), and `ALLOWED` is the five ids. A seat's Claude `model:` pin is upstream metadata and picks nothing. Its `effort:` carries over as `model_reasoning_effort` when the model accepts it, and is rounded up when it does not (below); the values are `ReasoningEffort`'s, `protocol/src/openai_models.rs:75-88`, and a seat with no `effort:` gets none. Role fields: `model` is `config/src/config_toml.rs:179`, `model_reasoning_effort` is `:414`.

Reviewed November 27, 2026 against the public Gateway catalog, https://ai-gateway.vercel.sh/v1/models (519 models; Vercel documents the endpoint and its `reasoning_options` at https://vercel.com/docs/ai-gateway/models-and-providers). Prices are USD per 1M input / output tokens; efforts are the catalog's `reasoning_options.effort.values`.

| seat kind | seats | model | price | efforts accepted |
|---|---|---|---|---|
| deep engineering and UI builders | 30: the auth, payments, accounting, data, platform and long-horizon builders, and `react-ui-builder`, `svelte-ui-builder`, `hono-ui-builder`, `web-components-builder`, `extension-builder`, `motion-designer` | `deepseek/deepseek-v4.1-flash` | `$0.30` / `$1.20` | `none low high max` |
| test writer and code reviewer | 2: `code-reviewer`, `test-writer` | `zai/glm-5.3` | `$1.40` / `$4.40` | `low high max` |
| planning and architecture review | 2: `planner`, `architecture-reviewer` | `moonshotai/kimi-k3.1-pro` | `$2.00` / `$10.00` | `low high max` |
| visual review and lighter repeated work | 7: `conversion-copywriter`, `ux-auditor`, `visual-reviewer`, `accessibility-reviewer`, `dispatch-auditor`, `toolchain-engineer`, `vercel-perf-optimizer` | `zai/glm-5.3-flash` | `$0.15` / `$0.50` | `low high max` |

The five allowed models, all open-weights with tool calls and structured output in the catalog: `deepseek/deepseek-v4.1-flash` (1,048,576 tokens of context, images and PDFs in), `zai/glm-5.3-flash` (1,000,000, images and video in, `$0.15` / `$0.50`), `zai/glm-5.3` (1,000,000, text only, `$1.40` / `$4.40`), `moonshotai/kimi-k3.1-pro` (1,000,000, images in) and `moonshotai/kimi-k3` (1,000,000, images, PDFs and video in, `$3.00` / `$15.00`). Why each group sits where it does:

- The DeepSeek group is the deep builders and the UI builders. The UI builders, `motion-designer` among them, work from screenshots and product art, and DeepSeek V4.1 Flash takes images at `$0.30` / `$1.20`; GLM 5.3 is text only and dearer on both sides, so it gains them nothing.
- `code-reviewer` and `test-writer` sit on GLM 5.3. They check the DeepSeek builders' code, so they stay on another family, and reading code and writing tests needs no image input, so text only is enough.
- Kimi K3.1 Pro is kept only where its reported long-horizon results matter most and calls are fewest: planning, whose mistakes propagate into every slice, and architecture review, kept on a family apart from the DeepSeek builders.
- The visual seats and the lighter repeated work sit on GLM 5.3 Flash, the cheapest allowed model, and it takes images, which `visual-reviewer` and the other screen-facing seats read.
- `moonshotai/kimi-k3` is allowed and takes no seat. It is dearer than K3.1 Pro on both sides and is the older model. It stays in the set so a table row can move to it without a code change.

`--check` fails a role whose `model` is not one of the five, so a MiniMax, Muse Ember, GPT-Sol or snapshot DeepSeek model there fails. A role on `moonshotai/kimi-k3` passes that test and fails the next one, because it is not the table's model for its seat.

Sources: https://api-docs.deepseek.com/updates/ and https://api-docs.deepseek.com/news/news261017/ (DeepSeek), https://platform.kimi.com/docs/guide/kimi-k3-1-pro-quickstart (Kimi). The catalog is the source for the GLM rows, with no vendor page behind them: re-read the `zai/glm-5.3` and `zai/glm-5.3-flash` rows of the catalog when the table is reviewed. The catalog's headline benchmark numbers came from different harnesses, so they inform the choice rather than prove seat quality; a live smoke call proves a model accepts an effort, not how well it works. This table is not a live-compatibility record: the build checks it offline.

`MODEL_EFFORTS` lists each allowed model's supported efforts, one row per model. No allowed model accepts `medium` (GLM and Kimi take `low high max`; DeepSeek adds `none`), so the build resolves each seat's pin against its model's set: the pin is kept when accepted, and otherwise the nearest accepted value above it is used (`medium` to `high`, `minimal` to `low`, `xhigh` to `max`; a `none` pin becomes `low` on every model but DeepSeek, so reasoning comes on). Each adjusted seat prints one line, for example `build-codex: agents/dispatch-auditor.md: effort 'medium' -> 'high' (zai/glm-5.3-flash accepts low, high, max)`. The build fails, naming the set, when the pin is not a `ReasoningEffort` value, or when no accepted value sits at or above it, so it never ships an effort the gateway would reject. The seat files are not edited: the pin is upstream metadata, and the role file's `model_reasoning_effort` carries the resolved value. `--check` holds a built role's model and effort to the same table, and to the value the source seat's pin resolves to.

Every seat is listed once. A seat in no kind, a name with no seat file, a seat listed twice, a kind whose model is not one of the five allowed, and an allowed model with no `MODEL_EFFORTS` row all fail the build, so a new seat has to be placed before verify passes. `--check` also fails when a Claude model name appears anywhere in the build (scripts, seat files and `ROSTER.md` included): `claude-opus`, `claude-sonnet`, `claude-haiku` or `claude-fable`, or a capitalised Opus, Sonnet, Haiku or Fable. In documents, `ROSTER.md`'s model section, from the *Model tiers* heading through the paragraph starting "Fable 5 is the premium tier", is replaced by a table generated from `MODEL_TABLE` and `MODEL_EFFORTS`, one row per seat kind. The build fails, naming both anchors, when either anchor is missing, appears twice or comes out of order, or when a heading sits between them; and `--check` fails a built `ROSTER.md` whose model section is not the one `MODEL_TABLE` gives. Elsewhere in documents, a Claude model id becomes a fixed gateway model (`deepseek/deepseek-v4.1-flash` for Opus, `zai/glm-5.3` for Sonnet, `zai/glm-5.3-flash` for Haiku), and a display name becomes `a model`.

## Hooks

Codex runs hooks of the same wire shape as Claude Code: a command reads the event as JSON on stdin and answers with an exit status and JSON on stdout. Exit status 2 with a reason on stderr blocks a `PreToolUse` call (`hooks/src/events/pre_tool_use.rs:268-284`). The events a plugin's `hooks` file may declare (`protocol/src/hooks.rs:9-38`) include `SubagentStart` and `SubagentStop` as well as `SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PreCompact`, `PostCompact`, `SessionEnd`, `Stop` and `Interrupt`. The file is `{"description": ..., "hooks": {Event: [{"matcher": ..., "hooks": [{"type": "command", "command": ..., "timeout": seconds}]}]}}` (`config/src/hook_config.rs:12-19`, `protocol/src/hooks.rs:140-172`).

Every hook command is `bash "${PLUGIN_ROOT}/hooks/codex-adapter.sh" <Event> <hook> [args] "${PLUGIN_ROOT}"`. The adapter reshapes the payload, runs `hooks/<hook>.sh` unchanged, and reshapes what comes back.

### What the adapter changes

On the way in:

| Codex sends | the script reads | source |
|---|---|---|
| a `spawn_agent` call, `tool_name: "spawn_agent"`, `tool_input` the call's arguments | `tool_input.subagent_type` from `agent_type`, `prompt` from `message`, `description` from `task_name` | name and arguments: `core/src/tools/registry.rs:1217-1234`, `multi_agents/spawn.rs:229-238`, `multi_agents_v2/spawn.rs:201-211` |
| a shell call, `tool_name: "Bash"`, `tool_input.command` | unchanged | `hook_names.rs:54-56`, `unified_exec/exec_command.rs:331-342` |
| an edit, `tool_name: "apply_patch"`, `tool_input.command` the patch text | unchanged. The matcher `Write\|Edit\|Bash` still selects it, because `Write` and `Edit` are matcher aliases of `apply_patch`. | `hook_names.rs:34-39`, `handlers/apply_patch.rs:370-375` |
| a shell command that only reads a lead, designer, brainstorm or brief `SKILL.md` (`cat`, `head`, `tail`, `nl`, `bat`, `sed -n` with a bare or quoted range), one path, bare or in single or double quotes. A `;`, `&&`, pipe, redirect, `$`, backtick, backslash or second argument anywhere means it is not a read. | for `require-lead` only, a `Read` of that file; it still checks the path is the plugin's own. Every other hook gets the `Bash` call, so `brainstorm-guard` lets it through as a read-only command | the scripts' own test for "the contract was loaded" |
| `transcript_path`, which is nullable | a shadow transcript the adapter keeps, in the shape the two transcript gates scan | `hooks/src/schema.rs:279-297` |

On the way out: an `updatedInput` from `check-handoff` gets `permissionDecision: "allow"` beside it, because Codex rejects an `updatedInput` without it (`hooks/src/engine/output_parser.rs:441-457`) and Claude Code did not need it; and the changed `prompt` goes back into `message` on a copy of the call's original arguments, so no argument Codex did not expect is added (`multi_agents_v2/spawn.rs:201` denies unknown fields). Exit status, stderr and every other line of JSON pass through. Hook output is read the same way in both: `additionalContext` and `systemMessage` on `SessionStart` (`schema.rs:385-404`), `decision: "block"` with a `reason` on `Stop` and `SubagentStop` (`schema.rs:452-480`).

### The mapping

| kru hook | Claude Code event and matcher | Codex event and matcher | status |
|---|---|---|---|
| `setup-nudge` | `SessionStart` `startup` | `SessionStart` `startup` | ported |
| `lead-first` | `SessionStart` `startup\|clear\|resume\|compact\|fork` | the same; Codex's sources are `startup`, `resume`, `clear`, `compact`, `fork` (`hooks/src/events/session_start.rs:24-40`) | ported |
| `store-sync start` | `SessionStart` | `SessionStart` | ported |
| `store-sync stop` | `Stop` | `Stop` (matchers are ignored on `Stop`, `hooks/src/events/common.rs:129-149`) | ported |
| `nudge-audit` | `Stop` | `Stop` | ported |
| `check-handoff` | `PreToolUse` `Agent` | `PreToolUse` `spawn_agent` | ported, payload and output reshaped as above |
| `log-dispatch` | `PostToolUse` `Agent` | `PostToolUse` `spawn_agent` | ported, payload reshaped as above |
| `log-return` | `SubagentStop` | `SubagentStop`. Codex sends the role name as `agent_type`, `last_assistant_message`, `agent_transcript_path` and `stop_hook_active`, the fields the script reads (`schema.rs:606-623`). | ported |
| `require-lead` | `PreToolUse` `*` | `PreToolUse` `*` | ported; its transcript scan reads the shadow transcript |
| `brainstorm-guard` | `PreToolUse` `Write\|Edit\|NotebookEdit\|Bash` | `PreToolUse` `Write\|Edit\|Bash`; `NotebookEdit` has no Codex tool | ported; its transcript scan reads the shadow transcript |
| (adapter) `record-prompt` | n/a | `UserPromptSubmit` (`schema.rs:567-584`) | new; writes the shadow transcript |
| (adapter) `record-read` | n/a | `PostToolUse` `Bash`. A finished shell call sends `tool_name: "Bash"` and `tool_input.command` (`core/src/tools/handlers/unified_exec.rs:131-149`, `core/src/tools/context.rs:496-513`, `hooks/src/schema.rs:324-343`), and a call a `PreToolUse` hook refused never runs | new; writes the shadow transcript |
| `check-task-tools` | `SessionStart` `startup` | none | dropped: it warns that Claude Code's task tools are switched off, and Codex has no such switch (its worklist tool is `update_plan`) |

`readonly-bash.sh` is sourced by two of the scripts and is not a hook. The tests for the ported hooks are in `hooks/codex-adapter.test.sh`, one section each, run with payloads shaped like the ones above.

### The shadow transcript

`require-lead` and `brainstorm-guard` decide from the session's transcript: whether the lead contract was loaded, whether a brainstorm is locked. The gates parse Claude Code's transcript lines. Codex's `transcript_path` is nullable (`schema.rs:287`) and its line format was not read for this build. Rather than drop the two gates, the adapter keeps the facts they read in a file of its own, `tmp/codex-transcripts/<session>.jsonl` under the kru home:

- `record-prompt`, on every `UserPromptSubmit`, appends the prompt as a user line. A `$kru:<skill>` mention of a skill the plugin ships also leaves the `<command-name>/kru:<skill></command-name>` tag a slash command would have, which is what the gates look for: `$kru:lead` and `$kru:designer` load the lead contract, `$kru:brainstorm` locks writes, and any other kru skill run is exempt from the lead gate while it is the latest prompt, as on Claude Code.
- `record-read`, on every `PostToolUse` for `Bash`, appends a `Read` line for a shell read of a skill file. It fires only after the call has run, so a read that any hook refused is never recorded.

The scripts then run unchanged on a transcript that has what they scan for. A skill loaded some other way, such as the model opening the file through a tool the adapter does not recognise, is not seen, and the lead gate then fires once, as the first call of any unloaded session does; its message says what to load. **Unverified**: the shadow transcript has not been exercised against a live session's event order.

## What does not carry over

- **Hook trust.** A plugin's hook commands must be trusted before they run (`hooks/src/engine/command_runner.rs:230-249`). The state is stored per hook in the config (`config/src/hook_config.rs:29-38`), which the installer does not edit. The approval holds a hash of every file in the plugin, checked before each hook runs; when it differs the hook is skipped with "plugin contents changed; hook approval required" (`hooks/src/engine/plugin_trust.rs:28-49`, `hooks/src/engine/plugin_fingerprint.rs`). So every install that changed the build needs the hooks approved again in Codex, and `--install` says so.
- **Plugin activation.** Described under *Layout*: two lines in `config.toml`.
- **Plugin options.** The Claude plugin's settings screen (`KRU_STORE_REPO` and the four `KRU_NO_*` switches) has no counterpart; export the same variables. `scripts/kru-store.sh` already honours them.
- **The repo sheet.** `skills/setup` writes the sheet to `.claude/CLAUDE.md`, which Codex does not load on its own. The skills that read it still read that path.
- **Tool allowlists.** A seat's `tools:` line does not become a restriction. The read-only seats get a sandbox instead. Reviewers are told to write their report under `$TMPDIR/kru-review`, which a read-only sandbox may refuse. **Unverified.**
- **`reflect` and `text-fix`.** They stop with a notice, as above.
- **Skill text about Claude Code.** Rewritten mechanically; see *Rewrite rules*.
- **A live run.** Nothing here has been run in a Codex session. What is checked is what a build can check: the manifest parses, every skill folder name matches its frontmatter, every role file parses as TOML and carries a name, description and instructions, no `CLAUDE_PLUGIN_ROOT`, Claude Code tool name or Claude model name is left in the files `--check` scans (listed after this section), and every plugin-root path that resolves in the source resolves in the build. The hook tests, `hooks/codex-adapter.test.sh` among them, are not part of `--check`; `scripts/verify.sh` runs them in a step of their own.
- **Hook messages (known gap).** The adapter passes hook stdout and stderr through as the scripts write them, so the `SessionStart` context and the block reasons the model reads still use Claude Code terms: `Read`, `Grep` and `Glob` as tool names, `kru:lead` and `kru:designer` as skills to invoke, and `/kru:` commands. A Codex model has to map them to `$kru:lead` and its own tools. Nothing checks this output.

`--check` scans skills, references, the root documents, the role files and the manifests for `CLAUDE_PLUGIN_ROOT` and tool names. `hooks/` and `scripts/` are programs run as they are, and `agents/` is data they read, so they are not scanned for those two; the model-name check covers the whole tree.

## The fx build

`scripts/build-codex.sh --target fx` builds the same skills and seats for [fx](https://github.com/vercel-labs/fx), Vercel Labs' coding agent, which Sky runs as its third runtime. It is the same script and shares `MODEL_TABLE`'s four seat kinds, while mapping those seat kinds onto Gemini 4 models (`FX_KIND_MODEL`, `FX_MODEL_EFFORTS`) for fx v0.0.20's Google AI Ultra provider (`fx login google` + `fx acp --provider google`). A seat or skill added upstream reaches both targets after one merge and a rebuild, and a seat with no place in `MODEL_TABLE` fails both builds. Source lines are in fx at tag `v0.0.20` under `src/`.

```
scripts/build-codex.sh --target fx <out-dir>       build the fx tree
scripts/build-codex.sh --target fx --install <home> skills into <home>/.fx/skills, seats into <home>/.fx/agents,
                                                   support files into <home>/.fx/kru, rules into <home>/.fx/AGENTS.md
scripts/build-codex.sh --target fx --fx-home <dir> same install directly into <dir> (for when $FX_HOME is set)
scripts/build-codex.sh --target fx --check <dir>   the checks verify runs on an fx build
scripts/build-codex.sh --target fx --verify        build into a temp dir, check it, remove it
```

fx loads no plugin. It reads skills from folders, agent profiles from folders and instructions from `AGENTS.md`, so the build writes those.

### Layout

| kru path | fx path | why |
|---|---|---|
| `skills/<name>/` | `<home>/.fx/skills/kru-<name>/`, and again in `<home>/.fx/kru/skills/<name>/` | fx's global root `~/.fx/skills` is scanned one folder deep, each folder holding a `SKILL.md` (`builtins/skills.zig:19-34`, `core/skills/skill_runtime.zig` `appendSkillsFromDir`). The model sees the frontmatter `name`, here `kru:<name>`; the folder name is only the fallback when there is no frontmatter. The second copy is the one the skills' own paths (`skills/brief/SKILL.md`, `<root>/skills/...`) resolve in; fx does not scan it. |
| `agents/<seat>.md` | `<home>/.fx/agents/<seat>/profile.json` and `prompt.md` | A profile is a folder with those two files, found in `~/.fx/agents` first, then the repository's `.fx/agents` (`core/profiles/profiles.zig:1-12`). `prompt.md` is added to fx's own system prompt (`prompt: "append"`, `profiles.zig` `systemPrompt`). |
| `agents/<seat>.md` | `<home>/.fx/kru/agents/<seat>.md`, cut to `name`, `description` and `tools` | Skills refer to `agents/<seat>.md`. Not read by fx. |
| `references/`, `ROSTER.md`, `SOURCES.md`, `TRACKER.md`, `PREFERENCES.md`, `scripts/kru-store.sh`, `scripts/kru-merge-lines.sh`, `scripts/asset/`, `hooks/*.sh`, `LICENSE`, `NOTICE`, `VERSION` | `<home>/.fx/kru/` | What the skills point at. The hook scripts are there so the paths resolve; nothing runs them. |
| the hook rules | the kru section of `<home>/.fx/AGENTS.md`, between `<!-- kru-codex-build:start -->` and `<!-- kru-codex-build:end -->` | fx follows `~/.fx/AGENTS.md` (`README.md:85`). The install replaces the section, appends it when it is not there and leaves the rest of the file. |

`<home>` is the folder fx treats as home: fx's folder is `$FX_HOME`, or `~/.fx` when that is unset (`core/shared/profile_paths.zig`). When Sky sets `FX_HOME` (for example to deliver `google-auth.json`), install directly into it with `--fx-home "${FX_HOME:-$HOME/.fx}"`.

### Skills

A skill's frontmatter is cut to `name: kru:<name>` and `description: "<text>"`. fx reads a quoted value as written, with no escape processing, and takes a control byte as an invalid skill (`core/skills/skill_contract.zig` `parseRecognizedValue`, `invalidTextCause`), so the description is one line inside plain double quotes, not a JSON string. A name is anything without a `/` or `\` up to 256 bytes (`invalidSkillNameCause`, `validateManagedSkillName`), so the `kru:` prefix is a valid name.

A skill is called with `$kru:<name>` in a message. fx matches the mention against each skill's name, longest first, and the name ends at the first character that is not a letter, digit, `_` or `-` (`skill_runtime.zig` `collectExplicitSkillSelections`, `matchesSigilSkillAt`, `isSkillNameContinuation`). That is the form the Codex build already writes, so `/kru:<skill>` becomes `$kru:<skill>` in both.

**Manual-only skills.** fx reads no `disable-model-invocation` and has no per-skill policy file, so a manual-only skill cannot be kept off the model's own initiative. The build says so in the skill's description, which the model reads in its skill list: `Manual only: run it only when the user calls $kru:<name> by name, never on your own.` That is an instruction the model may not follow, not a switch.

**`reflect` and `text-fix`** start a nested `claude -p`, and an fx session has no Claude login. Their body is replaced with a notice to say so and stop, as on Codex.

### Rewrite rules

The same pass as the Codex build, with fx's names. fx's tools are `glob_files`, `grep_files`, `read_file`, `write_file`, `edit_file`, `web_fetch`, `web_search`, `shell`, `install_skill`, `subagent`, `ask_user_question` and `read_tool_result`, with `skill`, `capability_search` and `mcp_select_tool` behind `toolbox` (`core/config/tool_placement.zig`, `core/tooling/toolbox.zig:32`).

| Claude Code | fx |
|---|---|
| `Agent`, `SendMessage`, `TaskOutput`, `TaskStop` | `subagent` (below) |
| `Bash` | `shell` |
| `Read`, `Grep`, `Glob` | `read_file`, `grep_files`, `glob_files` |
| `Edit`, `Write` | `edit_file`, `write_file` |
| `WebFetch`, `WebSearch` | `web_fetch`, `web_search` |
| `AskUserQuestion`, `Skill`, `ToolSearch` | `ask_user_question`, `skill`, `capability_search` |
| `TaskCreate`, `TaskUpdate`, `TaskList`, `TaskGet`, `TodoWrite` | "a written worklist": fx has no worklist tool |
| `subagent_type` | `profile` |
| `/kru:<skill>` | `$kru:<skill>` |
| `${CLAUDE_PLUGIN_ROOT}` | `<home>/.fx/kru` once installed, `<plugin-root>` in a plain build |
| a Claude model id or name | as in the Codex build |

`--check` fails on any of these names left in what the model reads, as on Codex.

### Delegation

One tool, `subagent`, does what `spawn_agent`, `send_input`, `wait_agent` and `close_agent` do on Codex (`builtins/tools.zig:188-204`). Its `action` is `message`, `wait`, `status`, `stop` or `close`. `message` starts the subagent named by `agent` (a lowercase name the caller picks) or sends it a message, and takes `message` (the task), `instructions`, `report`, `model`, `effort` and `profile`; `profile` names the seat for a new subagent. A report arrives on its own when the subagent's work ends. Dispatch wording in the skills is rewritten to the tool name, and the AGENTS.md section says how a seat is started: `action` `message`, `profile` the seat's name.

### Seats

A profile's keys are `description` (required), `model`, `effort`, `permission_mode`, `tools`, `mcp_servers` and `prompt` (`append` or `replace`), and a name is lowercase letters, digits, `-` or `_` up to 64 (`profiles.zig:168`, `:197`). The build writes `description`, `model`, `effort`, `tools` and `prompt`.

- **Model and effort.** Each seat kind maps through `FX_KIND_MODEL` onto one of the three Gemini 4 models in fx v0.0.20's Google plan-route catalog (`gateway/google_gemini_models.zig`): `gemini-4-hydrogen` (`low`, `medium`, `high`, `xhigh`) for deep engineering and UI builders, `gemini-4-neon` (`low`, `medium`, `high`, `xhigh`) for planning, architecture review, test writing and code review, and `gemini-4-carbon` (`low`, `medium`, `high`) for visual review and lighter repeated work. Bare Gemini 4 ids match `--provider google` directly and also match `google/gemini-4-*` on AI Gateway via `core/subagent/model_score.zig` (`fuzzyModelScore`'s `/` suffix bonus). Every current seat's `effort:` pin is accepted natively by its Gemini 4 model, including `medium`.
- **`permission_mode`** is `ask`, `auto` or `full-access` (`types.zig:2952-2975`). None of them is read-only, and a repository's own profile cannot set one (`profiles.zig:224-229`), so the build sets none: a seat runs under the mode of the session that started it, which in Sky is `--ask`.
- **Tools.** `tools` decides the seat's tools; `*` is every tool and `!name` removes one (`profiles.zig:253-298`). A builder is `["*", "!subagent", "!ask_user_question"]`: a seat never dispatches and has no user to ask. The five seats the Codex build gives a read-only sandbox (`code-reviewer`, `architecture-reviewer`, `ux-auditor`, `visual-reviewer`, `accessibility-reviewer`) get `read_file`, `grep_files`, `glob_files`, `shell`, `web_fetch`, `web_search`, `skill`, `capability_search`, `mcp_select_tool` and `read_tool_result`: no `write_file`, `edit_file`, `install_skill` or `subagent`. `shell` stays because a reviewer runs the tests, so this is not a sandbox: the seat's prompt adds that it writes no file and runs no command that changes one.
- **MCP.** `mcp_servers` is left out, so a seat has its parent's servers (`profiles.zig` `allowsMcpServer`).
- **Tool names a seat's own `tools:` line carries** (`Read`, `mcp__chrome-devtools__*`) do not carry over, as on Codex.

### Hooks

fx v0.0.20 added a full user-hook host (`core/hooks_host/loader.zig`, `hooks/event.zig`, wired into `acp/server.zig` and `acp/prompt.zig`) that loads `$FX_HOME/hooks.json` and `.fx/hooks.json` across 24 lifecycle events (`SessionStart`, `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `Stop`, `SubagentStart`, `SubagentStop`, etc.). Every hook file requires its `hooksSha256` to be approved in `$FX_HOME/hooks-trust.json` (`core/hooks_host/trust.zig` `decide`), and profile `hooks.json` must be owner-writable only (`0600`). kru's hooks are not yet wired into `$FX_HOME/hooks.json` (planned follow-up); until then, the rules stay in `AGENTS.md`:

| kru hook | what it did | on fx |
|---|---|---|
| `lead-first`, `require-lead` | block the first tool call until `kru:lead` or `kru:designer` is loaded | not enforced; the AGENTS.md section says to load it first |
| `check-handoff` | refuse a seat brief that carries a line number, a restated rule or a hedge | not enforced; the section names the handoff contract in the lead skill |
| `brainstorm-guard` | refuse writes from a brainstorm until the user unlocks | not enforced; the section says to write nothing until the unlock |
| `log-dispatch`, `log-return`, `nudge-audit` | keep the dispatch ledger and have `dispatch-auditor` audit it at the end of a turn | missing; `dispatch-auditor` still exists as a profile, and nothing starts it |
| `store-sync` | clone, restore and push the store | missing |
| `setup-nudge` | remind a repo with no sheet to run setup | missing |
| `check-task-tools` | warn when Claude Code's task tools are off | not needed |

### What was run

fx v0.0.18 (`fx-linux-x86_64.tar.gz`, checked against its `.sha256`) was run with `HOME` set to an install of this build, with no gateway key in its environment. fx has no command that lists skills or profiles; two things do it without a model call: the interactive `/skills` command, which prints `Skills 119` and each `kru:<name>` as `fx · Global`, and `fx --profile <name>`, which names every profile it found when the name is wrong. All 41 seat profiles start (`fx --profile <seat>` reaches the sign-in screen with no profile error). Not run: a model turn, so nothing here shows a seat's prompt or tool list working, `$kru:<skill>` being picked from a message, or `subagent` starting a seat with `profile`; those rest on the source lines above.

### What does not carry over

- Every hook, as above.
- A way to keep a manual-only skill off the model's own initiative.
- A read-only mode for the review seats: a tool list that leaves out the writing tools, with `shell` still there.
- A worklist tool: the skills' worklist wording is a written list.
- A per-seat tool list from the seat's own `tools:` line, as on Codex.
