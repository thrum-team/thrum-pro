---
name: memory-to-thrum-pointer
description:
  "Use when MEMORY.md is near or over its read limit, or when adding a new
  memory entry. Moves an entry's full text into a thrum memory record and
  shrinks its index line to a trigger plus the thrum memory ID, with a
  byte-for-byte check."
# source: claude-plugin/skills/memory-to-thrum-pointer/SKILL.md
---

## Memory to thrum pointer

### Why

Write index lines as TRIGGERS (when the rule applies), never restatements (what
it says), so shortening never drops scope or drifts from the rule. Each entry
has three parts:

- **Full text:** topic file body copied unchanged into a thrum memory record
  (`--full`). Read before acting.
- **Trigger:** one line saying WHEN it applies, never WHAT it says (goes in
  `--oneline` and the index).
- **Topic file:** kept as the local copy; never delete it. Carries
  `thrum_memory: <ID>` in frontmatter; find it with
  `grep -l 'thrum_memory: <ID>' <memory dir>/*.md`.

Index line format, under ~140 characters (keep the 🔴 only on entries that
already have it):

```text
- 🔴 <trigger: when this applies> → `thrum-mem-<ID>`
```

### Personal, role-wide, repo, or box-wide

Decide this first, for each entry. The `personal` and
`indexed_in:runtime_memory` tags are exclusive: a record carries one of them.
`MEMORY.md` holds **BOX FACTS ONLY** (box-shared): a `group:box:<box>` record is
only referenced from `MEMORY.md` by pointer line, never duplicated inline, and
personal rules never live in `MEMORY.md`.

| The entry is                                           | Helper flag         | Tag(s)                                                                 | Scope     | Index line                                                           |
| ------------------------------------------------------ | ------------------- | ---------------------------------------------------------------------- | --------- | -------------------------------------------------------------------- |
| Yours alone: your own personal rules and habits        | `--personal`        | `group:personal`, `personal`                                           | `agent`   | none                                                                 |
| Needed by every agent with your role                   | — (create directly) | `group:role-<role>` (auto-attached), `group:merge-king` (coordinators) | `role`    | none                                                                 |
| Specific to one repository                             | — (create directly) | `group:repo:<repo>`                                                    | `project` | none                                                                 |
| Box-shared facts needed by every agent on this machine | `--box-wide`        | `group:box:<box>`, `indexed_in:runtime_memory`                         | `project` | yes, in the shared index (coordinator-only on shared-index runtimes) |

