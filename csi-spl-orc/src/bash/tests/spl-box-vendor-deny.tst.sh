#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7942 - a box's vendor deny list (cnf env.box.vendor_deny, the
#          private overlay's vendor_deny), offline: a stubbed hub, a synthetic
#          cnf and overlay, stub spawn-remote.
#          Box "deb" is roomy (the only box with room), box "big" is past its
#          overflow mark; deb denies agy.
#          1. do_spl_box_pick: an agy lane is not placed on deb (hold, the line
#             says why), a review seat included; a claude lane still is;
#             CONTROL no deny list -> agy on deb, as before.
#          2. the overlay's vendor_deny section: read and joined with the cnf.
#          3. what does not read is FATAL, never "nothing denied": an unknown
#             vendor, a bad box id, a cnf key that is not a map, an overlay
#             item with no vendor; no overlay item text is printed.
#          4. do_spl_spawn_enqueue: agy pinned hand-deb- refused with one FATAL
#             line; claude pinned there, agy unpinned or pinned elsewhere pass.
#          5. do_spl_spawn_place: a queued agy row pinned hand-deb- stays queued,
#             never placed, its wait line says REFUSED; the claude row is not
#             held by it; the hold class is "vendor denied".
#          6. spawn-window.sh: agy with SPAWN_BOX=deb is REFUSED (exit 13, no
#             remote call); claude there starts; agy elsewhere starts.
#          7. the live cnf files carry env.box.vendor_deny as a map.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
REPO_ROOT=$(cd "$PROJ_ROOT/.." && pwd)
fails=0 n=0
pass() { echo "PASS: $1"; n=$((n + 1)); }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); n=$((n + 1)); }
for b in jq yq; do command -v "$b" >/dev/null || { echo "FAIL: $b is required"; exit 1; }; done
T=$(mktemp -d)
export LOGIN_STATE_DIR="$T/login-state" SPL_PRIVATE_CNF="$T/no-overlay.yaml" SPL_PRIVATE_WARN=0
export SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/spool/dispatch/briefs"
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  fleet-load) cat "$TARGET" ;;
  box-stats) cat "$STATS" ;;
  box-beat) echo '{"rows":[]}' ;;
  lane) echo '{"fleet":"main","lanes":[]}' ;;
esac
STUB
chmod +x "$T/bin/hub"
echo '{"low":50,"high":75,"box_order":["deb","big"],"boxes":{},"source":"hub"}' >"$T/target.json"
# deb 3% (room), big 400% (past 200% of its high 75)
printf '{"rows":[{"box":"deb","at":"2026-12-14T10:00:00Z","load5":1,"cpus":32,"mem_avail_kb":60000000,"disks":[]},{"box":"big","at":"2026-12-14T10:00:00Z","load5":64,"cpus":16,"mem_avail_kb":60000000,"disks":[]}],"hours":[]}\n' >"$T/stats.json"

# cnf [vendor_deny flow map]: none = no key
cnf() {
  printf 'env:\n  box:\n    fleet_load:\n      box_order: [deb, big]\n' >"$T/cnf.yaml"
  [[ -z "${1:-}" ]] || printf '    vendor_deny: %s\n' "$1" >>"$T/cnf.yaml"
}
ov() { printf 'workspaces:\n  ws-hidden-01: plant-slug\nvendor_deny:\n%s\n' "$1" >"$T/ov.yaml"; }
pick() {
  env SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=box-desk LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" \
    TARGET="$T/target.json" STATS="$T/stats.json" BOX_PICK_CNF="$T/cnf.yaml" BOX_PICK_LANES_PER_CORE=0 \
    LANE_CI_CMD="echo 0" LANE_QUOTA_CMD="echo" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { command -v "$1" >/dev/null; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-pick.func.sh"
    do_spl_box_pick' 2>&1
}
want() {  # NAME PICK [LINE_RX]
  if grep -q "^pick=$2 " <<<"$out" && { [[ -z "${3:-}" ]] || grep -qE -- "$3" <<<"$out"; }; then pass "$1"; else fail "$1: $out"; fi
}

# 1. do_spl_box_pick
cnf; out="$(pick BOX_PICK_KIND=agy)"; want "1a. CONTROL no deny list: agy goes to deb, the only box with room" deb
cnf '{deb: [agy]}'
out="$(pick BOX_PICK_KIND=agy)"; want "1b. deb denies agy: an agy lane is not placed there (hold)" hold '^BOX deb .*  VENDOR agy denied \(vendor_deny\): not picked'
out="$(pick BOX_PICK_KIND=agy BOX_PICK_REVIEW_SEAT=1 BOX_PICK_OVERFLOW=300)"
want "1c. an agy review seat does not pass it either" hold 'VENDOR agy denied'
out="$(pick BOX_PICK_KIND=claude)"; want "1d. a claude lane still goes to deb" deb
grep -q VENDOR <<<"$out" && fail "1e. the claude pick names no deny: $out" || pass "1e. the claude pick's lines name no deny"
out="$(pick)"; want "1f. a pick with no kind is not held by a vendor deny" deb

