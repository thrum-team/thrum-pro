# Other runtimes (survey 2026-10-21, agents' own reports, mostly not measured)

The pattern works on every runtime. What changes is where the index lives and
where the skill is installed. In every case, specify the worktree with
`thrum --repo '/absolute/path/to/worktree'` so a fresh shell resolves the
correct worktree.

| Runtime     | Where the trigger index goes (always loaded)        | Skill location                                    | Limits                                                                                                                                                    |
| ----------- | --------------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Claude Code | `~/.claude/projects/<slug>/memory/MEMORY.md`        | `~/.claude/skills/`                               | 24.4KB index read limit                                                                                                                                   |
| Codex       | AGENTS.md chain                                     | `~/.agents/skills/`                               | ~32KiB `project_doc_max_bytes`; MEMORY.md not read                                                                                                        |
| OpenCode    | AGENTS.md / CLAUDE.md (loaded in full)              | `~/.config/opencode/skills/` or `.claude/skills/` | skill description always loaded: keep it short                                                                                                            |
| Muse        | its own MEMORY.md (native read_memory)              | already sees `~/.claude/skills/`                  | no cutoff at 40KB (measured 2026-10-21, 401 lines); higher untested. Prefers its own topic files; use thrum IDs only for rules shared with other runtimes |
| Cursor      | `.cursor/rules/<name>.mdc` with `alwaysApply: true` | `.cursor/skills/`                                 | always-apply text loads in full, so this saves the most                                                                                                   |
| Copilot     | AGENTS.md or the Copilot plugin                     | `~/.copilot/installed-plugins/`                   | ~41KB output cap on prime                                                                                                                                 |
| AGY         | AGENTS.md / GEMINI.md / `.agents/rules/`            | `.agents/skills/`                                 | 24KB per file, 20k-token rules budget; tool is `run_command`                                                                                              |

Each box needs its own installed copy in its runtime's skill location, and thrum
memory IDs are local to each box's daemon.
