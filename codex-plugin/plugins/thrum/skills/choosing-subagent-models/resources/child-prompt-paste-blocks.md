# Child Prompt Paste Blocks & Raw-Pane Fallback

## Paste blocks for child prompts

Paste these verbatim into a child prompt when the work involves the named
activity.

--- SUB-AGENT HYGIENE ---

- No kill -0, Monitor or until-loop polling.
- No pgrep -f.
- Kill only by a captured PID number.
- Use rm -r, never rm -rf; a variable path uses "${d:?}".
- No 2>/dev/null on destructive commands.
- Bounded timeouts on everything.
- Remove only the worktree you created in this task, by its recorded path, never
  with --force.
- Never demonstrate an unguarded destructive idiom, even on a literal path. ---
  END SUB-AGENT HYGIENE ---

--- TESTS ---

- To prove a selector resolves, use `go test <pkg> -list '<selector>'` plus a
  `-list '^TestNoSuchThingAtAll$'` negative control that must list zero tests.
  Never `-run '<sel>' -list '.*'`.
- Use `thrum issue list` with `--status` / `--type` / `--parent` filters.
- A timeout with 0 FAIL is neither red nor green: classify it as a bound
  failure, read the panic's "running tests:" line, and re-run wider. --- END
  TESTS ---

--- WORKTREE TEARDOWN & SALVAGE ---

- Retire an implementer and remove its worktree yourself only when its epic or
  plan has no further task for it; do not defer that to a later coordinator
  audit. Between tasks of the same epic or plan, keep the implementer running
  and give it the next task; remove only the worktree of a branch that has
  landed. Keep the planned number of implementers filled: replace a seat that
  stalls or retires. Scope: implementers only; brainstormer and researcher
  worktrees are kept.
- Before any teardown, enumerate with both flags:
  `git -C <wt> status --porcelain --untracked-files=all --ignored -- .thrum`.
- Salvage anything found to a durable path (not /tmp), one subdirectory per
  worktree, filenames path-flattened.
- Never glob `.thrum/context/*.md`; salvage exact named files only, and assert
  no `project_state.md` landed in any salvage output.
- Verify salvage by name set first, then `cmp` each file, with a negative
  control proving `cmp` detects a difference.
- Kill the tmux session first (`thrum tmux kill <session>`), verify it is gone,
  then plain `git worktree remove`, never `--force`.
- Afterwards verify by effect: gone from `git worktree list` and from disk, and
  every remaining live pane's cwd still resolves
  (`tmux list-panes -a -F '#{pane_current_path}'`, then
  `git rev-parse --show-toplevel` per pane).
- Build the in-use protection set from live pane cwds, not from a name or
  registry list.
- Report the removal count and the registry delta separately. --- END WORKTREE
  TEARDOWN & SALVAGE ---

## Raw-pane capture fallback (older binary without `--format`)

**Fallback — only if `--format` is unavailable (older binary):** read the bare
exit status before stdout, then grep the raw pane by position, never by content
(the raw footer's separators are U+00A0 non-breaking spaces, so `grep "Model: "`
with a trailing space returns ZERO on a pane that plainly displays a model). Use
a fresh scratch file for the capture:

```bash
CAPTURE_FILE='/path/to/fresh/scratch/capture.txt'
thrum tmux capture 'agent-name' --lines 12 > "$CAPTURE_FILE"
rc=$?
[ "$rc" -eq 0 ] || { echo "CAPTURE FAILED — this is NOT an empty pane"; exit 1; }
grep -v 'tmux capture' "$CAPTURE_FILE" | grep 'Model:' | tail -1
```
