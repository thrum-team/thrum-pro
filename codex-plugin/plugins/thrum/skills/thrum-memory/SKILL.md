---
name: thrum-memory
description:
  "Use when capturing, reading or querying structured memories (session
  summaries, architectural decisions, restart snapshots, agent rules) via the
  thrum memory CLI - writing a role-rule, looking up rules at session start,
  recalling a topic, or checking what a memory should say before you write it."
# source: claude-plugin/skills/thrum-memory/SKILL.md
---

## thrum memory — capture, read and query structured memories

> **Before writing or editing any memory or state entry, apply "A memory states
> the current rule" below:** a memory states only the CURRENT rule (exceptions
> allowed), never a timeline of rulings, corrections or reversals, and every
> touch re-examines the whole memory.

### When to use thrum memory vs. other stores

- Learned something future work should respect? → prepare first
  (`thrum memory write prepare`, below), then keep, enhance or add;
  `thrum memory create` is the direct write.
- Transient task state? → task tracker's notes, not memory.
- Long-form project narrative (architecture decisions, release status)? →
  `arch_decision` or `session_summary`.
- Code documentation (CLAUDE.md, READMEs, in-file comments)? → edit the file
  directly.

### Kind taxonomy

- `session_summary` — what shipped in a session
- `arch_decision` — long-lived architectural decision
- `current_state` — point-in-time state snapshot; expires fast
- `epic_status` — one row of open epics or active work
- `worktree_status` — one worktree-table row; expires per session
- `stable_infra` — long-lived infrastructure entry
- `resume_snapshot` — per-agent restart blob (scope=agent)
- `agent_rule` — rule or preference for future sessions (scope=role,
  scope=project, or scope=agent for personal rules)
- `research_note` — a verified research finding (see cite-stamp below)
- `comment` — comment on a parent memory (`child_of: <parent-id>`)

### Reading

#### Canonical read flow — 3 zoom steps

Never jump straight to `--zoom full` or `--format body`. Escalate in order:

1. **Scan the index** (`list` and `search` print `body_oneline` only):

   ```bash
   thrum memory index [--scope <scope>] [--kind <kind>]
   thrum memory list --zoom oneline [--scope <scope>] [--kind <kind>]
   ```

2. **Triage with short:** `thrum memory show <id> --zoom short`
3. **Fetch full only when confirmed:** `thrum memory show <id> --zoom full`
   (default zoom is full; `--format json | jq -r '.body_full'` for raw body).

#### Session-start, topic recall, and cross-scope reads

`thrum prime` (including `prime --light`) delivers role-scoped memories
automatically into your per-agent pointer block. Omitting `--scope` returns
every scope the caller can access; the CLI does not filter on another role's
name — query the broader scope and narrow with `--tag` (`list` has no tag
filter).

```bash
thrum memory list --zoom oneline --kind agent_rule --scope role     # your role
thrum memory list --zoom oneline --kind agent_rule --scope project  # project-wide
thrum memory list --zoom oneline --kind agent_rule                  # all visible scopes
thrum memory search --kind agent_rule --scope role --tag <slug>
thrum memory search "<topic keywords>"                 # ranked, oneline
thrum memory search "<topic>" --kind research_note     # filter by kind
thrum memory search "<topic>" --tag <slug>             # filter by tag
thrum memory search "<topic>" --since 30d              # filter by recency
```

### Writing

#### Prepare before writing a NEW memory

Compose the content as for create, run `prepare`, and read the whole output
(matches, state/coverage, NEXT STEP):

```bash
thrum memory write prepare --kind <K> --scope <S> --title "<title>" --oneline "<one line>" \
  --short "@/tmp/memory-body.md" --tag <slug>
```

Choose one decision:

- **keep:** `thrum memory write decide keep <id> --prep <prep> --revision <rev>`
  (creates nothing).
- **enhance:**
  `thrum memory write decide enhance <id> --prep <prep> --revision <rev> --tags-add <tag> [--full "@file"]`
  (tags are added, never replaced; only `--tags-remove` removes a tag).
- **add:** `thrum memory write decide add --prep <prep>` (always available, also
  at a very high score and also when the state is not `ready`).

Prepare is advice, never a veto: a high score does not forbid add, and nothing
in the output blocks a write. A state other than `ready` (disabled, unavailable,
partial) is NOT a clean result: the list may be incomplete, so say what you
could not compare. Every decision takes a `--request-id` (printed before the
call); reuse it to retry after a lost response and you get the same outcome. A
stale revision means the memory changed since the advice: prepare again.
`thrum memory create` still works unchanged for direct writes and scripts.

