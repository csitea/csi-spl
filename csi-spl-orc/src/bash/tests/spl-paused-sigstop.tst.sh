#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_paused_sigstop, the Pause click's SIGSTOP (spec 179 3.3.2
# step 0, SPL-7186; owner HUM-10: "it did not pause the agent", "could not we
# do a simple Ctrl + Z send to the process"), its SIGCONT by the B5 drain of
# do_spl_paused_seats_free, and its SIGCONT on Resume.
# Hermetic: no process is ever signalled. The hub read (LANE_HUB_CMD), the
# tmux read (LANE_PANES_CMD), the desks, the busy read, the agent pid lookup
# (PAUSED_SIGSTOP_PIDS_CMD) and the signal itself (PAUSED_SIGSTOP_KILL_CMD)
# are stubs that log; the process tree is a fake /proc (LEASE_PROC_ROOT).
# Topic P is paused 10 min ago by HUM-10.
#   c-901 bound to P, idle   -> its CLI group 5001 and its tool command's
#                               group 5003 stopped; never 6001 (not its child)
#   c-902 bound to P, push RUNNING -> only its CLI group 5101 (5102 runs on)
#   c-903 bound to another topic, c-001 role seat -> never stopped
#   then: a second pass stops nothing again; the minute action continues
#   c-901 before its close and c-902 before its PAUSED note (drain); the
#   watcher never stops them again for this pause; c-904 stopped, then its
#   topic resumed -> continued (resume); c-905 stopped, its pid gone -> no
#   signal, record `gone` (the restart path takes it).
# R7 a-343 (FAIL on a810a72af6): c-902 has a linked worktree with an
# unpushed commit while its push RUNS -> still only its CLI group (W1);
# c-907 whose PAUSED note is out and c-906 that the minute run released
# first are never stopped (W2); a failed SIGCONT of c-904's own group keeps
# it `stopped` and the next pass continues it (W3).
# SPL-7529: c-908 bound to P, its CLI 5801 a child of `su --pty` 5800 ->
# never stopped (su undoes the stop and leaves its terminal cooked), record
# `skipped`; a second pass logs nothing new; the drain continues nothing;
# a `su` without --pty above c-909's CLI does not count (it is stopped).
# RED CONTROL: the same file run on origin/master (no do_spl_paused_sigstop,
# no drain hook) fails; on a810a72af6 it fails 1b (W1), 7, 7b (W2) and 4b (W3);
# output in the commit bodies.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SP="$T/spool"
LOG="$T/calls.log"
P="bbbbbbbb-0000-4000-8000-000000000001"
Q="cccccccc-0000-4000-8000-000000000002"
AT="$(date -u -d '-10 min' +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "$SP" "$T/bin" "$T/proc"
: >"$LOG"
echo "$P" >"$T/paused"

