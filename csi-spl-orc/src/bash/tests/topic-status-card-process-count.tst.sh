#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an idle status-card tick stays cheap (SPL-9496). On the box that
#          holds the lease every tick hit its 240 s limit: per issue not landed
#          yet it walked the whole trunk (git, python), per row it parsed the
#          lane map and grepped every lifetime/issue. PATH shims count the
#          processes an idle tick of topic-status-card.sh --once starts:
#   1. 30 more open issues in the same topics start NOT ONE more process
#   2. each further topic starts at most 16
#   3. a sha that is not served yet is probed once per env and tick, however
#      many topics its issue is linked to, and again on the next tick
#   4. RED CONTROLS: a changed status, a new topic, a topic marked archived, a
#      new landing and a new lane state are each acted on by the very next tick
#   5. a trunk that cannot be read in one pass is said in a WARN and read key by
#      key; the next tick reads it in one pass again
#   6. SPL-9917: a place in line that moves alone edits no card within 30 min of
#      its last edit and each such card once after that; the place says from when
#      it is; work that moved is still edited on the very next tick
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
CARD="$(cd "$TEST_DIR/../features/spawn-agents/scripts" && pwd)/topic-status-card.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1 T SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box SPOOL_BOX_ENV="$T/no-box.env"
mkdir -p "$T/shim" "$T/bin" "$SPOOL_ROOT/c-700/lifetime"
echo SPL-1 >"$SPOOL_ROOT/c-700/lifetime/issue"

# The real tool, from the system directories only: an agent's rm is a guard that
# calls the next rm on PATH, so a shim over the guard and the guard call each other.
sys_tool() { PATH=/usr/bin:/bin:/usr/local/bin type -P "$1"; }
for b in git python3 jq grep awk sed cat tail head cut date sha256sum basename dirname env mkdir rm sort; do
  real="$(sys_tool "$b")" || { fail "no $b in the system directories"; exit 1; }
  printf '#!/bin/bash\necho %s >>"$T/count"\nexec %s "$@"\n' "$b" "$real" >"$T/shim/$b"
done
printf '#!/bin/bash\necho "post $1" >>"$T/calls"; echo "{\\"msg_id\\":\\"${1/#????/aaaa}\\"}"\n' >"$T/bin/post"
printf '#!/bin/bash\necho "edit $1" >>"$T/calls"; cp "$2" "$T/body"\n' >"$T/bin/edit"
printf '#!/bin/bash\necho "$1 $2" >>"$T/probes"; echo "$1 hub pending served=x"\n' >"$T/bin/lag"
chmod +x "$T/shim/"* "$T/bin/"*

G="$T/repo"; git init -q "$G"
land() {  # SUBJECT: one commit on the fixture trunk
  git -C "$G" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m "$1"
  git -C "$G" update-ref refs/remotes/origin/master HEAD
}
land "chore: root"; land "test(orc, SPL-1): a test only"; land "fix(orc, SPL-9000): shared"

