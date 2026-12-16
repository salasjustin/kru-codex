# An edit while a save is running

Save as `editor.ts` in a Node ESM fixture with the [pinned version](SKILL.md), TypeScript and Node types (`"types": ["node"]`). Compile with strict NodeNext settings, `exactOptionalPropertyTypes` and ES2023. Run the emitted module directly (`import.meta.main` keeps imports side-effect free). The command returns either outcome as a message, so even the offline outcome uses `resolve`. A service with an error channel would need a failure mapping.

```ts
import { strict as assert } from "node:assert"
import { Effect, Schema } from "effect"
import { Command, UiSchema } from "effect/ui"
import { Html } from "effect/ui/html"
import { Story } from "effect/ui/testing"

export const Msg = UiSchema.TaggedEnum({
  Edited: { text: Schema.String }, Submitted: {},
  Saved: { text: Schema.String }, Failed: { reason: Schema.String }
})
export class Save extends Command.Service<Save>()("editor/Save", {
  args: { text: Schema.String }, success: Msg
}) {}
export const Editor = Html.component({
  name: "Editor",
  props: Schema.Struct({}),
  model: Schema.Struct({
    draft: Schema.String, saved: Schema.String, error: Schema.String, saving: Schema.Boolean
  }),
  message: Msg
}).make({
  init: () => ({ draft: "", saved: "", error: "", saving: false }),
  update: {
    Edited: ($, { text }) => $.evolve({ draft: text }),
    Submitted: $ => $.model.saving
      ? $
      : $.evolve({ error: "", saving: true }).run(Save.make({ text: $.model.draft })),
    Saved: ($, { text }) => $.evolve({ saved: text, saving: false }),
    Failed: ($, { reason }) => $.evolve({ error: reason, saving: false })
  },
  view: (h, model) => h.section(
    h.input.attr("aria-label", "Title").value(model.draft)
      .on("input", ({ value }) => Msg.Edited({ text: value })),
    h.button.disabled(model.saving).on("click", Msg.Submitted()).children("Save"),
    model.error !== "" && h.p.attr("role", "alert").children(model.error)
  )
})

if (import.meta.main) {
  await Effect.runPromise(Effect.scoped(Effect.gen(function* () {
    const s = yield* Story.make(Editor, {})
    s.send(Msg.Edited({ text: "a" })).send(Msg.Submitted()).expectExact(Save.make({ text: "a" }))
    s.resolve(Save, Msg.Failed({ reason: "Offline" }))
    assert.equal(s.model.draft, "a")
    assert.equal(s.model.error, "Offline")
    assert.equal(s.model.saving, false)
    s.send(Msg.Submitted()).expectExact(Save.make({ text: "a" }))
    assert.equal(s.model.error, "")
    s.keepPending(Save)
    s.send(Msg.Submitted()).expectExact(Save.make({ text: "a" }))
    s.send(Msg.Edited({ text: "ab" }))
    s.resolve(Save, Msg.Saved({ text: "a" }))
    assert.equal(s.model.saved, "a")
    assert.equal(s.model.draft, "ab")
    assert.equal(s.model.saving, false)
  })))
}
```
