#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_wui_wait and wui-wait.py (spec 066 section 14, SPL-9763): a
#          release is judged by the time people waited. No network, no hub: the
#          document is built here, the #alerts note goes to a file.
#   1. enough visits on both sides: ok / SLOWER than before / OVER the limit
#   2. too few visits (n, or one tab with many): never a verdict, and the
#      neighbouring releases are taken together instead
#   3. a version number that comes back belongs to its newest deploy
#   4. a slowdown is told once, again only after it was over; a failed note is
#      told again; a limit nobody approved alerts nobody
#   5. the package: over a ceiling, a jump, and no size recorded
#   6. propose: a limit from the spread; none from too little or too noisy data;
#      the shipped limits are the ones the owner's message approved
#   8. the lab: a change over the noise, one inside it, noise too large, too
#      few rounds; the lab action's refusals; the cron's command line
#   7. the action: the SQL is one statement, people only; refusals; dry run;
#      over a shipped, approved limit is one note in two runs, under it none
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
PY="$PROJ_ROOT/src/bash/scripts/wui-wait.py"
has() { grep -qF -- "$1" "$T/out"; }

# doc <file> <python building `rel` and `add(build, at, n, ms, tabs, ...)`>
doc() {
  python3 - "$1" "$2" <<'PY'
import json, sys
rel, samples = [], []
def add(build, at, n, ms, tabs=40, metric="switch_view", device="phone", visit=None):
    for i in range(n):
        samples.append([at, f"{build}-{at}-{i % tabs}", metric, ms + i % 7, device, visit, build])
exec(sys.argv[2])
print(json.dumps({"kind": "wui-wait", "days": 14, "releases": rel, "samples": samples}), file=open(sys.argv[1], "w"))
PY
}
cat >"$T/limits.json" <<'J'
{"approved_by": "", "limits": {"switch_view phone": {"limit_ms": 900, "min_n": 50, "min_sessions": 10, "slower_factor": 1.5}}}
J
sed 's/"approved_by": ""/"approved_by": "msg 1"/' "$T/limits.json" >"$T/approved.json"
echo '{"ceilings": {"ci_initial_gzip_kb": 154.6, "ci_home_gzip_kb": 348.5}}' >"$T/bud.json"
cmp_() { local d="$1" l="$2"; shift 2; python3 "$PY" compare --input "$d" --limits "$l" --budgets "$T/bud.json" "$@" >"$T/out" 2>&1; }
R4='rel += [["v1.0.%d-c5" % i, 100000 * i, None, None, None, None] for i in (1, 2, 3, 4)]'

# --- 1 --------------------------------------------------------------------------
doc "$T/ok" "$R4; add('1.0.3', 300100, 60, 500); add('1.0.4', 400100, 60, 600)"
cmp_ "$T/ok" "$T/limits.json" && has '| switch_view | phone | - | 1.0.4 | 60 | 605 | 1.0.3 | 60 | 505 | ok |' \
  && pass "1. enough visits, 20 % slower: ok, n and p75 of both releases" || fail "1 ok: $(cat "$T/out")"
doc "$T/slow" "$R4; add('1.0.3', 300100, 60, 500); add('1.0.4', 400100, 60, 800)"
cmp_ "$T/slow" "$T/limits.json" && has '| 60 | 505 | SLOWER than before |' \
  && pass "1. 1.6 times the p75 of the release before: SLOWER than before" || fail "1 slow: $(cat "$T/out")"
doc "$T/over" "$R4; add('1.0.3', 300100, 60, 880); add('1.0.4', 400100, 60, 950)"
cmp_ "$T/over" "$T/limits.json" && has 'OVER the limit 900 ms' && ! has 'SLOWER' \
  && pass "1. over the limit, not slower than before: OVER the limit" || fail "1 over: $(cat "$T/out")"

# --- 2 --------------------------------------------------------------------------
doc "$T/few" "$R4; add('1.0.3', 300100, 49, 500); add('1.0.4', 400100, 49, 5000)"
cmp_ "$T/few" "$T/limits.json" --alerts "$T/a" && has 'too few visits to judge (needs 50 in 10 tabs on each side)' \
  && ! has SLOWER && [[ ! -s "$T/a" ]] && pass "2. 49 of 50 visits, ten times slower: too few, no verdict, no alert" || fail "2 few: $(cat "$T/out")"
