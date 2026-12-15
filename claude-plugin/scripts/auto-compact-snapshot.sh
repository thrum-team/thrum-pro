#!/usr/bin/env bash
# Shared by the Claude PreCompact and PostCompact handlers.

auto_snapshot_resolve() {
  local root home file requested name
  command -v jq >/dev/null 2>&1 || return 1
  root=$(cd -- "$1" && pwd -P) || return 1
  home=$(cd -- "$HOME" && pwd -P) || return 1
  while [ ! -d "$root/.thrum" ] || [ "$root" = "$home" ]; do
    [ "$root" != / ] || return 1
    root=$(dirname -- "$root")
  done

  requested=${THRUM_AGENT_ID:-${THRUM_NAME:-}}
  requested=${requested%%@*}
  AUTO_AGENT=""
  for file in "$root/.thrum/identities/"*.json; do
    [ -f "$file" ] || continue
    name=$(jq -er '.agent.Name | strings | select(test("^[A-Za-z0-9_:-]+$"))' "$file" 2>/dev/null) || continue
    [ -z "$requested" ] || [ "$requested" = "$name" ] || continue
    [ -z "$AUTO_AGENT" ] || return 1
    AUTO_AGENT=$name
    AUTO_IDENTITY=$file
  done
  [ -n "$AUTO_AGENT" ] || return 1
  AUTO_WORKTREE=$root
  AUTO_PARENT=$(jq -r '.parent // empty' "$AUTO_IDENTITY")
  AUTO_STATE="$root/.thrum/var/claude-auto-compact/$AUTO_AGENT"
  AUTO_OUTPUT="$root/.thrum/restart/$AUTO_AGENT-auto-compact.md"
}

auto_snapshot_hash() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum | cut -d ' ' -f 1
  else
    shasum -a 256 | cut -d ' ' -f 1
  fi
}

auto_snapshot_signal() {
  local payload=$1
  AUTO_TRANSCRIPT=$(jq -er '.transcript_path | strings | select(startswith("/"))' <<< "$payload" 2>/dev/null) || return 1
  AUTO_NATIVE_SESSION=$(jq -er '.session_id | strings | select(length > 0)' <<< "$payload" 2>/dev/null) || return 1
  AUTO_PROMPT=$(jq -r '.prompt_id // ""' <<< "$payload") || return 1
  AUTO_TRIGGER=$(jq -r '.trigger // ""' <<< "$payload") || return 1
  AUTO_SESSION_KEY=$(printf '%s\0' "$AUTO_NATIVE_SESSION" "$AUTO_TRANSCRIPT" | auto_snapshot_hash) || return 1
  AUTO_PRE_FILE="$AUTO_STATE/$AUTO_SESSION_KEY.pre"
}

auto_snapshot_manual_nonce() {
  local file="$AUTO_WORKTREE/.thrum/restart/$AUTO_AGENT.md"
  local now=$1 mtime first_line
  [ -s "$file" ] || return 0
  # A single stat dialect works on both macOS and Linux.
  mtime=$(perl -e 'my @s = stat($ARGV[0]); print $s[9] if @s' "$file") || return 0
  [ -n "$mtime" ] && [ "$((now - mtime))" -ge 0 ] && [ "$((now - mtime))" -le 300 ] || return 0
  IFS= read -r first_line < "$file" || return 0
  case "$first_line" in
    *'ON RESUME — you were COMPACTED, not restarted.'*) ;;
    *) return 0 ;;
  esac
  sed -n 's/^<!-- snapshot-nonce: \([A-Za-z0-9_-][A-Za-z0-9_-]*\) -->$/\1/p' "$file" | tail -n 1
}

auto_snapshot_cutoff() {
  # Work backwards from the observed file size. A partially appended JSONL
  # record remains outside the request even if the runtime later finishes it.
  perl -e '
    open my $file, "<:raw", $ARGV[0] or exit 1;
    my $end = -s $file;
    while ($end > 0) {
      my $start = $end > 8192 ? $end - 8192 : 0;
      seek $file, $start, 0 or exit 1;
      read($file, my $chunk, $end - $start) == $end - $start or exit 1;
      my $line = rindex($chunk, "\n");
      if ($line >= 0) { print $start + $line + 1; exit }
      $end = $start;
    }
    exit 1;
  ' "$AUTO_TRANSCRIPT"
}

