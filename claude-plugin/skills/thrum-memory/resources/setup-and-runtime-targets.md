# First-time setup and per-runtime pointer-block targets

## Pointer-block delivery and per-runtime target files

Pointer-block delivery: `thrum prime` (including `prime --light`) writes a per-agent personal pointer block into that
agent's own worktree (the coordinator's worktree is the repo root), with a one-line summary in `thrum prime` output. It
loads at the next session and is not written for an agent with no matching memories and no existing block. Contents are
your `personal` (`--scope agent --tag personal`) memories followed by active `group:role-<role>` (and legacy
`role:<role>` for major roles, plus `group:merge-king` for `coordinator`) memories, deduplicated by ID, newest first,
capped at 100 pointers or 16 KiB (200 pointers or 32 KiB for `coordinator`), whichever is smaller. `MEMORY.md` is a
separate, box-shared layer that `thrum prime` does not write.

Per-runtime target file (relative to the agent's worktree):

- `claude`: `CLAUDE.local.md`
- `codex`: `AGENTS.override.md`
- `opencode`: `.opencode/thrum-personal.md` (via `opencode.json` instructions)
- `cursor`: `.cursor/rules/thrum-personal.mdc`
- `copilot`: `.github/instructions/thrum-personal.instructions.md`
- `antigravity`: `GEMINI.md`
- `muse`: `.agents/memory` (named files)

## First-time setup

Embedding is opt-in. The default config disables RAG; full-text search (`--grep`) works without it. To enable RAG:

```bash
thrum config set llm.embedding.enabled true
thrum config set llm.embedding.provider ollama --force
thrum config set llm.embedding.base_url http://localhost:11434 --force
thrum config set llm.embedding.model "granite-embedding:30m-english"
```

For non-English projects use `granite-embedding-multilingual-97m`.

Memory IDs take their prefix from the repo (git remote URL, then the main worktree basename, then the working-directory
basename, normalized). To override:

```bash
thrum config set id_prefix "my-repo"
```

Rate limit and backfill knobs: `embedding.max_per_minute` (default 60) and `embedding.backfill_on_boot` (default true).
