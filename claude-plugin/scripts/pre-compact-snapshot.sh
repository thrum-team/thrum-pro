#!/usr/bin/env bash
# PreCompact stdout is passed to Claude's summarizer. Leave it empty.
set -euo pipefail

NOW=$(date +%s)
INPUT=$(cat)
if command -v jq >/dev/null 2>&1; then
  _sub_agent_id=$(printf '%s' "$INPUT" | jq -r '.agent_id // empty' 2>/dev/null || true)
else
  _sub_agent_id=$(printf '%s' "$INPUT" | sed -n 's/.*"agent_id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' 2>/dev/null || true)
fi
if [ -n "$_sub_agent_id" ]; then exit 0; fi
# shellcheck source=auto-compact-snapshot.sh
source "${BASH_SOURCE[0]%/*}/auto-compact-snapshot.sh"
if auto_snapshot_resolve "${THRUM_HOME:-.}" && auto_snapshot_signal "$INPUT"; then
  auto_snapshot_pre "$NOW"
fi
exit 0
