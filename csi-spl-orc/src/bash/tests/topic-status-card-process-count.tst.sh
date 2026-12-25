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

echo "---"; [[ $fails == 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $(( fails > 0 ))
