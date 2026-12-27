// The OpenCode 2.x adapter, and the one default export that serves 1.x and 2.x.
// `thrum` is a fake on PATH that records each call; HOME and XDG_CONFIG_HOME are
// a throwaway directory. node --test runs each file in its own process.

import { test, before, after } from "node:test"
import assert from "node:assert/strict"
import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import plugin from "../index.js"

const root = fs.mkdtempSync(path.join(os.tmpdir(), "oc-v2-test-"))
const project = path.join(root, "project")
const calls = path.join(root, "cli-calls")
const configDir = path.join(root, "xdg", "opencode")
const jsonc = '{\n  // keep me\n  "permission": { "bash": { "*": "ask", }, },\n}\n'
const saved = { ...process.env }

before(() => {
  fs.mkdirSync(path.join(project, ".thrum"), { recursive: true })
  fs.mkdirSync(path.join(root, "bin"))
  fs.writeFileSync(
    path.join(root, "bin", "thrum"),
    `#!/bin/sh\n{ echo "$*"; cat; echo; } >> "${calls}"\necho cid-1\n`,
    { mode: 0o755 },
  )
  process.env.PATH = `${path.join(root, "bin")}:${saved.PATH}`
  process.env.HOME = path.join(root, "home")
  process.env.XDG_CONFIG_HOME = path.join(root, "xdg")
  process.env.XDG_DATA_HOME = path.join(root, "data")
})

after(() => {
  process.env = saved
  fs.rmSync(root, { recursive: true, force: true })
})

test("1.x calls server and setup: one install, one set of hooks", async () => {
  const logs: string[] = []
  const ctx = {
    directory: project,
    worktree: project,
    client: { app: { log: async ({ body }: any) => void logs.push(body.message) } },
  } as never

  // The 1.x setup context has no tool and no session.
  assert.equal(await plugin.setup({ options: {} }), undefined)
  assert.equal(fs.existsSync(configDir), false)

  const hooks = await plugin.server(ctx)
  assert.equal(await plugin.setup({ options: {} }), undefined)
  assert.equal(typeof hooks["tool.execute.before"], "function")
  assert.equal(logs.filter((line) => line.endsWith("assets installed")).length, 1)
})

test("installPermissions leaves opencode.jsonc byte-identical and warns", async () => {
  const { installPermissions } = await import("../installer.js")
  fs.writeFileSync(path.join(configDir, "opencode.jsonc"), jsonc)

  assert.match((await installPermissions(configDir)) ?? "", /permission\.bash "\*"/)
  assert.equal(fs.readFileSync(path.join(configDir, "opencode.jsonc"), "utf8"), jsonc)
})

test("2.x setup adapts the hook payloads to the 1.x hooks", async () => {
  const hooks: Record<string, (e: any) => any> = {}
  const synthetic: any[] = []
  let signal: AbortSignal | undefined
  const register = (name: string, fn: (e: any) => any) => void (hooks[name] = fn)
  const cleanup = await plugin.setup({
    location: { directory: project, project: { directory: project } },
    tool: { hook: register },
    session: { hook: register, synthetic: async (input: any) => void synthetic.push(input) },
    event: {
      // Yields once the compaction hook has run, then stays open like a live stream.
      subscribe: (options: { signal: AbortSignal }) =>
        (async function* () {
          signal = options.signal
          while (!hooks.compacted) await new Promise((resolve) => setTimeout(resolve, 10))
          yield { type: "session.compaction.ended", data: { sessionID: "s1" } }
        })(),
    },
  })

  const shell = { tool: "shell", sessionID: "s1", id: "c1", input: { command: "cd .git/thrum-sync/a-sync" } }
  await assert.rejects(async () => hooks["execute.before"](shell), /BLOCKED/)
  assert.match(fs.readFileSync(calls, "utf8"), /"tool_name":"bash"/)

  const write = {
    tool: "write",
    sessionID: "s1",
    id: "c2",
    input: { path: path.join(project, "AGENTS.md") },
    status: "completed",
    result: { content: [{ type: "text", text: "wrote" }] },
  }
  await hooks["execute.after"](write)
  assert.equal(write.result.content.length, 2)
  assert.match(write.result.content[1].text, /memory-to-thrum-pointer/)

  const plain = { ...write, id: "c3", result: { content: "wrote" as any } }
  await hooks["execute.after"](plain)
  assert.deepEqual(plain.result.content.map((part: any) => part.type), ["text", "text"])
  await hooks["execute.after"]({ ...write, id: "c4", result: undefined })

  await hooks.compaction({ sessionID: "s1" })
  register("compacted", () => {})
  while (!fs.readFileSync(calls, "utf8").includes('"compaction_id":"cid-1"')) {
    await new Promise((resolve) => setTimeout(resolve, 10))
  }
  assert.equal(synthetic[0].sessionID, "s1")
  assert.equal(synthetic[0].resume, false)

  // setup found the jsonc conflict left by the test above.
  const warnings = fs.readFileSync(path.join(root, "data", "opencode", "log", "thrum-plugin.log"), "utf8")
  assert.equal(warnings.match(/ warn /g)?.length, 1)
  assert.equal(warnings.match(/ error after tool hook: /g)?.length, 1)

  cleanup?.()
  assert.equal(signal?.aborted, true)
})
