# Wiring MCP servers and plugins — three that fail with no error

Step 1c of `${CLAUDE_PLUGIN_ROOT}/skills/setup/SKILL.md`, after the scope rule.

- **The name is the namespace.** Several seats name `mcp__context7__resolve-library-id` /
  `query-docs` in their own tool lists, so Context7 has to be registered under the bare name
  `context7` (user scope, http `https://mcp.context7.com/mcp`). The official plugin namespaces it to
  `mcp__plugin_context7_context7__*` and the claude.ai connector to `mcp__claude_ai_Context7__*` —
  either leaves those seats holding entries that resolve to nothing. The Svelte seats name
  `mcp__svelte__*` the same way, and the `svelte@svelte` plugin namespaces its server to
  `mcp__plugin_svelte_svelte__*` — a Svelte repo registers a bare `svelte` entry in its `.mcp.json`
  (http `https://mcp.svelte.dev/mcp`).
- **A permission allowlist entry is coupled to that same prefix.** Moving a server between plugin,
  connector and local scope dead-letters every rule naming it: the rule stops matching, nothing
  errors, and the user is re-prompted forever. Re-point the allowlist in the same change that moves
  the server, never after.
- **A language server is not its compiler.** `typescript-lsp@claude-plugins-official` declares
  `lspServers` and ships no binary, so it stays inert until `typescript-language-server` is on PATH.
  Verify with an `initialize` handshake — `--version` answers from the compiler and tells you
  nothing about the server. Where a global TypeScript feeds it, pin `typescript@6`: bare `latest`
  resolves to 7.x, the native port, whose `lib/` carries no `tsserver.js`, leaving the stale
  `tsserver` shim on PATH and the LSP nothing to drive. Project-local TypeScript, which the language
  server prefers, is unaffected.

Where an http remote and a stdio `npx -y <pkg>@latest` serve the same server, take the remote — the
stdio form spawns a process per session and re-resolves `@latest` on every start.
