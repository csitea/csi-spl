#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: every jq / gh --jq call of csi-spl-iac that parses a time with
#          fromdate or fromdateiso8601 runs under TZ=UTC (SPL-7979, spec 207
#          T02). jq 1.6 shifts such a time by an hour on a summer date when TZ
#          is a zone with summer time; jq 1.7 does not, so a wrong result shows
#          on some boxes only. The stubs record the TZ each call was handed,
#          so this test reads the same on every jq. Offline: gh and gcloud are
#          stubs; the caller's own zone is Europe/Helsinki.
#   1. each of the 6 call sites hands TZ=UTC to jq or gh
#   2. no line with fromdate / fromdateiso8601 lacks the TZ=UTC mark (the
#      static control of spec 207 section 2.1), so a new call site is seen
#   RED CONTROL: a copy of the actions without the TZ=UTC prefix: all 6 sites
#   of check 1 read Europe/Helsinki
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
RUN="$PROJ_ROOT/src/bash/run"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }

FILES=(check-ci-gate-stuck gcp-hub-unrouted-check gcp-purge-prd-backups report-ci-gate report-ci-red-note)
mkdir -p "$T/stub" "$T/red" "$T/repo"
git -C "$T/repo" init -q
JQ_REAL=$(command -v jq); export JQ_REAL TZ_LOG="$T/tz.log"
# jq: logs the zone of a call whose filter (argv, or stdin with -f) parses a time
cat >"$T/stub/jq" <<'STUB'
#!/usr/bin/env bash
f="$*"
if [[ "$f" == *"-f /dev/stdin"* ]]; then
  body=$(cat)
  [[ "$body" == *fromdate* ]] && echo "jq ${TZ:-unset}" >>"$TZ_LOG"
  exec "$JQ_REAL" "$@" <<<"$body"
fi
[[ "$f" == *fromdate* ]] && echo "jq ${TZ:-unset}" >>"$TZ_LOG"
exec "$JQ_REAL" "$@"
STUB
# gh: `run list` logs its zone and fails, so the caller stops there; the jobs
# read answers one finished and one queued job
cat >"$T/stub/gh" <<'STUB'
#!/usr/bin/env bash
if [[ "$1 $2" == "run list" ]]; then
  [[ "$*" == *fromdate* ]] && echo "gh ${TZ:-unset}" >>"$TZ_LOG"
  exit 1
fi
echo '{"jobs":[{"id":1,"name":"a","conclusion":"success","status":"completed","created_at":"2026-07-01T00:00:00Z","started_at":"2026-07-01T00:00:00Z","completed_at":"2026-07-01T00:05:00Z"},{"id":2,"name":"b","status":"queued","created_at":"2026-07-01T00:00:00Z"}]}'
STUB
cat >"$T/stub/gcloud" <<'STUB'
#!/usr/bin/env bash
echo '[{"url":"gs://b/p/x#1","metadata":{"name":"p/x","timeCreated":"2026-07-01T00:00:00.000000+00:00"}}]'
STUB
chmod +x "$T/stub/"*
echo '[]' >"$T/entries.json"

# sites <run dir> - run each call site once from a Helsinki shell; prints
# "<site> <tool> <zone it was handed>" per site, "none" when it never ran
sites() {
  local spec name file cmd
  while IFS='|' read -r name file cmd; do
    : >"$TZ_LOG"
    ( cd "$T/repo" && env PATH="$T/stub:$PATH" TZ=Europe/Helsinki TMPDIR="$T" \
        CI_RED_NOTE_TO=c-900@b1 CI_RED_NOTE_BOX=b1 CI_RED_NOTE_STATE="$T/s" CI_RED_NOTE_LANE_STATE="$T/l" CI_RED_NOTE_HWM="$T/h" \
        bash -c 'do_log() { echo "$*"; }; source "$1/report-ci-gate.func.sh"; source "$1/$2.func.sh"; T=$3; eval "$4"' \
        _ "$1" "$file" "$T" "$cmd" ) >"$T/out-$name" 2>&1
    spec=$(sort -u "$TZ_LOG" | paste -sd,)
    echo "$name ${spec:-none}"
  done <<'SITES'
stuck-job|check-ci-gate-stuck|_cgs_stuck_job 1 1782867600 5
hub-unrouted|gcp-hub-unrouted-check|_spl_hub_unrouted_rows "$T/entries.json" 60 30 2026-07-01T00:00:00Z
purge-list|gcp-purge-prd-backups|_gcp_purge_prd_bkp_list gs://b --account=x p/ 1782864000 before 1782867600
gate-runs|report-ci-gate|do_report_ci_gate
gate-jobs|report-ci-gate|rm -f "$T"/jobs-1.* "$T"/dur-1.tsv; _rcg_run_jobs "$T" 1
red-note-runs|report-ci-red-note|do_report_ci_red_note
SITES
}

# --- 1. every call site hands TZ=UTC ----------------------------------------
sites "$RUN" >"$T/got"
while read -r name tool zone; do
  if [[ "$zone" == UTC ]]; then pass "1. $name: $tool runs under TZ=UTC"
  else fail "1. $name: got '$tool $zone', not TZ=UTC"; sed 's/^/    | /' "$T/out-$name"; fi
done <"$T/got"
n=$(grep -c . "$T/got")
[[ "$n" == 6 ]] && pass "1. 6 call sites read" || fail "1. $n call sites read, not 6"

# --- 2. the static control of spec 207 section 2.1 --------------------------
bare=$(grep -rnE 'fromdateiso8601|fromdate\b' "$PROJ_ROOT/src/bash/run" "$PROJ_ROOT/src/bash/scripts" "$PROJ_ROOT/lib" --include='*.sh' |
  grep -v 'TZ=UTC' | grep -vE ':[0-9]+:[[:space:]]*#')
[[ -z "$bare" ]] && pass "2. no fromdate line without its TZ=UTC mark" \
  || { fail "2. a fromdate call with no TZ=UTC: run its jq under TZ=UTC and mark the line"; sed 's/^/    | /' <<<"$bare"; }

# --- RED CONTROL: the prefix removed ----------------------------------------
for f in "${FILES[@]}"; do sed -E 's/TZ=UTC (jq -|gh )/\1/' "$RUN/$f.func.sh" >"$T/red/$f.func.sh"; done
sites "$T/red" >"$T/got-red"
n=$(grep -cE ' (jq|gh) Europe/Helsinki$' "$T/got-red")
[[ "$n" == 6 ]] && pass "RED CONTROL: without the prefix all 6 sites run under Europe/Helsinki, so check 1 goes red" \
  || { fail "RED CONTROL: $n of 6 sites lost the zone: check 1 proves nothing"; sed 's/^/    | /' "$T/got-red"; }

[[ $fails -eq 0 ]] && echo "PASS: all jq-fromdate-utc.tst.sh assertions" || echo "FAIL: $fails assertion(s) in jq-fromdate-utc.tst.sh"
[[ $fails -eq 0 ]]
