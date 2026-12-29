#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9908 (owner HUM-10, 2026-12-28, msg 8e8916d1): a job that has
#          waited 48 h in the queue counts one priority step higher, one more
#          per further 48 h, never above 2 (spl_spawn_q_age).
#   1. priority 5 at 47, 48, 96, 144, 500 h -> 5, 4, 3, 2, 2; 1, 2 and a ci
#      row never change; a row with no priority is a 3
#   2. a held row does not age: its After: target not landed (its brief here,
#      or the hub's hold reason), its topic paused (it keeps what it had at the
#      pause). A landed target starts the clock, its After-Delay: included;
#      a room, cordon or PRIO-01 hold does not stop it. Its issue on hold: it
#      keeps its number; the list is read once per 5 min; a failed read -> WARN
#   3. an aged row stands behind the rows filed at the same step, positions
#      renumbered, the hub's own kept; an acked and a closed ask stay
#   4. a hand position is kept: no row passes a dragged one by age; CONTROL
#      without the drag it does; a held dragged row is not lifted
#   5. the barrier and the claim read the new number: a priority 3 ask waits
#      behind a row aged to 2; one that cannot start holds none; the bands
#      take a row filed at 4 before one that aged to it
#   6. the print: "4>3", the AGED line, "1 (row: 5>4)"; nothing is written
#   7. the step: the env, the cnf, 48 by default, 0 = off, a bad value -> one
#      WARN and 48; do_spl_lane_preempt reads the hub's own order
# RED control: SRC_ROOT=<csi-spl-orc of an origin/master checkout>.
# Fixtures only: a stub hub, a git repository of its own, its own spool root.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "${SRC_ROOT:-$TEST_DIR/../../..}" && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
is() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1: got '$2', want '$3' | $(head -c 400 "$T/err")"; }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
unset SPAWN_PLACE_P1_OPEN SPAWN_QUEUE_AGE_STEP_H SPAWN_PLACE_RUN_DIR SPAWN_FILL_ISSUES_CMD
mkdir -p "$T/asks" "$T/spool" "$T/briefs" "$T/bin"
NOW="$(date +%s)"
cat >"$T/bin/hub" <<'H'
#!/usr/bin/env bash
[[ "$2" == list ]] || { echo "$*" >>"$T/wrote"; echo '{"fleet":"main","asks":[]}'; exit 0; }
jq -c '{fleet: "main", asks: .}' "$T/q.json"
H
chmod +x "$T/bin/hub"

# the trunk: SPL-1 landed 50 h ago, SPL-2 never
G="$T/git"; git init -q -b master "$G"
at="@$((NOW - 50 * 3600)) +0000"
GIT_AUTHOR_DATE="$at" GIT_COMMITTER_DATE="$at" git -C "$G" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m 'fix(x, SPL-1): done'
git -C "$G" update-ref refs/remotes/origin/master HEAD
printf '# Lane brief: a\nAfter: SPL-1\n' >"$T/briefs/after-landed.md"
printf '# Lane brief: b\nAfter: SPL-2\n' >"$T/briefs/after-open.md"
printf '# Lane brief: c\nAfter: SPL-1\nAfter-Delay: 180\n' >"$T/briefs/after-delay.md"

