#!/usr/bin/env bash
# tmux-close-window.sh — close a tmux window (immediate or deferred after agent exit).
# Ported from the frozen box engine (specs/048-agent-harness-parity); the
# server owner, socket, box tag and registry come from lib/spool-env.inc.sh.
#
# Used by /kill-your-self and /exit-clean (always --defer so the agent can /exit
# with status 0 first) and by /tmux-close-window (immediate human tidy-up).
#
# ---------------------------------------------------------------------------
# SAFETY INVARIANT — this helper NEVER guesses which window it owns.
# ---------------------------------------------------------------------------
# An earlier revision fell through to `tmux display-message -p '#{pane_id}'`
# (no -t), which resolves to whatever pane is CURRENTLY ACTIVE — i.e. the
# window the human happens to be looking at. Every invocation that crosses a
# `sudo` hop hit that fallback, because `Defaults env_reset` in /etc/sudoers
# strips TMUX_PANE / CLE_TMUX_PANE / MCP_BOT_AGENT_ID from the environment:
#
#   $ CLE_TMUX_PANE=%999 sudo -u <owner> bash -c 'echo ${CLE_TMUX_PANE:-<STRIPPED>}'
#   <STRIPPED>
#
# The result was a teardown helper that closed a DIFFERENT, still-running
# agent's window. The fallback is gone. If ownership cannot be PROVEN, the
# script exits non-zero and closes nothing.
#
# Ownership is proven by exactly one of (checked in this order):
#   1. --pane %N          explicit pane id, verified to exist on the server
#   2. --agent CLE-07     explicit agent id -> registry.tsv and/or window-name
#                         scan; the resolved window name MUST carry that id
#   3. <target> positional  explicit `session:index` / `%N` typed by a human
#   4. $TMUX_PANE         real tmux var; only ever set when genuinely inside
#                         that pane (never survives sudo, so never misleads)
#   5. $CLE_TMUX_PANE / $GRK_TMUX_PANE / $AGY_TMUX_PANE / $QWN_TMUX_PANE /
#      $MISTRAL_TMUX_PANE (mistral has no legacy prefix: the kind's name, spec 110)
#                         exported into the agent by its spawn launcher
#   6. $MCP_BOT_AGENT_ID  agent id in the environment -> same check as (2)
# ...and nothing else. No "active pane", no "current window".
#
# When an agent id is known AND the pane came from the environment, the two are
# cross-checked against the window name; a mismatch is a refusal, not a warning.
#
# IMPORTANT: tmux only accepts clients whose uid matches the server owner
# ($SPOOL_BOX_USER, from lib/spool-env.inc.sh). When invoked by another user
# (e.g. an agent running as $SPOOL_AGENT_USER) we transparently `sudo -u $BOX_USER`. Because THIS script self-elevates only
# its tmux calls, callers must invoke it WITHOUT an outer sudo, so that the
# pane/agent env vars above are still visible. Better still: pass --agent.
# A --defer (self-teardown) resolved by an agent id is REFUSED without the
# caller's own live pane: after a role rotation the id names the NEW seat.
#
# Never SIGKILL agent binaries; --defer waits for claude|grok|agy|qwen|vibe to leave the
# pane, then kill-window.
#
# The --defer closer runs in its OWN session (setsid). agy runs every shell
# command in a fresh pty session and kills that session when the command
# returns, so a plain `( ... ) & disown` closer died with it: a finished agy
# agent's window then stayed open for good (a-420, a-424, a-474: empty or
# missing close logs). No model can type its own /exit, and after a lane runs
# /exit-clean itself nobody else does (c-585 / c-602 / c-623 sat idle until a
# human closed them), so the closer types `/exit` itself once the harness is
# idle at an empty prompt (agy: its footer reads `? for shortcuts`, mid-turn
# `esc to cancel`; others: rebirth_screen_idle). The scheduled closer is the
# done marker: only /exit-clean schedules one, and an idle agent with no closer
# is never touched. The timeout is the backstop: kill-window, then --retire.
#
# Usage:
#   tmux-close-window.sh --agent CLE-07 --defer     # the teardown path
#   tmux-close-window.sh --agent c-007 --defer --retire  # /exit-clean: then retire the id
#   tmux-close-window.sh --agent c-007 --rebirth  # /exit-clean --rebirth: marker + /exit when idle
#   tmux-close-window.sh --agent CLE-07             # close it now
#   tmux-close-window.sh --pane %123 --defer
#   tmux-close-window.sh main:5                     # explicit target, now
#   tmux-close-window.sh --agent CLE-07 --dry-run   # resolve + report, kill nothing
#   tmux-close-window.sh --help
#
# Exit codes:
#   0  closed (or deferred close scheduled, or --dry-run resolved)
#   1  tmux/kill failure
#   2  usage error
#   3  REFUSED: ownership could not be established — nothing was closed
#   4  REFUSED: resolved window does not belong to the named agent, or carries
#      another agent too
#   5  REFUSED: a lane's SELF-close while its push runs or before its ACCEPTED
#      (the self-close gate below, SPL-2095)
#   6  REFUSED: the seat has no window and its worktree holds work that is on
#      no remote branch (--agent ID --retire, lib/windowless-seat.inc.sh)
set -uo pipefail
TCW_SELF="$(readlink -f "${BASH_SOURCE[0]}")"
TCW_ARGS=("$@")
# The detached copy (below) is in its own session by now: tell the caller.
[[ -n "${TCW_READY:-}" ]] && : >"$TCW_READY"

# The tmux server owner, its socket, the box tag and the spool root (which
# holds the spawn registry) come from the one resolver; explicit env vars win.
_sp_lib="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../lib" && pwd)/spool-env.inc.sh"
# shellcheck source=../lib/spool-env.inc.sh
. "$_sp_lib" || { echo "tmux-close-window: cannot load $_sp_lib" >&2; exit 2; }
SPOOL_ENV_NO_BINS=1 spool_env_resolve
# classify_screen (the idle test of the --rebirth closer).
# shellcheck source=../lib/agent-state.inc.sh
. "$(dirname "$_sp_lib")/agent-state.inc.sh" || { echo "tmux-close-window: cannot load agent-state.inc.sh" >&2; exit 2; }
# shellcheck source=../lib/seat-tree.inc.sh
. "$(dirname "$_sp_lib")/seat-tree.inc.sh" || { echo "tmux-close-window: cannot load seat-tree.inc.sh" >&2; exit 2; }
# shellcheck disable=SC2034 # seat_tree_end prints it
SEAT_TREE_TAG=tmux-close-window
# shellcheck source=../lib/windowless-seat.inc.sh
. "$(dirname "$_sp_lib")/windowless-seat.inc.sh" || { echo "tmux-close-window: cannot load windowless-seat.inc.sh" >&2; exit 2; }
# shellcheck disable=SC2034 # BOX_TAG: an_tag (agent-state.inc.sh) reads it
BOX_USER="$SPOOL_BOX_USER" BOX_TMUX_SOCKET="$SPOOL_TMUX_SOCKET" BOX_TAG="${SPOOL_BOX_TAG:-}"
DEFER=0
RETIRE=0
REBIRTH=0
DRY_RUN=0
TIMEOUT=""
TARGET_ARG=""
PANE_ARG=""
AGENT_ARG=""
HELP=0

