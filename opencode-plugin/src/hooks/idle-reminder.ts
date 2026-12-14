import type { Hooks } from "@opencode-ai/plugin"
import { execFile } from "node:child_process"
import { createHash, randomUUID } from "node:crypto"
import { readFile, rename, unlink, writeFile } from "node:fs/promises"
import { isAbsolute, join } from "node:path"

const FRESH_UNREAD_SECS = 300
const NUDGE_WINDOW_SECS = 1800
const PREFLIGHT_TIMEOUT_MS = 5_000
const SEND_TIMEOUT_MS = 60_000

type Run = (args: string[], timeout: number, env?: NodeJS.ProcessEnv) => Promise<string>

interface Identity {
  agent_id?: string
  tmux_session?: string
  refreshed?: boolean
}

interface Inbox {
  unread: number
  has_more?: boolean
  messages?: { message_id?: string; created_at?: string; is_read?: boolean }[]
}

function nativeRun(cwd: string): Run {
  return (args, timeout, env) => new Promise((resolve, reject) => {
    execFile("thrum", args, { cwd, timeout, env: { ...process.env, ...env } }, (err, stdout) => {
      // The pane may already contain the text for held or unknown receipts.
      const sent = args[0] === "tmux" && (err?.code === 3 || err?.code === 4)
      if (err && !sent) reject(err)
      else resolve(stdout)
    })
  })
}

async function markerPath(cwd: string, agentName: string): Promise<string> {
  const local = join(cwd, ".thrum")
  // Worktrees share the daemon's var directory through .thrum/redirect.
  const redirect = (await readFile(join(local, "redirect"), "utf8").catch(() => "")).trim()
  const dir = isAbsolute(redirect) && !/[\r\n]/.test(redirect) ? redirect : local
  const safeName = agentName.replace(/[^A-Za-z0-9_.-]/g, "_")
  return join(dir, "var", `stop-nudge-marker-${safeName}`)
}

async function writeMarker(path: string, marker: string): Promise<boolean> {
  const temp = `${path}.${randomUUID()}`
  try {
    await writeFile(temp, marker, { flag: "wx", mode: 0o600 })
    await rename(temp, path)
    return true
  } catch {
    await unlink(temp).catch(() => {})
    return false
  }
}

export function idleReminder(
  cwd: string,
  run: Run = nativeRun(cwd),
  now: () => number = () => Math.floor(Date.now() / 1000),
): NonNullable<Hooks["event"]> {
  let checking = false
  let lastSent: { path: string; marker: string } | undefined

  return async ({ event }) => {
    if (event.type !== "session.idle" || checking) return
    checking = true
    try {
      const who: Identity = JSON.parse(await run(["whoami", "--json"], PREFLIGHT_TIMEOUT_MS))
      if (!who.agent_id || !who.tmux_session || who.refreshed === false) return
      const agentName = who.agent_id.split("@", 1)[0]
      const env = { THRUM_NAME: agentName, THRUM_AGENT_ID: who.agent_id }
      const inbox: Inbox = JSON.parse(await run(["inbox", "--unread", "--json"], PREFLIGHT_TIMEOUT_MS, env))
      if (!Number.isInteger(inbox.unread) || inbox.unread <= 0) return

      const timestamp = now()
      const unread = Array.isArray(inbox.messages) ? inbox.messages.filter((msg) => !msg.is_read) : []
      // A paginated or incomplete inbox may hide an older message.
      const allFresh = unread.length === inbox.unread && !inbox.has_more && unread.every((msg) => {
        return timestamp - Math.floor(Date.parse(msg.created_at ?? "") / 1000) < FRESH_UNREAD_SECS
      })
      if (allFresh) return

      const path = await markerPath(cwd, agentName)
      const ids = unread.flatMap((msg) => msg.message_id ? [msg.message_id] : []).sort()
      if (inbox.has_more || ids.length === 0) ids.push(`+more:${inbox.unread}`)
      const hash = createHash("sha256").update(ids.join("\n")).digest("hex")
      const previous = await readFile(path, "utf8").catch(() => "")
      const marker = lastSent?.path === path ? lastSent.marker : previous
      const match = /^([0-9a-f]{64}) (\d+)$/.exec(marker.trim())
      if (match?.[1] === hash) {
        const age = timestamp - Number(match[2])
        if (age >= 0 && age < NUDGE_WINDOW_SECS) return
      }

      const text = `ACTION REQUIRED: You have ${inbox.unread} unread message(s) for ${who.agent_id}. ` +
        "Run `thrum inbox --unread` now to read and respond to them. " +
        "Then mark them read with `thrum message read <id> [<id>...]`."
      await run(["tmux", "send", agentName, text], SEND_TIMEOUT_MS, env)
      const receipt = `${hash} ${now()}\n`
      lastSent = await writeMarker(path, receipt) ? undefined : { path, marker: receipt }
    } catch {
      // An unavailable daemon or pane must not interfere with OpenCode.
    } finally {
      checking = false
    }
  }
}
