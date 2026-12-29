#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-6899 tax-sync-cron.sh, the weekly row S5 of spec 143
# taxes-tab.md: it runs do_spl_tax_sync DRY_RUN=0 for dev, then prd, on the
# year's index of the private tax project. The script runs from a copy in a
# fake orc tree whose ./run is a stub that records each call; the index is
# an empty file (the stub never reads it).
#   1. no index on the box: one SKIP line, exit 0, ./run never called
#   2. an index: dev then prd, each with TAX_INDEX_FILE and DRY_RUN=0, exit 0
#   3. dev fails: exit 1, prd never called (dev leads prd)
#   4. a worktree path is refused (exit 2) unless TAX_SYNC_ALLOW_WORKTREE=1
#   5. SPL-9637: only the UTC hour 04 of a Wednesday runs, whatever the box's
#      zone: of the row's four box times exactly one files, the same instant
#   6. SPL-9637: a standby box runs only while the primary box is off; on,
#      just back, briefly silent, unknown, stale or a hub stall: no run
#   7. a standby box with no (other) primary, or no box tag: refused (exit 2)
#   8. SPL-9637: the send of the index to the stand-in box runs after the
#      sync, also when dev failed or this year has no index; its failure is
#      one WARN line and never changes the exit code; off without
#      TAX_INDEX_PUSH_SSH; a standby box never sends; its time limit covers
#      every call it can make (3 years, 2 calls each)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ORC="$T/orc"
mkdir -p "$ORC/src/bash/scripts" "$ORC/lib/bash/funcs" "$T/data/2026" "$T/spool/dispatch"
cp "$PROJ_ROOT"/lib/bash/funcs/spl-{cloud-cnf,box-bench,box-standby}.func.sh "$ORC/lib/bash/funcs/"
unset BOX_CRONS_ROLES FINANCE_PRIMARY_BOX SPOOL_BOX_TAG SPOOL_BOX_ENV
D="$T/spool/dispatch"
NOW="$(date -u -d '2026-12-23T04:43:00Z' +%s)"   # a Wednesday
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=finance\n' >"$T/spool/box.env"
cp "$PROJ_ROOT/src/bash/scripts/tax-sync-cron.sh" "$ORC/src/bash/scripts/"
# the send step's stand-in: records its call and its data dir, fails on demand
cat >"$ORC/src/bash/scripts/tax-index-send.sh" <<'STUB'
#!/usr/bin/env bash
# off like the real one: no TAX_INDEX_PUSH_SSH in the box.env the cron exported
grep -q '^TAX_INDEX_PUSH_SSH=.' "$SPOOL_BOX_ENV" 2>/dev/null || exit 0
echo "send $1" >>"$CALLS"
[[ -n "${STUB_SEND_FAIL:-}" ]] && { echo "WARN tax index 2026 not sent: stub; tried again next week"; exit 1; }
echo "OK tax index 2026 unchanged on the stand-in box"
STUB
cat >"$ORC/run" <<'STUB'
#!/usr/bin/env bash
echo "$ENV $TAX_INDEX_FILE $DRY_RUN $*" >>"$CALLS"
[[ "$ENV" == "${STUB_FAIL_ENV:-none}" ]] && { echo "FATAL stub refusal"; exit 1; }
echo "OK filed tax snapshot s-$ENV: 1 document(s)"
STUB
chmod +x "$ORC/run"

cron() { : >"$T/calls"; env CALLS="$T/calls" SPOOL_ROOT="$T/spool" TAX_SYNC_NOW="$NOW" TAX_SYNC_DATA_DIR="$T/data" TAX_SYNC_YEAR=2026 "$@" bash "$ORC/src/bash/scripts/tax-sync-cron.sh" >"$T/o" 2>&1; }

# --- 1. no index ---------------------------------------------------------------
cron; rc=$?
[[ $rc -eq 0 ]] && grep -q "SKIP no readable tax index for 2026" "$T/o" && [[ ! -s "$T/calls" ]] \
  && pass "1. no index: SKIP, exit 0, nothing run" || fail "1. no index: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 2. dev then prd -------------------------------------------------------------
