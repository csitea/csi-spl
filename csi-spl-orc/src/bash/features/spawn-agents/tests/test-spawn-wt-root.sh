#!/usr/bin/env bash
# SPL-8353: a box's cnf row env.box.lane_wt_root_by_box puts a NEW lane's
# worktree under that root (spl_wt_root_cnf), while a lane already at
# <repo>-wt/<ID> is reused where it is, and a box with no row keeps
# <repo>-wt/<ID>. Fixture repo <base>/opt/acme/acme-app; its row
# ${SPL_VAR_APP_DIR}-wt is <base>/var/acme/acme-app-wt.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
export SPAWN_DRY_RUN=1 SPOOL_BIN=/opt/x/spool
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "" }\n      by_kind: {}\n' > "$T_TMP/model-empty.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model-empty.yaml"
echo brief > "$T_TMP/brief.md"
gq() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master "$@" >/dev/null 2>&1; }

B="$T_TMP/b"; R="$B/opt/acme/acme-app"; LEG="$R-wt"; NEW="$B/var/acme/acme-app-wt"
gq init --bare "$T_TMP/origin.git"; gq clone "$T_TMP/origin.git" "$R"
gq -C "$R" commit --allow-empty -m init; gq -C "$R" push origin HEAD:master; gq -C "$R" fetch origin
gq -C "$R" remote set-head origin master
mkdir -p "$R/csi-spl-cnf/csi-spl"
tag="box-$(printf '%s' tb-box | sha256sum | cut -c1-8)"
cat > "$R/csi-spl-cnf/csi-spl/all.env.yaml" <<Y
env:
  box:
    spool_root: /x
    lane_wt_root_by_box:
      ${tag}: \${SPL_VAR_APP_DIR}-wt # the fixture box, by its tag
Y
spawn() {  # BOX ID SLUG
  SPOOL_DESK_BOX="$1" SPAWN_PLAN_DIR="$T_TMP/plan-$2" SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>' \
    bash "$T_SCRIPTS/spawn-claude.sh" "$2" "$R" "$T_TMP/brief.md" "$3" 2>&1
}

# 1. a new lane on the box with the row: under the cnf root
mkdir -p "$T_TMP/plan-c-901"
out="$(spawn tb-box c-901 fix)"
has "1. a new lane's worktree is planned under the box's cnf root" "PLAN worktree   add ${NEW}/c-901 -b c-901-fix origin/master" "$out"
hasnt "1. ... not beside the repo" "PLAN worktree   add ${LEG}/c-901" "$out"
check "1. the dry run made neither root" test ! -e "$NEW" -a ! -e "$LEG"
has "1. the seed names the new worktree" "Worktree ${NEW}/c-901, branch c-901-fix" "$(cat "$T_TMP/plan-c-901/prompt.txt")"

# 2. a lane already at <repo>-wt/<ID>: reused there, never moved
gq -C "$R" worktree add -b c-902-old "$LEG/c-902" origin/master
mkdir -p "$T_TMP/plan-c-902"
out="$(spawn tb-box c-902 again)"
has "2. an existing <repo>-wt/<ID> is reused in place" "PLAN worktree   reuse ${LEG}/c-902" "$out"
hasnt "2. ... and no worktree is planned under the new root" "${NEW}/c-902" "$out"

# 3. a box with no row: <repo>-wt/<ID>, as before
mkdir -p "$T_TMP/plan-c-903"
out="$(spawn other-box c-903 fix)"
has "3. a box with no row keeps <repo>-wt/<ID>" "PLAN worktree   add ${LEG}/c-903 -b c-903-fix origin/master" "$out"

# 4. a value that is not an absolute path once expanded: WARN, <repo>-wt/<ID>
sed -i "s|: \${SPL_VAR_APP_DIR}-wt|: rel/wt|" "$R/csi-spl-cnf/csi-spl/all.env.yaml"
mkdir -p "$T_TMP/plan-c-904"
out="$(spawn tb-box c-904 fix)"
has "4. a relative root is refused with a WARN" "WARN cnf env.box.lane_wt_root_by_box for this box is not an absolute path" "$out"
has "4. ... and the lane goes to <repo>-wt/<ID>" "PLAN worktree   add ${LEG}/c-904 -b c-904-fix origin/master" "$out"

t_done
