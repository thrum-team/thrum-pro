#!/usr/bin/env bash
# SessionStart hook: inject `thrum prime` output into the agent's context.
#
# Emits the assembled banner+directive+briefing as plain stdout. Claude
# Code routes hook stdout through a size-gated path: small outputs
# (<~2KB) become inline `<system-reminder>` blocks delivered straight to
# the model; larger outputs get persisted to a `tool-results/<id>.txt`
# file with only the first ~2KB previewed inline (and a
# `<persisted-output>` wrapper showing the full file path).
#
#   - Uses plain stdout, not hookSpecificOutput.additionalContext —
#     Claude Code silently ignores that field for SessionStart hooks
#     (it lands in attachment.stdout, never attachment.additionalContext).
#   - A size-aware MUST-READ directive in hook stdout is not reliable —
#     system-reminder framing is treated as advisory, not imperative,
#     so agents rationalize deferring the Read.
#   - The MUST-READ directive moved to the daemon-emitted pane-typed
#     identity banner — that channel routes through the same input
#     path as user prompts, which the model treats more imperatively.
#
# Hook-level timeout is enforced by plugin.json; this script does not
# need a portable `timeout` wrapper.
#
# Output ordering for a registered agent (top → bottom):
#   1. Identity banner — agent / role / worktree / branch / module.
#      Always first; renders inside the 2KB preview.
#   2. Directive — single "auto-loaded, do not re-prime" message.
#      Always second so it lands inside the 2KB preview.
#   3. First-turn ack instruction — tells the agent to
#      emit a one-line ack as the first action of its turn. Produces
#      visible scrollback so humans can distinguish a healthy launch
#      from a stuck or failed one without probing. Pre-fills agent /
#      role / module from the captured whoami so only <intent> is
#      left to the agent.
#   4. Restart-snapshot preamble (existing). Hoisted only when the
#      briefing carries a `# Previous Session Context` block.
#   5. Briefing envelope + full prime output.

set -uo pipefail

# SessionStart time budget. ONE absolute Unix-seconds deadline for ALL Thrum
# work this hook starts, derived from the harness hook timeout (15s)
# minus a 2s margin, so the hook finishes and prints its own fallback before
# the harness kills it. Every stage (prime, readiness wait, retry, preamble
# probe) draws from the REMAINING budget. Exported once and inherited
# unchanged by every thrum child (whoami, prime --light, prime); never renewed.
HOOK_BUDGET_SECS=13
case "${THRUM_SESSIONSTART_DEADLINE:-}" in
  ''|*[!0-9]*) THRUM_SESSIONSTART_DEADLINE=$(( $(date +%s) + HOOK_BUDGET_SECS )) ;;
esac
export THRUM_SESSIONSTART_DEADLINE
BUDGET_NOTE=""

hook_budget_left() { printf '%s' $(( THRUM_SESSIONSTART_DEADLINE - $(date +%s) )); }
hook_log() { printf 'thrum SessionStart hook: %s\n' "$*" >&2; }

# Wait until the daemon reports this agent's session as registered
# (`thrum whoami --json`: source == "daemon" and a non-empty session_id), in
# short steps bounded by the remaining budget. Returns 0 when registered, 1
# when the budget ran out first.
wait_for_session_registered() {
  local who
  if ! command -v jq >/dev/null 2>&1; then
    if [ "$(hook_budget_left)" -gt 2 ]; then sleep 1; fi
    return 1
  fi
  while [ "$(hook_budget_left)" -gt 1 ]; do
    who=$(thrum whoami --json 2>/dev/null || true)
    if printf '%s' "$who" | jq -e '(.source == "daemon") and ((.session_id // "") != "")' >/dev/null 2>&1; then
      return 0
    fi
    sleep 0.2
  done
  return 1
}

# Project doesn't use thrum — silent no-op.
if ! command -v thrum >/dev/null 2>&1; then
  exit 0