# 2. the overlay
cnf; ov '  - deb grok,agy'
out="$(pick BOX_PICK_KIND=agy SPL_PRIVATE_CNF="$T/ov.yaml")"; want "2a. the overlay's vendor_deny holds agy off deb" hold 'VENDOR agy denied'
cnf '{deb: [qwen]}'; ov '  - deb agy'
out="$(pick BOX_PICK_KIND=qwen SPL_PRIVATE_CNF="$T/ov.yaml")"; want "2b. the cnf and the overlay are joined: qwen (cnf) held" hold 'VENDOR qwen denied'
out="$(pick BOX_PICK_KIND=agy SPL_PRIVATE_CNF="$T/ov.yaml")"; want "2c. ... and agy (overlay) held" hold 'VENDOR agy denied'

# 3. bad entries
bad() {  # NAME
  if [[ $rc != 0 && "$out" == *FATAL*vendor* && "$out" != *Secret_Box* && "$out" != *plant-slug* ]]; then pass "$1"; else fail "$1: rc=$rc $out"; fi
}
cnf '{deb: [agyy]}'; out="$(pick BOX_PICK_KIND=agy)"; rc=$?; bad "3a. an unknown vendor is FATAL"
cnf '{deb: agy}'; out="$(pick BOX_PICK_KIND=agy)"; rc=$?; bad "3b. a vendor that is not a list is FATAL"
cnf '[deb]'; out="$(pick BOX_PICK_KIND=agy)"; rc=$?; bad "3c. a cnf key that is not a map is FATAL"
cnf; ov '  - Secret_Box agy'; out="$(pick BOX_PICK_KIND=agy SPL_PRIVATE_CNF="$T/ov.yaml")"; rc=$?
bad "3d. an overlay item with a bad box id is FATAL, its text not printed"
ov '  - deb'; out="$(pick BOX_PICK_KIND=agy SPL_PRIVATE_CNF="$T/ov.yaml")"; rc=$?; bad "3e. an overlay item with no vendor is FATAL"
ov '  deb: agy'; out="$(pick BOX_PICK_KIND=agy SPL_PRIVATE_CNF="$T/ov.yaml")"; rc=$?; bad "3f. a section that is not a list is FATAL"

enq0() { env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" SPAWN_PLACE_CNF="$T/absent.yaml" "$@" bash -c '
    do_log() { echo "$*"; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-enqueue.func.sh"; spl_spawn_enqueue_vendor_deny_ok agy:hand-deb-x' 2>&1; }
out="$(enq0)"; rc=$?; [[ $rc == 0 && -z "$out" ]] && pass "3g. no cnf file and no overlay: nothing denied, nothing FATAL" || fail "3g. rc=$rc $out"
ov '  - deb agy'; out="$(enq0 SPL_PRIVATE_CNF="$T/ov.yaml")"; rc=$?
[[ $rc == 1 && "$out" == *"denied on box deb"* ]] && pass "3h. no cnf file: the overlay's deny still holds" || fail "3h. rc=$rc $out"

# 4. do_spl_spawn_enqueue
enq() {  # PLACEMENT [CNF]
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" SPAWN_PLACE_CNF="${2:-$T/cnf.yaml}" P="$1" bash -c '
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-enqueue.func.sh"
    spl_spawn_enqueue_vendor_deny_ok "$P"' 2>&1
}
cnf '{deb: [agy]}'
out="$(enq agy:hand-deb-c002-x)"; rc=$?
[[ $rc == 1 && $(wc -l <<<"$out") == 1 && "$out" == "FATAL SPAWN_PLACE=agy:hand-deb-c002-x refused: agy lanes are denied on box deb"* ]] &&
  pass "4a. agy pinned hand-deb- is refused with one FATAL line" || fail "4a. rc=$rc $out"
out="$(enq agy:debhand-c002-x)"; rc=$?; [[ $rc == 1 && "$out" == *"denied on box deb"* ]] && pass "4b. the <box>hand- form too" || fail "4b. rc=$rc $out"
c=0; for p in claude:hand-deb-c002-x agy:c002-x agy:hand-big-c002-x ""; do out="$(enq "$p")" && [[ -z "$out" ]] && c=$((c + 1)); done
[[ $c == 4 ]] && pass "4c. CONTROL claude pinned to deb, agy unpinned, agy pinned to big, no placement: all pass" || fail "4c. $c of 4 passed"
cnf '{deb: [agyy]}'; out="$(enq agy:hand-deb-c002-x)"; rc=$?
[[ $rc == 1 && "$out" == *"does not read"* ]] && pass "4d. a deny list that does not read refuses a pinned placement" || fail "4d. rc=$rc $out"

# 5. do_spl_spawn_place: the pin hold
cnf '{deb: [agy]}'
rows='[{"ask_id":"aaaaaaaa-0000-0000-0000-000000000001","state":"queued","_l":true,"placement":"agy:hand-deb-c002-x"},
       {"ask_id":"bbbbbbbb-0000-0000-0000-000000000002","state":"queued","_l":true,"placement":"claude:hand-deb-c002-y"},
       {"ask_id":"cccccccc-0000-0000-0000-000000000003","state":"queued","_l":true,"placement":"agy:c002-z"}]'
place() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" SPOOL_TEST=1 SPAWN_PLACE_CNF="$T/cnf.yaml" \
    SPAWN_PLACE_PICK_CMD="echo pick=hold" R="$rows" bash -c '
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    spool_asks_dir() { echo "$SPOOL_ROOT/asks"; }
    spl_spawn_place_seats() { echo "[]"; }
    mkdir -p "$SPOOL_ROOT/asks"
    spl_spawn_place_pin_hold "$R"' 2>"$T/place.err"
}
out="$(place)"
ids="$(jq -r '[.[].ask_id[0:8]] | join(" ")' <<<"$out" 2>/dev/null)"
[[ "$ids" == "bbbbbbbb cccccccc" ]] && pass "5a. the agy row pinned to deb is held out of the line; the claude pin and the unpinned agy row stay" || fail "5a. ids='$ids' out=$out err=$(cat "$T/place.err")"
w="$(grep '^aaaaaaaa' "$T/spool/asks/.place.wait" 2>/dev/null | cut -f3)"
[[ "$w" == "pinned to deb: REFUSED, never placed: agy lanes are denied on box deb"* ]] && pass "5b. its wait line says REFUSED, never placed" || fail "5b. '$w'"
cls="$(env PROJ_PATH="$PROJ_ROOT" APP_PATH="$REPO_ROOT" SPOOL_ROOT="$T/spool" W="$w" bash -c 'do_log() { :; }; source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"; spl_spawn_place_hold_class "$W"')"
[[ "$cls" == "vendor denied" ]] && pass "5c. the hold class is 'vendor denied'" || fail "5c. '$cls'"
cnf; rm -f "$T/spool/asks/.place.wait"; out="$(place)"
[[ "$(jq length <<<"$out")" == 3 ]] && pass "5d. CONTROL no deny list: no row held" || fail "5d. $out"

