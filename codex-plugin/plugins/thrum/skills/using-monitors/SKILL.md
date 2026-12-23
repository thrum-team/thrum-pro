---
name: using-monitors
description:
  "USING thrum monitor to schedule reminders, periodic script checks and pane
  nudges; use when asked to set up a monitor or verify one delivered"
# source: claude-plugin/skills/using-monitors/SKILL.md
---

## Thrum Monitors - Reminders, Pane Prompts And Script Checks

### Overview

A monitor runs a command, keeps output lines matching a regex, and delivers them
as Thrum messages to a target: continuous monitors send each kept line;
scheduled (`--schedule`) monitors run once per cron tick and send all lines of a
run in one message. Monitors persist across daemon restarts and run only on the
daemon that owns them.

A monitor reaches an agent via inbox messages or via a script that runs
`thrum tmux send` to put a short prompt into the agent's pane and start a turn.
Keep changing wording and logic in a script file so you edit the script while
the monitor stays as it is.

### Why A Script File

Put a monitor's command in a script file at a stable path, not inline:

- Command, args, `--cwd`, and `--env` are fixed at start; editing a script takes
  effect on the next tick without deleting the monitor or losing run history.
- A script can be tested by hand before wiring it up so bad `--match` patterns
  show up locally, not in the target's inbox.
- A script that types into a pane uses `thrum tmux send`, never raw
  `tmux send-keys` (`thrum tmux send` waits for idle, avoids interrupting human
  typing, checks for open dialogs before pressing Enter, and sends text and
  Enter in one call).
- A watcher, or any agent running this duty, never types into a pane showing an
  open owner-decision modal: it holds the send until the modal is gone on
  re-capture. (See the persistent-watcher-archetype "Owner decisions" bullet.)

Every flag below appears in `thrum monitor start --help`. Re-read the help
before relying on a flag not listed here.

### Command Surface

```bash
thrum monitor start --name <n> --match <re> --to @agent [--schedule "<cron>"] \
  [--notify-on-success] [--debounce 60s] [--env K=V] [--cwd <dir>] -- <cmd> [args...]
thrum monitor list [--all]
thrum monitor show <name|id>
thrum monitor logs <name|id> [-n 50]
thrum monitor update <name|id> [--match <re>] [--to <t>] [--debounce <d>] [--schedule "<cron>"]
thrum monitor stop <name|id>
thrum monitor restart <name|id>
thrum monitor delete <name|id>
```

- `--name`, `--match` and `--to` are required; the command follows `--`.
- The daemon accepts caller-relative target aliases on start/update and persists
  the registered caller's concrete ID. Register the runtime with
  `thrum quickstart`, or give an explicit recipient. Repair a legacy unresolved
  alias with `thrum monitor update <id> --to @<agent>`, then restart; list/show
  display its unresolved-target warning.
- `--schedule` takes a 5-field cron expression in the daemon's local time zone.
  `update --schedule` changes cron anytime; adding or removing (`--schedule ""`)
  a schedule switches mode and is allowed only while stopped.
- `--debounce` is leading-edge with a 30s minimum (default 1m).
- `update` changes only match, target, debounce and schedule. Command, args,
  `--cwd` and `--env` are fixed at start.
- `--cwd` sets the working directory (default: start directory). `--env` adds
  one `KEY=VALUE` variable and can be repeated.
- `stop` leaves a stopped record holding the name; `delete` frees the name.

### What Is Delivered

Each output line is tested against `--match` on its own and truncated at 2048
bytes with a marker appended. Generated summaries use `<name>@<host>` (omitting
`@<host>` if unavailable) and system notices use `[monitor:<name>@<host>]`.
Matched summaries show up to 160 characters of the deciding line.

| Scheduled job                                               | Delivered as                                                                     |
| ----------------------------------------------------------- | -------------------------------------------------------------------------------- |
| Non-zero exit                                               | `[FAIL] <name>@<host>: exit code N` with the output tail, then the matched lines |
| Command failed to start                                     | `[FAIL] <name>@<host>: <start error>` with details and an inspect command        |
| Exit 0, a matched line starts `ERROR:`, `FATAL:` or `FAIL:` | `[FAIL] <name>@<host>: <matched line>` + all matched lines                       |
| Exit 0, highest prefix is `WARN:`, `WARNING:` or `ALERT:`   | `[WARN] <name>@<host>: <matched line>` + all matched lines                       |
| Exit 0, lines matched, no such prefix                       | All matched lines, in order, verbatim                                            |
| Exit 0, nothing matched, `--notify-on-success`              | `[OK] <name>@<host>: succeeded`                                                  |
| Exit 0, nothing matched                                     | Nothing (logged only)                                                            |