# row ID PRIO HOURS [JQ]: a queued row, HOURS in line (one more minute, so a
# slow run changes no step)
row() {
  jq -n -c --arg i "$1" --argjson p "$2" --argjson q "$((NOW - $3 * 3600 - 60))" \
    '{ask_id: $i, role: "orch", from: "c-003@boxa", topic: "t", summary: "s", state: "queued", class: "feature", priority: $p, placement: "claude:lane-\($i)", writer_box: "boxa", enqueued_at: ($q | todate)} | '"${4:-.}"
}
q() { printf '%s\n' "$@" | jq -s -c 'length as $n | to_entries | map(.value + {position: (.key + 1), queue_len: $n})' >"$T/q.json"; }
run() {
  env T="$T" SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/none" SPAWN_PLACE_BRIEF_DIR="$T/briefs" \
    LANE_FLEET=main ASKS_BOX=boxa ASKS_HUB_CMD="$T/bin/hub" SPAWN_AFTER_GIT_DIR="$G" SPAWN_AFTER_FETCH=0 SPAWN_AFTER_LANES_CMD=false RHYTHM_NOW=2026-01-15T12:00Z bash -c '
    do_log() { printf "%s\n" "$*"; }
    for f in "$PROJ_PATH"/src/bash/features/spawn-agents/lib/spool-asks.inc.sh "$PROJ_PATH"/src/bash/run/spl-{asks-open,spawn-share,work-windows,spawn-after,spawn-place,spawn-place-land-pass,spawn-claim,lane-preempt,spawn-queue}.func.sh; do
      [[ ! -r "$f" ]] || source "$f"; done
    spl_spawn_q_init() { LANE_FLEET=main; LANE_MODE=hub; }
    spl_asks_hub() { "$T/bin/hub" x "$@"; }
    "$@"' _ "$@" >"$T/out" 2>"$T/err"
}
# show FIELDS: "<id>:<field>[,..]" of every row, in line order
show() { run spl_spawn_q_rows; jq -r "[.[] | \"\(.ask_id):\($1)\"] | join(\" \")" "$T/out"; }

# 1
q "$(row a 5 47)" "$(row b 5 48)" "$(row c 5 96)" "$(row d 5 144)" "$(row e 5 500)"
is "1 priority 5 at 47, 48, 96, 144 and 500 h" "$(show .priority | tr ' ' '\n' | sort | paste -sd' ')" "a:5 b:4 c:3 d:2 e:2"
q "$(row a 1 500)" "$(row b 2 500)" "$(row c 4 500 '.class = "ci"')"
is "1 priority 1, 2 and a ci row never change" "$(show .priority)" "a:1 b:2 c:4"
q "$(row a null 47)" "$(row b null 48)"
is "1 a row with no priority is a 3: 48 h make it 2" "$(show .priority | tr ' ' '\n' | sort | paste -sd' ')" "a:null b:2"

# 2
prio1() { q "$1"; show .priority; }
hold() { printf '.hold_reason = "%s"' "$1"; }
is "2 held on an After: that has not landed (brief here)" "$(prio1 "$(row a 5 500 '.placement = "claude:after-open"')")" "a:5"
is "2 held on an After: by the hub's reason (brief elsewhere)" "$(prio1 "$(row a 5 500 "$(hold 'held: waiting on SPL-2: not landed on origin/master')")")" "a:5"
is "2 ... also behind an earlier hold's words" "$(prio1 "$(row a 5 500 "$(hold 'held: waiting on SPL-2: not landed; pinned to boxb: DISK')")")" "a:5"
is "2 its target landed 50 h ago: one step, not ten" "$(prio1 "$(row a 5 500 '.placement = "claude:after-landed"')")" "a:4"
is "2 ... the 3 h After-Delay: is not waiting time" "$(prio1 "$(row a 5 500 '.placement = "claude:after-delay"')")" "a:5"
is "2 the target landed before the enqueue: the enqueue counts" "$(prio1 "$(row a 5 40 '.placement = "claude:after-landed"')")" "a:5"
since="$(date -u -d "@$((NOW - 450 * 3600))" +%FT%TZ)"
is "2 paused after 50 of 500 h: one step" "$(prio1 "$(row a 5 500 "$(hold "topic 587aedf5 paused by HUM-10 since $since")")")" "a:4"
since="$(date -u -d "@$((NOW - 460 * 3600))" +%FT%T).25Z"
is "2 paused after 40 of 500 h: none" "$(prio1 "$(row a 5 500 "$(hold "topic 587aedf5 paused by HUM-10 since $since")")")" "a:5"
for h in "no room: the fleet load target says hold" "pinned to boxb: box boxb is CORDONED (do_spl_box_cordon)" "PRIO-01 first: priority-1 row(s) not started: 11110000"; do
  is "2 CONTROL '${h:0:28}...' does not stop the clock" "$(prio1 "$(row a 5 100 "$(hold "$h")")")" "a:3"
