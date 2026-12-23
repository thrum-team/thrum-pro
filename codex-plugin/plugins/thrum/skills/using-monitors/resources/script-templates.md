# Monitor Script Templates And Registration

## Pane Prompt Script (`plan-nudge.sh`)

```bash
#!/usr/bin/env bash
# plan-nudge.sh: prompt my own pane to follow up on my plan.
# Edit AGENT and PROMPT when the plan moves. The monitor stays as it is.
AGENT="<your-agent>"
PROMPT="Check how implementation of <plan> is going. If the blockers have not moved since the last check, notify the coordinator or the orchestrators working on it."

if command -v timeout >/dev/null; then
  T=timeout
elif command -v gtimeout >/dev/null; then
  T=gtimeout
else
  echo "PLAN-NUDGE: install timeout or gtimeout" >&2
  exit 2
fi
"$T" 30 thrum tmux send "$AGENT" "$PROMPT" >/dev/null 2>&1
rc=$?
case "$rc" in
  0) exit 0 ;;
  3 | 4)
    echo "WARN: PLAN-NUDGE send exit $rc, the prompt was typed into $AGENT but its submit is not confirmed; look at the pane"
    exit 0
    ;;
  *)
    echo "PLAN-NUDGE: thrum tmux send to $AGENT failed with exit $rc"
    exit "$rc"
    ;;
esac
```

Test by hand and register:

```bash
chmod +x <script-dir>/plan-nudge.sh
<script-dir>/plan-nudge.sh    # run once by hand: the prompt lands, nothing prints

thrum monitor start --name plan-nudge-<your-agent> --to @<your-agent> \
  --match 'PLAN-NUDGE' --schedule "0 */2 * * *" --cwd <your-worktree> -- \
  <script-dir>/plan-nudge.sh
```

## Script Check (`disk-check.sh`)

```bash
#!/usr/bin/env bash
# disk-check.sh: report the root volume when it passes the threshold.
if command -v timeout >/dev/null; then
  T=timeout
elif command -v gtimeout >/dev/null; then
  T=gtimeout
else
  echo "CHECK-DISK: install timeout or gtimeout" >&2
  exit 2
fi
"$T" 10 df -P / | awk -v limit=90 '
  NR == 2 && $5 ~ /^[0-9]+%$/ {
    sub(/%$/, "", $5)
    usage = $5 + 0
    valid = 1
  }
  END {
    if (!valid) exit 2
    if (usage < limit) exit 0
    printf "CHECK-DISK: root volume at %d percent used, free space then rerun df -h /\n", usage
    exit 3
  }'
probe_status=("${PIPESTATUS[@]}")
if (( probe_status[0] != 0 )); then
  exit "${probe_status[0]}"
fi
exit "${probe_status[1]}"
```

Register:

```bash
chmod +x <script-dir>/disk-check.sh
thrum monitor start --name disk-check --to @<your_agent_name> \
  --match '^CHECK-DISK:' --schedule "*/15 * * * *" -- <script-dir>/disk-check.sh
```
