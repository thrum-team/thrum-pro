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

export const COMPACT_CONTEXT_NOTICE =
  "Your role preamble was loaded into your system prompt at launch; do not read it again unless it was re-rendered since."

export function compactPreambleNotice(worktree: string, env: NodeJS.ProcessEnv = process.env): string {
  if ((env.THRUM_PREAMBLE_IN_PROMPT ?? "").trim() !== "") {
    return COMPACT_CONTEXT_NOTICE
  }
  const agent = (env.THRUM_AGENT ?? env.THRUM_NAME ?? "").trim()
  if (agent !== "") {
    return `You have been compacted. Read your role preamble at ${worktree}/.thrum/context/${agent}_preamble.md in full.`
  }
  return `You have been compacted. Read your role preamble in ${worktree}/.thrum/context/ in full.`
}

export interface SessionPromptClient {
  session: {
    prompt(options: {
      path: { id: string }
      body: { noReply?: boolean; parts: { type: "text"; text: string }[] }
    }): Promise<unknown>
  }
}

export function autoSnapshotHooks(
  worktree: string,
  handoff: Handoff = nativeHandoff(worktree),
  reportError: (err: unknown) => void = () => {},
  client?: SessionPromptClient,
  env: NodeJS.ProcessEnv = process.env,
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
      if (client) {
        void client.session.prompt({
          path: { id: sessionID },
          body: {
            noReply: true,
            parts: [{ type: "text", text: compactPreambleNotice(worktree, env) }],
          },
        }).catch(reportError)
      }
      const id = prepared.get(sessionID)
      if (!id) return
      prepared.delete(sessionID)
      void handoff("opencode-post", { cwd: worktree, session_id: sessionID, compaction_id: id }).catch(reportError)
    },
  }
}