topic() { printf '%08d-1111-4111-8111-111111111111' "$1"; }
# fixture TOPICS ISSUES_PER_TOPIC: open issues, one spawn ask a topic, a lane a
# issue, and SPL-9000 (landed, not served yet) linked to every topic.
fixture() {
  local t n=0 iss="" lanes="" asks="" links=""
  for t in $(seq 1 "$1"); do
    links+="${links:+,}{\"task_id\":\"$(topic "$t")\"}"
    asks+="${asks:+,}{\"ask_id\":\"a$t\",\"kind\":\"task\",\"discussion\":\"$(topic "$t")\",\"state\":\"done\",\"reason\":\"placed: c-$t@far\",\"summary\":\"ask $t\",\"created_at\":\"2026-10-16T01:00:00Z\",\"updated_at\":\"2026-10-16T03:00:00Z\"}"
    for _ in $(seq 1 "$2"); do
      n=$((n + 1))
      iss+="{\"key\":\"SPL-$n\",\"kind\":\"issue\",\"status\":\"wip\",\"title\":\"work $n\",\"updated_at\":\"2026-10-16T03:00:00Z\",\"discussions\":[{\"task_id\":\"$(topic "$t")\"}]},"
      [ "$n" = 1 ] || lanes+="{\"agent_id\":\"c-$n\",\"agent_box\":\"far\",\"scope\":\"work $n\",\"issue_key\":\"SPL-$n\",\"state\":\"live\",\"updated_at\":\"2026-10-16T03:00:00Z\"},"
    done
  done
  iss+="{\"key\":\"SPL-9000\",\"kind\":\"issue\",\"status\":\"wip\",\"title\":\"shared\",\"updated_at\":\"2026-10-16T03:00:00Z\",\"discussions\":[$links]}"
  lanes+='{"agent_id":"c-999","agent_box":"far","scope":"none","state":"live","updated_at":"2026-10-16T03:00:00Z"}'
  echo "{\"result\":{\"default_discussion\":\"\",\"issues\":[$iss]}}" >"$T/issues"
  echo "{\"lanes\":[$lanes]}" >"$T/lanes"; echo "{\"asks\":[$asks]}" >"$T/asks"; echo '{"queue":[]}' >"$T/queue"
}
CARD_NOW="$(date -u -d 2026-10-16T04:00:00Z +%s)"
export CARD_NOW CARD_STATE_DIR="$T/state" CARD_GIT_DIR="$G" CARD_FETCH=0 CARD_LEASE_CMD="echo c-002@box"
export CARD_ISSUES_CMD="/bin/cat $T/issues" CARD_LANES_CMD="/bin/cat $T/lanes" CARD_QUEUE_CMD="/bin/cat $T/queue" CARD_ASKS_CMD="/bin/cat $T/asks"
export CARD_POST_CMD="$T/bin/post" CARD_EDIT_CMD="$T/bin/edit" CARD_LAG_CMD="$T/bin/lag"
tick() { : >"$T/count"; : >"$T/calls"; : >"$T/probes"; PATH="$T/shim:$PATH" bash "$CARD" --once >"$T/o" 2>&1; }
idle() { fixture "$1" "$2"; tick; tick; }  # the second tick has nothing to do
count() { wc -l <"$T/count"; }

# --- the counts ---------------------------------------------------------------
idle 4 2; base=$(count); calls=$(wc -l <"$T/calls")
[[ $calls == 0 && $base -gt 0 ]] && pass "0. the counted tick is idle: no post, no edit ($base processes)" || fail "0. not idle: $calls call(s), $base processes: $(cat "$T/o")"
probes="$(sort "$T/probes" | uniq -c | awk '{ print $1, $2 }' | paste -sd,)"
[[ "$probes" == "1 dev,1 prd" ]] && pass "3. a sha not served yet, on 4 cards: one probe per env and tick" || fail "3. probes of one sha in one tick: $probes"
idle 14 2; more=$(count); per=$(( (more - base + 9) / 10 ))
(( per <= 16 )) && pass "2. a further topic starts $per processes (at most 16)" || fail "2. a further topic starts $per processes, over 16 ($base for 4 topics, $more for 14)"
idle 4 9; many=$(count)
# 28 more issues in 4 topics; under CARD_CLOSED_MAX no other row appears
[[ "$many" == "$base" ]] && pass "1. 8 and 36 open issues both start $many processes" || fail "1. processes grow with the open issues: $base for 8, $many for 36: $(sort "$T/count" | uniq -c | sort -rn | sed -n 1,5p | paste -sd,)"

