#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_have (does this agent still have a lane, from the
# hub's lane table) and do_spl_lane_self_check, its 2-minute caller (spec 179
# lane-self-check.md, SPL-7331; owner HUM-10: "Whenever it doesn't have a
# lane, it should just wrap up and commit and try to stay still. Then, within
# the next 5 minutes, the orchestrator should simply Ctrl+Z it.").
# Hermetic: no process is ever signalled. The hub read (LANE_HUB_CMD), tmux
# (LANE_PANES_CMD), the desks, the busy read, the pid lookup, the sender, the
# signal (LANE_SELF_CHECK_KILL_CMD) and the clock (LANE_SELF_CHECK_NOW) are
# stubs; the processes are a fake /proc (LEASE_PROC_ROOT). Box box-a:
#   c-901 done row          -> no: WRAP-UP, frozen by SIGTSTP after 300 s
#   c-902 live row          -> yes: never touched
#   c-903 paused row        -> no paused: the pause path owns it, untouched
#   c-904 no row at all     -> unknown: untouched (a refused put)
#   c-905 done row, push RUNNING -> WRAP-UP; the freeze waits
#   c-906 done row, ignores SIGTSTP -> SIGSTOP
#   c-907 live row on box-b -> unknown: untouched
#   c-001 role seat, c-950 desk seat (desks of 2 workspaces), c-951 `# Seat brief`,
#     each with a done row -> exempt
#   c-952 done row, ONE mailbox on its workspace's desk of box-a (every plain
#     lane has it) -> no: not a desk seat (SPL-7371)
#   c-953 no row, the same one mailbox -> unknown, not exempt (SPL-7371)
#   c-960 done row, placed AFTER it (a reused id, new row not written yet)
#     -> unknown: no WRAP-UP (SPL-7695, c-645 2026-12-10)
#   c-961 done row 30 s old, placed 60 s ago -> unknown: inside the grace
#   c-962 three done rows on box-a, [older, newest, oldest], placed before
#     all -> no: the NEWEST row is the verdict (neither the first nor the last)
#   c-963 no row on box-a, a done row on box-b newer than its placement ->
#     unknown: another box's lane, no WRAP-UP (SPL-7695 R7 W1)
# Every lane's placement stamp (lifetime/brief.md mtime) is 2026-12-01, before
# its done row (2026-12-05): the real no stays a no (the control).
# RED CONTROLS: each guard is cut out of a copy of the action file (sed) and
# the case that holds it must then fail (section 9); the cut that a case does
# not notice fails this test.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SP="$T/spool"
LOG="$T/calls.log"
T0=1796515200  # 2026-12-06T00:00Z, after every fixture row
PLACED=2026-12-01T00:00:00Z
mkdir -p "$T/bin" "$T/proc"