brief() { mkdir -p "$SP/$1/lifetime"; printf '%s\n' "$2" >"$SP/$1/lifetime/brief.md"; touch -d '-1 day' "$SP/$1/lifetime/brief.md"; }
proc() {  # PID PPID PGID START: one fake /proc/<pid>/stat (a comm with a space and a paren)
  mkdir -p "$T/proc/$1"
  printf '%s (cl aude) S %s %s %s 0 -1 0 0 0 0 0 0 0 0 20 0 1 0 %s 0 0\n' "$1" "$2" "$3" "$3" "$4" >"$T/proc/$1/stat"
}
for id in c-901 c-902 c-904 c-905 c-906 c-907 c-908 c-909; do brief "$id" $'# Lane\n\nAsk-Topic: '"$P"; done
brief c-903 $'# Lane\n\nAsk-Topic: '"$Q"
brief c-001 $'# Orchestrator\n\nAsk-Topic: '"$P"
# c-902: a linked worktree named for it, one commit not on any remote (R7 W1)
git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/repo" 2>/dev/null
gr() { git -C "$1" -c user.name=t -c user.email=t@example.com "${@:2}"; }
gr "$T/repo" commit -q --allow-empty -m base && gr "$T/repo" push -q origin HEAD:master
gr "$T/repo" worktree add -q -b c-902-br "$T/wt/c-902" master && gr "$T/wt/c-902" commit -q --allow-empty -m pushing
{
  for id in c-901 c-903 c-001 c-904 c-905 c-906 c-907 c-908 c-909; do printf '%s\tclaude\t%%1\t/opt\t20261130T000000Z\n' "$id"; done
  printf 'c-902\tclaude\t%%1\t%s\t20261130T000000Z\n' "$T/wt/c-902"
} >"$SP/registry.tsv"
proc 5001 1 5001 111; proc 5002 5001 5001 112; proc 5003 5001 5003 113; proc 5004 5003 5003 114
proc 6001 1 6001 115
proc 5101 1 5101 121; proc 5102 5101 5102 122
cmdline() { mkdir -p "$T/proc/$1"; printf '%s\0' "${@:2}" >"$T/proc/$1/cmdline"; }
proc 5799 1 5799 170; cmdline 5799 sudo su --pty - agent -c cli
proc 5800 5799 5800 171; cmdline 5800 /usr/bin/su --pty - agent -c cli
proc 5801 5800 5801 172; proc 5802 5801 5801 173
proc 5900 1 5900 180; cmdline 5900 su - agent -c cli; proc 5901 5900 5901 181
proc 5201 1 5201 131; proc 5301 1 5301 141; proc 5601 1 5601 151; proc 5701 1 5701 161
printf '%s\n' c-901 c-902 c-903 c-001 >"$T/lanes"
awk '{ print $1 }' "$T/lanes" >"$T/windows"
echo c-904 >>"$T/windows"; echo c-905 >>"$T/windows"

cat >"$T/bin/hub" <<EOF_HUB
#!/usr/bin/env bash
echo "hub \$*" >>"$LOG"
p="\$(cat "$T/paused")" t=""
while [ \$# -gt 0 ]; do [ "\$1" = --topic ] && t="\$2"; shift; done
if [ -n "\$t" ]; then
  if [ -n "\$p" ] && [ "\$p" = "\$t" ]; then jq -nc --arg t "\$p" --arg at "$AT" '{fleet: "main", lanes: [], topic: \$t, topic_paused_at: \$at, topic_paused_by: "HUM-10"}'
  else jq -nc --arg t "\$t" '{fleet: "main", lanes: [], topic: \$t}'; fi
  exit 0
fi
[ -n "\$p" ] || { echo '{"fleet": "main", "lanes": []}'; exit 0; }
jq -R -s -c --arg t "\$p" --arg at "$AT" '{fleet: "main", lanes: [split("\n")[] | select(length > 0)
  | {agent_id: ., agent_box: "box-a", topic: \$t, state: "live", branch: "", issue_key: "", topic_paused_at: \$at,
     topic_paused_by: "HUM-10", issue_held: false}]}' "$T/lanes"