Cadence: the first non-zero scheduled run sends its `[FAIL]` notice; repeats are
suppressed until the outcome changes or 30 minutes pass. An exit-0 run that
matched lines sends its message on every run.

| Continuous job (no `--schedule`)                                                    | Delivered as                                  |
| ----------------------------------------------------------------------------------- | --------------------------------------------- |
| Contains `error`, `fatal`, `fail`, `permission denied`                              | `[FAIL] <name>@<host>: <matched line>` + line |
| Contains `warn` or `warning`                                                        | `[WARN] <name>@<host>: <matched line>` + line |
| Contains a whole word `success`, `succeeded`, `complete`, `completed`, `done`, `ok` | Not delivered (logged only)                   |
| Any other matched line                                                              | The line, verbatim                            |

Delivery limits:

- A continuous job delivers the first matching line in each debounce window at
  once and holds later ones for a trailing summary. A scheduled job has no
  debounce; its lines are aggregated as above.
- The `[FAIL]` body for a non-zero exit carries only the last 500 bytes of
  output, so the message that matters goes last.

Before tuning message size, debugging truncated or omitted lines, or matching
edge-case prefixes or continuous-job keywords (like `not complete` or `fail=0`),
read `resources/delivery-edge-cases.md`.

### Choosing A Reminder Form

| Need                                                            | Form                         |
| --------------------------------------------------------------- | ---------------------------- |
| Fixed wording, enough that it is read at the next inbox check   | Inbox reminder               |
| Must start a turn, or the wording will change as the work moves | Pane prompt through a script |
| A probe that reports a finding only when something is wrong     | Script check                 |

A reminder that arrives, in the inbox or in the pane, shows the schedule fired.
It does not show that the work moved. Check the work itself (commits, queue,
state) before treating the reminder as progress.

### Inbox Reminder

An inbox reminder prints a fixed line with a stable prefix and matches that
prefix:

```bash
thrum monitor start --name standup-nudge --to @<your_agent_name> \
  --match '^REMINDER-STANDUP:' --schedule "0 9 * * 1-5" -- \
  echo "REMINDER-STANDUP: post the status update, then reply to the open review"
```

- Schedule the reminder; words in its text, including "failures", "error" and
  "done", then neither relabel nor drop it, and the exit code decides success.
- Make the body an instruction with the next concrete step; a bare "reminder"
  carries no action.
- Add `--notify-on-success` only when a delivered line must be guaranteed for a
  run that matched nothing.
- An inline `echo` suits wording that will not change. For wording that will
  change, use a pane prompt through a script.

### Pane Prompt Through A Script

Use this form for a recurring nudge that must start a turn or whose wording
follows the work. The monitor runs a script at a stable absolute path outside
tracked source; the script runs `thrum tmux send <your-agent> "<prompt>"`. The
target runtime's composer may interpret @name as a file mention; use bare agent
names in pane prose and thrum send --to for message addressing.

Before writing or registering a pane-prompt script, read
`resources/script-templates.md` for the `plan-nudge.sh` template and
registration commands.

Exit codes of a text `thrum tmux send`, from its help:

| Exit | Meaning                                                     | Script does                        |
| ---- | ----------------------------------------------------------- | ---------------------------------- |
| 0    | Delivered                                                   | Prints nothing, exits 0            |
| 3    | Held: the text was typed, the confirming Enter was withheld | Prints a `WARN:` line, exits 0     |
| 4    | Verdict unknown: Enter may or may not have been sent        | Prints a `WARN:` line, exits 0     |
| 1    | Any other error                                             | Prints the finding, exits non-zero |

What the monitor then delivers to `--to`, per the scheduled-job table above:

| Script outcome                                  | Target receives                                                       |
| ----------------------------------------------- | --------------------------------------------------------------------- |
| Prompt delivered                                | Nothing in the inbox; the prompt in the pane                          |
| Exit 3 or 4                                     | One `[WARN]` message for that tick                                    |
| Any other non-zero exit, or the `timeout` (124) | One `[FAIL] <name>@<host>: exit code N` message with the finding line |

Rules:

1. Keep the prompt to one or two sentences. It is a nudge; the plan and your
   state hold the detail.