# --- the red controls: the very next tick acts ---------------------------------
card_of() { echo "$(topic "$1" | sed 's/^..../aaaa/')"; }
idle 4 2
sed -i 's/"key":"SPL-3","kind":"issue","status":"wip"/"key":"SPL-3","kind":"issue","status":"blocked"/' "$T/issues"; tick
[[ "$(cat "$T/calls")" == "edit $(card_of 2)" ]] && grep -q '| SPL-3 | work 3 | blocked |' "$T/body" &&
  pass "4. a changed status: exactly its card is edited" || fail "4. status: $(cat "$T/calls" "$T/o")"
sed -i "s/{\"task_id\":\"$(topic 3)\"}/{\"task_id\":\"$(topic 3)\",\"archived\":true}/g; s/\"title\":\"work 5\"/\"title\":\"work 5 moved\"/" "$T/issues"; tick
[[ "$(cat "$T/calls")" == "edit $(card_of 3)" ]] && pass "4. a topic marked archived: its card is still edited" || fail "4. archived: $(cat "$T/calls" "$T/o")"
sed -i 's/"agent_id":"c-7","agent_box":"far","scope":"work 7","issue_key":"SPL-7","state":"live"/"agent_id":"c-7","agent_box":"far","scope":"work 7","issue_key":"SPL-7","state":"ended"/' "$T/lanes"; tick
[[ "$(cat "$T/calls")" == "edit $(card_of 4)" ]] && grep -q 'c-7@far (ended)' "$T/body" && pass "4. a lane that ended: its card is edited" || fail "4. lane: $(cat "$T/calls" "$T/o")"
land "feat(orc, SPL-6): lands now"; sha="$(git -C "$G" rev-parse HEAD)"; tick
[[ "$(cat "$T/calls")" == "edit $(card_of 3)" ]] && grep -q "| SPL-6 .*\`${sha:0:12}\`" "$T/body" && pass "4. a new landing: its card shows the sha" || fail "4. landing: $(cat "$T/calls" "$T/o")"
sed -i "s/\"task_id\":\"$(topic 4)\"}\]},{\"key\":\"SPL-8\"/\"task_id\":\"$(topic 77)\"}]},{\"key\":\"SPL-8\"/" "$T/issues"; tick
grep -qx "post $(topic 77)" "$T/calls" && pass "4. a new topic gets its card" || fail "4. new topic: $(cat "$T/calls" "$T/o")"

# --- a trunk the one pass cannot read ------------------------------------------
land "fix(orc, SPL-8): lands while the pass fails"; sha="$(git -C "$G" rev-parse HEAD)"
mv "$T/shim/python3" "$T/python3"
printf '#!/bin/bash\n[[ "$*" == *--closes* ]] && exit 1\nexec %s "$@"\n' "$(sys_tool python3)" >"$T/shim/python3"; chmod +x "$T/shim/python3"
tick
grep -q 'WARN the trunk could not be read in one pass' "$T/o" && grep -q "^SPL-8	$sha" "$T/state/landed.tsv" &&
  pass "5. a failed pass: one WARN, the landing is found key by key" || fail "5. failed pass: $(cat "$T/o")"
mv "$T/python3" "$T/shim/python3"; tick
! grep -q WARN "$T/o" && [[ "$(grep -c python3 "$T/count")" == 1 ]] && pass "5. the next tick reads the trunk in one pass again" || fail "5. after a failure: $(cat "$T/o")"

