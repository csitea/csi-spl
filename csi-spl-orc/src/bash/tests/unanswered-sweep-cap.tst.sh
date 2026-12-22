#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8963. do_spl_unanswered_sweep lists every unanswered topic of
#          a burst larger than one note (SWEEP_MAX_ITEMS rows). Fixture rows,
#          a scratch spool root, a fake sender; no hub.
#          prd 2026-12-20: an owner multicast to ~40 topics at 23:49Z, a
#          second owner post at 23:54Z; the 23:55Z note said "94 new" and
#          showed 40 rows ("... and 54 more"), yet all 94 were recorded as
#          sent, so the 54 cut ones were never in any note: t1 a2e64d82 among
#          them, answered 106 min later.
#   1. 40 topics plus one whose last two posts are a multicast owner post and
#      a later owner post, no agent post after them, swept every minute for
#      10 minutes with the cron's SWEEP_MIN_AGE=3 SWEEP_ESCALATE_AGE=5 and
#      the default 40 rows per note: that topic is listed NEW to the holder
#      once, then escalated once. RED on origin/master 25157b344b: in no note
#   2. every one of the 41 topics is NEW once and ESC once; the first note
#      shows 40 rows and says the 41st is due again in the next sweep
#   3. CONTROL: 39 topics (one note's worth): each NEW once, all in the
#      first note, as before
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
M0=1790000000
TARGET=a2e64d82-0000-4000-8000-000000000041
cat >"$T/send.sh" <<'SH'
#!/usr/bin/env bash
to="" body=""
while [ $# -gt 0 ]; do case "$1" in --to) to="$2"; shift 2 ;; --body-file) body="$2"; shift 2 ;; *) shift ;; esac; done
{ echo "TO $to"; cat "$body"; echo; echo "END"; } >>"$SEND_LOG"
SH
chmod +x "$T/send.sh"

# tenant name chan task msg epoch who to by topic cstate files body first_ts first_msg prio seat
r() { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@"; }
# rows <n others> <out>: n topics whose oldest unanswered post is the
# multicast at M0, plus (when n is 40) the target, its multicast copy at
# M0 (the same second) and the owner's later post at M0+125 its last line
rows() {
  local i
  for ((i = 1; i <= $1; i++)); do
    r t1 "" scheduled-runs "$(printf '00000000-0000-4000-8000-%012d' "$i")" "$(printf '20000000-0000-4000-8000-%012d' "$i")" \
      $((M0 + 120)) HUM-10 ALL-0 human open live - "what are the top 3 actions" $M0 "$(printf '10000000-0000-4000-8000-%012d' "$i")" 3 ""
  done
  [[ "$1" == 40 ]] &&
    r t1 "" spool-hub-ui "$TARGET" 20000000-0000-4000-8000-000000000041 \
      $((M0 + 125)) HUM-10 ALL-0 human open live - "a later owner post" $M0 10000000-0000-4000-8000-000000000041 3 ""
  return 0
}

# run <rows file> <spool root> <send log>: swept every minute, minutes 1..10
run() {
  local m
  mkdir -p "$2/dispatch"
  echo "c-003 $M0" >"$2/dispatch/lease"
  printf 'LEASE_MASTER=c-003\nLEASE_FAILOVER=c-002\nLEASE_ORCH=c-001\n' >"$2/dispatch/lease.conf"
  for ((m = 1; m <= 10; m++)); do
    env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$2" ENV=prd SWEEP_ROWS_FILE="$1" SWEEP_SEND="$T/send.sh" \
      SEND_LOG="$3" SWEEP_NOW=$((M0 + 60 * m)) HOME="$T/home" ACK_DEFER_S=0 DELIVER=1 \
      SWEEP_MIN_AGE=3 SWEEP_ESCALATE_AGE=5 bash -c '
      set -uo pipefail
      do_log() { echo "$*"; }
      source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
      source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep.func.sh"
      do_spl_unanswered_sweep' >>"$T/out" 2>&1 || { echo "sweep minute $m failed"; return 1; }
  done
}

# --- 1 + 2. a burst of 41 -------------------------------------------------------------
rows 40 >"$T/rows41"
run "$T/rows41" "$T/s41" "$T/sent41" || fail "1. a sweep failed: $(tail -5 "$T/out")"
new_t="$(grep -c "^| NEW | t1 | #spool-hub-ui | $TARGET |" "$T/sent41")"
esc_t="$(grep -c "^| ESC | t1 | #spool-hub-ui | $TARGET |" "$T/sent41")"
[[ "$new_t" == 1 && "$esc_t" == 1 ]] &&
  pass "1. the topic with a multicast post and a later owner post is listed NEW once and escalated once" ||
  fail "1. target NEW=$new_t ESC=$esc_t (want 1 and 1)"
# shellcheck disable=SC2016 # awk program
bad="$(awk -F' \\| ' '/^\| (NEW|ESC) \| t1 \|/ { n[$1 FS $4]++ } END { for (k in n) if (n[k] != 1) print k, n[k] }' "$T/sent41")"
[[ "$(grep -c '^| NEW | t1 |' "$T/sent41")" == 41 && "$(grep -c '^| ESC | t1 |' "$T/sent41")" == 41 && -z "$bad" ]] &&
  pass "2. each of the 41 topics is NEW once and ESC once" ||
  fail "2. NEW=$(grep -c '^| NEW | t1 |' "$T/sent41") ESC=$(grep -c '^| ESC | t1 |' "$T/sent41") repeats: $bad"
first="$(awk '/^TO /{n++} n==1' "$T/sent41")"
[[ "$(grep -c '^| NEW |' <<<"$first")" == 40 ]] && grep -q '^\.\.\. and 1 more, due again in the next sweep' <<<"$first" &&
  pass "2. the first note shows 40 rows and says the 41st is due again" || fail "2. first note: $(head -3 <<<"$first") / $(grep 'more' <<<"$first")"

# --- 3. CONTROL: one note's worth -------------------------------------------------------
rows 39 >"$T/rows39"
run "$T/rows39" "$T/s39" "$T/sent39" || fail "3. a sweep failed: $(tail -5 "$T/out")"
first="$(awk '/^TO /{n++} n==1' "$T/sent39")"
[[ "$(grep -c '^| NEW | t1 |' "$T/sent39")" == 39 && "$(grep -c '^| NEW |' <<<"$first")" == 39 ]] && ! grep -q 'more, due again' "$T/sent39" &&
  pass "3. CONTROL: 39 topics, each NEW once, all in the first note" ||
  fail "3. NEW=$(grep -c '^| NEW | t1 |' "$T/sent39") first=$(grep -c '^| NEW |' <<<"$first")"

echo "---"
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
