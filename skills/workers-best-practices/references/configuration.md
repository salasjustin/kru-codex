# Workers Configuration and Observability

Use the project's configuration to check fields and binding declarations: `cloudflare.config.ts` in a `cf` project, or the Wrangler file plus installed `node_modules/wrangler/config-schema.json` in a project still on Wrangler. Consult current product docs when a field or compatibility requirement needs verification. Doc paths below are relative to `https://developers.cloudflare.com`.

- [Configuration](#configuration): compatibility dates, Node.js compatibility, generated types, secrets, and config format
- [Binding consistency](#binding-code-consistency): configuration and code agree
- [Observability](#observability): enable logs and traces, configure sampling, and emit structured logs

## Configuration

### Keep compatibility_date current

Set the compatibility date to today on new projects (`worker.compatibilityDate` in `cloudflare.config.ts`; Wrangler `compatibility_date`). Encourage periodic updates on existing projects to adopt new runtime behavior and fixes. Review the intervening compatibility changes and run relevant tests when advancing the date.

**Check**: the compatibility date exists and supports the affected feature with the configured flags. Recommend updates as maintenance; flag a compatibility defect when the configured date or flags do not support the required behavior.

```jsonc
// Wrangler project: wrangler.jsonc. In cloudflare.config.ts: worker.compatibilityDate / worker.compatibilityFlags
{
  "compatibility_date": "$today",  // Replace with today's date (YYYY-MM-DD)
  "compatibility_flags": ["nodejs_compat"]
}
```

**Retrieve**: current compatibility dates at `/workers/configuration/compatibility-dates/`.

### Enable nodejs_compat

The `nodejs_compat` flag enables Node.js built-in modules (`node:crypto`, `node:buffer`, `node:stream`). Many libraries require it. Missing this flag causes cryptic import errors at runtime.

**Check**: the compatibility flags include `"nodejs_compat"` (`worker.compatibilityFlags` in `cloudflare.config.ts`).

```jsonc
{
  "compatibility_flags": ["nodejs_compat"]
}
```

### Generate binding types from config

Never hand-write the `Env` interface. In a `cf` project, the Vite plugin writes `.cloudflare/types/index.d.ts` during dev and build (outside Vite, `cf workers types` writes it; run it before the typecheck), and the `cf-worker` import attribute lets TypeScript infer the Worker module, binding types, and exported classes. Include `.cloudflare` in `tsconfig.json` explicitly, since wildcard patterns skip dot-prefixed directories, and regenerate after adding or renaming a binding. In a Wrangler project, run `wrangler types` to generate it from the Wrangler config.

**Check**: no manually defined `Env` or `interface Env` that duplicates the configured bindings. Look for `satisfies ExportedHandler<Env>` pattern on the default export.

```ts
// Generated from the project config — matches the actual bindings
export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const value = await env.MY_KV.get("key");
    return new Response(value);
  },
} satisfies ExportedHandler<Env>;
```

Anti-pattern:
```ts
// Hand-written Env that drifts from actual bindings
interface Env {
  MY_KV: KVNamespace;  // What if the binding name changed?
}
```

### Store secrets in the platform secret store

Secrets must never appear in the project config or source code. Add one with `cf workers secrets update <NAME> --worker <WORKER_NAME>` (`wrangler secret put` in a Wrangler project), and access it via `env` at runtime. Non-secret config goes in `bindings.text()`/`bindings.json()` (`vars` in a Wrangler project).

**Check**: no string literals that look like API keys, tokens, or credentials. Verify `.env` is in `.gitignore` for local dev.

```jsonc
{
  "vars": {
    "API_BASE_URL": "https://api.example.com"  // Non-secret: OK in config
  }
  // Secrets set through the CLI, never in config
}
```

Anti-pattern:
```jsonc
{
  "vars": {
    "API_KEY": "sk-live-abc123..."  // Secret in version control
  }
}
```

### Use the project's config format

In a `cf` project, `cloudflare.config.ts` is the config: typed, `defineConfig()`, with `"type": "module"` in `package.json`. Do not add a Wrangler file. In a Wrangler project, prefer `wrangler.jsonc` over `wrangler.toml`: newer features are JSON-only, and JSONC supports comments for documenting config decisions.

**Check**: a `cf` project has `cloudflare.config.ts`; a Wrangler project uses `wrangler.jsonc` (or `wrangler.json`), not `wrangler.toml`.

---

### Binding-code consistency

For executable Worker examples, verify the worker name, compatibility date, and entrypoint (`worker.name`, `worker.compatibilityDate`, `worker.entrypoint` in `cloudflare.config.ts`; `name`, `compatibility_date`, `main` in Wrangler) against the project config.

1. Every `env.X` reference in code has a corresponding binding declaration in config
2. Names match exactly (case-sensitive)
3. For Durable Objects: `class_name` matches the exported class name

An unused binding alone is not a finding; establish a concrete configuration or runtime consequence before recommending a change.

For a new Durable Object class, verify its export and exported class name against the project config (`worker.exports` in `cloudflare.config.ts`; `migrations` in Wrangler).

### Place compute near regional databases

Hyperdrive connection pooling does not automatically place a Worker near its database. For multiple sequential queries to one regional database, identify the actual provider and region and configure an explicit region hint before deployment. Preserve explicit user placement choices and ask for missing region information rather than guessing from a connection hostname.

Retrieve [Workers placement](https://developers.cloudflare.com/workers/configuration/placement/index.md) for supported options and handler limitations. Use [CF's configuration mapping](https://developers.cloudflare.com/cf/wrangler/reference/index.md) for `cloudflare.config.ts`, or the installed schema for Wrangler projects. Placement affects fetch handlers, not RPC methods or named entrypoints. For unknown or multiple back-end locations, consider Smart Placement with its traffic requirements. Compare request duration on deployed Workers using representative queries and cache behavior; local development does not measure production placement.

## Observability

### Enable Workers Logs and Traces

Enable Workers Logs and Traces in the project config (`worker.observability` in `cloudflare.config.ts`; `observability` in a Wrangler file) before deploying to production. Set `observability.enabled` and `observability.traces.enabled` to `true`; the top-level setting alone does not enable traces. Use `head_sampling_rate` to control volume and cost. Use structured JSON logging — `console.log(JSON.stringify({...}))` — so logs are searchable. Use `console.error` for errors (appears at error severity in the dashboard).

**Check**: logs and traces are enabled in the target deployment environment, with neither disabled by an environment override. Check `observability.enabled`, `observability.logs.enabled`, and `observability.traces.enabled`, accounting for their defaults. Logging uses structured JSON, not string concatenation.

```jsonc
// Wrangler project; in cloudflare.config.ts the same keys sit camelCase under worker.observability
{
  "observability": {
    "enabled": true,
    "logs": { "enabled": true, "head_sampling_rate": 1 },
    "traces": { "enabled": true, "head_sampling_rate": 0.01 }
  }
}
```

```ts
// Structured JSON — searchable and filterable
console.log(JSON.stringify({ message: "incoming request", method: request.method, path: url.pathname }));

// Error severity
console.error(JSON.stringify({ message: "request failed", error: e instanceof Error ? e.message : String(e) }));
```

Anti-pattern:
```ts
// Unstructured string logs — hard to query
console.log("Got a request to " + url.pathname);
```

**Retrieve**: [Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/index.md) and [Traces](https://developers.cloudflare.com/workers/observability/traces/index.md) for current config options.
