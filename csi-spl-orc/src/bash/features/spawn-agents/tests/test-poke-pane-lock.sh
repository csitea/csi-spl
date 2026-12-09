#!/usr/bin/env bash
# test-poke-pane-lock.sh (SPL-7370) — two pokes ringing ONE pane at the same
# time never interleave their keystrokes, and a poke that cannot take the
# pane's lock types nothing.
#
# 2026-12-05 (c-365; g-223 on 2026-11-15, n=2): the desk sidecar's
# post poke and a local spool-send poke both saw an empty composer, then
# dribbled their send-keys -l characters into it together. The garbled line
# sat there as unsent text, so every later poke was REFUSED until the
# watchdog took over. spool_notify_ring_locked holds one flock per pane
# across the composer check, the typing and the Enter.
#
# A stub tmux records every send-keys call. Its `send-keys -l` is the race
# made certain: it waits (a fixture, capped at 1 s) for the OTHER poker's
# `send-keys -l` before it returns. Without the lock both reach it and the
# record interleaves; with the lock the second poker is still on flock.
#   1. two concurrent pokes: each line's send-keys -l and its Enter are
#      contiguous in the record, and both pokes rang (rc 0)
#   2. the pane's lock held by another process past SPOOL_NOTIFY_LOCK_WAIT:
#      rc 6, a HELD line, and no keystroke at all
#   3. a desk sidecar (SPOOL_ROOT = its desk spool, SPOOL_FLEET_ROOT = the
#      box's spool root) racing a local spool-send (SPOOL_ROOT = the box's
#      spool root): one lock file, under the fleet root, and no interleave
#      (R7 a-220 W1: the lock came from SPOOL_ROOT, two files, interleaved)
#   4. a lock dir and file made under umask 077 are still group rw, so
#      another poker user can open them without a default ACL (R7 N1)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
t_sandbox
. "$T_FEAT/lib/spool-env.inc.sh"
. "$T_FEAT/lib/spool-notify.inc.sh"
SPOOL_ENV_NO_BINS=1 spool_env_resolve

LOG="$T_TMP/keys.log"; : >"$LOG"
STUB="$T_TMP/tmux-stub"
cat >"$STUB" <<'STUB'
#!/usr/bin/env bash
# The fake pane %77: an idle Claude composer on the alternate screen.
case "$1" in
  capture-pane)    printf '❯ \n' ;;
  display-message) echo 1 ;;
  send-keys)
    if [ "${4:-}" = -l ]; then
      echo "$POKER -l" >>"$LOG"
      peer=A; [ "$POKER" = A ] && peer=B
      for _ in $(seq 10); do grep -qx "$peer -l" "$LOG" && break; sleep 0.1; done
    else
      echo "$POKER ${4:-}" >>"$LOG"
    fi ;;
esac
exit 0
STUB
chmod +x "$STUB"
export LOG
# The pane lookup and the tmux argv point at the stub; everything from the
# pane on (pick the line, the lock, the composer check, the typing) is real.
# shellcheck disable=SC2034  # SPOOL_TM / SPOOL_PANE_* are read by the sourced lib
spool_tmux_argv() { SPOOL_TM=("$STUB"); }
# shellcheck disable=SC2034
spool_pane_of_var() { printf -v "$1" '%s' '%77'; SPOOL_PANE_TTY=""; SPOOL_PANE_CMD=claude; }
spool_notify_pane_dead() { return 1; }
mkdir -p "$SPOOL_ROOT/c-900/inbox"
export SPOOL_NOTIFY_ENTER_DELAY=0

poke() {  # POKER
  POKER="$1" spool_notify_poke c-900 ": 'SPOOL c-900: note from c-00$1 msg 0000000$1'" "" "c-001" \
    >"$T_TMP/out.$1" 2>&1
  echo "$?" >"$T_TMP/rc.$1"
}

# --- 1 ------------------------------------------------------------------------------
poke A & pa=$!
poke B & pb=$!
wait_event 15 pid_gone "$pa"; wait_event 15 pid_gone "$pb"
wait "$pa" "$pb" 2>/dev/null
eq "1. poker A rang (rc 0)" 0 "$(cat "$T_TMP/rc.A" 2>/dev/null)"
eq "1. poker B rang (rc 0)" 0 "$(cat "$T_TMP/rc.B" 2>/dev/null)"
seq_got="$(tr '\n' ' ' <"$LOG")"
case "$seq_got" in
  "A -l A Enter B -l B Enter "|"B -l B Enter A -l A Enter ") ok "1. each line's send-keys -l + Enter are contiguous ($seq_got)" ;;
  *) nok "1. each line's send-keys -l + Enter are contiguous (got: $seq_got)" ;;
esac

# --- 2 ------------------------------------------------------------------------------
: >"$LOG"
lock=""; spool_notify_pane_lock_var lock '%77'
( flock 9; : >"$T_TMP/held"; wait_event 30 test -e "$T_TMP/release" ) 9>>"$lock" &
ph=$!
wait_event 10 test -e "$T_TMP/held"
SPOOL_NOTIFY_LOCK_WAIT=1 poke A
eq "2. a poke past the lock's wait returns 6 (queued, not dropped)" 6 "$(cat "$T_TMP/rc.A")"
has "2. ... and says it HELD" "poke: HELD - c-900 pane %77: another poke held its lock past 1s" "$(cat "$T_TMP/out.A")"
eq "2. ... and typed nothing into the pane" "" "$(cat "$LOG")"
: >"$T_TMP/release"
wait_event 10 pid_gone "$ph"

# --- 3 ------------------------------------------------------------------------------
: >"$LOG"
FLEET="$T_TMP/fleet"; DESK="$T_TMP/desk/spool"
mkdir -p "$FLEET/c-900/inbox" "$DESK/c-900/inbox"
( SPOOL_ROOT="$DESK" SPOOL_FLEET_ROOT="$FLEET" poke A ) & pa=$!
( SPOOL_ROOT="$FLEET"; unset SPOOL_FLEET_ROOT; poke B ) & pb=$!
wait_event 15 pid_gone "$pa"; wait_event 15 pid_gone "$pb"
wait "$pa" "$pb" 2>/dev/null
eq "3. the sidecar poker rang (rc 0)" 0 "$(cat "$T_TMP/rc.A" 2>/dev/null)"
eq "3. the local poker rang (rc 0)" 0 "$(cat "$T_TMP/rc.B" 2>/dev/null)"
seq_got="$(tr '\n' ' ' <"$LOG")"
case "$seq_got" in
  "A -l A Enter B -l B Enter "|"B -l B Enter A -l A Enter ") ok "3. sidecar + local: each -l + Enter contiguous ($seq_got)" ;;
  *) nok "3. sidecar + local: each -l + Enter contiguous (got: $seq_got)" ;;
esac
eq "3. ... one lock file, under the fleet root" "$FLEET/.poke-lock/pane-_77.lock" \
  "$(find "$FLEET" "$DESK" -name 'pane-_77.lock' 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"

# --- 4 ------------------------------------------------------------------------------
R4="$T_TMP/r4"; mkdir -p "$R4"
( umask 077; SPOOL_ROOT="$R4"; unset SPOOL_FLEET_ROOT
  spool_notify_ring_locked c-900 '%88' "x" >/dev/null 2>&1 )
eq "4. a lock dir made under umask 077 is group rwx, others none" 770 "$(stat -c %a "$R4/.poke-lock" 2>/dev/null)"
eq "4. a lock file made under umask 077 is group rw, others none" 660 "$(stat -c %a "$R4/.poke-lock/pane-_88.lock" 2>/dev/null)"

t_done