doc "$T/onetab" "$R4; add('1.0.3', 300100, 60, 500); add('1.0.4', 400100, 60, 5000, tabs=1)"
cmp_ "$T/onetab" "$T/limits.json" && ! has SLOWER && has 'too few visits' \
  && pass "2. 60 samples of one tab are not 60 visits: no verdict" || fail "2 one tab: $(cat "$T/out")"
doc "$T/wide" "$R4; [add('1.0.%d' % i, 100000 * i + 100, 30, 500 if i < 3 else 900) for i in (1, 2, 3, 4)]"
cmp_ "$T/wide" "$T/limits.json" --alerts "$T/a" && has '| 1.0.3..1.0.4 (2) | 60 | 905 | 1.0.1..1.0.2 (2) | 60 | 505 | SLOWER than before' \
  && grep -qF 'switch_view phone, p75 905 ms (n 60, release 1.0.3..1.0.4 (2)) against 505 ms before (n 60, 1.0.1..1.0.2 (2))' "$T/a" \
  && [[ "$(wc -l <"$T/a")" == 1 ]] \
  && pass "2. two releases together have enough: the verdict and the alert name both spans, both p75, both n" || fail "2 wide: $(cat "$T/out" "$T/a")"

# --- 3 --------------------------------------------------------------------------
doc "$T/cycle" 'rel += [["v1.0.4-c4", 100000, None, None, None, None], ["v1.0.3-c5", 300000, None, None, None, None], ["v1.0.4-c5", 400000, None, None, None, None]]
add("1.0.4", 100100, 60, 5000); add("1.0.3", 300100, 60, 500); add("1.0.4", 400100, 60, 510); add("9.9.9", 400100, 5, 1)'
cmp_ "$T/cycle" "$T/limits.json" && has '| 1.0.4 | 60 | 515 | 1.0.3 | 60 | 505 | ok |' && has '(5 of no known release)' \
  && pass "3. a version number used twice: each visit counts in its own deploy, unknown builds are counted" || fail "3: $(cat "$T/out")"

# --- 4 --------------------------------------------------------------------------
al() { cmp_ "$1" "$2" --alerts "$T/a" --state "$T/st" --state-out "$T/st.new"; }
al "$T/slow" "$T/limits.json"; one=$(wc -l <"$T/a"); mv "$T/st.new" "$T/st"
al "$T/slow" "$T/limits.json"; two=$(wc -l <"$T/a")
al "$T/few" "$T/limits.json"; mv "$T/st.new" "$T/st"; al "$T/slow" "$T/limits.json"; few=$(wc -l <"$T/a")
al "$T/ok" "$T/limits.json"; mv "$T/st.new" "$T/st"; al "$T/slow" "$T/limits.json"; again=$(wc -l <"$T/a")
[[ "$one $two $few $again" == "1 0 0 1" ]] && pass "4. told once; too few visits does not end it; after an ok it is told again" || fail "4. $one $two $few $again"
rm -f "$T/st"
al "$T/over" "$T/limits.json"; [[ ! -s "$T/a" ]] && has 'PROPOSED, not approved' && pass "4. a limit nobody approved alerts nobody" || fail "4 proposed: $(cat "$T/a")"
al "$T/over" "$T/approved.json"; grep -q 'against the limit 900 ms' "$T/a" && pass "4. CONTROL: the same limit, approved, alerts" || fail "4 approved: $(cat "$T/a" "$T/out")"