done
issues() { rm -f "$T/asks/.queue.onhold"; printf '#!/usr/bin/env bash\necho x >>"$T/reads"\n%s\n' "$1" >"$T/bin/issues"; chmod +x "$T/bin/issues"; : >"$T/reads"; export SPAWN_FILL_ISSUES_CMD="$T/bin/issues"; }
issues "echo '{\"result\":{\"issues\":[{\"key\":\"SPL-7\",\"status\":\"onhold\"},{\"key\":\"SPL-8\",\"status\":\"todo\"}]}}'"
q "$(row a 5 500 '.issue_key = "SPL-7"')" "$(row b 5 500 '.issue_key = "SPL-8"')" "$(row c 5 500 '.issue_key = "SPL-77"')" "$(row d 5 500)"
is "2 its issue on hold: its own number; the others age" "$(show .priority | tr ' ' '\n' | sort | paste -sd' ')" "a:5 b:2 c:2 d:2"
show .priority >/dev/null
is "2 ... the issues on hold are read once for two reads of the queue" "$(wc -l <"$T/reads")" 1
touch -d '-6 minutes' "$T/asks/.queue.onhold"; show .priority >/dev/null
is "2 ... and again after 5 min" "$(wc -l <"$T/reads")" 2
q "$(row a 5 47 '.issue_key = "SPL-7"')" "$(row d 5 500)"; issues 'exit 1'; show .priority >/dev/null
is "2 no row that could age has an issue: no read" "$(wc -l <"$T/reads")" 0
for bad in 'exit 1' 'echo "no json"' 'echo "{}"'; do
  issues "$bad"
  is "2 the list fails ($bad): the row ages" "$(prio1 "$(row a 5 500 '.issue_key = "SPL-7"')")" "a:2"
  is "2 ... with one WARN, and nothing is kept" "$(grep -c 'WARN the issues on hold could not be read' "$T/err") $(ls "$T/asks/.queue.onhold" 2>/dev/null)" "1 "
done
unset SPAWN_FILL_ISSUES_CMD

# 3
q "$(row n3 3 1)" "$(row m3 3 2)" "$(row a4 4 50)" "$(row n4 4 3)" "$(row a5 5 100)" "$(row b5 5 50)" "$(row n5 5 4)" "$(row k 5 500 '.state = "acked"')"
is "3 behind the rows filed at the step, in the hub's order" "$(show '.priority)/\(.position)/\(.hub_position')" \
  "k:2/8/null n3:3/1/1 m3:3/2/2 a4:3/3/3 a5:3/4/5 n4:4/5/4 b5:4/6/6 n5:5/7/7"
is "3 the filed number stays on the row, only where it moved" "$(show .filed_priority)" "k:5 n3:null m3:null a4:4 a5:5 n4:null b5:5 n5:null"
run spl_spawn_q_rows_of "$(jq -c '{asks: map(.state = "done")}' "$T/q.json")" any
is "3 a closed ask does not age" "$(jq -r '[.[].priority] | join(" ")' "$T/out")" "3 3 4 4 5 5 5 5"
q "$(row a 4 1)" "$(row b 5 2)"; run spl_spawn_q_rows
is "3 nothing aged: no row is touched" "$(jq -c '[.[] | has("hub_position") or has("filed_priority")] | any' "$T/out")" "false"

# 4
q "$(row x 4 1 '.queue_rank = 1024 | .rank_by = "HUM-10"')" "$(row y 4 100)" "$(row z 4 1)"
is "4 a dragged row keeps its place before an aged one" "$(show .priority)" "x:2 y:2 z:4"
q "$(row x 4 1)" "$(row y 4 100)" "$(row z 4 1)"
is "4 CONTROL not dragged: the aged row passes it" "$(show .priority)" "y:2 x:4 z:4"
q "$(row w 4 1 '.queue_rank = 1024')" "$(row x 4 500 '.queue_rank = 2048 | .rank_by = "HUM-10"')" "$(row n 4 1)"
is "4 a row dragged below another does not pass it by age" "$(show .priority)" "w:2 x:2 n:4"
q "$(row x 4 1 '.queue_rank = 1024 | .rank_by = "HUM-10" | .placement = "claude:after-open"')" "$(row y 4 100)"
is "4 a dragged row that is held is not lifted" "$(show .priority)" "y:2 x:4"