# --- the place in line moves alone (SPL-9917) -----------------------------------
# place POS LEN [STATE] [OTHER_POS]: topic 2's spawn ask in line at POS of LEN;
# topic 3 has two queue rows of no ask, the first at OTHER_POS, the second before it.
place() {
  local t2 t3 o="${4:-$(( $1 + 1 ))}"; t2="$(topic 2)"; t3="$(topic 3)"
  echo "{\"asks\":[{\"ask_id\":\"a2\",\"kind\":\"task\",\"discussion\":\"$t2\",\"state\":\"${3:-queued}\",\"position\":$1,\"queue_len\":$2,\"enqueued_at\":\"2026-10-16T03:00:00Z\",\"summary\":\"ask 2\",\"created_at\":\"2026-10-16T01:00:00Z\",\"updated_at\":\"2026-10-16T03:00:00Z\"}]}" >"$T/asks"
  echo "{\"queue\":[{\"ask_id\":\"q1\",\"position\":$o,\"queue_len\":$2,\"state\":\"queued\",\"topic\":\"${t3:0:8}\",\"summary\":\"row 1\"},{\"ask_id\":\"q2\",\"position\":$(( o + 1 )),\"queue_len\":$2,\"state\":\"queued\",\"topic\":\"${t3:0:8}\",\"summary\":\"row 2\"}]}" >"$T/queue"
}
at() { CARD_NOW=$(( t0 + $1 )); tick; }  # a tick that many seconds after t0
edits() { sort "$T/calls" | paste -sd,; }
t0="$CARD_NOW"; e2="edit $(card_of 2)"; e3="edit $(card_of 3)"
fixture 4 2; place 12 90; at 0; at 0
[[ -z "$(edits)" ]] && PATH="$T/shim:$PATH" bash "$CARD" --print >"$T/o" 2>&1; grep -q '| ask 2 | queued | - | 12/90 (04:00Z) |' "$T/o" && grep -q '| row 1 | queued | - | 13/90 (04:00Z) |' "$T/o" &&
  pass "6. both printers say from when the place is" || fail "6. place text: $(edits) $(cat "$T/o")"
place 11 95; at 300
[[ -z "$(edits)" ]] && pass "6. 5 min later only the place moved: 0 edits" || fail "6. 5 min later: $(edits)"
# the two queue rows of topic 3 change places with each other
place 9 91; jq -c '.queue |= reverse | .queue[0].position = 10 | .queue[1].position = 11' "$T/queue" >"$T/q2"; mv "$T/q2" "$T/queue"; at 1799
[[ -z "$(edits)" ]] && pass "6. 1799 s later, two rows swapped: still 0 edits" || fail "6. 1799 s later: $(edits)"
CARD_EDIT_CMD=false at 1800; grep -q 'could not be edited; retried next tick' "$T/o"; failed=$?
at 1801
[[ $failed == 0 && "$(edits)" == "$e2,$e3" ]] && pass "6. 30 min later: each card once, a failed edit retried on the next tick" || fail "6. 30 min later: $failed $(edits)"
place 8 80; at 2100
[[ -z "$(edits)" ]] && pass "6. the next shift waits 30 min again" || fail "6. next shift: $(edits)"
sed -i 's/"key":"SPL-3","kind":"issue","status":"wip"/"key":"SPL-3","kind":"issue","status":"blocked"/' "$T/issues"; at 2400
[[ "$(edits)" == "$e2" ]] && grep -q '| ask 2 | queued | - | 8/80 (04:40Z) |' "$T/body" && pass "6. a changed status: edited at once, with the place as of now" || fail "6. status: $(edits) $(cat "$T/body")"
place 0 80 acked 9; at 2700
[[ "$(edits)" == "$e2" ]] && grep -q '| ask 2 | acked | - | placing |' "$T/body" && pass "6. queued -> placing: edited at once" || fail "6. placing: $(edits)"
place 1 80 queued 9; at 3000
[[ "$(edits)" == "$e2" ]] && pass "6. placing -> back in line: edited at once" || fail "6. back in line: $(edits)"
# a card file from before SPL-9917: 3 lines, the hash of the whole card
printf '%s\n%s\n%s\n' "$(card_of 2)" c-002 0ldhash >"$T/state/$(topic 2).card"; at 3001; first="$(edits)"; at 3002
[[ "$first" == "$e2" && -z "$(edits)" ]] && pass "6. an older card file: one edit, then none" || fail "6. older card file: $first then $(edits)"
CARD_NOW="$t0"

echo "---"; [[ $fails == 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $(( fails > 0 ))