# --- 5 --------------------------------------------------------------------------
doc "$T/pkg" 'rel += [["1.0.1", 100000, 4000, 90000, 153.0, 340.0], ["1.0.2", 200000, None, None, None, None], ["1.0.3", 300000, 4100, 95000, 155.5, 340.5]]'
cmp_ "$T/pkg" "$T/limits.json" --alerts "$T/a"
has 'whole package of 1.0.3: 4100 files, 95000 KB (+5000 KB against 1.0.1), first download 155.5 KB' \
  && grep -q '^Package size warning: first download 155.5 KB over 154.6 KB' "$T/a" && grep -q '^Package size jump: first download 153 -> 155.5 KB' "$T/a" \
  && grep -q '^Package size jump: whole package' "$T/a" && [[ "$(wc -l <"$T/a")" == 3 ]] \
  && pass "5. over the ceiling, a 2.5 KB jump of the first download and a 5.6 % jump of the whole: three lines" || fail "5: $(cat "$T/out" "$T/a")"
cmp_ "$T/pkg" "$T/limits.json" --release 1.0.2 --alerts "$T/a"; has 'not recorded for this release' && [[ ! -s "$T/a" ]] \
  && pass "5. no size recorded: said, no alert" || fail "5 none: $(cat "$T/out")"

# --- 6 --------------------------------------------------------------------------
doc "$T/prop" 'import random
r = random.Random(5)
for s in range(300):
    samples += [[1, f"calm{s}", "switch_view", int(400 + r.random() * 200), "phone", None, "1"] for _ in range(4)]
    samples += [[1, f"wild{s}", "send_ack", int(10 ** (1 + 4 * r.random())), "phone", None, "1"]]
samples += [[1, f"few{s}", "load_messages", 3000, "phone", "first", "1"] for s in range(30)]'
python3 "$PY" propose --input "$T/prop" --source test >"$T/out"
jq -e '.limits["switch_view phone"] | .min_n == 20 and .slower_factor == 1.5 and .limit_ms >= .seen.p75_ms and .limit_ms < 700' "$T/out" >/dev/null \
  && jq -e '(.approved_by == "") and ([.limits["send_ack phone"], .limits["load_messages phone, first visits"], .limits["switch_view desktop"]] | all(.limit_ms == null and .min_n == null))' "$T/out" >/dev/null \
  && pass "6. a calm metric gets a limit at or above today's p75; a noisy, a small and an empty one get none" || fail "6: $(cat "$T/out")"
doc "$T/late" 'for i in range(400):
    samples.append([i, f"t{i}", "switch_view", 500 + i % 90 + (400 if i >= 380 else 0), "phone", None, "1"])'
python3 "$PY" propose --input "$T/late" --source test >"$T/out"
jq -e '.limits["switch_view phone"] | .limit_ms >= 900 and .seen.p75_ms < 600' "$T/out" >/dev/null \
  && pass "6. the last 20 visits were slower: the limit is not under what production does today" || fail "6 late: $(jq -c '.limits["switch_view phone"]' "$T/out")"
# HUM-10 approved these seven values (and that the other five have none) in this
# message; a later change of a limit needs a new approval, so a new id here.
SHIPPED="$PROJ_ROOT/cnf/wui-wait/limits.json" OK_MSG=06aaabba-6302-48fe-a5bf-6e6a38df4f31
jq -e --arg ok "$OK_MSG" '.approved_by == $ok and (.source | length > 50) and ([.limits[] | select(.limit_ms != null and (.limit_ms < .seen.p75_ms or .limit_ms < .seen.worst_p75_ms or .min_n < 20))] | length == 0)' \
  "$SHIPPED" >/dev/null && pass "6. the committed limits: a source, approved by the owner's message, none under what production does today" || fail "6. committed limits"
jq -e '(.limits | map_values(.limit_ms)) == {
  "load_messages phone, first visits": null, "load_messages desktop, first visits": null,
  "load_messages phone, repeat visits": null, "load_messages desktop, repeat visits": null,
  "load_messages phone, all visits": 11000, "load_messages desktop, all visits": null,
  "switch_view phone": 1100, "switch_view desktop": 780, "send_ack phone": 540, "send_ack desktop": 810,
  "type_next_paint phone": 32, "type_next_paint desktop": 42}' "$SHIPPED" >/dev/null \
  && pass "6. the committed limits are the seven approved values, the other five are null" || fail "6. a limit changed without a new approval: $(jq -c '.limits | map_values(.limit_ms)' "$SHIPPED")"

