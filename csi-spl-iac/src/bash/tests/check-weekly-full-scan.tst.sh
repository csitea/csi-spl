#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the weekly full scan (Friday 21:00 Europe/Helsinki, spec 166 row B7) and its cron.
#   1. install, DRY_RUN=1: prints the crontab diff, leaves the crontab alone
#   2. install, DRY_RUN=0: ONE tagged line, an hourly tick that names its zone
#      (Friday 21:00 Europe/Helsinki, spec 207 T16, SPL-7993), from the desk-cron
#      checkout with DRY_RUN=0; every other line untouched
#   3. a line whose tag only STARTS like ours (…weekly-full-scan-prd) survives
#      install and remove: the tag is matched exactly at the end of the line
#   4. install again: nothing to change (idempotent)
#   4b. the installed line, run by sh as cron runs it, starts the scan at Friday
#      21:00 Helsinki in winter and in summer and at no other hour of that day,
#      whatever the box zone; 4d. the cron check reads it as a weekly job
#      (SPL-8009); 4c. a box with no data for the zone is refused
#   5. an agent worktree as the cron source is refused
#   6. remove: the tagged line goes, the others stay
#   7. do_check_weekly_full_scan DRY_RUN=1 lists csi-spl + csi-web rows, scans nothing
#   8. DRY_RUN=0 (a csi-web row on a fixture repo, stub scanner): report, tsv
#      and summary; a second week shows the change vs last week
#   9. last Friday's report missing (box down) -> a one-line missed-week
#      alert; none when it exists, none on the very first run
#  10. the report date is the UTC day, whatever the box zone (spec 207 T09,
#      SPL-7986): at 23:30Z under Europe/Helsinki the action and the cron both
#      use the UTC day, the cron's log stamp is ISO 8601 Z, and the
#      missed-week day survives a zone whose midnight a clock change skips
#  11. one machine of the fleet scans and posts (SPL-9627): the box of the
#      dispatch lease holder; elsewhere one OK line, a <date>.other-box marker
#      and the check of last week; no readable <id>@<box> lease: no scan, one
#      alert, exit 1; DRY_RUN=1 prints the plan anywhere, no marker
#      11d..11i: only a summary at the hub (or an own report) says last week
#      was scanned, a marker never does; an unread hub is an alert of its own
#      11j: the scan runs under nice -n 19 (SPL-9627)
#  12. the post: c-685 on box-ci where that desk is, else the holder on the
#      box's own desk; --agent / --box win; it always names the hub's ENV
#  13. a csi-spl row: go and the eslint dir reach the action; a tool that did not
#      run reads DID NOT RUN, a part that only timed out TIMEOUT, a finding FAIL
#  14. every branch of origin is fetched; a failed fetch is in report and summary;
#      a gitleaks row that read no commit reads DID NOT RUN
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
RUN_DIR=$(cd "$TEST_DIR/../run" && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1 -- ${2:-}"; fails=$((fails + 1)); }

T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
do_log() { echo "$*"; }
# shellcheck disable=SC2034  # read by the sourced do_install_weekly_full_scan_cron and _wfs_root
APP_PATH="$(cd "$TEST_DIR/../../.." && pwd)"
# shellcheck source=../run/install-weekly-full-scan-cron.func.sh
. "$RUN_DIR/install-weekly-full-scan-cron.func.sh"
# shellcheck source=../run/check-weekly-full-scan.func.sh
. "$RUN_DIR/check-weekly-full-scan.func.sh"
# the hub's answer: "<summaries of last week> <its alerts> <any summary>"; "" = unread
HUB="0 0 0"
_wfs_hub() { [[ -n "$HUB" ]] && echo "$HUB"; }
# shellcheck source=../../../../csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh
. "$APP_PATH/../csi-spl-orc/lib/bash/funcs/spl-desk-agents.func.sh"

CT="$T/crontab"
cat >"$CT" <<'CRON'
*/3 * * * * echo desk # csi-spl:desk-reconcile
0 3 * * * echo other-prd # csi-spl:weekly-full-scan-prd
0 8 * * * echo unrelated
CRON
cp "$CT" "$T/orig"
SRC="$T/fake-desk-cron"
inst() { WEEKLY_SCAN_CRONTAB="$CT" WEEKLY_SCAN_CRON_SRC="$SRC" WEEKLY_SCAN_LOG_DIR="$T/log" do_install_weekly_full_scan_cron 2>&1; }

out="$(DRY_RUN=1 inst)"
cmp -s "$CT" "$T/orig" && grep -q "^+0 \* \* \* \* .*cron-zone-gate.sh Europe/Helsinki '0 21 \* \* 5' " <<<"$out" \
  && pass "1. DRY_RUN=1 prints the crontab diff and changes nothing" || fail "1. dry run" "$out"

DRY_RUN=0 inst >/dev/null
n="$(grep -c ' # csi-spl:weekly-full-scan$' "$CT")"
line="$(grep ' # csi-spl:weekly-full-scan$' "$CT")"
{ [[ "$n" == 1 ]] && [[ "$line" == "0 * * * * cd $SRC && d=\"\$(git rev-parse --absolute-git-dir)\" && flock -w 300 \"\$d/desk-cron-checkout.lock\" bash -c "* ]] \
  && [[ "$line" == *"git fetch -q origin master || exit 1;"*"git checkout -q --detach origin/master' \"\$d\";"* ]] \
  && [[ "$line" == *"DRY_RUN=0 $SRC/csi-spl-orc/src/bash/scripts/cron-zone-gate.sh Europe/Helsinki '0 21 * * 5' $SRC/csi-spl-iac/src/bash/scripts/weekly-full-scan-cron.sh"* ]]; } \
  && pass "2. one tagged line: Friday 21:00 Europe/Helsinki, the zone named, self-updating desk-cron checkout, DRY_RUN=0" || fail "2. install" "n=$n line=$line"
grep -qx '\*/3 \* \* \* \* echo desk # csi-spl:desk-reconcile' "$CT" && grep -qx '0 8 \* \* \* echo unrelated' "$CT" \
  && pass "2. ... every other line is untouched" || fail "2. others" "$(cat "$CT")"
grep -q 'weekly-full-scan-prd$' "$CT" && pass "3. a line tagged ...weekly-full-scan-prd survives install (exact match)" || fail "3. exact tag" "$(cat "$CT")"

out="$(DRY_RUN=0 inst)"; grep -q 'nothing to change' <<<"$out" && pass "4. install again: nothing to change" || fail "4. idempotent" "$out"

# 4b. cron strips the 5 fields and hands the rest to sh; the scan is a stub
# that notes the hour, the gate is the real one, at each hour of a Friday
mkdir -p "$SRC/csi-spl-iac/src/bash/scripts" "$SRC/csi-spl-orc/src/bash/scripts" "$T/log"
cp "$APP_PATH/../csi-spl-orc/src/bash/scripts/cron-zone-gate.sh" "$SRC/csi-spl-orc/src/bash/scripts/"
# shellcheck disable=SC2016  # expanded by the stubs
printf '#!/bin/sh\necho "$NOW" >>"$RAN"\n' >"$SRC/csi-spl-iac/src/bash/scripts/weekly-full-scan-cron.sh"
chmod +x "$SRC/csi-spl-iac/src/bash/scripts/weekly-full-scan-cron.sh"
cmd="${line#* * * * * }"
for z in UTC Europe/Helsinki America/New_York; do
  : >"$T/ran"
  for d in 2026-12-04 2026-07-03; do for h in {00..23}; do
    NOW="${d}T$h:00:00Z" CRON_ZONE_GATE_NOW="$(date -u -d "${d}T$h:00:00Z" +%s)" RAN="$T/ran" TZ="$z" sh -c "$cmd" 2>/dev/null
  done; done
  [[ "$(paste -sd' ' "$T/ran")" == "2026-12-04T19:00:00Z 2026-07-03T18:00:00Z" ]] \
    && pass "4b. box zone $z: the line runs the scan once a Friday, at 21:00 Helsinki, winter and summer" || fail "4b. box zone $z" "$(paste -sd' ' "$T/ran")"
done
# 4d. a log of last Friday's run is fresh, one of the Friday before is not
printf '%s\n' "$line" >"$T/scan.tab"
for w in '6 LOG-OK' '10 LOG-STALE'; do
  touch -d "${w% *} days ago" "$T/log/cron.out"
  out="$(env CRON_HB_CRONTAB_FILE="$T/scan.tab" CRON_HB_MANIFEST=none CRON_HB_DAEMON_CHECK=0 CRON_HB_STATE_DIR="$T/st" \
    bash -c 'source "$1"; do_cron_heartbeat_snitch' _ "$APP_PATH/../csi-spl-utl/src/bash/run/cron-heartbeat-snitch.func.sh" 2>&1)"
  grep -Eq "^${w#* } +weekly-full-scan .*period=604800s" <<<"$out" \
    && pass "4d. the cron check: a scan log ${w% *} days old reads ${w#* }, period one week" || fail "4d. cron check, ${w% *} days" "$out"
done
cp "$CT" "$T/before4c"
out="$(TZDIR="$T/nozones" DRY_RUN=0 inst)"; rc=$?
[[ "$rc" -ne 0 ]] && grep -q 'no time zone data for Europe/Helsinki' <<<"$out" && cmp -s "$CT" "$T/before4c" \
  && pass "4c. no data for the zone: refused, the crontab untouched" || fail "4c. no zone data" "rc=$rc $out"

out="$(WEEKLY_SCAN_CRONTAB="$CT" WEEKLY_SCAN_CRON_SRC="/x/csi-spl-wt/CLE-1" DRY_RUN=0 do_install_weekly_full_scan_cron 2>&1)"; rc=$?
[[ "$rc" -ne 0 ]] && grep -q 'agent worktree' <<<"$out" && pass "5. an agent worktree as the cron source is refused" || fail "5. wt refused" "rc=$rc"

WEEKLY_SCAN_CRON_ACTION=remove DRY_RUN=0 inst >/dev/null
! grep -q ' # csi-spl:weekly-full-scan$' "$CT" && cmp -s "$CT" "$T/orig" \
  && pass "6. remove: the tagged line goes, every other line (incl. -prd) stays" || fail "6. remove" "$(cat "$CT")"

out="$(DRY_RUN=1 WEEKLY_SCAN_DIR="$T/scan" do_check_weekly_full_scan 2>&1)"
{ grep -q 'spl-shellcheck' <<<"$out" && grep -q 'spl-gosec' <<<"$out" && grep -q 'spl-govulncheck' <<<"$out" \
  && grep -q 'web-shellcheck' <<<"$out" && [[ ! -e "$T/scan" ]]; } \
  && pass "7. DRY_RUN=1 lists the csi-spl and csi-web rows and scans nothing" || fail "7. plan" "$out"

# 8. a csi-web row on a fixture repo with a stub scanner
WEB="$T/csi-web"; mkdir -p "$WEB"; git -C "$WEB" init -q; echo x >"$WEB/a.md"; git -C "$WEB" add -A; git -C "$WEB" commit -qm s
mkdir -p "$T/bin"
printf '#!/bin/sh\nprintf "a.md:1:1: x\\na.md:2:1: y\\n"\nexit 2\n' >"$T/bin/typos"; chmod +x "$T/bin/typos"
PATH="$T/bin:$PATH" DRY_RUN=0 WEEKLY_SCAN_ROWS=web-typos WEEKLY_SCAN_WEB="$WEB" WEEKLY_SCAN_DIR="$T/scan" WEEKLY_SCAN_DATE=2026-10-02 \
  do_check_weekly_full_scan >/dev/null 2>&1
{ [[ -f "$T/scan/2026-10-02.md" ]] && grep -q '| csi-web | web-typos | FINDINGS | 2 | - |' "$T/scan/2026-10-02.md" \
  && grep -q '0/1 scanners clean' "$T/scan/2026-10-02.summary.txt"; } \
  && pass "8a. DRY_RUN=0 writes the report (one row per scanner) and the summary" || fail "8a. report" "$(cat "$T/scan/2026-10-02.md" 2>&1)"
printf '#!/bin/sh\nprintf "a.md:1:1: x\\na.md:2:1: y\\na.md:3:1: z\\n"\nexit 2\n' >"$T/bin/typos"
PATH="$T/bin:$PATH" DRY_RUN=0 WEEKLY_SCAN_ROWS=web-typos WEEKLY_SCAN_WEB="$WEB" WEEKLY_SCAN_DIR="$T/scan" WEEKLY_SCAN_DATE=2026-10-09 \
  do_check_weekly_full_scan >/dev/null 2>&1
grep -q '| csi-web | web-typos | FINDINGS | 3 | +1 |' "$T/scan/2026-10-09.md" \
  && pass "8b. the next week shows the change vs last week (+1)" || fail "8b. delta" "$(cat "$T/scan/2026-10-09.md" 2>&1)"

# 9. a skipped Friday: an earlier report exists, last week's is missing
S9="$T/scan9"; mkdir -p "$S9"; echo old >"$S9/2026-09-18.md"
PATH="$T/bin:$PATH" DRY_RUN=0 WEEKLY_SCAN_ROWS=web-typos WEEKLY_SCAN_WEB="$WEB" WEEKLY_SCAN_DIR="$S9" WEEKLY_SCAN_DATE=2026-10-02 \
  do_check_weekly_full_scan >/dev/null 2>&1
grep -q 'did NOT run on 2026-09-25' "$S9/2026-10-02.missed.txt" 2>/dev/null \
  && pass "9a. last Friday's report missing -> a one-line missed-week alert" || fail "9a. missed" "$(ls "$S9")"
[[ ! -e "$T/scan/2026-10-09.missed.txt" ]] \
  && pass "9b. last week's report present -> no alert" || fail "9b. false alarm"
S9b="$T/scan9b"
PATH="$T/bin:$PATH" DRY_RUN=0 WEEKLY_SCAN_ROWS=web-typos WEEKLY_SCAN_WEB="$WEB" WEEKLY_SCAN_DIR="$S9b" WEEKLY_SCAN_DATE=2026-10-02 \
  do_check_weekly_full_scan >/dev/null 2>&1
[[ ! -e "$S9b/2026-10-02.missed.txt" ]] \
  && pass "9c. the very first run (no earlier report) never alerts" || fail "9c. first run alerted"

# 10. now = 2026-10-02T23:30:00Z, already 2026-10-03 in Helsinki. `date` is an
# exported function, as the cron script sets its own PATH; a call with its own
# -d goes to the real date.
S10="$T/scan10"
date() {
  local a; for a in "$@"; do [[ "$a" == -d ]] && { command date "$@"; return; }; done
  command date -d 2026-10-02T23:30:00Z "$@"
}
export -f date
( export TZ=Europe/Helsinki
  unset WEEKLY_SCAN_DATE
  PATH="$T/bin:$PATH" DRY_RUN=0 WEEKLY_SCAN_ROWS=web-typos WEEKLY_SCAN_WEB="$WEB" WEEKLY_SCAN_DIR="$S10" \
    do_check_weekly_full_scan ) >/dev/null 2>&1
[[ -f "$S10/2026-10-02.md" && ! -e "$S10/2026-10-03.md" ]] \
  && pass "10a. 23:30Z under Europe/Helsinki: the report is named for the UTC day" || fail "10a. UTC report date" "$(ls "$S10" 2>&1)"
# shellcheck disable=SC2016  # expanded by the cron script's bash -c
out="$(TZ=Europe/Helsinki HOME="$T/home" DRY_RUN=1 WEEKLY_SCAN_DIR="$S10" WEEKLY_SCAN_CMD='echo "scan date $WEEKLY_SCAN_DATE"' \
  bash "$RUN_DIR/../scripts/weekly-full-scan-cron.sh" 2>&1)"
grep -qx 'scan date 2026-10-02' <<<"$out" \
  && pass "10b. ... the cron passes the UTC day to the scan" || fail "10b. cron date" "$out"
grep -qx '== weekly full scan 2026-10-02T23:30:00Z DRY_RUN=1' <<<"$out" \
  && pass "10c. ... and stamps its log line in ISO 8601 Z" || fail "10c. cron stamp" "$out"
unset -f date
S10d="$T/scan10d"; mkdir -p "$S10d"; echo old >"$S10d/2026-08-23.md"
( export TZ=America/Santiago; _wfs_missed "$S10d" 2026-09-06 ) >/dev/null 2>&1
grep -q 'did NOT run on 2026-08-30' "$S10d/2026-09-06.missed.txt" 2>/dev/null \
  && pass "10d. the missed week is found from 2026-09-06, a day with no local midnight" || fail "10d. missed week over a clock change" "$(ls "$S10d")"

# 11/12. the cron script in a copied tree whose ./run only notes the post
W="$T/w"; IACW="$W/csi-spl-iac"; ORCW="$W/csi-spl-orc"
mkdir -p "$IACW/src/bash/scripts" "$IACW/lib/bash" "$ORCW/lib/bash" "$T/hub/dispatch"
cp "$RUN_DIR/../scripts/weekly-full-scan-cron.sh" "$IACW/src/bash/scripts/"
mkdir -p "$ORCW/src/bash/features/spawn-agents"
install -D -t "$IACW/src/bash/run" "$RUN_DIR/check-weekly-full-scan.func.sh"
cp -r "$APP_PATH/../csi-spl-orc/src/bash/features/spawn-agents/lib" "$ORCW/src/bash/features/spawn-agents/"
cp -r "$APP_PATH/lib/bash/funcs" "$IACW/lib/bash/"; cp -r "$APP_PATH/../csi-spl-orc/lib/bash/funcs" "$ORCW/lib/bash/"
# shellcheck disable=SC2016  # expanded by the stub
printf '%s\n' '#!/bin/sh' 'if [ "$2" = do_spl_db_query ]; then echo "$SQL" >>"$POSTED.sql"; [ -n "$HUB" ] && echo " WFS|$HUB"; exit; fi' \
  'echo "$ENV $TENANT_ID $DESK_AGENT $DESK_BOX $DESK_CHANNEL${DESK_ALERT_KIND:+ $DESK_ALERT_KIND: $DESK_BODY}" >>"$POSTED"' >"$ORCW/run"; chmod +x "$ORCW/run"
printf 'SPOOL_BOX_TAG=box-a\nSPOOL_DESK_BOX=desk-a\nSPOOL_FLEET_ENV=dev\n' >"$T/box.env"
marker() { compgen -G "$D/????-??-??.other-box"; }
# cron <lease line, "" = no file> <DRY_RUN> [arg...]: sets out, rc; scans in $D;
# HUB_SQL = the hub's row (a|b|c), empty = the read fails
cron() {
  local lease="$1" dry="$2"; shift 2
  rm -rf "$D" "$T/scanned" "$T/posted" "$T/hub/dispatch/lease"; : >"$T/posted"
  [[ -z "$lease" ]] || echo "$lease" >"$T/hub/dispatch/lease"
  # shellcheck disable=SC2016  # expanded by the cron script's bash -c
  out="$(env -u SPOOL_BOX_TAG -u SPOOL_DESK_BOX -u SPOOL_FLEET_ENV -u SPOOL_DESK_USER -u SPOOL_AGENT_USER -u SPL_STATE_DIR \
    SPOOL_TEST=1 SPOOL_ROOT="$T/hub" SPOOL_BOX_ENV="$T/box.env" HOME="$T/home12" WEEKLY_SCAN_DIR="$D" DRY_RUN="$dry" \
    POSTED="$T/posted" SCANNED="$T/scanned" LEASE="$T/hub/dispatch/lease" MOVE_TO="${MOVE_TO:-}" \
    WEEKLY_SCAN_STAGGER=0 OPS_ALARM_CNF="$APP_PATH/../csi-spl-cnf/csi-spl/all.env.yaml" HUB="${HUB_SQL-0|0|0}" \
    WEEKLY_SCAN_CMD='echo x >"$SCANNED"; echo s >"$WEEKLY_SCAN_DIR/$WEEKLY_SCAN_DATE.summary.txt"; [ -z "$MOVE_TO" ] || echo "$MOVE_TO" >"$LEASE"; '"${SCAN:-}" \
    bash "$IACW/src/bash/scripts/weekly-full-scan-cron.sh" "$@" 2>&1)"; rc=$?
}
D="$T/scan11"
cron 'c-003@box-b 1' 0
[[ "$rc" == 0 && ! -e "$T/scanned" && ! -s "$T/posted" && -n "$(marker)" ]] && grep -q '^OK .*c-003@box-b' <<<"$out" \
  && pass "11a. the lease is on another box: no scan, no post, one OK line and a marker" || fail "11a. other box" "rc=$rc $out"
for l in '' 'none 0' 'none@unreachable 0' '?? 1' 'c-003 1'; do
  cron "$l" 0
  [[ "$rc" == 1 && ! -e "$T/scanned" && -z "$(marker)" && "$(wc -l <"$T/posted")" == 1 ]] \
    && grep -q '^dev t1 c-001 desk-a alerts weekly-scan-missed: .*no readable dispatch lease' "$T/posted" \
    && pass "11b. lease '${l:-<no file>}': no scan, exit 1, one alert" || fail "11b. lease '$l'" "rc=$rc $(cat "$T/posted") $out"
done
cron 'c-003@box-b 1' 1
[[ "$rc" == 0 && -e "$T/scanned" && -z "$(marker)" ]] \
  && pass "11c. DRY_RUN=1 prints the plan on any box, without a marker" || fail "11c. dry run elsewhere" "rc=$rc $out"
# missed <hub answer> <alert, "" = none> <name>: last week has only the marker
S11="$T/scan11d"; mkdir -p "$S11"; : >"$S11/2026-09-25.other-box"
missed() {
  HUB="$1" _wfs_missed "$S11" 2026-10-02 >/dev/null 2>&1
  local got; got="$(cat "$S11/2026-10-02.missed.txt" 2>/dev/null)"
  if [[ -n "$2" ]]; then [[ "$got" == *"$2"* ]]; else [[ -z "$got" ]]; fi && pass "$3" || fail "$3" "$got"
}
missed "0 0 0" "did NOT run on 2026-09-25" "11d. only last week's marker, no summary at the hub: an alert"
missed "1 0 1" "" "11e. the marker and a summary at the hub: no alert"
missed "0 1 1" "" "11e. ... or an alert of that week at the hub: no second one"
missed "" "of 2026-09-25 could NOT be checked" "11f. the hub cannot be read: an alert that says so"
rm -f "$S11"/*; missed "0 0 0" "" "11g. nothing here, nothing at the hub: a first run, no alert"
for h in '0|0|3 did NOT run on' ' could NOT be checked'; do
  HUB_SQL="${h%% *}" cron 'c-003@box-b 1' 0
  [[ "$rc" == 0 && ! -e "$T/scanned" && "$(wc -l <"$T/posted")" == 1 ]] && grep -q "^dev t1 c-003 desk-a alerts weekly-scan-missed: .*${h#* }" "$T/posted" \
    && grep -q "Weekly full scan $(date -u -d '-7 days' +%F)\*\* " "$T/posted.sql" \
    && pass "11h. a box that is not the holder finds last week empty: one alert '${h#* }'" || fail "11h. non-holder" "rc=$rc $(cat "$T/posted") $out"
done
SCAN='echo m >"$WEEKLY_SCAN_DIR/$WEEKLY_SCAN_DATE.missed.txt"; false' HUB_SQL='0|0|1' cron 'c-003@box-a 1' 0
[[ "$rc" == 1 && "$(wc -l <"$T/posted")" == 1 ]] && grep -q 'weekly-scan-missed: .*did NOT run' "$T/posted" \
  && pass "11i. the holder's scan fails: last week's alert still goes out, exit 1" || fail "11i. failed scan" "rc=$rc $(cat "$T/posted") $out"
# 11j. `nice` is an exported function, like `date` in 10: the gate runs this
# file at nice 19 already, so the priority alone proves nothing
nice() { echo "$1 $2" >>"$POSTED.nice"; command nice "$@"; }
export -f nice
# shellcheck disable=SC2016  # expanded by the cron script's bash -c
SCAN='ps -o ni= -p $$ >"$POSTED.ni"' cron 'c-003@box-a 1' 0
unset -f nice
[[ "$rc" == 0 && "$(cat "$T/posted.nice" 2>/dev/null)" == "-n 19" && "$(tr -d ' ' <"$T/posted.ni")" == 19 ]] \
  && pass "11j. the scan runs under nice -n 19" || fail "11j. nice" "rc=$rc $(cat "$T/posted.nice" "$T/posted.ni" 2>&1) $out"

MOVE_TO='c-009@box-b 2' cron 'c-003@box-a 1' 0
[[ "$rc" == 0 && -e "$T/scanned" && "$(cat "$T/posted")" == "dev t1 c-003 desk-a spool-hub-ops" ]] \
  && pass "12a. no box-ci desk: the holder posts on the box's desk, also when the lease moves during the scan" || fail "12a. post" "rc=$rc $(cat "$T/posted") $out"
cron 'c-003@box-a 1' 0 --agent c-111 --box box-x
[[ "$(cat "$T/posted")" == "dev t1 c-111 box-x spool-hub-ops" ]] && pass "12b. --agent and --box win" || fail "12b. flags" "$(cat "$T/posted") $out"
mkdir -p "$T/home12/.local/share/csi-spl/cloud/dev/desk/t1/box-ci"
cron 'c-003@box-a 1' 0
[[ "$(cat "$T/posted")" == "dev t1 $SPL_OPS_AGENT box-ci spool-hub-ops" ]] \
  && pass "12c. a box with the box-ci desk posts as $SPL_OPS_AGENT" || fail "12c. box-ci" "$(cat "$T/posted") $out"

# 13. the csi-spl rows on a stub ./run that answers by action
X="$T/x13"; mkdir -p "$X/csi-spl-iac" "$X/logs"; tsv="$X/r.tsv"
# shellcheck disable=SC2034  # read by _wfs_row
dir="$X" date=2026-10-02
cat >"$X/csi-spl-iac/run" <<'STUB'
#!/bin/sh
case "$2$SEC_SCAN" in
  do_sec_eslint) echo "log=$RUN_LOG dir=$SEC_ESLINT_DIR path=$PATH"; echo "FATAL eslint not found (x) -- the scan proved nothing" ;;
  do_sec_scango) echo "FATAL control: go is not on PATH, cannot tidy the control module" ;;
  do_sec_scansecrets) echo "opts=$SEC_SCAN_GITLEAKS_LOG_OPTS"; echo "FATAL gitleaks: leaks found (redacted)"; echo "INFO finding: r in not found.env:1" ;;
  do_check_pre_push_lint) printf '  FAIL   300s  lint-wui-syntax (TIMED OUT: x)\n%sFATAL pre-push: 1 part(s) FAILED\n' "$EXTRA" ;;
  *) exit 0 ;;
esac
echo "FATAL Command '$2' failed at line 185 with status 1."; exit 1
STUB
chmod +x "$X/csi-spl-iac/run"
rows13() { : >"$tsv"; HOME="$X/h" XDG_CACHE_HOME='' SEC_ESLINT_DIR='' WEEKLY_SCAN_ROWS="spl-shellcheck spl-eslint spl-govulncheck spl-gitleaks spl-lint-rest" _wfs_spl_rows "$X" "$X/logs" 60 >/dev/null; cut -f1,2 "$tsv" | tr '\t\n' '=;'; }
got="$(rows13)"
[[ "$got" == "spl-shellcheck=PASS;spl-eslint=DID NOT RUN;spl-govulncheck=DID NOT RUN;spl-gitleaks=FAIL;spl-lint-rest=TIMEOUT;" ]] \
  && pass "13a. a missing tool reads DID NOT RUN, a timed-out part TIMEOUT, a finding FAIL" || fail "13a. verdicts" "$got"
got="$(EXTRA="$(printf '  FAIL     1s  lint-py (x)\n.')" rows13)"
[[ "$got" == *"spl-lint-rest=FAIL;" ]] && pass "13b. a part that failed beside a timed-out one is a FAIL" || fail "13b. mixed row" "$got"
grep -q "^log=compact dir=$X/h/.cache/csi-spl/eslint path=.*:/usr/local/go/bin$" "$X/logs/spl-eslint.log" && grep -qx 'opts=--remotes=origin' "$X/logs/spl-gitleaks.log" \
  && pass "13c. the rows get the plain log form, the eslint dir, go on PATH and the refs of origin" || fail "13c. row env" "$(cat "$X"/logs/*.log)"

# 14. an origin with two branches, a clone that fetched master only
O="$T/o14"; git init -q -b master "$O"; git -C "$O" commit -q --allow-empty -m a; git clone -q --single-branch "$O" "$T/c14"
git -C "$O" branch side
# the rows get a stub: only the fetch, the report and the verdict are looked at
scan14() { ( _wfs_root() { echo "$T/c14"; }; _wfs_spl_rows() { _wfs_row csi-spl spl-gitleaks "$(_wfs_verdict 1 "$T/l14")" - 1; }
  DRY_RUN=0 WEEKLY_SCAN_ROWS=spl-gitleaks WEEKLY_SCAN_DIR="$T/scan14" WEEKLY_SCAN_DATE=2026-10-02 do_check_weekly_full_scan 2>&1 ); }
echo "FATAL gitleaks: --log-opts=--remotes=origin selects no commit in /x -- the scan proved nothing" >"$T/l14"
out="$(scan14)"; R14="$T/scan14/2026-10-02"
git -C "$T/c14" rev-parse -q --verify refs/remotes/origin/side >/dev/null && ! grep -q 'FAILED' "$R14.md" "$R14.summary.txt" \
  && pass "14a. every branch of origin is fetched before the rows run" || fail "14a. fetch" "$out"
grep -q '^| spl-gitleaks | DID NOT RUN |' "$R14.summary.txt" && pass "14b. a gitleaks row that read no commit reads DID NOT RUN" || fail "14b. verdict" "$(cat "$R14.summary.txt")"
mv "$O" "$O.gone"; out="$(scan14)"
grep -q 'fetch of origin FAILED' "$R14.md" && grep -q 'fetch of origin FAILED' "$R14.summary.txt" \
  && pass "14c. a failed fetch is said in the report and the summary" || fail "14c. failed fetch" "$out"

echo "-- check-weekly-full-scan.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
