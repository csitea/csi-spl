#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the per-box CPU guard (SPL-7426; owner HUM-10 2026-12-08: "this box
# must not overreach more than 80 %"): src/bash/scripts/cpu-guard-cron.sh and
# the one switch it sets in src/bash/scripts/cron-no-stack.sh. Hermetic: a
# stubbed /proc/stat, a scratch guard dir, cordon dir, box.env and cnf, a stub
# spool-send that only counts.
#   1. under the band: OK, no switch, no cordon, no note
#   2. over the band: the switch lists the cnf's shed_jobs, a by=cpu-guard
#      cordon, ONE note to the orchestrator
#   3. still over: no second note, the cordon is renewed
#   4. between high - hysteresis and high: still shed (no flapping)
#   5. under high - hysteresis: UNDO: switch and cordon gone, one note
#   6. someone else's cordon is never written over nor lifted
#   7. the band: none = unguarded; box.env SPOOL_BOX_CPU_HIGH_PCT; the cnf
#      high_pct_by_box; the env wins; a bad band exits 2; DRY_RUN=1 changes
#      nothing, its own sample included
#   8. cron-no-stack.sh: a named job is shed (SHED line, exit 0, not run), by
#      its own path or as `/bin/bash <script>`; an unnamed job runs; the guard
#      itself is never shed; no switch file: the job runs
#   9. a steady tick (under the band, cnf cached) execs none of the counted
#      commands: its one sample is a bash read of /proc/stat
#  10. a tick under CPU_GUARD_MIN_GAP_S (30) after the last sample gives no
#      verdict and keeps that sample (a hand run seconds after the cron's)
#  11. the real manifest and cnf: every `* * * * *` row is in shed_jobs or on
#      the test's KEEP list with its reason, never both (r18-01); the real cnf
#      sets max_shed_min (1..1440) for dev and prd (SPL-7974); under the real
#      shed list the archived-seats-tick row still runs (SPL-9614)
#  12. UNDO waits for undo_after_samples (3) ticks in a row under the low
#      mark (SPL-8027): one low sample then one over high is no UNDO and no
#      second SHED; N-1 under then one between the marks resets the count;
#      DRY_RUN=1 writes no counter; the band gone still UNDOes at once; a bad
#      count exits 2
#  13. the maximum shed time (SPL-7974): the switch's header carries the cnf's
#      max_shed_min as max_shed_s; a bad one exits 2. cron-no-stack.sh runs a
#      shed job once when its lock's last start= is max_shed_s old or more (a
#      SHED-OVERDUE line), else sheds it as before; 120 shed minutes run the
#      agy sync 2 times at max 60 min, 0 times at max 0 (today's: no maximum)
#  14. cron's PATH (/usr/bin:/bin, no /usr/local/bin; SPL-8284): yq only in
#      a known install dir (CPU_GUARD_YQ_DIRS plays /usr/local/bin) is found,
#      the cnf is read and the SHED names its shed_jobs; no yq anywhere: a
#      WARN line and ONE note to the orchestrator, not one per tick
#  15. someone else's cordon past its until= (SPL-8340), or with no
#      until=<epoch>, is none, as the cordon readers count it: a SHED replaces
#      it with the guard's own, which the UNDO lifts; one still live is kept
#      (case 6)
#  16. the release gap and the UNDO count per box, like the high mark: the
#      first set wins, CPU_GUARD_HYSTERESIS_PCT / CPU_GUARD_UNDO_AFTER (env) >
#      box.env SPOOL_BOX_CPU_HYSTERESIS_PCT / SPOOL_BOX_CPU_UNDO_AFTER > cnf
#      hysteresis_pct_by_box / undo_after_samples_by_box .<box> (<env> over
#      all) > cnf hysteresis_pct / undo_after_samples > 10 / 3. A box with its
#      own 5 / 2 at high 62 releases under 57 after 2 ticks; a box without
#      keeps 52 after 3; a bad box.env gap exits 2
#  17. SPL-8684: a cordon the guard newly set or lifted is published once, at
#      once (a stub counts): the SHED and the UNDO, a spawn-wait or an expired
#      one replaced; never a renewal, someone else's kept, a dry run. A publish
#      that fails or hangs: exit 0, the cordon file is there. No stub: the real
#      spl_box_cordon_publish, on cron's PATH, puts cordon= in the BOX-0 row
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
G="$PROJ_ROOT/src/bash/scripts/cpu-guard-cron.sh"
CNS="$PROJ_ROOT/src/bash/scripts/cron-no-stack.sh"
[ -f "$G" ] || { fail "no $G"; echo "FAIL: 1 cpu-guard.tst.sh assertion(s)"; exit 1; }

cnf="$T/cnf"; mkdir -p "$cnf"
cat >"$cnf/all.env.yaml" <<'EOF'
env:
  box:
    cpu_guard:
      high_pct_by_box: {}
      hysteresis_pct: 10
      cordon_min: 10
      max_shed_min: 60
      shed_jobs: [job-a-cron.sh, job-b-cron.sh]
EOF
printf 'env:\n  box:\n    cpu_guard:\n      high_pct_by_box: {boxc: 60}\n' >"$cnf/prd.env.yaml"
cat >"$T/send.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SEND_LOG"
EOF
: >"$T/send.log"
printf '#!/usr/bin/env bash\necho "$SPOOL_DESK_BOX" >>%q\necho told\n' "$T/pub.log" >"$T/pub.sh"; : >"$T/pub.log"
pubs() { grep -cx "$1" "$T/pub.log"; }