fi
_r=$(pwd -P); _h=${HOME%/}
if [ -n "${THRUM_HOME:-}" ] && [ -d "${THRUM_HOME%/}/.thrum" ]; then _r="${THRUM_HOME%/}"; fi
while [ ! -d "$_r/.thrum" ] || [ "$_r" = "$_h" ]; do [ "$_r" = / ] && exit 0; _r=$(dirname "$_r"); done

# Capture whoami JSON ONCE, extract identity fields downstream.
# Keeping the RPC count at one preserves session-start latency.
WHOAMI_JSON=""
AGENT_ID=""
if command -v jq >/dev/null 2>&1; then
  WHOAMI_JSON=$(thrum whoami --json 2>/dev/null || true)
  AGENT_ID=$(printf '%s' "$WHOAMI_JSON" \
    | jq -r '(.name // "" | select(. != "")) // ((.agent_id // "") | split("@")[0] // "") | select(. != "")' 2>/dev/null \
    || true)
fi

if [ -z "$AGENT_ID" ]; then
  # No agent registered — preserve historical nudge so the user/agent
  # knows to prime manually after registration.
  echo "Run /thrum:prime to load your session context, identity, and any restart snapshots."
  exit 0
fi

# Extract additional banner fields. Each is best-effort: a missing
# field just renders as "unknown" in the banner, never aborts the hook.
AGENT_ROLE=$(printf '%s' "$WHOAMI_JSON" | jq -r '.role // empty' 2>/dev/null || true)
AGENT_WORKTREE=$(printf '%s' "$WHOAMI_JSON" | jq -r '.worktree // empty' 2>/dev/null || true)
AGENT_BRANCH=$(printf '%s' "$WHOAMI_JSON" | jq -r '.branch // empty' 2>/dev/null || true)
AGENT_MODULE=$(printf '%s' "$WHOAMI_JSON" | jq -r '.module // empty' 2>/dev/null || true)

# Strip any backticks from identity fields before interpolating into
# the markdown inline-code span in ACK_INSTRUCTION below — the
# identity validator blocks backticks upstream, so this is pure
# defensive hardening.
AGENT_ID="${AGENT_ID//\`/}"
AGENT_ROLE="${AGENT_ROLE//\`/}"
AGENT_MODULE="${AGENT_MODULE//\`/}"

# Capture prime's stderr: the failure reason was discarded before, so a failed
# auto-injection could not be diagnosed. The cause of the intermittent failure
# is UNPROVEN (a race with `thrum session start` is traced in source, not
# reproduced). Retry ONCE, only when the shared SessionStart deadline (if any)
# leaves room, then keep the LAST stderr line for the fallback text.
PRIME_ERR=$(mktemp 2>/dev/null) || PRIME_ERR=/dev/null
PRIME_OUTPUT=$(thrum prime 2>"$PRIME_ERR" || true)
if [ -z "$PRIME_OUTPUT" ]; then
  # Wait for the daemon to report the session registered (bounded by the
  # remaining budget), then retry once.
  if [ "$(hook_budget_left)" -gt 1 ]; then
    if ! wait_for_session_registered; then
      hook_log "daemon did not report the session registered before the retry (budget left $(hook_budget_left)s)"
    fi
  fi
  if [ "$(hook_budget_left)" -ge 1 ]; then
    PRIME_OUTPUT=$(thrum prime 2>"$PRIME_ERR" || true)
  else
    hook_log "SessionStart time budget exhausted; not retrying thrum prime"
    BUDGET_NOTE="(SessionStart time budget ran out before the briefing loaded. Run \`thrum prime\` yourself now.)"
  fi
fi
PRIME_ERR_LINE=""
if [ -z "$PRIME_OUTPUT" ]; then
  PRIME_ERR_LINE=$(grep -v '^[[:space:]]*$' "$PRIME_ERR" 2>/dev/null | tail -n 1 | tr -d '\r' | tail -c 300 || true)