usage() {
  cat <<'EOF'
Usage:
  tmux-close-window.sh --agent CLE-07 --defer   # teardown: close AFTER the agent exits
  tmux-close-window.sh --agent CLE-07           # close that agent's window now
  tmux-close-window.sh --pane %123 [--defer]    # close the window owning that pane
  tmux-close-window.sh main:5                   # close explicit target immediately
  tmux-close-window.sh --agent CLE-07 --dry-run # resolve and report, kill nothing
  tmux-close-window.sh --help

Options:
  --agent ID         Agent id (c-004 / m-004 / CLE-07 / GRK-2 / AGY-03 / QWN-01). Resolved via
                     $SPOOL_ROOT/registry.tsv and the tmux window names; the
                     resolved window MUST carry that id or the run is refused.
                     THIS IS THE ONLY FORM THAT SURVIVES A sudo HOP, for an
                     immediate close: with --defer it also needs the caller's
                     own live pane ($TMUX_PANE / $CLE_TMUX_PANE ...) or --pane.
  --pane %N          Explicit tmux pane id. Verified to exist.
  --defer            Fork a background closer that waits for claude|grok|agy|qwen|vibe in
                     the resolved pane to exit (typing /exit once it is idle
                     at an empty prompt) or --timeout, then kill-window.
                     Parent exits 0 immediately so the agent can /exit.
  --retire           After the window is closed, close every other window
                     carrying the --agent id (a --defer leaves one whose pane
                     still runs an agent CLI), then retire the id
                     (scripts/agent-id-retire.sh, specs/061 3.6): its spool dir,
                     registry rows and identity record move aside, so the
                     allocator may reuse the number after the quarantine.
                     A seat with NO window (its tmux server died) is ended
                     by the pid and start time of its identity record, its
                     issue put onhold, then retired; refused for a role or
                     desk id, an unproven process, or unsaved work (exit 6).
                     Without --agent (or $MCP_BOT_AGENT_ID) it is refused
                     (exit 2) and nothing is closed.
  --rebirth          /exit-clean --rebirth (specs/102 4.3): write
                     <spool root>/<id>/lifetime/rebirth, then a detached closer
                     types /exit into the caller's own pane once the harness is
                     idle at an empty prompt (any harness; default timeout
                     900 s); nothing is closed or retired, the watchdog
                     restarts the id. A plain
                     --defer with --agent writes lifetime/done instead (not for
                     a role id), before the agent exits.
  --timeout SECONDS  Max wait in --defer mode (default: 180; --rebirth: 900)
  --dry-run          Print the resolution and exit; never kills anything.
  --help             Show this help

Ownership sources (in order; there is NO "active window" fallback):
  --pane, --agent, positional target, $TMUX_PANE,
  $CLE_TMUX_PANE / $GRK_TMUX_PANE / $AGY_TMUX_PANE / $QWN_TMUX_PANE / $MISTRAL_TMUX_PANE,
  $MCP_BOT_AGENT_ID
If none of them resolves, the script exits 3 and closes nothing.

Env:
  SPOOL_BOX_USER  tmux server owner (default: resolved by lib/spool-env.inc.sh)
  SPOOL_ROOT      the spool root holding registry.tsv (default: /var/spool-hub)
  CLOSE_LOG_DIR  where --defer writes its log (default: /tmp)
  TMUX / CLE_TMUX_SOCK / GRK_TMUX_SOCK  socket; else /tmp/tmux-<box-uid>/default
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --defer) DEFER=1; shift ;;
    --retire) RETIRE=1; shift ;;
    --rebirth) REBIRTH=1; shift ;;
    --dry-run|--dry) DRY_RUN=1; shift ;;
    --agent)
      AGENT_ARG="${2:?tmux-close-window: --agent requires an agent id}"
      shift 2
      ;;
    --agent=*) AGENT_ARG="${1#*=}"; shift ;;
    --pane)
      PANE_ARG="${2:?tmux-close-window: --pane requires a pane id}"
      shift 2
      ;;
    --pane=*) PANE_ARG="${1#*=}"; shift ;;
    --timeout)
      TIMEOUT="${2:?tmux-close-window: --timeout requires seconds}"
      shift 2
      ;;
    --timeout=*) TIMEOUT="${1#*=}"; shift ;;
    -h|--help) HELP=1; shift ;;
    -*)
      echo "tmux-close-window: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$TARGET_ARG" ]]; then
        echo "tmux-close-window: unexpected extra arg: $1" >&2
        usage >&2
        exit 2
      fi
      TARGET_ARG="$1"
      shift
      ;;
  esac
done

if [[ -z "$TIMEOUT" && "$REBIRTH" -eq 1 ]]; then TIMEOUT=900; elif [[ -z "$TIMEOUT" ]]; then TIMEOUT=180; fi
if [[ "$HELP" -eq 1 ]]; then
  usage
  exit 0
fi
# --retire needs the id to retire. Without one it used to kill the window and
# retire nothing, leaving the registry row and spool dir open (the orchestrator,
# 2026-10-09). Refuse before anything is closed.
if [[ "$RETIRE" -eq 1 && -z "$AGENT_ARG" && -z "${MCP_BOT_AGENT_ID:-}" ]]; then
  echo "tmux-close-window: REFUSED — --retire needs --agent <ID> (the id to retire); closed nothing" >&2
  exit 2
fi

# --- socket + tmux-as-BOX_USER ---------------------------------------------
sock="${TMUX:-}"
sock="${sock%%,*}"
if [[ -z "$sock" ]]; then
  sock="${CLE_TMUX_SOCK:-${GRK_TMUX_SOCK:-${AGY_TMUX_SOCK:-${QWN_TMUX_SOCK:-${MISTRAL_TMUX_SOCK:-}}}}}"
  sock="${sock%%,*}"
fi
[[ -n "$sock" ]] || sock="$BOX_TMUX_SOCKET"

# -u: LC_ALL=C would turn every non-ASCII -F field and TAB into "_".
TM=(tmux -u -S "$sock")
if [[ "$(id -un)" != "$BOX_USER" ]]; then
  TM=(sudo -u "$BOX_USER" tmux -u -S "$sock")
fi

# --- helpers ---------------------------------------------------------------

# Normalise an agent id: C-004 -> c-004 (specs/061: lower case, 3 digits,
# never padded); legacy cle-7 -> CLE-07. Pad a SHORT legacy number up to 2 digits, but
# NEVER reformat the width of an id that is already >=2 digits -- CLE-001 and
# CLE-01 are DIFFERENT ids, and re-parsing "001" as a decimal (10#001=1) then
# printing %02d gave "CLE-01", so an agent like CLE-001 closing its own window
# resolved the wrong (or no) target.
norm_id() {
  local t p n
  t="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
  if [[ "$t" =~ ^${SPOOL_AGENT_ID_NEW_RX}$ ]]; then printf '%s' "$t"; return 0; fi
  t="$(printf '%s' "$t" | tr '[:lower:]' '[:upper:]')"
  if printf '%s' "$t" | grep -E '^[A-Z]+-?[0-9]+$' >/dev/null; then
    p="$(printf '%s' "$t" | grep -oE '^[A-Z]+')"
    n="$(printf '%s' "$t" | grep -oE '[0-9]+$')"
    while [ "${#n}" -lt 2 ]; do n="0$n"; done
    printf '%s-%s' "$p" "$n"
    return 0
  fi
  return 1
}

# CAREFUL: `tmux display-message -t <bogus>` exits 0 and prints EMPTY fields
# rather than failing, so an unresolvable target silently degrades into ":" —
# which kill-window then resolves to the CURRENT window. That is the same
# guessing defect one layer down. Every lookup below therefore reads the real
# pane list and matches exactly, and every result is validated before use.

pane_exists() { [[ "${1:-}" == %* ]] && window_row "$1" >/dev/null; }

pane_window_name() { window_row "${1:-}" | cut -d'|' -f3-; }

# an_strip (the box tag is DISPLAY only: strip it before reading an id out of
# a window name) is agent-state.inc.sh's, sourced above: its one copy.

# A usable window target is "<session>:<index>" with BOTH halves present.
valid_window_target() {
  [[ "${1:-}" =~ ^[^:]+:[0-9]+$ ]]
}

# ...and it must actually exist. `tmux kill-window -t main:99` on a missing
# index degrades to the CURRENT window, so a typo'd explicit target is just as
# destructive as the old active-pane fallback. Match against the real list.
# The number is only a label: tmux-sort-windows.sh renumbers the windows at any
# moment, and a close by a number read earlier ended a live neighbour
# (SPL-10326). The id (@N) never changes: every close goes by it.
window_row() {  # %N | <session>:<index> | @N -> "<session>:<index>|@N|<name>", one read, first match
  "${TM[@]}" list-panes -a -F '#{pane_id}|#{session_name}:#{window_index}|#{window_id}|#{window_name}' 2>/dev/null |
    awk -F'|' -v k="${1:-}" '!f && k != "" && ($1 == k || $2 == k || $3 == k) { sub(/^[^|]*[|]/, ""); print; f = 1 } END { exit !f }'
}
window_id_of() { window_row "$1" | cut -d'|' -f2; }

# Does a window name carry AGENT_ID as its leading whole token?
# "CLE-07 wip" and "CLE-07" match; "CLE-070 wip" does not.
name_is_agent() {
  local name id
  name="$(an_strip "$1")"; id="$2"
  case "$name" in
    "$id"|"$id "*|"$id-"*) return 0 ;;
    *) return 1 ;;
  esac
}

# Resolve an agent id to a pane id, PROVING ownership via the window name.
# Registry rows are consulted newest-first; a window-name scan is the backstop.
resolve_pane_for_agent() {
  local id="$1" registry="${SPOOL_ROOT}/registry.tsv" p
  # The identity map first: the pane of the process that carries the id,
  # proven live (pid, start time, env) - never a window name a sort or a
  # restart may have moved onto another agent.
  if [[ -r "${SPOOL_ROOT}/agents/$id.json" ]]; then
    # shellcheck source=../lib/agent-identity.inc.sh
    type ai_pane_of >/dev/null 2>&1 || . "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../lib/agent-identity.inc.sh" 2>/dev/null
    if p="$(ai_pane_of "$id" "$("${TM[@]}" list-panes -a -F '#{pane_id}' 2>/dev/null)" 2>/dev/null)" && [[ -n "$p" ]]; then
      printf '%s\n' "$p"
      return 0
    fi
  fi
  if [[ -f "$registry" ]]; then
    while read -r p; do
      [[ -n "$p" ]] || continue
      pane_exists "$p" || continue
      if name_is_agent "$(pane_window_name "$p")" "$id"; then
        printf '%s\n' "$p"
        return 0
      fi
    done < <(awk -F'\t' -v id="$id" '$1 == id && $3 != "" { print $3 }' "$registry" 2>/dev/null | tac)
  fi
  # Backstop: the window names on the server are themselves the ownership record.
  while IFS='|' read -r pid wname; do
    if name_is_agent "$wname" "$id"; then
      printf '%s\n' "$pid"
      return 0
    fi
  done < <("${TM[@]}" list-panes -a -F '#{pane_id}|#{window_name}' 2>/dev/null)
  return 1
}

