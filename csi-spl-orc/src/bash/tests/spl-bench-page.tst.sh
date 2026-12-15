#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_bench_page (SPL-8042) on a fake lease dir (the bench tick's
# fleet.bench + fleet.bench.sent.<box> records) and a stub page
# (BENCH_PAGE_CMD appends "<op>: <text>" to a file), the clock pinned:
#   1. sat benched 14 min -> no page; 16 min -> ONE page naming the box and
#      @HUM-10; a 2nd run at 17 min -> no duplicate; at 76 min -> page 2
#   2. sat back (its bench record gone) -> ONE back line; next run -> nothing
#   3. benched 10 min, then back -> no back line (it was never paged)
#   4. only the pager sends (the first ok box of the orch order that is not
#      the benched box); another box records the page and sends nothing
#   5. a LEASE_INTERMITTENT box is never paged
#   6. DRY_RUN=1 (the default) prints the page, sends nothing, writes no record
#   7. a page that fails is not recorded: the next run sends it
#   8. spl_box_benched (the one bench detection): a box silent past the health
#      read keeps its record and stays benched; a record fleet.bench reads ok is not
#   9. the lease tick starts the action only while a bench or page record exists
#  10. no pager (fleet.bench reads no other box ok): the page is not recorded,
#      so the first run with a pager sends it; a back line with no pager keeps
#      its record and goes out once a pager exists
#  11. the two real legs (do_spl_mail_send and do_spl_desk_post stubbed):
#      either one delivering is enough, both failing is a failed page, and
#      the recipient address is never in the output
#   RED CONTROL: the 17 min run with the page record gone pages a second
#   time, so case 1's "no duplicate" is the record's doing.
#   RED CONTROL 10: a record written with nothing sent blocks the retry, and
#   a back record removed with no pager loses the back line (the old code).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-bench-page spl-lane-map spl-dispatch-lease"
D="$T/spool/dispatch"; mkdir -p "$D"
printf 'LEASE_PRIORITY_ORCH=sat,box-b,box-desk\nLEASE_INTERMITTENT=pc-box\nASKS_OWNER=HUM-10\n' >"$D/lease.conf"
printf '#!/bin/sh\nprintf "%%s: " "$BENCH_PAGE_OP" >>%q\ncat >>%q\n' "$T/pages" "$T/pages" >"$T/page-ok"; chmod +x "$T/page-ok"
printf '#!/bin/sh\ncat >/dev/null\nexit 1\n' >"$T/page-fail"; chmod +x "$T/page-fail"
SINCE=2026-12-14T23:55:35Z; S0=$(date -u -d "$SINCE" +%s)

bench() {  # BOX [STATE_JSON]
  printf '%s 1 88c762fe 0 c-001\nBox %s benched (degraded: ...)\n' "$SINCE" "$1" >"$D/fleet.bench.sent.$1"
  local j="${2:-}"
  [ -n "$j" ] || j='{"sat":"benched","box-b":"ok","box-desk":"ok"}'
  printf '%s\n' "$j" >"$D/fleet.bench"
}
back() { rm -f "$D/fleet.bench.sent.$1"; printf '{"sat":"ok","box-b":"ok","box-desk":"ok"}\n' >"$D/fleet.bench"; }
run() {  # MINUTES_BENCHED [VAR=VALUE ...]
  local m="$1"; shift
  SNIPPET='do_spl_bench_page' in_orc SPOOL_ROOT="$T/spool" BENCH_PAGE_DIR="$D" LANE_BOX=box-b \
    BENCH_PAGE_CMD="$T/page-ok" BENCH_PAGE_NOW=$(( S0 + m * 60 )) DRY_RUN=0 "$@" 2>&1
}
n() { [ -s "$T/pages" ] && grep -c . "$T/pages" || echo 0; }

