#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7875 - do_spl_box_pick's per-box limits, offline (a stubbed hub,
#          a synthetic cnf and a synthetic private overlay).
#          1. max_lanes: a box at its own lane cap is skipped, under it picked;
#             the tighter of it and the per-core cap counts; a review seat
#             keeps its lane-cap bypass; every box capped -> hold.
#          2. min_free_gb: a box under its free-memory floor is skipped, review
#             seats and the every-box-degraded fallback included; no reading
#             with a floor set -> skipped; every box held -> hold.
#          3. disk_mounts: every listed mount is judged, so a full second mount
#             skips the box; without the list the first mount alone, as before.
#          4. review_seat_overflow_pct: the box's own mark for review seats,
#             0 = none; plain lanes and the other boxes keep theirs.
#          5. CONTROL: a box with no per-box value prints and picks as before.
#          6. the private overlay's box_pick section: read, wins per key; a bad
#             value holds that box; an unreadable section or cnf is FATAL; no
#             overlay -> a WARN.
#          7. spl-spawn-place: a row pinned to a held box waits with the reason,
#             the seat's own mark is the one judged, the hold class is named.
#          8. the live cnf files carry env.box.pick.per_box as a map.
#          9. max_lanes counts the lanes RUNNING (the box's BOX-0 row), however
#             old their rows are (SPL-8040), and so does the per-core cap (SPL-8101).
#         10. the live cnf's values for sat hold it at its cap and its floor.
#         11. a live= list cut at 500 characters loses no lane of the count, and a
#             stale row adds none (SPL-8101 N2).
#         12. a hold names the cap that binds: per box, per core or both (N3).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
export LOGIN_STATE_DIR="$T/login-state"
export SPL_PRIVATE_CNF="$T/no-overlay.yaml" SPL_PRIVATE_WARN=0
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool"
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  fleet-load) cat "$TARGET" ;;
  box-stats) cat "$STATS" ;;
  box-beat) cat "$BEATS" ;;
  lane) cat "$LANES" ;;
esac
STUB
chmod +x "$T/bin/hub"
echo '{"rows":[]}' >"$T/beats.json"
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target.json"

# cnf [per_box flow map]: the cnf, env.box.pick.per_box as given (none = no key)
cnf() {
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [box-a, box-b]\n' >"$T/cnf.yaml"
  [[ -z "${1:-}" ]] || printf '    pick:\n      per_box: %s\n' "$1" >>"$T/cnf.yaml"
}
# dk MOUNT USED_PCT -> one disk row
dk() { printf '{"mount":"%s","total_kb":100000,"avail_kb":%s,"used_kb":%s}' "$1" $((100000 - $2 * 1000)) $(($2 * 1000)); }
# stats A_LOAD5 A_MEM_KB|null A_DISKS [B_LOAD5]: both boxes 32 cores, box-b roomy
stats() {
  printf '{"rows":[{"box":"box-a","at":"2026-12-13T10:00:00Z","load5":%s,"cpus":32,"mem_avail_kb":%s,"disks":[%s]},{"box":"box-b","at":"2026-12-13T10:00:00Z","load5":%s,"cpus":32,"mem_avail_kb":60000000,"disks":[]}],"hours":[]}\n' \
    "$1" "$2" "$3" "${4:-1}" >"$T/stats.json"
}
# lanes NA NB: live task lanes on each box
lanes() {
  jq -nc --argjson a "$1" --argjson b "$2" '{fleet:"main",lanes:([range($a)|{agent_id:"c-\(100+.)",agent_box:"box-a",state:"live",age_s:60}]
    + [range($b)|{agent_id:"c-\(200+.)",agent_box:"box-b",state:"live",age_s:60}])}' >"$T/lanes.json"
}
run() {
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" BEATS="$T/beats.json" \
    TARGET="$T/target.json" STATS="$T/stats.json" LANES="$T/lanes.json" BOX_PICK_CNF="$T/cnf.yaml" \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick' 2>&1
}
# want NAME PICK [LINE_RX]: the last run's pick, and a line it must print
want() {
  if grep -q "^pick=$2 " <<<"$out" && { [[ -z "${3:-}" ]] || grep -qE -- "$3" <<<"$out"; }; then pass "$1"; else fail "$1: $out"; fi
}
G=1048576
ROOT="$(dk / 53)"

