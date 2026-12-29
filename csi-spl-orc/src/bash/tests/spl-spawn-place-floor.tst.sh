#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: refactor first under its floor (SPL-9837, spec 157 section 4.18;
#          owner HUM-10, msg fe022442). Real share jq, band pick and tick; the
#          queue, the box pick, the other holds and the launch are stubs.
#   1. a P1 row, a P3 feature row and an older P3 refactor row behind it in
#      line: P1 first; then the refactor at 9 %, the feature at 10 % and above,
#      with no 24 h sample, and with the floor off
#   2. a box in its band or over it: no floor pick; two boxes: the start goes to
#      the one under its band; a pin to the box in its band: none
#   3. never past a higher priority; the oldest refactor row goes; a head a
#      priority 1 row waits on is not passed; one filed at the priority goes before
#      one that aged to it (SPL-9908); a review seat still goes before;
#      a refactor row no box takes leaves the turn to the next one; its failed
#      boxes and its hold box are kept; after one row the launcher held, the
#      tick goes on in the queue's order (R7 W2), also on the fill's path
#   4. a LAND lane and a review seat change no share, live or 24 h sample, and
#      keep their class in the lane list; CONTROL: an author lane does; the
#      newest placed row of a reused id decides, never an older one (R7 W1); a
#      panel seat only on the review-seat GO
#   5. the settings: cnf, enabled: false, a bad value, the env, the report; no
#      file, key or enabled, or a file that is no YAML: off, one WARN (R7 W3)
#   6. no refactor row waits: one note a day, however often the check runs
#   7. a box whose own run is on (any_row, SPL-9989), not the orch holder: it takes
#      the 24 h sample itself, so the floor holds there; CONTROL: a home placer
#      without any_row takes none and keeps the queue's order
#   8. that box's own line (order_here, SPL-9990): its pinned rows go before a refactor
#      row that is not pinned, and among them the refactor row first; CONTROL: off
# RED control: RUN_DIR=<a src/bash/run of origin/master>.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
RUN_DIR="${RUN_DIR:-$PROJ_ROOT/src/bash/run}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { if [[ "$3" == "$2" ]]; then pass "$1"; else fail "$1: want '$2', got '$3' | $(tail -c 400 "$T/err" 2>/dev/null)"; fi; }  # NAME WANT GOT
for c in jq yq; do command -v "$c" >/dev/null || { echo "FAIL: $c is required"; exit 1; }; done
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'
mkdir -p "$T/asks" "$T/spool"
NOW=2026-01-15T22:00Z

row() {  # ID PRIO CLASS ENQUEUED [PLACEMENT]
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "$3" --arg e "$4" --arg pl "${5:-claude:lane-$1}" \
    '{ask_id: $i, state: "queued", class: $c, priority: $p, enqueued_at: $e, placement: $pl}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length})'; }
hist() { printf '%s\tnight\t100\t%s\t20\t%s\n' "$(( $(date -d "$NOW" +%s) - 600 ))" "$1" "$((80 - $1))" >"$T/asks/share.24h.tsv"; }  # REFACTOR_PCT
box() { printf 'BOX %s  load5 %s  cpus 25  0%%  x  band 70..85 (box)  idle 60%% mem 40 GB\n' "$1" "$2"; }
picks() { printf '%s\n' "$@" "pick=box-a reason=idle" >"$T/pick"; }

