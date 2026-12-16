# Retry and interrupt a read

Save as `core.ts` in a Node ESM fixture with the [pinned version](SKILL.md), TypeScript and Node types. Compile with strict NodeNext settings targeting ES2023 and run the emitted module with a test timeout. The lease log must alternate open and close even when the operation dies.

```ts
import { strict as assert } from "node:assert"
import { Deferred, Effect, Exit, Fiber } from "effect"

type ReadError = { _tag: "Busy" } | { _tag: "Missing" }
const read = (attempt: Effect.Effect<string, ReadError>, log: string[]) =>
  Effect.acquireUseRelease(
    Effect.sync(() => { log.push("open") }),
    () => attempt,
    () => Effect.sync(() => { log.push("close") })
  ).pipe(Effect.retry({ times: 2, while: e => e._tag === "Busy" }))

await Effect.runPromise(Effect.gen(function* () {
  for (const tag of ["Busy", "Missing"] as const) {
    const log: string[] = []
    const error = yield* Effect.flip(read(Effect.fail({ _tag: tag }), log))
    assert.equal(error._tag, tag)
    assert.deepEqual(log, Array(tag === "Busy" ? 3 : 1).fill(["open", "close"]).flat())
  }

  let calls = 0
  const recovered: string[] = []
  const flaky = Effect.suspend(() => ++calls === 1
    ? Effect.fail({ _tag: "Busy" } as const)
    : Effect.succeed("ok"))
  assert.equal(yield* read(flaky, recovered), "ok")
  assert.deepEqual(recovered, ["open", "close", "open", "close"])

  const defect: string[] = []
  const exit = yield* Effect.exit(read(Effect.die("bug"), defect))
  assert.ok(Exit.hasDies(exit))
  assert.deepEqual(defect, ["open", "close"])

  const started = yield* Deferred.make<void>()
  const stopped: string[] = []
  const blocked = Deferred.succeed(started, undefined).pipe(Effect.andThen(Effect.never))
  const fiber = yield* Effect.forkChild(read(blocked, stopped))
  yield* Deferred.await(started)
  yield* Fiber.interrupt(fiber)
  assert.ok(Exit.hasInterrupts(yield* Fiber.await(fiber)))
  assert.deepEqual(stopped, ["open", "close"])
}))
```