# 1. max_lanes
stats 1 60000000 "$ROOT"; lanes 4 0
cnf '{box-a: {max_lanes: 4}}'; out="$(run)"
want "1a. box-a at its own cap 4/4 (32 cores) -> skipped, pick=box-b" box-b '^BOX box-a .*lanes 4/4 \(cap 4/box\), AT LANE CAP: not picked'
lanes 3 0; out="$(run)"; want "1b. box-a at 3/4 -> picked" box-a
cnf '{box-a: {max_lanes: 40}}'; lanes 32 0; out="$(run)"
want "1c. the per-core cap (32) is tighter than max_lanes 40 -> it counts" box-b 'lanes 32/32 \(cap 1\.0/core\), AT LANE CAP'
cnf '{box-a: {max_lanes: 4}}'; lanes 4 0; out="$(run BOX_PICK_LANES_PER_CORE=0)"
want "1d. the per-core cap off: max_lanes still holds" box-b 'lanes 4/4 \(cap 4/box\)'
out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "1e. a review seat keeps its lane-cap bypass" box-a
lanes 4 32; out="$(run)"
want "1f. every box at its cap -> hold naming both counts and each one's cap (SPL-8101 N3)" hold '^pick=hold reason=every box with a sample is at its lane cap \(box-a 4/4 \(cap 4/box\), box-b 32/32 \(cap 1\.0/core\)\): queue'
cnf '{box-a: {max_lanes: 0}}'; lanes 0 0; out="$(run)"; want "1g. max_lanes 0 takes no lane" box-b 'lanes 0/0 \(cap 0/box\)'

# 2. min_free_gb
lanes 0 0; cnf '{box-a: {min_free_gb: 6}}'
stats 1 $((6 * G - 1)) "$ROOT"; out="$(run)"
want "2a. box-a just under its 6 GB floor -> skipped, pick=box-b" box-b '^BOX box-a .*  MEM 5\.9 GB free < 6 GB: not picked'
out="$(run BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"; want "2b. a review seat does not pass the floor" box-b
stats 1 $((6 * G)) "$ROOT"; out="$(run)"; want "2c. exactly 6 GB free -> picked" box-a
stats 1 null "$ROOT"; out="$(run)"; want "2d. a floor and no memory reading -> skipped" box-b 'MEM unknown, floor 6 GB: not picked'
stats 1 $G "$ROOT"; cnf '{box-a: {min_free_gb: 6}, box-b: {min_free_gb: 100}}'; out="$(run)"
want "2e. every box under its floor -> hold naming each" hold 'held by its disk or its own per-box limits \(box-a MEM 1 GB free < 6 GB, box-b MEM 57\.2 GB free < 100 GB\)'
cnf '{box-a: {min_free_gb: 6}}'
now=$(date +%s)
jq -nc --argjson n "$now" '{rows:[{box:"box-a",beat_at:($n-500|todate)},{box:"box-b",beat_at:($n-500|todate)},{box:"box-c",beat_at:($n|todate)}]}' >"$T/beats.json"
out="$(run)"; want "2f. every box degraded: the fallback still skips the box under its floor" box-b 'every box with a load sample is degraded'
echo '{"rows":[]}' >"$T/beats.json"