# run [ENV...] -- CODE: CODE with the placer's functions; stdout $T/out, stderr $T/err.
run() {
  local e=(); while [[ "$1" != -- ]]; do e+=("$1"); shift; done; shift
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@box-a T="$T" R="$RUN_DIR" \
    RHYTHM_NOW="$NOW" ASKS_BOX=box-a WORK_WINDOW_FORCE=open "${e[@]}" bash -c '
    do_log() { printf "%s\n" "$*" >&2; }
    source "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$R/spl-spawn-queue.func.sh"; source "$R/spl-spawn-share.func.sh"; source "$R/spl-spawn-place.func.sh"
    spl_spawn_place_pick_out() { cat "$T/pick"; }
    spl_lane_spool() { echo "{\"rows\": [{\"box\": \"box-b\", \"at\": \"2026-01-01T00:00:00Z\", \"agents_live\": 3}]}"; }
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }
    for f in replied_close acked_free stalled no_room; do eval "spl_spawn_place_$f() { return 1; }"; done
    for f in seat_alarm dark_alarm band_sample; do eval "spl_spawn_place_$f() { :; }"; done; spl_spawn_after_alarm() { :; }
    spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false, _k: false}]" <<<"$1"; }
    for f in paused_hold work_window_hold agy_hold away_hold pin_hold agy_box_hold dark_hold after_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_take() {
      jq -r "\"\(.ask_id) \(._b // \"-\")\"" <<<"$2" >>"$T/took"
      [[ -z "${HOLDS:-}" || "$(jq -r .class <<<"$2")" != "$HOLDS" ]] || return 10
      SPAWN_PLACE_FILL_STARTS=$(( ${SPAWN_PLACE_FILL_STARTS:-0} + 1 ))
    }
    eval "$2"' _ "$PROJ_ROOT" "$1" >"$T/out" 2>"$T/err"
}
# tick ROWS [ENV...]: what one whole tick starts, "<ask> <box>".
tick() { printf '%s' "$1" >"$T/q.json"; shift; : >"$T/took"; run "$@" -- 'spl_spawn_place_supply() { :; }; spl_spawn_place_tick c-001@box-a'; paste -sd, "$T/took"; }

mkdir -p "$T/csi-spl-cnf/csi-spl"; Y="$T/csi-spl-cnf/csi-spl/all.env.yaml"
cnf() { printf 'env:\n  box:\n    spawn_share:\n      refactor_floor: %s\n' "$1" >"$Y"; }
cnf '{enabled: true, pct: 10}'

P1="$(row p1 1 feature 3)"; F3="$(row f3 3 feature 2)"; R3="$(row r3 3 refactor 1)"
# 1. the order -------------------------------------------------------------------
picks "$(box box-a 2)"; hist 3
check "1 a priority 1 row in line: it goes first" "p1 -" "$(tick "$(q "$P1" "$F3" "$R3")")"
hist 9; check "1 refactor at 9 %: the refactor row goes before the feature row" "r3 box-a" "$(tick "$(q "$F3" "$R3")")"
grep -q "INFO refactor floor pick: ask r3 .* refactor is 9% of the last 24 h, under 10%" "$T/err" && pass "1 and the log says why" || fail "1 log: $(tail -c 400 "$T/err")"
hist 10; check "1 at 10 %: the queue's order, the feature row" "f3 -" "$(tick "$(q "$F3" "$R3")")"
hist 25; check "1 at 25 %: the feature row" "f3 -" "$(tick "$(q "$F3" "$R3")")"
rm -f "$T/asks/share.24h.tsv"; check "1 no 24 h sample: the feature row" "f3 -" "$(tick "$(q "$F3" "$R3")")"
hist 3; check "1 the floor off (0): the feature row" "f3 -" "$(tick "$(q "$F3" "$R3")" SPAWN_SHARE_REFACTOR_FLOOR_PCT=0)"

# 2. the box ---------------------------------------------------------------------
look() { run -- "spl_spawn_place_floor_pick '$(jq -c '.[0]' <<<"$1")' '$1'"; jq -r '"\(.ask_id) \(._b)"' "$T/out" 2>/dev/null; }
rows="$(q "$F3" "$R3")"
picks "$(box box-a 19)"; check "2 a box in its band (76 %): no floor pick" "" "$(look "$rows")"
picks "$(box box-a 24)"; check "2 a box over its band (96 %): no floor pick" "" "$(look "$rows")"
check "2 and the tick keeps the queue's order" "f3 -" "$(tick "$rows")"
picks "$(box box-a 19)" "$(box box-b 2)"; check "2 box-a in its band, box-b under it: it starts on box-b" "r3 box-b" "$(look "$rows")"
pin="$(q "$F3" "$(row r4 3 refactor 1 claude:hand-box-a-x)")"
run SPAWN_PLACE_BOXES="box-a box-b" -- "spl_spawn_place_floor_pick '$(jq -c '.[0]' <<<"$pin")' '$pin'"
check "2 a row pinned to the box in its band: none" "" "$(cat "$T/out")"