# 5
printf '# Lane brief: x\n' >"$T/briefs/lane-n.md"; cp "$T/briefs/lane-n.md" "$T/briefs/lane-o.md"
claim() { run spl_spawn_claim_p1 "$(cat "$T/q.json")" "$(jq -c 'map(select(.ask_id == "n"))[0]' "$T/q.json")"; }
q "$(row n 3 1)" "$(row o 4 100)"
claim && fail "5 the claim of a priority 3 ask behind a row aged to 2: taken" || pass "5 a priority 3 ask waits behind a row aged to 2"
is "5 ... by the barrier" "$(grep -c 'n is priority 3: the priority barrier holds it' "$T/out")" 1
q "$(row n 3 1)" "$(row o 4 40)"
claim && pass "5 CONTROL the row has waited 40 h: claimed" || fail "5 control: $(cat "$T/out" "$T/err")"
q "$(row n 3 1)" "$(row o 4 100 '.hold_reason = "pinned to boxa: box boxa is CORDONED (do_spl_box_cordon)"')"
claim && pass "5 an aged row that cannot start holds none" || fail "5 stuck: $(cat "$T/out" "$T/err")"
SHARE='{"by":{"refactor":{"pct":1,"lo":20,"hi":30},"bug":{"pct":25,"lo":20,"hi":30},"feature":{"pct":60,"lo":40,"hi":100}}}'
q "$(row f 4 1)" "$(row r 5 50 '.class = "refactor"')"; run spl_spawn_q_rows; rows="$(cat "$T/out")"
SPAWN_PLACE_SHARE="$SHARE" run spl_spawn_place_band "$(jq -c '.[0]' <<<"$rows")" "$rows"
is "5 the bands take the row filed at 4 before one aged to it" "$(jq -r .ask_id "$T/out")" f

# 6
view() { SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 run do_spl_spawn_queue; }
rm -f "$T/wrote"; q "$(row aaaaaaaa 3 1)" "$(row bbbbbbbb 4 50)"; view
is "6 PRIO shows both numbers" "$(awk '$5 == "bbbbbbbb" || $4 == "bbbbbbbb" { print $1, $2 }' "$T/out")" "2/2 4>3"
is "6 one AGED line" "$(grep -c '^AGED 1 row(s) moved up, one priority step per 48 h' "$T/out")" 1
printf '# Lane brief: p\nAfter: lane-cccccccc\n' >"$T/briefs/waits.md"
q "$(row aaaaaaaa 1 1 '.placement = "claude:waits"')" "$(row cccccccc 5 50)"; view
is "6 a row that also counts as 1" "$(grep -c '1 (row: 5>4)' "$T/out")" 1
[[ ! -e "$T/wrote" ]] && pass "6 nothing was written to the hub" || fail "6 wrote: $(cat "$T/wrote")"

# 7
printf 'env:\n  box:\n    spawn_priority:\n      age_step_h: 10\n' >"$T/cnf.yaml"
q "$(row a 5 25)"
is "7 the default step is 48" "$(show .priority)" "a:5"
is "7 the cnf's step 10: 25 h are two" "$(SPAWN_PLACE_CNF="$T/cnf.yaml" show .priority)" "a:3"
is "7 the env wins" "$(SPAWN_PLACE_CNF="$T/cnf.yaml" SPAWN_QUEUE_AGE_STEP_H=20 show .priority)" "a:4"
q "$(row a 5 100)"
is "7 0 = off" "$(SPAWN_QUEUE_AGE_STEP_H=0 show .priority)" "a:5"
is "7 '2d' -> 48" "$(SPAWN_QUEUE_AGE_STEP_H=2d show .priority)" "a:3"
is "7 ... with one WARN" "$(grep -c "WARN the queue age step '2d'" "$T/err")" 1
q "$(row n 4 1)" "$(row a 5 100)"; run spl_lane_preempt_queue
is "7 the preempt's move names the hub's own neighbours" "$(jq -r '[.[] | "\(.ask_id):\(.priority)/\(.position)"] | join(" ")' "$T/out")" "n:4/1 a:5/2"

(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails case(s)"; exit 1
