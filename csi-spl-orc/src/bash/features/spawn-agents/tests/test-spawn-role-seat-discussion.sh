#!/usr/bin/env bash
# A role seat gets its own discussion when it is seated (spec 153 3.38,
# SPL-7129; owner HUM-10, t1 7eb7ac4f, msg 102460bf: "each time a new role
# seat is seated it will get it's own discussion"). Every seating that writes
# a seat's lane row (a rotation, a failover, a fresh spawn of a role id) runs
# _spawn_lane_put; for a role seat whose put names no topic it now runs
# do_spl_role_seat_discussion (a stub here, SPAWN_ROLE_SEAT_DISCUSSION_CMD)
# with the spawn's fields, and no plain put. A lane, or a seat with a topic,
# puts as before; a failed run falls back to the plain put with one WARN.
# RED CONTROL: on master (c679b5af0) the spawn never calls the action: case 1
# shows the plain put of an empty topic and no call.
# SPL-7422: a role seat takes no topic from the spawn (case 3: SPAWN_LANE_TOPIC;
# case 3b: a rotation seed listing an open take, "- topic <uuid>, ..."): the
# action runs, and the ask's topic is never put. RED CONTROL: on master
# (79642b49e4) cases 3 and 3b put the ask's topic, no action call: 3 fails.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
D=b4b264a7-95e9-40aa-a863-529c8637c181
FAKE="$T_TMP/fake"; mkdir -p "$FAKE/scripts"; ln -s "$T_FEAT/lib" "$FAKE/lib"
cat >"$FAKE/scripts/lane-map.sh" <<'EOF'
#!/usr/bin/env bash
verb="$1"; shift
while [ $# -gt 0 ]; do [ "$1" = --topic ] && t="$2"; shift; done
echo "put ${t:-<none>}" >>"$FAKE_CALLS"
echo "[OK] lane put"
EOF
cat >"$T_TMP/rsd" <<'EOF'
#!/usr/bin/env bash
echo "rsd $ROLE_SEAT dry=$DRY_RUN scope=$LANE_SCOPE branch=$LANE_BRANCH repo=$LANE_REPO" >>"$FAKE_CALLS"
[ "${RSD_FAIL:-0}" = 1 ] && { echo "FATAL hub down"; exit 1; }
echo "[OK] role seat discussion"
EOF
chmod +x "$T_TMP/rsd"
export FAKE_CALLS RSD_FAIL=0
# shellcheck source=../scripts/spawn-core.inc.sh
. "$T_SCRIPTS/spawn-core.inc.sh"
# the spawn loads it before the put (spawn-core.inc.sh, spool-env.inc.sh)
# shellcheck source=../lib/spool-env.inc.sh
. "$T_FEAT/lib/spool-env.inc.sh"

# put ID SCOPE [TOPIC]: one live spawn step; waits (at most 5 s) for its
# background put to end ([OK] in lane.log or a WARN); prints the calls
put() {
  local id="$1" _i
  FAKE_CALLS="$T_TMP/calls-$id-$RSD_FAIL"; : >"$FAKE_CALLS"
  mkdir -p "$SPOOL_ROOT/$id/lifetime"; : >"$SPOOL_ROOT/$id/lane.log"
  TITLE="$id" BRIEF="" BRANCH="$id-rotate-3" REPO=/x/csi-spl SLUG=x SPAWN_DRY_RUN=0 _SP_DIR="$FAKE/scripts" \
    SPAWN_ROLE_SEAT_DISCUSSION_CMD="$T_TMP/rsd" SPAWN_LANE_SCOPE="$2" SPAWN_LANE_TOPIC="${3:-}" _spawn_lane_put 2>/dev/null
  for _i in $(seq 50); do
    grep -q '\[OK\] lane put' "$SPOOL_ROOT/$id/lane.log" 2>/dev/null && break
    [ "$RSD_FAIL" = 0 ] && grep -q '\[OK\] role seat' "$SPOOL_ROOT/$id/lane.log" 2>/dev/null && break
    sleep 0.1
  done
  paste -sd'|' "$FAKE_CALLS"
}
warn() { cat "$SPOOL_ROOT/$1/lane-unlinked.log" 2>/dev/null; }

# 1. a rotation of c-002: the action, with the spawn's fields; no plain put
eq "a role seat with no topic runs the action, no plain put" \
  "rsd c-002 dry=0 scope=role c-002 (rotation r9-master) branch=c-002-rotate-3 repo=csi-spl" \
  "$(put c-002 'role c-002 (rotation r9-master)')"
eq "...no WARN" "" "$(warn c-002)"
# ...any vendor letter
has "g-003 too" "rsd g-003 dry=0" "$(put g-003 'role g-003 (rotation r9-failover)')"

# 2. a lane: the plain put only
eq "a lane never runs it" "put $D" "$(put c-274 'a lane' "$D")"
# 3. a role seat with a topic from the spawn (an ask's): the action, never that topic
eq "a seat with a spawn topic runs the action, no put of that topic" \
  "rsd c-001 dry=0 scope=role c-001 (rotation r9-orch) branch=c-001-rotate-3 repo=csi-spl" \
  "$(put c-001 'role c-001 (rotation r9-orch)' "$D")"
# 3b. a rotation seed naming an open take's topic (spl_rotate_open_takes_md)
SEED="$T_TMP/seed.md"
printf '# Brief: you are the orchestrator c-001@box-a (rotation r9-orch)\n\n- topic %s, workspace t1, deskuser, taken 2026-12-07T09:00Z: plan\n' "$D" >"$SEED"
FAKE_CALLS="$T_TMP/calls-seed"; : >"$FAKE_CALLS"; mkdir -p "$SPOOL_ROOT/c-001/lifetime"; : >"$SPOOL_ROOT/c-001/lane.log"
TITLE=c-001 BRIEF="$SEED" BRANCH=c-001-rotate-3 REPO=/x/csi-spl SLUG=x SPAWN_DRY_RUN=1 _SP_DIR="$FAKE/scripts" \
  SPAWN_LANE_SCOPE='role c-001 (rotation r9-orch)' _spawn_lane_put >"$T_TMP/plan-seed" 2>/dev/null
hasnt "a rotation seed's open take is not the seat's topic" "--topic '$D'" "$(cat "$T_TMP/plan-seed")"
has "...the seat's own discussion is planned instead" "ROLE_SEAT=c-001 DRY_RUN=0 ./run -a do_spl_role_seat_discussion" "$(cat "$T_TMP/plan-seed")"
has "...a lane with the same seed still takes it" "--topic '$D'" \
  "$(TITLE=c-274 BRIEF="$SEED" BRANCH=c-274-x REPO=/x/csi-spl SLUG=x SPAWN_DRY_RUN=1 _SP_DIR="$FAKE/scripts" SPAWN_LANE_SCOPE='a lane' _spawn_lane_put 2>/dev/null)"

# 4. the action failed (hub down): the plain put follows, one WARN line
RSD_FAIL=1
eq "a failed run falls back to the plain put" "rsd c-003 dry=0 scope=role c-003 (rotation r9-failover) branch=c-003-rotate-3 repo=csi-spl|put <none>" \
  "$(put c-003 'role c-003 (rotation r9-failover)')"
has "...one WARN naming the retry" "WARN: ROLE SEAT DISCUSSION: c-003" "$(warn c-003)"
eq "...exactly one line" 1 "$(warn c-003 | wc -l)"
RSD_FAIL=0

# 5. the dry-run plan names the action for a role seat, not for a lane
plan="$(TITLE=c-002 BRIEF="" BRANCH=c-002-rotate-3 REPO=/x/csi-spl SLUG=x SPAWN_DRY_RUN=1 _SP_DIR="$FAKE/scripts" SPAWN_LANE_SCOPE='role c-002 (rotation r9-master)' _spawn_lane_put 2>/dev/null)"
has "dry run plans the role seat's discussion" "ROLE_SEAT=c-002 DRY_RUN=0 ./run -a do_spl_role_seat_discussion" "$plan"
plan="$(TITLE=c-274 BRIEF="" BRANCH=c-274-x REPO=/x/csi-spl SLUG=x SPAWN_DRY_RUN=1 _SP_DIR="$FAKE/scripts" SPAWN_LANE_SCOPE='a lane' _spawn_lane_put 2>/dev/null)"
hasnt "...not a lane's" "do_spl_role_seat_discussion" "$plan"
t_done