# 1. the 15 min threshold, the dedup and the hourly repeat
bench sat
out="$(run 14)"
[ "$(n)" = 0 ] && [ ! -e "$D/fleet.bench.page.sat" ] && grep -q "sat benched 14 min, under the 15 min before a page" <<<"$out" \
  && pass "1. benched 14 min -> no page" || fail "1. 14 min ($(n): $out)"
out="$(run 16)"
[ "$(n)" = 1 ] && grep -qF "page: **BOX BENCHED** @HUM-10 Box sat has been benched for 16 min (since $SINCE)" "$T/pages" \
  && pass "1. benched 16 min -> one page naming the box and the owner" || fail "1. 16 min ($(n): $(cat "$T/pages"); $out)"
cp "$D/fleet.bench.page.sat" "$T/rec16"
out="$(run 17)"
[ "$(n)" = 1 ] && grep -q "paged 1 min ago, next page in 59 min" <<<"$out" && pass "1. a 2nd run at 17 min -> no duplicate" || fail "1. dup ($(n): $out)"
run 76 >/dev/null
[ "$(n)" = 2 ] && [[ "$(tail -1 "$T/pages")" == "page: **BOX STILL BENCHED** @HUM-10 Box sat still benched after 1 h 16 min (since $SINCE), page 2." ]] \
  && pass "1. 60 min after the first page -> page 2" || fail "1. hourly ($(n): $(cat "$T/pages"))"
run 100 >/dev/null
[ "$(n)" = 2 ] && pass "1. 24 min after page 2 -> nothing" || fail "1. after page 2 ($(n))"

# RED CONTROL: without its page record, the 17 min run pages again
: >"$T/pages"; cp "$T/rec16" "$D/fleet.bench.page.sat"; rm -f "$D/fleet.bench.page.sat"
run 17 >/dev/null
[ "$(n)" = 1 ] && pass "RED CONTROL: with the page record gone, the 17 min run pages a second time" || fail "RED CONTROL ($(n))"

# 2. recovery: one back line, then nothing
: >"$T/pages"; back sat
out="$(run 120)"
[ "$(n)" = 1 ] && grep -qF "back: **BOX BACK** Box sat is back: benched $SINCE..$(date -u -d "@$(( S0 + 7200 ))" +%Y-%m-%dT%H:%M:%SZ) (2 h 0 min), 1 page(s) sent." "$T/pages" \
  && [ ! -e "$D/fleet.bench.page.sat" ] && pass "2. back -> one recovered line, the record gone" || fail "2. back ($(n): $(cat "$T/pages"); $out)"
run 121 >/dev/null
[ "$(n)" = 1 ] && pass "2. the next run -> nothing" || fail "2. again ($(n))"

# 3. never paged: no back line
: >"$T/pages"; bench sat; run 10 >/dev/null; back sat; run 40 >/dev/null
[ "$(n)" = 0 ] && pass "3. benched 10 min then back -> no line at all" || fail "3. short bench ($(n): $(cat "$T/pages"))"

# 4. only the pager sends
: >"$T/pages"; bench sat
out="$(run 16 LANE_BOX=box-desk)"
[ "$(n)" = 0 ] && [ -s "$D/fleet.bench.page.sat" ] && grep -q "the page about sat is box-b's to send" <<<"$out" \
  && pass "4. box-desk is not the pager (box-b is): records the page, sends nothing" || fail "4. not pager ($(n): $out)"
rm -f "$D"/fleet.bench.page.* "$D"/fleet.bench.sent.*
bench box-b '{"sat":"ok","box-b":"benched","box-desk":"ok"}'
run 16 LANE_BOX=sat >/dev/null
[ "$(n)" = 1 ] && grep -q "Box box-b has been benched" "$T/pages" && pass "4. box-b benched: sat, first of the orch order, pages it" || fail "4. sat pager ($(n): $(cat "$T/pages"))"
rm -f "$D"/fleet.bench.page.* "$D"/fleet.bench.sent.*

