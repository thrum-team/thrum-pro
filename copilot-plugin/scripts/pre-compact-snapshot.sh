#!/usr/bin/env bash
# Older Thrum binaries may not have the native handler yet. A snapshot hook
# failure must leave Copilot's compaction intact.
if command -v thrum >/dev/null 2>&1; then
  thrum hook auto-snapshot copilot >/dev/null || true
fi