# --- resolve ownership -----------------------------------------------------
PANE=""
SOURCE=""
AGENT_ID=""
# The caller's own pane: the env vars only, never a lookup (sudo strips them).
_caller="${TMUX_PANE:-${CLE_TMUX_PANE:-${GRK_TMUX_PANE:-${AGY_TMUX_PANE:-${QWN_TMUX_PANE:-${MISTRAL_TMUX_PANE:-}}}}}}"

if [[ -n "$AGENT_ARG" ]]; then
  if ! AGENT_ID="$(norm_id "$AGENT_ARG")"; then
    echo "tmux-close-window: --agent must look like c-004 / m-004 / CLE-07 / GRK-2 / AGY-03 / QWN-01, got: $AGENT_ARG" >&2
    exit 2
  fi
elif [[ -n "${MCP_BOT_AGENT_ID:-}" ]]; then
  AGENT_ID="$(norm_id "$MCP_BOT_AGENT_ID" || true)"
fi

if [[ -n "$PANE_ARG" ]]; then
  if ! pane_exists "$PANE_ARG"; then
    echo "tmux-close-window: REFUSED — --pane $PANE_ARG does not exist on $sock; closed nothing" >&2
    exit 3
  fi
  PANE="$PANE_ARG"; SOURCE="--pane"
elif [[ -n "$AGENT_ARG" ]]; then
  if ! PANE="$(resolve_pane_for_agent "$AGENT_ID")"; then
    # No window: --retire ends the seat by its proven process (SPL-8341).
    if [[ "$RETIRE" -eq 1 && "$DEFER" -eq 0 && "$REBIRTH" -eq 0 ]]; then
      wls_close "$AGENT_ID" "$DRY_RUN"; exit $?
    fi
    echo "tmux-close-window: REFUSED — no live window named '$AGENT_ID' on $sock" >&2
    echo "                   (checked ${SPOOL_ROOT}/registry.tsv and every window name); closed nothing" >&2
    exit 3
  fi
  SOURCE="--agent $AGENT_ID"
  # spec 060 FR-016: the hourly role rotation renames the old session's
  # window <ID>-<hhmm>Z-retiring and starts a NEW <ID>, so --agent <ID> now
  # resolves to the new window. A caller sitting in a retiring window of that
  # id (its own pane, $TMUX_PANE / $CLE_TMUX_PANE ...) closes ITS window.
  # A --defer (the self-teardown of /exit-clean) whose own pane is a
  # different window is refused: it would close another session's window.
  if [[ -n "$_caller" && "$_caller" != "$PANE" ]] && pane_exists "$_caller"; then
    _cname="$(pane_window_name "$_caller")"
    if [[ "$_cname" =~ ^${AGENT_ID}-[0-9]{4}Z-retiring ]]; then
      PANE="$_caller"; SOURCE="the caller's retiring window of $AGENT_ID"
    elif [[ "$DEFER" -eq 1 ]]; then
      echo "tmux-close-window: REFUSED — --agent $AGENT_ID resolves to pane $PANE, but the caller's own pane $_caller" >&2
      echo "                   is window '$_cname'; a self-teardown never closes another window; closed nothing" >&2
      exit 4
    fi
  fi
elif [[ -n "$TARGET_ARG" ]]; then
  SOURCE="explicit target"
elif [[ -n "${TMUX_PANE:-}" ]]; then
  PANE="$TMUX_PANE"; SOURCE="\$TMUX_PANE"
elif [[ -n "${CLE_TMUX_PANE:-}" ]]; then
  PANE="$CLE_TMUX_PANE"; SOURCE="\$CLE_TMUX_PANE"
elif [[ -n "${GRK_TMUX_PANE:-}" ]]; then
  PANE="$GRK_TMUX_PANE"; SOURCE="\$GRK_TMUX_PANE"
elif [[ -n "${AGY_TMUX_PANE:-}" ]]; then
  PANE="$AGY_TMUX_PANE"; SOURCE="\$AGY_TMUX_PANE"
elif [[ -n "${QWN_TMUX_PANE:-}" ]]; then
  PANE="$QWN_TMUX_PANE"; SOURCE="\$QWN_TMUX_PANE"
elif [[ -n "${MISTRAL_TMUX_PANE:-}" ]]; then
  PANE="$MISTRAL_TMUX_PANE"; SOURCE="\$MISTRAL_TMUX_PANE"
elif [[ -n "$AGENT_ID" ]]; then
  if ! PANE="$(resolve_pane_for_agent "$AGENT_ID")"; then
    echo "tmux-close-window: REFUSED — no live window named '$AGENT_ID' on $sock" >&2
    echo "                   (from \$MCP_BOT_AGENT_ID); closed nothing" >&2
    exit 3
  fi
  SOURCE="\$MCP_BOT_AGENT_ID ($AGENT_ID)"
else
  cat >&2 <<EOF
tmux-close-window: REFUSED — cannot prove which window to close; closed nothing.

  No --pane, no --agent, no explicit target, and none of \$TMUX_PANE /
  \$CLE_TMUX_PANE / \$GRK_TMUX_PANE / \$AGY_TMUX_PANE / \$QWN_TMUX_PANE / \$MISTRAL_TMUX_PANE /
  \$MCP_BOT_AGENT_ID is
  set. This helper deliberately has NO "close the active window" fallback:
  guessing here closes a bystander agent's window.

  If you invoked this through 'sudo', that is why the env is empty
  (sudoers has 'Defaults env_reset'). Re-run WITHOUT the outer sudo, or
  name the target explicitly:

      tmux-close-window.sh --agent CLE-07 --defer
EOF
  exit 3
fi

# A --defer is a self-teardown: it closes the CALLER's window once the caller
# has exited. An agent id alone does not prove which window that is: --agent
# finds the NEWEST window of the id, and after a role rotation (spec 060) that
# is the fresh seat. 2026-10-07 09:22:21Z on a desk box: the old c-002 ran this under
# `sudo -u <owner>`, which stripped its pane vars, so the retiring-window
# check above never ran; --agent c-002 resolved to the NEW c-002 and the
# deferred close killed it at its timeout. So a --defer resolved by id needs
# the caller's live pane as well, or it closes nothing.
if [[ "$DEFER" -eq 1 && "$REBIRTH" -eq 0 && -z "$PANE_ARG" && -z "$TARGET_ARG" ]] &&
   ! { [[ -n "$_caller" ]] && pane_exists "$_caller"; }; then
  echo "tmux-close-window: REFUSED — --defer via ${SOURCE:-an agent id} without the caller's own live pane" >&2
  echo "                   (\$TMUX_PANE / \$CLE_TMUX_PANE ... are ${_caller:-unset}${_caller:+, not live}; an outer sudo strips them) or --pane;" >&2
  echo "                   an id may name a newer window than yours; closed nothing" >&2
  exit 3
fi

# Verify the pane still exists (env-sourced panes can be stale).
if [[ -n "$PANE" ]] && ! pane_exists "$PANE"; then
  echo "tmux-close-window: REFUSED — pane $PANE (from $SOURCE) is gone; closed nothing" >&2
  exit 3
fi

# Cross-check: when we know the agent id AND took the pane from the environment,
# the window must actually be that agent's. A mismatch means the env lied.
if [[ -n "$AGENT_ID" && -n "$PANE" && "$SOURCE" == \$* ]]; then
  _wname="$(pane_window_name "$PANE")"
  if [[ -n "$_wname" ]] && ! name_is_agent "$_wname" "$AGENT_ID"; then
    echo "tmux-close-window: REFUSED — $SOURCE points at pane $PANE in window '$_wname'," >&2
    echo "                   which is not agent $AGENT_ID; closed nothing" >&2
    exit 4
  fi
fi

# The window's id, number and name, read ONCE. The detached --defer closer gets
# the id its parent read: an explicit number may name another window by then.
WINDOW_KEY="${TARGET_ARG:-$PANE}"
[[ -n "${TCW_DETACHED:-}" && "${TCW_WINDOW_ID:-}" == @* ]] && WINDOW_KEY="$TCW_WINDOW_ID"
if ! [[ "$WINDOW_KEY" =~ ^%[0-9]+$ || "$WINDOW_KEY" == "${TCW_WINDOW_ID:-}" ]] && ! valid_window_target "$WINDOW_KEY"; then
  echo "tmux-close-window: REFUSED — $SOURCE does not map to a <session>:<index> window" >&2
  echo "                   (got '${WINDOW_KEY}'); closed nothing" >&2
  exit 3