fi
if [ "$PRIME_ERR" != /dev/null ]; then rm -f "$PRIME_ERR"; fi

if [ -z "$PRIME_OUTPUT" ]; then
  # Prime failed (daemon down, slow, etc.) — fall back to the manual
  # nudge so session start never blocks on a broken thrum.
  echo "Run /thrum:prime to load your session context, identity, and any restart snapshots."
  if [ -n "$PRIME_ERR_LINE" ]; then echo "(Last \`thrum prime\` error: ${PRIME_ERR_LINE})"; fi
  echo "(Auto-injection failed — daemon may be unreachable. Run \`thrum daemon status\` to check.)"
  if [ -n "$BUDGET_NOTE" ]; then echo "$BUDGET_NOTE"; fi
  exit 0
fi

# Briefing split. `thrum prime` emits an exact marker line between the inline
# part and the reference part. The line right after it carries the absolute
# paths of the role preamble and Project State that the agent reads from disk:
#   <!-- thrum:briefing-paths preamble="<abs>" project_state="<abs or empty>" -->
# An empty project_state means there is no Project State file to name. Split
# only when the output is over BRIEFING_INLINE_MAX bytes AND the marker line AND
# a well-formed paths line (absolute preamble; project_state empty or absolute)
# are all present. Otherwise the output is used unchanged. The hook never builds
# these paths itself.
BRIEFING_SPLIT_MARKER='<!-- thrum:briefing-split -->'
BRIEFING_INLINE_MAX=9000
PREAMBLE_NOTICE='Your role preamble was loaded into your system prompt at launch; do not read it again unless it was re-rendered since.'
PREAMBLE_ALARM=$(( THRUM_SESSIONSTART_DEADLINE - $(date +%s) ))
if [ "$PREAMBLE_ALARM" -gt 4 ]; then PREAMBLE_ALARM=4; fi
if [ "$PREAMBLE_ALARM" -ge 1 ]; then
  _pre_out=$(perl -MPOSIX=setpgid -e '$p=fork // exit 1; $p or do { defined setpgid(0,0) or exit 1; exec @ARGV or exit 1 }; $SIG{ALRM}=sub { kill "KILL", -$p, $p }; alarm '"$PREAMBLE_ALARM"'; waitpid($p,0) == $p or exit 1; exit($? != 0)' thrum agent preamble-in-prompt "$AGENT_ID" </dev/null 2>/dev/null)
  _pre_rc=$?
  if [ "$_pre_rc" -ne 0 ]; then
    hook_log "preamble-in-prompt failed or timed out after ${PREAMBLE_ALARM}s (rc=$_pre_rc); falling back to reading the preamble from disk"
  fi
else
  _pre_rc=1
  _pre_out=""
  hook_log "SessionStart time budget exhausted; skipping preamble-in-prompt, falling back to reading the preamble from disk"
