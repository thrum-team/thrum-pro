---
name: troubleshooting-thrum
description:
  "Use for daemon down, connection refused, dial unix, database locked, or agent
  looks dead (diagnosing-fleet-and-daemon). Use for unknown recipient, no second
  hop, or cross-box routing (routing-messages-across-daemons). Use for Usage not
  enabled, not_installed, or version_mismatch (setting-up-account-usage). Use
  for docs wrong or stale llms.txt (fixing-documentation-errors)."
# source: claude-plugin/skills/troubleshooting-thrum/SKILL.md
---

## Troubleshooting Thrum

Load the skill for the operation that failed. Keep the exact error and the
command or surface that produced it.

### Daemon or fleet health

Load the `diagnosing-fleet-and-daemon` skill for daemon down, connection
refused, dial unix, database locked, or an agent that looks dead.

- Run `thrum daemon status` from the affected worktree and record the socket or
  database error if status fails.
- Record the affected daemon or host and the last operation that worked. For an
  apparently dead agent, include its qualified name.
- Follow the skill's pre-restart checks before restarting a daemon.

### Message routing

Load the `routing-messages-across-daemons` skill for unknown recipient, no
second hop, or a message that cannot reach another box.

- Keep the exact address and error together. An unknown recipient and an
  explicit no-second-hop refusal lead to different route checks.
- Use the recipient's qualified address when you know it and follow the skill to
  check reachability from the sending daemon.
- Keep existing proxy rows when investigating a no-second-hop refusal. The
  routing skill covers how to identify the intended home daemon.

### Account usage

Load the `setting-up-account-usage` skill when quotas and usage are missing, the
team view has no Accounts section, or it reports Usage not enabled,
not_installed, version_mismatch, or unavailable.

- Record the runtime and the exact status shown by the affected daemon.
- Follow the skill's check for that status. It covers configuration,
  installation, and compatibility of the usage component.

### Documentation

Load the `fixing-documentation-errors` skill for stale `llms.txt`, wrong docs,
missing flags, stale help text, or examples that disagree with the command.

- Keep the page, example, or help text and the command that contradicts it.
- Check the live help and source for the intended behavior, then follow the
  skill to correct the relevant documentation.
