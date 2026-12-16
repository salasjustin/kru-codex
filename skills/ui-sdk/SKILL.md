---
name: ui-sdk
description: "Vercel Labs UI SDK (@ui-sdk/*). Use to choose, integrate or test components in an installed framework adapter. For custom slots and behavior use ui-sdk-primitives. AI SDK and json-render are separate libraries."
user-invocable: false
---

Reproduced on **`@ui-sdk/react@0.1.0-beta.25`** (npm `latest`, 2026-12-16) with `@ui-sdk/core@0.1.0-beta.25` and `react@19.3.1`. Re-verify after a beta or minor bump.

## Choose the interaction before the parts

Resolve the workspace's [UI SDK](https://github.com/vercel-labs/ui) adapter and core together. Follow the adapter's installed `docs/llms.txt` to the component page, then check the subpath export. Match the host framework. The example below uses React.

A tab switches the panel in place. If selection would trigger expensive work, make activation manual and start the work on selection. A focus handler would fetch every panel a keyboard user passes. For a route, let the URL own selection and check Back. For controlled tabs, refuse a change by both calling `details.cancel()` in `onValueChange` and keeping the old `value`. Keeping the old `value` without `details.cancel()` leaves `select()` returning `true` and triggers a late-value dev warning (throwing under `__UI_SDK_STRICT__`), while `details.cancel()` alone cannot override a new `value` the owner supplies.

## Example · manual report selection

Use stable values for each pair. Give the list a name. Specify an initial value when rendering panels before the list on the server, since the first enabled tab is unknown there.

```tsx
import { Tabs, TabsList, TabsPanel, TabsTab } from "@ui-sdk/react/tabs"

export function Reports() {
  return <Tabs defaultValue="week" activation="manual">
    <TabsList aria-label="Report period">
      <TabsTab value="week">Week</TabsTab>
      <TabsTab value="year">Year</TabsTab>
    </TabsList>
    <TabsPanel value="week">Weekly totals</TabsPanel>
    <TabsPanel value="year">Annual totals</TabsPanel>
  </Tabs>
}
```

## Check focus and selection independently

Focus Week and press Right. Year receives focus while Week stays selected and Weekly totals stays visible. Enter selects Year. Follow `aria-controls` from the selected tab to the visible panel and check its content. Set `orientation="vertical"` on `Tabs` and repeat with Down.

To test cancellation, keep the example uncontrolled with `defaultValue`. Call `details.cancel()` in `onValueChange` for the first attempt to select Year. Check that Week stays selected and that the next Enter selects Year. With a controlled value, a missing state update could make a broken cancellation test pass.

Style the exposed states with the project's tokens. If a wrapper loses these behaviors, compare with the unwrapped [Tabs](https://ui-sdk.dev/docs/react/components/tabs) first, then use `ui-sdk-primitives` to isolate the failing part.
