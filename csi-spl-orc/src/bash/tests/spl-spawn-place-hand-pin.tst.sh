#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7944: a hand-pinned slug whose box id has dashes
#          (hand-lab-deb-box-c002-seat-exit-resume) was read as box "lab"
#          (spl_spawn_place_slug matched ^hand-([a-z0-9]+)-), accepted at
#          enqueue, and refused by the hub at launch (unpinned_box, ask
#          d53af3bb). Now the pin is matched against the known boxes (the
#          fleet lease's box lists, this box, SPAWN_PLACE_BOXES; the hub's
#          do_spl_box_pick BOX lines at enqueue), longest first, and a pin
#          naming no known box is refused at ENQUEUE.
#   1. hand-lab-deb-box-x-y -> box lab-deb-box, slug x-y; the
#      <box>hand- form lab-deb-boxhand-x-y the same
#      RED CONTROL: origin/master before SPL-7944 reads box csi
#      (PLACE_PROJ_ROOT=<an orc tree at that sha> runs this file against it)
#   2. hand-sat-x, hand-box-a-x, sathand-x resolve as before; a plain slug
#      (c002-hand-pin-dashed-box) is no pin; a pin no known box names keeps
#      the old cut at placement (a row queued before SPL-7944)
#   3. the brief of a dashed pin is found by its slug (spl_spawn_place_brief,
#      spl_spawn_share_slug_brief)
#   4. enqueue: a pin naming no known box is refused (one line naming the
#      known boxes); a known box passes; a box only the hub's pick names
#      passes; no pin passes
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0 passes=0
pass() { echo "PASS: $1"; passes=$((passes + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/spool/dispatch" "$T/briefs" "$T/bin"
export SPOOL_TEST=1 SPOOL_ROOT="$T/spool" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPOOL_DESK_BOX=box-a
unset LEASE_MACHINE SPAWN_PLACE_BOXES
printf '%s\n' LEASE_ORCH=c-001 LEASE_PRIORITY=box-a,box-desk,sat \
  LEASE_PRIORITY_ORCH=sat,box-a,box-desk,lab-deb-box LEASE_INTERMITTENT=lab-deb-box >"$SPOOL_ROOT/dispatch/lease.conf"
do_log() { echo "$*"; }
# shellcheck source=/dev/null
source "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh"
# shellcheck source=/dev/null
source "$PROJ_ROOT/src/bash/run/spl-spawn-share.func.sh"
pin() { spl_spawn_place_slug "$1" | paste -sd'|'; }

# 1. a dashed box id pins whole --------------------------------------------------
got="$(pin hand-lab-deb-box-x-y)"
[[ "$got" == "lab-deb-box|x-y" ]] && pass "1. hand-lab-deb-box-x-y -> box lab-deb-box, slug x-y" || fail "1. hand-lab-deb-box-x-y -> '$got'"
got="$(pin lab-deb-boxhand-x-y)"
[[ "$got" == "lab-deb-box|x-y" ]] && pass "1. lab-deb-boxhand-x-y -> box lab-deb-box, slug x-y" || fail "1. lab-deb-boxhand-x-y -> '$got'"
got="$(pin hand-box-desk-x)"
[[ "$got" == "box-desk|x" ]] && pass "1. hand-box-desk-x -> box box-desk, slug x" || fail "1. hand-box-desk-x -> '$got'"

# 2. the old pins resolve as before ---------------------------------------------
for c in "hand-sat-x|sat|x" "hand-box-a-x|box-a|x" "sathand-x|sat|x" "box-ahand-x-y|box-a|x-y" "hand-sat-c002-seat-exit-resume|sat|c002-seat-exit-resume"; do
  IFS='|' read -r s b r <<<"$c"
  got="$(pin "$s")"
  [[ "$got" == "$b|$r" ]] && pass "2. $s -> box $b, slug $r" || fail "2. $s -> '$got'"
done
for s in c002-hand-pin-dashed-box hub-pg-split handover-x; do
  got="$(pin "$s")"
  [[ "$got" == "|$s" ]] && pass "2. $s is no pin" || fail "2. $s -> '$got'"
done
got="$(pin hand-bx1-dk1)"
[[ "$got" == "bx1|dk1" ]] && pass "2. hand-bx1-dk1 (no known box bx1) keeps the old cut: bx1, dk1" || fail "2. hand-bx1-dk1 -> '$got'"

# 3. the brief of a dashed pin --------------------------------------------------
echo brief >"$T/briefs/c002-seat-exit-resume.md"
got="$(spl_spawn_place_brief hand-lab-deb-box-c002-seat-exit-resume)"
[[ "$got" == "$T/briefs/c002-seat-exit-resume.md" ]] && pass "3. spl_spawn_place_brief finds c002-seat-exit-resume.md for the dashed pin" || fail "3. place brief: '$got'"
spl_spawn_share_slug_brief "$T/briefs" claude:hand-lab-deb-box-c002-seat-exit-resume
[[ "$REPLY" == "$T/briefs/c002-seat-exit-resume.md" ]] && pass "3. spl_spawn_share_slug_brief finds it too" || fail "3. share brief: '$REPLY'"

# 4. enqueue refuses a pin no known box names ------------------------------------
# shellcheck disable=SC2016 # expanded by the stub, not here
printf '#!/usr/bin/env bash\n[ -z "${PICK_BOXES:-}" ] || echo "$PICK_BOXES"\necho "pick=box-desk"\n' >"$T/bin/pick"; chmod +x "$T/bin/pick"
export SPAWN_PLACE_PICK_CMD="$T/bin/pick"
if declare -F spl_spawn_place_pin_unknown >/dev/null; then
  out="$(spl_spawn_place_pin_unknown claude:hand-lab-x-y)"; rc=$?
  { [[ $rc -eq 0 && "$(wc -l <<<"$out")" == 1 && "$out" == *"names no known box"*"lab-deb-box"* ]] && pass "4. hand-lab-x-y (box lab unknown): refused, one line naming the known boxes"; } || fail "4. unknown: rc=$rc '$out'"
  out="$(spl_spawn_place_pin_unknown claude:hand-lab-deb-box-x-y)"; rc=$?
  [[ $rc -eq 1 && -z "$out" ]] && pass "4. CONTROL hand-lab-deb-box-x-y passes" || fail "4. known: rc=$rc '$out'"
  out="$(PICK_BOXES="BOX newbox-2  load5 1.0  cpus 4  25%  under  band 50..75 (box)" spl_spawn_place_pin_unknown agy:hand-newbox-2-x)"; rc=$?
  [[ $rc -eq 1 && -z "$out" ]] && pass "4. a box only the hub's pick names (newbox-2) passes" || fail "4. hub box: rc=$rc '$out'"
  out="$(spl_spawn_place_pin_unknown claude:hand-newbox-2-x)"; rc=$?
  [[ $rc -eq 0 && "$out" == *"newbox-2"* ]] && pass "4. CONTROL the same pin with no hub BOX line is refused" || fail "4. hub control: rc=$rc '$out'"
  out="$(spl_spawn_place_pin_unknown claude:c002-hand-pin-dashed-box)"; rc=$?
  [[ $rc -eq 1 && -z "$out" ]] && pass "4. no pin passes" || fail "4. no pin: rc=$rc '$out'"
else
  fail "4. spl_spawn_place_pin_unknown is not defined (no enqueue check)"
fi

echo "n=$((passes + fails)) checks"
if (( fails == 0 )); then echo "ALL PASS"; else echo "FAILED: $fails"; exit 1; fi
