#!/usr/bin/env bash
# SessionStart hook: inject `thrum prime` output into the agent's context.
#
# Emits the assembled banner+directive+briefing as plain stdout. Codex
# routes SessionStart hook stdout into the agent's initial context.
# Plain stdout is simpler than JSON hookSpecificOutput.additionalContext
# and matches the tested claude pattern. (claude tested additionalContext
# → silently ignored there; codex docs say it works but stdout is simpler.)
#
# Output ordering for a registered agent (top → bottom):
#   1. Identity banner — agent / role / worktree / branch / module
#   2. Directive — single "auto-loaded, do not re-prime" message.
#      Always second so it lands inside the preview.
#   3. First-turn ack instruction — tells the agent to
#      emit a one-line ack as the first action of its turn. Produces
#      visible scrollback so humans can distinguish a healthy launch
#      from a stuck or failed one without probing. Pre-fills agent /
#      role / module from the captured whoami so only <intent> is
#      left to the agent.
#   4. Restart-snapshot preamble (existing). Hoisted only when the
#      briefing carries a `# Previous Session Context` block.
#   5. Briefing envelope + full prime output.

# -e intentionally omitted: external commands use || true guards.
set -uo pipefail

# SessionStart time budget. ONE absolute Unix-seconds deadline for ALL Thrum
# work this hook starts, derived from the harness hook timeout (30s)
# minus a 2s margin, so the hook finishes and prints its own fallback before
# the harness kills it. Every stage (prime, readiness wait, retry, preamble
# probe) draws from the REMAINING budget. Exported once and inherited
# unchanged by every thrum child (whoami, prime --light, prime); never renewed.
HOOK_BUDGET_SECS=28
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

# Capture hook stdin ONCE, before anything else might consume it. Codex
# SessionStart hooks receive a JSON payload on stdin including a
# `source` field (startup|resume|clear|compact) identifying why the
# session started.
HOOK_INPUT=$(cat 2>/dev/null || true)
HOOK_SOURCE=""
if command -v jq >/dev/null 2>&1; then
  HOOK_SOURCE=$(printf '%s' "$HOOK_INPUT" | jq -r '.source // empty' 2>/dev/null || true)
fi
# Tell `thrum prime` why this session started (startup|resume|clear|compact; empty when unknown).
export THRUM_PRIME_SOURCE="$HOOK_SOURCE"

# Project doesn't use thrum — silent no-op.
thrum_path=$(command -v thrum || true)
if [[ ! -f "$thrum_path" || ! -x "$thrum_path" ]]; then
  exit 0
fi
_r=$(pwd -P); _h=${HOME%/}
if [ -n "${THRUM_HOME:-}" ] && [ -d "${THRUM_HOME%/}/.thrum" ]; then _r="${THRUM_HOME%/}"; fi
while [ ! -d "$_r/.thrum" ] || [ "$_r" = "$_h" ]; do [ "$_r" = / ] && exit 0; _r=$(dirname "$_r"); done

PRIME_VERSION_ARGS=()
if [ -n "${THRUM_CODEX_PLUGIN_VERSION:-}" ]; then
  PRIME_VERSION_ARGS=(--plugin-version "$THRUM_CODEX_PLUGIN_VERSION")
fi

# Capture whoami JSON ONCE, extract identity fields downstream. The
# script ran a single `thrum whoami --json` previously; keeping the
# RPC count at one preserves session-start latency.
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
  echo "Run \$thrum:thrum-prime to load your session context, identity, and any restart snapshots."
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