2. When the plan moves (a blocker clears, a new one appears, a different
   orchestrator owns the work), edit the script. The next tick uses the new
   text. Do not run `thrum monitor update` and do not delete and recreate the
   monitor for a change of wording or logic.
3. Change the monitor only for what the monitor owns: `update --schedule` for a
   new cadence, `update --to` for a new recipient of failure notices.
4. Bound the send with `timeout`; a hung send holds the tick.
5. Never call raw `tmux send-keys` from a monitor script. `thrum tmux send` is
   the only way a script types into a pane (see Why A Script File).
6. Target your own pane. Prompt another agent's pane only when that agent's
   owner asked for it.
7. Never send the text a second time from the script. After exit 3 or 4 the text
   may already sit in the pane: look at the pane and submit or clear it. The
   next tick sends again by itself.
8. Keep the output quiet on success. A matching line on every tick fills the
   inbox with the reminder the pane already received.
9. Start the monitor with `--cwd` set to your own worktree, so the send runs
   from the checkout that carries your identity.

### Script Check

A script check runs a bounded, synchronous probe and reports through its exit
code and one structured line. Change the threshold or wording by editing the
script; the monitor stays.

Before writing or registering a script check, read
`resources/script-templates.md` for the `disk-check.sh` template and
registration commands.

Rules:

1. Bound every probe with `timeout <secs>`; a hung probe holds the tick.
2. Exit 0 for healthy and print nothing matching, which keeps the run quiet.
3. Exit non-zero for a failure; the daemon sends the `[FAIL]` notice with the
   exit code and output tail.
4. Print a matching line that names the subject, the observed value and the next
   action. A generic `OK` or `done` line carries no information.
5. Use a distinct stable prefix per outcome (`CHECK-DISK:` for a finding,
   `REMINDER-DISK:` for a nudge) so `--match` selects what must reach the
   target.

| Outcome  | Script does                           | Target receives                                                                                            |
| -------- | ------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Quiet    | Exit 0, no matching line              | Nothing                                                                                                    |
| Failure  | Non-zero exit, finding line last      | One `[FAIL] <name>@<host>: exit code N` message with the tail and the finding line                         |
| Finding  | Exit 0, matching line(s)              | The line(s), verbatim (labeled only by an `ERROR:`/`FATAL:`/`FAIL:` or `WARN:`/`WARNING:`/`ALERT:` prefix) |
| Reminder | Exit 0, one stable-prefix instruction | The line, verbatim                                                                                         |

A `--match` that never matches the script's real output delivers nothing and
raises no error. Test the regex against the exact output before starting.

### Verify By Delivery

Start the monitor with a unique name, `--to` the verifying agent, and a
one-minute schedule, then read the delivered message back in full.

```bash
thrum monitor start --name verify-<unique> --to @<your_agent_name> --match '^VERIFY-<unique>:' \
  --schedule "* * * * *" -- echo "VERIFY-<unique>: delivery body check"
thrum inbox --unread
thrum message get <message-id>      # the complete delivered body
thrum monitor logs verify-<unique>  # the matches the daemon recorded
thrum monitor delete verify-<unique>
```

Confirm the body carries the prefix, the wording and no unexpected `[FAIL]` or
`[WARN]` label. Delete the monitor when done; never alter a monitor another
agent owns.

A pane prompt sends nothing to the inbox when it works. Verify it by running the
script once by hand and seeing the prompt in the pane, then by
`thrum monitor show` reporting exit 0 after the first tick.

### Troubleshooting

- Nothing arrived: `thrum monitor show` for state and last exit,
  `thrum monitor logs` for recorded matches. No recorded match means the regex
  did not match, or (continuous job) the line was completion-classified and
  suppressed; run the command by hand and compare its output with the regex.
- Message labeled `[FAIL]` unexpectedly: the job exited non-zero, the line
  starts with `ERROR:`/`FATAL:`/`FAIL:`, or (continuous job) the line contains a
  fail or error substring.
- Name already in use: a stopped record holds it. `thrum monitor delete` it.
- Pane prompt did not appear: `thrum monitor show` for the last exit, then run
  the script by hand. Check that the script path is absolute and executable,
  that the agent name in the script is current, and that the monitor's `--cwd`
  is your worktree.
- Pane prompt shows the old wording: the script was not saved, or the monitor
  was started with a different script path than the one you edited.
- `[WARN]` naming a held or unknown send: the text may sit unsubmitted in the
  pane. Look at the pane and submit or clear the text. Do not send the text
  again by hand; the next tick sends it.