# 3. priorities --------------------------------------------------------------------
picks "$(box box-a 2)"
check "3 a priority 2 feature row goes before the priority 3 refactor row" "f2 -" "$(tick "$(q "$(row f2 2 feature 5)" "$F3" "$R3")")"
check "3 of two refactor rows the oldest" "r3 box-a" "$(tick "$(q "$F3" "$(row r9 3 refactor 7)" "$R3")")"
AGED="$(row r0 3 refactor 0 | jq -c '.filed_priority = 4')"
check "3 a refactor row that aged to this priority goes after one filed at it (SPL-9908)" "r3 box-a" "$(tick "$(q "$F3" "$AGED" "$R3")")"
check "3 a review seat of the same priority still goes before" "s3 -" "$(tick "$(q "$F3" "$R3" "$(row s3 3 feature 8 grok:x-r7)")")"
run SPAWN_PLACE_P1_EXEMPT=f3 -- "spl_spawn_place_floor_pick '$(jq -c '.[0]' <<<"$rows")' '$rows'"
check "3 a head a priority 1 row waits on is not passed" "" "$(cat "$T/out")"

R9="$(row r9 3 refactor 7)"
picks "$(box box-a 19)" "$(box box-b 2)"
check "3 the oldest refactor row is pinned to a box in its band: the next one starts" "r9 box-b" \
  "$(tick "$(q "$F3" "$(row r4 3 refactor 1 claude:hand-box-a-x)" "$R9")" SPAWN_PLACE_BOXES="box-a box-b")"
picks "$(box box-a 2)" "$(box box-b 2)"
fbox() { run -- "spl_spawn_place_floor_box '$1'"; cat "$T/out"; }
check "3 CONTROL the load pick's box first" "box-a" "$(fbox "$R3")"
check "3 a box its start failed on is left out" "box-b" "$(fbox "$(jq -c '._x = ["box-a"]' <<<"$R3")")"
check "3 its hold box, not the load pick's" "box-b" "$(fbox "$(jq -c '._b = "box-b"' <<<"$R3")")"
check "3 its hold box is one its start failed on: none" "" "$(fbox "$(jq -c '._b = "box-b" | ._x = ["box-b"]' <<<"$R3")")"
picks "$(box box-a 2)"
held="$(q "$F3" "$R3" "$(row r4 3 refactor 2)" "$(row r5 3 refactor 3)" "$(row r6 3 refactor 4)" "$(row r14 3 refactor 5)" "$(row r8 3 refactor 6)")"
check "3 six refactor rows the launcher holds: one try, then the queue's order" "r3 box-a,f3 -" "$(tick "$held" HOLDS=refactor)"
printf '%s' "$held" >"$T/q.json"; : >"$T/took"
run HOLDS=refactor SPAWN_PLACE_WINDOWS_CMD="echo 3" -- 'spl_spawn_place_supply() { :; }; spl_spawn_place_no_room() { echo "the gap"; }
  spl_spawn_place_gap_skip() { return 1; }; spl_spawn_place_fill_alarm() { :; }; spl_spawn_place_fill_ticks c-001@box-a'
check "3 the same on the fill's path, one run" "r3 box-a,f3 box-a" "$(head -2 "$T/took" | paste -sd,)"
grep -q "INFO fill: ask r3 .*refactor floor pick" "$T/err" && pass "3 and the fill's log says it was the floor" || fail "3 fill log: $(grep fill: "$T/err")"

flown() {  # MARK: a start of r3 on another box, held there, landed at the run's start
  mkdir -p "$T/asks/.place.flight/r3"; printf '%s\0' 0 "" c-001@box-a "{\"ask_id\":\"r3\"$1}" >"$T/asks/.place.flight/r3/args"
  echo 10 >"$T/asks/.place.flight/r3/rc"; echo box-b >"$T/asks/.place.flight/r3/box"; : >"$T/took"
  run SPAWN_PLACE_WINDOWS_CMD="echo 3" -- 'spl_spawn_place_supply() { :; }; spl_spawn_place_no_room() { return 1; }
    spl_spawn_place_landed() { rm -rf "${1:?}"; return 10; }; spl_spawn_place_fill_alarm() { :; }; spl_spawn_place_fill_ticks c-001@box-a'
  head -1 "$T/took"
}
check "3 a floor row another box held: the next run goes on in the queue's order" "f3 -" "$(flown ',"_f":true')"
check "3 CONTROL a held row that was no floor pick changes nothing" "r3 box-a" "$(flown '')"

