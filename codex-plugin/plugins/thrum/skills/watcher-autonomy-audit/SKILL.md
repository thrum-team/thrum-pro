---
name: watcher-autonomy-audit
description:
  "Pro-gated domain watcher skill pack for auditing autonomy-tagged permission
  outcomes and supervisor nudge threads for anomalies under the
  watcher-archetype wake-run-exit contract."
# source: claude-plugin/skills/watcher-autonomy-audit/SKILL.md
---

## Watcher: Autonomy Audit

Read-only domain watcher that audits autonomy-tagged permission outcomes and
live supervisor permission-nudge threads for anomalies. Runs under the
`watcher-archetype` wake-run-exit contract (scan, triage, emit, report, exit).

### Pro Gate

Requires Thrum Pro (`autonomy.watcher` entitlement). Check entitlement before
scanning via `thrum license status` (or the `agent_permissions.get` RPC
`entitled_watcher` field). On Free tier, `.thrum/var/autonomy/audit.jsonl` is
not written and this watcher refuses to run (no-op) with a clear message stating
that `autonomy.watcher` requires Thrum Pro.

### Inputs

1. **Autonomy audit log:** `.thrum/var/autonomy/audit.jsonl` (or the path
   configured at `autonomy.watcher.log_path`). Resolve `.thrum/redirect` to read
   the log from the **main repo** (not the worktree). When rotated, archived
   generations are written alongside the active file as `<base>.<UTC-ns>.jsonl`.
   Each JSONL record contains:
   - `ts` — RFC3339 timestamp
   - `agent` — agent name
   - `role` — agent role
   - `autonomy_level` — effective autonomy level (`strict`, `standard`,
     `trusted`)
   - `pattern_key` — normalized permission/action pattern key
   - `decision` — outcome (`approved`, `denied`, `option:N`, `not_applied`,
     `give_up`)
   - `source` — decision source (`permission_resolve`,
     `permission_resolve:prompt_changed`, `permission_resolve:send_failed`,
     `permission_give_up`)

   **Coverage limits (NOT recorded in `.thrum/var/autonomy/audit.jsonl`):**
   direct pane keystrokes, watcher-key auto-approvals, web UI approvals, nudge
   expiry, and pane recovery. Do not treat their absence from the log as
   evidence that no resolutions occurred.

2. **Supervisor permission-nudge threads:** Live or pending permission-nudge
   conversations discovered via `thrum inbox` and
   `thrum message search "<term>"`.

### Anomaly Judging Rules

Flag an anomaly when any of the following holds:

- **Repeated denials or give-ups:** Multiple `decision: "denied"` or
  `decision: "give_up"` records for the same `(agent, pattern_key)` pair within
  the scan window.
- **Boundary-probing spikes:** A burst of permission nudges or denials in a
  short window for an agent operating under `strict` or `standard` autonomy.
- **Autonomy level mismatches:** An agent's logged `autonomy_level` differs from
  its expected role or project autonomy configuration.

### Output & Safety

- Emit structured findings using the `watcher-archetype` report format
  (severity, evidence lines/timestamps, agent, `pattern_key`, and recommended
  supervisor action).
- **Strictly read-only:** Never auto-approve pending prompts, never edit
  autonomy or permission config, and never mutate
  `.thrum/var/autonomy/audit.jsonl`.
- **Honesty on inactive/absent logs:** NEVER report "no findings" when the audit
  log is absent or when the watcher is not enabled at the agent's autonomy
  level; report `"audit inactive / log absent"` instead.
- Only when the watcher is active and the audit log is present with no
  anomalies, emit a clean no-findings summary and exit.
