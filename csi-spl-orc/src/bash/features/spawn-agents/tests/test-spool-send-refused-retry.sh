#!/usr/bin/env bash
# test-spool-send-refused-retry.sh (SPL-9410): a ring spool-send.sh had to
# refuse (rc 6, the input box holds text) is offered again by the retry daemon
# the sidecar already uses (specs/028 contracts/poke-line.md section 3).
#   1. the box empties, the message is unread: rung, exactly once
#   2. archived, revoked or shown by the agent's hook meanwhile: never rung
#   3. already typed (a poke row with rc 0): never rung again
#   4. --poke-only, SPOOL_POKE=0 and .no-poke queue nothing
#   5. a box busy past SPOOL_POKE_MAX_AGE: the ring is dropped, the file stays
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_HERE/../../../tests/wait-event.inc.sh"
t_sandbox
SS="$T_SCRIPTS/spool-send.sh"
t_spool_bin || { nok "cannot build spool"; t_done; exit 1; }
t_tmux
export SPOOL_SHOW=0 SPOOL_POKE_RETRY_EVERY=0.2 SPOOL_POKE_GAP=0

shows() { [[ "$(tmux -S "$SPOOL_TMUX_SOCKET" capture-pane -p -t "$1")" == *"$2"* ]]; }
busy() {  # ID: a live pane whose input box holds typed text -> PANE, TTY
  mkdir -p "$SPOOL_ROOT/$1/inbox"
  PANE="$(t_window "$1" 'exec cat')"
  printf '%s\tclaude\t%s\t/x\t20260101T000000Z\n' "$1" "$PANE" >>"$SPOOL_ROOT/registry.tsv"
  TTY="$(tmux -S "$SPOOL_TMUX_SOCKET" display-message -p -t "$PANE" '#{pane_tty}')"
  printf 'welcome\r\n\xe2\x9d\xaf half typed\r' >"$TTY"
  wait_event 5 shows "$PANE" 'half typed' || nok "$1: the pane never showed the typed text"
}
empty_box() { printf '\r\n\xe2\x9d\xaf \r' >"$TTY"; }
send() {  # ID BODY -> OUT RC MID
  OUT="$(bash "$SS" --from CLE-90 --to "$1" --kind note --body "$2")"; RC=$?
  MID="$(printf '%s' "$OUT" | sed -n 's/.*"msg_id" *: *"\([^"]*\)".*/\1/p')"
}
queued() { find "$SPOOL_ROOT/$1/.pokes" -name '*.poke' 2>/dev/null | wc -l; }
drained() { [ "$(queued "$1")" = 0 ]; }
ledger() { printf '%s/%s/lifetime/poke-ledger.tsv' "$SPOOL_ROOT" "$1"; }
rung() { awk -F'\t' -v m="$2" '$1 == "poke" && $4 == m && $7 == 0 {n++} END {print n + 0}' "$(ledger "$1")"; }
was_rung() { [ "$(rung "$1" "$2")" != 0 ]; }
offered() { awk -F'\t' -v m="$2" '$1 == "poke" && $4 == m && $8 == "retry" {f = 1} END {exit !f}' "$(ledger "$1")"; }
daemon_gone() {
  local p; p="$(cat "$SPOOL_ROOT/$1/.pokes/retry.pid" 2>/dev/null)"
  [ -z "$p" ] || pid_gone "$p"
}

# ---- 1. the box empties a moment later, the file is still unread ----------
busy CLE-91
send CLE-91 'rung once the box is empty'
eq "1. a box with text still refuses, exit 6" 6 "$RC"
has "1. ...and the line says it is queued" "poke: queued for CLE-91" "$OUT"
wait_event 10 offered CLE-91 "$MID" || nok "1. the daemon never offered the line"
check "1. offered to a busy box: the typed text is untouched" shows "$PANE" 'half typed'
eq "1. ...and nothing was rung over it" 0 "$(rung CLE-91 "$MID")"
empty_box
wait_event 10 was_rung CLE-91 "$MID"
eq "1. the empty box is rung" 1 "$(rung CLE-91 "$MID")"
check "1. ...with the message" shows "$PANE" 'rung once the box is empty'
wait_event 10 daemon_gone CLE-91 || nok "1. the drained daemon still runs"
eq "1. ...exactly once, and the queue is empty" "1 0" "$(rung CLE-91 "$MID") $(queued CLE-91)"

# ---- 2 + 3. read, revoked or typed meanwhile ------------------------------
# The entry goes while the box is still busy; then the box empties, and the
# ended daemon is what makes "never rung" final.
not_rung() {  # ID WHAT CMD...: CMD handles the message MID of ID
  local id="$1" what="$2" base="${4:-0}"; shift 2
  busy "$id"
  send "$id" "handled: $what"
  eq "2. $what: refused first, exit 6" 6 "$RC"
  eq "2. $what: queued" 1 "$(queued "$id")"
  "$1" "$id"
  wait_event 10 drained "$id" || nok "2. $what: the entry stayed queued"
  empty_box
  wait_event 10 daemon_gone "$id" || nok "2. $what: the daemon still runs"
  eq "2. $what: not rung" "$base" "$(rung "$id" "$MID")"
}
in_box() { printf '%s' "$SPOOL_ROOT/$1/inbox/"*"-${MID:0:8}.json"; }
archive_it() { mkdir -p "$SPOOL_ROOT/$1/archive"; mv "$(in_box "$1")" "$SPOOL_ROOT/$1/archive/"; }
revoke_it() { mkdir -p "$SPOOL_ROOT/$1/inbox/revoked"; mv "$(in_box "$1")" "$SPOOL_ROOT/$1/inbox/revoked/"; }
hook_shows_it() { printf 'surfaced\t1\t%s\t%s\t1\t-\t-\tPreToolUse\t-\n' "$1" "$MID" >>"$(ledger "$1")"; }
typed_already() { printf 'poke\t1\t%s\t%s\t1\t1\t0\tretry\t-\n' "$1" "$MID" >>"$(ledger "$1")"; }
not_rung CLE-92 "archived meanwhile" archive_it
not_rung CLE-93 "revoked meanwhile" revoke_it
not_rung CLE-94 "shown by the hook meanwhile" hook_shows_it
check "2. ...its file still waits in the inbox" test -s "$(in_box CLE-94)"
not_rung CLE-95 "typed already" typed_already 1

# ---- 4. what is never queued ----------------------------------------------
busy CLE-96
bash "$SS" --poke-only --to CLE-96 --from CLE-90 >/dev/null
eq "4. --poke-only: refused, exit 6" 6 "$?"
eq "4. ...it names no message, so nothing is queued" 0 "$(queued CLE-96)"
SPOOL_POKE=0 send CLE-96 'the sender has poking off'
eq "4. SPOOL_POKE=0: nothing queued" "6 0" "$RC $(queued CLE-96)"
: >"$SPOOL_ROOT/CLE-96/.no-poke"
send CLE-96 'the seat wants a quiet prompt'
eq "4. .no-poke: nothing queued" "6 0" "$RC $(queued CLE-96)"

# ---- 5. a box that stays busy past the limit ------------------------------
busy CLE-97
export SPOOL_POKE_MAX_AGE=1
send CLE-97 'the box stays busy'
wait_event 15 drained CLE-97 || nok "5. the entry outlived SPOOL_POKE_MAX_AGE"
wait_event 10 daemon_gone CLE-97 || nok "5. the daemon still runs"
eq "5. past the limit the ring is dropped" 0 "$(rung CLE-97 "$MID")"
check "5. ...the message is still in the inbox" test -s "$(in_box CLE-97)"
check "5. ...and the typed text is untouched" shows "$PANE" 'half typed'

t_done