# 4. work that finishes counts in no share -------------------------------------------
mkdir -p "$T/fx"
printf '[]' >"$T/fx/log.json"; printf '{}' >"$T/fx/briefs.json"
# share N: the share of the first N of: refactor, feature, a LAND slug, an R7 seat, a LAND title, a feature.
share() {
  jq -n -c --argjson n "$1" '[["c-101", "refactor", "claude:a"], ["c-102", "feature", "claude:b"], ["c-103", "bug", "claude:c-land-fe236be4"],
      ["g-104", "refactor", "grok:d-tests-r7"], ["c-105", "feature", "claude:e", "Lane brief: LAND the change"], ["c-106", "feature", "claude:f"]][:$n]' >"$T/l.json"
  jq -c '[.[] | {agent_id: .[0], agent_box: "box-a", scope: (.[3] // "")}]' "$T/l.json" >"$T/fx/lanes.json"
  jq -c '{asks: [.[] | {ask_id: .[0], state: "done", reason: "placed: \(.[0])@box-a", class: .[1], placement: .[2]}]}' "$T/l.json" >"$T/fx/asks.json"
  run -- 'd="$(mktemp -d)"; cp "$T"/fx/*.json "$d/"; spl_spawn_share_jq "$d"; rm -rf "$d"'
}
nums='"\(.known) \(.unknown) \(.finishing // 0) \(.by.refactor.pct) \(.by.bug.pct) \(.by.feature.pct)"'
share 2; check "4 a refactor and a feature lane: 50 % each" "2 0 0 50 0 50" "$(jq -r "$nums" "$T/out")"
share 5; check "4 a landing lane by slug or title and an R7 seat change no share" "2 0 3 50 0 50" "$(jq -r "$nums" "$T/out")"
check "4 they keep their class in the lane list" "bug refactor feature" "$(jq -r '[.lanes[] | select(.fin) | .class] | join(" ")' "$T/out")"
cp "$T/out" "$T/s.json"; rm -f "$T/asks/share.24h.tsv"
run -- 'spl_spawn_share_sample "$T/s.json"'
check "4 the 24 h sample leaves them out too" "2 1 0 1" "$(cut -f3-6 "$T/asks/share.24h.tsv" | tr '\t' ' ')"
share 6; check "4 CONTROL one more author lane does change it" "3 0 3 33 0 66" "$(jq -r "$nums" "$T/out")"

# reused SEATS ROWS: the share of one feature lane c-102 and c-101, whose placed rows are ROWS.
GO="$(sed -n 's/^SPL_SPAWN_REVIEW_SEAT_GO=//p' "$RUN_DIR/spl-spawn-enqueue.func.sh")"
reused() {
  printf '%s' "$1" >"$T/fx/seats.json"
  printf '[{"agent_id": "c-101", "agent_box": "box-a"}, {"agent_id": "c-102", "agent_box": "box-a"}]' >"$T/fx/lanes.json"
  jq -n -c --arg go "$GO" "$2"' | {asks: (map(. + {state: "done", reason: "placed: c-101@box-a"}) + [{ask_id: "z", state: "done", reason: "placed: c-102@box-a", class: "feature", placement: "claude:f"}])}' >"$T/fx/asks.json"
  run -- 'd="$(mktemp -d)"; cp "$T"/fx/*.json "$d/"; spl_spawn_share_jq "$d"; rm -rf "$d"'
  jq -r '"\(.known) \(.finishing // 0) \(.lanes[0] | "\(.class) \(.fin // false)")"' "$T/out"
}
seat='{class: "feature", flag: "bypass", flag_msg: $go'
check "4 an old review seat, now an author lane: it counts, with its own class" "2 0 refactor false" \
  "$(reused '{"c-101@box-a": "bug"}' "[$seat, updated_at: \"1\", placement: \"grok:x-r7-reviewer\"}, {class: \"refactor\", updated_at: \"2\", placement: \"claude:tidy\"}]")"
