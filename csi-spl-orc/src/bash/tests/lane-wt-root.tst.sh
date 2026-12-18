#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8353, a box's lane worktree root from the cnf
# (env.box.lane_wt_root_by_box; spl_wt_root_cnf / spl_wt_roots in
# csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh). A NEW lane goes under
# the box's root (the spawn plan: spawn-agents/tests/test-spawn-wt-root.sh);
# the lanes already at <main>-wt stay there, so every reader looks under both:
#   1. spl_wt_root_cnf: the row of this box by its tag box-<8 hex> or its name,
#      tokens expanded for the main checkout; no row, another section's key,
#      a relative value (WARN) -> nothing.
#   2. spl_run_paths: SPL_WT_ROOT = the cnf root, SPL_WT_ROOTS = it and
#      <main>-wt; an env SPL_WT_ROOT is the ONLY root, an inherited
#      SPL_WT_ROOTS that does not start with it is dropped.
#   3. lane-map: spl_lane_local_rows lists the lanes of both roots;
#      spl_lane_wt_dir finds a lane under the cnf root.
#   4. workdir-sweep.sh (do_sweep_workdirs) orphans: a colon-separated
#      WORKDIR_SWEEP_WT_ROOT lists the untabled lanes of both roots.
#   5. wt-dead-sweep.sh with no WT_ROOT judges the lanes of both roots.
# Fixture main checkout <base>/opt/acme/acme-app; its row
# ${SPL_VAR_APP_DIR}-wt is <base>/var/acme/acme-app-wt.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
LIB="$PROJ_ROOT/lib/bash/funcs/spl-run-paths.func.sh"
gq() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master -c advice.detachedHead=false "$@" >/dev/null 2>&1; }

B="$T/b"; M="$B/opt/acme/acme-app"; LEG="$M-wt"; NEW="$B/var/acme/acme-app-wt"
gq init --bare "$T/origin.git"; gq clone "$T/origin.git" "$M"
gq -C "$M" commit --allow-empty -m base; gq -C "$M" push origin HEAD:master; gq -C "$M" fetch origin
mkdir -p "$M/csi-spl-cnf/csi-spl"
tag="box-$(printf '%s' tb-box | sha256sum | cut -c1-8)"
CNF="$M/csi-spl-cnf/csi-spl/all.env.yaml"
cnf() {  # KEY VALUE
  printf 'env:\n  box:\n    spool_root: /x\n    lane_wt_root_by_box:\n      %s: %s # a box\n      other-box: /elsewhere\n  prepush:\n    lane_wt_root_by_box:\n      tb-box: /wrong-section\n' "$1" "$2" >"$CNF"
}
q() { env -u SPL_WT_ROOT -u SPL_WT_ROOTS -u SPL_ORG_DIR -u SPL_VAR_APP_DIR -u SPL_VAR_ORG_DIR -u SPL_DESK_DIR -u APP_PATH -u PROJ_PATH \
  SPOOL_DESK_BOX=tb-box "$@" bash -c 'source "$0"; eval "$1"' "$LIB" "${Q:?}" 2>&1; }

# ---- 1. spl_wt_root_cnf ------------------------------------------------------
cnf "$tag" '${SPL_VAR_APP_DIR}-wt'
out="$(Q='spl_wt_root_cnf "'"$M"'"' q)"
[[ "$out" == "$NEW" ]] && pass "1. the box's row by its tag $tag: $NEW" || fail "1. by tag: '$out'"
cnf tb-box "'\${SPL_ORG_DIR}/lanes'"
out="$(Q='spl_wt_root_cnf "'"$M"'"' q)"
[[ "$out" == "$B/opt/acme/lanes" ]] && pass "1. the box's row by its name, quoted, \${SPL_ORG_DIR} expanded" || fail "1. by name: '$out'"
out="$(Q='spl_wt_root_cnf "'"$M"'"' q SPOOL_DESK_BOX=third-box)"
[[ -z "$out" ]] && pass "1. a box with no row: nothing (the prepush section's key is not read)" || fail "1. no row: '$out'"
cnf "$tag" 'rel/wt'
out="$(Q='spl_wt_root_cnf "'"$M"'" 2>/dev/null; echo "[$?]"' q)"
warn="$(Q='spl_wt_root_cnf "'"$M"'" 2>&1 >/dev/null' q)"
[[ "$out" == "[0]" && "$warn" == "WARN cnf env.box.lane_wt_root_by_box"*"rel/wt"* ]] && pass "1. a relative value: nothing, rc 0, a WARN naming it" || fail "1. relative: '$out' '$warn'"
rm -f "$CNF"
out="$(Q='spl_wt_root_cnf "'"$M"'"; echo "[$?]"' q)"
[[ "$out" == "[0]" ]] && pass "1. no cnf file: nothing" || fail "1. no file: '$out'"
cnf "$tag" '${SPL_VAR_APP_DIR}-wt'