fi
if ! _row="$(window_row "$WINDOW_KEY")"; then
  echo "tmux-close-window: REFUSED — window '$WINDOW_KEY' (from $SOURCE) does not exist" >&2
  echo "                   on $sock; closed nothing (tmux would have hit the current window)" >&2
  exit 3
fi
IFS='|' read -r WINDOW_TARGET WINDOW_ID WINDOW_NAME <<<"$_row"

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "tmux-close-window: [dry-run] would close window ${WINDOW_TARGET} ('${WINDOW_NAME}') pane=${PANE:-none} via ${SOURCE}"
  exit 0
fi

# --- the lifetime marker (specs/102 4.3) -----------------------------------
# Written here, while the agent (claude, grok, agy, qwen, mistral alike) still runs
# this command, so the watchdog never reads its exit as a crash: a-479 and
# a-480 exited after /exit-clean and S3 took them over in the 2 min the
# closer still waited. done: finished, never restarted. rebirth: the
# watchdog restarts the id; a stale done of the same id goes. A role id
# writes no done: its successor keeps the id.
mark_lifetime() {
  local d="${SPOOL_ROOT}/${AGENT_ID}/lifetime"
  if mkdir -p "$d" 2>/dev/null && date -u +%FT%TZ > "$d/$1.tmp.$$" 2>/dev/null && mv -f "$d/$1.tmp.$$" "$d/$1"; then
    echo "tmux-close-window: wrote $d/$1"
  else
    rm -f "$d/$1.tmp.$$" 2>/dev/null
    echo "tmux-close-window: could not write $d/$1" >&2
  fi
}
if [[ "$REBIRTH" -eq 1 ]]; then
  [[ -n "$AGENT_ID" ]] || { echo "tmux-close-window: --rebirth needs --agent; wrote nothing" >&2; exit 2; }
  if [[ -z "${TCW_DETACHED:-}" ]]; then
    mark_lifetime rebirth
    rm -f "${SPOOL_ROOT}/${AGENT_ID}/lifetime/done"
  fi
fi

# --- F3 at done: the tries journal row (spec 115 section 6, ORC-4) ----------
# /exit-clean closes the lane's journal row: `fail:F3` when nothing landed
# (git-fetch-fresh.sh --landed non-zero in the lane's worktree, or no commit
# of the lane on origin/master) or when its last landed sha has a red CI job
# (job level, as do_report_ci_gate; a job gate-fail-fast.sh stopped is no
# red of its own, SPL-7366) that was not already red on the nearest
# first-parent ancestor with a completed CI run (bounded 20 commits; none
# found in bound does not charge F3, SPL-8609);
# else `ok`. The row copies task, kind, vendor and start of the lane's last
# row (the spawn's `run`), source `exit-clean`, appended under the flock of
# spawn-window.sh's sw_journal. Coded, never judged; a row that cannot be
# written is one WARN, never a changed exit code.
tcw_lane_worktree() {
  local rec="${SPOOL_ROOT}/agents/${AGENT_ID}.json" wt=""
  [[ -r "$rec" ]] && wt="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("worktree") or "")' "$rec" 2>/dev/null)"
  [[ -n "$wt" ]] || wt="$(awk -F'\t' -v id="$AGENT_ID" '$1 == id && $4 != "" { w = $4 } END { print w }' "${SPOOL_ROOT}/registry.tsv" 2>/dev/null)"
  printf '%s' "$wt"
}
# The newest commit this worktree made (commit, amend, rebase pick, cherry-pick)
# that is on origin/master: the lane's last landed sha; empty when none.
tcw_last_landed_sha() {
  local wt="$1" sha
  while read -r sha; do
    git -C "$wt" merge-base --is-ancestor "$sha" origin/master 2>/dev/null && { printf '%s' "$sha"; return 0; }
  done < <(git -C "$wt" reflog show --format='%H %gs' HEAD 2>/dev/null |
             awk '$2 ~ /^(commit|cherry-pick)/ || $0 ~ /^[0-9a-f]+ rebase[^:]*\((pick|reword|edit|squash|fixup)\)/ { print $1 }')
}
# Nearest first-parent ancestor of sha (up to 20 commits back) that has a
# completed CI run; empty when none is found within the bound (SPL-8609).
tcw_base_run_sha() {
  local wt="$1" sha="$2" cur="$2" i=0 prev runs
  while (( i < ${TCW_BASE_RUN_MAX:-20} )); do
    prev="$(git -C "$wt" rev-parse -q --verify "${cur}^" 2>/dev/null)" || return 0
    [[ -n "$prev" ]] || return 0
    runs="$(cd "$wt" 2>/dev/null && timeout 30 gh run list --commit "$prev" --status completed --json databaseId --jq '.[].databaseId' 2>/dev/null || true)"
    if grep -qE '^[0-9]+$' <<<"$runs"; then
      printf '%s' "$prev"
      return 0
    fi
    cur="$prev"
    i=$((i + 1))
  done
}
# The names of the failed jobs of every run on a sha, one per line, sorted.
# A job that gate-fail-fast.sh stopped (its check run carries the annotation
# "gate fail-fast: stopped, ...") is not counted: it failed no test of its
# own, it ended because ANOTHER job was red (SPL-7366: 88a4a7172's run had
# orc shards 1, 2, 4 stopped for the parent's known 3/4 red, read as "new
# red"). The red job that set off the stop is still counted. An annotations
# query that fails counts the job, as before.
tcw_red_jobs() {
  local wt="$1" sha="$2" rid jid name
  [[ -n "$sha" ]] || return 0
  (cd "$wt" 2>/dev/null || exit 0
   timeout 30 gh run list --commit "$sha" --json databaseId --jq '.[].databaseId' 2>/dev/null |
     while read -r rid; do
       [[ "$rid" =~ ^[0-9]+$ ]] || continue
       timeout 30 gh api "repos/{owner}/{repo}/actions/runs/$rid/jobs" --paginate \
         --jq '.jobs[] | select(.conclusion=="failure") | "\(.id)\t\(.name)"' 2>/dev/null
     done |
     while IFS=$'\t' read -r jid name; do
       [[ "$jid" =~ ^[0-9]+$ && -n "$name" ]] || continue
       timeout 30 gh api "repos/{owner}/{repo}/check-runs/$jid/annotations" --paginate \
         --jq '.[].message' 2>/dev/null | grep '^gate fail-fast: stopped' >/dev/null && continue
       printf '%s\n' "$name"
     done) | sort -u
}
# A lane that ended its issue onhold because its discussion was paused (spec
# 179 3.3.2 step 4: lifetime/issue-end "onhold<TAB>discussion paused by ...")
# exits "paused", never fail:F3: a pause is no vendor failure. So does one
# whose discussion's resources were freed ("resources freed by ...", SPL-7064).
tcw_is_readonly_review() {
  local brief="${SPOOL_ROOT}/${AGENT_ID}/lifetime/brief.md" key
  [[ -r "$brief" ]] && grep -qiE '^[-*_ >]*(read-only:|accepted in advance([^a-z]|$))' "$brief" || return 1
  if ! declare -F li_review_lane >/dev/null; then
    local li
    li="$(dirname "$_sp_lib")/lane-issue.inc.sh"
    # shellcheck source=/dev/null
    [[ -r "$li" ]] && . "$li" 2>/dev/null
    declare -F li_review_lane >/dev/null || return 1
  fi
  key="$(li_key_of_agent "$SPOOL_ROOT" "$AGENT_ID")"
  [[ -n "$key" ]] && li_review_lane "$SPOOL_ROOT" "$AGENT_ID" "$key" >/dev/null 2>&1
}
tcw_f3_outcome() {
  local wt sha red end
  end="$(sed -n 1p "${SPOOL_ROOT}/${AGENT_ID}/lifetime/issue-end" 2>/dev/null)"
  if [[ "${end%%$'\t'*}" == onhold && ( "$end" == *$'\t'"discussion paused"* || "$end" == *$'\t'"resources freed"* ) ]]; then
    end="${end#*$'\t'}"; echo "paused ${end%%$'\t'*}"; return 0
  fi
  wt="$(tcw_lane_worktree)"
  if tcw_is_readonly_review; then
    if [[ -z "$wt" || ! -d "$wt" ]] || [[ "$(git -C "$wt" rev-list --count origin/master..HEAD 2>/dev/null || echo 0)" == 0 ]]; then
      echo "ok review-only (no commit expected)"; return 0
    fi
  fi
  if [[ -z "$wt" || ! -d "$wt" ]]; then echo "fail:F3 no worktree of $AGENT_ID: nothing landed"; return 0; fi
  if ! GIT_TERMINAL_PROMPT=0 timeout 90 bash "$(dirname "$TCW_SELF")/git-fetch-fresh.sh" -C "$wt" --landed >/dev/null 2>&1; then
    echo "fail:F3 git-fetch-fresh.sh --landed non-zero in $wt"; return 0
  fi
  sha="$(tcw_last_landed_sha "$wt")"
  [[ -n "$sha" ]] || { echo "fail:F3 no commit of $AGENT_ID on origin/master: nothing landed"; return 0; }
  local sha_red base
  sha_red="$(tcw_red_jobs "$wt" "$sha")"
  if [[ -z "$sha_red" ]]; then echo "ok ${sha:0:9} landed, no red job it caused"; return 0; fi
  base="$(tcw_base_run_sha "$wt" "$sha")"
  if [[ -z "$base" ]]; then echo "ok ${sha:0:9} landed, no base run to compare"; return 0; fi
  red="$(comm -23 <(printf '%s\n' "$sha_red") <(tcw_red_jobs "$wt" "$base"))"
  if [[ -n "$red" ]]; then echo "fail:F3 red on ${sha:0:9}, not on base ${base:0:9}: $(paste -sd, <<<"$red")"
  else echo "ok ${sha:0:9} landed, no red job it caused"; fi
}
tcw_journal_f3() {
  local verdict outcome f row jt jk jv js
  verdict="$(tcw_f3_outcome)"; outcome="${verdict%% *}"
  f="${SPOOL_ROOT}/dispatch/attempts.tsv"
  row="$(cat "$f" "${SPOOL_ROOT}/${AGENT_ID}/attempts.tsv" 2>/dev/null |
         awk -F'\t' -v id="$AGENT_ID" '$4 == id && NF >= 6 { r = $1 "\t" $2 "\t" $3 "\t" $5 } END { print r }')"
  if [[ -z "$row" ]]; then
    case "${AGENT_ID%%-*}" in c|C|CLE) jv=claude ;; g|G|GRK) jv=grok ;; a|A|AGY) jv=agy ;; q|Q|QWN) jv=qwen ;; m|M) jv=mistral ;; *) jv=- ;; esac
    row="$(printf -- '-\t-\t%s\t-' "$jv")"
  fi
  IFS=$'\t' read -r jt jk jv js <<<"$row"
  { mkdir -p "${f%/*}" && (
      flock -w 10 9 || exit 1
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$jt" "$jk" "$jv" "$AGENT_ID" "$js" "$outcome" exit-clean >&9
    ) 9>>"$f"; } 2>/dev/null || { echo "tmux-close-window: WARN no journal row in $f" >&2; return 0; }
  echo "tmux-close-window: journal $AGENT_ID $verdict"
}
# --- the self-close gate (SPL-2095) ------------------------------------------
# m-595 (2026-10-16): started do_spl_push_master, sent "push in progress", ran
# its own /kill-your-self with no ACCEPTED; this script closed and retired it,
# and the push it left RUNNING was refused 5 min later with nobody watching
# for 2.5 h. The ACCEPTED check lived only in kill-your-self-report.sh, which
# a skill TELLS the lane to run. So a SELF-close is gated here, in the script
# every vendor's skill calls: the caller's own pane ($TMUX_PANE /
# $CLE_TMUX_PANE ... = $_caller) sits in the window being closed, or the
# caller's own id ($SPOOL_AGENT_ID / $MCP_BOT_AGENT_ID) is --agent. Refused,
# one line and exit 5, while the lane's push-master status reads RUNNING, or
# without an ACCEPTED (kill-your-self-report.sh --gate, the one check; it
# passes role seats and a human's logged override). A close by another id
# (orchestrator, dispatcher, watchdog, a human's window) is not gated; nor is
# the detached closer (TCW_DETACHED) or --rebirth, which closes nothing.
tcw_is_self_close() {
  local own
  own="$(norm_id "${SPOOL_AGENT_ID:-${MCP_BOT_AGENT_ID:-}}" 2>/dev/null || true)"
  [[ -n "$own" && "$own" == "$AGENT_ID" ]] && return 0
  [[ -n "$_caller" ]] && pane_exists "$_caller" &&
    [[ "$(window_id_of "$_caller")" == "$WINDOW_ID" ]]
}
# The push-master status files of the lane (spl-push-master.func.sh
# _spl_push_master_state_dir): <spool root>/<id>/lifetime/push-master, else
# <git-dir of its worktree>/spl-push-master.
# RUNNING counts only while the worker holds the state's lock: a worker that
# died (a reboot, a stop by pid) leaves RUNNING behind, and c-158 was refused
# "since 02:18:53Z" forever while PUSH_CMD=status read DIED (SPL-3372). The
# verdict is the push action's own _spl_push_master_status (exit 3 = RUNNING);
# without that file, RUNNING still refuses.
tcw_push_alive() {  # STATE-DIR
  local fn
  if ! declare -F _spl_push_master_status >/dev/null; then
    fn="$(cd "$(dirname "$_sp_lib")" && pwd -P)/../../../run/spl-push-master.func.sh"
    # shellcheck source=/dev/null
    [[ -r "$fn" ]] && . "$fn" 2>/dev/null
    declare -F _spl_push_master_status >/dev/null || return 0
  fi
  _spl_push_master_status "$1" >/dev/null 2>&1
  [[ "$?" -eq 3 ]]
}
tcw_push_running() {
  local wt gd f
  wt="$(tcw_lane_worktree)"
  gd="$( [[ -n "$wt" && -d "$wt" ]] && git -C "$wt" rev-parse --absolute-git-dir 2>/dev/null)"
  for f in "${SPOOL_ROOT}/${AGENT_ID}/lifetime/push-master/status" ${gd:+"$gd/spl-push-master/status"}; do
    if [[ -r "$f" && "$(sed -n 1p "$f")" == RUNNING ]] && tcw_push_alive "${f%/status}"; then
      printf '%s %s\n' "$f" "$(sed -n 's/^since=//p' "$f")"
      return 0
    fi
  done
  return 1
}
if [[ -n "$AGENT_ID" && -z "${TCW_DETACHED:-}" && "$REBIRTH" -eq 0 ]] && tcw_is_self_close; then
  if _run="$(tcw_push_running)"; then
    echo "tmux-close-window: REFUSED self-close of $AGENT_ID: its push is RUNNING since ${_run##* } (${_run% *}); poll PUSH_CMD=status until it ends, land or fix it, send your result, wait for ACCEPTED; closed nothing" >&2
    exit 5
  fi
  _ksr="$(cd "$(dirname "$_sp_lib")" && pwd -P)/../scripts/kill-your-self-report.sh"
  _wt="$(tcw_lane_worktree)"
  if ! _why="$(SPOOL_AGENT_ID="$AGENT_ID" bash "$_ksr" --gate "${_wt:-$PWD}" 2>&1 >/dev/null)"; then
    echo "tmux-close-window: REFUSED self-close of $AGENT_ID: $(printf '%s' "$_why" | tail -n 1); closed nothing" >&2
    exit 5
  fi
