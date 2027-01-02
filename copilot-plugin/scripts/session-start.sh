#!/usr/bin/env bash
# CURRENTLY UNWIRED — see copilot-plugin/README.md. Nothing invokes this
# script while hooks.json is intentionally empty; the measured contract below
# is retained for the day it is wired, not as a live path.
# sessionStart hook: inject `thrum prime` output into the agent's context,
# for GitHub Copilot CLI's plugin-declared hooks.
#
# WIRE CONTRACT (measured against Copilot CLI 1.0.80, differs from Claude
# Code's hook contract — do NOT copy that shape here):
#   Final stdout MUST be exactly one line of JSON:
#     {"additionalContext": "<text>"}
#   The debug log line that proved this:
#     [rust:hooks] [hook stdout] {"additionalContext":"THRUM_PROBE_MARKER_7f3a9c"}
#   That JSON's `additionalContext` value reaches the model as a
#   role:"user" message. Config-file sessionStart hooks
#   (.github/hooks/*.json, ~/.copilot/config.json) are measured
#   NON-FUNCTIONAL — their output is silently discarded — this plugin-
#   declared path is the one that works.
#
# This hook must never fail hard or block session start: every external
# call degrades gracefully, and the script always exits 0.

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

# Resolve our own directory, then the plugin root — belt-and-suspenders
# self-location for any future sibling-file reference. Copilot 1.0.82
# (measured) resolves hooks.json's `command` relative to --plugin-dir and
# runs the hook with CWD=plugin-dir, so bare-relative refs already work
# without any of this — but copilot ALSO exports the plugin root as an env
# var, so prefer that when present, then CLAUDE_PLUGIN_ROOT (compatible
# proxy path), then our own computed location as the last resort.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="${COPILOT_PLUGIN_ROOT:-${CLAUDE_PLUGIN_ROOT:-$(dirname "$SCRIPT_DIR")}}"
export SCRIPT_DIR PLUGIN_ROOT

# Project doesn't use thrum — silent no-op. Emit NOTHING on stdout (not
# even an empty additionalContext object) to match the no-op contract of
# the sibling hooks in claude-plugin/ and codex-plugin/.
if ! command -v thrum >/dev/null 2>&1; then
  exit 0
fi
_r=$(pwd -P); _h=${HOME%/}
if [ -n "${THRUM_HOME:-}" ] && [ -d "${THRUM_HOME%/}/.thrum" ]; then _r="${THRUM_HOME%/}"; fi
while [ ! -d "$_r/.thrum" ] || [ "$_r" = "$_h" ]; do [ "$_r" = / ] && exit 0; _r=$(dirname "$_r"); done

HAVE_JQ=0
if command -v jq >/dev/null 2>&1; then
  HAVE_JQ=1
fi

# emit_json TEXT — wraps TEXT as {"additionalContext": TEXT} and prints it
# as a single line. Prefers jq -Rs (raw input, slurp) so the text is
# safely escaped; never hand-rolls JSON string escaping unless jq is
# genuinely unavailable, in which case falls back to a minimal manual
# escape of a single safe line.
emit_json() {
  local text="$1"
  if [ "$HAVE_JQ" -eq 1 ]; then
    printf '%s' "$text" | jq -Rsc '{additionalContext: .}'
  else
    # Minimal fallback: escape backslash, double-quote, and ALL C0 control
    # characters (0x00-0x1F) generically — not just \n. Arbitrary `thrum
    # prime` output can contain \t, \r, or other control bytes; leaving any
    # of them unescaped produces invalid JSON on this safety-net path.
    local escaped="${text//\\/\\\\}"
    escaped="${escaped//\"/\\\"}"
    local out="" i len ch ord
    len=${#escaped}
    for (( i = 0; i < len; i++ )); do
      ch="${escaped:i:1}"
      case "$ch" in
        $'\n') out+='\n' ;;
        $'\r') out+='\r' ;;
        $'\t') out+='\t' ;;
        *)
          # The `'c` ordinal idiom tests byte-wise even for multi-byte
          # UTF-8 sequences: each byte is checked independently, and only
          # true C0 control bytes are < 0x20, so UTF-8 continuation bytes
          # (always >= 0x80) are never misidentified here.
          printf -v ord '%d' "'$ch"
          if [ "$ord" -lt 32 ]; then
            printf -v ord '\\u%04x' "$ord"
            out+="$ord"
          else
            out+="$ch"
          fi
          ;;
      esac
    done
    printf '{"additionalContext": "%s"}\n' "$out"
  fi
}

NUDGE_TEXT="Run \`thrum prime\` to load your session context, identity, and any restart snapshots."

# Capture whoami JSON ONCE, extract identity fields downstream. Keeping
# the RPC count at one preserves session-start latency.
WHOAMI_JSON=""
AGENT_ID=""
if [ "$HAVE_JQ" -eq 1 ]; then
  WHOAMI_JSON=$(thrum whoami --json 2>/dev/null || true)
  AGENT_ID=$(printf '%s' "$WHOAMI_JSON" \
    | jq -r '(.name // "" | select(. != "")) // ((.agent_id // "") | split("@")[0] // "") | select(. != "")' 2>/dev/null \
    || true)
fi

if [ -z "$AGENT_ID" ]; then
  # No agent registered — emit the JSON-wrapped nudge so the model knows
  # to prime manually after registration. There IS content to report
  # here, so unlike the no-thrum branch above this always emits.
  emit_json "$NUDGE_TEXT"
  exit 0
fi

# Extract additional banner fields. Each is best-effort: a missing field
# just renders as "unknown" in the banner, never aborts the hook.
AGENT_ROLE=$(printf '%s' "$WHOAMI_JSON" | jq -r '.role // empty' 2>/dev/null || true)
AGENT_WORKTREE=$(printf '%s' "$WHOAMI_JSON" | jq -r '.worktree // empty' 2>/dev/null || true)
AGENT_BRANCH=$(printf '%s' "$WHOAMI_JSON" | jq -r '.branch // empty' 2>/dev/null || true)
AGENT_MODULE=$(printf '%s' "$WHOAMI_JSON" | jq -r '.module // empty' 2>/dev/null || true)

# Strip any backticks from identity fields before interpolating into the
# banner — defensive hardening, mirrors inject-prime-context.sh.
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
  emit_json "${NUDGE_TEXT}
${PRIME_ERR_LINE:+(Last \`thrum prime\` error: ${PRIME_ERR_LINE})
}(Auto-injection failed — daemon may be unreachable. Run \`thrum daemon status\` to check.)${BUDGET_NOTE:+
${BUDGET_NOTE}}"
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

# Identity banner — mirrors the BANNER section of inject-prime-context.sh.
BANNER=""
BANNER+="# 🎯 You are: @${AGENT_ID}"$'\n'
BANNER+=$'\n'
BANNER+="- **Role:** ${AGENT_ROLE:-unknown}"$'\n'
BANNER+="- **Worktree:** ${AGENT_WORKTREE:-unknown}"$'\n'
BANNER+="- **Branch:** ${AGENT_BRANCH:-unknown}"$'\n'
if [ -n "$AGENT_MODULE" ] && [ "$AGENT_MODULE" != "$AGENT_ROLE" ]; then
  BANNER+="- **Module:** ${AGENT_MODULE}"$'\n'
fi
BANNER+=$'\n---\n\n'

if [ -n "$SPLIT_FIRST_LINE" ]; then
  BANNER="${SPLIT_FIRST_LINE}"$'\n\n'"${BANNER}"
fi
FULL_TEXT="${BANNER}${PRIME_OUTPUT}"

emit_json "$FULL_TEXT"
exit 0