# Compact-triggered session start with a fresh restart snapshot on disk:
# run `thrum prime --light` and feed it through the SAME banner/directive/
# ack/briefing assembly used by the full startup path below (LIGHT_MODE=1
# just swaps a line of prose in the BRIEFING envelope). This used to
# short-circuit with a one-line nudge telling the agent to spend a turn
# reading a file + running a skill — that cost a turn for something the
# hook can now inject directly. Every other case (startup/resume/clear, or
# compact with a stale/missing snapshot) falls through unchanged into the
# full-prime path below.
LIGHT_MODE=0
SNAPSHOT_SHOWN=""
PRIME_DONE=0
if [ "$HOOK_SOURCE" = "compact" ] && [ -n "$AGENT_WORKTREE" ]; then
  SNAPSHOT_FILE="${AGENT_WORKTREE}/.thrum/restart/${AGENT_ID}.md"
  # An earlier prime may already have ARCHIVED (moved) the
  # restart file; accept the newest archived copy in the main repo's
  # sessions/ for the freshness check. Best-effort, fully guarded.
  if [ ! -s "$SNAPSHOT_FILE" ]; then
    _main_thrum="${AGENT_WORKTREE}/.thrum"
    if [ -f "${AGENT_WORKTREE}/.thrum/redirect" ]; then
      _redir=$(head -n 1 "${AGENT_WORKTREE}/.thrum/redirect" 2>/dev/null | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' || true)
      # A relative redirect resolves against the worktree root, not the hook's cwd.
      case "$_redir" in ""|/*) ;; *) _redir="${AGENT_WORKTREE}/$_redir" ;; esac
      if [ -n "$_redir" ] && [ -d "$_redir" ]; then _main_thrum="$_redir"; fi
    fi
    _newest=$(ls -1t "${_main_thrum}/agents/${AGENT_ID}/sessions/"*-restart.md 2>/dev/null | head -n 1 || true)
    if [ -n "$_newest" ]; then SNAPSHOT_FILE="$_newest"; fi
  fi
  if [ -s "$SNAPSHOT_FILE" ] && [ -r "$SNAPSHOT_FILE" ]; then
    SNAPSHOT_MTIME=""
    if command -v stat >/dev/null 2>&1; then
      SNAPSHOT_MTIME=$(stat -c %Y "$SNAPSHOT_FILE" 2>/dev/null || stat -f %m "$SNAPSHOT_FILE" 2>/dev/null || true)
    fi
    if [ -n "$SNAPSHOT_MTIME" ]; then
      NOW=$(date +%s)
      SNAPSHOT_AGE=$((NOW - SNAPSHOT_MTIME))
      # Known limitation: mtime is a PROXY for "this snapshot was written for
      # THIS compaction", not proof of it — a bare /compact fired within 300s
      # of an unrelated /thrum:restart or /thrum:compact write on the same
      # agent will also take the lean path and point at that older snapshot.
      # Same proxy compact.md itself relies on; documented, not fixed here.
      if [ "$SNAPSHOT_AGE" -ge 0 ] && [ "$SNAPSHOT_AGE" -le 300 ]; then
        LIGHT_OUTPUT=$(thrum prime --light ${PRIME_VERSION_ARGS[@]+"${PRIME_VERSION_ARGS[@]}"} 2>/dev/null || true)
        if [ -z "$LIGHT_OUTPUT" ]; then
          # Light prime failed (daemon down, slow, etc.) — degrade to the
          # nudge, never to silence.
          # The failed render may already have archived (moved) the restart
          # file into sessions/. Name the path that exists NOW: the file hooked
          # at start if still there, else the newest archived copy in the main
          # repo (redirect-aware, same lookup as the freshness check above).
          NUDGE_SNAP="${SNAPSHOT_FILE}"
          if [ ! -s "$NUDGE_SNAP" ]; then
            _nd_thrum="${AGENT_WORKTREE}/.thrum"
            if [ -f "${AGENT_WORKTREE}/.thrum/redirect" ]; then
              _nd_redir=$(head -n 1 "${AGENT_WORKTREE}/.thrum/redirect" 2>/dev/null | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' || true)
              case "$_nd_redir" in ""|/*) ;; *) _nd_redir="${AGENT_WORKTREE}/$_nd_redir" ;; esac
              if [ -n "$_nd_redir" ] && [ -d "$_nd_redir" ]; then _nd_thrum="$_nd_redir"; fi
            fi
            _nd_newest=$(ls -1t "${_nd_thrum}/agents/${AGENT_ID}/sessions/"*-restart.md 2>/dev/null | head -n 1 || true)
            if [ -n "$_nd_newest" ]; then NUDGE_SNAP="$_nd_newest"; fi
          fi

          echo "Session resumed after compaction. Your restart snapshot is at \`${NUDGE_SNAP}\`. Read it (Read tool), then run \$thrum:prime-agent to catch up (inbox + newly-shipped skills) instead of a full \$thrum:thrum-prime — auto-injection failed (daemon may be unreachable; check \`thrum daemon status\`)."
          exit 0
        fi
        # LIGHT_MODE=1 only when the first line is the light
        # marker (stripped); a light-ineligible role got a FULL render and
        # keeps the full wording. ONE prime call either way.
        PRIME_OUTPUT="$LIGHT_OUTPUT"
        PRIME_DONE=1
        _first_line=$(printf '%s\n' "$LIGHT_OUTPUT" | head -n 1 | tr -d '\r')
        if [ "$_first_line" = "<!-- thrum-prime: light -->" ]; then
          LIGHT_MODE=1
          # The render's session.archive step may have MOVED
          # the restart file into sessions/. Name the path that exists NOW.
          SNAPSHOT_SHOWN="${SNAPSHOT_FILE}"
          if [ ! -s "$SNAPSHOT_SHOWN" ]; then
            _sm_thrum="${AGENT_WORKTREE}/.thrum"
            if [ -f "${AGENT_WORKTREE}/.thrum/redirect" ]; then
              _sm_redir=$(head -n 1 "${AGENT_WORKTREE}/.thrum/redirect" 2>/dev/null | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' || true)
              case "$_sm_redir" in ""|/*) ;; *) _sm_redir="${AGENT_WORKTREE}/$_sm_redir" ;; esac
              if [ -n "$_sm_redir" ] && [ -d "$_sm_redir" ]; then _sm_thrum="$_sm_redir"; fi
            fi
            _sm_newest=$(ls -1t "${_sm_thrum}/agents/${AGENT_ID}/sessions/"*-restart.md 2>/dev/null | head -n 1 || true)
            if [ -n "$_sm_newest" ]; then SNAPSHOT_SHOWN="$_sm_newest"; fi
          fi
          PRIME_OUTPUT=$(printf '%s\n' "$LIGHT_OUTPUT" | tail -n +2)
        fi
      fi
    fi
  fi
fi

if [ "$PRIME_DONE" -ne 1 ]; then
  # Capture prime's stderr: the failure reason was discarded before, so a failed
  # auto-injection could not be diagnosed. The cause of the intermittent failure
  # is UNPROVEN (a race with `thrum session start` is traced in source, not
  # reproduced). Retry ONCE, only when the shared SessionStart deadline (if any)
  # leaves room, then keep the LAST stderr line for the fallback text.
  PRIME_ERR=$(mktemp 2>/dev/null) || PRIME_ERR=/dev/null
  PRIME_OUTPUT=$(thrum prime ${PRIME_VERSION_ARGS[@]+"${PRIME_VERSION_ARGS[@]}"} 2>"$PRIME_ERR" || true)
  if [ -z "$PRIME_OUTPUT" ]; then
    # Wait for the daemon to report the session registered (bounded by the
    # remaining budget), then retry once.
    if [ "$(hook_budget_left)" -gt 1 ]; then
      if ! wait_for_session_registered; then
        hook_log "daemon did not report the session registered before the retry (budget left $(hook_budget_left)s)"
      fi
    fi
    if [ "$(hook_budget_left)" -ge 1 ]; then
      PRIME_OUTPUT=$(thrum prime ${PRIME_VERSION_ARGS[@]+"${PRIME_VERSION_ARGS[@]}"} 2>"$PRIME_ERR" || true)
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
    echo "Run \$thrum:thrum-prime to load your session context, identity, and any restart snapshots."
    if [ -n "$PRIME_ERR_LINE" ]; then echo "(Last \`thrum prime\` error: ${PRIME_ERR_LINE})"; fi
    echo "(Auto-injection failed — daemon may be unreachable. Run \`thrum daemon status\` to check.)"
    if [ -n "$BUDGET_NOTE" ]; then echo "$BUDGET_NOTE"; fi
    exit 0
  fi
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
          if [ "${HOOK_SOURCE:-}" != compact ]; then SPLIT_FIRST_LINE="$SPLIT_FIRST_LINE $PREAMBLE_NOTICE"; fi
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

# 1. Identity banner — always first; lands in the preview.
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
if [ -z "$SPLIT_FIRST_LINE" ] && grep -q '^# Previous Session Context' <<<"$PRIME_OUTPUT"; then  # here-string: a pipe + grep -q SIGPIPEs printf under pipefail on big output
  append_to RESTART_PREAMBLE '# 🛑 ACTION REQUIRED — you left yourself a Resume Plan'$'\n'
  append_to RESTART_PREAMBLE $'\n'
  append_to RESTART_PREAMBLE 'Before anything else, if the briefing was truncated or persisted to a file, FIRST read the whole file (do not repeat the prime command: a second prime cannot redeliver your restart snapshot) from its first page through EOF in bounded sequential 200-line chunks (for example, `sed -n '\''1,200p'\'' "$FILE"`, then `sed -n '\''201,400p'\'' "$FILE"`, continuing without gaps), and name one fact from the middle. Only AFTER that full read, locate the **`## Resume Plan`** (or final next-actions section) in **`# Previous Session Context`**, read it in full, and execute its numbered steps in order.'
  if [ "$LIGHT_MODE" -eq 1 ]; then
    append_to RESTART_PREAMBLE " In light mode your snapshot is also at \`${SNAPSHOT_SHOWN:-.thrum/restart/${AGENT_ID}.md}\` (archived under \`.thrum/agents/${AGENT_ID}/sessions/\` once a prime has run); if the section is truncated or missing, finish reading the whole snapshot in sequential pages through EOF before locating the Resume Plan."
  fi
  append_to RESTART_PREAMBLE $'\n'
  append_to RESTART_PREAMBLE $'\n'
  append_to RESTART_PREAMBLE '> ⚠️ **If this briefing was persisted to a file instead of delivered inline, read it with bounded sequential shell pages such as `sed -n '\''1,200p'\'' "$FILE"`, then `sed -n '\''201,400p'\'' "$FILE"`, continuing page by page through EOF.**'$'\n'
  append_to RESTART_PREAMBLE $'\n---\n\n'
fi

# 4. Briefing envelope + full/light prime output.
# build_directive sets DIRECTIVE for the current TRUNCATED mode.
build_directive() {
  DIRECTIVE=""
  if [ "$TRUNCATED" -eq 1 ]; then
    append_to DIRECTIVE '> ⚠️ **Context partially auto-loaded by SessionStart hook (truncated to fit this runtime'"'"'s hook output cap).**'$'\n'
    append_to DIRECTIVE '>'$'\n'
    if [ "$LIGHT_MODE" -eq 1 ]; then
      append_to DIRECTIVE "> **Read your snapshot at \`${SNAPSHOT_SHOWN:-.thrum/restart/${AGENT_ID}.md}\` now (file-reading tool, every page in order) to load the rest of your briefing** — the hook output below was cut."$'\n'
    else
      append_to DIRECTIVE '> **Your briefing was delivered once and this hook output was cut: do not prime again (a second prime cannot redeliver your restart snapshot).**'$'\n'
    fi
    append_to DIRECTIVE $'\n'
  else
    append_to DIRECTIVE '> ✅ **Context auto-loaded by SessionStart hook.**'$'\n'
    append_to DIRECTIVE '>'$'\n'
    if [ -n "$SPLIT_FIRST_LINE" ]; then
      append_to DIRECTIVE '> **The briefing was SPLIT — only its inline part is below.** Do not treat it as the full briefing; your first action is the SPLIT line at the top of this output.'$'\n'
    else
      append_to DIRECTIVE '> **Do NOT run `$thrum:thrum-prime` or `thrum prime` — the full briefing is already in your context below.**'$'\n'
    fi
    append_to DIRECTIVE '> Only invoke them manually if this hook fell through to a degraded "auto-injection failed" notice.'$'\n'
    if [ "$LIGHT_MODE" -eq 1 ]; then
      append_to DIRECTIVE "> In light mode, read your snapshot at \`${SNAPSHOT_SHOWN:-.thrum/restart/${AGENT_ID}.md}\` for the Resume Plan if the section below is truncated or missing."$'\n'
    fi
    append_to DIRECTIVE $'\n'
  fi
}

build_briefing_head() {
  BRIEFING=""
  append_to BRIEFING '# Thrum Session Briefing (auto-loaded)'$'\n'
  append_to BRIEFING $'\n'
  if [ "$LIGHT_MODE" -eq 1 ]; then
    append_to BRIEFING "The **light** \`thrum prime --light\` output is included below (auto-injected after compaction; it trims the other briefing sections, and your Resume Plan is in its **\`# Previous Session Context\`** section, with your snapshot also at \`${SNAPSHOT_SHOWN:-.thrum/restart/${AGENT_ID}.md}\`). You do not need to run \`\$thrum:prime-agent\` again this session. Read it in full."$'\n'
    if [ "$TRUNCATED" -eq 1 ]; then
      append_to BRIEFING "This output was truncated to fit the hook cap: read \`${SNAPSHOT_SHOWN:-.thrum/restart/${AGENT_ID}.md}\` for the rest."$'\n'
    fi
  elif [ "$TRUNCATED" -eq 1 ]; then
    append_to BRIEFING 'A **truncated** copy of your briefing is included below — this runtime caps SessionStart hook output, so the tail was cut. The briefing was delivered once; do not prime again (a second prime cannot redeliver your restart snapshot).'$'\n'
  elif [ -n "$SPLIT_FIRST_LINE" ]; then
    append_to BRIEFING 'The inline part of the `thrum prime` output is included below. Read it in full.'$'\n'
  else
    append_to BRIEFING 'The complete `thrum prime` output is included below. Read it in full.'$'\n'
  fi
  append_to BRIEFING $'\n'
  append_to BRIEFING 'During this priming turn, beyond the queue/state reconcile and inbox check, run extra commands only for unread messages that need processing. This does not limit work you are already authorized to do; resume it after priming.'$'\n'
  append_to BRIEFING $'\n---\n\n'
}

# Single directive: agents read this BEFORE the briefing body and act
# on it.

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

# Runtime hook-output cap. Some runtimes reject the WHOLE hook output when
# stdout exceeds a byte cap (muse: "output_too_large"), which loses the
# banner and identity too. The cap is declared in the runtime preset
# (hook_stdout_cap_bytes) and read here via `thrum runtime hook-cap`; 0 or an
# unresolvable runtime means unlimited. Never hard-code the number here.
HOOK_CAP=$(thrum runtime hook-cap 2>/dev/null || true)
case "$HOOK_CAP" in
  ''|*[!0-9]*) HOOK_CAP=0 ;;
esac

# Post-compact REQUIRED line (same sentence as the claude hook).
COMPACT_REQ_LINE=""
if [ "$HOOK_SOURCE" = "compact" ] && [ -n "$AGENT_WORKTREE" ]; then
  COMPACT_REQ_LINE="REQUIRED, IN THIS ORDER. (1) Use the Read tool on your role preamble ${AGENT_WORKTREE}/.thrum/context/${AGENT_ID}_preamble.md, in full, every section to the last line; do not skip or skim. (2) Only then follow the Resume Plan below. The size of this briefing is not a reason to skip step 1."
  if [ -n "$PREAMBLE_NOTICE" ]; then COMPACT_REQ_LINE="$PREAMBLE_NOTICE Follow the Resume Plan below."; fi
fi

byte_len() { printf '%s' "$1" | wc -c | tr -d '[:space:]'; }

TRUNCATED=0
build_directive
build_briefing_head
FULL_LEN=$(( $(byte_len "$BANNER") + $(byte_len "$DIRECTIVE") + $(byte_len "$ACK_INSTRUCTION") + $(byte_len "$RESTART_PREAMBLE") + $(byte_len "$BRIEFING") + $(byte_len "$PRIME_OUTPUT") + $(byte_len "$SPLIT_FIRST_LINE") + $(byte_len "$COMPACT_REQ_LINE") + 1 ))
if [ "$HOOK_CAP" -gt 0 ] && [ "$FULL_LEN" -gt "$HOOK_CAP" ]; then
  TRUNCATED=1
  build_directive
  build_briefing_head
  if [ "$LIGHT_MODE" -eq 1 ]; then
    TRUNC_NOTICE=$'\n\n[thrum: hook output truncated to fit this runtime'"'"'s '"${HOOK_CAP}"'-byte cap. Read '"${SNAPSHOT_SHOWN:-.thrum/restart/${AGENT_ID}.md}"$' for the rest.]\n'
  else
    TRUNC_NOTICE=$'\n\n[thrum: hook output truncated to fit this runtime'"'"'s '"${HOOK_CAP}"'-byte cap. The briefing was delivered once; do not prime again, a second prime cannot redeliver your restart snapshot.]\n'
  fi
  FIXED_LEN=$(( $(byte_len "$BANNER") + $(byte_len "$DIRECTIVE") + $(byte_len "$ACK_INSTRUCTION") + $(byte_len "$RESTART_PREAMBLE") + $(byte_len "$BRIEFING") + $(byte_len "$TRUNC_NOTICE") + $(byte_len "$SPLIT_FIRST_LINE") + $(byte_len "$COMPACT_REQ_LINE") ))
  BUDGET=$(( HOOK_CAP - FIXED_LEN - 16 ))
  if [ "$BUDGET" -gt 0 ]; then
    # Cut on a line boundary so a multi-byte character is never split: take
    # BUDGET bytes, drop the trailing (possibly partial) line, then drop any
    # stray invalid bytes if iconv is available.
    CUT=$(printf '%s' "$PRIME_OUTPUT" | head -c "$BUDGET")
    if [ "$(byte_len "$CUT")" -lt "$(byte_len "$PRIME_OUTPUT")" ]; then
      CUT_LINES=$(printf '%s\n' "$CUT" | sed '$d')
      [ -n "$CUT_LINES" ] && CUT="$CUT_LINES"
    fi
    if command -v iconv >/dev/null 2>&1; then
      # iconv -c legitimately exits nonzero whenever it drops an incomplete
      # trailing multi-byte sequence -- that is its intended success path
      # here, not a failure. Capture its stdout unconditionally (never gated
      # on `|| fallback`, which would re-run the fallback's own stdout and
      # get it concatenated onto iconv's already-emitted output inside this
      # command substitution, doubling/corrupting the result). Only fall
      # back to the untouched CUT if iconv produced no output at all.
      ICONV_CUT=$(printf '%s' "$CUT" | iconv -c -f UTF-8 -t UTF-8 2>/dev/null)
      [ -n "$ICONV_CUT" ] && CUT="$ICONV_CUT"
    fi
    PRIME_OUTPUT="$CUT"
  else
    PRIME_OUTPUT=""
  fi
  append_to BRIEFING "$PRIME_OUTPUT"
  append_to BRIEFING "$TRUNC_NOTICE"
else
  append_to BRIEFING "$PRIME_OUTPUT"$'\n'
fi

# Emit in canonical order: banner → directive → ack → restart preamble →
# briefing. Banner + directive + ack always land inside the preview.
if [ -n "$COMPACT_REQ_LINE" ]; then
  printf '%s\n\n' "$COMPACT_REQ_LINE"
fi
if [ -n "$SPLIT_FIRST_LINE" ]; then
  printf '%s\n\n' "$SPLIT_FIRST_LINE"
fi
printf '%s' "$BANNER"
printf '%s' "$DIRECTIVE"
printf '%s' "$ACK_INSTRUCTION"
printf '%s' "$RESTART_PREAMBLE"
printf '%s' "$BRIEFING"