auto_snapshot_write() {
  local dest=$1 temp
  temp=$(mktemp "$AUTO_STATE/.write.XXXXXX") || return 1
  if ! cat > "$temp" || ! mv -f -- "$temp" "$dest"; then
    rm -f -- "$temp"
    return 1
  fi
}

# Serialize receipt updates and keep the most recent 32 events for a native
# session. The compaction ID also deduplicates a post with no summary.
auto_snapshot_claim() {
  perl -MFcntl=:flock -MFile::Temp=tempfile -e '
    my ($path, $state, $id, $digest) = @ARGV;
    open my $lock, ">>", "$path.lock" or exit 2;
    flock $lock, LOCK_EX or exit 2;
    my @history;
    if (-e $path) {
      open my $in, "<", $path or exit 2;
      while (my $record = <$in>) {
        chomp $record;
        my ($claimed_id, $claimed_digest) = split / /, $record, 2;
        exit 1 if $claimed_id eq $id || ($digest ne "" && ($claimed_digest // "") eq $digest);
        push @history, $record;
      }
    }
    push @history, "$id $digest";
    splice @history, 0, @history - 32 if @history > 32;
    my ($out, $temp) = tempfile(".receipt.XXXXXX", DIR => $state, UNLINK => 1);
    print {$out} "$_\n" for @history;
    close $out or exit 2;
    rename $temp, $path or exit 2;
  ' "$AUTO_STATE/$1" "$AUTO_STATE" "$2" "$3"
}

auto_snapshot_run() (
  local args=(
    --runtime claude --agent "$AUTO_AGENT" --worktree "$AUTO_WORKTREE"
    --transcript "$AUTO_TRANSCRIPT" --output "$AUTO_OUTPUT"
    --compaction-id "$AUTO_ID" --cutoff "$AUTO_CUTOFF"
    --compaction-started-at "$AUTO_STARTED"
  )
  if [ -n "$AUTO_NONCE" ]; then
    args+=(--manual-snapshot-nonce "$AUTO_NONCE")
  fi
  cd -- "$AUTO_WORKTREE" || return 1
  export THRUM_HOME="$AUTO_WORKTREE" THRUM_NAME="${AUTO_AGENT%%@*}" THRUM_AGENT_ID="$AUTO_AGENT"
  thrum context auto-snapshot "${args[@]}"
)

auto_snapshot_failure() (
  local phase=$1 reason=$2 target send_rc claim_rc=0
  local receipt="${AUTO_ID:-session ${AUTO_NATIVE_SESSION:-unknown}, prompt ${AUTO_PROMPT:-unknown}}"
  local var="$AUTO_WORKTREE/.thrum/var"
  local log="$var/postcompact-nudge.log"
  local message="Claude auto-compact snapshot $phase ($receipt): $reason. See $log."
  if [ "$phase" = "CLI handoff failed" ] && [ -n "${AUTO_ID:-}" ]; then
    auto_snapshot_claim "$AUTO_SESSION_KEY.failed" "$AUTO_ID" "" || claim_rc=$?
    [ "$claim_rc" -ne 1 ] || return 0
  fi
  mkdir -p -- "$var" || true
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$message" >> "$log" || true
  cd -- "$AUTO_WORKTREE" || return 0
  export THRUM_HOME="$AUTO_WORKTREE" THRUM_NAME="${AUTO_AGENT%%@*}" THRUM_AGENT_ID="$AUTO_AGENT"
  for target in "$AUTO_AGENT" "$AUTO_PARENT"; do
    [ -n "$target" ] || continue
    send_rc=0
    printf '%s\n' "$message" | thrum send --to "@${target#@}" --stdin >/dev/null 2>&1 || send_rc=$?
    if [ "$send_rc" -ne 0 ]; then
      printf '%s Claude auto-compact snapshot alert (%s) to @%s failed (rc=%s)\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$receipt" "${target#@}" "$send_rc" >> "$log" || true
    fi
  done
)

auto_snapshot_handoff() {
  local rc=0 cli_log="$AUTO_STATE/cli.log"
  AUTO_RESULT=$(auto_snapshot_run 2>> "$cli_log") || rc=$?
  # A valid failed disposition already belongs to T1. Some request failures
  # (e.g. an unavailable CLI) leave no matching disposition for T1 to report.
  AUTO_STATUS=$(jq -ers --arg id "$AUTO_ID" '
    select(length == 1) | .[0] | select(.compaction_id == $id)
    | .status | select(. == "written" or . == "skipped" or . == "coalesced" or . == "failed")
  ' <<< "$AUTO_RESULT" 2>/dev/null) || AUTO_STATUS=""
  if [ "$AUTO_STATUS" = failed ]; then
    if ! jq -e '.failure_reported == true' <<< "$AUTO_RESULT" >/dev/null; then
      auto_snapshot_failure "CLI handoff failed" "CLI reported failure without a durable notice (rc=$rc); CLI log: $cli_log"
    fi
    return 1
  fi
  if [ "$rc" -ne 0 ] || [ -z "$AUTO_STATUS" ]; then
    auto_snapshot_failure "CLI handoff failed" "no matching terminal disposition (rc=$rc); CLI log: $cli_log"
    return 1
  fi
}

auto_snapshot_enqueue_pre() {
  local now=$1 ticket digest
  digest=$(printf '%s\0' "$AUTO_SESSION_KEY" "$AUTO_PROMPT" "$AUTO_TRIGGER" "$AUTO_CUTOFF" | auto_snapshot_hash) || return 1
  AUTO_ID="claude-$digest"
  if [ -r "$AUTO_PRE_FILE" ] && jq -e --arg id "$AUTO_ID" '.id == $id' "$AUTO_PRE_FILE" >/dev/null 2>/dev/null; then
    return 0
  fi
  AUTO_STARTED=$(perl -MPOSIX=strftime -e 'print strftime("%Y-%m-%dT%H:%M:%SZ", gmtime($ARGV[0]))' "$now") || return 1
  AUTO_NONCE=$(auto_snapshot_manual_nonce "$now") || return 1
  ticket=$(jq -cn --arg id "$AUTO_ID" --arg cutoff "$AUTO_CUTOFF" --arg prompt "$AUTO_PROMPT" \
    --arg trigger "$AUTO_TRIGGER" --arg started "$AUTO_STARTED" --arg nonce "$AUTO_NONCE" \
    '{id:$id, cutoff:$cutoff, prompt:$prompt, trigger:$trigger, started:$started, nonce:$nonce}') || return 1
  mkdir -p -- "$AUTO_STATE" || return 1
  printf '%s\n' "$AUTO_ID" | auto_snapshot_write "$AUTO_STATE/latest" || return 1
  printf '%s\n' "$ticket" | auto_snapshot_write "$AUTO_PRE_FILE" || return 1
  (auto_snapshot_handoff || true) </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null || true
}

auto_snapshot_defer_failure() {
  auto_snapshot_failure "$@" </dev/null >/dev/null 2>&1 &
  disown 2>/dev/null || true
}

auto_snapshot_pre() {
  if ! AUTO_CUTOFF=$(auto_snapshot_cutoff); then
    auto_snapshot_defer_failure "pre-admission failed" "cannot capture a complete JSONL record from $AUTO_TRANSCRIPT"
  elif ! auto_snapshot_enqueue_pre "$1"; then
    auto_snapshot_defer_failure "pre-admission failed" "cannot record the PreCompact request"
  fi
}

auto_snapshot_accept_post() {
  local ticket post_key="" summary claim_rc=0
  auto_snapshot_signal "$1" || return 1
  [ -f "$AUTO_PRE_FILE" ] || return 1
  ticket=$(cat -- "$AUTO_PRE_FILE") || return 1
  jq -e --arg prompt "$AUTO_PROMPT" --arg trigger "$AUTO_TRIGGER" \
    '(.prompt == $prompt or .prompt == "" or $prompt == "")
     and (.trigger == $trigger or .trigger == "" or $trigger == "")' <<< "$ticket" >/dev/null || return 1
  AUTO_ID=$(jq -er '.id' <<< "$ticket") || return 1
  AUTO_CUTOFF=$(jq -er '.cutoff' <<< "$ticket") || return 1
  AUTO_STARTED=$(jq -er '.started' <<< "$ticket") || return 1
  AUTO_NONCE=$(jq -r '.nonce' <<< "$ticket") || return 1
  # Claude emits its boundary after PostCompact returns. Recent summary
  # digests keep delayed replays in a prompt from claiming a newer pre.
  summary=$(jq -c '.compact_summary | strings | select(length > 0)' <<< "$1") || return 1
  if [ -n "$summary" ]; then
    post_key=$(printf '%s\0' "$AUTO_PROMPT" "$AUTO_TRIGGER" "$summary" | auto_snapshot_hash) || return 1
  fi
  auto_snapshot_claim "$AUTO_SESSION_KEY.post" "$AUTO_ID" "$post_key" || claim_rc=$?
  if [ "$claim_rc" -gt 1 ]; then
    auto_snapshot_defer_failure "follow-up withheld" "cannot record the PostCompact receipt"
  fi
  [ "$claim_rc" -eq 0 ]
}

auto_snapshot_output_id() {
  # Match only T1's front matter. A similarly named key in the synthesized
  # body does not identify the publication.
  awk '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { if (kind && count == 1) print id; exit }
    $0 == "kind: auto-compact-snapshot" { kind = 1 }
    /^compaction_id: [^[:space:]]+$/ { count++; id = substr($0, 16) }
    NR == 6 { exit }
  ' "$1"
}

auto_snapshot_deliver() (
  local tmux_session=$1 rc=0 output written_id
  cd -- "$AUTO_WORKTREE" || return 0
  export THRUM_HOME="$AUTO_WORKTREE" THRUM_NAME="${AUTO_AGENT%%@*}" THRUM_AGENT_ID="$AUTO_AGENT"
  # The duplicate CLI request waits for this pre-hook job's own result. The
  # canonical output may already contain another compaction's snapshot.
  [ "$(cat -- "$AUTO_STATE/latest")" = "$AUTO_ID" ] || return 0
  auto_snapshot_handoff && [ "$AUTO_STATUS" = written ] || return 0
  [ "$(cat -- "$AUTO_STATE/latest")" = "$AUTO_ID" ] || return 0
  output=$(jq -er '.output' <<< "$AUTO_RESULT") || output=""
  if [ "$output" != "$AUTO_OUTPUT" ]; then
    auto_snapshot_failure "follow-up withheld" "written disposition names an unexpected output path"
    return 0
  fi
  if [ ! -s "$output" ]; then
    auto_snapshot_failure "follow-up withheld" "written snapshot is missing or empty: $output"
    return 0
  fi
  written_id=$(auto_snapshot_output_id "$output") || written_id=""
  if [ -z "$written_id" ]; then
    auto_snapshot_failure "follow-up withheld" "written snapshot has no readable publication ID: $output"
    return 0
  fi
  [ "$written_id" = "$AUTO_ID" ] || return 0
  if [ -z "$tmux_session" ]; then
    auto_snapshot_failure "follow-up withheld" "no tmux session resolved"
    return 0
  fi
  thrum tmux send --confirm-submission -- "$tmux_session" \
    "Thrum generated an auto-compact snapshot. Read $output in full. Do not blindly re-read files already summarized there. Before acting on a Next Action, check your queue, recent messages, and git (for example, git merge-base --is-ancestor <tip> origin/<project-branch>) to verify whether it is already done, then resume." \
    >> "$AUTO_STATE/cli.log" 2>&1 || rc=$?
  if [ "$rc" -eq 6 ]; then
    printf '%s Claude auto-compact snapshot (%s): follow-up send queued pending delivery (rc=%s); check queue status later\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$AUTO_ID" "$rc" >> "$AUTO_STATE/cli.log" || true
  elif [ "$rc" -ne 0 ]; then
    auto_snapshot_failure "follow-up unconfirmed" "tmux send exited with rc=$rc"
  fi
)
