import assert from "node:assert/strict"
import { createHash } from "node:crypto"
import { mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test, type TestContext } from "node:test"
import { idleReminder } from "./idle-reminder.js"

const AGENT_ID = "impl_open@d_test"
const IDLE = { event: { type: "session.idle", properties: { sessionID: "ses_a" } } } as const
const INITIAL_TIME = 1_700_000_000

function message(age: number, id = "msg_a") {
  return { message_id: id, created_at: new Date((INITIAL_TIME - age) * 1000).toISOString() }
}

async function fixture(t: TestContext, agentId = AGENT_ID) {
  const cwd = await mkdtemp(join(tmpdir(), "oc-idle-reminder-"))
  t.after(() => rm(cwd, { recursive: true, force: true }))
  const varDir = join(cwd, ".thrum", "var")
  await mkdir(varDir, { recursive: true })

  const state = {
    now: INITIAL_TIME,
    identity: { agent_id: agentId, daemon_id: "d_test", tmux_session: "impl_open" },
    inbox: { unread: 1, messages: [message(300)] },
    sendError: false,
  }
  const commands: string[][] = []
  const sends: string[] = []
  const newHook = () => idleReminder(cwd, async (args, timeout, env) => {
    commands.push(args)
    assert.ok(timeout > 0 && Number.isFinite(timeout))
    if (args[0] === "whoami") return JSON.stringify(state.identity)
    assert.equal(env?.THRUM_NAME, "impl_open")
    assert.equal(env?.THRUM_AGENT_ID, agentId)
    if (args[0] === "inbox") return JSON.stringify(state.inbox)
    assert.deepEqual(args.slice(0, 3), ["tmux", "send", "impl_open"])
    if (state.sendError) throw new Error("tmux unavailable")
    sends.push(args[3])
    return ""
  }, () => state.now)

  return { cwd, state, commands, sends, newHook, marker: join(varDir, "stop-nudge-marker-impl_open") }
}

test("session.idle queues a reminder naming the agent at the 300-second threshold", async (t) => {
  const f = await fixture(t)
  await f.newHook()(IDLE)
  assert.deepEqual(f.commands.slice(0, 2), [["whoami", "--json"], ["inbox", "--unread", "--json"]])
  assert.equal(f.sends.length, 1)
  assert.ok(f.sends[0].startsWith(`ACTION REQUIRED: You have 1 unread message(s) for ${AGENT_ID}.`))
  assert.ok(f.sends[0].includes("`thrum inbox --unread`"))
  assert.match(await readFile(f.marker, "utf8"), /^[0-9a-f]{64} 1700000000\n$/)
})

test("session.idle uses the bare agent_id from whoami JSON with a separate daemon_id", async (t) => {
  const f = await fixture(t, "impl_open")
  await f.newHook()(IDLE)
  assert.equal(f.sends.length, 1)
  assert.ok(f.sends[0].startsWith("ACTION REQUIRED: You have 1 unread message(s) for impl_open."))
})

test("zero unread and fresh unread send nothing", async (t) => {
  const f = await fixture(t)
  const hook = f.newHook()
  f.state.inbox = { unread: 0, messages: [] }
  await hook(IDLE)
  assert.deepEqual(f.commands, [["whoami", "--json"], ["inbox", "--unread", "--json"]])
  assert.equal(f.sends.length, 0)

  f.state.inbox = { unread: 1, messages: [message(299)] }
  await hook(IDLE)
  assert.equal(f.sends.length, 0)
  f.state.now++
  await hook(IDLE)
  assert.equal(f.sends.length, 1)
})

test("the marker survives hook restart and expires after 1800 seconds", async (t) => {
  const f = await fixture(t)
  await f.newHook()(IDLE)
  assert.equal(f.sends.length, 1)

  const hook = f.newHook()
  f.state.now += 1799
  await hook(IDLE)
  assert.equal(f.sends.length, 1)
  f.state.now++
  await hook(IDLE)
  assert.equal(f.sends.length, 2)

  f.state.inbox = { unread: 1, messages: [message(300, "msg_b")] }
  await hook(IDLE)
  assert.equal(f.sends.length, 3)
})

test("non-idle events and identity without a pane are ignored", async (t) => {
  const f = await fixture(t)
  const hook = f.newHook()
  await hook({ event: { type: "session.compacted", properties: { sessionID: "ses_a" } } })
  assert.deepEqual(f.commands, [])

  f.state.identity.tmux_session = ""
  await hook(IDLE)
  assert.deepEqual(f.commands, [["whoami", "--json"]])
  assert.equal(f.sends.length, 0)

  f.state.identity.tmux_session = "impl_open"
  await hook(IDLE)
  assert.equal(f.sends.length, 1)
})

test("a failed send leaves no marker and the next idle event retries", async (t) => {
  const f = await fixture(t)
  const hook = f.newHook()
  f.state.sendError = true
  await hook(IDLE)
  assert.equal(f.commands[2][0], "tmux")
  await assert.rejects(readFile(f.marker), { code: "ENOENT" })

  f.state.sendError = false
  await hook(IDLE)
  assert.equal(f.sends.length, 1)
  assert.match(await readFile(f.marker, "utf8"), /^[0-9a-f]{64} /)
})

test("a redirected worktree uses the daemon's shared stop-nudge marker", async (t) => {
  const f = await fixture(t)
  const sharedDir = join(f.cwd, "shared", ".thrum")
  await mkdir(join(sharedDir, "var"), { recursive: true })
  await writeFile(join(f.cwd, ".thrum", "redirect"), `${sharedDir}\n`)
  const sharedMarker = join(sharedDir, "var", "stop-nudge-marker-impl_open")
  const hash = createHash("sha256").update("msg_a").digest("hex")
  await writeFile(sharedMarker, `${hash} ${INITIAL_TIME}\n`)
  await f.newHook()(IDLE)
  assert.equal(f.sends.length, 0)

  f.state.now += 1800
  await f.newHook()(IDLE)
  assert.equal(f.sends.length, 1)
  assert.equal(await readFile(sharedMarker, "utf8"), `${hash} ${f.state.now}\n`)
  await assert.rejects(readFile(f.marker), { code: "ENOENT" })
})

test("overlapping idle events run at most one reminder check", async (t) => {
  const f = await fixture(t)
  const hook = f.newHook()
  const first = hook(IDLE)
  await hook(IDLE)
  await first
  assert.deepEqual(f.commands.map(([command]) => command), ["whoami", "inbox", "tmux"])
  assert.equal(f.sends.length, 1)
})
