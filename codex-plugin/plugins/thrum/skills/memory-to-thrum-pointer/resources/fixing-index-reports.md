# Fixing an index report

`thrum prime` can print a section at a fresh start that lists problems in your
runtime's shared index file. On runtimes whose shared index keys on the main
checkout across worktrees (such as Claude Code), only the `coordinator` role
receives this report. Fix findings in that file:

| Runtime     | Index file                                                                                                                    |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------- |
| Claude Code | `~/.claude/projects/<slug>/memory/MEMORY.md` (the report prints the path)                                                     |
| Muse        | `~/.local/share/muse/memory/personal/MEMORY.md`                                                                               |
| Codex       | `~/.codex/AGENTS.md`, or `AGENTS.md` in `$CODEX_HOME` when that is set to an absolute path (create it when it does not exist) |

Other agents on the machine share the file: read it again just before you edit,
change only the lines named, and match each finding by its ID, because the line
numbers move when another agent edits the file. To judge a finding, read the
memory with `thrum memory show <ID> --format body --zoom full`.

Nothing in an index is ever deleted. Removing an entry is a human decision, and
no finding below asks you to do it.

The Codex and Muse files are shared by every project on the machine, but a
project's memories live in that project's own store, so a line can point to a
memory that belongs to another project. Such a line reads `not found` here and
is not a mistake: leave it where it is.

| Finding                 | Meaning                                                                           | Do                                                                                                                                      |
| ----------------------- | --------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- |
| `WRONG line N`          | the line points to a memory that is purged, archived or unknown                   | repoint it to the replacement record when clear; otherwise leave it and tell the owner (below)                                          |
| `CHECK line N`          | the line's text differs from the memory's text (`memory says:`)                   | replace the text before `→` with the memory's text; keep the ID                                                                         |
| `MISSING <text> → <id>` | a box-wide memory has no line in this runtime's file                              | add the line ``- <text> → `<id>` `` to this file; the memory may already be in another runtime's index, and the same line fixes it here |
| `STRAY line N`          | the line holds an ID that the report could not read as a pointer                  | read the line; if it is meant as a pointer, rewrite it as ``- <trigger> → `<id>` ``, otherwise leave it                                 |
| `SIZE <path> is NN%`    | the file is over 75% of 32,768 bytes, the size the report treats as Codex's limit | shorten the longest lines, keeping every pointer; the line has no per-line fix                                                          |

An entry packed on one line with `·` is a separate entry: change only the one
the finding names.

For a `MISSING` line: the tag `indexed_in:runtime_memory` is box-wide, so each
runtime's report lists the memory until that runtime's own file has the line.
When you add a box-wide memory, add its line to every runtime index file you can
reach on this machine: the Claude file for this project, the Codex file and the
Muse file in the table above. Add only; never change another line there. Skip a
file you cannot find (except your own runtime's file, which the report says to
create) and say in your report which file you skipped. An entry you add to a
file that is not your runtime's is written by you, never by thrum. If an index
file is tracked in a repository (for example an AGENTS.md chain; check with
`git ls-files --error-unmatch <path>` run in its directory), edit it only where
this skill already tells you to edit that file, and leave any other tracked file
as it is. In your report, say which files you changed and which you left.

For a `WRONG` line:

- Replaced memory: find the replacement memory with `thrum memory search` on the
  old memory's text. If one active memory plainly replaces it, repoint the line:
  put the replacement's ID after `→` and its text before it, written the way the
  old line was written. If you cannot tell which memory replaced it, treat the
  line as the next case.
- Purged, `not found`, or archived with no replacement: you cannot repoint the
  line. Leave it in place and change nothing. The report keeps listing it at
  each fresh start. Tell the owner, who decides whether to remove it.