# 5. an intermittent box is never paged
: >"$T/pages"; bench pc-box '{"sat":"ok","box-b":"ok","pc-box":"benched"}'
out="$(run 300)"
[ "$(n)" = 0 ] && [ ! -e "$D/fleet.bench.page.pc-box" ] && grep -q "intermittent (LEASE_INTERMITTENT), never paged" <<<"$out" \
  && pass "5. a LEASE_INTERMITTENT box benched 5 h -> no page" || fail "5. intermittent ($(n): $out)"
rm -f "$D"/fleet.bench.sent.*

# 6. dry run
: >"$T/pages"; bench sat
out="$(run 16 DRY_RUN=1)"
[ "$(n)" = 0 ] && [ ! -e "$D/fleet.bench.page.sat" ] && grep -qF "PLAN page (pager box-b): **BOX BENCHED** @HUM-10 Box sat" <<<"$out" \
  && pass "6. DRY_RUN=1 prints the page, sends nothing, writes no record" || fail "6. dry ($(n): $out)"

# 7. a failed page is retried
out="$(run 16 BENCH_PAGE_CMD="$T/page-fail")"
[ ! -e "$D/fleet.bench.page.sat" ] && grep -q "WARN the page about sat did not go out; retried next run" <<<"$out" \
  && pass "7. a failed page is not recorded" || fail "7. failed ($out)"
run 17 >/dev/null
[ "$(n)" = 1 ] && pass "7. ...and the next run sends it" || fail "7. retry ($(n))"
rm -f "$D"/fleet.bench.page.* "$D"/fleet.bench.sent.*

# 8. the one bench detection
bench sat
a="$(SNIPPET="spl_box_benched '$D' $(( S0 + 36000 ))" in_orc IN_ORC_RUN=spl-bench-page)"
[ "$a" = "sat $S0 36000" ] && pass "8. spl_box_benched: sat silent 10 h (out of the health read) -> 'sat <since> 36000'" || fail "8. detection ($a)"
printf '{"sat":"ok"}\n' >"$D/fleet.bench"
a="$(SNIPPET="spl_box_benched '$D' $(( S0 + 60 ))" in_orc IN_ORC_RUN=spl-bench-page)"
[ -z "$a" ] && pass "8. a record fleet.bench reads ok -> not benched" || fail "8. ok record ($a)"
rm -f "$D"/fleet.bench.sent.*

# 9. the lease tick starts it only while a record exists
printf '#!/bin/sh\necho "$*" >>%q\n' "$T/started" >"$T/fake-run"; chmod +x "$T/fake-run"
tick() { SNIPPET='spl_lease_bench_page_tick; wait' in_orc LEASE_DIR="$D" LEASE_BENCH_PAGE=1 LEASE_ASKS_RUN="$T/fake-run" >/dev/null 2>&1; }
tick
[ ! -e "$T/started" ] && pass "9. no bench or page record -> the tick starts nothing" || fail "9. quiet ($(cat "$T/started"))"
bench sat; tick
wait_event 10 test -s "$T/started" && grep -q -- "-a do_spl_bench_page" "$T/started" && pass "9. a bench record -> the tick starts do_spl_bench_page" || fail "9. start ($(cat "$T/started" 2>/dev/null))"

# 10. no pager: nothing recorded, the page and the back line are retried
rm -f "$D"/fleet.bench.page.* "$D"/fleet.bench.sent.* "$T/pages"
bench sat '{"sat":"benched","box-b":"benched","box-desk":"benched"}'
out="$(run 16)"
[ "$(n)" = 0 ] && [ ! -e "$D/fleet.bench.page.sat" ] && grep -q "WARN the page about sat has no pager" <<<"$out" \
  && pass "10. no box reads ok at 16 min -> no page and no record" || fail "10. no pager ($(n): $out)"