check "4 the same when the newer row has no class" "1 0 unknown false" \
  "$(reused '{"c-101@box-a": "bug"}' "[$seat, updated_at: \"1\", placement: \"grok:x-r7-reviewer\"}, {updated_at: \"2\", placement: \"claude:tidy\"}]")"
check "4 an old author lane, now a review seat: it does not count" "1 1 bug true" \
  "$(reused '{"c-101@box-a": "bug"}' "[$seat, updated_at: \"2\", placement: \"grok:x-r7-reviewer\"}, {class: \"refactor\", updated_at: \"1\", placement: \"claude:tidy\"}]")"
check "4 a live panel seat on the review-seat GO does not count" "1 1 bug true" \
  "$(reused '{"c-101@box-a": "bug"}' "[$seat, updated_at: \"1\", placement: \"grok:x-panel-seat-2\"}]")"
check "4 a panel slug without the GO is author work and counts" "2 0 feature false" \
  "$(reused '{}' '[{class: "feature", updated_at: "1", placement: "claude:x-panel-seat-no-ui-swap"}]')"
rm -f "$T/fx/seats.json"

# 5. the settings ------------------------------------------------------------------
hist 9
floor() { run "$@" -- spl_spawn_share_floor; cat "$T/out"; }
cnf '{enabled: true, pct: 8}'; check "5 cnf pct 8: 9 % is not under it" '{"enabled":true,"pct":8,"now":9,"under":false}' "$(floor A=1)"
cnf '{enabled: false, pct: 12}'; check "5 cnf enabled: false" '{"enabled":false,"pct":12,"now":9,"under":false}' "$(floor A=1)"
check "5 the env wins" '{"enabled":true,"pct":12,"now":9,"under":true}' "$(floor SPAWN_SHARE_REFACTOR_FLOOR_PCT=12)"
off() { check "5 $1: off, one WARN" 'false false 1' "$(floor A=1 | jq -r '"\(.enabled) \(.under)"') $(grep -c "WARN the refactor floor" "$T/err")"; }
grep -q WARN "$T/err" && fail "5 a good setting warns: $(cat "$T/err")" || pass "5 CONTROL a good setting: no WARN"
cnf '{}'; off "no keys"
cnf '{pct: 10}'; off "no enabled"
cnf '{enabled: true}'; off "no pct"
cnf '{enabled: maybe, pct: 10}'; off "an enabled that is no true or false"
printf 'env: {}\n' >"$Y"; off "no refactor_floor"
printf 'env: [broken\n  x: "\n' >"$Y"; off "a file that is no YAML"
rm -f "$Y"; off "no file"
check "5 no file, but the env: on" '{"enabled":true,"pct":12,"now":9,"under":true}' "$(floor SPAWN_SHARE_REFACTOR_FLOOR_PCT=12)"
cnf '{enabled: true, pct: ten}'; check "5 a bad value is off" 'false' "$(floor A=1 | jq -c .under)"
grep -q "WARN the refactor floor 'ten'" "$T/err" && pass "5 with a WARN" || fail "5 WARN: $(cat "$T/err")"
check "5 the repo's cnf: on, 10 %" "true 10" "$(yq -r '.env.box.spawn_share.refactor_floor | "\(.enabled) \(.pct)"' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")"
cnf '{enabled: true, pct: 10}'; share 5; cp "$T/out" "$T/s.json"
run -- 'spl_spawn_share_line "$(cat "$T/s.json")"; spl_spawn_share_md "$(cat "$T/s.json")"'
[[ "$(grep -c "10% of the last 24 h, now 9%: a refactor row goes first in its priority" "$T/out")" == 2 && "$(grep -c "3 landing or review lane(s)" "$T/out")" == 2 ]] &&
  pass "5 the line and the report show the floor and the lanes not counted" || fail "5 report: $(cat "$T/out" "$T/err")"

