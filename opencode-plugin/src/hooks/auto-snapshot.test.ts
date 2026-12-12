import { test } from "node:test"
import assert from "node:assert/strict"
import { autoSnapshotHooks, type AutoSnapshotEvent } from "./auto-snapshot.js"

test("captures before compaction and releases only the matching post event", async () => {
  const calls: [AutoSnapshotEvent, object][] = []
  const hooks = autoSnapshotHooks("/worktree", async (event, payload) => {
    calls.push([event, payload])
    return event === "opencode-pre" ? "compaction-a" : ""
  })
  const pre = hooks["experimental.session.compacting"]!
  const post = hooks.event!
  const output = { context: ["keep existing context"] }
  await pre({ sessionID: "ses_a" }, output)
  assert.deepEqual(output, { context: ["keep existing context"] })
  await post({ event: { type: "session.compacted", properties: { sessionID: "ses_b" } } })
  await post({ event: { type: "session.idle", properties: { sessionID: "ses_a" } } })
  assert.deepEqual(calls, [["opencode-pre", { cwd: "/worktree", session_id: "ses_a" }]])
  await post({ event: { type: "session.compacted", properties: { sessionID: "ses_a" } } })
  await post({ event: { type: "session.compacted", properties: { sessionID: "ses_a" } } })
  assert.deepEqual(calls[1], ["opencode-post", { cwd: "/worktree", session_id: "ses_a", compaction_id: "compaction-a" }])
  assert.equal(calls.length, 2)
})

test("a failed intake never interrupts OpenCode compaction", async () => {
  const failure = new Error("thrum unavailable")
  const errors: unknown[] = []
  const hooks = autoSnapshotHooks("/worktree", async () => { throw failure }, (err) => errors.push(err))
  await hooks["experimental.session.compacting"]!({ sessionID: "ses_a" }, { context: [] })
  await hooks.event!({ event: { type: "session.compacted", properties: { sessionID: "ses_a" } } })
  assert.deepEqual(errors, [failure])
})


test("a later empty pre-hook receipt clears a stale compaction", async () => {
  const calls: AutoSnapshotEvent[] = []
  const hooks = autoSnapshotHooks("/worktree", async (event) => {
    calls.push(event)
    return calls.length === 1 ? "stale-id" : ""
  })
  const pre = hooks["experimental.session.compacting"]!
  await pre({ sessionID: "ses_a" }, { context: [] })
  await pre({ sessionID: "ses_a" }, { context: [] })
  await hooks.event!({ event: { type: "session.compacted", properties: { sessionID: "ses_a" } } })
  assert.deepEqual(calls, ["opencode-pre", "opencode-pre"])
})