fi
if [ "$_pre_rc" -ne 0 ] || [ "$_pre_out" != "$PREAMBLE_NOTICE" ]; then PREAMBLE_NOTICE=""; fi
SPLIT_FIRST_LINE=""
if [ "$(printf '%s' "$PRIME_OUTPUT" | LC_ALL=C wc -c | tr -d ' ')" -gt "$BRIEFING_INLINE_MAX" ]; then
  _split_wrapped=$'\n'"$PRIME_OUTPUT"$'\n'
  _split_marker_line=$'\n'"$BRIEFING_SPLIT_MARKER"$'\n'
  case "$_split_wrapped" in
    *"$_split_marker_line"*)
      _split_after=${_split_wrapped#*"$_split_marker_line"}
      _split_paths_line=${_split_after%%$'\n'*}
      _split_ok=0
      case "$_split_paths_line" in
        '<!-- thrum:briefing-paths preamble="/'*'" project_state="'*'" -->')
          _split_pair=${_split_paths_line#'<!-- thrum:briefing-paths preamble="'}
          _split_preamble=${_split_pair%%'" project_state="'*}
          _split_project=${_split_pair#*'" project_state="'}
          _split_project=${_split_project%'" -->'}
          case "$_split_project" in
            ''|/*) _split_ok=1 ;;
          esac
          ;;
      esac
      if [ "$_split_ok" -eq 1 ]; then
        _split_inline=${_split_wrapped%%"$_split_marker_line"*}
        PRIME_OUTPUT=${_split_inline#$'\n'}
        if [ -n "$PREAMBLE_NOTICE" ]; then
          SPLIT_FIRST_LINE="The briefing was SPLIT: only its inline part is below.${_split_project:+ Read the Project State file ${_split_project}.} Other reference sections (State.md, Past Sessions, messaging protocol) are omitted from this output."
          SPLIT_FIRST_LINE="$SPLIT_FIRST_LINE $PREAMBLE_NOTICE"
        elif [ -n "$_split_project" ]; then
          SPLIT_FIRST_LINE="The briefing was SPLIT: only its inline part is below. Your first action is to read your role preamble ${_split_preamble} and the Project State file ${_split_project}. Other reference sections (State.md, Past Sessions, messaging protocol) are omitted from this output."
        else
          SPLIT_FIRST_LINE="The briefing was SPLIT: only its inline part is below. Your first action is to read your role preamble ${_split_preamble}. Other reference sections (State.md, Past Sessions, messaging protocol) are omitted from this output."
        fi
      fi
      ;;
  esac
fi

# Two-phase build: assemble BANNER, RESTART_PREAMBLE, and BRIEFING into
# separate variables, total their byte count, then choose the
# size-appropriate directive and emit in the canonical order.
append_to() { local _name="$1"; shift; printf -v "$_name" '%s%s' "${!_name}" "$1"; }

# 1. Identity banner — always first; lands in the 2KB preview.
BANNER=""
append_to BANNER "# 🎯 You are: @${AGENT_ID}"$'\n'
append_to BANNER $'\n'
append_to BANNER "- **Role:** ${AGENT_ROLE:-unknown}"$'\n'
append_to BANNER "- **Worktree:** ${AGENT_WORKTREE:-unknown}"$'\n'
append_to BANNER "- **Branch:** ${AGENT_BRANCH:-unknown}"$'\n'
if [ -n "$AGENT_MODULE" ] && [ "$AGENT_MODULE" != "$AGENT_ROLE" ]; then
  append_to BANNER "- **Module:** ${AGENT_MODULE}"$'\n'
fi
append_to BANNER $'\n---\n\n'

# 4. Restart-snapshot preamble (if `thrum prime` carries a Previous
# Session Context block).
#
# This is a SHORT top-of-context POINTER only — it hoists the alert so the
# agent sees it first. The substantive banner lives once, in-body, in the
# "# Previous Session Context" section emitted by `thrum prime` — keeping
# the full prose in both places duplicates lines into every restart briefing.
RESTART_PREAMBLE=""
if [ -z "$SPLIT_FIRST_LINE" ] && grep -q '^# Previous Session Context' <<<"$PRIME_OUTPUT"; then
  append_to RESTART_PREAMBLE '# 🛑 ACTION REQUIRED — you left yourself a Resume Plan'$'\n'
  append_to RESTART_PREAMBLE $'\n'
  append_to RESTART_PREAMBLE 'Before anything else, go to the **`# Previous Session Context`** section below, read its **`## Resume Plan`** (or its final next-actions section) in full, and execute the numbered steps in order. If the briefing was truncated or persisted to a file, first read the whole file with your file-reading tool, every page in order (do not repeat the prime command: a second prime cannot redeliver your restart snapshot), do not jump to the Resume Plan, and name one fact from it before acting.'
  append_to RESTART_PREAMBLE $'\n'
  append_to RESTART_PREAMBLE $'\n'
  append_to RESTART_PREAMBLE '> ⚠️ **If this briefing was persisted to a `tool-results/*.txt` file instead of delivered inline, read it with the `Read` tool (use `offset`/`limit` to page through it) — NOT with `sed`, `grep`, `head`, `tail`, or `cat` via Bash.**'$'\n'
  append_to RESTART_PREAMBLE $'\n---\n\n'
fi

# 4. Briefing envelope + full prime output.
BRIEFING=""
append_to BRIEFING '# Thrum Session Briefing (auto-loaded)'$'\n'
append_to BRIEFING $'\n'
if [ -n "$SPLIT_FIRST_LINE" ]; then
  append_to BRIEFING 'The inline part of the `thrum prime` output is included below. Read it in full.'$'\n'
else
  append_to BRIEFING 'The complete `thrum prime` output is included below. Read it in full.'$'\n'
fi
append_to BRIEFING $'\n'
append_to BRIEFING 'During this priming turn, beyond the queue/state reconcile and inbox check, run extra commands only for unread messages that need processing. This does not limit work you are already authorized to do; resume it after priming.'$'\n'
append_to BRIEFING $'\n---\n\n'
append_to BRIEFING "$PRIME_OUTPUT"$'\n'

# Single directive: agents read this BEFORE the briefing body and act
# on it. The MUST-READ-the-persisted-file directive that previously
# lived here for the large-body case has moved to the daemon-emitted
# pane-typed banner, which is treated more imperatively by the model
# than hook-output system reminders.
DIRECTIVE=""
append_to DIRECTIVE '> ✅ **Context auto-loaded by SessionStart hook.**'$'\n'
append_to DIRECTIVE '>'$'\n'
if [ -n "$SPLIT_FIRST_LINE" ]; then
  append_to DIRECTIVE '> **The briefing was SPLIT — only its inline part is below.** Do not treat it as the full briefing; your first action is the SPLIT line at the top of this output.'$'\n'
else
  append_to DIRECTIVE '> **Do NOT run `/thrum:prime` or `thrum prime` — the full briefing is already in your context below.**'$'\n'
fi
append_to DIRECTIVE '> Only invoke them manually if this hook fell through to a degraded "auto-injection failed" notice.'$'\n'
append_to DIRECTIVE $'\n'

# First-turn ack. Tells the agent to emit one visible
# plain-text line before any tool calls so tmux pane scrollback shows
# a clear launch signal. Identity fields are pre-filled from whoami;
# the agent only fills <intent> from inbox or restart snapshot.
ACK_INSTRUCTION=""
if [ -n "$AGENT_MODULE" ] && [ "$AGENT_MODULE" != "$AGENT_ROLE" ]; then
  _ACK_LINE="@${AGENT_ID} primed (${AGENT_ROLE:-unknown}/${AGENT_MODULE}). <intent>. Standing by."
else
  _ACK_LINE="@${AGENT_ID} primed (${AGENT_ROLE:-unknown}). <intent>. Standing by."
fi
append_to ACK_INSTRUCTION '> 📣 **First turn: print a one-line ack to the user.**'$'\n'
append_to ACK_INSTRUCTION '>'$'\n'
append_to ACK_INSTRUCTION '> Before reading the briefing or running any tools, print this single plain-text line — substitute `<intent>` with a brief sentence drawn from your inbox or restart snapshot:'$'\n'
append_to ACK_INSTRUCTION '>'$'\n'
append_to ACK_INSTRUCTION "> \`${_ACK_LINE}\`"$'\n'
append_to ACK_INSTRUCTION $'\n'

# Emit in canonical order: banner → directive → ack → restart preamble →
# briefing. Banner + directive + ack always land inside the 2KB preview.
if [ -n "$SPLIT_FIRST_LINE" ]; then
  printf '%s\n\n' "$SPLIT_FIRST_LINE"
fi
printf '%s' "$BANNER"
printf '%s' "$DIRECTIVE"
printf '%s' "$ACK_INSTRUCTION"
printf '%s' "$RESTART_PREAMBLE"
printf '%s' "$BRIEFING"