# 3. disk_mounts
D="$ROOT,$(dk /home 87)"
stats 1 60000000 "$D"
cnf '{box-a: {disk_mounts: [/, /home]}}'; out="$(run)"
want "3a. box-a's second mount /home at 87% -> skipped, pick=box-b" box-b '^BOX box-a .*  DISK /home 87% >= 85%: not picked'
cnf '{box-a: {max_lanes: 9}}'; out="$(run)"; want "3b. CONTROL no mount list: the first mount alone (/ 53%) -> box-a, as before" box-a
stats 1 60000000 "$ROOT,$(dk /home 84)"; cnf '{box-a: {disk_mounts: [/, /home]}}'; out="$(run)"; want "3c. every listed mount under the mark -> picked" box-a
cnf '{box-a: {disk_mounts: [/, /hone]}}'; out="$(run)"; want "3d. a listed mount the sample lacks is named, not silent" box-a '^BOX box-a .*  DISK /hone: not in the sample'
stats 1 60000000 "$D"; cnf '{box-a: {disk_mounts: [/, /home]}, box-b: {min_free_gb: 100}}'; out="$(run)"
want "3e. one box on disk, one on memory -> hold naming both" hold 'per-box limits \(box-a DISK /home 87% >= 85%, box-b MEM 57\.2 GB free < 100 GB\)'

# 4. review_seat_overflow_pct: box-a's own band 15..26, box-b far past its marks
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{"box-a":{"low":15,"high":26,"aim":20}},"source":"hub"}' >"$T/target.json"
stats 12.8 60000000 "$ROOT" 90   # box-a 40% (154% of its high), box-b 281%
cnf; out="$(run BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"
want "4a. CONTROL no own mark: a seat at 300% of high (78%) lands on box-a at 40%" box-a
cnf '{box-a: {review_seat_overflow_pct: 100}}'; out="$(run BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"
want "4b. box-a's own seat mark 100% (26%) -> the seat holds at 40%" hold 'overflow mark .*box-a at its own 100%'
out="$(run)"; want "4c. a plain lane keeps the fleet overflow mark (200% of 26)" box-a
stats 8 60000000 "$ROOT" 90; out="$(run BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"; want "4d. under its own mark (25% < 26%) the seat lands" box-a
stats 1 60000000 "$ROOT" 90; cnf '{box-a: {review_seat_overflow_pct: 0}}'; out="$(run BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"
want "4e. own mark 0: no review seat, even on an idle box" hold
out="$(run)"; want "4f. own mark 0: a plain lane still lands" box-a
echo '{"low":50,"high":75,"box_order":["box-a","box-b"],"boxes":{},"source":"hub"}' >"$T/target.json"

# 5. CONTROL: limits of another box change nothing
stats 1 $G "$D"; lanes 9 0
cnf; a="$(run)"; cnf '{box-z: {max_lanes: 1, min_free_gb: 99, disk_mounts: [/home], review_seat_overflow_pct: 0}}'; out="$(run)"
[[ "$a" == "$out" ]] && grep -q '^pick=box-a ' <<<"$out" && ! grep -qE 'MEM|LIMITS|/box' <<<"$out" &&
  pass "5. CONTROL box-a with no per-box value (1 GB free, /home 87%, 9 lanes): same output, picked as before" || fail "5. control: $a // $out"

# 5b. SPL-9989: a box whose own run is on is left out of the holder's pick; any_row is no limit of the box
stats 1 60000000 "$ROOT"; lanes 2 0; cnf '{box-a: {any_row: true}}'
out="$(run)"; want "5b. CONTROL any_row alone changes no pick" box-a
out="$(run BOX_PICK_OWN_RUNS=box-a)"; want "5b. BOX_PICK_OWN_RUNS=box-a -> box-b" box-b '^BOX box-a .*  OWN RUN takes its rows itself: not picked'
jq -c '.rows[0].agents_live = 40' "$T/stats.json" >"$T/s5b" && mv "$T/s5b" "$T/stats.json"
out="$(run BOX_PICK_OWN_RUNS=box-a SPOOL_AGENT_CEILING=40)"; grep -q '^BOX box-a .*  AGENTS 40 >= the ceiling 40: not picked' <<<"$out" && ! grep -q 'OWN RUN' <<<"$(grep '^BOX box-a' <<<"$out")" &&
  pass "5b. SPL-10080: an own-run box at its window ceiling says so, OWN RUN does not hide it" || fail "5b. own run at the ceiling: $out"