fi

if [[ "$DEFER" -eq 1 && -n "$AGENT_ID" && -z "${TCW_DETACHED:-}" ]]; then
  case "${AGENT_ID#*-}" in 1|01|001|2|02|002|3|03|003) ;; *) mark_lifetime "done"; tcw_journal_f3 ;; esac
fi

# --- agent PID discovery (claude|grok|agy|qwen|vibe under pane tree) ------------
# An agent is a process whose argv[0] IS the binary (or argv[1], under
# node/bun), as the fleet's `$1 ~ /(^|\/)claude$/` check reads it. Matching
# the name anywhere in the args also counted the pane's own launcher shell
# (`sh -c "env ... AGY_BIN=.../agy ... spawn-agy.sh"`), which outlives the
# agent: a-480's closer waited on it for 2 min after agy had left. mistral's
# vibe is a python entry point (pipx venv shebang), so it is argv[1] there,
# until it renames itself "Vibe CLI" (setproctitle): unmatched, the closer
# read no PID and killed m-897's window without typing /exit (2026-10-10).
is_agent_args() {
  local a0 a1
  read -r a0 a1 _ <<<"${1:-}"
  case "${a0##*/}" in
    claude|grok|agy|qwen|vibe) return 0 ;;
    node|nodejs|bun) case "${a1##*/}" in claude|grok|agy|qwen) return 0 ;; esac ;;
    python|python3|python3.[0-9]*) [[ "${a1##*/}" == vibe ]] && return 0 ;;
    Vibe) [[ "$a1" == CLI ]] && return 0 ;;  # the "Vibe CLI" match
  esac
  return 1
}