: >"$T/data/2026/index.tsv"
cron; rc=$?
want="dev $T/data/2026/index.tsv 0 -a do_spl_tax_sync
prd $T/data/2026/index.tsv 0 -a do_spl_tax_sync"
[[ $rc -eq 0 && "$(cat "$T/calls")" == "$want" ]] && grep -q "prd OK filed tax snapshot s-prd" "$T/o" \
  && pass "2. dev then prd, DRY_RUN=0, the year's index" || fail "2. sync: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 3. dev fails: prd not run --------------------------------------------------
cron STUB_FAIL_ENV=dev; rc=$?
[[ $rc -eq 1 && "$(cat "$T/calls")" == "dev $T/data/2026/index.tsv 0 -a do_spl_tax_sync" ]] \
  && grep -q "WARN do_spl_tax_sync failed in dev" "$T/o" \
  && pass "3. a failed dev stops prd" || fail "3. dev fail: rc=$rc $(cat "$T/o" "$T/calls")"

# --- 4. worktree refusal ---------------------------------------------------------
WT="$T/x-wt/c-000/csi-spl-orc"
mkdir -p "$WT/src/bash/scripts" && cp -r "$ORC/lib" "$WT/lib" && cp "$ORC/run" "$WT/run" && cp "$ORC/src/bash/scripts/tax-sync-cron.sh" "$WT/src/bash/scripts/"
: >"$T/calls"; env CALLS="$T/calls" TAX_SYNC_DATA_DIR="$T/data" TAX_SYNC_YEAR=2026 bash "$WT/src/bash/scripts/tax-sync-cron.sh" >"$T/o" 2>&1; rc=$?
: >"$T/calls2"; env CALLS="$T/calls2" SPOOL_ROOT="$T/spool" TAX_SYNC_NOW="$NOW" TAX_SYNC_DATA_DIR="$T/data" TAX_SYNC_YEAR=2026 TAX_SYNC_ALLOW_WORKTREE=1 bash "$WT/src/bash/scripts/tax-sync-cron.sh" >/dev/null 2>&1; rc2=$?
[[ $rc -eq 2 && ! -s "$T/calls" && $rc2 -eq 0 && -s "$T/calls2" ]] && grep -q "FATAL .* is in an agent worktree" "$T/o" \
  && pass "4. a worktree is refused unless allowed" || fail "4. worktree: rc=$rc rc2=$rc2 $(cat "$T/o")"

# --- 5. one UTC time -------------------------------------------------------------
# the row's box times (manifest hours) in three zones: which instants file
row="$(grep '^tax-sync ' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" | cut -d'|' -f2 | xargs)"
bad=""
[[ "$row" == "43 4-7 * * 3" ]] || bad+=" row:$row"
for off in 0 1 2 3; do
  ran=""
  for h in 4 5 6 7; do
    at=$(( $(date -u -d "2026-12-23T0$h:43:00Z" +%s) - off * 3600 ))
    cron TAX_SYNC_NOW="$at" && [[ -s "$T/calls" ]] && ran+=" $(date -u -d "@$at" +%H:%M)"
  done
  [[ "$ran" == " 04:43" ]] || bad+=" utc+$off:${ran:-none}"
done
cron TAX_SYNC_NOW=$(( NOW + 86400 )); [[ ! -s "$T/calls" ]] || bad+=" thursday"
cron TAX_SYNC_NOW=soon; rc=$?; [[ $rc -eq 2 && ! -s "$T/calls" ]] || bad+=" bad-now:$rc"
[[ -z "$bad" ]] && pass "5. boxes at UTC+0..+3 all file at 04:43Z, once; no other day" || fail "5. UTC time:$bad"