proc() {  # PID START [STATE]: one fake /proc/<pid>/stat (a comm with a space and a paren; START is field 22, as in proc(5))
  mkdir -p "$T/proc/$1"
  printf '%s (cl aude) %s 1 %s %s 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 %s 0 0\n' "$1" "${3:-S}" "$1" "$1" "$2" >"$T/proc/$1/stat"
}
row() { jq -nc --arg a "$1" --arg b "$2" --arg s "$3" --arg l "$4" --arg u "${5:-2026-12-05T10:00:00Z}" '{agent_id: $a, agent_box: $b, state: $s, lane_state: $l, updated_at: $u, topic: "", files: []}'; }
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# fresh: every fixture back to its start (each case and each red control starts here)
fresh() {
  rm -rf "$SP" "$T/proc" "$T/ignore-tstp" "$T/hubfail"
  mkdir -p "$SP/dispatch" "$T/proc"
  printf 'LEASE_ORCH=c-001\nLEASE_MASTER=c-002\nLEASE_FLEET=main\n' >"$SP/dispatch/lease.conf"
  for id in c-901 c-902 c-903 c-904 c-905 c-906 c-907 c-001 c-950 c-952 c-953; do
    mkdir -p "$SP/$id/lifetime"; printf '# Lane brief: x\n\nTopic: none\n' >"$SP/$id/lifetime/brief.md"
    touch -d "$PLACED" "$SP/$id/lifetime/brief.md"
  done
  mkdir -p "$SP/c-951/lifetime"; printf '# Seat brief: c-951, workspace t1\n' >"$SP/c-951/lifetime/brief.md"
  for id in c-960 c-961 c-962 c-963; do mkdir -p "$SP/$id/lifetime"; printf '# Lane brief: x\n' >"$SP/$id/lifetime/brief.md"; done
  touch -d "@$(( T0 - 3600 ))" "$SP/c-960/lifetime/brief.md"
  touch -d "@$(( T0 - 60 ))" "$SP/c-961/lifetime/brief.md"
  touch -d "$PLACED" "$SP/c-962/lifetime/brief.md" "$SP/c-963/lifetime/brief.md"
  {
    row c-901 box-a "done" "done"; row c-902 box-a live live; row c-903 box-a live paused
    row c-905 box-a "done" "done"; row c-906 box-a "done" "done"; row c-907 box-b live live
    row c-001 box-a "done" "done"; row c-950 box-a "done" "done"; row c-951 box-a "done" "done"
    row c-952 box-a "done" "done"
    row c-960 box-a "done" "done" 2026-12-04T18:16:00Z
    row c-961 box-a "done" "done" "$(iso $(( T0 - 30 )))"
    row c-962 box-a "done" "done" 2026-12-02T10:00:00Z; row c-962 box-a "done" "done"; row c-962 box-a "done" "done" 2026-11-28T10:00:00Z
    row c-963 box-b "done" "done"
    row c-999 box-b live live
  } | jq -s -c '{fleet: "main", lanes: .}' >"$T/hub.json"
  printf '%s\n' c-901 c-902 c-903 c-904 c-905 c-906 c-907 c-001 c-950 c-951 >"$T/windows"
  proc 5001 111; proc 5002 112; proc 5003 113; proc 5004 114; proc 5005 115; proc 5006 116; proc 5007 117
  proc 5101 121; proc 5950 131; proc 5951 132
  echo 5006 >"$T/ignore-tstp"
  : >"$LOG"
}

