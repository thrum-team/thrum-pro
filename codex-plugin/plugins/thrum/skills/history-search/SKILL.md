---
name: history-search
description:
  "Use BEFORE grep or file search - how do we do X, where is tool Y, how did we
  use it last time, what did we decide, who did X, how did we fix this, has
  anyone seen this error, remember or recall, confirm a fact, and before saying
  I do not know. Also before you state a past decision, ruling or agreement as
  fact, write one into a plan or dispatch, or call a file, branch, rule or
  artifact old, duplicate or unused. Delegate to the history-search agent; do
  not search inline. Never grep .jsonl transcript files. Searches all reachable
  computers, one agent, a group of agents, or this box; returns a short cited
  answer or NOT FOUND."
# source: claude-plugin/skills/history-search/SKILL.md
---

## Answering Questions About the Past From Agent History

Ask a cheap sub-agent instead of searching yourself: it runs several full-text
queries, reads the best windows and returns a short answer with citations, so
raw transcript never enters your context. Search covers all reachable computers
with `--all-daemons` (or this box) and needs a Pro licence. Syntax and flags:
the `transcript-search` skill.

### When

- Before grepping or searching files for how we do something or where a tool
  lives: "how do we do X", "where is tool Y", "how did we use it last time".
- 'Remember ...' or 'do you remember ...': search via this skill; run
  `thrum transcript search --all-daemons --count <query>` directly only for a
  yes/no existence check (without a scope flag it searches only your own agent).
  Never grep, cat or jq the raw `.jsonl` session files: they are unindexed, slow
  and hit regex limits.
- Before saying you do not know something that may have come up before.
- A decision, cause, fix, flag or error from earlier work: "what did we decide
  about X", "has anyone seen this error", "last time we", "how did we fix this".
- What an agent, a group of agents or anyone across reachable computers said or
  did about a topic.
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
question and a scope: all computers (`--all-daemons`, default when no box is
named), one agent, `a,b`, a worktree, or this box (`--all`). Read
`thrum config list-role-models`, use the history-search row if present, else the
researcher row, and pass that model explicitly when dispatching. Dispatch the
agent on the smallest model available in your runtime: it is a simple
deterministic search and needs little reasoning.

Runtimes without plugin agents: spawn your cheapest-tier agent, pinned
explicitly per `choosing-subagent-models`, with `resources/search-prompt.md`
from this skill's folder as its instructions plus the question and scope. If you
cannot spawn, run that procedure yourself within its budget.

### The answer

`ANSWER`, `SOURCES` (agent, date, `runtime:session:seq`), `CONFIDENCE` (found,
partial, not found) and `QUERIES TRIED`. Open a source with
`thrum transcript show <runtime>:<session>:<seq>` to verify a detail you will
act on.

- `NOT FOUND in <scope>`: nothing relevant is recorded. Do not guess. If any
  computer was "not searched" or "pending", the answer names those computers
  instead of a plain `NOT FOUND` (ignore
  `<computer>: not shared with this repo`).
- `NOT ON THIS BOX: <agent> is on <host>; ask <coordinator>`: returned only
  after an `--all-daemons` search found nothing and the question concerns
  another computer. Send the question to that coordinator with `thrum send`; the
  sub-agent never messages.
- `UNAVAILABLE: <error>`: the box is not licensed or the index is not ready.
  Tell the user and stop.