EOF_HUB
cat >"$T/bin/panes" <<EOF_PANES
#!/usr/bin/env bash
sed 's/^/0 /' "$T/windows"
EOF_PANES
cat >"$T/bin/desks" <<'EOF_DESKS'
#!/usr/bin/env bash
:
EOF_DESKS
cat >"$T/bin/busy" <<'EOF_BUSY'
#!/usr/bin/env bash
case "$1" in c-902) echo "its push is RUNNING (x/status)" ;; esac
EOF_BUSY
cat >"$T/bin/pids" <<'EOF_PIDS'
#!/usr/bin/env bash
case "$1" in c-901) echo 5001 ;; c-902) echo 5101 ;; c-904) echo 5201 ;; c-905) echo 5301 ;; c-906) echo 5601 ;; c-907) echo 5701 ;; c-908) echo 5801 ;; c-909) echo 5901 ;; c-903) echo 5401 ;; c-001) echo 5501 ;; esac
EOF_PIDS
cat >"$T/bin/kill" <<EOF_KILL
#!/usr/bin/env bash
if grep -qx "\$1 \$2" "$T/killfail" 2>/dev/null; then echo "killfail \$*" >>"$LOG"; exit 1; fi
echo "kill \$*" >>"$LOG"
EOF_KILL
cat >"$T/bin/close" <<EOF_CLOSE
#!/usr/bin/env bash
echo "close \$*" >>"$LOG"
grep -vx "\$2" "$T/windows" >"$T/w.tmp"; mv "$T/w.tmp" "$T/windows"
awk -v i="\$2" '\$1 != i' "$T/lanes" >"$T/l.tmp"; mv "$T/l.tmp" "$T/lanes"
EOF_CLOSE
cat >"$T/bin/run" <<EOF_RUN
#!/usr/bin/env bash
echo "run \$2 \${AGENT_ID:-\${ID:-}}" >>"$LOG"
EOF_RUN
cat >"$T/bin/send" <<EOF_SEND
#!/usr/bin/env bash
a=(); while [ \$# -gt 0 ]; do case "\$1" in --body) shift 2 ;; *) a+=("\$1"); shift ;; esac; done
echo "send \${a[*]}" >>"$LOG"
echo '{"delivery":"local","msg_id":"11111111-2222-4333-8444-555555555555"}'
EOF_SEND
chmod +x "$T/bin/"*

run() {
  SNIPPET="${SNIPPET:-do_spl_paused_sigstop}" in_orc SPOOL_ROOT="$SP" LANE_FLEET=main LANE_BOX=box-a LANE_TENANT=t1 \
    LANE_HUB_CMD="$T/bin/hub" LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" \
    PAUSED_SEATS_BUSY_CMD="$T/bin/busy" PAUSED_SIGSTOP_PIDS_CMD="$T/bin/pids" PAUSED_SIGSTOP_KILL_CMD="$T/bin/kill" \
    LEASE_PROC_ROOT="$T/proc" PAUSED_SEATS_STATE_DIR="$T/state" PAUSED_SEATS_CLOSE_CMD="$T/bin/close" \
    PAUSED_SEATS_RUN="$T/bin/run" PAUSED_SEATS_SEND="$T/bin/send" PAUSED_SEATS_FROM=c-001 PAUSED_SEATS_HOLDER=c-002@box-a "$@" 2>&1
}
kills() { grep '^kill ' "$LOG" | sort | paste -sd'|'; }
rec() { cut -f1,2,4,6,7 "$SP/$1/lifetime/paused-sigstop" 2>/dev/null; }

# 1. a dry run plans, signals nothing, records nothing
out="$(run DRY_RUN=1)"; rc=$?
if [[ $rc -eq 0 && "$out" == *"WOULD SIGSTOP c-901 (topic bbbbbbbb, paused $AT): pid 5001, group(s) 5001,5003"* ]] &&
   ! grep -q '^kill ' "$LOG" && [[ ! -e "$SP/c-901/lifetime/paused-sigstop" ]]; then
  pass "1 dry run: the plan printed, nothing signalled or recorded"
else fail "1 dry run (rc $rc): $out // $(cat "$LOG")"; fi

# 1b..1e the live pass
: >"$LOG"
grep -vx c-904 "$T/windows" >"$T/w.tmp" && mv "$T/w.tmp" "$T/windows"
grep -vx c-905 "$T/windows" >"$T/w.tmp" && mv "$T/w.tmp" "$T/windows"
out="$(run DRY_RUN=0)"; rc=$?
[[ "$(kills)" == "kill STOP 5001 5001|kill STOP 5003 5001|kill STOP 5101 5101" ]] &&
  pass "1b SIGSTOP: c-901's CLI group and its tool command's group; c-902 (worktree with an unpushed commit, push RUNNING) its CLI group only, never 5102 (R7 W1); nothing else" || fail "1b (rc $rc): $(kills) // $out"
[[ "$(rec c-901)" == "stopped"$'\t'"5001"$'\t'"5001,5003"$'\t'"$P"$'\t'"$AT" ]] &&
  pass "1c lifetime/paused-sigstop: state, pid, groups, topic, paused_at" || fail "1c: $(cat "$SP/c-901/lifetime/paused-sigstop" 2>&1)"
grep -q 'STOPPED c-902 .*group(s) 5101 (a push or pre-push runs: its group not frozen)' <<<"$out" &&
  pass "1d a push in flight: only the CLI's group, said in the log" || fail "1d: $out"
if [[ ! -e "$SP/c-903/lifetime/paused-sigstop" && ! -e "$SP/c-001/lifetime/paused-sigstop" ]] && ! grep -qE '^kill .* (5401|5501)$' "$LOG"; then
  pass "1e another topic's lane and a role seat: never stopped"
else fail "1e: $(cat "$LOG")"; fi

# 2. a second pass stops nothing again
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" ]] && pass "2 one pause stops a lane once" || fail "2: $(kills)"

# 3. the B5 minute action continues them: c-901 (free) before its close, c-902 (drain) before its PAUSED
: >"$LOG"; out="$(SNIPPET=do_spl_paused_seats_free run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=120)"; rc=$?
first_cont="$(grep -n '^kill CONT 5001 5001$' "$LOG" | cut -d: -f1)"; close_at="$(grep -n '^close --agent c-901 --retire$' "$LOG" | cut -d: -f1)"
[[ -n "$first_cont" && -n "$close_at" && "$first_cont" -lt "$close_at" ]] && grep -q '^kill CONT 5003 5001$' "$LOG" &&
  pass "3 drain: c-901's groups get SIGCONT before its close" || fail "3 (rc $rc): $(cat "$LOG") // $out"
cont_b="$(grep -n '^kill CONT 5101 5101$' "$LOG" | cut -d: -f1)"; note_b="$(grep -n '^send --from c-001 --to c-902 --kind note' "$LOG" | cut -d: -f1)"
[[ -n "$cont_b" && -n "$note_b" && "$cont_b" -lt "$note_b" ]] && pass "3b drain: c-902 gets SIGCONT before its PAUSED note" || fail "3b: $(cat "$LOG")"
[[ "$(cut -f1 "$SP/c-902/lifetime/paused-sigstop")" == cont && "$(cut -f8 "$SP/c-902/lifetime/paused-sigstop")" == "drain at "* ]] &&
  pass "3c the record says cont, drain" || fail "3c: $(cat "$SP/c-902/lifetime/paused-sigstop")"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" ]] && pass "3d the watcher never stops a drained lane again for this pause" || fail "3d: $(kills)"

# 4. Resume: c-904 stopped, then the topic is live again -> SIGCONT (resume)
printf 'c-904\n' >"$T/lanes"; echo c-904 >>"$T/windows"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ "$(kills)" == "kill STOP 5201 5201" ]] && pass "4 c-904 stopped" || fail "4: $(kills) // $out"
: >"$T/paused"; echo "CONT 5201" >"$T/killfail"; : >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" && "$(cut -f1 "$SP/c-904/lifetime/paused-sigstop")" == stopped ]] && grep -q '^killfail CONT 5201 5201$' "$LOG" &&
  grep -q 'c-904: its own group 5201 did not continue: kept stopped' <<<"$out" &&
  pass "4a a failed SIGCONT of the CLI's own group: kept stopped, said in the log (R7 W3)" || fail "4a: $(cat "$LOG") // $out"
