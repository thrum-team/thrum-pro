import type { Plugin, PluginModule } from "@opencode-ai/plugin"
import { installAssets, installPermissions } from "./installer.js"
import { autoSnapshotHooks } from "./hooks/auto-snapshot.js"
import { idleReminder } from "./hooks/idle-reminder.js"
import { toolHooks } from "./hooks/tool-hooks.js"
import { setupV2, v2Client } from "./hooks/v2.js"

const TOOL_MAPPING = `
## Thrum Plugin — Tool Mapping for OpenCode

When Thrum skills reference Claude Code tool names, use these OpenCode equivalents:
- TodoWrite → todowrite
- Task (subagents) → @mention syntax (e.g., @explore, @general)
- Skill tool → OpenCode's native skill tool
- Agent tool → @mention syntax for subagents
- Read, Write, Edit, Bash → your native tools (same names, lowercase)
`.trim()

async function install(ctx: Parameters<Plugin>[0]): Promise<void> {
  await installAssets(ctx)
  // Runs unconditionally (not version-gated like installAssets above): it's
  // cheap and idempotent, and gating it on the skills-version marker would
  // skip re-merging the allowlist for users who already had the plugin
  // installed before this permission block existed (allowlist).
  //
  // installPermissions() throws when the user's existing global
  // opencode.json is present but malformed (unreadable or invalid JSON) —
  // deliberately, so we never silently overwrite it (allowlist landing-
  // blocker). Catch and log here rather than letting it become an unhandled
  // rejection that would abort plugin bootstrap entirely; every other hook
  // this plugin provides should still register.
  try {
    const warning = await installPermissions()
    if (warning) {
      await ctx.client.app.log({ body: { service: "opencode-thrum", level: "warn", message: warning } })
    }
  } catch (err) {
    await ctx.client.app.log({
      body: {
        service: "opencode-thrum",
        level: "error",
        message: `failed to install thrum permission allowlist (leaving your opencode.json untouched): ${(err as Error).message}`,
      },
    })
  }
}

const server: Plugin = async (ctx) => {
  await install(ctx)

  const tools = toolHooks({ directory: ctx.directory, worktree: ctx.worktree })
  const snapshots = autoSnapshotHooks(ctx.worktree, undefined, (err) => {
    void ctx.client.app.log({
      body: { service: "opencode-thrum", level: "error", message: `auto snapshot hook: ${String(err)}` },
    }).catch(() => {})
  }, ctx.client)
  const remind = idleReminder(ctx.worktree === "/" ? ctx.directory : ctx.worktree)

  return {
    ...snapshots,
    event: async (input) => {
      // Pane delivery can wait for idle. Let OpenCode finish processing the event.
      void remind(input)
      await snapshots.event?.(input)
    },
    "tool.execute.before": tools.before,
    "tool.execute.after": tools.after,
    "experimental.chat.system.transform": async (
      _input: { sessionID?: string; model?: unknown },
      output: { system: string[] },
    ) => {
      ;(output.system ||= []).push(TOOL_MAPPING)
    },
  }
}

// OpenCode 2.x calls only setup. 1.18 calls server and setup, with a setup
// context that has no tool or session: return there before any side effect.
async function setup(ctx: any): Promise<(() => void) | void> {
  if (!ctx?.tool || !ctx?.session) return
  await install({ client: v2Client(ctx) } as Parameters<Plugin>[0])
  return setupV2(ctx, TOOL_MAPPING)
}

const plugin = { id: "opencode-thrum", server, setup }
export default plugin satisfies PluginModule
