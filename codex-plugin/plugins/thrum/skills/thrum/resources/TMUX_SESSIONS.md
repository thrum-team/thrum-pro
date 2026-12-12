# Tmux-Managed Sessions

Tmux-managed sessions are the recommended way to run Thrum agents. The daemon
detects the tmux pane and delivers message notifications directly — zero token
cost, no background listener needed. Check `thrum inbox --unread` at natural
breakpoints; never spawn a background listener.

## Why Tmux Sessions

- **Zero-cost message delivery** — daemon nudges the tmux pane directly
- **No background listener** — eliminates the message-listener sub-agent
- **Session lifecycle** — create, launch, status, connect, restart, kill
- **Runtime detection** — reads configured runtime from `.thrum/config.json`

## Quick Start

```bash
thrum tmux start                    # One-command: create + launch + prime + attach
```

This creates a tmux session named after the current directory, launches the
configured runtime (from `config.Runtime.Primary`, default `claude`), runs
`$thrum:thrum-prime` for registration, and attaches.

## Setting Up a New Agent Worktree

One command creates the branch, worktree, `.thrum/redirect` and beads redirect,
registers the agent, creates the tmux session and launches the runtime:

```bash
thrum worktree create <name> -b <branch> --base <base-ref> \
  --name <agent> --role <role> --module <mod> --intent '...'
# Agent runs $thrum:thrum-prime on startup - loads identity + full context
# Communicate via: thrum send --to @<agent> --body-file msg.md  (or --stdin <<'EOF' heredoc)
```

Never `git worktree add` an agent worktree: it leaves no `.thrum/redirect`. A
worktree that already exists is wired with `thrum worktree adopt <path>`, then
`thrum tmux create <name> --cwd <path> --name <agent> --role <role> --module <mod>`
and `thrum tmux launch <name>`.

`thrum tmux create` requires either quickstart flags (`--name`, `--role`,
`--module`) or `--no-agent`. Bare `thrum tmux create <name> --cwd <path>` errors
out.

**Single identity per worktree:** quickstart cleans up any old identity files in
the worktree. Each worktree has exactly one identity.

**`--no-agent`** skips identity registration — for bare sessions, debugging, or
non-agent processes:

```bash
thrum tmux create debug-session --cwd /path --no-agent
```

Note: `thrum tmux launch` will hard-error on `--no-agent` sessions because
there's no agent identity to determine the runtime. Either register an agent
first with `thrum quickstart` inside the pane, or use `tmux create` without
`--no-agent`.

## Manual Setup (Quick Reference)

```bash
thrum tmux create <name> --cwd <path> --name <agent> --role <role> --module <mod>
thrum tmux launch <name>                # Start runtime in session
thrum tmux connect <name>               # Attach to session
```

## Session Management

```bash
thrum tmux status                   # Show all managed sessions with state
thrum tmux connect                  # Interactive picker for alive sessions
thrum tmux connect <name>           # Attach directly by name
thrum tmux kill <name>              # Tear down a session
```

## Message Delivery

When a message arrives for your agent, the daemon sends a nudge directly to your
tmux pane. You'll see a notification appear — check your inbox:

```bash
thrum inbox --unread
```

For anything older, see [MESSAGING.md](MESSAGING.md) Lifecycle step 6 (search
instead of paging).

No listener sub-agent, no polling, no CronCreate watchdog. Messages just arrive.

## Session Restart

When the context window is running low, use a snapshot restart. If the vendor
login/session is broken but the vendor still has the conversation, use the
resume fallback instead:

- **Self-initiated:** Run `$thrum:thrum-restart` — saves snapshot, notifies
  coordinator
- **Coordinator-initiated (two safe paths only):**
  1. `thrum tmux restart <name> --resume` (plus `--model`/`--effort`): **no
     warning needed**. Skips the Thrum snapshot phase and resumes the same
     pinned runtime's vendor session.
  2. Without `--resume` (for example a runtime switch): **warn the agent, have
     it save its context with the `thrum:restart` protocol, then restart** with
     `thrum tmux restart <name>` (saves and restores a Thrum snapshot; returns
     as soon as the daemon accepts the call, and `--force` skips the graceful
     save prompt). Never a plain restart without one of these. When an agent
     must restart itself (e.g., to load new settings or rules), tell it to run
     `$thrum:thrum-restart`; never tell it just to "restart".
- **Vendor-session recovery notes (`--resume`):** This is not a cross-runtime
  transfer. It refuses `--force` and `--runtime`; the RPC also refuses
  `provider`. Some runtimes discover the vendor ID by sending `/exit`, which can
  close the current runtime process. A refusal after discovery may mean that
  process already exited, so inspect the pane before retrying.
- **Automatic:** `restart.auto_threshold` has no effect; the setting is refused.

The snapshot is automatically included in `thrum prime` on the next session
start. Resume skips this snapshot path; verify that the same vendor conversation
opened, ask for a small known-context response, and wait for visible activity.
`outcome_unknown` means the continue was accepted but its terminal state could
not be observed; inspect the pane and queue status before retrying.

## When Tmux Isn't Available

If tmux is not installed or not practical for your setup, use the background
message listener pattern instead. See
[LISTENER_PATTERN.md](LISTENER_PATTERN.md).