cat >"$T/bin/hub" <<EOF_HUB
#!/usr/bin/env bash
echo "hub \$*" >>"$LOG"
[ -e "$T/hubfail" ] && { echo "dial tcp: connection refused" >&2; exit 1; }
cat "$T/hub.json"
EOF_HUB
cat >"$T/bin/panes" <<EOF_PANES
#!/usr/bin/env bash
sed 's/^/0 /' "$T/windows"
EOF_PANES
cat >"$T/bin/desks" <<'EOF_DESKS'
#!/usr/bin/env bash
case "$1" in c-950) printf 't1/box-a\nt2/box-a\n' ;; c-952|c-953) echo t1/box-a ;; esac
EOF_DESKS
cat >"$T/bin/busy" <<'EOF_BUSY'
#!/usr/bin/env bash
case "$1" in c-905) echo "its push is RUNNING (x/status)" ;; esac
EOF_BUSY
cat >"$T/bin/pids" <<'EOF_PIDS'
#!/usr/bin/env bash
case "$1" in c-9[0-9][0-9]) echo "5${1#c-}" | sed 's/^59/50/' ;; c-001) echo 5101 ;; esac
EOF_PIDS
cat >"$T/bin/kill" <<EOF_KILL
#!/usr/bin/env bash
echo "kill \$*" >>"$LOG"
[ "\$1" = TSTP ] && grep -qx "\$2" "$T/ignore-tstp" 2>/dev/null && exit 0
case "\$1" in TSTP|STOP) s=T ;; CONT) s=S ;; *) exit 1 ;; esac
sed -i -E "s/^(\$2 \\([^)]*\\)) [A-Z] /\\1 \$s /" "$T/proc/\$2/stat"
EOF_KILL
cat >"$T/bin/send" <<EOF_SEND
#!/usr/bin/env bash
a=(); while [ \$# -gt 0 ]; do case "\$1" in --body) printf '%s\n' "\$2" >"$T/last-body"; shift 2 ;; *) a+=("\$1"); shift ;; esac; done
echo "send \${a[*]}" >>"$LOG"
echo '{"delivery":"local","msg_id":"11111111-2222-4333-8444-555555555555"}'
EOF_SEND
chmod +x "$T/bin/"*

IN_ORC_RUN="spl-lane-map spl-lane-have spl-lane-self-check spl-paused-sigstop spl-paused-seats-free spl-archived-seats-free"
# run [VAR=value].. : the action (SNIPPET) with every stub; PROJ_PATH may be a red-control copy (MUT)
run() {
  SNIPPET="${SNIPPET:-do_spl_lane_self_check}" in_orc SPOOL_ROOT="$SP" LANE_FLEET=main LANE_BOX=box-a LANE_TENANT=t1 \
    LANE_HUB_CMD="$T/bin/hub" LANE_HUB_TRIES=1 LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" \
    PAUSED_SEATS_BUSY_CMD="$T/bin/busy" PAUSED_SIGSTOP_PIDS_CMD="$T/bin/pids" LANE_SELF_CHECK_KILL_CMD="$T/bin/kill" \
    LEASE_PROC_ROOT="$T/proc" LANE_SELF_CHECK_SEND="$T/bin/send" LANE_SELF_CHECK_STOP_WAIT=0 \
    PROJ_PATH="${MUT:-$PROJ_ROOT}" IN_ORC_RUN="$IN_ORC_RUN" "$@" 2>&1
}
have() { SNIPPET=do_spl_lane_have run AGENT_ID="$1" "${@:2}"; }
at() { run DRY_RUN=0 LANE_SELF_CHECK_NOW=$(( T0 + $1 )) "${@:2}"; }
sends() { grep '^send ' "$LOG" | sed -E 's/.*--to ([^ ]+).*/\1/' | sort | paste -sd' '; }
kills() { grep '^kill ' "$LOG" | paste -sd'|'; }
rec() { cut -f1,2,7 "$SP/$1/lifetime/lane-self-check" 2>/dev/null | tr '\t' ' '; }

# --- the guards, each a function: rc 0 = the guard holds (sections 2..8 and the red controls of 9)
g_unknown_never_no() {  # no row, another box, a hub that did not answer: never a WRAP-UP
  fresh; at 0 >/dev/null; local s; s="$(sends)"
  [[ " $s " != *" c-904 "* && " $s " != *" c-907 "* ]] || return 1
  fresh; touch "$T/hubfail"; at 0 >/dev/null; [[ -z "$(sends)" ]]
}
g_reused_id_no_wrapup() {  # c-960: placed after its only (done) row: no WRAP-UP; c-901 (placed before) still gets its own
  fresh; printf 'c-960\n' >>"$T/windows"; proc 5060 160; at 0 >/dev/null; local s; s=" $(sends) "; [[ "$s" != *" c-960 "* && "$s" == *" c-901 "* ]]
}
g_grace_no_wrapup() {  # c-961: placed 60 s ago, its done row is newer still: inside the grace, no WRAP-UP
  fresh; printf 'c-961\n' >>"$T/windows"; proc 5061 161; at 0 >/dev/null; [[ " $(sends) " != *" c-961 "* ]]
}
g_cross_box() {  # c-963: its only done row is box-b's: unknown here, no WRAP-UP; c-901 still gets its own
  fresh; printf 'c-963\n' >>"$T/windows"; proc 5063 163; at 0 >/dev/null; local s; s=" $(sends) "; [[ "$s" != *" c-963 "* && "$s" == *" c-901 "* ]]
}
g_newest_row() {  # c-962: box-a rows 12-02, 12-05, 11-28 in that order, placed 12-01: the newest (12-05) says no
  fresh; local out; out="$(have c-962)"; [[ "$out" == *"LANE c-962 no done its lane row was closed (done, 2026-12-05T10:00:00Z)"* ]]
}
g_paused_untouched() { fresh; at 0 >/dev/null; [[ " $(sends) " != *" c-903 "* && ! -e "$SP/c-903/lifetime/lane-self-check" ]]; }
g_desk_lane_noted() {  # c-952, a lane with one desk mailbox and a done row: its WRAP-UP; c-950 none (SPL-7371)
  fresh; echo c-952 >>"$T/windows"; proc 5052 152; at 0 >/dev/null; local s; s=" $(sends) "; [[ "$s" == *" c-952 "* && "$s" != *" c-950 "* ]]
}
g_exempt() { fresh; at 0 >/dev/null; local s; s=" $(sends) "; [[ "$s" != *" c-001 "* && "$s" != *" c-950 "* && "$s" != *" c-951 "* ]]; }
g_no_freeze_before() {  # 120 s and 299 s after the first no, freeze on: no signal
  fresh; at 0 >/dev/null; at 120 LANE_SELF_CHECK_FREEZE=1 >/dev/null; at 299 LANE_SELF_CHECK_FREEZE=1 >/dev/null; [[ -z "$(kills)" ]]
}
g_freeze_off() { fresh; at 0 >/dev/null; at 300 >/dev/null; at 600 >/dev/null; [[ -z "$(kills)" ]]; }
g_pid_reused() { fresh; at 0 >/dev/null; proc 5001 999; at 300 LANE_SELF_CHECK_FREEZE=1 >/dev/null; ! grep -q '^kill [A-Z]* 5001$' "$LOG"; }
g_busy_waits() { fresh; at 0 >/dev/null; at 300 LANE_SELF_CHECK_FREEZE=1 >/dev/null; ! grep -q '^kill [A-Z]* 5005$' "$LOG"; }

# 1. do_spl_lane_have: one line, exit 0 yes / 3 no / 1 unknown / 2 usage
fresh
chk_have() {  # ID RC PREFIX [VAR=value]..
  local out rc=0; out="$(have "$1" "${@:4}")" || rc=$?
  if [[ $rc -eq $2 && "$(grep '^LANE ' <<<"$out")" == "$3"* ]]; then pass "1 have $1: rc $2, '$3...'"; else fail "1 have $1: rc $rc (want $2): $out"; fi
}
chk_have c-902 0 "LANE c-902 yes live an open lane row on box-a"
chk_have c-901 3 "LANE c-901 no done its lane row was closed (done, 2026-12-05T10:00:00Z)"
chk_have c-903 3 "LANE c-903 no paused"
chk_have c-904 1 "LANE c-904 unknown - the hub holds no row for it"
chk_have c-907 1 "LANE c-907 unknown - its open row is on box box-b, not box-a"
chk_have c-001 0 "LANE c-001 yes exempt a role seat"
chk_have c-002 0 "LANE c-002 yes exempt a role seat"
chk_have c-950 0 "LANE c-950 yes exempt a desk seat"
chk_have c-952 3 "LANE c-952 no done its lane row was closed"
chk_have c-953 1 "LANE c-953 unknown - the hub holds no row for it"
chk_have c-951 0 "LANE c-951 yes exempt a standing seat"
chk_have c-960 1 "LANE c-960 unknown - its only row (done, 2026-12-04T18:16:00Z) predates its placement (2026-12-05T23:00:00Z)"
chk_have c-961 1 "LANE c-961 unknown - placed 60 s ago (lifetime/brief.md), inside the 300 s grace" LANE_SELF_CHECK_NOW=$T0
chk_have c-962 3 "LANE c-962 no done its lane row was closed (done, 2026-12-05T10:00:00Z)"
chk_have c-963 1 "LANE c-963 unknown - its only done row is on box box-b, not box-a"
touch "$T/hubfail"; chk_have c-902 1 "LANE c-902 unknown - the hub did not answer"; rm -f "$T/hubfail"
out="$(have nobody)"; rc=$?
[[ $rc -eq 2 ]] && pass "1 have: a bad AGENT_ID is a usage error (rc 2)" || fail "1 bad id: rc $rc $out"
mkdir -p "$T/nofleet"; out="$(have c-901 LANE_FLEET= SPOOL_ROOT="$T/nofleet")"; rc=$?
[[ $rc -eq 1 && "$out" == *"LANE c-901 unknown - no fleet"* ]] && pass "1 have: no fleet is unknown (rc 1)" || fail "1 no fleet: rc $rc $out"

# 2. a dry run: the plan, no note, no record, no signal
fresh; out="$(run DRY_RUN=1 LANE_SELF_CHECK_NOW=$T0)"; rc=$?
if [[ $rc -eq 0 && "$out" == *"WOULD WRAP-UP c-901 (pid 5001)"* && "$out" == *"WOULD WRAP-UP c-906 (pid 5006)"* && -z "$(sends)" && -z "$(kills)" ]] &&
   ! ls "$SP"/*/lifetime/lane-self-check >/dev/null 2>&1; then pass "2 dry run: WOULD WRAP-UP printed, nothing sent, recorded or signalled"
else fail "2 dry run (rc $rc): $out // $(cat "$LOG")"; fi

# 3. the first no: one WRAP-UP to each done lane, the pid recorded; nothing else
fresh; out="$(at 0)"; rc=$?
[[ $rc -eq 0 && "$(sends)" == "c-901 c-905 c-906" && -z "$(kills)" ]] && pass "3 first no: WRAP-UP to c-901 c-905 c-906 only, no signal" || fail "3 (rc $rc): $(sends) // $(kills) // $out"
[[ "$(rec c-901)" == "noted 5001 LANE c-901 no done its lane row was closed (done, 2026-12-05T10:00:00Z)" ]] && pass "3 record: noted, the recorded pid" || fail "3 record: $(rec c-901)"
grep -q '^send --from c-001 --to c-901 --kind note --task lane-check-c-901$' "$LOG" && grep -q '^WRAP-UP: the hub has no lane for c-906 (done its lane row' "$T/last-body" &&
  grep -q 'AGENT_ID=c-906 ./run -a do_spl_lane_have' "$T/last-body" && pass "3 the note: from the orch seat, task lane-check-<id>, WRAP-UP text with the check command" || fail "3 note: $(cat "$LOG") // $(cat "$T/last-body")"
: >"$LOG"; at 120 >/dev/null
[[ -z "$(sends)" ]] && pass "3 a second no: no second WRAP-UP" || fail "3 second: $(sends)"
g_unknown_never_no && pass "3 unknown (no row, another box's row, hub down): never a WRAP-UP" || fail "3 unknown: $(cat "$LOG")"
g_paused_untouched && pass "3 paused: the pause path owns it, untouched" || fail "3 paused: $(cat "$LOG")"
g_exempt && pass "3 exempt seats (role, desk, # Seat brief): untouched" || fail "3 exempt: $(cat "$LOG")"
g_reused_id_no_wrapup && pass "3 a reused id placed after its old done row (c-645, SPL-7695): no WRAP-UP; a real no still gets one" || fail "3 reused id: $(cat "$LOG")"
g_grace_no_wrapup && pass "3 a seat placed inside the grace: no WRAP-UP from a done row" || fail "3 grace: $(cat "$LOG")"
g_cross_box && pass "3 a done row on another box only: unknown here, no WRAP-UP" || fail "3 cross box: $(cat "$LOG")"
g_newest_row && pass "3 three done rows on this box: the newest is the verdict" || fail "3 newest row: $(have c-962)"
g_desk_lane_noted && pass "3 a lane's own desk mailbox is no desk seat: c-952 gets its WRAP-UP" || fail "3 desk lane: $(cat "$LOG")"

# 4. no freeze before 5 min; the freeze off (default) is a WOULD line, once
g_no_freeze_before && pass "4 no signal at 120 s or 299 s" || fail "4 early: $(kills)"
fresh; at 0 >/dev/null; out="$(at 300)"; out2="$(at 420)"
if g_freeze_off && [[ "$out" == *"WOULD FREEZE c-901: pid 5001"* && "$out2" != *"WOULD FREEZE c-901"* && "$(rec c-901 | cut -d' ' -f1)" == would ]]; then
  pass "4 freeze off by default: WOULD FREEZE once, no signal, record would"
else fail "4 freeze off: $out // $out2 // $(kills)"; fi

# 5. the freeze, on: SIGTSTP to the recorded pid; SIGSTOP when it does not stop; a push in flight waits
fresh; at 0 >/dev/null; : >"$LOG"; out="$(at 300 LANE_SELF_CHECK_FREEZE=1)"
[[ "$(kills)" == "kill TSTP 5001|kill TSTP 5006|kill STOP 5006" ]] && pass "5 freeze: TSTP 5001; 5006 ignores TSTP -> STOP; nothing else" || fail "5: $(kills) // $out"
[[ "$(rec c-901)" == "frozen 5001 SIGTSTP" && "$(rec c-906)" == "frozen 5006 SIGSTOP" ]] && pass "5 records: frozen, by which signal" || fail "5 rec: $(rec c-901) / $(rec c-906)"
g_busy_waits && pass "5 a push in flight: the freeze waits" || fail "5 busy: $(kills)"
fresh; at 0 >/dev/null; at 300 LANE_SELF_CHECK_FREEZE=1 >/dev/null; : >"$LOG"; at 420 LANE_SELF_CHECK_FREEZE=1 >/dev/null
[[ -z "$(kills)" && -z "$(sends)" ]] && pass "5 frozen stays frozen: no signal or note again" || fail "5 again: $(cat "$LOG")"

# 6. the lane is back: a frozen agent gets SIGCONT, its record goes
jq -c '(.lanes[] | select(.agent_id == "c-901")) |= (.state = "live" | .lane_state = "live")' "$T/hub.json" >"$T/h.tmp" && mv "$T/h.tmp" "$T/hub.json"
: >"$LOG"; out="$(at 480 LANE_SELF_CHECK_FREEZE=1)"
[[ "$(kills)" == "kill CONT 5001" && ! -e "$SP/c-901/lifetime/lane-self-check" ]] && pass "6 lane back: SIGCONT to the recorded pid, record cleared" || fail "6: $(kills) // $out"

# 7. a recorded pid that died or was reused: never signalled
g_pid_reused && pass "7 pid reused (start time differs): no signal" || fail "7: $(kills)"

# 8. bad switches refused
out="$(run DRY_RUN=0 LANE_SELF_CHECK_FREEZE=yes)"; rc=$?
[[ $rc -ne 0 && "$out" == *"LANE_SELF_CHECK_FREEZE must be 0 or 1"* ]] && pass "8 LANE_SELF_CHECK_FREEZE=yes refused" || fail "8: rc $rc $out"
out="$(run DRY_RUN=0 LANE_SELF_CHECK_FREEZE_AFTER=5)"; rc=$?
[[ $rc -ne 0 && "$out" == *"FREEZE_AFTER must be 60..3600"* ]] && pass "8 LANE_SELF_CHECK_FREEZE_AFTER=5 refused" || fail "8b: rc $rc $out"

# 9. RED CONTROLS: cut one guard from a copy of the action files; its case must fail
mutant() {  # FILE SED: MUT = a copy of the orc tree's run files with FILE edited by SED
  MUT="$T/mut"; rm -rf "$MUT"; mkdir -p "$MUT/src/bash/run"
  ln -s "$PROJ_ROOT/lib" "$MUT/lib"; ln -s "$PROJ_ROOT/src/bash/features" "$MUT/src/bash/features"
  cp "$PROJ_ROOT"/src/bash/run/*.func.sh "$MUT/src/bash/run/"
  sed -i -E "$2" "$MUT/src/bash/run/$1"
  cmp -s "$MUT/src/bash/run/$1" "$PROJ_ROOT/src/bash/run/$1" && { echo "the cut '$2' changed nothing in $1"; return 1; }
  return 0
}
red() {  # NAME GUARD FILE SED
  if ! mutant "$3" "$4" >"$T/mutant.out"; then fail "9 red $1: $(cat "$T/mutant.out")"; MUT=""; return; fi
  if "$2"; then fail "9 red $1: $2 still passes with the guard cut ($4)"; else pass "9 red $1: $2 fails with the guard cut"; fi
  MUT=""
}
red no-row-is-unknown g_unknown_never_no spl-lane-have.func.sh 's/(holds no row for it.*); return 1$/\1; return 3/'
red placed-after-row g_reused_id_no_wrapup spl-lane-have.func.sh 's/\(\( placed > c \)\) \|\| return 1/return 1/'
red place-grace g_grace_no_wrapup spl-lane-have.func.sh 's/if \(\( now - placed < grace \)\)/if false/'
red newest-row g_newest_row spl-lane-have.func.sh 's/\| sort_by\(\.updated_at \/\/ ""\) //'
red done-this-box g_cross_box spl-lane-have.func.sh 's/ and \.agent_box == \$b\)\]$/)]/'
red paused-skipped g_paused_untouched spl-lane-self-check.func.sh 's/if \[\[ "\$st" == paused \]\]/if false/'
red exempt-seats g_exempt spl-lane-have.func.sh 's/if why="\$\(spl_lane_have_exempt "\$root" "\$id"\)"/if false/'
red desk-seat-is-wide g_desk_lane_noted spl-lane-have.func.sh 's/if spl_archived_seat_workspace_wide "\$\(spl_archived_seat_desks "\$id" 2>\/dev\/null\)"/if [[ -n "$(spl_archived_seat_desks "$id" 2>\/dev\/null | sed -n 1p)" ]]/'
red wait-5-min g_no_freeze_before spl-lane-self-check.func.sh 's/if \(\( now - first < /if (( 0 \&\& now - first < /'
red freeze-off g_freeze_off spl-lane-self-check.func.sh 's/ \|\| \[\[ "\$\{LANE_SELF_CHECK_FREEZE:-0\}" != 1 \]\]//'
red pid-start-time g_pid_reused spl-lane-self-check.func.sh 's/\[\[ "\$\(spl_paused_proc_field "\$pid" 20\)" != "\$st" \]\]/false/'
red busy-waits g_busy_waits spl-lane-self-check.func.sh 's/if declare -F spl_paused_seat_busy/if false \&\& declare -F spl_paused_seat_busy/'

# 10. the box cron run freezes by default (owner's go d76783b9, SPL-7339);
# LANE_SELF_CHECK_FREEZE=0 in its environment is the kill switch. The cron
# script runs a copy of itself against a stub ./run that records what it got.
cron_tree() {  # SED: CRON = a fake orc tree holding the cron script (edited by SED, if given) and a stub ./run
  CRON="$T/cron-orc"; rm -rf "$CRON"; mkdir -p "$CRON/src/bash/scripts"
  cp "$PROJ_ROOT/src/bash/scripts/lane-self-check-cron.sh" "$CRON/src/bash/scripts/"
  [[ -n "${1:-}" ]] && sed -i -E "$1" "$CRON/src/bash/scripts/lane-self-check-cron.sh"
  printf '#!/usr/bin/env bash\necho "freeze=${LANE_SELF_CHECK_FREEZE-unset} dry=${DRY_RUN-unset} action=$2" >>"%s"\n' "$T/cron-run.log" >"$CRON/run"
  chmod +x "$CRON/run"
}
cron_freeze() {  # [ENV...]: the FREEZE value the cron script passed to the action
  : >"$T/cron-run.log"
  env -u LANE_SELF_CHECK_FREEZE -u LANE_SELF_CHECK_DRY_RUN LANE_SELF_CHECK_ALLOW_WORKTREE=1 \
    LANE_SELF_CHECK_LOCK="$T/cron.lock" SPOOL_ROOT="$SP" "$@" \
    bash "$CRON/src/bash/scripts/lane-self-check-cron.sh" >/dev/null 2>&1
  sed -n 's/^freeze=\([^ ]*\) dry=0 action=do_spl_lane_self_check$/\1/p' "$T/cron-run.log"
}
g_cron_freeze_on() { [[ "$(cron_freeze)" == 1 ]]; }
cron_tree
g_cron_freeze_on && pass "10 cron run, no env: LANE_SELF_CHECK_FREEZE=1 to the action" || fail "10: got '$(cron_freeze)'"
v="$(cron_freeze LANE_SELF_CHECK_FREEZE=0)"
[[ "$v" == 0 ]] && pass "10 cron run, LANE_SELF_CHECK_FREEZE=0: the kill switch passes 0" || fail "10b: got '$v'"
cron_tree 's/LANE_SELF_CHECK_FREEZE:-1/LANE_SELF_CHECK_FREEZE:-0/'
if cmp -s "$CRON/src/bash/scripts/lane-self-check-cron.sh" "$PROJ_ROOT/src/bash/scripts/lane-self-check-cron.sh"; then
  fail "10 red cron-freeze-on: the cut changed nothing"
elif g_cron_freeze_on; then fail "10 red cron-freeze-on: still passes with the pre-go default 0"
else pass "10 red cron-freeze-on: g_cron_freeze_on fails with the pre-go default 0"; fi

echo "spl-lane-self-check.tst.sh: $fails failure(s)"
exit $(( fails > 0 ))