bench sat
out="$(run 17)"
[ "$(n)" = 1 ] && grep -q "Box sat has been benched for 17 min" "$T/pages" && pass "10. box-b ok at 17 min -> the page goes out then" || fail "10. retry ($(n): $out)"
rm -f "$D/fleet.bench.sent.sat"; printf '{"sat":"ok","box-b":"benched","box-desk":"benched"}\n' >"$D/fleet.bench"
out="$(run 30)"
[ "$(n)" = 1 ] && [ -s "$D/fleet.bench.page.sat" ] && grep -q "WARN the back line about sat has no pager" <<<"$out" \
  && pass "10. back with no pager -> no line, the record kept" || fail "10. back no pager ($(n): $out)"
back sat; run 31 >/dev/null
[ "$(n)" = 2 ] && grep -q "back: \*\*BOX BACK\*\* Box sat is back" "$T/pages" && [ ! -e "$D/fleet.bench.page.sat" ] \
  && pass "10. a pager again -> the back line goes out, the record gone" || fail "10. back retry ($(n): $(cat "$T/pages"))"
# RED CONTROL 10: what the old code did. A page record written with nothing
# sent blocks the 17 min run, and a back record removed with no pager means
# no back line ever, so case 10's passes are the not-recording's doing.
rm -f "$D"/fleet.bench.page.* "$T/pages"
bench sat; printf '%s %s 1\n' "$S0" $(( S0 + 16 * 60 )) >"$D/fleet.bench.page.sat"
run 17 >/dev/null
[ "$(n)" = 0 ] && pass "RED CONTROL 10: a page recorded with nothing sent -> the 17 min run sends nothing" || fail "RED CONTROL 10 page ($(n))"
back sat; rm -f "$D/fleet.bench.page.sat"; run 31 >/dev/null
[ "$(n)" = 0 ] && pass "RED CONTROL 10: a back record removed with no pager -> no back line ever" || fail "RED CONTROL 10 back ($(n))"
rm -f "$D"/fleet.bench.page.* "$D"/fleet.bench.sent.*

# 11. the real legs, the senders stubbed
printf 'env:\n  gcp:\n    alert_email_1: page-1@example.com\n    alert_email_2: page-2@example.com\n' >"$T/cnf.yaml"
legs() {  # MAIL_RC POST_RC
  SNIPPET="do_spl_cloud_cnf() { return 0; }
    do_spl_mail_send() { echo \"mail \$TO\" >>'$T/legs'; return $1; }
    do_spl_desk_post() { echo \"post \$DESK_CHANNEL \$DESK_BODY\" >>'$T/legs'; return $2; }
    spl_bench_page_send page '**BOX BENCHED** Box sat x'; echo rc=\$?" \
    in_orc SPL_CNF="$T/cnf.yaml" LANE_ENV=dev LANE_MODE=hub LANE_HUB_CMD= LEASE_ORCH=c-001 LANE_TENANT=t1 LANE_DESK_BOX=box-b 2>&1
}
: >"$T/legs"; out="$(legs 1 0)"
grep -q "rc=0" <<<"$out" && [ "$(grep -c '^mail ' "$T/legs")" = 2 ] && grep -q '^post alerts \*\*BOX BENCHED\*\*' "$T/legs" \
  && pass "11. both mails fail, the #alerts post goes -> sent" || fail "11. mail fail ($out; $(cat "$T/legs"))"
: >"$T/legs"; out="$(legs 0 1)"
grep -q "rc=0" <<<"$out" && grep -q "OK mailed the page to cnf env.gcp.alert_email_1" <<<"$out" \
  && pass "11. the post fails, the mails go -> sent" || fail "11. post fail ($out)"
: >"$T/legs"; out="$(legs 1 1)"
grep -q "rc=1" <<<"$out" && pass "11. both legs fail -> not sent" || fail "11. both fail ($out)"
! grep -q "example.com" <<<"$out" && pass "11. no recipient address in the output" || fail "11. address leaked ($out)"

[ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