# 6. spawn-window.sh
cat >"$T/bin/remote" <<STUB
#!/usr/bin/env bash
echo "\$*" >> "$T/remote.calls"
echo "c-200@\$2 %9"
STUB
chmod +x "$T/bin/remote"
sw() {  # KIND BOX
  rm -f "$T/remote.calls"
  out="$(env -u TMUX -u TMUX_PANE -u SPOOL_AGENT_ID -u LANE_FLEET -u SPAWN_DRY_RUN SPOOL_ROOT="$T/spool" SPOOL_TEST=1 SPAWN_TEST_SANDBOX=1 \
    SPOOL_TMUX_SOCKET="$T/tmux.sock" SPOOL_DESK_BOX=here SPOOL_BOX_TAG="" SPAWN_MODEL_WATCH=0 \
    SPOOL_AGY_FALLBACK_CNF="$T/none.yaml" SPOOL_FIXED_ID_CNF="$T/none.yaml" SPAWN_VENDOR_DENY_CNF="$T/cnf.yaml" \
    SPAWN_PLACE_MAP_CMD="echo {}" SPAWN_REMOTE_CMD="$T/bin/remote" SPAWN_BOX_PICK=0 SPAWN_BOX="$2" \
    bash "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh" "$1" auto "$T" 2>&1)"; rc=$?
}
cnf '{deb: [agy]}'
sw agy deb
[[ $rc == 13 && "$out" == *"REFUSED auto (agy) on deb: agy lanes are denied on box deb"* && ! -e "$T/remote.calls" ]] &&
  pass "6a. spawn-window: agy with SPAWN_BOX=deb is REFUSED, exit 13, no remote call" || fail "6a. rc=$rc $out"
sw claude deb; [[ $rc == 0 && -e "$T/remote.calls" ]] && pass "6b. CONTROL claude with SPAWN_BOX=deb starts there" || fail "6b. rc=$rc $out"
sw agy big; [[ $rc == 0 && -e "$T/remote.calls" ]] && pass "6c. CONTROL agy with SPAWN_BOX=big starts there" || fail "6c. rc=$rc $out"
cnf '{here: [agy]}'; sw agy local
[[ $rc == 13 && "$out" == *"denied on box here"* ]] && pass "6d. a lane that would start here, on a box that denies it: exit 13" || fail "6d. rc=$rc $out"

# 7. the live cnf
c=0
for f in all.env.yaml dev.env.json prd.env.json; do
  [[ "$(yq -r '.env.box.vendor_deny | tag' "$REPO_ROOT/csi-spl-cnf/csi-spl/$f" 2>/dev/null)" == '!!map' ]] && c=$((c + 1))
done
[[ $c == 3 ]] && pass "7. all / dev / prd cnf carry env.box.vendor_deny (a map)" || fail "7. $c of 3 cnf files carry the map"

echo "spl-box-vendor-deny: $fails failure(s) of $n"
[[ "$fails" -eq 0 ]]
