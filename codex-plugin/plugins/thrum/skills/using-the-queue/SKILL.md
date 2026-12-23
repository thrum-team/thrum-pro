---
name: using-the-queue
description:
  "Use to track your committed work or see who is doing what - 'what is on my
  plate', 'promote a backlog bead', 'assign work', 'nothing pending'. Also run
  it before concluding you are done, to reconcile committed work against the
  queue."
# source: claude-plugin/skills/using-the-queue/SKILL.md
---

## Using the Thrum Queue

### Overview & Mental Model

`thrum queue` is a per-agent, local-only, daemon-resident list of committed work
(one queue per `agent_id`; you EDIT your own, anyone may READ any queue). Unlike
beads (shared backlog of what COULD be done) or the message inbox, the queue is
private, short-lived, and deleted with the agent — anything that must survive
belongs in beads or a committed doc, referenced via `--ref`.

**One rule governs everything else: the queue never crosses agents by itself.**
You only ever write your OWN queue. Assigning, handing off, and cross-box status
all travel as MESSAGES; the receiving agent adds the work to its own queue. No
command writes another agent's queue.

- **Bundle**: one unit of committed work (only top-level record) — carries a
  `title` (no body field, 40 KB cap), optional backlog `refs`, status, priority,
  and provenance.
- **Item**: short checklist entry EMBEDDED inside a bundle — never standalone,
  never linked across bundles, no nesting.
- **Storage**: `.thrum/var/queue/<agent>.jsonl`, projected to SQLite, rebuilt on
  cold boot, included in `thrum backup`. Never peer-synced.

### Who-is-doing-what

Three distinct fields, do not conflate them:

- **`assigned_by`** - provenance: which agent assigned this to me. Auto-filled
  by `--from-message` (from the message author); shown as `by: @name` in
  `queue list` (JSON `assigned_by`) and `(by @name)` in `thrum prime`.
- **`assigned_to`** - routing metadata on MY OWN bundle via
  `thrum queue assign`. Informational only: **it does NOT write the named
  agent's queue and does NOT hand the work off.** Follow with `thrum send`; the
  recipient runs `thrum queue add --from-message` to pull it in.
- **`thrum queue list --agent <id>` / `show <id> --agent <id>`** - read another
  agent's queue directly ("what is agent X working on / how loaded is it").
  Read-only, no permission gate.

### Quick Reference