# tick NAME USER% SYS% [env...]: one guard tick of box NAME after a minute at
# USER% user and SYS% system; the stat file only grows, as /proc/stat does
# (its counters live in a file: a tick often runs inside $( )).
tick() {
  local b="$1" us="$2" sy="$3"; shift 3
  local u=0 s=0 i=0
  [ -f "$T/$b.cnt" ] && read -r u s i <"$T/$b.cnt"
  u=$((u + us)); s=$((s + sy)); i=$((i + 100 - us - sy)); echo "$u $s $i" >"$T/$b.cnt"
  printf 'cpu  %s 0 %s %s 0 0 0 0 0 0\ncpu0 1 1 1 1 0 0 0 0 0 0\n' "$u" "$s" "$i" >"$T/$b.stat"
  env SPOOL_ROOT="$T/spool-$b" CPU_GUARD_DIR="$T/g-$b" CPU_GUARD_STAT="$T/$b.stat" \
    CPU_GUARD_CNF_DIR="$cnf" CPU_GUARD_ENV=prd CPU_GUARD_CORDON_DIR="$T/cordon" \
    SPOOL_BOX_ENV="$T/$b.box.env" SPOOL_DESK_BOX="$b" CPU_GUARD_ALERT_SEND_BIN="$T/send.sh" \
    CPU_GUARD_ALERT_FROM=c-999 SEND_LOG="$T/send.log" CPU_GUARD_MIN_GAP_S=0 CPU_GUARD_PUBLISH_BIN="$T/pub.sh" "$@" bash "$G" 2>&1
}
notes() { local n=0 l; while IFS= read -r l; do [[ "$l" == *"--task cpu-guard-$1 "* ]] && n=$((n + 1)); done <"$T/send.log"; echo "$n"; }

# --- 1..5: box boxa, band 80 from the env ------------------------------------
B=boxa; H=(CPU_GUARD_HIGH_PCT=80)
tick $B 10 10 "${H[@]}" >/dev/null   # the first sample
out="$(tick $B 30 20 "${H[@]}")"
[[ "$out" == *"OK boxa us+sy 50% <= 80% (env)"* && ! -e "$T/g-$B/shed" && ! -e "$T/cordon/$B" && "$(notes $B)" == 0 ]] &&
  pass "1 under the band: OK, no switch, no cordon, no note" || fail "1 under the band: $out"