# --- 7 --------------------------------------------------------------------------
act() {
  env -u DRY_RUN PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$T/state" SPL_ORG_APP=csi-spl T="$T" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    do_spl_cloud_cnf() { :; }
    do_spl_db_query() { printf "%s" "$SQL" >"$T/sql"; echo "INFO proxy up"; cat "$T/slow"; }
    source "$PROJ_PATH/src/bash/run/spl-wui-wait.func.sh"
    do_spl_wui_wait' >"$T/out" 2>&1
}
act ENV=prd WAIT_LIMITS="$T/limits.json"; rc=$?
[[ $rc == 0 && ! -e "$T/state" ]] && has 'DRY_RUN would post in #alerts' && has 'Slower for people: switch_view phone' \
  && pass "7. dry run: reads the hub's answer between log lines, prints the note, keeps no state" || fail "7 dry: rc $rc $(cat "$T/out")"
! grep -q ';' "$T/sql" && grep -q 'auto IS FALSE OR (auto IS NULL AND device' "$T/sql" && ! grep -qiE '\b(insert|update|delete)\b' "$T/sql" \
  && pass "7. one read-only statement, automated browsers left out" || fail "7 sql: $(cat "$T/sql")"
act ENV=prd WAIT_LIMITS="$T/limits.json" DRY_RUN=0 WAIT_ALERT_CMD='false'; rc=$?
[[ $rc == 1 && ! -e "$T/state/wui-wait/told.json" ]] && pass "7. a failed note: rc 1, nothing marked as told" || fail "7 failed note: rc $rc"
act ENV=prd WAIT_LIMITS="$T/limits.json" DRY_RUN=0 WAIT_ALERT_CMD="cat >>$T/note"; r1=$?
act ENV=prd WAIT_LIMITS="$T/limits.json" DRY_RUN=0 WAIT_ALERT_CMD="cat >>$T/note"; r2=$?
[[ "$r1$r2" == 00 && "$(grep -c 'Slower for people' "$T/note")" == 1 ]] && pass "7. two runs, one note" || fail "7 twice: $r1$r2 $(cat "$T/note")"
# the shipped file: switch_view phone may take 1100 ms, and 1.1 times the release before is not "slower"
lim() { rm -rf "$T/state" "$T/note"; : >"$T/note"; for _ in 1 2; do act ENV=prd WAIT_LIMITS="$SHIPPED" WAIT_INPUT="$1" DRY_RUN=0 WAIT_ALERT_CMD="echo NOTE >>$T/note; cat >>$T/note" || return 1; done; }
doc "$T/lim_over" "$R4; add('1.0.3', 300100, 210, 1050); add('1.0.4', 400100, 210, 1150)"
lim "$T/lim_over" && has 'OVER the limit 1100 ms' && ! has SLOWER && [[ "$(grep -c '^NOTE' "$T/note")" == 1 && "$(grep -c 'Slower for people' "$T/note")" == 1 ]] \
  && grep -qF 'switch_view phone, p75 1155 ms (n 210, release 1.0.4) against the limit 1100 ms' "$T/note" \
  && pass "7. over a shipped, approved limit: one note, none on the second run" || fail "7 over the limit: $(cat "$T/note" "$T/out")"
doc "$T/lim_under" "$R4; add('1.0.3', 300100, 210, 1000); add('1.0.4', 400100, 210, 1080)"
lim "$T/lim_under" && has '| 1.0.4 | 210 | 1085 | 1.0.3 | 210 | 1005 | ok |' && [[ ! -s "$T/note" ]] \
  && pass "7. under the shipped limit, enough visits: no note in two runs" || fail "7 under the limit: $(cat "$T/note" "$T/out")"
for bad in WAIT_CMD=stop WAIT_DAYS=0 WAIT_DAYS=21 DRY_RUN=2 WAIT_RELEASE=8.8.8; do
  act ENV=prd WAIT_LIMITS="$T/limits.json" "$bad" && fail "7. $bad was taken" || pass "7. $bad is refused"
done

