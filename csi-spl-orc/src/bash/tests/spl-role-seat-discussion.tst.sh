#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_role_seat_discussion (spec 153 section 3.38, SPL-7129; owner
# HUM-10, t1 7eb7ac4f, msgs 102460bf and d27001a8: "create the discussions for
# each role seat which are missing", "each time a new role seat is seated it
# will get it's own discussion"). One discussion per role seat <id>@<box> in
# the channel `system`, recorded as that seat's lane-map topic.
# Hermetic: the hub's lane calls (LANE_HUB_CMD), the channel's topic list
# (ROLE_SEAT_TOPICS_CMD) and the post (ROLE_SEAT_POST_CMD) are stubs that log.
#   1  create: no row topic, no topic of that title -> one post, the row put
#      with the new topic, its other fields kept
#   2  idempotent: the same run again finds the row's topic -> no post, no put
#   2b the row lost its topic (a rotation's put) but the channel has the
#      discussion -> no post, one put with the found topic
#   3  dry run: nothing posted, nothing put; it says what it would do
#   4  refusals: a lane id, a bad box, a bad channel
#   5  the spawn path's fields (LANE_SCOPE, LANE_BRANCH) beat the row's
# RED CONTROL: on master (c679b5af0) there is no such action: every case fails.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-lane-map spl-lane-put spl-desk-post spl-topic-list spl-role-seat-discussion"

NEW="11111111-2222-4333-8444-555555555555"
OLD="99999999-8888-4777-8666-555555555555"
ROWS="$T/rows.json"
TOPICS="$T/topics.json"
CALLS="$T/calls.log"

# the hub: `lane --fleet F` lists $ROWS; a put logs its flags
cat >"$T/hub" <<'EOF'
#!/usr/bin/env bash
shift
for a in "$@"; do [ "$a" = --agent ] && put=1; done
if [ -z "${put:-}" ]; then cat "$ROWS"; exit 0; fi
echo "put $*" >>"$CALLS"
echo '{"fleet":"main","lanes":[{}]}'
EOF
cat >"$T/topics" <<'EOF'
#!/usr/bin/env bash
echo "topics $CHANNEL as $DESK_AGENT" >>"$CALLS"
cat "$TOPICS"
EOF
cat >"$T/post" <<'EOF'
#!/usr/bin/env bash
echo "post #$DESK_CHANNEL as $DESK_AGENT: $(head -1 <<<"$DESK_BODY")" >>"$CALLS"
printf '{"channel":"%s","send":{"task_id":"%s"}}\n' "$DESK_CHANNEL" "$NEW_TOPIC"
EOF
chmod +x "$T/hub" "$T/topics" "$T/post"
export ROWS TOPICS CALLS NEW_TOPIC="$NEW"

row() {  # TOPIC: the hub's row of c-002@box-b
  printf '{"fleet":"main","lanes":[{"agent_id":"c-002","agent_box":"box-b","repo":"csi-spl","branch":"c-002-rotate-9","scope":"role c-002 (rotation r1-master)","files":[],"topic":"%s","issue_key":"unknown","state":"live"}]}\n' "$1" >"$ROWS"
}
topics() { printf '{"topics":[%s],"next":null}\n' "${1:-}" >"$TOPICS"; }
run() {  # [VAR=value]...: one run of the action; its output
  : >"$CALLS"
  in_orc LANE_FLEET=main LANE_TENANT=t1 LANE_ENV=prd LANE_BOX=box-a LANE_HUB_CMD="$T/hub" \
    ROLE_SEAT_TOPICS_CMD="$T/topics" ROLE_SEAT_POST_CMD="$T/post" TENANT_ID=t1 "$@" \
    SNIPPET='do_spl_role_seat_discussion' 2>&1
}
check() { if [[ "$2" == *"$3"* ]]; then pass "$1"; else fail "$1: want '$3' in: $2"; fi; }
nope() { if [[ "$2" != *"$3"* ]]; then pass "$1"; else fail "$1: did not want '$3' in: $2"; fi; }
n_of() { grep -c "^$1" "$CALLS" 2>/dev/null; }