#### Canonical write command

Compose real prose via a quoted heredoc (`--stdin <<'EOF'`), `--body-file`, or
`@file`, never double-quoted inline. On `create`, `edit`,
`write decide add|enhance`, `record-session`, and `sync-section`, `--stdin` and
`--body-file` fill `--full` (mutually exclusive with `--full`); `--short` and
`--full` also accept `@path` or `-` (stdin; `--short -` and `--full -`/`--stdin`
cannot both read stdin):

```bash
cat > /tmp/memory-body.md <<'EOF'
<short body — rule + Why + How to apply, or finding + cites>
EOF
thrum memory create --kind <K> --scope <S> \
  --title "<short prose title — what this entry says>" \
  --oneline "<one-line summary, ≤280 bytes>" \
  --short "@/tmp/memory-body.md" \
  --tag <slug-or-keyword> [--tag <additional-tag>] \
  --stdin <<'EOF'
<full body — optional deeper context and citations>
EOF
```

`--kind`, `--title` and `--oneline` are required. `--short` and `--full` are
strongly encouraged; omitting both raises MEM-010.

| Field          | Length budget | Purpose                                                       |
| -------------- | ------------- | ------------------------------------------------------------- |
| `body_oneline` | ≤280 bytes    | Default search and list render — conveys the gist in one line |
| `body_short`   | ≤4 KB         | Mid-zoom — default `show <id>` render                         |
| `body_full`    | ≤256 KB       | Deep zoom — full body via `show <id> --format body`           |

For role-rules: `oneline` is the rule in one line, `short` is the rule plus Why
and How to apply, and `full` is omitted unless `short` is not enough.

Without a Pro license (`not entitled` / `requires a license`), skip the write
and track the item in the message thread instead. `create`, `edit` and `link`
need the memory.substrate entitlement; reads, `delete`, `purge` and `unlink` do
not.

#### Body shape, titles, and tags

**Role-rules (`--kind agent_rule`):**

```text
<rule statement — one sentence>

Why: <reason — past incident, project policy, or strong preference>
How to apply: <when/where this kicks in>
```

**Research notes (`--kind research_note`):**

```text
<finding statement>

Evidence: <file:line citations or external links>
Verified: YYYY-MM-DD @ <commit-sha>
```

`Verified:` uses `git rev-parse HEAD`. On re-verification, replace the stamp:

```bash
cat > /tmp/memory-verify-body.md <<'EOF'
<verified body with updated 'Verified: ... @ <new-sha>' footer>
EOF
thrum memory edit <id> --full "@/tmp/memory-verify-body.md"
```

**Title:** Free-form prose (~80 chars), never slug-style or role-prefixed (e.g.
`"Coordinator must verify implementer findings before forwarding"`, not
`"coord-verify-findings"`). Put kebab-case slugs in repeatable `--tag`
(`feature-<name>` by convention; module installs use
`--tag mod-<module-name> --tag <slug>`):

```bash
thrum memory create --kind agent_rule --scope role \
  --title "Implementer must use safecmd helper not raw exec for tracker calls" \
  --oneline "Daemon-adjacent tracker invocations must use safecmd helper" \
  --short "..." \
  --tag safecmd-bd --tag daemon-discipline
thrum memory create --kind session_summary --tag feature-watcher-substrate,substrate ...
thrum memory search --tag feature-watcher-substrate --limit 10
```

#### Group taxonomy (6 groups) and scope

| Group        | Tag                      | Scope     | Delivery                                                                                                   |
| ------------ | ------------------------ | --------- | ---------------------------------------------------------------------------------------------------------- |
| `ROLE`       | `group:role-<role>`      | `role`    | Auto-attached on `--scope role`; delivered in pointer block on `prime` / `prime --light`                   |
| `MERGE-KING` | `group:merge-king`       | `role`    | Trunk-landing rules; delivered in pointer block to `coordinator` agents on `prime` / `prime --light`       |
| `GATE`       | `group:role-gate-runner` | `role`    | Gate-runner and gate-supervising rules; delivered to `gate-runner` agents on `prime` / `prime --light`     |
| `REPO`       | `group:repo:<repo>`      | `project` | Repository-specific rules; queried on demand                                                               |
| `BOX`        | `group:box:<box>`        | `project` | Box-shared facts; `MEMORY.md` holds box facts only and references the record, never duplicates it          |
| `PERSONAL`   | `group:personal`         | `agent`   | Personal rules for one agent (pair with `--tag personal` for pointer-block delivery); never in `MEMORY.md` |