# 6. an empty supply: one note a day -----------------------------------------------
jq -n -c '{known: 10, unknown: 0, lanes: [], bypasses: [], h24: {by: {refactor: {lo: 20}, bug: {lo: 20}}},
  by: {refactor: {n: 0, pct: 0, lo: 40, hi: 60}, bug: {n: 3, pct: 30, lo: 15, hi: 20}, feature: {n: 7, pct: 70, lo: 0, hi: 100}}}' >"$T/share.json"
supply() {
  run SPAWN_SUPPLY_ISSUES_CMD="echo {}" -- 'spl_spawn_share() { cat "$T/share.json"; }
    spl_spawn_q_send() { printf "%s\n" "$5" >>"$T/sent"; }
    spl_spawn_place_supply c-001@box-a "[]"'
}
age() { local f; for f in "$T/asks"/.share.refactor.*; do touch -d "@$(( $(date +%s) - $1 ))" "$f"; done; }
rm -f "$T/sent"; supply; check "6 no refactor row waits: one note" 1 "$(grep -c 'no refactor row is queued.*the backlog has no refactor issue' "$T/sent")"
age 7200; supply; check "6 two hours later: no second one" 1 "$(wc -l <"$T/sent")"
age 87000; supply; check "6 a day later: the next one" 2 "$(wc -l <"$T/sent")"

# 7. a box's own run (any_row) -------------------------------------------------------
hist 3; mv "$T/asks/share.24h.tsv" "$T/sample"; cnf '{enabled: true, pct: 10}'; picks "$(box box-a 2)"
q "$F3" "$R3" | jq -c 'map(. + {writer_box: "box-a", wait_s: 900})' >"$T/q.json"
echo "# Lane brief: x" >"$T/brief.md"
own() {  # ANY_ROW: what a tick of box-a's home placer starts, with no sample before it
  : >"$T/took"; rm -f "$T/asks/share.24h.tsv"
  run SPAWN_PLACE_ANY_ROW="$1" -- 'spl_spawn_place_brief_r() { REPLY="$T/brief.md"; }
    spl_spawn_place_band_sample() { cp "$T/sample" "$T/asks/share.24h.tsv"; }; spl_spawn_place_tick c-001@box-a home'
  paste -sd, "$T/took"
}
check "7 any_row on, refactor at 3 %: the own run samples, the refactor row goes first" "r3 box-a" "$(own 1)"
check "7 CONTROL a home placer without any_row: no sample, the queue's order" "f3 -" "$(own '')"

# 8. a box's own line (order_here) ---------------------------------------------------
PF="$(row h3 3 feature 5 claude:hand-box-a-h3)"; PR="$(row h4 3 refactor 6 claude:hand-box-a-h4)"
here() {  # ORDER_HERE ROW...: what that box's own tick starts
  local o="$1"; shift; q "$@" | jq -c 'map(. + {writer_box: "box-a", wait_s: 900})' >"$T/q.json"
  : >"$T/took"; rm -f "$T/asks/share.24h.tsv"
  run SPAWN_PLACE_ANY_ROW=1 SPAWN_PLACE_ORDER_HERE="$o" SPAWN_PLACE_BOXES="box-a box-b" -- 'spl_spawn_place_brief_r() { REPLY="$T/brief.md"; }
    spl_spawn_place_band_sample() { cp "$T/sample" "$T/asks/share.24h.tsv"; }; spl_spawn_place_tick c-001@box-a home'
  paste -sd, "$T/took"
}
check "8 order_here on: a row pinned to the box goes before a refactor row that is not" "h3 -" "$(here 1 "$F3" "$R3" "$PF")"
check "8 and of its pinned rows the refactor row goes first" "h4 box-a" "$(here 1 "$F3" "$R3" "$PF" "$PR")"
check "8 no pinned row: the refactor row goes first" "r3 box-a" "$(here 1 "$F3" "$R3")"
check "8 CONTROL order_here off: the refactor row goes before the pinned one" "r3 box-a" "$(here "" "$F3" "$R3" "$PF")"

echo
((fails == 0)) && { echo "spl-spawn-place-floor: all passed"; exit 0; }
echo "spl-spawn-place-floor: $fails failure(s)"; exit 1
