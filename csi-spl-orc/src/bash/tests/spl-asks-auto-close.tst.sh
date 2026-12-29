#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_asks_auto_close (SPL-9996, spec 157 row B9): a result of the
# asked seat closes the ask, everything else leaves it open. Each case is a book
# of open asks (the hub stub) and the outboxes of this box's seats.
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
export SPOOL_TEST=1 SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/box.env" SPOOL_DESK_BOX=boxa T PROJ_PATH="$PROJ_ROOT" \
  ASKS_FLEET=main ASKS_HUB_CMD="$T/hub" ASKS_HOLDER=c-001@boxa ASKS_HUB_BACKOFF=0 ASKS_AUTO_CLOSE_CNF="$T/cnf.yaml"
A=99960001-0000-4000-8000-000000000001 B=99960002-0000-4000-8000-000000000002
cat >"$T/hub" <<'STUB'
#!/usr/bin/env bash
[ "${HUB_DOWN:-0}" = 0 ] || { echo refused >&2; exit 1; }
[ "$2" = list ] && exec cat "$T/book"
while [ $# -gt 0 ]; do case "$1" in --id) id="$2" ;; --by) by="$2" ;; --reason) why="$2" ;; esac; shift; done
echo "${id:0:8} $by $why" >>"$T/closed"
jq -c --arg i "$id" '(.asks[] | select(.ask_id == $i) | .state) = "done"' "$T/book" >"$T/b2" && mv "$T/b2" "$T/book"
STUB
chmod +x "$T/hub"
ask() {  # ID [JQ-EDIT]: one more ask in the book
  jq -c --arg i "$1" ".asks += [{ask_id: \$i, role: \"orch\", kind: \"task\", from: \"c-009@boxb\", topic: \"t-1\", summary: \"may I land\",
    state: \"open\", raised_n: 0, age_s: 60, quiet_s: 60, created_at: \"2026-12-29T08:00:00Z\", updated_at: \"2026-12-29T08:00:00Z\"} | ${2:-.}]" \
    "$T/book" >"$T/b2" && mv "$T/b2" "$T/book"
}
msg() {  # SEAT KIND BODY [TO] [TS]: one more sent message, id msg-<n>
  local d="$SPOOL_ROOT/$1/outbox"; m=$((m + 1)); mkdir -p "$d"
  jq -nc --arg i "msg-$m" --arg f "$1" --arg k "$2" --arg b "$3" --arg to "${4:-c-009@boxb}" --arg ts "${5:-2026-12-29T09:00:00Z}" \
    '{v: 1, msg_id: $i, task_id: "t-1", ts: $ts, from: $f, to: $to, kind: $k, body: $b, files: []}' >"$d/$m.json"
}
new() { rm -rf "$SPOOL_ROOT" "$T/closed"; mkdir -p "$SPOOL_ROOT/c-001/outbox"; echo '{"asks":[]}' >"$T/book"; echo 'env: {box: {asks_auto_close: {enabled: true}}}' >"$T/cnf.yaml"; m=0; }
check() {  # WHAT WANT-CLOSED [WANT-IN-LOG] [WANT-RC]
  local got rc=0
  DRY_RUN="${DRY:-0}" bash -c 'do_log() { echo "$*"; }
    spl_dry_run() { [[ "${DRY_RUN:-1}" == 1 ]]; }
    for f in spl-lane-map spl-asks-open spl-ask-ack spl-ask-close spl-asks-tick spl-asks-auto-close; do source "$PROJ_PATH/src/bash/run/$f.func.sh"; done
    do_spl_asks_auto_close' >"$T/out" 2>&1 || rc=$?
  got="$(cat "$T/closed" 2>/dev/null)"
  if [[ "$got" == "$2" && "$rc" == "${4:-0}" ]] && grep -qF -- "${3:-asks-auto-close:}" "$T/out"; then echo "PASS: $1"
  else echo "FAIL: $1: closed '$got' want '$2', rc $rc: $(cat "$T/out")"; fails=$((fails + 1)); fi
}
by() { echo "${1:0:8} ${3:-c-001@boxa} answered by result $2"; }

new; ask $A; msg c-001 result 'Yes, land it.'; check "a result of the asked seat closes the ask with the message id" "$(by $A msg-1)"
check "a second run closes nothing twice" "$(by $A msg-1)" "0 ask(s) of seats on boxa"
new; ask $A; msg c-001 note 'Yes, land it.'; check "a note leaves it open" "" "0 closed"
for b in '**In progress**: reading it' 'c-001@boxa re 1234: Taken, more at 10Z'; do
  new; ask $A; msg c-001 result "$b"; check "no answer yet: $b" "" "is no answer yet"
done
new; ask $A; msg c-001 result 'Which branch? Then I land it.'; check "a result that asks back leaves it open" "" "asks something back"
new; ask $A '.state = "acked" | .acked_by = "c-002@boxa"'; mkdir -p "$SPOOL_ROOT/c-002/outbox"; msg c-001 result 'Land it.'
check "another agent's result leaves an acked ask open" "" "0 closed"
msg c-002 result 'Land it.'; check "the acker's result closes it" "$(by $A msg-2 c-002@boxa)"
new; ask $A; msg c-001 result $'from_agent: c-044@boxa\nDone.'; check "a result relayed for another agent leaves it open" "" "0 closed"
new; ask $A; msg c-001 result 'Land it.' c-008; check "a result to somebody else leaves it open" "" "0 closed"
new; ask $A; msg c-001 result 'Land it.' c-009 2026-12-29T07:00:00Z; check "a result from before the ask leaves it open" "" "0 closed"
for q in '.state = "queued"' '.state = "acked" | .acked_by = "c-001@boxa" | .placement = "claude:x"' '.summary = "QUEUE claude:x"'; do
  new; ask $A "$q"; msg c-001 result 'Placed.'; check "a queue row stays: $q" "" "0 ask(s) of seats on boxa"
done
new; ask $A; ask $B; msg c-001 result 'Land it.'; check "two asks on one task, none named: both stay" "" "names none of the asks"
msg c-001 result "re ${B:0:8}: land it."; check "two asks on one task: the named one is closed" "$(by $B msg-2)"
new; ask $A; msg c-001 result 'Land it.'; HUB_DOWN=1 check "no hub: nothing closed, and it says so" "" "no hub book" 1
DRY=1 check "a dry run closes nothing" "" "would be closed: answered by result msg-1"
echo '{broken t-1' >"$SPOOL_ROOT/c-001/outbox/0.json"; check "an unreadable file is named, the rest still counts" "$(by $A msg-1)" "cannot read" 1
new; ask $A; msg c-001 result 'Land it.'; echo 'env: {box: {asks_auto_close: {enabled: false}}}' >"$T/cnf.yaml"; check "off in the cnf: nothing done" "" "off in the cnf"
echo 'env: {}' >"$T/cnf.yaml"; check "no switch in the cnf is refused" "" "must be true or false" 1
echo "$fails failed"
exit $((fails > 0))
