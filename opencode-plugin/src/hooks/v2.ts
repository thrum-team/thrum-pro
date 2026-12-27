// OpenCode 2.x adapter: turns the 2.x hook payloads into the shape the 1.x
// hooks take, so both versions run the same hooks.
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import { autoSnapshotHooks } from "./auto-snapshot.js"
import { idleReminder } from "./idle-reminder.js"
import { toolHooks } from "./tool-hooks.js"

// 2.x tool names that the hooks and hooklog know by their 1.x name.
const TOOL_NAMES: Record<string, string> = { shell: "bash", patch: "apply_patch" }

// 2.x plugins have no log API, stdout can carry the server protocol, and the
// stderr of a --standalone server is discarded. Warnings and errors go to a file
// beside OpenCode's own log. Info messages are dropped.
async function log({ body }: any): Promise<void> {
  if (body.level === "info") return
  const dir = path.join(process.env.XDG_DATA_HOME || path.join(os.homedir(), ".local", "share"), "opencode", "log")
  try {
    fs.mkdirSync(dir, { recursive: true })
    fs.appendFileSync(path.join(dir, "thrum-plugin.log"), `${new Date().toISOString()} ${body.level} ${body.message}\n`)
  } catch {
    // A log failure must not stop the plugin.
  }
}

/** The parts of the 1.x client the plugin uses, built on the 2.x context. */
export function v2Client(ctx: any): any {
  return {
    app: { log },
    session: {
      // Without resume: false a synthetic message starts the agent.
      prompt: ({ path, body }: any) =>
        ctx.session.synthetic({
          sessionID: path.id,
          text: body.parts.map((part: any) => part.text).join("\n"),
          resume: !body.noReply,
        }),
    },
  }
}

/** Registers the 2.x hooks and returns the cleanup. */
export async function setupV2(ctx: any, instructions: string): Promise<() => void> {
  const client = v2Client(ctx)
  const directory: string = ctx.location.directory
  const project: string | undefined = ctx.location.project?.directory
  const worktree = project && project !== "/" ? project : directory
  const report = (err: unknown) => {
    void client.app.log({ body: { service: "opencode-thrum", level: "error", message: `auto snapshot hook: ${String(err)}` } })
  }
  const tools = toolHooks({ directory, worktree })
  const snapshots: any = autoSnapshotHooks(worktree, undefined, report, client)
  const remind: any = idleReminder(worktree)
  const call = (e: any) => ({ tool: TOOL_NAMES[e.tool] ?? e.tool, sessionID: e.sessionID, callID: e.id, args: e.input })

  // A throw here blocks the tool call, as on 1.x.
  await ctx.tool.hook("execute.before", (e: any) => tools.before(call(e), { args: e.input }))
  await ctx.tool.hook("execute.after", async (e: any) => {
    // 1.x runs the after hook only for a call that succeeded.
    if (e.status !== "completed") return
    // Our reminder must never break a tool call.
    try {
      const raw = e.result.content ?? []
      const content: any[] = typeof raw === "string" ? [{ type: "text", text: raw }] : raw
      const text: string = content.filter((part) => part.type === "text").map((part) => part.text).join("\n")
      const output = { output: text, metadata: e.result.metadata }
      await tools.after(call(e), output)
      // The model reads result.content, not result.output.
      const added = output.output.slice(text.length).trim()
      if (added) e.result = { ...e.result, content: [...content, { type: "text", text: added }] }
    } catch (err) {
      await client.app.log({ body: { service: "opencode-thrum", level: "error", message: `after tool hook: ${String(err)}` } })
    }
  })
  await ctx.session.hook("context", (e: any) => {
    e.system.push({ type: "text", text: `${instructions}\n- The Bash tool is named shell here.` })
  })
  await ctx.session.hook("compaction", (e: any) => snapshots["experimental.session.compacting"]({ sessionID: e.sessionID }))
  await ctx.session.hook("experimental.idle", () => {
    // Pane delivery can wait for idle, so the turn must not wait for it.
    void remind({ event: { type: "session.idle" } })
  })

  const abort = new AbortController()
  const events = ctx.event.subscribe({ types: ["session.compaction.ended"], signal: abort.signal })
  void (async () => {
    for await (const ev of events) {
      await snapshots.event({ event: { type: "session.compacted", properties: { sessionID: ev.data.sessionID } } })
    }
  })().catch(report)
  return () => abort.abort()
}
