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
#      passes when its id has no dash, and is refused when it has one (no
#      other reader of the slug sees the hub's list, R7 W2); no pin passes;
#      an unknown dashed box in the <box>hand- form is a pin (R7 N1)
#   5. fail open (R7 W1): no BOX line from do_spl_box_pick (the pick down)
#      -> one WARN, the pin passes unchecked: an empty box list, a missing
#      lease.conf, this box alone known; with a missing lease.conf and the
#      pick up, its BOX lines still judge the pin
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
  LEASE_PRIORITY_ORCH=sat,box-a,box-desk,lab-deb-box LEASE_INTERMITTENT=lab-deb-box,lab >"$SPOOL_ROOT/dispatch/lease.conf"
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
got="$(pin hand-lab-x-y)"
[[ "$got" == "lab|x-y" ]] && pass "1. hand-lab-x-y -> box lab (a prefix of lab-deb-box), slug x-y: longest first (R7 N2)" || fail "1. hand-lab-x-y -> '$got'"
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
export SPAWN_PLACE_PICK_CMD="$T/bin/pick" PICK_BOXES="BOX sat  load5 1.0  cpus 4  25%  under  band 50..75 (box)"
if declare -F spl_spawn_place_pin_unknown >/dev/null; then
  out="$(spl_spawn_place_pin_unknown claude:hand-lub-x-y)"; rc=$?
  { [[ $rc -eq 0 && "$(wc -l <<<"$out")" == 1 && "$out" == *"names no known box"*"lab-deb-box"* ]] && pass "4. hand-lub-x-y (box lub unknown): refused, one line naming the known boxes"; } || fail "4. unknown: rc=$rc '$out'"
  out="$(spl_spawn_place_pin_unknown claude:hand-lab-deb-box-x-y)"; rc=$?
  [[ $rc -eq 1 && -z "$out" ]] && pass "4. CONTROL hand-lab-deb-box-x-y passes" || fail "4. known: rc=$rc '$out'"
  out="$(PICK_BOXES="BOX newbox2  load5 1.0  cpus 4  25%  under  band 50..75 (box)" spl_spawn_place_pin_unknown agy:hand-newbox2-x)"; rc=$?
  [[ $rc -eq 1 && -z "$out" ]] && pass "4. a box only the hub's pick names (newbox2, no dash) passes" || fail "4. hub box: rc=$rc '$out'"
  out="$(PICK_BOXES="BOX newbox-2  load5 1.0  cpus 4  25%  under  band 50..75 (box)" spl_spawn_place_pin_unknown agy:hand-newbox-2-x)"; rc=$?
  [[ $rc -eq 0 && "$out" == *"newbox-2, which only do_spl_box_pick lists"* ]] && pass "4. a dashed box only the hub's pick names (newbox-2) is refused: the placer could not read it (R7 W2)" || fail "4. hub dashed box: rc=$rc '$out'"
  mapfile -t ps < <(spl_spawn_place_slug hand-newbox-2-x)
  [[ "${ps[0]}" == newbox ]] && pass "4. CONTROL the placer reads hand-newbox-2-x as box newbox: why the enqueue refuses it" || fail "4. placer control: '${ps[*]}'"
  out="$(spl_spawn_place_pin_unknown claude:hand-newbox-2-x)"; rc=$?
  [[ $rc -eq 0 && "$out" == *"names no known box"* ]] && pass "4. CONTROL the same pin with no hub BOX line for it is refused" || fail "4. hub control: rc=$rc '$out'"
  out="$(spl_spawn_place_pin_unknown claude:c002-hand-pin-dashed-box)"; rc=$?
  [[ $rc -eq 1 && -z "$out" ]] && pass "4. no pin passes" || fail "4. no pin: rc=$rc '$out'"
  out="$(spl_spawn_place_pin_unknown claude:no-such-boxhand-my-task)"; rc=$?
  [[ $rc -eq 0 && "$out" == *"names no known box"* ]] && pass "4. an unknown dashed box in the <box>hand- form is refused (R7 N1)" || fail "4. dashed <box>hand-: rc=$rc '$out'"
else
  fail "4. spl_spawn_place_pin_unknown is not defined (no enqueue check)"
fi

# 5. fail open when no BOX line is readable (R7 W1) --------------------------------
mkdir -p "$T/bare/dispatch"
chk5() {  # LABEL PLACEMENT ENV...
  local l="$1" p="$2" out err rc; shift 2
  out="$(env "$@" bash -c 'source "$1/src/bash/run/spl-spawn-place.func.sh"; do_log() { echo "$*"; }; spl_spawn_place_pin_unknown "$2"' _ "$PROJ_ROOT" "$p" 2>"$T/err5")"; rc=$?
  err="$(cat "$T/err5")"
  [[ $rc -eq 1 && -z "$out" && "$err" == *"WARN the hand pin ${p#*:} is not checked"* ]] && pass "5. $l: passes unchecked, one WARN" || fail "5. $l: rc=$rc out='$out' err='$err'"
}
chk5 "box pick down" claude:hand-nobox-x SPAWN_PLACE_PICK_CMD=false
chk5 "empty box list, missing lease.conf, box pick down: hand-sat-x" claude:hand-sat-x SPOOL_ROOT="$T/bare" SPOOL_DESK_BOX= SPAWN_PLACE_PICK_CMD=false
chk5 "missing lease.conf, this box sat alone, box pick down: hand-nbx-x" claude:hand-nbx-x SPOOL_ROOT="$T/bare" SPOOL_DESK_BOX=sat SPAWN_PLACE_PICK_CMD=false
out="$(SPOOL_ROOT="$T/bare" SPOOL_DESK_BOX=sat PICK_BOXES="BOX nbx  load5 1.0" spl_spawn_place_pin_unknown claude:hand-nbx-x 2>&1)"; rc=$?
[[ $rc -eq 1 && -z "$out" ]] && pass "5. missing lease.conf, box pick up: hand-nbx-x passes on its BOX line" || fail "5. pick up nbx: rc=$rc '$out'"
out="$(SPOOL_ROOT="$T/bare" SPOOL_DESK_BOX=sat PICK_BOXES="BOX nbx  load5 1.0" spl_spawn_place_pin_unknown claude:hand-zzz-x 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"names no known box (known: sat nbx)"* ]] && pass "5. CONTROL missing lease.conf, box pick up: hand-zzz-x is refused" || fail "5. pick up zzz: rc=$rc '$out'"

echo "n=$((passes + fails)) checks"
if (( fails == 0 )); then echo "ALL PASS"; else echo "FAILED: $fails"; exit 1; fi