| Command                                                                          | Does                                                                                                                                                                                                                                                      |
| -------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `thrum queue add --title "..."`                                                  | Create a bundle in your queue; the title may be the single quoted argument instead (`thrum queue add "..."`), not both                                                                                                                                    |
| `thrum queue add --from-message <msg_id>`                                        | Special case: lift ONE specific message you received (content->title, author->assigned_by, refs->refs). Use the exact msg-id you're acting on - never head-1 of the inbox                                                                                 |
| `thrum queue add --title "..." --ref bead:<id>`                                  | Promote a backlog item into active work                                                                                                                                                                                                                   |
| `thrum queue list [--status <s>] [--stage <s>] [--agent <id>] [--assigned <id>]` | List your queue (or another agent's); `--status`/`--stage` AND-combine when both given; `--assigned` filters to bundles assigned to that agent; rows show `by: @name` when the bundle has an assigner                                                     |
| `thrum queue show <bundle-id> [--agent <id>]`                                    | Full detail for one bundle                                                                                                                                                                                                                                |
| `thrum queue start <bundle-id>`                                                  | -> in_progress (clears block_reason)                                                                                                                                                                                                                      |
| `thrum queue block <bundle-id> [--reason "..."]`                                 | -> blocked (records the reason; `--reason` required)                                                                                                                                                                                                      |
| `thrum queue done <bundle-id>`                                                   | -> done and auto-dropped (prints `done and dropped`) when all items are done or none exist; if open items remain, stays `done` and lists them (clears block_reason; `start` reopens it)                                                                   |
| `thrum queue wait <bundle-id> [--reason "..."]`                                  | -> waiting (alias for `queue update --status=waiting`; `--reason` optional)                                                                                                                                                                               |
| `thrum queue ready <bundle-id>`                                                  | -> ready (alias for `queue update --status=ready`)                                                                                                                                                                                                        |
| `thrum queue update <bundle-id> [flags]`                                         | General partial update: `--status`, `--stage`, `--reason` (status_reason), `--title`, `--ref` (repeatable, replaces existing refs), `--priority`, `--assigned-by`, `--assigned-to-remove` - at least one required; `--status=blocked` requires `--reason` |
| `thrum queue drop <bundle-id>`                                                   | DELETE bundle + all its items, any status. Needed only to discard a bundle that still has open items (otherwise `done` auto-drops)                                                                                                                        |
| `thrum queue assign <bundle-id> <agent-id>...`                                   | Append agent(s) to assigned_to (routing metadata only)                                                                                                                                                                                                    |
| `thrum queue unassign <bundle-id> <agent-id>...`                                 | Remove agent(s) from assigned_to (clears a stale assignee)                                                                                                                                                                                                |
| `thrum queue note <bundle-id> --stdin` (or `--body-file <f>`)                    | Append a dated progress note (append-only; shown by `show`, last note previewed by `list`)                                                                                                                                                                |
| `thrum queue item add <bundle-id> --title "..."`                                 | Add one embedded item                                                                                                                                                                                                                                     |
| `thrum queue item batch-add <bundle-id> --title "..." --title "..."`             | Add several items in one call (shared --ref/--priority)                                                                                                                                                                                                   |
| `thrum queue item start/block/done <bundle-id> <item-id>`                        | Item-level status (start/done clear the item's block_reason; `done` on the last open item of an already-`done` bundle auto-drops the bundle and prints `done and dropped`)                                                                                |
| `thrum queue item update <bundle-id> <item-id> [flags]`                          | Partial item update: `--title`, `--assigned-by`, `--ref` (repeatable, replaces existing refs), `--priority` - at least one required                                                                                                                       |

Without a Pro licence (`not entitled` / `requires a license`), skip this write
and track it in the message thread instead.

Optional: `--ref <type>:<value>` (repeatable), `--priority N` (higher sorts
first), and `--from-message`. `add` / `item add` require at least one of
`--title` or `--from-message`; explicit `--title` wins. **`--title` is the
normal way to add work.**

#### Status and stage: two independent axes

Both are settable via `queue update`:

- **`status`** - `pending`, `in_progress`, `waiting`, `ready`, `blocked`,
  `done`. Whether the owning agent can/must act now (`start`/`block`/`done`/
  `wait`/`ready` are `queue update --status=<x>` aliases).
- **`stage`** - `intake`, `planning`, `dispatched`, `implementation`,
  `integration`, `review`, `rework`, `gate`, `merge`, `deploy`, `verification`,
  `cleanup`. Optional, bundle-only (never on items); set/read via
  `queue update --stage <s>` / `queue list --stage <s>` / `queue show`.
- **`status_reason`** (`--reason` on `update`/`block`/`wait`): required for
  `--status=blocked`, optional for `wait`, cleared on other transitions.

### Common Flows

**Add work (normal case) / promote a backlog bead:**

```text
thrum queue add --title "Ship the X migration"
thrum queue add --title "Ship the X migration" --ref bead:thrum-abc12 --priority 5
```

**Lift a SPECIFIC message you received:**

```text
thrum queue add --from-message <msg_id>
```

Copies content -> title, author -> `assigned_by`, refs -> `refs`, then discards
the message ID. 🔴 Pass the EXACT id of the assignment you are acting on,
matched to its sender - NEVER pipe `inbox --unread | head -1`, which grabs
whatever is newest (often a monitor alert or an unrelated message) and stores it
as your title. For anything you create yourself, use `--title`.

**Hand work to another agent** (two steps, in this order):

```text
thrum queue assign <bundle-id> @impl_foo      # record intent on YOUR bundle
thrum send --to @impl_foo --stdin <<'EOF'      # actually route it
Assigned you <bundle>: <what + refs>. Add it with: thrum queue add --from-message <this msg id>
EOF
```

Assign at dispatch so `thrum queue list` shows `-> agent` and flags unassigned
in-progress bundles; clear a stale assignee with
`thrum queue unassign <bundle-id> <agent-id>`. Load check:
`thrum team --all --role <role> --compact` (only live rows `◍` count, not `☓`
retired or `☾` sleeping) +
`thrum queue list --agent @impl_foo --status in_progress`.

Without a Pro licence (`not entitled` / `requires a license`), skip this write
and track it in the message thread instead.

**Finish vs discard:** `done` auto-drops the bundle (`done and dropped`) when
all items are done or none exist. With open items, it stays `done` (`start`
reopens) and lists them; `thrum queue item done <bundle> <item>` on the last
open item also auto-drops. `drop` DELETES a bundle and all its items regardless
of status — use it to discard an obsolete bundle or one with open items you
aren't finishing.

**Close on a TRIGGER, not a reminder.** The moment a bundle's branch merges into
trunk, OR its last referenced bead closes, mark it `done` in that same turn (or
`drop` if open items remain that won't be finished) — closure is part of the
merge/close act, not "later".

**Reconcile is a bounded sweep, not a review.** At session start / breakpoint,
close only bundles proven done by two checks (do NOT read full history):

- branch is an ancestor of trunk
  (`git merge-base --is-ancestor <tip> origin/<trunk>`) -> `done` (or `drop` if
  obsolete open items remain)
- every `bead:` ref is closed (`thrum issue show <id>`) -> `done` (or `drop` if
  obsolete open items remain)

### Identity-field mutation: queue vs. state

Before you modify or compare how `queue update` / `queue item update` and
`state set` handle immutable identity fields, read
`resources/identity-mutation-contract.md`.

### Common Mistakes

- **Treating `add`/`done` as the work itself.** The queue _tracks_ your work; it
  does not perform it. `add` is not dispatching — the dispatch is the
  `thrum send` / merge / deploy the bundle _mirrors_. `done` means the tracked
  work actually landed, not "I'm finished thinking about it." Verify the thing
  landed before `done` (branch merged / bead closed / deploy confirmed);
  otherwise it is still `in_progress` or `blocked`.
- **Reaching for a `remove`/item-`drop` verb.** Removal (of a bundle and every
  item inside it) happens only at the bundle level via `drop` - there is no
  finer-grained delete. Renaming/re-titling is NOT in this category:
  `queue update --title` and `queue item update --title` are the supported
  post-create edit path for a bundle's or item's title (and other fields -
  stage, refs, priority, assigned-by).
