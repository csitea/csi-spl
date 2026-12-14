#!/usr/bin/env bash
# SPL-7955: one tree, one owner. The spawner runs as the box user, the lane's
# CLI as the agent user; a lane tree made by the spawner was the box user's,
# and every edit, test and git index of the agent then wrote the other owner
# into it (a split box, 2026-12-14: 50 of 60 lane trees held two owners, "dubious
# ownership" in tests). _spawn_worktree now runs its git writes into the lane
# tree as SPOOL_AGENT_USER (sudo -n -H -u), with the -C dir as that one
# command's safe.directory; no hop when the two users are the same.
# A stub sudo records the hop and runs the command as this user, so the test
# needs no second OS user. The real two-user run: the commit body.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
AGENT=spl-agent-fixture
gc() { git -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
git init -q --bare "$T_TMP/origin.git"
git init -q "$T_TMP/repo" && gc -C "$T_TMP/repo" commit -q --allow-empty -m init
git -C "$T_TMP/repo" branch -M master
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
git -C "$T_TMP/repo" fetch -q origin 2>/dev/null

# The stub: logs its argv, refuses when SUDO_STUB_FAIL=1, else drops
# `-n -H -u <user> --` and runs the rest.
mkdir -p "$T_TMP/bin"
cat > "$T_TMP/bin/sudo" <<'EOF'
#!/usr/bin/env bash
echo "sudo $*" >> "$SUDO_STUB_LOG"
[ "${SUDO_STUB_FAIL:-0}" = 1 ] && { echo "sudo: a password is required" >&2; exit 1; }
while [ $# -gt 0 ]; do case "$1" in -n|-H) shift ;; -u) shift 2 ;; --) shift; break ;; *) break ;; esac; done
exec "$@"
EOF
chmod +x "$T_TMP/bin/sudo"
export SUDO_STUB_LOG="$T_TMP/sudo.log"

wt() {  # AGENT_USER TITLE [CORE] [SUDO_FAIL]
  : > "$SUDO_STUB_LOG"
  PATH="$T_TMP/bin:$PATH" SUDO_STUB_FAIL="${4:-0}" SPOOL_AGENT_USER="$1" SPAWN_DRY_RUN=0 bash -c '
    . "$1/../lib/spool-env.inc.sh"; . "$5"
    _sp_fail() { echo "SPFAIL: $*"; exit 1; }
    _SP_DIR="$1" WORKDIR="$2" TITLE="$3" SLUG="$4"
    _spawn_worktree
    echo "RESULT branch=${BRANCH} rundir=${RUNDIR}"' _ "$T_SCRIPTS" "$T_TMP/repo" "$2" lane "${3:-$T_SCRIPTS/spawn-core.inc.sh}" 2>&1
}
R="$T_TMP/repo"

# --- 1. agent user differs: the new lane tree is made as the agent user ----
out="$(wt "$AGENT" c-901)"
has "split: the lane tree is made" "RESULT branch=c-901-lane rundir=${T_TMP}/repo-wt/c-901" "$out"
has "split: worktree add hops to the agent user, the repo as its safe.directory" \
  "sudo -n -H -u ${AGENT} -- git -c safe.directory=${R} -C ${R} worktree add -b c-901-lane ${T_TMP}/repo-wt/c-901 origin/master" "$(cat "$SUDO_STUB_LOG")"
eq "split: ... it is a work tree" true "$(git -C "$T_TMP/repo-wt/c-901" rev-parse --is-inside-work-tree 2>&1)"

# --- 2. the same user: no hop at all -----------------------------------------
out="$(wt "$(id -un)" c-902)"
has "same user: the lane tree is made" "RESULT branch=c-902-lane" "$out"
eq "same user: sudo is never called" "" "$(cat "$SUDO_STUB_LOG")"

# --- 3. a reused tree moved to the new lane's branch: the switch hops too ----
git -C "$R" worktree add -q -b c-903-old-life "$T_TMP/repo-wt/c-903" origin/master 2>/dev/null
out="$(wt "$AGENT" c-903)"
has "reuse: the tree moves to the new branch" "RESULT branch=c-903-lane" "$out"
has "reuse: the switch hops to the agent user" \
  "sudo -n -H -u ${AGENT} -- git -c safe.directory=${T_TMP}/repo-wt/c-903 -C ${T_TMP}/repo-wt/c-903 switch -q -c c-903-lane origin/master" "$(cat "$SUDO_STUB_LOG")"

# --- 4. the hop fails: the spawn fails, no box-user tree is left -------------
out="$(wt "$AGENT" c-904 "" 1)"
has "hop refused: the spawn fails and names the user" "SPFAIL: git worktree add as ${AGENT} FAILED" "$out"
check "hop refused: no lane tree left behind" test ! -e "$T_TMP/repo-wt/c-904"

# --- 5. RED control: the pre-fix spawn-core makes the tree as the spawner ----
old_core="$T_TMP/spawn-core.old.inc.sh"
sed -e 's/_sp_tree_git "\$REPO" worktree add/git -C "$REPO" worktree add/' \
    -e 's/_sp_tree_git "\$WORKTREE_DIR" switch/git -C "$WORKTREE_DIR" switch/' \
  "$T_SCRIPTS/spawn-core.inc.sh" > "$old_core"
hasnt "control: the old copy never hops" '_sp_tree_git "$REPO"' "$(cat "$old_core")"
out="$(wt "$AGENT" c-905 "$old_core")"
has "control: the old code still makes the tree" "RESULT branch=c-905-lane" "$out"
eq "control: ... as the spawner (sudo never called)" "" "$(cat "$SUDO_STUB_LOG")"

t_done