stats 1 60000000 "$ROOT"
cnf '{box-a: {any_row: maybe}}'; out="$(run)"; want "5b. a bad any_row is a bad limit: not picked" box-b 'any_row is not true or false'
cnf '{box-a: {order_here: true}}'; out="$(run)"; want "5b. CONTROL order_here changes no pick (SPL-9990)" box-a
cnf '{box-a: {order_here: maybe}}'; out="$(run)"; want "5b. a bad order_here is a bad limit" box-b 'order_here is not true or false'
cnf '{box-a: {reasons: true}}'; out="$(run)"; want "5b. CONTROL reasons changes no pick (SPL-10179)" box-a
cnf '{box-a: {reasons: maybe}}'; out="$(run)"; want "5b. a bad reasons is a bad limit" box-b 'reasons is not true or false'
cnf '{box-a: {load_alarm: true}}'; out="$(run)"; want "5b. CONTROL load_alarm changes no pick (SPL-9732)" box-a
cnf '{box-a: {load_alarm: maybe}}'; out="$(run)"; want "5b. a bad load_alarm is a bad limit" box-b 'load_alarm is not true or false'

# 6. the private overlay
stats 1 60000000 "$ROOT"; lanes 2 0
ov() { printf 'workspaces:\n  ws-hidden-01: plant-slug\nbox_pick:\n%s\n' "$1" >"$T/ov.yaml"; }
cnf; ov '  - box-a max_lanes=2 min_free_gb=6 disk_mounts=/,/home review_seat_overflow_pct=100'
out="$(run SPL_PRIVATE_CNF="$T/ov.yaml")"; want "6a. box_pick of the overlay caps box-a at 2" box-b 'lanes 2/2 \(cap 2/box\)'
cnf '{box-a: {max_lanes: 2, min_free_gb: 99}}'; ov '  - box-a max_lanes=3'
out="$(run SPL_PRIVATE_CNF="$T/ov.yaml")"
want "6b. the overlay wins per key (max_lanes 3), the cnf's other keys stay (floor 99)" box-b '^BOX box-a .*MEM 57\.2 GB free < 99 GB: not picked' && grep -q 'AT LANE CAP' <<<"$out" && fail "6b. max_lanes 2 still applied: $out"
cnf; n=0
for v in 'max_lanes=four' 'max_lanes=-1' 'max_lanes=1.5' 'min_free_gb=x' 'min_free_gb=' 'max_lane=4' 'disk_mounts=home' 'review_seat_overflow_pct=1%' 'max_lanes'; do
  ov "  - box-a $v"; out="$(run SPL_PRIVATE_CNF="$T/ov.yaml")"
  if grep -q '^pick=box-b ' <<<"$out" && grep -qE '^BOX box-a .*  LIMITS [^:]+: not picked' <<<"$out"; then n=$((n + 1)); else echo "  6c '$v': $out"; fi
done
[[ $n == 9 ]] && pass "6c. 9 of 9 bad values hold box-a (LIMITS ...: not picked), never ignored" || fail "6c. $n of 9 bad values held the box"
ov '  - Box_A max_lanes=4'; out="$(run SPL_PRIVATE_CNF="$T/ov.yaml")"; rc=$?
[[ $rc != 0 && "$out" == *FATAL*box_pick* && "$out" != *Box_A* ]] && pass "6d. an entry with no valid box id is FATAL, its text not printed" || fail "6d. rc=$rc $out"
ov '  box-a: 4'; out="$(run SPL_PRIVATE_CNF="$T/ov.yaml")"; rc=$?
[[ $rc != 0 && "$out" == *FATAL*box_pick* ]] && pass "6e. a section that is not a list is FATAL" || fail "6e. rc=$rc $out"
cnf '[box-a]'; out="$(run)"; rc=$?
[[ $rc != 0 && "$out" == *FATAL*per_box* ]] && pass "6f. cnf per_box that is not a map is FATAL" || fail "6f. rc=$rc $out"
cnf; out="$(run SPL_PRIVATE_WARN=1)"; want "6g. no overlay file: a WARN, the pick goes on" box-a 'WARN no private overlay.*per-box'

