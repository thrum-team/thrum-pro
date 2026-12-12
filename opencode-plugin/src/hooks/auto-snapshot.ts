import type { Hooks } from "@opencode-ai/plugin"
import { execFile } from "node:child_process"

export type AutoSnapshotEvent = "opencode-pre" | "opencode-post"

type Handoff = (event: AutoSnapshotEvent, payload: object) => Promise<string>

function nativeHandoff(worktree: string): Handoff {
  return (event, payload) => new Promise((resolve, reject) => {
    const child = execFile("thrum", ["hook", "auto-snapshot", event], { cwd: worktree }, (err, stdout) => {
      if (err) reject(err)
      else resolve(stdout.trim())
    })
    child.stdin?.on("error", reject)
    child.stdin?.end(JSON.stringify(payload))
  })
}

export function autoSnapshotHooks(
  worktree: string,
  handoff: Handoff = nativeHandoff(worktree),
  reportError: (err: unknown) => void = () => {},
): Pick<Hooks, "experimental.session.compacting" | "event"> {
  const prepared = new Map<string, string>()
  return {
    "experimental.session.compacting": async ({ sessionID }) => {
      prepared.delete(sessionID)
      try {
        // The native process freezes the SQLite boundary and detaches the worker
        // before OpenCode enters the summary call.
        const id = await handoff("opencode-pre", { cwd: worktree, session_id: sessionID })
        if (id) prepared.set(sessionID, id)
      } catch (err) {
        reportError(err)
      }
    },
    event: async ({ event }) => {
      if (event.type !== "session.compacted") return
      const sessionID = event.properties.sessionID
      const id = prepared.get(sessionID)
      if (!id) return
      prepared.delete(sessionID)
      void handoff("opencode-post", { cwd: worktree, session_id: sessionID, compaction_id: id }).catch(reportError)
    },
  }
}