`--scope` takes `project | agent | role` (role is inferred from daemon binding;
no `:role:<name>` shape).

| Scope     | Use for                                           | Visibility                                                              |
| --------- | ------------------------------------------------- | ----------------------------------------------------------------------- |
| `role`    | Role-rules, role-specific guidance                | All agents sharing this role; preferred default for `agent_rule` writes |
| `agent`   | Private rules or notes for this agent instance    | Only this agent (by agent_id)                                           |
| `project` | Shared knowledge across all agents in the project | Every agent in the project                                              |

For role-rules, always use `--scope role`. For personal rules, use
`--scope agent --tag group:personal --tag personal` (never store personal rules
in `MEMORY.md`). Agent-scope search is namesake-safe: a qualified `agent_id`
(`name@daemon`) matches both `name@daemon` and legacy bare `name` rows while
excluding `name@other-daemon`; a bare `name` matches only bare `name` rows.

Before checking per-runtime pointer-block target paths or enabling RAG /
`id_prefix`, read `resources/setup-and-runtime-targets.md`.

### A memory states the current rule

A memory written as a timeline ("X; later corrected to Y; exception Z; Z
reversed") is worse than no memory. Exceptions are fine. Reversals and layers of
revisions are not. This applies to every store: `thrum memory`, `thrum state`,
file-based memories and their indexes, and restart snapshots.

**Every touch re-examines the whole memory.** Whenever you create, edit, append
to or merge a memory, read all of it, not just your change. If any part is a
timeline, a stale version of a rule, or a summary that disagrees with the body,
rewrite the whole memory to the current rule in the same edit.

**Shape:**

```text
<Rule, present tense, one or two sentences, with its full scope:
 which roles, runtimes, repos, peers, boxes or paths it covers.>
<Exceptions as part of the rule: "except X, where Y". An exception that ends on
 a condition says so: "until <event>; check it before applying".>
Owner, date and one short quote of the CURRENT ruling (optional).

Why: <the reason, short>
How to apply: <every still-current precondition, command, control and bound>
```

A memory with several independent rules keeps each as its own headed section in
this shape, or splits into linked memories. Never collapse independent rules
into one sentence, and never drop a rule because it is not the title's rule.

**Scope is part of the rule.** Never shorten scope words (which repo, role,
runtime, peer, box, path). For anything about authorization, peering, capability
or access, read the project's security model first and keep every scope
qualifier word for word.

**Every summary agrees with the body.** Make each summary match the rewritten
body: file memory (`description:`, main index like `MEMORY.md`, secondary
indexes), `thrum memory` (`--title`, `--oneline`), and `thrum state` (keep a
file memory and the state key it names identical).

Never invent a rule. When unsure whether a statement is still current, ask.

Before you rewrite a stale memory, edit an index entry, or audit a store, read
`resources/rewriting-and-auditing.md`.

### Top operations

```bash
thrum memory search --tag substrate --kind arch_decision   # one tag per query
thrum memory show thrum-mem-01EXAMPLE00000000000000000
thrum memory edit <id> --short @newshort.md                # changed-zoom embeddings re-queue
thrum memory edit <id> --add-tag v0.11 --rm-tag draft
thrum memory link <child-id> child_of <parent-id>
```

### Default-safe behaviors

- `--limit 10` by default for search. Memory bodies are much larger than
  messages; `--limit 25` or higher is an explicit opt-in.
- `status=active` is the default filter. Use `--status "*"` to include purged
  entries (`superseded` is retired).
- Scope is an assembly filter, not access control. `memory.search` returns
  matches in every scope unless `--scope` is passed. Scope only decides which
  memories the default assembler folds into an agent's prime context.

### When you need more

- RAG, `--near` queries, complex predicate stacks, pagination, and MEM-001..010
  hint codes: `memory-search-advanced`.
- Edit, delete, edges, hierarchy, comments, history, undelete and hard delete:
  `memory-maintenance`.
- Moving a MEMORY.md entry's full text into a memory record:
  `memory-to-thrum-pointer`.
