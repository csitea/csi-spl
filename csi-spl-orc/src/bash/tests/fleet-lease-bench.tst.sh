#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the second half of fleet-lease.tst.sh (split SPL-9086, so no file
#          costs over ~120 s): do_spl_dispatch_lease fleet mode, cases 25..36
#          under their old numbers. The preamble (two simulated machines, the
#          stub hub, tick) and the helpers these cases call are copied from
#          fleet-lease.tst.sh: stall (14), idle / busy / msg (15), trio and
#          both (19), unit and login (20), N (21), hubh22 (22), the beats stub
#          and the night of case 23 (beats23.json), t23 / hm23 and utc (23).
#  25. t1 3cfc236e, the bench alert: the same night with both loops gives ONE
#      post when the PC box is benched, ONE escalation 60 min in (SPL-5687),
#      and the back EDITS the bench post, all from the satellite; the ticks in
#      between post nothing; LEASE_ALERT=0 is the control.
#  26. a bench post that never lands is named on the one back line (the
#      2026-10-11 16:12Z outage). CONTROL: a delivered bench keeps the short
#      back line. Still one delivered post per state change. Both boxes silent
#      from the same minute (SPL-3196) is a hub stall: one "Hub stall" line, no
#      undelivered back line; so is the watchdog's wd/held marker. CONTROL: no
#      common start keeps the undelivered back line.
#  27. a grok seat's own session is its activity (SPL-1696, 2026-10-13 15:52Z:
#      g-001, a live grok in /opt, read "idle 4105s" from a claude transcript
#      of the same cwd). The real spl_lease_transcript_tail on a fake /proc
#      and HOME: a moving grok session is not stuck under an unread > 600 s;
#      an idle one is, unless its pane shows a turn ("[stop]"); a prompt and a
#      hook entry are not activity; a grok pid missing from active_sessions
#      reads its cwd's newest session; the watchdog's progress reads the same
#      tail. CONTROL: a claude pid in that cwd still reads its own transcript.
#  28. one hung dial is not HUB-UNREACHABLE (SPL-2246, 2026-10-16: 21 lines on
#      sat in 86 min, each "failed to send handshake request ... terminated
#      signal received", the next dial answered): every first try failing with
#      the CLI's own text is retried once, 2 s later; both roles held, nothing
#      logged, each try one dial.log line. CONTROL: LEASE_HUB_TRIES=1 logs
#      HUB-UNREACHABLE per role; an error that is no "hub unreachable" is not
#      retried.
#  29. a handback whose wait ends on an unreachable tick still names its own
#      seat (SPL-2246, c-001 repro 2026-10-16 19:15-19:18Z: the claimant won
#      both rows, every next dial hung, it named the old box while the old box
#      read the claimant: both seats STANDBY). Inside LEASE_STALE of its last won write the claimant
#      names itself and tells its seat ACTIVE once; past it, it keeps the old
#      name. CONTROL: inside the wait an unreachable tick keeps the old name.
#  30. NO-LOCAL-AGENT with nowhere to fall (sat-alone plan row 10; sat's
#      reboot 2026-10-18 01:35:46Z left dispatch with no seat): the holder box
#      sx has no dispatch seat and the only other box ox is DEGRADED by its
#      beats: ONE #alerts post and ONE spool note to the orch holder per
#      episode, again after a seat came back and died. CONTROLS: ox healthy
#      = the log line only; LEASE_HEALTH=0 (no verdicts) = the log line only.
#  32. a same-box seat move waits out a blip (SPL-3069, sat 2026-10-23
#      13:32-13:37Z: dispatch flipped c-002 <-> c-003 4 times, each move away
#      on a fresh watchdog S5 HIT on c-002): a HIT on one tick moves nothing,
#      on 2 ticks in a row moves once, the move back waits 2 ticks too; a dead
#      master and an S2 HIT move at once; the why is logged once per change.
#      CONTROL: LEASE_SEAT_HOLD=1 moves on the one-tick blip (the old rule).
#  33. one hub stall benches no box (SPL-3196, alerts fix round row 05): two
#      boxes beat every 10 s, both stop for the same 180 s, then resume: 0
#      bench, 0 "could not be delivered", 0 NO-LOCAL-AGENT posts and ONE "Hub
#      stall" line. CONTROL: only one box stops: benched and back as before.
#  34. one bench verdict per box (SPL-4200, PC box drill 2026-10-29 08:14Z: the
#      two bench files disagreed): fleet.bench.v holds the verdicts fleet.bench
#      was judged from, each with .bench equal to fleet.bench's value, so a
#      box reads healthy in one exactly when it is ok in the other: a degraded
#      box, then both boxes recovering from a hub stall (raw recovering, the
#      stall view healthy). CONTROL: the raw read the .v file held before
#      (fleet.bench.raw now) reads recovering while fleet.bench says ok.
#  35. one post per bench episode (SPL-5687, alerts panel task 7): a bench is
#      posted only when still bad 5 min in and the back edits that post, so
#      bench + back posts per episode = 1 (was 2); a 40 s blip posts nothing;
#      ONE escalation line at 60 min down. CONTROLS: an edit that fails posts
#      the back line; LEASE_ALERT_ESCALATE_S=0 never escalates.
#  36. a message that never rang the pane is no stuck seat (SPL-7518,
#      2026-12-07 06:40Z c-001@sat: a utl alert sent with --no-poke waited
#      for the next `spool recv` by design, the seat was judged stuck after
#      600 s and the lease failed over): an idle seat with an UNPOKED unread
#      700 s old is not stuck. CONTROL: the same message with a poke row in
#      lifetime/poke-ledger.tsv is stuck, and so is it when that row has
#      rotated into poke-ledger.tsv.1, or when the pane was rung after it
#      arrived by a poke that names no id (the watchdog's --poke-only).
#  Fixtures only in a mktemp root: the test refuses to run where its roots
#  could reach the live /var/spool-hub.
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1  # SPL-10288: off, as in the suite: the real ./run jobs the lease starts beside its tick
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
case "$(readlink -f "$T")" in /var/spool-hub|/var/spool-hub/*) echo "FAIL: refusing to run inside the live spool root ($T)"; exit 1 ;; esac
mkdir -p "$T/bin" "$T/hub" "$T/pc/proc" "$T/sat/proc"
# LEASE_ASKS_RUN: the ./run the lease starts its background actions with; this
# one only records "<args> | DESK_TO=.. DESK_KIND=.. | <body>" (SPL-2584)
printf '#!/bin/sh\nprintf "%%s | DESK_TO=%%s DESK_KIND=%%s | %%s\\n" "$*" "${DESK_TO:-}" "${DESK_KIND:-}" "${DESK_BODY:-}" >>"%s/asksrun.log"\n' "$T" >"$T/bin/asksrun"
chmod +x "$T/bin/asksrun"

cat >"$T/bin/send" <<'STUB'
#!/bin/sh
to="" body=""
while [ $# -gt 0 ]; do case "$1" in --to) to="$2"; shift 2 ;; --body) body="$2"; shift 2 ;; *) shift ;; esac; done
echo "$to :: $body" >>"$SENT"
STUB
# The hub stub: one file per fleet+role, "holder gen at"; HUB_NOW is its clock.
# HUB_DOWN=1 fails every call, HUB_FAILS=<file> the next <its count> calls; HUB_RACE=<holder> writes that holder first on a
# cas, as another machine winning the race would. A call to another tenant
# (LEASE_HUB_TENANT, the copies of section 16) has its own file
# <tenant>.<fleet>.<role>, is logged to calls, and HUB_DOWN_TENANT=<tenant>
# fails it. HUB_SLOW_TENANT=<tenant> holds it until $HUB_DIR/slow.go exists,
# HUB_SLOW_S (6) s at most, then marks $HUB_DIR/slow.done: a tick back before
# that mark did not wait for it.
cat >"$T/bin/hub" <<'STUB'
#!/bin/sh
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
[ -s "${HUB_FAILS:-/nonexistent}" ] && n=$(cat "$HUB_FAILS") && [ "$n" -gt 0 ] && { echo $((n - 1)) >"$HUB_FAILS"; echo "dial: lookup hub: no such host" >&2; exit 1; }
[ -n "${LEASE_HUB_TENANT:-}" ] && [ "$LEASE_HUB_TENANT" = "${HUB_DOWN_TENANT:-}" ] && { echo "dial: i/o timeout" >&2; exit 1; }
[ -n "${LEASE_HUB_TENANT:-}" ] && [ "$LEASE_HUB_TENANT" = "${HUB_SLOW_TENANT:-}" ] && {
  i=0; while [ ! -e "$HUB_DIR/slow.go" ] && [ "$i" -lt "$(( ${HUB_SLOW_S:-6} * 10 ))" ]; do sleep 0.1; i=$((i + 1)); done; : >"$HUB_DIR/slow.done"; }
[ -n "${LEASE_HUB_TENANT:-}" ] && echo "$LEASE_HUB_TENANT" >>"$HUB_DIR/calls"
shift
fleet="" role="" holder="" ifgen=""
while [ $# -gt 0 ]; do case "$1" in --fleet) fleet="$2";; --role) role="$2";; --holder) holder="$2";; --if-gen) ifgen="$2";; esac; shift 2; done
f="$HUB_DIR/${LEASE_HUB_TENANT:+$LEASE_HUB_TENANT.}$fleet.$role"; h="" g=0 at=0
[ -s "$f" ] && read -r h g at <"$f"
if [ -n "$holder" ] && [ -n "${HUB_RACE:-}" ]; then g=$((g + 1)); h="$HUB_RACE"; at="$HUB_NOW"; echo "$h $g $at" >"$f"; fi
won=false
if [ -n "$holder" ] && [ "$ifgen" = "$g" ]; then g=$((g + 1)); h="$holder"; at="$HUB_NOW"; echo "$h $g $at" >"$f"; won=true; fi
age=-1; [ "$g" -gt 0 ] && age=$((HUB_NOW - at))
printf '{"fleet":"%s","role":"%s","holder":"%s","box":"b","gen":%s,"age_s":%s,"won":%s}\n' "$fleet" "$role" "$h" "$g" "$age" "$won"
STUB
# The pane stub (LEASE_PANE_CMD): the screen of pid N is $T/pane/N; none = able.
mkdir -p "$T/pane"
printf '#!/bin/sh\nf="%s/pane/$1"; [ -e "$f" ] || exit 1; exec cat "$f"\n' "$T" >"$T/bin/pane"
chmod +x "$T/bin/send" "$T/bin/hub" "$T/bin/pane"

# agent <machine> <pid> <id> / kill_agent <machine> <pid>
agent() { mkdir -p "$T/$1/proc/$2"; echo claude >"$T/$1/proc/$2/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$3" >"$T/$1/proc/$2/environ"; }
kill_agent() { rm -rf "${T:?}/$1/proc/$2"; }

PRIO=pc,sat
# tick <machine> <hub-now> [env...]: one fleet tick on that machine
tick() {
  local m="$1" now="$2"; shift 2
  local ids=(LEASE_ORCH=CLE-001 LEASE_MASTER=CLE-002 LEASE_FAILOVER=CLE-003)
  [[ "$m" == sat ]] && ids=(LEASE_ORCH=CLE-001 LEASE_MASTER=CLE-002 LEASE_FAILOVER=CLE-003)
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/$m/spool" LEASE_PROC_ROOT="$T/$m/proc" LEASE_SEND="$T/bin/send" LEASE_PANE_CMD="$T/bin/pane" \
    SENT="$T/$m/sent" LEASE_ASKS_RUN="$T/bin/asksrun" LEASE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" HUB_NOW="$now" LEASE_NOW="$now" \
    LEASE_FLEET=main LEASE_MACHINE="$m" LEASE_PRIORITY="$PRIO" LEASE_LIMIT_TZ=Etc/GMT-3 LEASE_HOLDDOWN=0 "${ids[@]}" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    spl_lease_init && spl_lease_ids master failover orch && spl_fleet_ids && spl_fleet_hub_init && spl_lease_fleet_tick' >>"$T/out" 2>&1
}
mirror() { cut -d' ' -f1 "$T/$1/spool/dispatch/lease${2:+.$2}" 2>/dev/null; }
hubh() { cut -d' ' -f1 "$T/hub/main.$1" 2>/dev/null; }
sentc() { grep -c -- "$2" "$T/$1/sent" 2>/dev/null || true; }
logc() { grep -c -- "$2" "$T/$1/spool/dispatch/lease.log" 2>/dev/null || true; }

agent pc 100 CLE-001; agent pc 101 CLE-002; agent pc 102 CLE-003
agent sat 200 CLE-001; agent sat 201 CLE-002; agent sat 202 CLE-003


# helpers copied from fleet-lease.tst.sh cases 14..23
stall() { printf '%s\n❯ a\n────\n  ⚠ Usage limit reached · limit resets 7:20am\n  ⏵⏵ auto mode on\n' "${2:-✢ Cogitating… (12s · ↓ 214 tokens)}" >"$T/pane/$1"; }
idle() { printf '✻ Brewed for 16s\n❯ x\n────\n  ⏵⏵ auto mode on\n' >"$T/pane/$1"; }
busy() { printf '✢ Compiling… (%ss · ↓ 214 tokens)\n❯ \n────\n  ⏵⏵ auto mode on\n' "${2:-40}" >"$T/pane/$1"; }
# msg <box> <id> <epoch> [nopoke]: an inbox message, named like a real one
# (its msg id's first 8 hex last) and, unless nopoke, its poke-ledger row
msg() { local h; h="$(printf '%08x' "$3")"; mkdir -p "$T/$1/spool/$2/inbox" "$T/$1/spool/$2/lifetime"
  touch -d "@$3" "$T/$1/spool/$2/inbox/$3--$2--m-$h.json"
  [[ "${4:-}" == nopoke ]] || printf 'poke\t%s000\t%s\t%s-0000-4000-8000-000000000000\t-\t-\t0\tsend\t-\n' "$3" "$2" "$h" \
    >>"$T/$1/spool/$2/lifetime/poke-ledger.tsv"; }
trio() { mkdir -p "$T/$1/proc"; agent "$1" "$2"0 CLE-001; agent "$1" "$2"1 CLE-002; agent "$1" "$2"2 CLE-003; }
both() { [[ "$(hubh orch)" == "CLE-001@$1" && "$(hubh dispatch)" == "CLE-002@$1" ]]; }
N=1791200000
# unit <fn> "<args>" [env...]: one call of a lease function on pc's fixtures
unit() {
  local fn="$1" args="$2"; shift 2
  env PROJ_PATH="$PROJ_ROOT" FX="$FX" SPOOL_ROOT="$T/pc/spool" LEASE_PROC_ROOT="$T/pc/proc" LEASE_PANE_CMD="$T/bin/pane" \
    LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_LIMIT_TZ=Etc/GMT-3 "$@" bash -c '
    do_log() { :; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"; source "$FX/spl-lease-stall-pre-093.sh"
    # shellcheck disable=SC2086 # the args, split on purpose
    spl_lease_init && "$0" $1' "$fn" "$args" 2>&1
}
login() { cp "$FX/login-expired-2026-10-05.pane" "$T/pane/$1"; cp "$FX/${2:-login-expired}.jsonl" "$T/tr/$1"; }
FX="$TEST_DIR/fixtures/fleet-lease"
N=1791007200
hubh22() { cut -d' ' -f1 "$T/$1/hub/main.$2" 2>/dev/null; }
# $BEATS: the rows of the last <n> minutes on the hub's clock HUB_NOW.
cat >"$T/bin/beats" <<'STUB'
#!/bin/sh
[ "${BEATS_DOWN:-0}" = 1 ] && { echo "dial: i/o timeout" >&2; exit 1; }
jq -c --argjson now "$HUB_NOW" --argjson s "$(( ${4%m} * 60 ))" \
  '{rows: [.[] | select(.e <= $now and .e > $now - $s) | {box, beat_at: (.e | todate)}]}' "$BEATS"
STUB
chmod +x "$T/bin/beats"
beats() { jq -nc --arg b "$1" --argjson s "$2" --argjson c "[$3]" \
  '[range(0; $c | length) as $i | range(0; $c[$i]) as $k | {box: $b, e: ($s + $i * 600 + (($k + 0.5) * 600 / $c[$i] | floor))}]'; }
B0=1791678600  # 2026-10-11T00:30:00Z
# hp: the PC box's beats per 10 min from 00:30Z (prd box_beats, 01:00..05:30Z measured), hs: the satellite
NIGHT=60,60,60,61,60,61,60,62,23,16,10,15,11,16,3,4,9,2,5,5,8,8,2,1,2,2,0,1,0,16,60,60,60,60,60,60,60,60,60
jq -s add <(beats hp $B0 "$NIGHT") <(beats hs $B0 "$(printf '60,%.0s' {1..38})60") >"$T/beats23.json"
trio hp 50; trio hs 51
t23() { tick "$1" "$2" LEASE_PRIORITY=hp,hs LEASE_BEATS_CMD="$T/bin/beats" BEATS="$T/beats23.json" LEASE_HEALTH_TTL=0 LEASE_ALERT=0 "${@:3}"; }
hm23() { local o d; o="$(hubh orch)" d="$(hubh dispatch)"; [[ "${o##*@}" == "${d##*@}" ]] && echo "${o##*@}" || echo "split:$o/$d"; }
utc() { date -u -d "@$1" +%H:%MZ; }

# --- 25. the bench alert (t1 3cfc236e, HUM-10 "yes" 0c2817c5) --------------------
# The 2026-10-11 night of section 23, both loops running: ONE line in #alerts
# when the PC box is benched (once still bad 5 min in), ONE escalation 60 min
# in, and the back edits the bench line (SPL-5687), all from the satellite (the
# first healthy box of the orch order that is not the PC box); the PC box
# posts nothing about itself. The post is the LEASE_ALERT_CMD stub.
cat >"$T/bin/alert" <<'STUB'
#!/bin/sh
[ "${LEASE_ALERT_OP:-post}" = edit ] && { echo "$LEASE_MACHINE $HUB_NOW $LEASE_ALERT_MSG :: $(cat)" >>"$ALERTS.edit"; exit 0; }
echo "$LEASE_MACHINE $HUB_NOW :: $(cat)" >>"$ALERTS"
echo "m-$HUB_NOW"
STUB
chmod +x "$T/bin/alert"
t25() { t23 "$1" "$2" LEASE_ALERT=1 LEASE_ALERT_CMD="$T/bin/alert" ALERTS="$T/alerts25" "${@:3}"; }
# b25 <machine> <from>: 100 bench ticks in ONE process (sourced once), the clock +60 s each,
# the beats read every 10 ticks (LEASE_HEALTH_TTL 600, the loop's cache)
b25() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/$1/spool" LEASE_FLEET=main LEASE_MACHINE="$1" LEASE_PRIORITY=hp,hs \
    LEASE_HUB_CMD="$T/bin/hub" LEASE_BEATS_CMD="$T/bin/beats" BEATS="$T/beats23.json" LEASE_HEALTH_TTL=600 \
    LEASE_ALERT_CMD="$T/bin/alert" ALERTS="$T/alerts25" FROM="$2" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    spl_lease_init || exit 1
    for i in $(seq 1 100); do export HUB_NOW=$((FROM + i * 60)) LEASE_NOW=$((FROM + i * 60)); spl_fleet_bench_tick; done' >>"$T/out" 2>&1
}
rm -f "$T"/hub/main.* "$T"/h[ps]/spool/dispatch/fleet.* "$T"/alerts25*
for now in $(seq $((B0 + 3000)) 340 $((B0 + 3600))); do t25 hp $now; t25 hs $((now + 1)); done
[[ ! -s "$T/alerts25" ]] && pass "25. healthy beats, both loops: no post (a box seen first is recorded, not posted)" ||
  fail "25. healthy: $(cat "$T/alerts25")"
nt=0
# 01:36..06:20Z on the 680 s grid (k = 0..25): every step to 02:10Z (the bench) and from
# 05:45Z (the recovery), every 3rd between: 14 steps, not 26 (r01-02, SPL-2082); the
# benched ticks in between are the 200 below
for k in $(seq 0 25); do
  (( k <= 3 || k >= 22 || k % 3 == 0 )) || continue
  now=$((B0 + 3960 + k * 680)); t25 hp $now; t25 hs $((now + 1)); nt=$((nt + 2))
done
a25() { sed -n "${1}p" "$T/alerts25" 2>/dev/null; }
e25="$(cat "$T/alerts25.edit" 2>/dev/null)"
[[ "$(wc -l <"$T/alerts25" 2>/dev/null)" == 2 && "$(wc -l <<<"$e25")" == 1 ]] &&
  pass "25. a bench, then a recovery: 2 posts (the bench, one escalation) and 1 edit (the back) over the night ($nt ticks, 2 loops)" ||
  fail "25. posts: $(cat "$T/alerts25" 2>&1) edits: $e25"
t1="$(a25 1 | cut -d' ' -f2)"
[[ "$(a25 1)" =~ ^hs\ [0-9]+\ ::\ Box\ hp\ benched\ \(degraded:\ .*\;\ [0-9]+\ of\ 60\ heartbeats\ in\ 10\ min,\ last\ .*\)\ \(no\ new\ lanes,\ last\ for\ the\ roles\)$ &&
   "$(a25 2)" =~ ^hs\ [0-9]+\ ::\ Box\ hp\ still\ benched\ after\ [0-9]+\ h\ [0-9]+\ min\ \(since\ [0-9T:-]+Z\):\ \(degraded: &&
   "$e25" =~ ^hs\ [0-9]+\ m-$t1\ ::\ Box\ hp\ benched\ ([0-9T:-]+Z)\.\.([0-9T:-]+Z)\ \([0-9]+\ h\ [0-9]+\ min\),\ back\ after\ 30\ healthy\ min\.\ Was:\ Box\ hp\ benched\ \(degraded: ]] &&
  pass "25. all from the satellite, none from the PC box; the back edits the bench post: '$(cut -d: -f3- <<<"$e25" | cut -c1-90)...'" ||
  fail "25. lines: $(cat "$T/alerts25" 2>&1) edit: $e25"
s25="$(date -u -d "${BASH_REMATCH[1]:-x}" +%s 2>/dev/null)" t2="$(cut -d' ' -f2 <<<"$e25")"
(( s25 >= B0 + 4800 && s25 <= B0 + 5580 && t1 - s25 >= 300 && t1 - s25 <= 1400 && t2 >= B0 + 19800 && t2 <= B0 + 20400 )) &&
  pass "25. benched from $(utc "$s25") (posted $(utc "$t1"), the first tick 5+ min in), back at $(utc "$t2"), with the role demotion of section 23" ||
  fail "25. times: since ${s25:-?} posted $t1 back $t2"
[[ "$(logc hs 'ALERT #alerts: Box hp')" == 2 && "$(logc hs 'ALERT #alerts edit m-')" == 1 && "$(logc hp 'ALERT #alerts')" == 0 ]] &&
  pass "25. lease.log: the satellite logs both posts and the edit, the PC box none" || fail "25. log: $(grep -h ALERT "$T"/h[ps]/spool/dispatch/lease.log)"
# 100 ticks on each box while benched (02:10..03:50Z, every 10-min window under 30 beats): no more posts
rm -f "$T"/h[ps]/spool/dispatch/fleet.* "$T"/alerts25*
t25 hp $((B0 + 5940)); t25 hs $((B0 + 5941))
b25 hp $((B0 + 5940)); b25 hs $((B0 + 5941))
[[ "$(jq -r .hp "$T/hs/spool/dispatch/fleet.bench" 2>/dev/null)" == benched && ! -s "$T/alerts25" ]] &&
  pass "25. 200 ticks (100 per box) while benched: 0 more posts" || fail "25. benched ticks: $(jq -c . "$T/hs/spool/dispatch/fleet.bench" 2>&1) $(cat "$T/alerts25" 2>&1)"
# CONTROL: LEASE_ALERT=0 across the bench edge (01:41..02:13Z) posts nothing
rm -f "$T"/hub/main.* "$T"/h[ps]/spool/dispatch/fleet.* "$T/alerts25"
for now in $(seq $((B0 + 4260)) 680 $((B0 + 6300))); do t25 hp $now LEASE_ALERT=0; t25 hs $((now + 1)) LEASE_ALERT=0; done
[[ ! -s "$T/alerts25" ]] && pass "25. CONTROL: LEASE_ALERT=0 across the bench edge: no post" || fail "25. control: $(cat "$T/alerts25")"

# --- 26. an undelivered bench is named on the one back line -------------------
# Red without this change: the back line is "Box hp back after 30 healthy min"
# and does not name the bench time. Verdicts are injected through the health
# cache, so this does not replay the night. LEASE_ALERT_DEBOUNCE_S=0 posts a
# bench on its first tick, as before SPL-5687: the debounce is section 35's.
cat >"$T/bin/alert26" <<'STUB'
#!/usr/bin/env bash
line=$(cat)
if [[ "$line" == *' benched ('* && "${ALERT_FAIL:-0}" == 1 ]]; then
  echo "FAIL :: $line" >>"$ALERTS.tried"
  exit 1
fi
echo "$LEASE_MACHINE :: $line" >>"$ALERTS"
STUB
chmod +x "$T/bin/alert26"
VOK='{"hp":{"state":"healthy","n":60,"age":5},"hs":{"state":"healthy","n":60,"age":5}}'
VBAD='{"hp":{"state":"degraded","n":3,"age":90},"hs":{"state":"healthy","n":60,"age":5}}'
VBACK='{"hp":{"state":"healthy","n":60,"age":4},"hs":{"state":"healthy","n":60,"age":4}}'
VBOTH='{"hp":{"state":"degraded","n":1,"age":80},"hs":{"state":"degraded","n":2,"age":70}}'
VHS='{"hp":{"state":"degraded","n":1,"age":80},"hs":{"state":"healthy","n":60,"age":3}}'
tick26() {
  local m="$1" now="$2" json="$3"; shift 3
  mkdir -p "$T/$m/spool/dispatch"
  printf '%s %s\n' "$now" "$json" > "$T/$m/spool/dispatch/fleet.health"
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/$m/spool" LEASE_MACHINE="$m" \
    LEASE_PRIORITY=hp,hs LEASE_NOW="$now" HUB_NOW="$now" \
    LEASE_HEALTH_TTL=99999 LEASE_BEATS_CMD=/bin/true \
    LEASE_ALERT=1 LEASE_ALERT_CMD="$T/bin/alert26" ALERTS="$T/alerts26" LEASE_ALERT_DEBOUNCE_S=0 \
    "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    spl_lease_init || exit 1
    spl_fleet_bench_tick' >>"$T/out" 2>&1
}
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"
tick26 hs 1000 "$VOK"
tick26 hs 2000 "$VBAD" ALERT_FAIL=1
tick26 hs 3800 "$VBACK"
since26=$(date -u -d @2000 +%Y-%m-%dT%H:%M:%SZ)
[[ "$(wc -l <"$T/alerts26" 2>/dev/null)" == 1 && "$(wc -l <"$T/alerts26.tried" 2>/dev/null)" == 1 ]] &&
  pass "26. a failed bench post is one attempt and one delivered post (the back line)" ||
  fail "26. counts: alerts $(wc -l <"$T/alerts26" 2>/dev/null) tried $(wc -l <"$T/alerts26.tried" 2>/dev/null) $(cat "$T/alerts26" 2>&1)"
[[ "$(sed -n 1p "$T/alerts26")" == "hs :: Box hp back after 30 healthy min (benched since ${since26}; the benched alert could not be delivered)" ]] &&
  pass "26. a failed bench post: the one back line names the bench time" ||
  fail "26. back line: $(cat "$T/alerts26" 2>&1)"
# CONTROL: the same edges with the bench post delivered keep the short back line
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"
tick26 hs 1000 "$VOK"
tick26 hs 2000 "$VBAD"
tick26 hs 3800 "$VBACK"
[[ "$(wc -l <"$T/alerts26" 2>/dev/null)" == 2 && "$(sed -n 2p "$T/alerts26")" == "hs :: Box hp back after 30 healthy min" &&
   "$(sed -n 1p "$T/alerts26")" == "hs :: Box hp benched (degraded; 3 of 60 heartbeats in 10 min, last 90 s ago) (no new lanes, last for the roles)" ]] &&
  pass "26. CONTROL: a delivered bench keeps the short back line, one post per change" ||
  fail "26. control: $(cat "$T/alerts26" 2>&1)"
# the benched line names the verdict and its why (SPL-2021): on 2026-10-15
# 07:56Z a box whose fleet.bench.v read {n 61, need 30, age 0, state
# recovering, why "healthy for 1260s < hold 1800s"} was posted as "Box <box>
# benched: 61 of 60 heartbeats in 10 min, last 0 s ago", a healthy-looking box benched.
VREC='{"hp":{"state":"recovering","n":61,"need":30,"age":0,"why":"healthy for 1260s < hold 1800s"},"hs":{"state":"healthy","n":60,"age":5}}'
VDEG='{"hp":{"state":"degraded","n":3,"need":30,"age":90,"why":"3 beats in 10m < 30, last beat 90s ago"},"hs":{"state":"healthy","n":60,"age":5}}'
want_rec="hs :: Box hp benched (recovering: healthy for 1260s < hold 1800s; 61 of 60 heartbeats in 10 min, last 0 s ago) (no new lanes, last for the roles)"
want_deg="hs :: Box hp benched (degraded: 3 beats in 10m < 30, last beat 90s ago; 3 of 60 heartbeats in 10 min, last 90 s ago) (no new lanes, last for the roles)"
# names_why LINE STATE: the line states the verdict and the why it carries
names_why() { [[ "$1" == *"benched ($2: "*"; "*" heartbeats in "*") (no new lanes, last for the roles)" ]]; }
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"
tick26 hs 1000 "$VOK"
tick26 hs 2000 "$VREC"
got26="$(sed -n 1p "$T/alerts26" 2>/dev/null)"
[[ "$(wc -l <"$T/alerts26" 2>/dev/null)" == 1 && "$got26" == "$want_rec" ]] && names_why "$got26" recovering &&
  pass "26. a recovering box's benched line says recovering and its why" ||
  fail "26. recovering: $(cat "$T/alerts26" 2>&1)"
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"
tick26 hs 1000 "$VOK"
tick26 hs 2000 "$VDEG"
got26="$(sed -n 1p "$T/alerts26" 2>/dev/null)"
[[ "$(wc -l <"$T/alerts26" 2>/dev/null)" == 1 && "$got26" == "$want_deg" ]] && names_why "$got26" degraded &&
  pass "26. a degraded box's benched line says degraded and its why" ||
  fail "26. degraded: $(cat "$T/alerts26" 2>&1)"
# CONTROL: the old line (before SPL-2021) fails the same check
! names_why "hs :: Box hp benched: 61 of 60 heartbeats in 10 min, last 0 s ago (no new lanes, last for the roles)" recovering &&
  pass "26. CONTROL: the old benched line (no verdict, no why) fails the check" ||
  fail "26. control: the old line passes names_why"
# both boxes benched by one hub stall (SPL-3196): their beats stopped together, so
# no bench line and no undelivered back line; ONE "Hub stall" line, then hp,
# still silent 1000 s later, is benched on its own
b26() { jq -nc --argjson h "$1" --argjson s "$2" '[range($h - 400; $h + 1; 10) | {box: "hp", e: .}] + [range(5000; $s + 1; 10) | {box: "hs", e: .}]' >"$T/beats26.json"; }
B26=(LEASE_BEATS_CMD="$T/bin/beats" BEATS="$T/beats26.json")
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"; b26 5850 5860
tick26 hs 5000 "$VOK"
tick26 hs 6000 "$VBOTH" "${B26[@]}"
tick26 hs 7000 "$VHS" "${B26[@]}"
[[ ! -s "$T/alerts26.tried" && "$(wc -l <"$T/alerts26" 2>/dev/null)" == 2 &&
   "$(sed -n 1p "$T/alerts26")" == "hs :: Hub stall $(date -u -d @5860 +%Y-%m-%dT%H:%M:%SZ)..$(date -u -d @6000 +%Y-%m-%dT%H:%M:%SZ): box alerts held" &&
   "$(sed -n 2p "$T/alerts26")" == "hs :: Box hp benched (degraded; 1 of 60 heartbeats in 10 min, last 80 s ago) (no new lanes, last for the roles)" ]] &&
  pass "26. both boxes silent from the same minute: one Hub stall line, no undelivered back line; hp still silent after it is benched" ||
  fail "26. hub stall: $(cat "$T/alerts26" 2>&1) tried $(cat "$T/alerts26.tried" 2>&1)"
# CONTROL: both benched but hp went silent 1860 s before hs (no common start):
# nobody is healthy, so no bench post is attempted (the outage), named on the back line
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"; b26 4000 5860
tick26 hs 5000 "$VOK"
tick26 hs 6000 "$VBOTH" "${B26[@]}"
tick26 hs 7000 "$VHS" "${B26[@]}"
since26=$(date -u -d @6000 +%Y-%m-%dT%H:%M:%SZ)
[[ ! -s "$T/alerts26.tried" && "$(wc -l <"$T/alerts26" 2>/dev/null)" == 1 &&
   "$(sed -n 1p "$T/alerts26")" == "hs :: Box hs back after 30 healthy min (benched since ${since26}; the benched alert could not be delivered)" ]] &&
  pass "26. CONTROL: no healthy poster and no common stall: the one back line names the bench time, and the bench line was not sent" ||
  fail "26. no poster: $(cat "$T/alerts26" 2>&1) tried $(cat "$T/alerts26.tried" 2>&1)"
# the watchdog's wd/held marker (the hub answers, its beat path fails) holds a
# bench of hp while it exists; once it is gone hp, beating again, is not benched
VREC2='{"hp":{"state":"recovering","n":40,"age":5,"why":"healthy for 60s < hold 1800s"},"hs":{"state":"healthy","n":60,"age":5}}'
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"; mkdir -p "$T/hs/spool/dispatch/wd"
tick26 hs 1000 "$VOK"
touch "$T/hs/spool/dispatch/wd/held"; tick26 hs 1060 "$VBAD"; tick26 hs 1120 "$VBAD"
held26="$(wc -l <"$T/alerts26" 2>/dev/null || echo 0)"
rm -f "$T/hs/spool/dispatch/wd/held"; tick26 hs 1180 "$VREC2"; tick26 hs 3800 "$VBACK"
[[ "$held26" == 0 && "$(wc -l <"$T/alerts26" 2>/dev/null)" == 1 &&
   "$(sed -n 1p "$T/alerts26")" == "hs :: Hub stall $(date -u -d @1060 +%Y-%m-%dT%H:%M:%SZ)..$(date -u -d @1120 +%Y-%m-%dT%H:%M:%SZ): box alerts held" ]] &&
  pass "26. wd/held: no bench while held, one Hub stall line after, no back line" ||
  fail "26. held: while held $held26, then $(cat "$T/alerts26" 2>&1)"

# --- 27. a grok seat's own session is its activity (SPL-1696) --------------------
G="$T/g"; N=1791900000
rm -rf "$G"; mkdir -p "$G/proc" "$G/home" "$G/wt" "$T/pane"
[[ "$G" != /var/spool-hub* ]] || { echo "FAIL: 27. a fixture root is the live spool"; exit 1; }
# seat <pid> <comm>: a live agent in $G/wt whose HOME is $G/home
seat() { mkdir -p "$G/proc/$1"; echo "$2" >"$G/proc/$1/comm"; ln -sfn "$G/wt" "$G/proc/$1/cwd"
  printf 'HOME=%s\0SPOOL_AGENT_ID=g-001\0' "$G/home" >"$G/proc/$1/environ"; }
seat 300 grok; seat 301 grok; seat 302 claude
# the grok session of pid 300 (active_sessions.json), and a stale claude transcript of the same cwd
gdir="$G/home/.grok/sessions/$(jq -rn --arg c "$G/wt" '$c | @uri')"
cdir="$G/home/.claude/projects/$(printf '%s' "$G/wt" | sed 's/[^A-Za-z0-9]/-/g')"
mkdir -p "$gdir/s300" "$cdir"
jq -n --arg c "$G/wt" '[{session_id: "s300", pid: 300, cwd: $c}]' >"$G/home/.grok/active_sessions.json"
printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"x"}]}}\n' \
  "$(date -ud @$((N - 4105)) +%Y-%m-%dT%H:%M:%S.000Z)" >"$cdir/old.jsonl"
# gup <ts> <sessionUpdate> [status]: one updates.jsonl line of a grok session
gup() { jq -cn --argjson t "$1" --arg k "$2" --arg s "${3:-}" \
  '{timestamp: $t, method: "session/update", params: {sessionId: "s", update: ({sessionUpdate: $k, toolCallId: "c1"} + (if $s == "" then {} else {status: $s} end))}}'; }
{ gup $((N - 900)) user_message_chunk; gup $((N - 890)) tool_call; gup $((N - 60)) tool_call_update completed
  gup $((N - 30)) hook_execution; } >"$gdir/s300/updates.jsonl"
G27=(LEASE_TRANSCRIPT_CMD= LEASE_PROC_ROOT="$G/proc" SPOOL_ROOT="$G/spool" LEASE_NOW="$N")
printf '   ⠙ Waiting for response… 2.4s      33s ⇣109k\n  ╭──\n  │ ❯\n  ╰──\n  Enter:send now  │  Ctrl+x:shortcuts\n' >"$T/pane/300"
cp "$T/pane/300" "$T/pane/301"; cp "$T/pane/300" "$T/pane/302"
msg g g-001 $((N - 700))
got="$(unit spl_lease_activity 300 "${G27[@]}")"
[[ "$got" == $((N - 60)) ]] && pass "27. grok activity = its session's last tool result, not the cwd's claude transcript" || fail "27. activity: '$got' want $((N - 60))"
got="$(unit spl_fleet_stuck "g-001 300" "${G27[@]}")"
[[ -z "$got" ]] && pass "27. a moving grok session is not stuck under an unread 700 s old" || fail "27. moving: '$got'"
# idle: the last reply before the unread, nothing since but a hook and a prompt
{ gup $((N - 2000)) user_message_chunk; gup $((N - 1990)) agent_message_chunk; gup $((N - 30)) hook_execution
  gup $((N - 20)) user_message_chunk; } >"$gdir/s300/updates.jsonl"
got="$(unit spl_lease_activity 300 "${G27[@]}")"
[[ "$got" == $((N - 1990)) ]] && pass "27. a prompt and a hook entry are not grok activity" || fail "27. idle activity: '$got' want $((N - 1990))"
got="$(unit spl_fleet_stuck "g-001 300" "${G27[@]}")"
[[ "$got" == "oldest unread 700s > 600s, idle 1990s" ]] && pass "27. an idle grok seat with an unread 700 s old is stuck ($got)" || fail "27. idle: '$got'"
printf '   ⠙ Waiting for response… 2.4s      33s ⇣109k [stop]\n  ╭──\n  │ ❯\n  ╰──\n  Ctrl+c:cancel  │  Ctrl+x:shortcuts\n' >"$T/pane/300"
got="$(unit spl_fleet_stuck "g-001 300" "${G27[@]}")"
[[ -z "$got" ]] && pass "27. the same idle session under a grok turn in progress ([stop]) is not stuck" || fail "27. turn: '$got'"
# pid 301: not in active_sessions -> the newest session of its cwd
mkdir -p "$gdir/s301"; gup $((N - 120)) agent_thought_chunk >"$gdir/s301/updates.jsonl"; touch -d @$((N - 10)) "$gdir/s300/updates.jsonl"
got="$(unit spl_lease_activity 301 "${G27[@]}")"
[[ "$got" == $((N - 120)) ]] && pass "27. a grok pid missing from active_sessions reads its cwd's newest session" || fail "27. fallback: '$got' want $((N - 120))"
# the watchdog reads the same tail (spl_wd_transcript -> wd_transcript_progress)
mkdir -p "$G/wd"; unit spl_lease_transcript_tail 300 "${G27[@]}" >"$G/wd/transcript"
got="$(WD_CTX="$G/wd" bash -c 'source "$1/src/bash/features/watchdog/situations/lib.inc.sh" g-001 300 -; wd_transcript_progress' _ "$PROJ_ROOT")"
[[ "$got" == $((N - 1990)) ]] && pass "27. watchdog S8 progress reads the grok session" || fail "27. wd: '$got' want $((N - 1990))"
# a grok session has no API-error entry: its last turn stays unknown, so a banner is judged as before
got="$(unit spl_lease_last_turn 300 "${G27[@]}")"
[[ -z "$got" ]] && pass "27. a grok session's last turn is unknown (login banners as before)" || fail "27. last turn: '$got'"
# CONTROL: a claude pid in the same cwd keeps its own transcript
got="$(unit spl_lease_activity 302 "${G27[@]}")"
[[ "$got" == $((N - 4105)) ]] && pass "27. CONTROL: a claude pid in that cwd still reads its claude transcript" || fail "27. claude: '$got' want $((N - 4105))"
rm -f "$T/pane/300" "$T/pane/301" "$T/pane/302"

# --- 28. one hung dial is retried, not logged HUB-UNREACHABLE (SPL-2246) ----------
# The hubhang stub fails the odd calls (every first try) with the spool CLI's
# own text for a /v1/ws upgrade the 30 s timeout killed, the even ones go to hub.
cat >"$T/bin/hubhang" <<'STUB'
#!/bin/sh
n=$(( $(cat "$HANG_N" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$HANG_N"
[ $((n % 2)) = 1 ] && [ "${HANG_ON:-1}" = 1 ] && { echo 'spool: hub unreachable: failed to WebSocket dial: failed to send handshake request: Get "https://hub.example/v1/ws": terminated signal received' >&2; exit 1; }
exec "$HUB_BIN" "$@"
STUB
chmod +x "$T/bin/hubhang"
# tick28 <dir> [env...]: one fleet tick on pc through hubhang; prints the pauses slept
tick28() {
  local d="$T/$1"; shift
  mkdir -p "$d/hub" "$d/spool/dispatch"; agent "${d#"$T"/}" 300 CLE-001; agent "${d#"$T"/}" 301 CLE-002
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$d/spool" LEASE_PROC_ROOT="$d/proc" LEASE_SEND="$T/bin/send" LEASE_PANE_CMD="$T/bin/pane" \
    SENT="$d/sent" LEASE_HUB_CMD="$T/bin/hubhang" HUB_BIN="$T/bin/hub" HANG_N="$d/calls" HUB_DIR="$d/hub" HUB_NOW=7000 LEASE_NOW=7000 \
    LEASE_FLEET=main LEASE_MACHINE=pc LEASE_PRIORITY=pc,sat LEASE_HOLDDOWN=0 LEASE_ASKS=0 LEASE_AGENT_RUN=0 \
    LEASE_ORCH=CLE-001 LEASE_MASTER=CLE-002 LEASE_FAILOVER=CLE-003 "$@" bash -c '
    set -uo pipefail
    do_log() { :; }
    sleep() { echo "$1" >>"$SPOOL_ROOT/slept"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    spl_lease_init && spl_lease_ids master failover orch && spl_fleet_ids && spl_fleet_hub_init && spl_lease_fleet_tick' >>"$T/out" 2>&1
  tr '\n' ' ' <"$d/spool/slept" 2>/dev/null
}
dl28() { grep -c -- "$2" "$T/$1/spool/dispatch/dial.log" 2>/dev/null || true; }
got="$(tick28 l28)"
[[ "$(hubh22 l28 orch)" == CLE-001@pc && "$(hubh22 l28 dispatch)" == CLE-002@pc && "$(grep -c HUB-UNREACHABLE "$T/l28/spool/dispatch/lease.log")" == 0 &&
   "$got" == "2 2 2 2 " ]] &&
  pass "28. every first try hung: each call retried once 2 s later, both roles held, no HUB-UNREACHABLE" ||
  fail "28. slept '$got' hub $(hubh22 l28 orch)/$(hubh22 l28 dispatch): $(cat "$T/l28/spool/dispatch/lease.log" 2>&1)"
[[ "$(dl28 l28 'rc=1 try=1 .*--role orch.*terminated signal received')" == 2 && "$(dl28 l28 'rc=1 try=1 .*--role dispatch')" == 2 &&
   "$(dl28 l28 'rc=0 try=2 .* :: ok$')" == 4 && "$(wc -l <"$T/l28/spool/dispatch/dial.log")" == 8 ]] &&
  pass "28. dial.log: one line per try, the failed ones with the CLI's error, the retries ok" ||
  fail "28. dial.log: $(cat "$T/l28/spool/dispatch/dial.log" 2>&1)"
tick28 l28c LEASE_HUB_TRIES=1 >/dev/null
[[ "$(grep -c HUB-UNREACHABLE "$T/l28c/spool/dispatch/lease.log")" == 2 && "$(dl28 l28c 'try=2')" == 0 ]] &&
  pass "28. CONTROL: LEASE_HUB_TRIES=1 (the old single try) logs HUB-UNREACHABLE per role" ||
  fail "28. control: $(cat "$T/l28c/spool/dispatch/lease.log" 2>&1)"
got="$(tick28 l28d HANG_ON=0 HUB_DOWN=1)"
[[ -z "$got" && "$(dl28 l28d 'try=2')" == 0 && "$(dl28 l28d 'rc=1 try=1 .*connection refused')" == 2 ]] &&
  pass "28. an error that is no \"hub unreachable\" is not retried" || fail "28. refused slept '$got': $(cat "$T/l28d/spool/dispatch/dial.log" 2>&1)"

# --- 29. a handback finishes on an unreachable tick (SPL-2246) --------------------
# The section 24 replay: st holds dispatch, tk (ranked first) takes it back at
# 3079, 19 s after st renewed; st stands down at 3120; then every tk dial fails.
rm -rf "$T/tk" "$T/st"; rm -f "$T"/hub/main.*
trio st 71
t29() { tick "$1" "$2" LEASE_PRIORITY=tk,st LEASE_PRIORITY_DISPATCH=tk,st "${@:3}"; }
t29 st 3000; trio tk 70; t29 st 3060; t29 tk 3079; t29 st 3120
[[ "$(hubh dispatch)" == CLE-002@tk && "$(mirror tk)" == CLE-002@st && "$(mirror st)" == CLE-002@tk ]] &&
  pass "29. setup: tk won the hub row and waits naming st; st stood down" || fail "29. setup: hub $(hubh dispatch) tk=$(mirror tk) st=$(mirror st)"
t29 tk 3130 HUB_DOWN=1
[[ "$(mirror tk)" == CLE-002@st && "$(sentc tk 'CLE-002 :: FLEET LEASE dispatch: you are now ACTIVE')" == 0 ]] &&
  pass "29. CONTROL: inside the wait (51 s) an unreachable tick still names st" || fail "29. early: tk=$(mirror tk) $(cat "$T/tk/sent" 2>&1)"
t29 tk 3139 HUB_DOWN=1
[[ "$(mirror tk)" == CLE-002@tk && "$(sentc tk 'CLE-002 :: FLEET LEASE dispatch: you are now ACTIVE')" == 1 && ! -e "$T/tk/spool/dispatch/fleet.dispatch.handback" ]] &&
  pass "29. the wait over and the hub unreachable: tk names itself and tells its seat ACTIVE once (no split brain)" ||
  fail "29. stuck: tk=$(mirror tk) st=$(mirror st) sent $(cat "$T/tk/sent" 2>&1)"
t29 tk 3200 HUB_DOWN=1
[[ "$(mirror tk)" == CLE-002@tk && "$(sentc tk 'CLE-002 :: FLEET LEASE dispatch: you are now ACTIVE')" == 1 ]] &&
  pass "29. still inside LEASE_STALE of its last renewal: tk keeps it, nothing told twice" || fail "29. hold: tk=$(mirror tk)"
t29 tk 3270 HUB_DOWN=1
[[ "$(mirror tk)" == none@unreachable ]] &&
  pass "29. past LEASE_STALE without a renewal tk demotes itself as before" || fail "29. demote: tk=$(mirror tk)"
# a wait that ends past LEASE_STALE: the row may be st's again, tk keeps the old name
rm -rf "$T/tk" "$T/st"; rm -f "$T"/hub/main.*
trio st 71; t29 st 4000; trio tk 70; t29 st 4060; t29 tk 4079
t29 tk 4300 HUB_DOWN=1
[[ "$(mirror tk)" == CLE-002@st && "$(sentc tk 'CLE-002 :: FLEET LEASE dispatch: you are now ACTIVE')" == 0 ]] &&
  pass "29. a wait that ends past LEASE_STALE keeps naming st" || fail "29. stale: tk=$(mirror tk)"

# --- 30. NO-LOCAL-AGENT with no other fresh box alerts (sat-alone row 10) ---------
B30=1791800000
cat >"$T/bin/alert30" <<'STUB'
#!/bin/sh
echo "$LEASE_MACHINE $HUB_NOW :: $(cat)" >>"$ALERTS"
STUB
chmod +x "$T/bin/alert30"
# t30 <box> <now> [env...]: one tick of the run tag30
t30() { tick "$1" "$2" LEASE_PRIORITY=sx,ox LEASE_BEATS_CMD="$T/bin/beats" BEATS="$T/beats30.$tag30.json" LEASE_HEALTH_TTL=0 \
  LEASE_ALERT=1 LEASE_ALERT_CMD="$T/bin/alert30" ALERTS="$T/alerts30.$tag30" "${@:3}"; }
# r30 <ox counts per 10 min> <tag> [env...]: sx holds both roles, its dispatch seats die, two ticks
r30() {
  local ox="$1"; tag30="$2"; shift 2
  rm -rf "$T/sx" "$T/ox"; rm -f "$T"/hub/main.* "$T/alerts30.$tag30"
  jq -s add <(beats sx $B30 "60,60,60,60,60,60") <(beats ox $B30 "$ox") >"$T/beats30.$tag30.json"
  trio sx 60; trio ox 61
  t30 sx $((B30 + 3000)) "$@"; t30 ox $((B30 + 3001)) "$@"
  kill_agent sx 601; kill_agent sx 602
  t30 sx $((B30 + 3060)) "$@"; t30 sx $((B30 + 3120)) "$@"
}
a30() { cat "$T/alerts30.$1" 2>/dev/null | grep -c 'NO-LOCAL-AGENT dispatch on sx' || true; }
r30 "60,60,60,5,2,1" deg
[[ "$(hubh dispatch)" == CLE-002@sx && "$(logc sx 'NO-LOCAL-AGENT dispatch: this machine holds it')" == 1 && "$(a30 deg)" == 1 &&
   "$(logc sx 'NO-LOCAL-ALERT dispatch: no other fresh box (ox: degraded)')" == 1 &&
   "$(sentc sx 'CLE-001 :: FLEET LEASE ALERT: NO-LOCAL-AGENT dispatch on sx: .*no other box can take it (ox: degraded)')" == 1 ]] &&
  pass "30. the only other box degraded: ONE #alerts post and ONE note to the orch holder, over two ticks" ||
  fail "30. degraded: alerts $(cat "$T/alerts30.deg" 2>&1) sent $(cat "$T/sx/sent" 2>&1) log $(cat "$T/sx/spool/dispatch/lease.log" 2>&1)"
agent sx 601 CLE-002; t30 sx $((B30 + 3180)); kill_agent sx 601; t30 sx $((B30 + 3240))
[[ "$(a30 deg)" == 2 && "$(sentc sx 'CLE-001 :: FLEET LEASE ALERT')" == 2 ]] &&
  pass "30. a seat back, then dead again: a new episode alerts once more" || fail "30. episode: alerts $(cat "$T/alerts30.deg" 2>&1)"
r30 "60,60,60,60,60,60" ok
[[ "$(logc sx 'NO-LOCAL-AGENT dispatch: this machine holds it')" == 1 && "$(a30 ok)" == 0 && "$(sentc sx 'FLEET LEASE ALERT')" == 0 ]] &&
  pass "30. CONTROL: the other box healthy (it can take dispatch at stale): the log line only" || fail "30. healthy: alerts $(cat "$T/alerts30.ok" 2>&1)"
r30 "60,60,60,5,2,1" off LEASE_HEALTH=0
[[ "$(logc sx 'NO-LOCAL-AGENT dispatch: this machine holds it')" == 1 && "$(a30 off)" == 0 && "$(sentc sx 'FLEET LEASE ALERT')" == 0 ]] &&
  pass "30. CONTROL: LEASE_HEALTH=0 (no verdicts): the log line only, as before" || fail "30. no verdicts: alerts $(cat "$T/alerts30.off" 2>&1)"

# --- 31. an epoch-sized hub age is no data (SPL-2654) ----------------------------
# 2026-10-20 01:19Z: "c-001@sat has held the orch lease silent 29874319 min"
# while it was live. The same FA gates the in-place SWITCH; an age below 0 or
# past LEASE_AGE_MAX (1 day) never launches one and is not written as an age.
EPOCHY=1792459140
sw31() {  # sw31 <FA>: one spl_fleet_switch_tick orch, the switch stub logs to $T/sw31.runs
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/sw31/spool" LEASE_PROC_ROOT="$T/sw31/proc" LEASE_NOW=5000 LEASE_STALE=180 \
    LEASE_SWITCH_RUN="$T/bin/sw31" LEASE_SWITCH_SYNC=1 SW31="$T/sw31.runs" FA31="$1" bash -c '
    do_log() { :; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    spl_lease_init >/dev/null 2>&1
    spl_fleet_role_seat() { echo c-001; }; spl_fleet_switch_next() { echo grok; }
    spl_fleet_tier() { echo 1; }; spl_fleet_vendor() { echo claude; }; spl_fleet_vendor_id() { echo g-001; }
    FH=c-001@sat FG=3 FA="$FA31"; spl_fleet_switch_tick orch' >/dev/null 2>&1
}
# the seat has a live process: a switch never moves a seat that is not there (SPL-3345)
agent sw31 900 c-001; printf '#!/bin/sh\necho "$ROLE_FAILOVER_SILENT" >>"$SW31"\n' >"$T/bin/sw31"; chmod +x "$T/bin/sw31"
sw31 "$EPOCHY"; sw31 -5; sw31 86401
[[ ! -s "$T/sw31.runs" ]] && ! grep -qs 'SWITCH orch' "$T/sw31/spool/dispatch/lease.log" &&
  pass "31. an epoch-sized, a negative and a 1-day+ hub age launch no SWITCH" || fail "31. switch on a bogus age: $(cat "$T/sw31.runs" 2>&1) $(cat "$T/sw31/spool/dispatch/lease.log" 2>&1)"
sw31 500
[[ "$(cat "$T/sw31.runs" 2>/dev/null)" == 500 && "$(logc sw31 'SWITCH orch')" == 1 ]] &&
  pass "31. CONTROL: the holder silent 500 s > the 240 s wait launches ONE switch" || fail "31. control switch: $(cat "$T/sw31.runs" 2>&1) $(cat "$T/sw31/spool/dispatch/lease.log" 2>&1)"
agent ex 700 CLE-001; agent ex 701 CLE-002; agent ex 702 CLE-003
echo "CLE-001@sat 5 0" >"$T/hub/main.orch"; echo "CLE-002@sat 5 0" >"$T/hub/main.dispatch"
tick ex "$EPOCHY" LEASE_PRIORITY=sat,ex
read -r h31 a31 s31 _ <"$T/ex/spool/dispatch/fleet.orch.age" 2>/dev/null
[[ "$h31" == CLE-001@sat && "$a31" == - && "$s31" == "$EPOCHY" && "$(logc ex 'AGE-UNKNOWN orch')" == 1 ]] &&
  pass "31. the hub answers age $EPOCHY s: fleet.orch.age holds '-' (no data), logged once" || fail "31. age write: $(cat "$T/ex/spool/dispatch/fleet.orch.age" 2>&1) / $(grep AGE "$T/ex/spool/dispatch/lease.log" 2>&1)"
rm -f "$T"/hub/main.*

# --- 32. a same-box seat move waits out a blip (SPL-3069) ---------------------
rm -rf "$T/pc" "$T/hub" "$T/pane"; mkdir -p "$T/hub" "$T/pc/proc" "$T/pane" "$T/pc/spool/dispatch"
agent pc 100 CLE-001; agent pc 101 CLE-002; agent pc 102 CLE-003
W32="$T/pc/spool/dispatch/wd.CLE-002"
t32() { tick pc "$1" LEASE_PRIORITY=pc,sat "${@:2}"; }
t32 50000
[[ "$(hubh dispatch)" == CLE-002@pc ]] && pass "32. pc's master holds dispatch" || fail "32. setup: hub $(hubh dispatch)"
echo "HIT S5 50050" >"$W32"; t32 50060
[[ "$(hubh dispatch)" == CLE-002@pc && "$(logc pc 'SEAT-HOLD dispatch: CLE-002@pc keeps it')" == 1 &&
   "$(logc pc 'ABLE CLE-002: wd S5: HIT 10s ago (was: able)')" == 1 && "$(sentc pc 'CLE-003 :: FLEET LEASE dispatch: you are now ACTIVE')" == 0 ]] &&
  pass "32. a one-tick S5 HIT on the master moves nothing; the hold and the why are logged" || fail "32. blip: hub $(hubh dispatch): $(cat "$T/pc/spool/dispatch/lease.log")"
echo "OK 50100" >"$W32"; t32 50120
echo "HIT S5 50170" >"$W32"; t32 50180
[[ "$(hubh dispatch)" == CLE-002@pc && "$(logc pc 'SEAT-HOLD dispatch')" == 2 && "$(logc pc 'ABLE CLE-002: able (was: wd S5')" == 1 ]] &&
  pass "32. able again in between: the next HIT starts a new hold" || fail "32. reset: hub $(hubh dispatch): $(cat "$T/pc/spool/dispatch/lease.log")"
t32 50240
[[ "$(hubh dispatch)" == CLE-003@pc && "$(sentc pc 'CLE-003 :: FLEET LEASE dispatch: you are now ACTIVE')" == 1 && "$(logc pc 'ABLE CLE-002: wd S5')" == 2 ]] &&
  pass "32. the HIT on 2 ticks in a row: one move to the failover" || fail "32. sustained: hub $(hubh dispatch): $(cat "$T/pc/spool/dispatch/lease.log")"
echo "OK 50290" >"$W32"; t32 50300
[[ "$(hubh dispatch)" == CLE-003@pc ]] && pass "32. the master able again: the move back waits a tick" || fail "32. back hold: hub $(hubh dispatch)"
t32 50360
[[ "$(hubh dispatch)" == CLE-002@pc && "$(sentc pc 'CLE-003 :: FLEET LEASE dispatch: STANDBY')" == 1 && "$(grep -c 'FLEET dispatch: ' "$T/pc/spool/dispatch/lease.log")" == 3 ]] &&
  pass "32. ... and is made on the 2nd able tick: 2 moves in the episode, not 4" || fail "32. back: hub $(hubh dispatch): $(cat "$T/pc/spool/dispatch/lease.log")"
kill_agent pc 101; t32 50420
[[ "$(hubh dispatch)" == CLE-003@pc ]] && pass "32. a dead master: the failover holds at once" || fail "32. dead: hub $(hubh dispatch)"
agent pc 111 CLE-002; t32 50480; t32 50540
echo "HIT S2 50590" >"$W32"; t32 50600
[[ "$(hubh dispatch)" == CLE-003@pc && "$(logc pc 'ABLE CLE-002: wd S2')" == 1 ]] &&
  pass "32. an S2 (limit) HIT on the master: the failover holds at once" || fail "32. S2: hub $(hubh dispatch): $(cat "$T/pc/spool/dispatch/lease.log")"
rm -f "$W32"; t32 50660; t32 50720
echo "HIT S5 50770" >"$W32"; t32 50780 LEASE_SEAT_HOLD=1
[[ "$(hubh dispatch)" == CLE-003@pc ]] &&
  pass "32. CONTROL: LEASE_SEAT_HOLD=1 moves on the one-tick blip (the old rule)" || fail "32. control: hub $(hubh dispatch): $(cat "$T/pc/spool/dispatch/lease.log")"

# --- 33. one hub stall benches no box (SPL-3196, alerts fix round row 05) -----
# Both boxes beat every 10 s, stop for the same 180 s, then resume. Before the
# gate: both go recovering, no healthy box can post, an undelivered bench per
# box, then "the benched alert could not be delivered" back lines and the
# NO-LOCAL alert of the seatless holder. Now ONE "Hub stall" line, nothing else.
B33=1791900000
# beats33 <box> <from> <to> <gap-from> <gap-to>: a beat every 10 s, none strictly inside the gap
beats33() { jq -nc --arg b "$1" --argjson f "$2" --argjson t "$3" --argjson gs "$4" --argjson ge "$5" \
  '[range($f; $t; 10) | select(. <= $gs or . >= $ge) | {box: $b, e: .}]'; }
# the seatless holder keeps both roles: no stale take-over, no dead-seat handoff (SPL-3345)
t33() { tick "$1" "$2" LEASE_PRIORITY=sx,ox LEASE_BEATS_CMD="$T/bin/beats" BEATS="$T/beats33.$tag33.json" LEASE_HEALTH_TTL=0 \
  LEASE_STALE=99999 LEASE_DEAD_WAIT=99999 LEASE_ALERT=1 LEASE_ALERT_CMD="$T/bin/alert30" ALERTS="$T/alerts33.$tag33" "${@:3}"; }
# r33 <tag> <sx-gap 1|0>: sx holds both roles with no dispatch seat; ox stops at S for 180 s,
# sx too when <sx-gap> is 1; one tick pair before, two in, every 5 min to 37 min after
r33() {
  local S=$((B33 + 2400)) now sg=0; tag33="$1"; [[ "$2" == 1 ]] && sg=$S
  rm -rf "$T/sx" "$T/ox"; rm -f "$T"/hub/main.* "$T/alerts33.$tag33"
  jq -s add <(beats33 sx $B33 $((S + 3000)) $sg $((sg + 180))) <(beats33 ox $B33 $((S + 3000)) $S $((S + 180))) >"$T/beats33.$tag33.json"
  trio sx 60; trio ox 61
  t33 sx $((S - 120)); t33 ox $((S - 119))
  kill_agent sx 601; kill_agent sx 602
  for now in $((S - 60)) $((S + 60)) $((S + 120)) $((S + 240)) $((S + 300)) $(seq $((S + 600)) 300 $((S + 2400))); do
    t33 sx "$now"; t33 ox $((now + 1))
  done
}
c33() { grep -c -- "$2" "$T/alerts33.$1" 2>/dev/null || true; }
iso33() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
r33 stall 1
want33="sx $((B33 + 2640)) :: Hub stall $(iso33 $((B33 + 2400)))..$(iso33 $((B33 + 2580))): box alerts held"
[[ "$(c33 stall ' benched (')" == 0 && "$(c33 stall 'could not be delivered')" == 0 && "$(c33 stall 'NO-LOCAL-AGENT')" == 0 &&
   "$(c33 stall 'Hub stall')" == 1 && "$(wc -l <"$T/alerts33.stall" 2>/dev/null)" == 1 && "$(cat "$T/alerts33.stall")" == "$want33" ]] &&
  pass "33. one 180 s stall of both boxes: 0 bench, 0 undelivered back, 0 NO-LOCAL-AGENT, ONE '$(cut -d: -f3- "$T/alerts33.stall")'" ||
  fail "33. stall: alerts $(cat "$T/alerts33.stall" 2>&1)"
[[ "$(logc sx 'HUB-STALL [0-9]')" == 1 && "$(logc sx 'HUB-STALL over')" == 1 ]] &&
  pass "33. sx logs the stall once and its end once" || fail "33. log: $(grep HUB-STALL "$T/sx/spool/dispatch/lease.log" 2>&1)"
# CONTROL: only ox stops: it is benched and back as before, and the seatless holder alerts
r33 one 0
[[ "$(c33 one 'Hub stall')" == 0 && "$(c33 one '^sx [0-9]* :: Box ox benched (recovering')" == 1 &&
   "$(c33 one '^sx [0-9]* :: Box ox back after 30 healthy min$')" == 1 && "$(c33 one 'NO-LOCAL-AGENT dispatch on sx')" == 1 ]] &&
  pass "33. CONTROL: one box stops alone: benched, back (short line) and the NO-LOCAL alert, as before" ||
  fail "33. control: alerts $(cat "$T/alerts33.one" 2>&1)"

# --- 34. one bench verdict per box (SPL-4200) ---------------------------------
# agree34 VFILE: every box of fleet.bench is in VFILE, healthy there exactly when ok in fleet.bench
agree34() { jq -e -n --slurpfile v "$1" --slurpfile b "$T/hs/spool/dispatch/fleet.bench" \
  '$b[0] | to_entries | length > 0 and all(.value as $s | $v[0][.key] as $x
    | $x != null and (($s == "ok") == ($x.state == "healthy")))' >/dev/null 2>&1; }
# benchf34: every box of fleet.bench.v carries .bench, fleet.bench's value for it
benchf34() { jq -e -n --slurpfile v "$T/hs/spool/dispatch/fleet.bench.v" --slurpfile b "$T/hs/spool/dispatch/fleet.bench" \
  '$v[0] | to_entries | all(.value.bench == $b[0][.key])' >/dev/null 2>&1; }
D34="$T/hs/spool/dispatch"
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"
tick26 hs 1000 "$VOK"; tick26 hs 2000 "$VDEG"
[[ "$(jq -r .hp "$D34/fleet.bench")" == benched && "$(jq -r .hp.state "$D34/fleet.bench.v")" == degraded ]] &&
  agree34 "$D34/fleet.bench.v" && benchf34 &&
  pass "34. a degraded box: fleet.bench benched, fleet.bench.v degraded with bench benched" ||
  fail "34. degraded: bench $(cat "$D34/fleet.bench" 2>&1) v $(cat "$D34/fleet.bench.v" 2>&1)"
VREC34='{"hp":{"state":"recovering","n":40,"need":30,"age":5,"why":"healthy for 90s < hold 1800s"},"hs":{"state":"recovering","n":45,"need":30,"age":3,"why":"healthy for 100s < hold 1800s"}}'
rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts26" "$T/alerts26.tried"; b26 5850 5860
tick26 hs 5000 "$VOK"
tick26 hs 6000 "$VBOTH" "${B26[@]}"
tick26 hs 6100 "$VREC34" "${B26[@]}"
[[ "$(jq -c . "$D34/fleet.bench")" == '{"hp":"ok","hs":"ok"}' &&
   "$(jq -r '[.[] | "\(.state)/\(.stall)/\(.bench)"] | join(" ")' "$D34/fleet.bench.v")" == "healthy/beats/ok healthy/beats/ok" ]] &&
  agree34 "$D34/fleet.bench.v" && benchf34 &&
  pass "34. recovering from a hub stall: both files say ok / healthy (stall beats), one verdict per box" ||
  fail "34. stall: bench $(cat "$D34/fleet.bench" 2>&1) v $(cat "$D34/fleet.bench.v" 2>&1)"
# CONTROL: the raw read (what fleet.bench.v held before) disagrees with fleet.bench here
[[ "$(jq -r .hp.state "$D34/fleet.bench.raw")" == recovering ]] && ! agree34 "$D34/fleet.bench.raw" &&
  pass "34. CONTROL: the raw read says recovering while fleet.bench says ok, and the check refuses it" ||
  fail "34. control: raw $(cat "$D34/fleet.bench.raw" 2>&1)"

# --- 35. one post per bench episode (SPL-5687, alerts panel task 7) -------------
# The panel's proof: bench + back posts per episode = 1 (2 before: a bench post,
# then a back post). The back edits the bench post; a bench over within
# LEASE_ALERT_DEBOUNCE_S (300) posts nothing; 60 min down adds ONE line.
# Verdicts through the health cache (tick26); alert35 prints the msg id of a
# post and records "<op> <msg> :: <text>" (op post when LEASE_ALERT_OP is unset).
cat >"$T/bin/alert35" <<'STUB'
#!/usr/bin/env bash
line=$(cat); op="${LEASE_ALERT_OP:-post}"
[[ "$op" == edit && "${EDIT_FAIL:-0}" == 1 ]] && exit 1
echo "$op ${LEASE_ALERT_MSG:-} :: $line" >>"$ALERTS"
[[ "$op" == post ]] && echo "m-$HUB_NOW"
exit 0
STUB
chmod +x "$T/bin/alert35"
A35=(LEASE_ALERT_CMD="$T/bin/alert35" ALERTS="$T/alerts35" LEASE_ALERT_DEBOUNCE_S=300)
t35() { tick26 hs "$1" "$2" "${A35[@]}" "${@:3}"; }
n35() { local n; n="$(grep -c "^$1 " "$T/alerts35" 2>/dev/null)"; echo "${n:-0}"; }
r35() { rm -rf "$T/hs" "$T/hp"; rm -f "$T/alerts35" "$T/alerts26"; t35 1000 "$VOK"; }
# one episode, 30 min: bench at 2000, still bad at 2300 (posted), back at 3800
r35; t35 2000 "$VBAD"; t35 2299 "$VBAD"; p35a="$(n35 post)"; t35 2300 "$VBAD"; t35 2600 "$VBAD"; t35 3800 "$VBACK"
want35="edit m-2300 :: Box hp benched $(iso33 2000)..$(iso33 3800) (30 min), back after 30 healthy min. Was: Box hp benched (degraded; 3 of 60 heartbeats in 10 min, last 90 s ago) (no new lanes, last for the roles)"
[[ "$p35a" == 0 && "$(n35 post)" == 1 && "$(n35 edit)" == 1 && "$(grep '^edit' "$T/alerts35")" == "$want35" ]] &&
  pass "35. one 30 min episode: bench + back posts = 1 (0 at 299 s, posted at 300 s), the back edits it: '$(cut -d: -f3- <<<"$want35" | cut -c1-70)...'" ||
  fail "35. episode: posts at 299 s $p35a; $(cat "$T/alerts35" 2>&1)"
# a 40 s blip (2026-11-15 09:05Z): benched and back inside the debounce posts nothing
r35; t35 2000 "$VBAD"; t35 2040 "$VBACK"
[[ ! -s "$T/alerts35" && "$(logc hs 'BENCH-BLIP hp benched since')" == 1 ]] &&
  pass "35. a 40 s bench: 0 posts, one BENCH-BLIP log line" || fail "35. blip: $(cat "$T/alerts35" 2>&1)"
# 60 min down: ONE escalation line, not repeated; the back still edits the bench post
r35; t35 2000 "$VBAD"; t35 2300 "$VBAD"; t35 5599 "$VBAD"; p35b="$(n35 post)"; t35 5600 "$VBAD"; t35 6200 "$VBAD"; t35 9000 "$VBACK"
[[ "$p35b" == 1 && "$(n35 post)" == 2 && "$(n35 edit)" == 1 &&
   "$(grep '^post' "$T/alerts35" | sed -n 2p)" == "post  :: Box hp still benched after 1 h 0 min (since $(iso33 2000)): (degraded; 3 of 60 heartbeats in 10 min, last 90 s ago) (no new lanes, last for the roles)" &&
   "$(grep -c '^edit m-2300 :: Box hp benched .* (1 h 56 min), back after' "$T/alerts35")" == 1 ]] &&
  pass "35. 1 h 56 min down: the bench post, ONE escalation at 60 min, the back edits the bench post" ||
  fail "35. escalation: posts before 60 min $p35b; $(cat "$T/alerts35" 2>&1)"
# CONTROL: an edit that fails posts the back line (the episode still gets its end)
r35; t35 2000 "$VBAD"; t35 2300 "$VBAD"; t35 3800 "$VBACK" EDIT_FAIL=1
[[ "$(n35 post)" == 2 && "$(grep '^post' "$T/alerts35" | sed -n 2p)" == "post  :: Box hp back after 30 healthy min" && "$(logc hs 'edit of m-2300 failed')" == 1 ]] &&
  pass "35. CONTROL: the edit fails: the back line is posted instead" || fail "35. edit fails: $(cat "$T/alerts35" 2>&1)"
# CONTROL: LEASE_ALERT_ESCALATE_S=0 never escalates
r35; t35 2000 "$VBAD" LEASE_ALERT_ESCALATE_S=0; t35 2300 "$VBAD" LEASE_ALERT_ESCALATE_S=0; t35 9000 "$VBAD" LEASE_ALERT_ESCALATE_S=0
[[ "$(n35 post)" == 1 ]] && pass "35. CONTROL: LEASE_ALERT_ESCALATE_S=0: 2 h down, the bench post only" || fail "35. no escalation: $(cat "$T/alerts35" 2>&1)"

# --- 36. a message that never rang the pane is no stuck seat (SPL-7518) -------
N=1792000000; L36="$T/pc/spool/c-001/lifetime/poke-ledger.tsv"
rm -rf "$T/pc/spool/c-001"; mkdir -p "$T/act"; echo $((N - 2000)) >"$T/act/360"; idle 360
printf '#!/bin/sh\nexec cat "%s/act/$1"\n' "$T" >"$T/bin/act36"; chmod +x "$T/bin/act36"
T36=(LEASE_ACTIVITY_CMD="$T/bin/act36" LEASE_NOW="$N")
msg pc c-001 $((N - 700)) nopoke
got="$(unit spl_fleet_stuck "c-001 360" "${T36[@]}")"
[[ -z "$got" ]] && pass "36. an idle seat with an UNPOKED unread 700 s old (a --no-poke note) is not stuck" ||
  fail "36. unpoked: '$got'"
msg pc c-001 $((N - 700))
got="$(unit spl_fleet_stuck "c-001 360" "${T36[@]}")"
[[ "$got" == "oldest unread 700s > 600s, idle 2000s" ]] &&
  pass "36. CONTROL: the same message with a poke row is stuck ($got)" || fail "36. poked: '$got'"
mv "$L36" "$L36.1"
got="$(unit spl_fleet_stuck "c-001 360" "${T36[@]}")"
[[ "$got" == "oldest unread 700s > 600s, idle 2000s" ]] &&
  pass "36. CONTROL: its poke row rotated into poke-ledger.tsv.1 still counts" || fail "36. rotated: '$got'"
rm -f "$L36.1"; printf 'poke\t%s000\tc-001\t-\t-\t-\t6\tsend\t-\n' $((N - 710)) >"$L36"
got="$(unit spl_fleet_stuck "c-001 360" "${T36[@]}")"
[[ -z "$got" ]] && pass "36. an id-less ring BEFORE the message arrived does not count" || fail "36. ring before: '$got'"
printf 'poke\t%s000\tc-001\t-\t-\t-\t6\tsend\t-\n' $((N - 580)) >>"$L36"
got="$(unit spl_fleet_stuck "c-001 360" "${T36[@]}")"
[[ "$got" == "oldest unread 700s > 600s, idle 2000s" ]] &&
  pass "36. CONTROL: an id-less ring (--poke-only, even refused) AFTER it arrived counts" || fail "36. ring after: '$got'"
rm -rf "$T/pc/spool/c-001"; rm -f "$T/pane/360" "$T/act/360"

echo
(( fails == 0 )) && { echo "PASS: all fleet-lease-bench.tst.sh assertions"; exit 0; }
echo "FAIL: $fails fleet-lease-bench.tst.sh assertion(s)"; exit 1