- `thrum prime` (including `prime --light`) writes a per-agent personal pointer
  block into that agent's own worktree (the coordinator's worktree is the repo
  root), with a one-line summary in `thrum prime` output. It loads at the next
  session and is not written for an agent with no matching memories and no
  existing block. Contents are your `personal` (`--scope agent --tag personal`)
  memories followed by active `group:role-<role>` (and legacy `role:<role>` for
  major roles, plus `group:merge-king` for `coordinator`) memories, deduplicated
  by ID, newest first, capped at 100 pointers or 16 KiB (200 pointers or 32 KiB
  for `coordinator`), whichever is smaller. Target file per runtime (relative to
  the agent's worktree): `claude` -> `CLAUDE.local.md`, `codex` ->
  `AGENTS.override.md`, `opencode` -> `.opencode/thrum-personal.md` (via
  `opencode.json` instructions), `cursor` -> `.cursor/rules/thrum-personal.mdc`,
  `copilot` -> `.github/instructions/thrum-personal.instructions.md`,
  `antigravity` -> `GEMINI.md`, `muse` -> `.agents/memory` (named files). Add no
  `MEMORY.md` index line for personal or role rules; `MEMORY.md` is a separate,
  box-shared layer that `thrum prime` does not write.
- A box-wide memory (`group:box:<box>`) reaches agents on the box through its
  index line, so the line is required. On runtimes whose auto-memory keys on the
  main checkout across worktrees (such as Claude Code's `MEMORY.md`), the shared
  index belongs exclusively to the `coordinator` role and holds box facts only;
  other roles do not receive its report and do not edit it.
- A record that carries both `personal` and `indexed_in:runtime_memory` is
  treated as `personal`: an index report never asks for a line for it.
- A record keeps the scope it was created with. Tag an existing one with
  `thrum memory edit <ID> --add-tag group:personal --add-tag personal` (or
  `--add-tag group:role-<role>`). A tag does not change scope: an agent-scoped
  record cannot become box-wide, so create a new record for it.

### Writing the trigger

Name the situation or action that should make you read the rule, for example
"before choosing a model for any role" or "when the email bridge decides which
inbound mail it processes". Do not put the rule's answer in the trigger: no
"always", "never", "X not Y" or numbers. If the answer leaks in, it will drift
from the full text.

Test it by asking: if I were about to take the wrong action, would this line
make me stop and read? If not, name the action more concretely.

### Steps for one entry

Use the helper for steps 1 to 5. Run it from your own worktree with
`THRUM_REPO=<repo>` set to the thrum repo root. The helper runs thrum from the
directory you start it in, because thrum reads your identity from the current
directory, and uses `THRUM_REPO` only when that directory is not inside a thrum
repo. It extracts the body, creates or reuses the record, checks it byte for
byte, writes `thrum_memory` into the frontmatter, and prints the ID. It exits
non-zero on any problem, and then you leave that index line alone.

```bash
bash <skill-dir>/resources/to-thrum.sh <topic-file.md> "<trigger>" [agent_rule|lesson] --personal
bash <skill-dir>/resources/to-thrum.sh <topic-file.md> "<trigger>" [agent_rule|lesson] --box-wide
```

Pass exactly one of `--personal` or `--box-wide`. Without one the helper exits 2
and changes nothing. It sets the tag and scope from the table above and keeps
the `claude-memory` tag. When the topic file already names a record, the helper
reuses it, changes nothing on it, and prints the `thrum memory edit` command
that adds the tag.

Then do step 6 by hand. The manual steps below are what the helper does.

1. Read the topic file. Its body (everything after the frontmatter) is the full
   text.
2. Check whether a thrum memory already holds that text. Search with
   `thrum memory search` on a distinctive phrase. If the topic file names a
   `thrum-mem-` ID, `thrum memory show <ID> --format body --zoom full` and
   compare.
3. If there is none, create one. Write the body to a scratch file first, then
   pass it with `@file`, `--body-file`, or `--stdin <<'EOF'` (on `create`,
   `edit`, and `write decide`, `--stdin` / `--body-file` / `--full -` all fill
   `--full` shell-safely):

   ```bash
   # personal
   thrum memory create --kind agent_rule --scope agent \
     --title "<topic file name>" --oneline "<trigger>" \
     --full @"$SCRATCH/body.md" --tag claude-memory --tag personal --tag group:personal --json

   # box-wide (referenced from MEMORY.md, never duplicated)
   thrum memory create --kind agent_rule --scope project \
     --title "<topic file name>" --oneline "<trigger>" \
     --full @"$SCRATCH/body.md" --tag claude-memory --tag indexed_in:runtime_memory --tag group:box:<box> --json
   ```

   Use `--kind lesson` for a habit or lesson rather than a rule.

4. Verify byte for byte before touching the index:

   ```bash
   thrum memory show <ID> --format body --zoom full > "$SCRATCH/back.md"
   cmp "$SCRATCH/body.md" "$SCRATCH/back.md"
   ```

   If they differ only by a trailing newline, that is acceptable; note it. Any
   other difference: stop and do not change that index line.

5. Add `thrum_memory: <ID>` to the topic file's frontmatter `metadata`.
6. Box-wide entry: replace that entry's text in MEMORY.md with the
   trigger-format line. Change only that one entry. Entries packed on one line
   with `·` are separate entries: move only the one you are converting and leave
   its neighbours as they are. Personal entry: add no index line, and leave the
   entry's existing line as it is, unless an index report names it.

### Fixing an index report

`thrum prime` can print a shared-index report at a fresh start (on shared-index
runtimes like Claude Code, only the `coordinator` role receives it). Nothing in
an index is ever deleted without owner confirmation.

Before fixing any finding from a `thrum prime` index report (`WRONG`, `CHECK`,
`MISSING`, `STRAY`, `SIZE`) or updating cross-runtime index files, read
`resources/fixing-index-reports.md`.

### Rules

- Before deleting a memory (`thrum memory delete`), repoint or remove any
  `MEMORY.md` and topic-file references to its ID. When converting or tidying an
  index report, never delete an index entry without owner confirmation.
- Never merge two entries into one line or one record.
- Never reword the full text. It is copied exactly.
- Do not convert the FORMAT CONTRACT header or the hook warning at the top of
  MEMORY.md. They must stay in full in the index, because they guard against
  editing the index wrongly.
- thrum memories are local to this machine. Do not convert an entry another box
  has to read.
- After a batch, reload MEMORY.md and check its size is below 24.4KB, then
  re-read three converted entries' full text through the ID to confirm they come
  back.

### Using converted entries

When a trigger matches what you are about to do, read the full rule before
acting. The trigger is not the rule. The exact command, with the repo path
supplied explicitly:

```bash
thrum --repo '/absolute/path/to/worktree' memory show 'THRUM_MEMORY_ID' --format body --zoom full
```

If thrum is unreachable, find the topic file by its ID (grep above) and read it:
it holds the same text.

The index header carries this command once, near the top. Do not repeat it on
each index line; one copy at the top is always in view and costs a fraction of
the space.

### Other runtimes

Always specify `thrum --repo '/absolute/path/to/worktree'` so a fresh shell
resolves the correct worktree. Each box needs its own installed skill copy, and
thrum memory IDs are local to each box's daemon.

Before configuring or locating the trigger index, skill directory, or size
limits on another runtime (Claude Code, Codex, OpenCode, Muse, Cursor, Copilot,
AGY), read `resources/runtime-survey.md`.

### Licensing

`thrum memory create` requires the `memory.substrate` entitlement (checked by
the helper via `thrum memory edit` on a probe ID; any granted tier proceeds).
Without it, the helper prints
`"needs Thrum Pro (free for eligible public repositories)"`, exits 7, and
changes nothing.