# 1. create
row unknown; topics
out="$(run ROLE_SEAT=c-002@box-b DRY_RUN=0)"
check "1 create: prints the new topic" "$out" "\"topic\":\"$NEW\""
check "1 ...source created" "$out" '"source":"created"'
check "1 ...posted once into #system as the seat itself" "$(cat "$CALLS")" "post #system as c-002: Role seat c-002@box-b - master dispatcher"
[[ "$(n_of post)" == 1 ]] && pass "1 ...exactly one post" || fail "1 ...posts: $(n_of post)"
check "1 ...the row is put with the new topic" "$(grep '^put' "$CALLS")" "--topic $NEW"
check "1 ...on the seat's own box" "$(grep '^put' "$CALLS")" "--box box-b"
check "1 ...its rotation scope kept" "$(grep '^put' "$CALLS")" "--scope role c-002 (rotation r1-master)"
check "1 ...its branch kept" "$(grep '^put' "$CALLS")" "--branch c-002-rotate-9"

# 2. idempotent: the row now names the discussion
row "$NEW"; topics "{\"task_id\":\"$NEW\",\"subject\":\"Role seat c-002@box-b - master dispatcher\"}"
out="$(run ROLE_SEAT=c-002 ROLE_SEAT_BOX=box-b DRY_RUN=0)"
check "2 second run: the same topic" "$out" "\"topic\":\"$NEW\""
check "2 ...source row" "$out" '"source":"row"'
[[ "$(n_of post)" == 0 && "$(n_of put)" == 0 ]] && pass "2 ...no post, no put" || fail "2 ...posts $(n_of post), puts $(n_of put)"

# 2b. the row lost it; the channel still has it (and another seat's discussion)
row unknown
topics "{\"task_id\":\"$OLD\",\"subject\":\"Role seat c-002@box-a - master dispatcher\"},{\"task_id\":\"$NEW\",\"subject\":\"Role seat c-002@box-b - master dispatcher\"}"
out="$(run ROLE_SEAT=c-002@box-b DRY_RUN=0)"
check "2b found in the channel" "$out" '"source":"channel"'
check "2b ...that seat's own, not box-a's" "$out" "\"topic\":\"$NEW\""
[[ "$(n_of post)" == 0 && "$(n_of put)" == 1 ]] && pass "2b ...no post, one put" || fail "2b ...posts $(n_of post), puts $(n_of put)"

# 3. dry run
row unknown; topics
out="$(run ROLE_SEAT=c-003@box-b)"
check "3 dry run says what it would post" "$out" "would post"
check "3 ...the failover role" "$out" "Role seat c-003@box-b - failover dispatcher"
[[ "$(n_of post)" == 0 && "$(n_of put)" == 0 ]] && pass "3 ...nothing posted or put" || fail "3 ...posts $(n_of post), puts $(n_of put)"

# 4. refusals
out="$(run ROLE_SEAT=c-274@box-b DRY_RUN=0)"; check "4 a lane id is refused" "$out" "FATAL"
[[ "$(n_of post)" == 0 ]] && pass "4 ...nothing posted" || fail "4 ...posted"
out="$(run ROLE_SEAT=c-001 ROLE_SEAT_BOX='Box B' DRY_RUN=0)"; check "4 a bad box is refused" "$out" "FATAL"
out="$(run ROLE_SEAT=c-001@box-b ROLE_SEAT_CHANNEL='#a b' DRY_RUN=0)"; check "4 a bad channel is refused" "$out" "FATAL"

# 5. the spawn path's fields win; g-001 is the orchestrator under any letter
row unknown; topics
out="$(run ROLE_SEAT=g-001@box-b LANE_SCOPE='role g-001 (rotation r2-orch)' LANE_BRANCH=g-001-rotate-2 DRY_RUN=0)"
check "5 the orchestrator's title" "$(cat "$CALLS")" "Role seat g-001@box-b - orchestrator"
check "5 ...the given scope" "$(grep '^put' "$CALLS")" "--scope role g-001 (rotation r2-orch)"
check "5 ...the given branch" "$(grep '^put' "$CALLS")" "--branch g-001-rotate-2"
nope "5 ...not the row's (another id's) branch" "$(grep '^put' "$CALLS")" "c-002-rotate-9"

if (( fails )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
