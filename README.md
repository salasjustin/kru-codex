<picture>
  <source media="(prefers-color-scheme: dark)" srcset="brand/kru-header-dark.svg">
  <source media="(prefers-color-scheme: light)" srcset="brand/kru-header-light.svg">
  <img alt="kru" src="brand/kru-header-light.svg">
</picture>

*(said “crew”)*

**kru for Codex.** Your engineering department, as a Codex plugin: kru's skills, its specialist seats as agent roles, and its hooks.

This repo tracks [kru](https://github.com/ap-justin/kru), the Claude Code plugin, as its `upstream` remote. Nothing is ported by hand: `scripts/build-codex.sh` generates the Codex plugin from kru's own files, so a merge from upstream plus a rebuild brings in every new skill and seat.

## Install

You need bash, Python 3.11 or later, and `jq`. [Sign in to Codex](https://developers.openai.com/codex/auth/) with ChatGPT or an OpenAI API key and choose a GPT model your account supports. Both sign-in methods use the same plugin.

```bash
git clone https://github.com/salasjustin/kru-codex && cd kru-codex
bash scripts/build-codex.sh --install "${CODEX_HOME:-$HOME/.codex}"
```

The install puts the plugin under `~/.codex/plugins/cache/kru/kru/local` and the seat roles under `~/.codex/agents`. It leaves `config.toml` alone and prints the two lines that turn the plugin on:

```toml
[plugins."kru@kru"]
enabled = true
```

Codex lists skills by name alone. To let it pick a kru skill from what the skill is for, add these as well; they cost about 6,000 more tokens in every session:

```toml
[features]
omit_skill_descriptions = false

[skills]
max_context_tokens = 10000
```

Then approve kru's hooks in Codex. The approval is tied to the plugin's files, so approve them again after every install that changed the build; until you do, Codex skips them.

Reinstalling the same version skips the build when the roles are current. Use `--force` after a source change that keeps the version.

### Upgrading a gateway installation

Choose the native OpenAI provider and a GPT model in Codex first. An install refuses an incompatible default provider, model or endpoint in the selected home, and the top-level `profile` key Codex no longer supports. It replaces old gateway roles even at the same plugin version and leaves login and configuration files alone. Install first, then check:

```bash
bash scripts/build-codex.sh --install "${CODEX_HOME:-$HOME/.codex}"
bash scripts/build-codex.sh --check "${CODEX_HOME:-$HOME/.codex}/plugins/cache/kru/kru/local"
```

The check validates the plugin tree offline and does not read the role files in the Codex home's `agents` folder. Rerun the install to repair those. Start a fresh session to verify the model and provider of the parent and a dispatched role. The launcher controls sign-in and billing. The plugin never switches from a subscription to an API key.

### Start Codex and update kru

Start Codex with the home you installed into. With the default home, run `codex`. With another one, pass the same `CODEX_HOME` to the install and to every session:

```bash
export CODEX_HOME="$HOME/.codex-work"
bash scripts/build-codex.sh --install "$CODEX_HOME"
codex
```

The seats use the model and provider of the session that starts them. The install reads `config.toml` only, so a wrapper or flag that picks another provider at launch is yours to change.

To update, pull and install again from your clone, then approve the hooks and start a new session:

```bash
git pull --ff-only
bash scripts/build-codex.sh --install "${CODEX_HOME:-$HOME/.codex}"
```

Other commands:

```bash
bash scripts/build-codex.sh /tmp/kru-codex                        # build the plugin tree without installing
bash scripts/build-codex.sh --no-hooks --root /path /tmp/kru-codex # hooks-free bundle with a resolved plugin root
bash scripts/build-codex.sh --install "${CODEX_HOME:-$HOME/.codex}" --no-hooks # install without hooks
bash scripts/build-codex.sh --check /tmp/kru-codex                # offline checks verify runs on a build
bash scripts/build-codex.sh --live-check /tmp/kru-codex           # live check against the installed Codex CLI
bash scripts/verify.sh                                            # every check, standard and hooks-free builds included
```

## What you get

- **127 skills**, called as `$kru:<name>`. Start with `$kru:lead`, which scopes the work and routes it to the right seat using Codex 0.180.0 Multi-Agent v2 (`spawn_agent`, `followup_task`, `send_message`, `wait_agent`, `interrupt_agent`, `list_agents`) and the built-in `explorer` role. The 33 skills kru keeps manual-only run only when you call them by name, including Codex-native `$kru:reflect` and `$kru:text-fix`.
- **41 seats** as Codex agent roles, started via `spawn_agent` (`agent_type`, `task_name`, `message`, `fork_turns`). Seats that only review are refused file edits by a hook.
- **kru's hooks** (optional via `--no-hooks`): the lead gate, the handoff check, the review seats' edit gate, the brainstorm lock, the dispatch log and the store sync, run through one adapter (`hooks/codex-adapter.sh`) that keeps the rules identical to kru and rewrites hook messages into Codex tool and `$kru:` skill names.

## Models

Codex roles [inherit](https://developers.openai.com/codex/subagents/) the parent OpenAI GPT model and reasoning effort, unless `default_subagent_model` or `default_subagent_reasoning_effort` under `[agents]` in your Codex config overrides them. Role files omit `model`, `model_provider` and `model_reasoning_effort`, and no Claude or third-party model ID is written into the build. See `codex/PORTING.md` -> *Models*.

## What is missing

- A seat's tool list does not carry over. A hook refuses `apply_patch` from the review seats, but they share your session's sandbox and could still write through the shell. Start Codex with `--sandbox read-only` when a review must not touch the repo.
- Codex encrypts most briefs before hooks see them, so the handoff check and the dispatch log cover readable briefs only (`codex/PORTING.md` -> *A sealed brief*).
- kru's plugin settings screen has no counterpart: export the same `KRU_*` variables instead.
- `skills/setup` writes the repo sheet to `.agents/rules/kru.md` and repo skills to `.agents/skills/` (with a pointer in `AGENTS.md`, thin `.claude/` entry pointers, and optional `.codex/config.toml` only when needed). Because Codex auto-loads `AGENTS.md` and `.agents/skills/` but not `.agents/rules/*.md` or `.claude/CLAUDE.md`, `$kru:lead` Step 0 reads `.agents/rules/kru.md` (or legacy `.claude/CLAUDE.md`) explicitly and passes relevant repo doc and skill paths to subagents.

## Keeping up with kru

An hourly workflow (`.github/workflows/sync-upstream.yml`) does this for you. It fetches kru's `main` and, if there is anything new, merges it, runs `scripts/verify.sh`, and pushes the merge to `main`. When the merge conflicts or verify fails, it pushes nothing, opens an issue titled `Upstream sync blocked` (or comments on the open one) with the upstream sha, the failed step and the last 80 lines of its output, and fails the run. The next successful sync closes that issue. To sync at once, run *sync-upstream* from the Actions tab.

To update a Codex install by hand, run the commands below.

```bash
git fetch upstream && git merge upstream/main
bash scripts/verify.sh && bash scripts/build-codex.sh --install "${CODEX_HOME:-$HOME/.codex}"
```

This README is the one file that differs from kru's. `.gitattributes` keeps it on merges; turn that on once per clone with `git config merge.ours.driver true`. Everything Codex-specific lives in `codex/`, `scripts/build-codex*.sh` and `hooks/codex-adapter*`, which upstream never touches.

`codex/PORTING.md` has the full layout, every rewrite rule, the hook mapping and the Codex source line behind each.

## License

Same as kru: see `LICENSE` and `NOTICE`.