# --- 8 --------------------------------------------------------------------------
# lab <file> <head factor> <spread %> <rounds>
lab() {
  python3 - "$@" <<'PY'
import json, random, sys
out, factor, spread, rounds = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]) / 100, int(sys.argv[4])
rng, samples = random.Random(3), []
for arm in ("base", "base2", "head"):
    for n in range(rounds):
        for metric, visit, ms in (("load_messages", "first", 9000), ("load_messages", "repeat", 3000), ("switch_view", None, 700), ("send_ack", None, 200), ("type_next_paint", None, 90)):
            f = factor if arm == "head" and visit == "first" else 1
            samples.append([arm, n, metric, round(ms * f * (1 + rng.uniform(-spread, spread))), visit])
json.dump({"kind": "wui-wait-lab", "rounds": rounds, "samples": samples}, open(out, "w"))
PY
  python3 "$PY" lab --input "$1" >"$T/out" 2>&1
}
lab "$T/l1" 1.2 2 10 && [[ "$(grep -c SLOWER "$T/out")" == 1 ]] && grep -q '^| load_messages | first .*| SLOWER |$' "$T/out" \
  && pass "8. 20 % slower at 2 % spread: SLOWER, and only the row that changed" || fail "8 slower: $(cat "$T/out")"
lab "$T/l2" 1.0 2 10 && ! has SLOWER && ! has faster && ! has 'information only' \
  && pass "8. the same build on both sides: no difference beyond the noise" || fail "8 same: $(cat "$T/out")"
lab "$T/l3" 1.05 60 10 && ! has SLOWER && has 'information only, the noise is larger' \
  && pass "8. a noisy machine: no verdict, and it says it is information only" || fail "8 noisy: $(cat "$T/out")"
lab "$T/l4" 3 2 4 && ! has SLOWER && [[ "$(grep -c 'too few rounds' "$T/out")" == 5 ]] \
  && pass "8. 4 rounds: too few to judge, even three times slower" || fail "8 few: $(cat "$T/out")"
mkdir -p "$T/pub" && : >"$T/pub/200.html"
# no SPL_ORG_APP: the action takes no ENV, so ./run does not set it
labact() {
  env -u SPL_ORG_APP PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" CHROME_PATH=/bin/true LAB_BASE="$T/pub" LAB_HEAD="$T/pub" "$@" bash -c '
    do_log() { echo "$*"; }; do_require_bin() { :; }; node() { echo "node ran"; return 1; }; export -f node
    source "$PROJ_PATH/src/bash/run/spl-wui-wait-lab.func.sh"; set -u; do_spl_wui_wait_lab' >"$T/out" 2>&1
}
for bad in LAB_N=4 LAB_N=41 LAB_MUST_SEE=0 "LAB_BASE=$T/none" LAB_HEAD= CHROME_PATH=/nope; do
  labact "$bad"; rc=$?
  [[ $rc == 1 ]] && ! has 'node ran' && pass "8. ${bad%%=*}=${bad##*/} is refused before a browser starts" || fail "8. $bad: rc $rc $(cat "$T/out")"
done
labact; rc=$?; [[ $rc == 1 ]] && has 'node ran' && has 'FATAL the wait lab did not finish' && pass "8. a lab that breaks off is rc 1, not a verdict" || fail "8 broken: rc $rc $(cat "$T/out")"
printf '#!/bin/bash\necho "ran ENV=$ENV DRY_RUN=$DRY_RUN $*"; exit "${STUB_RC:-0}"\n' >"$T/run"; chmod +x "$T/run"
WUI_WAIT_RUN="$T/run" "$PROJ_ROOT/src/bash/scripts/wui-wait-cron.sh" >"$T/out"; r1=$?
STUB_RC=1 WUI_WAIT_RUN="$T/run" "$PROJ_ROOT/src/bash/scripts/wui-wait-cron.sh" >/dev/null; r2=$?
[[ "$r1$r2" == 01 ]] && has 'ran ENV=prd DRY_RUN=0 -a do_spl_wui_wait' && pass "8. the cron runs the action for prd and keeps its failure" || fail "8 cron: $r1$r2 $(cat "$T/out")"

echo "spl-wui-wait: $fails failure(s)"
[ "$fails" -eq 0 ]