# 7. the placer
place() { # SEAT_OVERFLOW LINE
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" BOX_PICK_OVERFLOW="$1" L="$2" bash -c '
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    spl_spawn_place_pin_full box-a "$L" || echo FREE'
}
cls() { env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" W="$1" bash -c 'do_log() { :; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"; spl_spawn_place_hold_class "$W"'; }
lanes 0 0; stats 1 $G "$ROOT"; cnf '{box-a: {min_free_gb: 6}}'; out="$(run)"; got="$(place 200 "$out")"
[[ "$got" == "box box-a MEM 1 GB free < 6 GB: not picked" ]] && pass "7a. a row pinned to a box under its floor waits with the reason" || fail "7a. $got"
cnf '{box-a: {max_lanes: x}}'; out="$(run)"; got="$(place 200 "$out")"
[[ "$got" == "box box-a LIMITS "*": not picked" ]] && pass "7b. a row pinned to a box with bad limits waits" || fail "7b. $got"
cnf '{box-a: {max_lanes: 0}}'; out="$(run)"; got="$(place 200 "$out")"
[[ "$got" == "box box-a lanes 0/0 (cap 0/box), AT LANE CAP: not picked" ]] && pass "7c. a row pinned to a box at its own cap waits" || fail "7c. $got"
stats 25.6 60000000 "$ROOT"; cnf '{box-a: {review_seat_overflow_pct: 100}}' # box-a 80% on high 75
out="$(run BOX_PICK_REVIEW_SEAT=1)"; got="$(place 300 "$out")"
[[ "$got" == *"past its overflow mark (75%, 100% of its high 75%)" ]] && pass "7d. a pinned seat is judged at the box's own mark (100), not the fleet's 300" || fail "7d. $got"
cnf; out="$(run BOX_PICK_REVIEW_SEAT=1)"; got="$(place 300 "$out")"
[[ "$got" == FREE ]] && pass "7e. CONTROL no own mark: the seats' 300% applies" || fail "7e. $got"
[[ "$(cls 'every box with a sample is held by its disk or its own per-box limits (box-a DISK / 90% >= 85%)')" == "box limits" && "$(cls 'pinned to box-a: box box-a MEM 1 GB free < 6 GB: not picked')" == "box limits" ]] &&
  pass "7f. the hold class is 'box limits'" || fail "7f. hold class"

# 8. the live cnf
n=0
for f in all.env.yaml dev.env.json prd.env.json; do
  [[ "$(yq -r '.env.box.pick.per_box | tag' "$REPO_ROOT/csi-spl-cnf/csi-spl/$f" 2>/dev/null)" == '!!map' ]] && n=$((n + 1))
done
[[ $n == 3 ]] && pass "8. all / dev / prd cnf carry env.box.pick.per_box (a map)" || fail "8. $n of 3 cnf files carry the map"

# 9. the live count. old N [AGE [LIVE]]: box-a with N lanes whose rows are 11 h
# old, a role seat, a standing seat, and a BOX-0 row AGE s old naming them live
old() {
  jq -nc --argjson n "$1" --argjson age "${2:-60}" --argjson more "${3:-[]}" '
    def row($i; $a; $st; $sc): {agent_id: $i, agent_box: "box-a", state: $st, age_s: $a, scope: $sc};
    [range($n) | "c-\(100 + .)"] as $ids
    | {fleet: "main", lanes: ([$ids[] | row(.; 40000; "live"; "Lane brief: x")]
        + [row("c-001"; 40000; "live"; "role c-001"), row("a-061"; 40000; "live"; "seat a-061 (restart x)"),
           row("BOX-0"; $age; "live"; "mem_kb=1 cli=claude live=\(["a-061", "c-001"] + $ids | join(",")) clean=c-999")] + $more)}' >"$T/lanes.json"
}
stats 1 60000000 "$ROOT"; cnf '{box-a: {max_lanes: 4}}'
old 4; out="$(run)"; want "9a. 4 running lanes with rows 11 h old -> 4/4, skipped; the seats are not counted" box-b '^BOX box-a .*lanes 4/4 \(cap 4/box\), AT LANE CAP: not picked'
old 3; out="$(run)"; want "9b. 3 running -> picked" box-a
old 4; out="$(run BOX_PICK_REVIEW_SEAT=1)"; want "9c. a review seat keeps its bypass" box-a
old 3 60 '[{"agent_id":"c-300","agent_box":"box-a","state":"live","age_s":10,"scope":"Lane brief: y"}]'; out="$(run)"
want "9d. a lane started after the BOX-0 row counts: 3 + 1 -> 4/4" box-b 'lanes 4/4 \(cap 4/box\)'
old 4 60 '[{"agent_id":"c-103","agent_box":"box-a","state":"done","age_s":10,"scope":"Lane brief: x"}]'; out="$(run)"
want "9e. a lane done after the BOX-0 row does not count -> picked" box-a
old 4 60 '[{"agent_id":"c-400","agent_box":"box-a","state":"live","age_s":5000000,"scope":"Lane brief: z"}]'; cnf '{box-a: {max_lanes: 5}}'; out="$(run)"
want "9f. a stale live row the box no longer runs does not count -> picked" box-a
cnf '{box-a: {max_lanes: 4}}'; old 4 7200; out="$(run)"
want "9g. a BOX-0 row over 1 h old is not trusted: the rows under 2 h count, as before" box-a
cnf; old 40; out="$(run)"; want "9h. no own cap: 40 running lanes with rows 11 h old are over the per-core cap (32) too -> box-b (SPL-8101 N1)" box-b '^BOX box-a .*lanes 40/32 \(cap 1\.0/core\), AT LANE CAP: not picked'
old 31; out="$(run)"; want "9i. CONTROL 31 running of 32 -> picked" box-a
old 40 7200; out="$(run)"; want "9j. no fresh BOX-0 row: the per-core cap falls back to the rows under 2 h" box-a

# 11. a live= list cut at 500 characters (SPL-8101 N2). cut N AGENTS [MORE]:
# box-a runs N lanes, rows 11 h old, its BOX-0 scope cut as the box cuts it;
# (a long prefix, so 30 lanes are enough); its load sample reports AGENTS
# running agents, the seats included (under the 40-window ceiling)
cut() {
  jq -nc --argjson n "$1" --argjson more "${3:-[]}" '
    def row($i; $a; $sc): {agent_id: $i, agent_box: "box-a", state: "live", age_s: $a, scope: $sc};
    [range($n) | "c-\(100 + .)"] as $ids
    | {fleet: "main", lanes: ([$ids[] | row(.; 40000; "Lane brief: x")] + [row("c-001"; 40000; "role c-001"), row("a-061"; 40000; "seat a-061 (restart x)"),
        row("BOX-0"; 60; ("mem_kb=1 cli=claude wk=\("x" * 360) live=\(["a-061", "c-001"] + $ids | join(","))" | .[:500]))] + $more)}' >"$T/lanes.json"
  jq -c --argjson a "$2" '.rows[0].agents_live = $a' "$T/stats.json" >"$T/s2.json" && mv "$T/s2.json" "$T/stats.json"
}
cut 30 32
[[ "$(jq '[.lanes[] | select(.agent_id == "BOX-0") | .scope | length][0]' "$T/lanes.json")" == 500 ]] && pass "11. the fixture's BOX-0 scope is cut at 500" || fail "11. the fixture is not cut"
cnf '{box-a: {max_lanes: 30}}'; out="$(run BOX_PICK_LANES_PER_CORE=0)"
want "11a. 30 running lanes, the list cut at 500 -> 30/30, not picked" box-b '^BOX box-a .*lanes 30/30 \(cap 30/box\), AT LANE CAP: not picked'
cut 29 31 '[{"agent_id":"c-900","agent_box":"box-a","state":"live","age_s":5000000,"scope":"Lane brief: z"}]'; out="$(run BOX_PICK_LANES_PER_CORE=0)"
want "11b. 29 running and a stale live row: never more than the sample's agents -> picked" box-a
cut 31 null; out="$(run BOX_PICK_LANES_PER_CORE=0)"
want "11c. no agents_live in the sample: only rows under 2 h are added -> picked" box-a
cut 30 32; out="$(run BOX_PICK_LANES_PER_CORE=0 BOX_PICK_REVIEW_SEAT=1)"; want "11d. a review seat keeps its bypass" box-a
stats 1 60000000 "$ROOT"

# 12. the hold names the cap that binds (SPL-8101 N3)
cnf '{box-a: {max_lanes: 4}, box-b: {max_lanes: 2}}'; lanes 4 2; out="$(run)"
want "12a. both at their own cap" hold '^pick=hold reason=every box with a sample is at its lane cap \(box-a 4/4 \(cap 4/box\), box-b 2/2 \(cap 2/box\)\): queue'
cnf '{box-a: {max_lanes: 4}}'
stats 1 60000000 "$ROOT" 60; lanes 4 0; out="$(run)"
want "12b. mixed with a box past its overflow mark" hold 'overflow mark .* or under its lane cap \(box-a 4/4 \(cap 4/box\)\): queue'
cnf; stats 1 60000000 "$ROOT"; lanes 32 32; out="$(run)"
want "12c. CONTROL the per-core cap binds on both" hold 'at its per-core lane cap \(box-a 32/32, box-b 32/32; lanes_per_core 1\.0\): queue'
got="$(bash -c '
  source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
  w="the fleet load target says hold reason=every box with a sample is at its lane cap (box-a 4/4 (cap 4/box)): queue the lane, spawn nothing"
  spl_spawn_place_hold_class "$w"; spl_spawn_place_seat_hold "$w" && echo seat-may-pass' 2>&1)"
[[ "$got" == $'lane cap\nseat-may-pass' ]] && pass "12d. the placer reads it as a lane-cap hold a review seat may pass" || fail "12d. $got"

# 10. the live cnf's own values hold sat, whatever they are: at its cap and under its floor
LC="$REPO_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
cap="$(yq -r '.env.box.pick.per_box.sat.max_lanes // ""' "$LC")"; flr="$(yq -r '.env.box.pick.per_box.sat.min_free_gb // ""' "$LC")"
sat() { # LANES FREE_KB: sat 16 cpus and idle, first in the order
  old "$1"; sed -i 's/"box-a"/"sat"/g' "$T/lanes.json"; stats 1 "$2" "$ROOT"
  sed -i -e 's/"box-a"/"sat"/; s/"cpus":32/"cpus":16/' "$T/stats.json"
  sed 's/"box-a"/"sat"/' "$T/target.json" >"$T/sat-target.json"
  run BOX_PICK_CNF="$LC" TARGET="$T/sat-target.json"
}
if [[ "$cap" =~ ^[1-9][0-9]*$ && "$flr" =~ ^[1-9][0-9]*$ ]]; then
  out="$(sat "$cap" 60000000)"; want "10a. the live cnf: sat running $cap lanes is at its cap -> box-b" box-b "^BOX sat .*lanes $cap/$cap \\(cap $cap/box\\), AT LANE CAP: not picked"
  out="$(sat $((cap - 1)) 60000000)"; want "10b. one lane fewer -> sat is picked" sat
  out="$(sat 0 $((flr * G - 1)))"; want "10c. the live cnf: sat just under its $flr GB floor -> box-b" box-b "^BOX sat .*MEM .* GB free < $flr GB: not picked"
else
  fail "10. the live cnf has no max_lanes / min_free_gb for sat (got '$cap' / '$flr')"
fi

echo "spl-box-pick-per-box: $fails failure(s)"
[[ "$fails" -eq 0 ]]