# Never kill -9 these; only wait for them to leave, then kill-window.
collect_agent_pids_for_pane() {
  local pane="$1"
  local pane_pid
  [[ -n "$pane" ]] || return 0
  pane_pid=$("${TM[@]}" display-message -t "$pane" -p '#{pane_pid}' 2>/dev/null || true)
  [[ -n "$pane_pid" ]] || return 0

  local -a queue=("$pane_pid")
  local -a seen=()
  local p c cmd already
  while ((${#queue[@]} > 0)); do
    p="${queue[0]}"
    queue=("${queue[@]:1}")
    already=0
    for s in "${seen[@]+"${seen[@]}"}"; do
      if [[ "$s" == "$p" ]]; then already=1; break; fi
    done
    [[ "$already" -eq 1 ]] && continue
    seen+=("$p")

    cmd="$(ps -p "$p" -o args= 2>/dev/null || true)"
    # Match agent binaries only (not this script / wrappers with the words in path)
    if is_agent_args "$cmd"; then
      printf '%s\n' "$p"
    fi

    while read -r c; do
      [[ -n "$c" ]] && queue+=("$c")
    done < <(pgrep -P "$p" 2>/dev/null || true)
  done
}

pid_alive() {
  # Cross-user safe (kill -0 EPERM on other uids). Still the AGENT: a pid
  # that exec'd a shell once agy/claude left keeps its /proc entry.
  [[ -n "${1:-}" && -d "/proc/$1" ]] && is_agent_args "$(ps -p "$1" -o args= 2>/dev/null)"
}

# --- the seat's own process tree (SPL-7931) ------------------------------------
# kill-window HUPs only the pane's session. A seat's CLI runs under
# `su --pty` on its OWN pty and session, as the agent user (measured on a
# box 2026-12-17: an agy seat's pid is its own session leader on another pty
# than its pane's), and its children may sit in further sessions: none of
# them is sure to get that HUP. On one box a-008 / a-019 (agy) and c-018 /
# c-009 (claude) outlived their closed windows until a reboot. So a close
# also ends the seat's own tree, read BEFORE the window goes (once the
# launcher dies an orphan is nobody's descendant): the pane's pid, the
# identity record's pid when that record names the pane, and every
# descendant of either. By pid AND start time only, never a name: TERM, up
# to TCW_TREE_GRACE s (5), then KILL what is left. The closer itself and its
# ancestors are never in it.
# proc_*, seat_tree_* and seat_self_chain: lib/seat-tree.inc.sh.

# "<pid> <start>" of AGENT_ID's identity record when the record names PANE.
record_pid_for_pane() {
  [[ -n "${AGENT_ID:-}" && -n "${1:-}" ]] || return 0
  local f="${SPOOL_ROOT:-/var/spool-hub}/agents/${AGENT_ID}.json"
  [[ -r "$f" ]] || return 0
  python3 - "$f" "$1" <<'PY' 2>/dev/null
import json, sys
r = json.load(open(sys.argv[1]))
if r.get("pane_id") == sys.argv[2] and r.get("pid") and r.get("proc_start"):
    print(r["pid"], r["proc_start"])
PY
}

seat_tree_snapshot() {  # PANE... -> one "<pid> <start>" line per process of their seats
  local pane pp rec roots=()
  for pane in "$@"; do
    pp="$("${TM[@]}" display-message -t "$pane" -p '#{pane_pid}' 2>/dev/null || true)"
    [[ -n "$pp" ]] && roots+=("$pp")
    rec="$(record_pid_for_pane "$pane")"
    [[ -n "$rec" && "$(proc_start_of "${rec%% *}")" == "${rec#* }" ]] && roots+=("${rec%% *}")
  done
  seat_tree_walk "${roots[@]+"${roots[@]}"}"
}

window_panes() { "${TM[@]}" list-panes -t "$1" -F '#{pane_id}' 2>/dev/null || true; }

# Another agent that window WINDOW_ID carries, by its name or by the identity
# record of a live process in one of its panes. Asked only when the seat was
# named by its id: a human's explicit target or --pane names the window itself.
foreign_agent_in_window() {
  local wname f id pane re="^${SPOOL_AGENT_ID_RX}([[:space:]-]|\$)"
  [[ -n "$AGENT_ID" && ( -n "$AGENT_ARG" || "$SOURCE" == \$* ) ]] || return 1
  wname="$(window_row "$WINDOW_ID" | cut -d'|' -f3-)"
  if [[ "$(an_strip "$wname")" =~ $re ]] && ! name_is_agent "$wname" "$AGENT_ID"; then
    printf "its name '%s'" "$wname"; return 0
  fi
  # shellcheck source=../lib/agent-identity.inc.sh
  type ai_pane_of >/dev/null 2>&1 || . "$(dirname "$_sp_lib")/agent-identity.inc.sh" 2>/dev/null
  while read -r pane; do
    while read -r f; do
      id="${f##*/}"; id="${id%.json}"
      [[ "$id" != "$AGENT_ID" ]] && ai_pane_of "$id" "$pane" >/dev/null 2>&1 && { printf 'the live agent %s in pane %s' "$id" "$pane"; return 0; }
    done < <(grep -lF "\"$pane\"" "${SPOOL_ROOT}"/agents/*.json 2>/dev/null)
  done < <(window_panes "$WINDOW_ID")
  return 1
}

do_kill_window() {
  local target="$1" snap why own="$PANE"
  [[ -z "$own" && "$TARGET_ARG" == %* ]] && own="$TARGET_ARG"
  # Last line of defence, by the id: a target tmux cannot find would let it
  # fall back to the CURRENT window, and the seat's pane may have left.
  if [[ "$WINDOW_ID" != @* || "$(window_id_of "${own:-$WINDOW_ID}")" != "$WINDOW_ID" ]]; then
    echo "tmux-close-window: REFUSED — window $WINDOW_ID ('$target') $([[ -n "$own" ]] && echo "no longer holds the seat's pane $own" || echo "is gone"); closed nothing" >&2
    return 3
  fi
  if why="$(foreign_agent_in_window)"; then
    echo "tmux-close-window: REFUSED — window $WINDOW_ID ('$target') of $AGENT_ID carries another agent ($why); closed nothing" >&2
    return 4
  fi
  # shellcheck disable=SC2046
  snap="$(seat_tree_snapshot $(window_panes "$WINDOW_ID"))"
  if "${TM[@]}" kill-window -t "$WINDOW_ID" 2>/dev/null; then
    echo "tmux-close-window: killed window $target ('${WINDOW_NAME}')"
    seat_tree_end "$snap"
    return 0
  fi
  # Single-pane fallback if window target already gone but pane remains.
  # Guarded by an exact-match existence check: `kill-pane -t <bogus>` degrades
  # to the current pane exactly the way kill-window does.
  if [[ -n "${PANE:-}" ]] && pane_exists "$PANE" && "${TM[@]}" kill-pane -t "$PANE" 2>/dev/null; then
    echo "tmux-close-window: killed pane $PANE (window kill failed for $target)"
    seat_tree_end "$snap"
    return 0
  fi
  echo "tmux-close-window: failed to kill window $target" >&2
  return 1
}

# --retire closes EVERY window of the id, not only the one it resolved
# (SPL-2459): a-520 (2026-10-17) had an old shell window still named
# a-520 beside main:4; run 1 killed main:4, the retire refused on the other
# window and a second run was needed. Leading-token match (name_is_agent), so
# a window of another id is never closed; by window id (@N), which a closed
# neighbour never renumbers. A --defer (a self-teardown) leaves a window whose
# pane still runs an agent CLI: after a rotation that is the id's new seat,
# and the retire then refuses on it.
close_id_windows() {
  local wid wname p live snap
  while IFS='|' read -r wid wname; do
    name_is_agent "$wname" "$AGENT_ID" || continue
    if [[ "$DEFER" -eq 1 ]]; then
      live=""
      while read -r p; do
        [[ -n "$p" ]] && live+="$(collect_agent_pids_for_pane "$p")"
      done < <("${TM[@]}" list-panes -t "$wid" -F '#{pane_id}' 2>/dev/null)
      if [[ -n "$live" ]]; then
        echo "tmux-close-window: window $wid ('${wname}') of ${AGENT_ID} still runs an agent CLI; left open"
        continue
      fi
    fi
    # shellcheck disable=SC2046
    snap="$(seat_tree_snapshot $(window_panes "$wid"))"
    if "${TM[@]}" kill-window -t "$wid" 2>/dev/null; then
      echo "tmux-close-window: killed window $wid ('${wname}'), another window of ${AGENT_ID}"
      seat_tree_end "$snap"
    else
      echo "tmux-close-window: failed to kill window $wid ('${wname}') of ${AGENT_ID}" >&2
    fi
  done < <("${TM[@]}" list-windows -a -F '#{window_id}|#{window_name}' 2>/dev/null)
}

# --retire: the id goes aside only once its windows are gone (specs/061 3.6).
retire_agent() {
  [[ "$RETIRE" -eq 1 ]] || return 0
  if [[ -z "${AGENT_ID:-}" ]]; then
    echo "tmux-close-window: --retire needs --agent; nothing retired" >&2
    return 0
  fi
  close_id_windows
  bash "$(dirname "$_sp_lib")/../scripts/agent-id-retire.sh" --apply "$AGENT_ID" \
    || echo "tmux-close-window: retire of ${AGENT_ID} failed (rc $?); its number stays held" >&2
}

# --- --rebirth: end the session, keep the window (specs/102 4.3) ----------
# Nobody else types /exit after /exit-clean --rebirth (the rotation's RETIRE
# does only for a 060 rotation), so a reborn-marked session ran on to its 2 h
# hard end. A detached closer (as for --defer) waits until the harness sits
# idle at an empty prompt and types /exit, for every harness; then the
# watchdog's S3 reads the rebirth marker and restarts the id. It never closes
# the window and never retires. It types only into a pane proven to be the
# caller's own (--pane, or the caller's live pane): an id alone may name a
# newer seat (see the --defer guard above).
# Idle: no turn running (classify_screen: no `esc to interrupt` / `Esc:cancel`
# / live spinner, no dialog; agy: no `esc to cancel`), an EMPTY prompt line
# (`>` / `❯` / `›`, nothing typed after it), the screen unchanged for 3 polls.
# Never into a window a human is looking at: while a tmux client whose current
# window is the pane's window was active in the last WD_HUMAN_IDLE s (120),
# the /exit waits (the watchdog's own guard reads the same clients).
rebirth_human_watching() {
  local wid
  wid="$("${TM[@]}" display-message -p -t "$1" '#{window_id}' 2>/dev/null)" || return 1
  [[ -n "$wid" ]] || return 1
  "${TM[@]}" list-clients -F '#{window_id} #{client_activity}' 2>/dev/null |
    awk -v w="$wid" -v now="$(date +%s)" -v idle="${WD_HUMAN_IDLE:-120}" '$1 == w && now - $2 < idle { f = 1 } END { exit !f }'
}
# Faint (SGR 2) text dropped: claude's placeholder (`❯ Try "..."`) and its
# prompt suggestion are faint ghost text after the `❯`, never typed input.
# Plain capture-pane loses the attribute, so c-638 (2026-10-09 06:25Z) sat at
# a ghost `❯ /exit`, read as typed, and the closer never typed /exit at all.
# The SGR state carries across lines (capture-pane -e emits only changes).
screen_drop_faint() {
  perl -pe 'BEGIN { $f = 0 }
    s{(\e\[([0-9;:]*)m)|(\e\[[0-9;?]*[A-Za-z])|([^\e\n]+)}{
      if (defined $1) {
        my @p = split /[;:]/, $2, -1; @p = (0) unless @p;
        while (@p) {
          my $x = shift @p; $x = 0 if $x eq "";
          if ($x == 0 || $x == 22) { $f = 0 } elsif ($x == 2) { $f = 1 }
          elsif ($x == 38 || $x == 48 || $x == 58) { my $m = shift @p; splice(@p, 0, $m == 5 ? 1 : 3) if defined $m }
        }
        ""
      } elsif (defined $3) { "" } else { $f ? "" : $4 }
    }ge'
}
rebirth_idle_screen() {
  # The finished-turn line ("✻ Crunched for 4s · done 12.34") dropped, NBSP read as space.
  # Trailing blanks dropped: vibe draws its own blinking cursor, a reverse-video
  # space after its `>`, so the screen never read the same 3 polls running and
  # m-900 got no /exit, only the timeout (2026-10-10 19:25Z).
  "${TM[@]}" capture-pane -p -e -t "$1" 2>/dev/null | screen_drop_faint | sed 's/\xc2\xa0/ /g; s/[[:space:]]*$//' |
    grep -vE '^[^[:alnum:][:space:]]+ [[:upper:]][^ ]* for [0-9]+(m|s)' || true
}
# After OUR /exit, what still holds the CLI and takes Enter: the /exit itself
# sitting unsubmitted in the prompt (`❯ /exit`, plain text), or claude's
# "Background work is running" dialog with `❯ 1. Exit and stop tasks` selected
# (a lane that left a shell running, as c-638 did: `1 shell still running`).
exit_wants_enter() {
  local scr
  scr="$(printf '%s\n' "$1" | sed 's/\xc2\xa0/ /g')"
  if printf '%s\n' "$scr" | grep -E '^[[:space:]│|]*(>|❯|›)[[:space:]]*/exit[[:space:]]*[│|]?[[:space:]]*$' >/dev/null; then
    echo "the typed /exit sits unsubmitted"
  elif printf '%s\n' "$scr" | grep -F 'Background work is running' >/dev/null &&
    printf '%s\n' "$scr" | grep -E '❯[[:space:]]*1\.[[:space:]]*Exit and stop tasks' >/dev/null; then
    echo "the exit asks about background work: Exit and stop tasks"
  else
    return 1
  fi
}
# Type /exit, then Enter as a separate key a second later (text and Enter in
# one send-keys can land as a paste). A pane left in copy mode swallows keys:
# leave it first (only reached when no human is active in that window).
type_exit_into() {
  [[ "$("${TM[@]}" display-message -p -t "$1" '#{pane_in_mode}' 2>/dev/null)" == 1 ]] &&
    "${TM[@]}" send-keys -t "$1" -X cancel 2>/dev/null
  "${TM[@]}" send-keys -t "$1" -l '/exit' 2>/dev/null
  sleep 1
  "${TM[@]}" send-keys -t "$1" Enter 2>/dev/null
}
rebirth_screen_idle() {
  local scr="$1"
  [[ -n "$scr" ]] || return 1
  [[ "$(classify_screen "$scr")" == idle ]] || return 1
  printf '%s\n' "$scr" | grep -F 'esc to cancel' >/dev/null && return 1
  printf '%s\n' "$scr" | grep -E '^[[:space:]│|]*(>|❯|›)[[:space:]]*[│|]?[[:space:]]*$' >/dev/null
}
rebirth_closer() {
  local log="${TCW_LOG:-${CLOSE_LOG_DIR:-/tmp}/rebirth-exit-$$.log}" pids=() p last="" same=0 tries=0 next=0 watched=0 deadline scr alive
  if [[ -z "$PANE_ARG" ]] && ! [[ -n "$_caller" && "$_caller" == "$PANE" ]]; then
    echo "tmux-close-window: --rebirth: no proven own pane (\$TMUX_PANE / \$CLE_TMUX_PANE ... or --pane); marker only, nothing typed"
    return 0
  fi
  if [[ -z "${TCW_DETACHED:-}" ]]; then
    if TCW_DETACHED=1 TCW_LOG="$log" TCW_READY="$log.ready" setsid -f bash "$TCW_SELF" "${TCW_ARGS[@]}" </dev/null >>"$log" 2>&1; then
      for _ in $(seq 1 50); do [[ -e "$log.ready" ]] && break; sleep 0.1; done
      rm -f "$log.ready"
      echo "tmux-close-window: scheduled rebirth /exit into $PANE ('${WINDOW_NAME}') once idle (log=$log timeout=${TIMEOUT}s); the window stays"
    else
      echo "tmux-close-window: --rebirth: setsid failed; nothing typed" >&2
    fi
    return 0
  fi
  while read -r p; do [[ -n "$p" ]] && pids+=("$p"); done < <(collect_agent_pids_for_pane "$PANE")
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) rebirth closer start pane=$PANE name='${WINDOW_NAME}' timeout=${TIMEOUT}s pids=${pids[*]:-none}"
  (( ${#pids[@]} > 0 )) || { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) no agent in the pane; nothing to end"; return 0; }
  deadline=$((SECONDS + TIMEOUT))
  while (( SECONDS < deadline )); do
    alive=0
    for p in "${pids[@]}"; do pid_alive "$p" && { alive=1; break; }; done
    (( alive )) || { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) agent gone; the window stays for the watchdog's restart"; return 0; }
    pane_exists "$PANE" || { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) pane $PANE gone"; return 0; }
    if (( tries < 3 && SECONDS >= next )); then
      scr="$(rebirth_idle_screen "$PANE")"
      if [[ "$scr" == "$last" ]]; then same=$((same + 1)); else same=0; last="$scr"; fi
      if (( same >= 3 )) && rebirth_screen_idle "$scr" && rebirth_human_watching "$PANE"; then
        (( watched++ )) || echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) idle, but a human is active in this window: /exit waits"
      elif (( same >= 3 )) && rebirth_screen_idle "$scr"; then
        tries=$((tries + 1)) same=0 next=$((SECONDS + 10))
        echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) idle at an empty prompt: typing /exit (try $tries)"
        type_exit_into "$PANE"
      fi
    fi
    sleep 0.5
  done
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) timeout: the agent never read idle; left to the hard end"
}
if [[ "$REBIRTH" -eq 1 ]]; then rebirth_closer; exit 0; fi

# --- immediate mode --------------------------------------------------------
if [[ "$DEFER" -eq 0 ]]; then
  do_kill_window "$WINDOW_TARGET" || exit $?
  retire_agent
  exit 0
fi

# --- --defer mode: schedule closer, parent returns immediately -------------
# These logs are the only durable record of what each teardown TARGETED, which
# is what made it possible to audit the mis-targeting bug after the fact. Keep
# the production set clean: the test suites point CLOSE_LOG_DIR at a scratch
# dir so their runs do not inflate the count or dilute the real entries.
LOG="${TCW_LOG:-${CLOSE_LOG_DIR:-/tmp}/kill-your-self-close-$$.log}"
AGENT_PIDS=()
if [[ -n "$PANE" ]]; then
  while read -r _pid; do
    [[ -n "$_pid" ]] && AGENT_PIDS+=("$_pid")
  done < <(collect_agent_pids_for_pane "$PANE")
fi

# The window may be renumbered or renamed while we wait: the close goes by its
# id, and do_kill_window proves again that it still holds this pane.
GUARD_PANE="$PANE"

# Re-run this script in a new session (see the header): the copy resolves the
# same target from the same args and env, and writes to this LOG.
# TCW_NO_SETSID=1 keeps the old in-session closer (the tests' control).
if [[ -z "${TCW_DETACHED:-}" && -z "${TCW_NO_SETSID:-}" ]] && command -v setsid >/dev/null 2>&1; then
  # setsid -f returns before the child has left this session: wait for its
  # ready file, or a session kill right after we return still takes it.
  if TCW_DETACHED=1 TCW_WINDOW_ID="$WINDOW_ID" TCW_LOG="$LOG" TCW_READY="$LOG.ready" setsid -f bash "$TCW_SELF" "${TCW_ARGS[@]}" </dev/null >>"$LOG" 2>&1; then
    for _ in $(seq 1 50); do [[ -e "$LOG.ready" ]] && break; sleep 0.1; done
    rm -f "$LOG.ready"
    echo "tmux-close-window: scheduled defer-close of $WINDOW_TARGET ('${WINDOW_NAME}') via ${SOURCE} (log=$LOG timeout=${TIMEOUT}s agent_pids=${AGENT_PIDS[*]:-none} session=detached)"
    exit 0
  fi
  echo "tmux-close-window: setsid failed; closing from this session" >&2
fi

# Nobody types /exit after a lane runs /exit-clean itself: its own turn ends
# and the CLI sits idle at an empty prompt until the timeout kills the window
# (c-585 / c-602 / c-623, 2026-10-08/09: closed by hand as "never exited").
# agy cannot type its /exit either. So the closer types `/exit` into ANY
# harness once it sits idle at an empty prompt; the timeout stays the
# backstop that kills the window and retires the id.
AGY_PIDS=()
for _pid in "${AGENT_PIDS[@]+"${AGENT_PIDS[@]}"}"; do
  _a0="$(ps -p "$_pid" -o args= 2>/dev/null)"; _a0="${_a0%% *}"
  [[ "${_a0##*/}" == agy ]] && AGY_PIDS+=("$_pid")
done

# agy idle = the footer reads `? for shortcuts`, never `esc to cancel` (a turn
# in progress, even one paused on a static screen: a-479 got three /exit tries
# mid-turn on the screen-stability rule alone), the input line is an empty `>`,
# and classify_screen reads idle: no task still running (a-899 got /exit while
# it waited on its tasks under a `? for shortcuts` footer, 2026-10-10).
# Any other harness: rebirth_screen_idle (no running turn, no dialog, an empty
# prompt line; text typed into the prompt is left alone). Either way the screen
# did not change for 3 polls, tries are >= 10 s apart, and never while a human
# is active in that window. One that never reads idle is closed by the timeout.
# The /exit is verified: the loop waits for the agent PIDs to go. One still
# alive 3 s after the last key, on a screen exit_wants_enter names, gets Enter
# (up to 3 times); the timeout stays the backstop.
EXIT_LAST="" EXIT_SAME=0 EXIT_TRIES=0 EXIT_NEXT=0 EXIT_WATCHED=0 EXIT_TYPED_AT=-1 EXIT_ENTERS=0
exit_screen() {
  if (( ${#AGY_PIDS[@]} > 0 )); then
    "${TM[@]}" capture-pane -p -t "$GUARD_PANE" 2>/dev/null
  else
    rebirth_idle_screen "$GUARD_PANE"
  fi
}
type_exit_when_idle() {
  (( ${#AGENT_PIDS[@]} > 0 )) || return 0
  local screen why
  if (( EXIT_TYPED_AT >= 0 && EXIT_ENTERS < 3 && SECONDS >= EXIT_TYPED_AT + 3 )) &&
    why="$(exit_wants_enter "$(exit_screen)")"; then
    EXIT_ENTERS=$((EXIT_ENTERS + 1)) EXIT_TYPED_AT=$SECONDS EXIT_NEXT=$((SECONDS + 10))
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $why: Enter ($EXIT_ENTERS)"
    "${TM[@]}" send-keys -t "$GUARD_PANE" Enter 2>/dev/null
    return 0
  fi
  (( EXIT_TRIES < 3 && SECONDS >= EXIT_NEXT )) || return 0
  screen="$(exit_screen)" || return 0
  if [[ "$screen" == "$EXIT_LAST" ]]; then EXIT_SAME=$((EXIT_SAME + 1)); else EXIT_SAME=0; EXIT_LAST="$screen"; fi
  (( EXIT_SAME >= 3 )) || return 0
  if (( ${#AGY_PIDS[@]} > 0 )); then
    printf '%s\n' "$screen" | grep -E '^>[[:space:]]*$' >/dev/null || return 0
    printf '%s\n' "$screen" | grep -E '^[[:space:]]*\? for shortcuts' >/dev/null || return 0
    printf '%s\n' "$screen" | grep -F 'esc to cancel' >/dev/null && return 0
    [[ "$(classify_screen "$screen")" == idle ]] || return 0
  else
    rebirth_screen_idle "$screen" || return 0
  fi
  if rebirth_human_watching "$GUARD_PANE"; then
    (( EXIT_WATCHED++ )) || echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) idle, but a human is active in this window: /exit waits"
    return 0
  fi
  EXIT_TRIES=$((EXIT_TRIES + 1)) EXIT_SAME=0 EXIT_NEXT=$((SECONDS + 10))
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) ${AGY_PIDS[*]:+agy }idle at an empty prompt: typing /exit (try $EXIT_TRIES)"
  type_exit_into "$GUARD_PANE"
  EXIT_TYPED_AT=$SECONDS
}

# Subshell inherits functions/vars; re-inlines wait then kill-window.
(
  exec >>"$LOG" 2>&1
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) defer-close start target=$WINDOW_TARGET name='${WINDOW_NAME}' pane=${PANE:-} source=${SOURCE} sock=$sock box=$BOX_USER timeout=${TIMEOUT}s pids=${AGENT_PIDS[*]:-none}"

  deadline=$((SECONDS + TIMEOUT))

  if ((${#AGENT_PIDS[@]} > 0)); then
    while (( SECONDS < deadline )); do
      alive=0
      for pid in "${AGENT_PIDS[@]}"; do
        if pid_alive "$pid"; then
          alive=1
          break
        fi
      done
      (( alive == 0 )) && break
      type_exit_when_idle
      sleep 0.5
    done
    if (( SECONDS >= deadline )); then
      # The one line that names a lane which cleaned up but never left.
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) timeout ${TIMEOUT}s: ${AGENT_ID:-the agent} never left pane ${PANE:-?}; closing window $WINDOW_TARGET$( ((RETIRE)) && [[ -n "${AGENT_ID:-}" ]] && printf ' and retiring %s' "$AGENT_ID")"
    elif (( EXIT_TYPED_AT >= 0 )); then
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) agent PIDs gone: the typed /exit took ($((SECONDS - EXIT_TYPED_AT)) s after the last key)"
    else
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) agent PIDs gone"
    fi
  else
    # No agent binary found at schedule time — poll pane tree, then short grace
    # so /exit can complete if agents appear briefly / were already leaving.
    echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) no agent PIDs at schedule; polling pane tree"
    while (( SECONDS < deadline )); do
      remaining=""
      if [[ -n "${PANE:-}" ]]; then
        remaining="$(collect_agent_pids_for_pane "$PANE" 2>/dev/null || true)"
      fi
      [[ -z "$remaining" ]] && break
      sleep 0.5
    done
    sleep 2
  fi

  sleep 0.3

  # Re-verify ownership before the destructive call.
  if [[ -n "$GUARD_PANE" ]]; then
    if ! pane_exists "$GUARD_PANE"; then
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) pane $GUARD_PANE already gone; nothing to close"
      retire_agent
      exit 0
    fi
    now_target="$(window_row "$WINDOW_ID" | cut -d'|' -f1)"
    if valid_window_target "$now_target" && [[ "$now_target" != "$WINDOW_TARGET" ]]; then
      echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) window moved: $WINDOW_TARGET -> $now_target (still $WINDOW_ID)"
      WINDOW_TARGET="$now_target"
    fi
  fi

  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) closing window $WINDOW_TARGET"
  do_kill_window "$WINDOW_TARGET" && retire_agent
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) done"
) &
disown 2>/dev/null || true

echo "tmux-close-window: scheduled defer-close of $WINDOW_TARGET ('${WINDOW_NAME}') via ${SOURCE} (log=$LOG timeout=${TIMEOUT}s agent_pids=${AGENT_PIDS[*]:-none})"
exit 0