# --- 6. the standby rule ---------------------------------------------------------
standby_env() { printf 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=tunnel, finance-standby\nFINANCE_PRIMARY_BOX=box-a\n' >"$T/spool/box.env"; }
# health AGE_OF_READ VERDICTS; bench SECONDS|none; both reset the stall marks
health() { printf '%s %s\n' $(( NOW - $1 )) "$2" >"$D/fleet.health"; }
bench() {
  rm -rf "$D/wd" "$D/fleet.hub-stall" "$D"/fleet.bench.sent.*; echo '{"box-a":"benched","box-b":"ok"}' >"$D/fleet.bench"
  [[ "$1" == none ]] || printf '%s n - 0 -\nBox box-a benched\n' "$(date -u -d "@$(( NOW - $1 ))" +%Y-%m-%dT%H:%M:%SZ)" >"$D/fleet.bench.sent.box-a"
}
B='"box-b":{"state":"healthy","age":1}'
SILENT="{\"box-a\":{\"state\":\"degraded\",\"age\":1200},$B}"
no_run() { # LABEL WANT
  cron; local rc=$?
  [[ $rc -eq 0 && ! -s "$T/calls" ]] && grep -q "SKIP standby: .*$2" "$T/o" && pass "6. $1: no run" || fail "6. $1: rc=$rc $(cat "$T/o" "$T/calls")"
}
runs() { # LABEL
  cron; local rc=$?
  [[ $rc -eq 0 && "$(wc -l <"$T/calls")" == 2 ]] && grep -q "OK standby runs: box-a is off" "$T/o" && pass "6. $1: runs" || fail "6. $1: rc=$rc $(cat "$T/o" "$T/calls")"
}
standby_env
bench none; health 30 "{\"box-a\":{\"state\":\"healthy\",\"age\":3},$B}"; no_run "the primary is on" "box-a is not benched"
bench 1200; health 30 "$SILENT"; runs "off for 20 min"
bench 36000; health 30 "{$B}"; runs "off for 10 h, out of the read"
bench 1800; health 30 "{\"box-a\":{\"state\":\"recovering\",\"age\":4},$B}"; no_run "back, still benched for the hold" "box-a beat 4 s ago"
bench 1800; health 30 "{\"box-a\":{\"state\":\"degraded\",\"age\":130},$B}"; no_run "benched long, silent for 130 s" "box-a beat 130 s ago"
bench 600; health 30 "$SILENT"; no_run "benched for 10 min only" "benched for 600 s only"
bench none; health 30 "{$B}"; no_run "no beat and no bench record" "not benched"
bench 1200; health 30 "{\"box-a\":{\"state\":\"degraded\",\"age\":null},$B}"; no_run "a beat of unknown age" "is unknown"
bench 1200; health 181 "$SILENT"; no_run "a stale read" "181 s old"
bench 1200; health -60 "$SILENT"; no_run "a read from the future" "-60 s old"
bench 1200; health 30 '{}'; no_run "no verdict at all" "own beats read not judged"
bench 1200; health 30 '{"box-a":{"state":"degraded","age":1200},"box-b":{"state":"degraded","age":1200}}'; no_run "this box is cut off too" "own beats read degraded"
bench 1200; echo 'x{' >"$D/fleet.health"; no_run "an unreadable file" "no readable box beats"
bench 1200; rm -f "$D/fleet.health"; no_run "no health file" "no readable box beats"
bench 1200; health 30 "$SILENT"; : >"$D/fleet.hub-stall"; no_run "a hub stall" "hub stall"
bench 1200; health 30 "$SILENT"; mkdir -p "$D/wd"; : >"$D/wd/held"; no_run "the beat path is held" "hub stall"
printf 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance\nFINANCE_PRIMARY_BOX=box-a\n' >"$T/spool/box.env"
bench none; health 30 "{\"box-a\":{\"state\":\"healthy\",\"age\":3},$B}"; no_run "role finance, but box.env names another primary" "not benched"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=finance\nFINANCE_PRIMARY_BOX=box-a\n' >"$T/spool/box.env"
cron; [[ $? -eq 0 && -s "$T/calls" ]] && pass "6. the primary box itself runs, no beats asked" || fail "6. primary: $(cat "$T/o")"

# --- 7. refusals -------------------------------------------------------------------
bench 1200; health 30 "$SILENT"; bad=""
for e in 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance-standby\n' \
  'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance-standby\nFINANCE_PRIMARY_BOX=box-b\n' \
  'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance-standby\nFINANCE_PRIMARY_BOX=box a\n' ''; do
  # shellcheck disable=SC2059 # the lines are the format
  printf "$e" >"$T/spool/box.env"
  cron; rc=$?; [[ $rc -eq 2 && ! -s "$T/calls" ]] && grep -q FATAL "$T/o" || bad+=" [$e rc=$rc]"
done
rm -f "$T/spool/box.env"; cron; rc=$?; [[ $rc -eq 2 && ! -s "$T/calls" ]] || bad+=" [no box.env rc=$rc]"
standby_env; rm -f "$ORC/lib/bash/funcs/spl-box-standby.func.sh"; cron; rc=$?; [[ $rc -eq 2 && ! -s "$T/calls" ]] || bad+=" [no rule rc=$rc]"
[[ -z "$bad" ]] && pass "7. no other primary, no box tag, no box.env, no rule file: refused" || fail "7. refusals:$bad"

# --- 8. the send step ---------------------------------------------------------------
bad=""
cp "$PROJ_ROOT/lib/bash/funcs/spl-box-standby.func.sh" "$ORC/lib/bash/funcs/"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=finance\nTAX_INDEX_PUSH_SSH=standin\n' >"$T/spool/box.env"
cron; rc=$?
[[ $rc -eq 0 && "$(tail -n 1 "$T/calls")" == "send $T/data" && "$(wc -l <"$T/calls")" == 3 ]] \
  && grep -q "send OK tax index 2026 unchanged" "$T/o" || bad+=" [after sync rc=$rc $(cat "$T/calls")]"
cron STUB_SEND_FAIL=1; rc=$?
[[ $rc -eq 0 ]] && [[ "$(grep -c "WARN" "$T/o")" == 1 ]] && grep -q "send WARN tax index 2026 not sent" "$T/o" || bad+=" [send fails rc=$rc]"
cron STUB_FAIL_ENV=dev STUB_SEND_FAIL=1; rc=$?
[[ $rc -eq 1 && "$(tail -n 1 "$T/calls")" == "send $T/data" ]] || bad+=" [dev fails rc=$rc]"
mv "$T/data/2026" "$T/data/x2026"; cron; rc=$?; mv "$T/data/x2026" "$T/data/2026"
[[ $rc -eq 0 && "$(cat "$T/calls")" == "send $T/data" ]] && grep -q "SKIP no readable tax index for 2026" "$T/o" || bad+=" [no index rc=$rc $(cat "$T/calls")]"
printf 'SPOOL_BOX_TAG=box-a\nBOX_CRONS_ROLES=finance\n' >"$T/spool/box.env"
cron; [[ "$(grep -c '^send' "$T/calls")" == 0 ]] || bad+=" [off: $(cat "$T/calls")]"
printf 'SPOOL_BOX_TAG=box-b\nBOX_CRONS_ROLES=finance-standby\nFINANCE_PRIMARY_BOX=box-a\nTAX_INDEX_PUSH_SSH=standin\n' >"$T/spool/box.env"
bench 1200; health 30 "$SILENT"; cron; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/calls")" == 2 ]] && ! grep -q '^send' "$T/calls" || bad+=" [standby rc=$rc $(cat "$T/calls" "$T/o")]"
step="$(sed -n 's/.*timeout \([0-9]*\) bash .*tax-index-send\.sh.*/\1/p' "$PROJ_ROOT/src/bash/scripts/tax-sync-cron.sh")"
one="$(sed -n 's/.*TAX_INDEX_SSH_TIMEOUT:-\([0-9]*\)}.*/\1/p' "$PROJ_ROOT/src/bash/scripts/tax-index-send.sh")"
(( ${step:-0} > 3 * 2 * ${one:-9999} )) || bad+=" [step limit ${step:-none} s, 6 calls of ${one:-none} s]"
[[ -z "$bad" ]] && pass "8. the send runs after the sync (also after a failed dev or with no index), its failure is one WARN and no exit change; off by default; never on a standby box" || fail "8. send:$bad"

(( fails == 0 )) && echo "ALL PASS: tax-sync-cron" || { echo "FAILED: $fails"; exit 1; }