# ---- 2. spl_run_paths ----------------------------------------------------------
out="$(Q='spl_run_paths && echo "$SPL_WT_ROOT|$SPL_WT_ROOTS"; spl_wt_roots "'"$M"'" | paste -sd,' q APP_PATH="$M")"
[[ "$out" == "$NEW|$NEW:$LEG"$'\n'"$NEW,$LEG" ]] && pass "2. SPL_WT_ROOT is the cnf root, SPL_WT_ROOTS and spl_wt_roots add <main>-wt" || fail "2. derived: '$out'"
out="$(Q='spl_run_paths && echo "$SPL_WT_ROOT|$SPL_WT_ROOTS"' q APP_PATH="$M" SPOOL_DESK_BOX=third-box)"
[[ "$out" == "$LEG|$LEG" ]] && pass "2. a box with no row: one root, <main>-wt, as before" || fail "2. no row: '$out'"
out="$(Q='spl_run_paths && echo "$SPL_WT_ROOT|$SPL_WT_ROOTS"' q APP_PATH="$M" SPL_WT_ROOT=/x/wt SPL_WT_ROOTS=/a:/b)"
[[ "$out" == "/x/wt|/x/wt" ]] && pass "2. an env SPL_WT_ROOT is the only root; an inherited SPL_WT_ROOTS of another tree is dropped" || fail "2. env: '$out'"

# ---- 3. lane-map ------------------------------------------------------------------
gq -C "$M" worktree add -b c-911-x "$LEG/c-911" origin/master
gq -C "$M" worktree add -b c-912-x "$NEW/c-912" origin/master
gq -C "$M" worktree add -b side "$B/opt/acme/side" origin/master
lm() { env -u SPL_WT_ROOT -u SPL_WT_ROOTS SPOOL_DESK_BOX=tb-box LANE_REPO_DIRS="$M" LANE_BOX=tb bash -c '
  set -uo pipefail; do_log() { echo "$*"; }
  source "$0"; eval "$1"' "$PROJ_ROOT/src/bash/run/spl-lane-map.func.sh" "$1" 2>&1; }
out="$(lm 'spl_lane_local_rows | jq -r "[.[] | .agent_id + \"/\" + .branch] | sort | join(\",\")"')"
[[ "$out" == "c-911/c-911-x,c-912/c-912-x" ]] && pass "3. the local lane rows hold the lanes of both roots (and no other worktree)" || fail "3. rows: '$out'"
out="$(lm 'spl_lane_wt_dir c-912 acme-app')"
[[ "$out" == "$NEW/c-912" ]] && pass "3. spl_lane_wt_dir finds a lane under the cnf root" || fail "3. wt dir new: '$out'"
out="$(lm 'spl_lane_wt_dir c-911 acme-app')"
[[ "$out" == "$LEG/c-911" ]] && pass "3. ... and one under <main>-wt" || fail "3. wt dir old: '$out'"

# ---- 4. workdir-sweep orphans -----------------------------------------------------
SWEEP="$APP_ROOT/csi-spl-utl/src/bash/scripts/workdir-sweep.sh"
mkdir -p "$T/spool/agents" "$T/tmp" "$T/vartmp"; : >"$T/windows"
out="$(env WORKDIR_TABLE="$T/spool/workdirs.tsv" WORKDIR_SWEEP_SUDO=0 WORKDIR_SWEEP_TMP="$T/tmp" WORKDIR_SWEEP_VARTMP_ROOT="$T/vartmp" \
  WORKDIR_SWEEP_FREE_PCT=50 WORKDIR_SWEEP_ORPHANS=1 WORKDIR_SWEEP_WINDOWS="$T/windows" WORKDIR_SWEEP_WT_ROOT="$NEW:$LEG" \
  bash "$SWEEP" 2>&1)"
grep -q "INFO orphans: root=$NEW untabled=1 " <<<"$out" && grep -q "INFO orphans: root=$LEG untabled=1 " <<<"$out" \
  && grep -q "orphan-worktree $NEW/c-912 " <<<"$out" && grep -q "orphan-worktree $LEG/c-911 " <<<"$out" && grep -q "orphans=2" <<<"$out" \
  && pass "4. the disk sweep's orphan scan reads both roots of a colon-separated WORKDIR_SWEEP_WT_ROOT" || fail "4. sweep ($out)"

# ---- 5. wt-dead-sweep, no WT_ROOT --------------------------------------------------
out="$(env -u WT_ROOT -u SPL_WT_ROOT -u SPL_WT_ROOTS SPOOL_DESK_BOX=tb-box WT_REPO="$M" WT_SWEEP_AGE_H=1 SPOOL_ROOT="$T/spool" DRY_RUN=1 \
  bash "$PROJ_ROOT/src/bash/scripts/wt-dead-sweep.sh" 2>&1)"
grep -q "START repo=$M root=$(readlink -f "$NEW"):$(readlink -f "$LEG") " <<<"$out" \
  && grep -qE "(PLAN|KEEP)[^ ]* .*$NEW/c-912" <<<"$out" && grep -qE "(PLAN|KEEP)[^ ]* .*$LEG/c-911" <<<"$out" \
  && ! grep -q "$B/opt/acme/side" <<<"$out" \
  && pass "5. wt-dead-sweep's default roots are the cnf root and <main>-wt: it judges the lanes of both" || fail "5. dead sweep ($out)"

echo "lane-wt-root.tst.sh: $fails failure(s)"
exit "$((fails > 0))"