rm -f "$T/killfail"; : >"$LOG"; out="$(run DRY_RUN=0)"
[[ "$(kills)" == "kill CONT 5201 5201" && "$(cut -f1 "$SP/c-904/lifetime/paused-sigstop")" == cont ]] &&
  grep -q 'CONTINUED c-904 (resume)' <<<"$out" && pass "4b Resume: the stopped lane gets SIGCONT, the record says cont" || fail "4b: $(kills) // $out"
: >"$LOG"; out="$(SNIPPET=do_spl_paused_seats_free run DRY_RUN=1)"
[[ -z "$(kills)" ]] && pass "4c the minute action on a live topic signals nothing more" || fail "4c: $(kills)"

# 5. a stopped pid that died: no signal, record gone, the restart path takes it
printf 'stopped\t5301\t999\t5301\t%s\t%s\t%s\t\n' "$AT" "$P" "$AT" >"$SP/c-905/lifetime/paused-sigstop"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" && "$(cut -f1 "$SP/c-905/lifetime/paused-sigstop")" == gone ]] && grep -q 'c-905: its stopped pid 5301 is gone' <<<"$out" &&
  pass "5 pid gone (start time differs): no signal, record gone" || fail "5: $(kills) // $out"

# 7. R7 W2: a lane whose PAUSED note is out, or that the minute run released first, is never stopped
echo "$P" >"$T/paused"; printf 'c-907\n' >"$T/lanes"; printf 'c-906\nc-907\n' >"$T/windows"
mkdir -p "$T/state"; printf 'c-907\t%s\t%s\n' "$P" "$AT" >>"$T/state/noted.box-a"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" && ! -e "$SP/c-907/lifetime/paused-sigstop" ]] && grep -q 'c-907: its PAUSED note is out: it drains, not stopped' <<<"$out" &&
  pass "7 PAUSED note already sent: the watcher never stops the lane" || fail "7: $(kills) // $out"
