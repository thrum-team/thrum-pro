---
name: running-in-docker
description:
  "Operating inside a Thrum Docker child container - transfer-branch git
  workflow (git merge transfer/<name>, git push . HEAD:transfer/<name>), thrum
  issues instead of beads, no GitHub access, first-run runtime state, and
  credential rules"
# source: claude-plugin/skills/running-in-docker/SKILL.md
---

## Running in a Thrum Docker Child Container

Rules and workflow for operating inside a paired Thrum Docker child container.

### Transfer-Branch Git Workflow

- **Never check out `transfer/<name>`.** Work on a normal local branch or
  worktree.
- **Pull changes from parent/peer:**

  ```bash
  git merge transfer/<name>
  ```

- **Push changes to parent/peer:**

  ```bash
  git push . HEAD:transfer/<name>
  ```

  Never force-push (`--force` / `-f` is forbidden). The daemon watches the ref
  update and transfers the incremental bundle automatically.

- **Resolve conflicts:** When a conflict notice arrives, follow the exact
  commands in the notice (merge into a working branch, resolve conflicts,
  commit, and push back to `transfer/<name>`).
- **Route arrival notices:**

  ```bash
  thrum bundle notify <name> [--peer <peer>] --add|--remove|--set <agent>...
  ```

- **Inspect or manually sync:**

  ```bash
  thrum bundle status [<name>]
  thrum bundle sync <name>   # manual backup only; normal sync is automatic
  ```

- **Git identity:** `thrum container up` forwards the host repo's
  `git user.name` and `user.email` into the container's repo config before
  `thrum init`.

### No GitHub Access

Containers have no GitHub credentials and no remote push access. Exchange all
code with the parent or peers through `transfer/<name>` via the Thrum daemon.

### Work Tracking: Thrum Issues, Not Beads

- Use `thrum issue` (`thrum issue list`, `thrum issue show`, etc.) for all issue
  tracking.
- Never use `bd` (beads) inside the container.
- The container counts as the same repository and syncs Thrum issues with the
  parent daemon automatically.

### First-Run Runtime State

Fresh runtimes in a container may block on interactive first-run prompts
(onboarding, workspace trust).

- **Claude Code:** `~/.claude.json` must be pre-seeded with onboarding complete
  and the repo path trusted. The image build/entrypoint handles this for the
  baked repo path; if an onboarding or trust prompt appears, inspect
  `~/.claude.json`.
- **Other runtimes:** Pre-seed any required non-interactive / first-run state
  before launching agents in tmux.

### Credentials and Claude Code Rules

- Credentials are delivered by the parent via Thrum's vault over the pairing.
  Never use host bind mounts, image layers, or build args for credentials.
- **Claude Code:**
  - `ANTHROPIC_API_KEY` must be absent.
  - Only one credential source is allowed: `CLAUDE_CODE_OAUTH_TOKEN` delivered
    from the vault (no second credential source).
