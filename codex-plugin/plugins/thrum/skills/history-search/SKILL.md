---
name: history-search
description:
  "Use whenever you are asked to remember or recall anything from earlier
  sessions or today - remember when/what, do you remember, what did we decide
  about X, earlier today, last time we, search your history, what did agent X
  say or do, how did we fix this, has anyone seen this error - and before saying
  I don't know. Also use it unprompted - before you state a past decision,
  ruling or agreement as fact, before you write requirements, a plan or a
  dispatch from an earlier conversation, when two sources disagree or you are
  unsure of a fact, and before you call a file, branch, rule or artifact old,
  duplicate, unused or already decided. A search takes seconds; never guess
  instead. Use this INSTEAD of grepping .jsonl transcript files. Searches via
  thrum transcript search across one agent, a group of agents or every agent on
  the box; returns a short cited answer or NOT FOUND."
# source: claude-plugin/skills/history-search/SKILL.md
---

## Recalling Past Work Across Agent History

Ask a cheap sub-agent instead of searching yourself: it runs several full-text
queries, reads the best windows and returns a short answer with citations, so
raw transcript never enters your context. The search is box-local and needs a
Pro licence. Syntax and flags: the `transcript-search` skill.

### When

- 'Remember ...' or 'do you remember ...': search history first with this skill,
  or run `thrum transcript search` directly for a one-line lookup. Never grep,
  cat or jq the raw `.jsonl` session files: they are unindexed, slow and hit
  regex limits.
- Before saying you do not know something that may have come up before.
- A decision, cause, fix, flag or error from earlier work: "what did we decide
  about X", "has anyone seen this error", "last time we", "how did we fix this".
- What an agent, a group of agents or anyone on the box said or did about a
  topic.
- Unprompted, before you state a past decision, ruling or agreement as fact, or
  write it into requirements, a plan or a dispatch.
- Unprompted, when two sources disagree about a fact or you notice you are
  unsure of one.
- Unprompted, before you call a file, branch, rule or artifact old, duplicate,
  unused or already decided: find who made it, when, why and whether later work
  used it.

Not for the current code (read it) or anything already in this conversation.

### How

Plugin agents (Claude, Cursor): dispatch the `history-search` agent with the
question and a scope: one agent, `a,b`, a worktree, or all. Read
`thrum config list-role-models`, use the history-search row if present, else the
researcher row, and pass that model explicitly when dispatching.

Runtimes without plugin agents: spawn your cheapest-tier agent, pinned
explicitly per `choosing-subagent-models`, with `resources/search-prompt.md`
from this skill's folder as its instructions plus the question and scope. If you
cannot spawn, run that procedure yourself within its budget.

### The answer

`ANSWER`, `SOURCES` (agent, date, `runtime:session:seq`), `CONFIDENCE` (found,
partial, not found) and `QUERIES TRIED`. Open a source with
`thrum transcript show <runtime>:<session>:<seq>` to verify a detail you will
act on.

- `NOT FOUND in <scope>`: nothing relevant is recorded. Do not guess.
- `NOT ON THIS BOX: <agent> is on <host>; ask <coordinator>`: transcripts are
  searched per box. Send the question to that coordinator with `thrum send`; the
  sub-agent never messages.
- `UNAVAILABLE: <error>`: the box is not licensed or the index is not ready.
  Tell the user and stop.