out="$(tick $B 60 30 "${H[@]}")"
mapfile -t L <"$T/g-$B/shed" 2>/dev/null
[[ "$out" == *"SHED boxa us+sy 90% > 80% (env)"* && "${L[0]:-}" == "# by=cpu-guard box=boxa"* &&
   "${L[0]:-}" == *" max_shed_s=3600" &&
   "${L[1]:-}" == job-a-cron.sh && "${L[2]:-}" == job-b-cron.sh && ${#L[@]} == 3 ]] &&
  pass "2 over the band: the switch lists the cnf's shed_jobs" || fail "2 the switch: $out / ${L[*]:-no file}"
read -r c1 <"$T/cordon/$B" 2>/dev/null || c1=""
[[ "$c1" =~ ^until=([0-9]+)\ at=.*\ by=cpu-guard\ min=10$ ]] && u1="${BASH_REMATCH[1]}" &&
  pass "2 over the band: a by=cpu-guard cordon of 10 min" || { u1=0; fail "2 the cordon: '$c1'"; }
[[ "$(notes $B)" == 1 ]] && grep -q -- "--to orchestrator --kind note" "$T/send.log" &&
  pass "2 over the band: one note to the orchestrator" || fail "2 notes: $(notes $B) ($(cat "$T/send.log"))"

sed -i "1s/until=[0-9]*/until=$((u1 - 5))/" "$T/cordon/$B"
out="$(tick $B 70 25 "${H[@]}")"
read -r c2 <"$T/cordon/$B"
[[ "$out" == *"still shed"* && "$(notes $B)" == 1 && "$c2" =~ ^until=([0-9]+) && ${BASH_REMATCH[1]} -ge $u1 ]] &&
  pass "3 still over: no second note, the cordon is renewed" || fail "3 still over: $out / notes $(notes $B) / $c2"

out="$(tick $B 50 25 "${H[@]}")"
[[ "$out" == *"75% not under 70% yet: still shed"* && -e "$T/g-$B/shed" && "$(notes $B)" == 1 ]] &&
  pass "4 at 75 % (between 70 and 80): still shed" || fail "4 no flapping: $out"

out="$(tick $B 40 20 "${H[@]}")"; out2="$(tick $B 40 20 "${H[@]}")"
[[ "$out" == *"60% under 70% 1/3: still shed"* && "$out2" == *"under 70% 2/3: still shed"* && -e "$T/g-$B/shed" && -e "$T/cordon/$B" && "$(notes $B)" == 1 ]] &&
  pass "5 under 70 % for 2 ticks of 3: still shed, counted, no note" || fail "5 counting: $out / $out2 / notes $(notes $B)"
out="$(tick $B 40 20 "${H[@]}")"
[[ "$out" == *"UNDO us+sy 60% < 70%"*"3 ticks in a row"* && ! -e "$T/g-$B/shed" && ! -e "$T/cordon/$B" && ! -e "$T/g-$B/under" && "$(notes $B)" == 2 ]] &&
  pass "5 the 3rd tick in a row under 70 %: UNDO, switch, cordon and count gone, one note" || fail "5 undo: $out / notes $(notes $B)"

# --- 6: someone else's cordon -------------------------------------------------
B=boxb; H=(CPU_GUARD_HIGH_PCT=80 CPU_GUARD_UNDO_AFTER=1); mkdir -p "$T/cordon"
printf 'until=%s at=x by=c-001 min=240\n' "$((EPOCHSECONDS + 9999))" >"$T/cordon/$B"
cp "$T/cordon/$B" "$T/other"
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 80 15 "${H[@]}" >/dev/null; tick $B 10 10 "${H[@]}" >/dev/null
cmp -s "$T/cordon/$B" "$T/other" && [[ ! -e "$T/g-$B/shed" ]] &&
  pass "6 a cordon set by someone else is kept through shed and undo" || fail "6 the other cordon: $(cat "$T/cordon/$B" 2>&1)"
B=boxw; printf 'until=%s at=x by=c-001 min=2 reason=spawn-wait\n' "$((EPOCHSECONDS + 9999))" >"$T/cordon/$B"
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 80 15 "${H[@]}" >/dev/null
[[ "$(cat "$T/cordon/$B" 2>&1)" == *" by=cpu-guard min="* ]] &&
  pass "6 a live spawn-wait cordon is replaced by the guard's own (SPL-9542: the placer lifts a spawn-wait)" || fail "6 spawn-wait: $(cat "$T/cordon/$B" 2>&1)"

# --- 7: where the band comes from ---------------------------------------------
B=boxn
tick $B 10 10 >/dev/null; out="$(tick $B 90 9)"
[[ "$out" == *"unguarded (no band"* && ! -e "$T/g-$B/shed" ]] && pass "7 no band: unguarded at 99 %" || fail "7 no band: $out"
B=boxenv; printf 'SPOOL_DESK_BOX=boxenv\nSPOOL_BOX_CPU_HIGH_PCT="70"\n' >"$T/$B.box.env"
tick $B 10 10 >/dev/null; out="$(tick $B 60 15)"
[[ "$out" == *"75% > 70% (box.env)"* && -e "$T/g-$B/shed" ]] && pass "7 box.env SPOOL_BOX_CPU_HIGH_PCT is the band" || fail "7 box.env: $out"
out="$(tick $B 60 15 CPU_GUARD_HIGH_PCT=90 CPU_GUARD_UNDO_AFTER=1)"
[[ "$out" == *"UNDO"* ]] && pass "7 the env band wins over box.env (75 % < 80 %: undone)" || fail "7 env wins: $out"
B=boxc
tick $B 10 10 >/dev/null; out="$(tick $B 50 15)"
[[ "$out" == *"65% > 60% (cnf)"* ]] && pass "7 the cnf's high_pct_by_box.<box> is the band" || fail "7 cnf: $out"
B=boxd; tick $B 10 10 >/dev/null; out="$(tick $B 50 15 CPU_GUARD_HIGH_PCT=abc)"; rc=$?
[[ "$out" == *"FATAL a band must be 1..100"* ]] && pass "7 a bad band is refused" || fail "7 bad band (rc $rc): $out"
B=boxr; tick $B 10 10 >/dev/null; cp "$T/g-$B/stat" "$T/s0"
out="$(tick $B 80 15 CPU_GUARD_HIGH_PCT=80 DRY_RUN=1)"
[[ "$out" == *"WOULD SHED"* && ! -e "$T/g-$B/shed" && ! -e "$T/cordon/$B" ]] && cmp -s "$T/g-$B/stat" "$T/s0" &&
  pass "7 DRY_RUN=1 says WOULD SHED and writes nothing, its sample included" || fail "7 dry run: $out"

# --- 8: the switch in cron-no-stack.sh ----------------------------------------
sw="$T/switch"; printf '# by=cpu-guard\njob-a-cron.sh\ncpu-guard-cron.sh\n' >"$sw"
for j in job-a-cron.sh job-b-cron.sh cpu-guard-cron.sh; do printf '#!/usr/bin/env bash\necho RAN %s\n' "$j" >"$T/$j"; chmod +x "$T/$j"; done
cns() { env SPOOL_ROOT="$T/spool-cns" CRON_NO_STACK_SHED_FILE="$sw" CRON_NO_STACK_ALERT_SEND_BIN=none bash "$CNS" "$T/locks/$1.lock" "${@:2}" 2>&1; }
# a and a2 started a minute ago: not overdue (13 covers an overdue or unrecorded start)
mkdir -p "$T/locks"; for k in a a2; do printf 'pid=1 start=%s job=job-a-cron.sh\n' "$((EPOCHSECONDS - 60))" >"$T/locks/$k.lock"; done
out="$(cns a "$T/job-a-cron.sh")"; rc=$?
[[ $rc == 0 && "$out" == *"SHED job-a-cron.sh"* && "$out" != *RAN* ]] && pass "8 a job the switch names is shed: SHED, exit 0, not run" || fail "8 shed by path (rc $rc): $out"
out="$(cns a2 /bin/bash "$T/job-a-cron.sh")"
[[ "$out" == *"SHED job-a-cron.sh"* && "$out" != *RAN* ]] && pass "8 also as \`/bin/bash <script>\` (the box-cron line)" || fail "8 shed as bash arg: $out"
out="$(cns b /bin/bash "$T/job-b-cron.sh")"
[[ "$out" == *"RAN job-b-cron.sh"* ]] && pass "8 a job the switch does not name runs" || fail "8 unnamed job: $out"
out="$(cns g /bin/bash "$T/cpu-guard-cron.sh")"
[[ "$out" == *"RAN cpu-guard-cron.sh"* ]] && pass "8 the guard itself is never shed" || fail "8 guard shed: $out"
rm -f "$sw"; out="$(cns a3 "$T/job-a-cron.sh")"
[[ "$out" == *"RAN job-a-cron.sh"* ]] && pass "8 no switch file: the job runs" || fail "8 no switch: $out"

# --- 9: the fork cost of a steady tick ----------------------------------------
shims="$T/shims"; mkdir -p "$shims"; : >"$T/shim.log"
for b in cat date sed awk grep head tail cut mkdir mv rm yq hostname stat; do
  r="$(command -v "$b")" || continue
  printf '#!/bin/sh\necho %s >>"%s"\nexec %s "$@"\n' "$b" "$T/shim.log" "$r" >"$shims/$b"; chmod +x "$shims/$b"
done
B=boxsteady; H=(CPU_GUARD_HIGH_PCT=80)
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 20 10 "${H[@]}" >/dev/null
: >"$T/shim.log"; out="$(tick $B 20 10 "${H[@]}" PATH="$shims:$PATH")"
PATH="$shims:$PATH" date >/dev/null
n=0; while IFS= read -r l; do n=$((n + 1)); done <"$T/shim.log"
[[ "$out" == *"OK boxsteady us+sy 30%"* && "$n" == 1 ]] &&
  pass "9 a steady tick execs none of the counted commands (control: the date after it is counted)" ||
  fail "9 a steady tick exec'd $((n - 1)) counted command(s): $(tr '\n' ' ' <"$T/shim.log") / $out"

# --- 10: a tick too soon after the last one -----------------------------------
B=boxt; H=(CPU_GUARD_HIGH_PCT=80)
tick $B 10 10 "${H[@]}" >/dev/null; cp "$T/g-$B/stat" "$T/t0"
out="$(tick $B 95 5 "${H[@]}" CPU_GUARD_MIN_GAP_S=30)"
[[ "$out" == *"(< 30 s): no verdict this tick, it is kept"* && ! -e "$T/g-$B/shed" ]] && cmp -s "$T/g-$B/stat" "$T/t0" &&
  pass "10 a tick under 30 s after the last sample: no verdict, the sample kept" || fail "10 too soon: $out"

# --- 11: every every-minute row of the manifest is shed or kept ---------------
# The real box-crons.manifest and cnf (r18-01): a new `* * * * *` row is in
# shed_jobs or on KEEP with its reason, else it is silently never shed. The
# rows are read the way box_crons_read_manifest does (`|` fields, trimmed).
declare -A KEEP=(
  [cpu-guard-cron.sh]="the guard itself: it must run to undo the shed"
  [uplink-probe-cron.sh]="keeps the box reachable: the uplink verdict"
  [reverse-tunnel-cron.sh]="keeps the box reachable: the tunnel back in"
  [rel-box-beat-cron.sh]="the box's beat: without it the box reads dead"
  [agent-login-check-cron.sh]="the Claude login is renewed in its last 20 min only: shed then, the whole fleet's login ends (SPL-9237)"
  [archived-seats-tick-cron.sh]="closing an archived discussion's agents, 30 s after the archive, is what lowers the load (SPL-9614)"
  [scheduled-prompts.sh]="the owner's 5-min rebase order; a run with nothing due sends nothing, and it wakes at most 8 agents (SPL-9915)"
  [accepted-close-cron.sh]="closing the accepted seats is what lowers the load (SPL-9987)"
  [work-window-cron.sh]="closing the lanes a work window holds is what lowers the load; shed, they run on into the window (SPL-10332)"
  [orch-watch-cron.sh]="an overloaded box still has to see that no orchestrator runs"
  [lane-rebase-tick.sh]="a busy box is where branches wait: shed, no lane was rebased for up to max_shed_min (SPL-9520)"
)
man="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"; cnfd="$APP_ROOT/csi-spl-cnf/csi-spl"
for e in dev prd; do
  # shellcheck disable=SC2016 # yq's own $i
  mapfile -t SJ < <(yq ea -r '. as $i ireduce ({}; . * $i) | .env.box.cpu_guard.shed_jobs // [] | .[]' \
    "$cnfd/all.env.yaml" "$cnfd/$e.env.yaml" 2>/dev/null)
  declare -A SHED=(); for j in "${SJ[@]}"; do SHED[$j]=1; done
  miss=(); both=(); ns=0; nk=0; seen=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    IFS='|' read -r name sched script _ <<<"$line"
    read -r -a f <<<"$sched"; [[ "${f[*]}" == "* * * * *" ]] || continue
    read -r name <<<"$name"; read -r script <<<"$script"; j="${script##*/}"; seen+=("$j")
    if [[ -n "${SHED[$j]:-}" && -n "${KEEP[$j]:-}" ]]; then both+=("$name ($j)")
    elif [[ -n "${SHED[$j]:-}" ]]; then ns=$((ns + 1))
    elif [[ -n "${KEEP[$j]:-}" ]]; then nk=$((nk + 1))
    else miss+=("$name ($j)"); fi
  done <"$man"
  stale=(); for j in "${!KEEP[@]}"; do [[ " ${seen[*]} " == *" $j "* ]] || stale+=("$j"); done
  [[ ${#SJ[@]} -gt 0 && ${#miss[@]} == 0 && ${#both[@]} == 0 && ${#stale[@]} == 0 ]] &&
    pass "11 $e: each of the ${#seen[@]} every-minute rows is shed ($ns) or kept with its reason ($nk)" ||
    fail "11 $e: in neither shed_jobs nor KEEP: ${miss[*]:-none}; in both: ${both[*]:-none}; KEEP not an every-minute row: ${stale[*]:-none}; shed_jobs read: ${#SJ[@]}"
  unset SHED
  # SPL-9614: over the band, with the real shed list, the archive's tick still runs
  mkdir -p "$T/k11"; printf '%s\n' "${SJ[@]}" >"$T/k11/shed"; : >"$T/k11/ran"
  for j in archived-seats-tick-cron.sh paused-seats-free-cron.sh; do
    printf '#!/bin/bash\necho %s >>%q\n' "$j" "$T/k11/ran" >"$T/k11/$j"
    date +"pid=1 start=%s job=bash" >"$T/k11/$j.lock"
    CRON_NO_STACK_SHED_FILE="$T/k11/shed" bash "$PROJ_ROOT/src/bash/scripts/cron-no-stack.sh" "$T/k11/$j.lock" /bin/bash "$T/k11/$j" >/dev/null 2>&1
  done
  [[ "$(cat "$T/k11/ran")" == archived-seats-tick-cron.sh ]] && pass "11 $e: under the real shed list archived-seats-tick runs, paused-seats-free (control) does not" ||
    fail "11 $e: ran under the shed: $(paste -sd' ' "$T/k11/ran")"
  ms="$(yq ea -r '. as $i ireduce ({}; . * $i) | .env.box.cpu_guard.max_shed_min // ""' \
    "$cnfd/all.env.yaml" "$cnfd/$e.env.yaml" 2>/dev/null)"
  [[ "$ms" =~ ^[0-9]{1,4}$ ]] && ((ms >= 1 && ms <= 1440)) &&
    pass "11 $e: the cnf sets max_shed_min $ms: a shed job runs at least once per $ms min" ||
    fail "11 $e: env.box.cpu_guard.max_shed_min is '$ms', not 1..1440"
done

# --- 11b: the switch the real cnf makes never stops the lane rebase tick -----
# SPL-9520 (owner HUM-10, t1 91e93445: rebasing every 5 min until the branch
# is merged): with lane-rebase-tick.sh in shed_jobs (59781b7db) a box over its
# band skipped every tick, exactly where branches wait. The switch as the
# guard writes it from the real cnf, then the box-cron row's command form.
for e in dev prd; do
  # shellcheck disable=SC2016 # yq's own $i
  { echo "# by=cpu-guard box=t max_shed_s=3600"
    yq ea -r '. as $i ireduce ({}; . * $i) | .env.box.cpu_guard.shed_jobs // [] | .[]' "$cnfd/all.env.yaml" "$cnfd/$e.env.yaml"; } >"$T/real-switch.$e"
  mkdir -p "$T/lrt" "$T/locks"; printf '#!/usr/bin/env bash\necho RAN lane-rebase-tick.sh\n' >"$T/lrt/lane-rebase-tick.sh"
  printf 'pid=1 start=%s job=lane-rebase-tick.sh\n' "$((EPOCHSECONDS - 60))" >"$T/locks/lrt-$e.lock"
  out="$(env SPOOL_ROOT="$T/spool-cns" CRON_NO_STACK_SHED_FILE="$T/real-switch.$e" CRON_NO_STACK_ALERT_SEND_BIN=none \
    bash "$CNS" "$T/locks/lrt-$e.lock" /bin/bash "$T/lrt/lane-rebase-tick.sh" 2>&1)"
  [[ "$out" == *"RAN lane-rebase-tick.sh"* && "$out" != *SHED* ]] &&
    pass "11b $e: a box over its band still runs the lane rebase tick" || fail "11b $e: the guard's switch stops the lane rebase tick: $out"
done

# --- 12: UNDO only after undo_after_samples ticks in a row under low ----------
# 2026-12-15 one box flipped SHED/UNDO 11 times in 97 min, three UNDOs lasting
# 1-2 min, each one a window to place a lane on a box still at its band.
B=boxf; H=(CPU_GUARD_HIGH_PCT=80)
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 30 "${H[@]}" >/dev/null
out="$(tick $B 30 20 "${H[@]}")"; out2="$(tick $B 60 30 "${H[@]}")"
[[ "$out" != *UNDO* && "$out2" == *"still shed"* && -e "$T/g-$B/shed" && "$(notes $B)" == 1 && ! -e "$T/g-$B/under" ]] &&
  pass "12 one tick under 70 % then one over 80 %: no UNDO, no second SHED, one note, the count reset" ||
  fail "12 flap: $out / $out2 / notes $(notes $B) (want 1)"
B=boxg; H=(CPU_GUARD_HIGH_PCT=80)
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 30 "${H[@]}" >/dev/null
tick $B 30 20 "${H[@]}" >/dev/null; tick $B 30 20 "${H[@]}" >/dev/null
out="$(tick $B 50 25 "${H[@]}")"; out2="$(tick $B 30 20 "${H[@]}")"
[[ "$out" == *"75% not under 70% yet: still shed"* && "$out2" == *"under 70% 1/3: still shed"* && -e "$T/g-$B/shed" && "$(notes $B)" == 1 ]] &&
  pass "12 2 of 3 under 70 %, then 75 %: no UNDO, the count starts again at 1" || fail "12 reset between the marks: $out / $out2 / notes $(notes $B)"
B=boxh; H=(CPU_GUARD_HIGH_PCT=80)
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 30 "${H[@]}" >/dev/null
out="$(tick $B 30 20 "${H[@]}" DRY_RUN=1)"
[[ "$out" == *"under 70% 1/3: still shed"* && ! -e "$T/g-$B/under" ]] && pass "12 DRY_RUN=1 counts in its line and writes no counter" || fail "12 dry run counter: $out"
out="$(tick $B 30 20 "${H[@]}" CPU_GUARD_UNDO_AFTER=1 DRY_RUN=1)"
[[ "$out" == *"WOULD UNDO"* && -e "$T/g-$B/shed" ]] && pass "12 DRY_RUN=1 at the count: WOULD UNDO, the switch kept" || fail "12 dry run undo: $out"
tick $B 30 20 "${H[@]}" >/dev/null
out="$(tick $B 30 20)"
[[ "$out" == *"UNDO the band is gone"* && ! -e "$T/g-$B/shed" && ! -e "$T/g-$B/under" ]] &&
  pass "12 the band gone while shed (count 1 of 3): UNDO at once" || fail "12 band gone: $out"
cnf2="$T/cnf2"; mkdir -p "$cnf2"; sed 's/cordon_min: 10/cordon_min: 10\n      undo_after_samples: 2/' "$cnf/all.env.yaml" >"$cnf2/all.env.yaml"
B=boxk; H=(CPU_GUARD_HIGH_PCT=80 CPU_GUARD_CNF_DIR="$cnf2")
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 30 "${H[@]}" >/dev/null
out="$(tick $B 30 20 "${H[@]}")"; out2="$(tick $B 30 20 "${H[@]}")"
[[ "$out" == *"under 70% 1/2: still shed"* && "$out2" == *"UNDO"*"2 ticks in a row"* ]] &&
  pass "12 the cnf's undo_after_samples (2) is the count" || fail "12 cnf count: $out / $out2"
B=boxi; tick $B 10 10 >/dev/null; out="$(tick $B 30 20 CPU_GUARD_HIGH_PCT=80 CPU_GUARD_UNDO_AFTER=0)"; rc=$?
[[ $rc == 2 && "$out" == *"FATAL"*"undo_after_samples"* ]] && pass "12 a bad undo_after_samples (0) is refused, exit 2" || fail "12 bad count (rc $rc): $out"

# --- 13: the maximum shed time (SPL-7974) -------------------------------------
cnf3="$T/cnf3"; mkdir -p "$cnf3"
sed 's/max_shed_min: 60/max_shed_min: abc/' "$cnf/all.env.yaml" >"$cnf3/all.env.yaml"
B=boxm; tick $B 10 10 CPU_GUARD_HIGH_PCT=80 >/dev/null
out="$(tick $B 80 15 CPU_GUARD_HIGH_PCT=80 CPU_GUARD_CNF_DIR="$cnf3")"; rc=$?
[[ $rc == 2 && "$out" == *"max_shed_min='abc'"* && ! -e "$T/g-$B/shed" ]] &&
  pass "13 a bad max_shed_min is refused (exit 2), nothing shed" || fail "13 bad max_shed_min (rc $rc): $out"

agy="$T/agy-cred-sync-cron.sh"; printf '#!/usr/bin/env bash\necho RAN agy\n' >"$agy"; chmod +x "$agy"
mkdir -p "$T/locks"; lk="$T/locks/agy.lock"
# rec AGE: the lock record of a run that started AGE s ago (the wrapper's form)
rec() { printf 'pid=1 start=%s job=agy-cred-sync-cron.sh pgid=1 st=1\n' "$((EPOCHSECONDS - $1))" >"$lk"; }
# sw MAX: the switch as the guard writes it, max_shed_s=MAX ("" = no field)
swm() { printf '# by=cpu-guard box=boxm at=x pct=95 high=80%s\nagy-cred-sync-cron.sh\n' "${1:+ max_shed_s=$1}" >"$sw"; }
swm 3600; rec 3540; out="$(cns agy /bin/bash "$agy")"
[[ "$out" == *"SHED agy-cred-sync-cron.sh"* && "$out" != *RAN* ]] &&
  pass "13 a shed job that started 3540 s ago is shed, as today (max 3600 s)" || fail "13 recent start: $out"
rec 3600; out="$(cns agy /bin/bash "$agy")"; read -r r <"$lk"
[[ "$out" == *"SHED-OVERDUE agy-cred-sync-cron.sh"* && "$out" == *"RAN agy"* && "$r" =~ start=([0-9]+) ]] &&
  ((EPOCHSECONDS - BASH_REMATCH[1] < 60)) &&
  pass "13 started 3600 s ago: SHED-OVERDUE, it runs once, its record is new" || fail "13 overdue: $out / $r"
out="$(cns agy /bin/bash "$agy")"
[[ "$out" == *"SHED agy-cred-sync-cron.sh"* && "$out" != *RAN* ]] &&
  pass "13 the next start after that run is shed again" || fail "13 shed again: $out"
rm -f "$lk"; out="$(cns agy /bin/bash "$agy")"
[[ "$out" == *"SHED-OVERDUE"* && "$out" == *"RAN agy"* ]] &&
  pass "13 a shed job with no start on record runs once" || fail "13 no record: $out"
swm ""; rec 7200; out="$(cns agy /bin/bash "$agy")"
[[ "$out" == *"SHED-OVERDUE"* && "$out" == *"RAN agy"* ]] &&
  pass "13 a switch with no max_shed_s (an older guard's) takes 3600 s" || fail "13 default max: $out"

# sustained load: 120 shed minutes, one start a minute; each minute is played
# by moving the record's start= 60 s back (the clock the wrapper reads stays)
sustained() {
  local m n=0 r st
  swm "$1"; rec 0
  for ((m = 1; m <= 120; m++)); do
    IFS= read -r r <"$lk"; [[ "$r" =~ start=([0-9]+) ]] && st="${BASH_REMATCH[1]}"
    printf '%s\n' "${r/start=$st/start=$((st - 60))}" >"$lk"
    [[ "$(cns agy /bin/bash "$agy")" == *"RAN agy"* ]] && n=$((n + 1))
  done
  echo "$n"
}
n="$(sustained 3600)"
[[ "$n" == 2 ]] && pass "13 sustained load, 120 shed minutes, max 60 min: the agy sync ran $n times" ||
  fail "13 sustained load at max 60 min: the agy sync ran $n times, want 2"
n="$(sustained 0)"
[[ "$n" == 0 ]] && pass "13 sustained load, max_shed_s=0 (no maximum, today's): ran $n times" ||
  fail "13 sustained load at max 0: ran $n times, want 0"

# --- 14: cron's PATH has no /usr/local/bin (SPL-8284) --------------------------
# one box, 2026-12-14..17: root's crontab sets no PATH, cron's /usr/bin:/bin misses
# /usr/local/bin/yq, so `command -v yq` failed every minute: no cnf, every
# SHED '<no job>'. The cron PATH here holds only what the guard execs, no yq.
cronp="$T/cronpath"; ulb="$T/ulb"; mkdir -p "$cronp" "$ulb" "$T/noyq"
for b in bash mkdir mv rm sed tail; do r="$(command -v "$b")" && ln -sf "$r" "$cronp/$b"; done
ln -sf "$(command -v yq)" "$ulb/yq"
B=boxy; H=(CPU_GUARD_HIGH_PCT=80 PATH="$cronp" CPU_GUARD_YQ_DIRS="$ulb")
tick $B 10 10 "${H[@]}" >/dev/null; out="$(tick $B 60 30 "${H[@]}")"
[[ "$out" == *"SHED boxy us+sy 90% > 80% (env): job-a-cron.sh job-b-cron.sh skip"* && "$out" != *"yq is not installed"* ]] &&
  pass "14 cron's PATH, yq only in a known install dir: the cnf is read, the SHED names its shed_jobs" ||
  fail "14 cron's PATH: $out"
B=boxz; H=(CPU_GUARD_HIGH_PCT=80 PATH="$cronp" CPU_GUARD_YQ_DIRS="$T/noyq")
tick $B 10 10 "${H[@]}" >/dev/null; out="$(tick $B 20 10 "${H[@]}")"; out2="$(tick $B 20 10 "${H[@]}")"
[[ "$out" == *"WARN yq is not installed"*"$T/noyq"* && "$out2" == *"WARN yq is not installed"* && "$(notes $B)" == 1 ]] &&
  grep -q -- "--task cpu-guard-boxz .*yq" "$T/send.log" &&
  pass "14 no yq anywhere: a WARN each tick, ONE note to the orchestrator" ||
  fail "14 no yq: $out / $out2 / notes $(notes $B) (want 1)"
# --- 15: someone else's EXPIRED cordon (SPL-8340) ----------------------------
# One box kept a by=c-002 cordon 17 h past its until=: the guard read only by=,
# kept it, and never set its own, so a SHED cordoned nothing the readers count.
B=boxx; H=(CPU_GUARD_HIGH_PCT=80 CPU_GUARD_UNDO_AFTER=1); mkdir -p "$T/cordon"
printf 'until=%s at=x by=c-002 min=240\n' "$((EPOCHSECONDS - 60))" >"$T/cordon/$B"
tick $B 10 10 "${H[@]}" >/dev/null; out="$(tick $B 80 15 "${H[@]}")"
read -r c <"$T/cordon/$B" 2>/dev/null || c=""
[[ "$out" == *"expired or without until="*"replaced"* && "$c" =~ ^until=([0-9]+)\ .*\ by=cpu-guard\  ]] &&
  ((BASH_REMATCH[1] > EPOCHSECONDS)) &&
  pass "15 an expired cordon of someone else: the SHED replaces it with its own, live" ||
  fail "15 expired cordon: $out / '$c'"
out="$(tick $B 10 10 "${H[@]}")"
[[ "$out" == *UNDO* && ! -e "$T/cordon/$B" ]] && pass "15 the UNDO lifts the guard's cordon that replaced it" ||
  fail "15 undo after replace: $out / $(cat "$T/cordon/$B" 2>&1)"
B=boxu; printf 'at=x by=c-002 min=240\n' >"$T/cordon/$B"
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 80 15 "${H[@]}" >/dev/null
read -r c <"$T/cordon/$B" 2>/dev/null || c=""
[[ "$c" == *" by=cpu-guard "* ]] && pass "15 a cordon with no until=<epoch> is none: replaced" || fail "15 no until=: '$c'"
B=boxv; printf 'until=%s at=x by=c-002 min=240\n' "$((EPOCHSECONDS + 600))" >"$T/cordon/$B"; cp "$T/cordon/$B" "$T/live"
tick $B 10 10 "${H[@]}" >/dev/null; out="$(tick $B 80 15 "${H[@]}")"
cmp -s "$T/cordon/$B" "$T/live" && [[ "$out" == *"someone else's cordon: kept"* ]] &&
  pass "15 a live cordon of someone else (10 min left) is kept through the SHED" || fail "15 live kept: $out / $(cat "$T/cordon/$B")"

# --- 16: the release gap and the UNDO count per box ---------------------------
# One box flapped SHED/UNDO about every 10 min at high 62: release under 52 for
# 3 ticks was fleet-wide. Each knob now has the high mark's chain.
cnf4="$T/cnf4"; mkdir -p "$cnf4"
cat >"$cnf4/all.env.yaml" <<'EOF'
env:
  box:
    cpu_guard:
      high_pct_by_box: {}
      hysteresis_pct: 7
      undo_after_samples: 2
      hysteresis_pct_by_box: {b16k: 20}
      undo_after_samples_by_box: {b16k: 4}
      cordon_min: 10
      shed_jobs: [job-a-cron.sh]
EOF
printf 'env:\n  box:\n    cpu_guard:\n      hysteresis_pct_by_box: {b16m: 4}\n      undo_after_samples_by_box: {b16m: 1}\n' >"$cnf4/prd.env.yaml"
for b in b16d b16k b16e; do printf 'SPOOL_BOX_CPU_HIGH_PCT=62\nSPOOL_BOX_CPU_HYSTERESIS_PCT=5\nexport SPOOL_BOX_CPU_UNDO_AFTER="2"\n' >"$T/$b.box.env"; done
for b in b16n b16m b16f; do printf 'SPOOL_BOX_CPU_HIGH_PCT=62\n' >"$T/$b.box.env"; done
B=b16d; tick $B 10 10 >/dev/null; tick $B 60 10 >/dev/null
o1="$(tick $B 48 10)"; o2="$(tick $B 46 10)"; o3="$(tick $B 46 10)"
[[ "$o1" == *"58% not under 57% yet: still shed"* && "$o2" == *"56% under 57% 1/2: still shed"* &&
   "$o3" == *"UNDO us+sy 56% < 57% (high 62% - 5"*"2 ticks in a row"* && ! -e "$T/g-$B/shed" ]] &&
  pass "16 box.env gap 5, count 2 at high 62: released under 57 after 2 ticks" || fail "16 box.env own: $o1 / $o2 / $o3"
B=b16n; tick $B 10 10 >/dev/null; tick $B 60 10 >/dev/null
o1="$(tick $B 46 10)"; o2="$(tick $B 40 10)"; o3="$(tick $B 40 10)"; o4="$(tick $B 40 10)"
[[ "$o1" == *"56% not under 52% yet"* && "$o2" == *"under 52% 1/3"* && "$o3" == *"under 52% 2/3"* &&
   "$o4" == *"UNDO us+sy 50% < 52% (high 62% - 10"*"3 ticks in a row"* ]] &&
  pass "16 a box without its own keeps 10 / 3: released under 52 after 3 ticks" || fail "16 no override: $o1 / $o2 / $o3 / $o4"
B=b16k; H=(CPU_GUARD_CNF_DIR="$cnf4"); tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 10 "${H[@]}" >/dev/null
o1="$(tick $B 46 10 "${H[@]}")"; o2="$(tick $B 46 10 "${H[@]}")"
[[ "$o1" == *"under 57% 1/2"* && "$o2" == *UNDO*"2 ticks in a row"* ]] &&
  pass "16 box.env beats the cnf by_box (20 / 4)" || fail "16 box.env over by_box: $o1 / $o2"
B=b16m; tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 10 "${H[@]}" >/dev/null
o1="$(tick $B 47 10 "${H[@]}")"
[[ "$o1" == *"UNDO us+sy 57% < 58% (high 62% - 4"*"1 ticks in a row"* ]] &&
  pass "16 the cnf by_box of <env>.env.yaml (4 / 1) beats the fleet's (7 / 2)" || fail "16 cnf by_box: $o1"
B=b16f; tick $B 10 10 "${H[@]}" >/dev/null; tick $B 60 10 "${H[@]}" >/dev/null
o1="$(tick $B 44 10 "${H[@]}")"; o2="$(tick $B 44 10 "${H[@]}")"
[[ "$o1" == *"54% under 55% 1/2"* && "$o2" == *"UNDO us+sy 54% < 55% (high 62% - 7"* ]] &&
  pass "16 a box in no by_box takes the fleet's 7 / 2" || fail "16 fleet default: $o1 / $o2"
B=b16e; tick $B 10 10 >/dev/null; tick $B 60 10 >/dev/null
o1="$(tick $B 49 10 CPU_GUARD_HYSTERESIS_PCT=2 CPU_GUARD_UNDO_AFTER=3)"
[[ "$o1" == *"59% under 60% 1/3"* ]] && pass "16 the env beats box.env" || fail "16 env over box.env: $o1"
B=b16x; printf 'SPOOL_BOX_CPU_HIGH_PCT=62\nSPOOL_BOX_CPU_HYSTERESIS_PCT=x\n' >"$T/$B.box.env"
tick $B 10 10 >/dev/null; out="$(tick $B 60 10)"; rc=$?
[[ $rc == 2 && "$out" == *"FATAL"*"hysteresis='x' (box.env)"* && ! -e "$T/g-$B/shed" ]] &&
  pass "16 a bad box.env gap is refused, exit 2" || fail "16 bad box.env gap (rc $rc): $out"

# --- 17: the other boxes are told at once (SPL-8684) ---------------------------
B=b17a; H=(CPU_GUARD_HIGH_PCT=80 CPU_GUARD_UNDO_AFTER=2)
tick $B 10 10 "${H[@]}" >/dev/null; tick $B 80 15 "${H[@]}" DRY_RUN=1 >/dev/null; n0="$(pubs $B)"
tick $B 80 15 "${H[@]}" >/dev/null; out="$(tick $B 80 15 "${H[@]}")"; n1="$(pubs $B)"
tick $B 80 15 "${H[@]}" >/dev/null; tick $B 50 25 "${H[@]}" >/dev/null; tick $B 10 10 "${H[@]}" >/dev/null; n2="$(pubs $B)"
out="$(tick $B 10 10 "${H[@]}")"
[[ "$n0 $n1 $n2 $(pubs $B)" == "0 1 1 2" && "$out" == *UNDO*"INFO told"* ]] &&
  pass "17 published once by the SHED, once by the UNDO; not by a dry run nor by 4 renewals" || fail "17 counts $n0 $n1 $n2 $(pubs $B), want 0 1 1 2: $out"
H=(CPU_GUARD_HIGH_PCT=80 CPU_GUARD_UNDO_AFTER=1)
[[ "$(pubs boxb) $(pubs boxv) $(pubs boxw) $(pubs boxx)" == "0 0 1 2" ]] &&
  pass "17 someone else's live cordon kept (6, 15): none; a spawn-wait or an expired one replaced: one" ||
  fail "17 boxb/boxv/boxw/boxx: $(pubs boxb) $(pubs boxv) $(pubs boxw) $(pubs boxx), want 0 0 1 2"
printf 'exit 1\n' >"$T/pubfail.sh"; printf 'sleep 60\n' >"$T/pubhang.sh"
for k in fail hang; do
  B=b17$k; tick $B 10 10 "${H[@]}" >/dev/null; t0=$EPOCHSECONDS
  out="$(tick $B 80 15 "${H[@]}" CPU_GUARD_PUBLISH_BIN="$T/pub$k.sh" CPU_GUARD_PUBLISH_MAX_S=1)"; rc=$?
  [[ $rc == 0 && -e "$T/cordon/$B" && "$(notes $B)" == 1 && "$(grep -c 'was not published' <<<"$out")" == 1 ]] && ((EPOCHSECONDS - t0 < 30)) &&
    pass "17 a publish that ${k}s: exit 0, the cordon and the note are there, one WARN line" || fail "17 publish ${k}s (rc $rc): $out"
done
printf '#!/usr/bin/env bash\ncase " $* " in *" --agent "*) echo "$*" >>%q ;; esac\necho "{\\"fleet\\":\\"main\\",\\"lanes\\":[]}"\n' "$T/hub.log" >"$T/hub.sh"; chmod +x "$T/hub.sh"; : >"$T/hub.log"
B=b17r; H+=(CPU_GUARD_PUBLISH_BIN= CPU_GUARD_CORDON_DIR="$T/spool-$B/dispatch/cordon" PATH=/usr/bin:/bin LANE_FLEET=main LANE_HUB_CMD="$T/hub.sh"
  LANE_CI_CMD="echo 0" LANE_QUOTA_CMD=echo LANE_PANES_CMD="echo 0 c-999")
tick $B 10 10 "${H[@]}" >/dev/null; out="$(tick $B 80 15 "${H[@]}")"; out2="$(tick $B 10 10 "${H[@]}")"
mapfile -t L <"$T/hub.log"
[[ ${#L[@]} == 2 && "${L[0]}" == *"--agent BOX-0 --box $B "*" cordon=$B:"* && "${L[1]}" != *cordon=* &&
   "$out" == *"$B's BOX-0 row published at"* && "$out2" == *"published at"* ]] &&
  pass "17 the real publish on cron's PATH: cordon= in the BOX-0 row at the SHED, gone at the UNDO" || fail "17 real publish: $out / $out2 / ${L[*]:-no put}"
out="$(tick b17n 10 10 CPU_GUARD_HIGH_PCT=80; tick b17n 80 15 CPU_GUARD_HIGH_PCT=80 CPU_GUARD_PUBLISH_BIN= LANE_FLEET=)"; rc=$?
[[ $rc == 0 && "$out" == *"no BOX-0 publish: no fleet hub"* && -e "$T/cordon/b17n" ]] &&
  pass "17 no fleet: exit 0, the cordon is there" || fail "17 no fleet (rc $rc): $out"

[[ $fails -eq 0 ]] && echo "PASS: all cpu-guard.tst.sh assertions" || echo "FAIL: $fails cpu-guard.tst.sh assertion(s)"
exit $((fails > 0))