printf 'c-906\n' >"$T/lanes"
: >"$LOG"; out="$(SNIPPET=do_spl_paused_seats_free run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=120)"
[[ "$(cut -f1,6,7 "$SP/c-906/lifetime/paused-sigstop")" == "released"$'\t'"$P"$'\t'"$AT" ]] || fail "7a: $(cat "$SP/c-906/lifetime/paused-sigstop" 2>&1) // $out"
printf 'c-906\n' >"$T/lanes"; printf 'c-906\n' >"$T/windows"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" ]] && pass "7b the minute run released c-906 first: the watcher's later pass never stops it" || fail "7b: $(kills) // $out"

# 8. SPL-7529: a CLI under su --pty is never stopped; plain su is
printf 'c-908\nc-909\n' >"$T/lanes"; printf 'c-908\nc-909\n' >"$T/windows"
: >"$LOG"; out="$(run DRY_RUN=1)"
[[ -z "$(kills)" && ! -e "$SP/c-908/lifetime/paused-sigstop" ]] && grep -q 'WOULD SKIP c-908: pid 5801 runs under su --pty (pid 5800)' <<<"$out" &&
  pass "8 dry run: a CLI under su --pty is planned as skipped, nothing written" || fail "8: $(kills) // $out"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ "$(kills)" == "kill STOP 5901 5901" && "$(rec c-908)" == "skipped"$'\t'"5801"$'\t'"-"$'\t'"$P"$'\t'"$AT" ]] &&
  grep -q 'SKIPPED c-908 (topic bbbbbbbb, paused '"$AT"'): pid 5801 runs under su --pty (pid 5800)' <<<"$out" &&
  pass "8a c-908 (su --pty parent) never SIGSTOPped, record skipped; c-909 (su without --pty) stopped" || fail "8a: $(kills) // $(rec c-908) // $out"
: >"$LOG"; out="$(run DRY_RUN=0)"
[[ -z "$(kills)" ]] && ! grep -q 'SKIPPED c-908' <<<"$out" && pass "8b one pause skips a lane once" || fail "8b: $(kills) // $out"
printf 'c-908\n' >"$T/lanes"; printf 'c-908\n' >"$T/windows"
: >"$LOG"; out="$(SNIPPET=do_spl_paused_seats_free run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=120)"
! grep -q '^kill ' "$LOG" && [[ "$(cut -f1 "$SP/c-908/lifetime/paused-sigstop")" == skipped ]] &&
  pass "8c the drain continues nothing for a skipped lane, its record stays skipped" || fail "8c: $(cat "$LOG") // $out"

# 6. bad knobs are refused
out="$(run DRY_RUN=0 PAUSED_SIGSTOP_EVERY=0)"; rc=$?
[[ $rc -ne 0 && "$out" == *"PAUSED_SIGSTOP_EVERY must be 1..60"* ]] && pass "6 PAUSED_SIGSTOP_EVERY=0 refused" || fail "6 (rc $rc): $out"
out="$(run DRY_RUN=0 PAUSED_SIGSTOP_FOR=x)"; rc=$?
[[ $rc -ne 0 && "$out" == *"PAUSED_SIGSTOP_FOR must be 0..3600"* ]] && pass "6b PAUSED_SIGSTOP_FOR=x refused" || fail "6b (rc $rc): $out"

[[ $fails -eq 0 ]] && echo "spl-paused-sigstop: all passed" || { echo "spl-paused-sigstop: $fails failure(s)"; exit 1; }
