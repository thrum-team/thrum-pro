#!/usr/bin/env bash
# PreCompact stdout is passed to Claude's summarizer. Leave it empty.
set -euo pipefail

NOW=$(date +%s)
INPUT=$(cat)
# shellcheck source=auto-compact-snapshot.sh
source "${BASH_SOURCE[0]%/*}/auto-compact-snapshot.sh"
if auto_snapshot_resolve "${THRUM_HOME:-.}" && auto_snapshot_signal "$INPUT"; then
  auto_snapshot_pre "$NOW"
fi
exit 0
