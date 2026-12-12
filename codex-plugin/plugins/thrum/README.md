# Thrum — Codex Plugin

Git-backed messaging for AI agent coordination. This plugin gives Codex agents
persistent identity, role discipline, an inbox for cross-session/cross-worktree
messages, and a SessionStart auto-prime that loads project state and unread mail
before the first turn.

## Install

```bash
codex plugin marketplace add thrum-team/thrum-pro
codex plugin add thrum@thrum-marketplace
```

See [INSTALL.md](./INSTALL.md) for prerequisites, the local-clone install path,
and one-time migration notes.

## Contents

| Surface                                  | What it provides                                                                                                                                                                                                                                        |
| ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `skills/`                                | The `thrum` umbrella skill, discipline and reference skills, and command-derived skills. Role skills ship with the Thrum binary.                                                                                                                         |
| `hooks/hooks.json`                       | Wires 8 hooks: SessionStart (`startup\|resume\|clear\|compact`), PreToolUse (Bash guards, tool-call log), PostToolUse, Stop; re-approve after every plugin upgrade (INSTALL.md)                                                                                                                                                                                  |
| `scripts/`                               | Stable `thrum hook run` commands with seven bundled legacy handlers, including `stop-check-messages.sh` and its `stop-set-idle.sh` helper (plus an install helper) |
| `.codex-plugin/plugin.json`              | Manifest (kept version-aligned with `claude-plugin/.claude-plugin/plugin.json` via `make ci`)                                                                                                                                                           |
| `../../.agents/plugins/marketplace.json` | Marketplace wrapper at `codex-plugin/.agents/plugins/marketplace.json`; `source.path: "./plugins/thrum"` (mirrors openai-bundled layout)                                                                                                                |

## Repository

This plugin is distributed from the
[thrum-pro](https://github.com/thrum-team/thrum-pro) repository.

## Security

Report vulnerabilities via the parent repository's issue tracker.

## License

Apache-2.0 — see the [thrum-pro repository LICENSE](https://github.com/thrum-team/thrum-pro/blob/main/LICENSE).
