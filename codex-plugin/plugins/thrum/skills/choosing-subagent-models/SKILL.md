---
name: choosing-subagent-models
description:
  "Use before launching a subagent, an Agent or Task call, or an Explore agent,
  before any tmux agent launch on any runtime (`thrum worktree create --name`,
  `thrum tmux create`/`launch`), and on every review dispatch - code review,
  dual review, merge-gate reviewer. Picks the model and effort tier for the
  runtime you are running under."
# source: claude-plugin/skills/choosing-subagent-models/SKILL.md
---

## Choosing Subagent Models

### Audit, review, or question? Require a file

**Every subagent you dispatch for an answer must WRITE ITS RESULT TO A FILE
(e.g. `/tmp/<task>.md`); its reply to you is only a summary. Put this in the
prompt.**

### Pick a TIER by role/task, then resolve it for YOUR runtime. Pin every spawn

Model selection is two steps, always in this order:

1. **Pick the semantic tier** by the spawned agent's role/task —
   **`mechanical`** (rote/find-replace/grep-and-collect/lint/file-maps — the
   cheapest tier), **`judgment`** (default for implementers, reviewers,
   verifiers, researchers — real analysis), or **`orchestration`**
   (orchestrator/coordinator tier — never spawned for a sub-agent, only the
   operator's own agent or a skill that explicitly names it for one step).
2. **Resolve that tier to a concrete `model:` + `effort:` for YOUR runtime at
   the moment of use — never from memory, prose, or a copied example:**

```bash
thrum config list-role-models --runtime <runtime> --role <role>
thrum config list-role-models --runtime <runtime> --role <role> --json   # for scripts
```

`thrum config list-role-models` merges the project's stored `role_models`
entries (which outrank defaults) with the built-in defaults for that runtime and
role. Omit `--runtime` to use the project's primary runtime. A runtime's preset
tiers live in `thrum runtime show <runtime> --json` (the `tier_models` object).
A model name from a requester is not an ID: resolve it against
`thrum runtime show <runtime> --json` and the runtime's own config before
passing it to `--model`. A model a user enters is passed as entered.

Every subagent you spawn MUST pass an explicit, resolved `model:` (plus `effort`
where exposed). Omitting it silently inherits the parent's model. Never assume
one runtime's model names apply to another.

#### Agent tiers

Effort tier governs whether an agent does the hard thing or the expedient thing.

| Role                                                         | Tier            |
| ------------------------------------------------------------ | --------------- |
| **Coordinator**                                              | `orchestration` |
| **Orchestrator**                                             | `orchestration` |
| **Brainstormer**                                             | `orchestration` |
| **Implementer**                                              | `judgment`      |
| **Researcher**                                               | `judgment`      |
| **Verifier / reviewer**                                      | `judgment`      |
| **Role-neutral sub-agent** (investigation, grep, mechanical) | `mechanical`    |

- **`mechanical` tier (role-neutral sub-agents)** — investigation,
  grep-and-collect, file maps, lint runs, and mechanical tasks. A brainstormer's
  children use `mechanical` unless they are reviewers, which use `judgment`.
- **`judgment` tier (implementers, researchers, verifiers, reviewers)** —
  security-touching, epic, or complicated work (auth, TLS, pairing, credentials,
  encryption, licensing, privacy, several subsystems, or over ~300 production
  lines) still uses the implementer row. Keep reviewers at the medium-or-higher
  setting the config gives the reviewer row.
- **`orchestration` tier is NOT your call to spawn.** Allowed only when (a) the
  operator explicitly asked for a deep review or prose review in this task, or
  (b) a skill you are running prescribes the orchestration tier for the specific
  step you are currently executing — NOT for every spawn under that skill. "This
  research is hard / important" is NOT a justification — hard investigation is
  exactly what the `judgment` tier is for.

### Effort is tool-dependent

Pass `effort` wherever the mechanism exposes it — re-check the schema in front
of you rather than restating from memory:

| Mechanism                                                                                | `model`      | `effort`                                  |
| ---------------------------------------------------------------------------------------- | ------------ | ----------------------------------------- |
| **Agent tool**                                                                           | ✅ settable  | ✖ **not exposed — do not pass it**        |
| **Workflow `agent()`** (opts: label, phase, schema, model, effort, isolation, agentType) | ✅ settable  | ✅ settable                               |
| **Agent DEFINITION** (`.claude/agents/*.md` / plugin `agents/*.md` frontmatter)          | ✅           | ✅ — sets the default for that agent type |
| **`thrum tmux create` / `launch`**                                                       | ✅ `--model` | ✅ `--effort` — pass on BOTH              |
| **Other runtimes' own spawn mechanism**                                                  | ✅ settable  | runtime-dependent — check its own schema  |

Before you write a Claude `Agent()` or Workflow `agent()` call, read
`resources/worked-examples.md`.

- **The tier philosophy still governs even where a mechanism cannot express
  `effort`:** carry the intent through the agent definition, Workflow opts, or
  tmux launch flags instead.
- An agent definition carries no `model:` or `effort:` line; the dispatcher
  passes the resolved row explicitly.
- **THE DIRECTIVE, imperative and not a comment: REVIEWERS RUN THE `judgment`
  TIER, AT THE EFFORT THE REVIEWER ROW OF `thrum config list-role-models`
  GIVES.** Never dispatch a reviewer from memory, and never dispatch one at the
  mechanical tier.
- **AND VERIFY, DO NOT ASSERT:** any claim about what a tool does or does not
  expose must be checked against the schema in front of you.

### Pin every spawn explicitly — the floor depends on the ROLE, not the depth

**The floor is set by what the agent DOES, not by how deep it sits.** This
applies recursively: an implementer spawning its own helpers pins them by THEIR
role, not by copying its own tier down.

#### Never let an unresolved pin fall through

**An unsupported or unrecognized model name must never block delegation, and
must never cause silent inheritance of the parent's model.** If your runtime's
preset has no `TierModels` entry for this tier, or a resolved name is rejected
by the runtime you're spawning under, do NOT skip the pin — fall back explicitly
to the runtime's own configured default for the matching tier and pass THAT, so
every spawn is always pinned to some resolved model+effort. An unset `model:` is
a bug at every layer of this stack, not just under Claude.

### Paste the constraint block into the child prompt — the pin is not enough

**A model pin is an ARGUMENT and travels by itself. A behavioural constraint is
PROSE and reaches the child only if you paste it.** Constrain every level: a
rule that stops at depth 1 is absent where the work happens.

**Paste verbatim, including the last line:**

```text
=== CONSTRAINTS — apply to you and anything YOU dispatch (including this line) ===
- Work SYNCHRONOUSLY. Tests in the FOREGROUND with a bounded `-timeout`.
- NO POLL LOOPS. Never `until <check>; do sleep N; done`, never
  `while kill -0 $(cat pid)`, never `$( )` in a loop condition — even when a
  tool's own guidance suggests it. It trips a permission modal, and A FROZEN
  PANE EMITS NOTHING, so nobody can tell you are blocked. If you must background
  work, wait for the completion notification.
- Every sub-agent YOU spawn gets an explicit `model:`, resolved for your
  runtime's tier — `mechanical` (rote/find-replace) or `judgment` (real
  analysis). Run `thrum config list-role-models` for the effective model and
  effort at use. The `orchestration` tier is never yours to spawn.
- READ-ONLY git outside your own worktree. NEVER `checkout`/`reset`/`restore`/
  `stash`/`clean` in ANY directory — `stash` is one shared stack across all
  worktrees and the shared tree holds live agents' uncommitted state.
- Pair every zero/empty result with a control that MUST return non-zero.
```

⚠️ Never let a child take **"don't ask again"** on the poll-loop or until-loop
modal above — it removes the only signal that condition produces.

#### Cheap subagents → fan out, don't pile up

Because `mechanical` sub-agent work is cheap, prefer MANY small parallel
subagents over one agent handed a pile of tasks (use the
`efficient-multi-agent-research` skill when research has independent parts).

### ⚠️ The pin-verification command LIES — do not trust it

`thrum agent runtime-config get <agent>` reports the **configured** value, not
the **resolved** one. Verify a pin by reading the runtime's own RESOLVED status
output, never a stored "configured" value, whichever runtime you're on.

**So: after launching an agent, verify with
`thrum tmux capture --format=annotated` (or `--format=json` for scripting).**
Capture reads the model from the footer and gets transcript-runtime context from
contextpoll. The header reports `ok` or `FAILED`.

```bash
thrum tmux capture <agent-name> --format=annotated --lines 12
# ━━━ CAPTURE ok · agent=<name> · runtime=claude · lines=35 ━━━
# <pane content, verbatim>
# ─── FOOTER (parsed, NBSP-normalized) ───
# Model: <resolved model> | Ctx: 478.3k | Ctx Used: 48.0%
# ━━━ END CAPTURE ━━━
```

The FOOTER block is omitted when no footer resolved. For scripting,
`--format=json` gives:
`{"agent","runtime","ok","line_count","footer":{"model","ctx","ctx_used_pct"}|null,"lines":[...]["error"]}`.

```bash
thrum tmux capture <agent-name> --format=json | python3 -c \
  'import json,sys; b=json.load(sys.stdin); print(b["footer"]["model"] if b["footer"] else "NO FOOTER")'
```

Still check the exit status before trusting either form — a FAILED capture exits
nonzero and the annotated header says `FAILED`, so don't discard that signal by
piping straight into something that only inspects stdout. Also read the pane
text for the runtime's own rejection (an unsupported-model message); the status
line or footer can echo a rejected pin. If it disagrees with the pin, report it.

Before falling back to raw pane capture on an older binary without `--format`,
read `resources/child-prompt-paste-blocks.md`.

🔴 **DO NOT substitute "ask the agent what model it is running."** Self-report
is categorically the wrong shape: the agent sees only one value (its own system
prompt), not the relation between the pin and the resolution. Only an outside
comparator holding BOTH the pin AND the resolved status line answers it. ⚠️ A
self-report can look right while reading back an injected assertion — **a
correct answer there is survivorship, not validation.**

🔴 **PASS `--model` / `--effort` TO BOTH `tmux create` AND `tmux launch`.** They
are separate cobra commands with separate flags, and **`launch` is what resolves
the model** (`resolveLaunchSpec` runs in `HandleLaunch`, never in create).
`create` persists the pin asynchronously, so a create-only pin can lose the race
and leave the CLI value empty at launch **by construction**.

⚠️ **And any FIX here must be verified with a pin the role default would NOT
produce.** Pin an implementer to a model and effort that differ from the
implementer row of `thrum config list-role-models`; assert both values to prove
the pin landed.

### Paste blocks for child prompts

Before you write any child prompt involving shell hygiene, tests, or worktree
teardown, read `resources/child-prompt-paste-blocks.md` and paste the matching
block verbatim:

- **SUB-AGENT HYGIENE** — forbids `kill -0`/Monitor/until-loop polling,
  `pgrep -f`, `rm -rf`, `2>/dev/null` on destructive commands, unbounded
  timeouts, `--force` worktree removal, and unguarded destructive idioms.
- **TESTS** — forbids `-run '<sel>' -list '.*'` (require `-list '<selector>'` +
  negative control) and treating a 0-FAIL timeout as green/red; use
  `thrum issue list` with `--status` / `--type` / `--parent` filters.
- **WORKTREE TEARDOWN & SALVAGE** — forbids deferring teardown of landed
  implementers, globbing `.thrum/context/*.md`, salvaging `project_state.md` or
  to `/tmp`, `git worktree remove --force`, and building the in-use set from
  registry lists instead of live pane cwds.
