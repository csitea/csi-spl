#!/usr/bin/env bash
# SPL-7907: a WORKDIR in a git checkout that git REFUSES to read (e.g.
# "fatal: detected dubious ownership": the checkout's owner is not the user
# that runs git) fails the spawn. spawn-core read the refusal as "not a git
# checkout" and planned `worktree none`, so the lane started IN the shared
# checkout with no worktree and no branch (c-006, then c-022 on 2026-12-14,
# n=2 on one box). A plain dir (no .git at or above it) still runs in place.
#
# The refusal is git's own: GIT_TEST_ASSUME_DIFFERENT_OWNER=1 under an empty
# HOME and no system config (no safe.directory anywhere) makes real git print
# its dubious-ownership fatal for every repo; `refused` puts a git wrapper
# doing that first on PATH. No real box, no live spool, no tmux server.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
git init -q --bare "$T_TMP/origin.git"
git init -q -b master "$T_TMP/repo"
git -C "$T_TMP/repo" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
git -C "$T_TMP/repo" fetch -q origin 2>/dev/null
mkdir -p "$T_TMP/repo/sub" "$T_TMP/plain" "$T_TMP/bin" "$T_TMP/nohome"
REAL_GIT="$(command -v git)"
cat >"$T_TMP/bin/git" <<EOS
#!/usr/bin/env bash
export HOME="$T_TMP/nohome" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TEST_ASSUME_DIFFERENT_OWNER=1
exec "$REAL_GIT" "\$@"
EOS
chmod +x "$T_TMP/bin/git"
refused() { PATH="$T_TMP/bin:$PATH" "$@"; }

# _spawn_worktree on its own, dry: prints the plan, the ERROR, then the result.
wt() {  # WORKDIR
  SPAWN_DRY_RUN=1 bash -c '
    . "$1/../lib/spool-env.inc.sh"; . "$1/spawn-core.inc.sh"
    _SP_DIR="$1" WORKDIR="$2" TITLE=c-091 SLUG="git refused"
    _spawn_worktree
    echo "RESULT rc=0 repo=${REPO} rundir=${RUNDIR}"' _ "$T_SCRIPTS" "$1" 2>&1
}

# --- 0. the fixture: real git really refuses the repo under the wrapper -----
out="$(refused git -C "$T_TMP/repo" rev-parse --show-toplevel 2>&1)"
has "fixture: git itself says dubious ownership" "fatal: detected dubious ownership" "$out"

# --- 1. the checkout root, refused: the spawn fails, no `worktree none` ------
out="$(refused wt "$T_TMP/repo")"; rc=$?
check "refused root: the spawn fails (rc != 0)" test "$rc" -ne 0
has "refused root: one ERROR line" "ERROR: $T_TMP/repo is a git checkout" "$out"
has "refused root: ... carrying git's own message" "fatal: detected dubious ownership" "$(grep '^ERROR:' <<<"$out")"
has "refused root: ... and the safe.directory hint" "safe.directory" "$(grep '^ERROR:' <<<"$out")"
eq "refused root: exactly one ERROR line" 1 "$(grep -c '^ERROR:' <<<"$out")"
hasnt "refused root: never plans to run in the shared checkout" "PLAN worktree   none" "$out"
hasnt "refused root: never reaches the result" "RESULT" "$out"

# --- 2. a subdir of the refused checkout: the same --------------------------
out="$(refused wt "$T_TMP/repo/sub")"; rc=$?
check "refused subdir: the spawn fails (rc != 0)" test "$rc" -ne 0
has "refused subdir: the ERROR names the checkout holding the .git" "($T_TMP/repo)" "$(grep '^ERROR:' <<<"$out")"
hasnt "refused subdir: never plans worktree none" "PLAN worktree   none" "$out"

# --- 3. CONTROL: a plain dir keeps today's behaviour, even under the wrapper -
out="$(refused wt "$T_TMP/plain")"; rc=$?
eq "plain dir: rc 0" 0 "$rc"
has "plain dir: the session runs in it" "PLAN worktree   none: $T_TMP/plain is not a git checkout with an origin" "$out"
hasnt "plain dir: no ERROR" "ERROR:" "$out"

# --- 4. CONTROL: the same checkout git reads plans its own worktree ---------
out="$(wt "$T_TMP/repo")"; rc=$?
eq "readable repo: rc 0" 0 "$rc"
has "readable repo: a worktree of its own" "PLAN worktree   add $T_TMP/repo-wt/c-091 -b c-091-git-refused origin/master" "$out"

# --- 5. the library verdicts --------------------------------------------------
lib() { bash -c '. "$1/../lib/git-refused.inc.sh"; spool_git_refused "$2"' _ "$T_SCRIPTS" "$1"; }
refused lib "$T_TMP/repo" >/dev/null; eq "lib: refused repo -> rc 3" 3 "$?"
lib "$T_TMP/repo" >/dev/null; eq "lib: readable repo -> rc 0" 0 "$?"
refused lib "$T_TMP/plain" >/dev/null; eq "lib: plain dir -> rc 0" 0 "$?"
eq "lib: plain dir prints nothing" "" "$(refused lib "$T_TMP/plain")"

# --- 6. spawn-window: refused BEFORE an id is claimed or a window is made ----
# Live (no SPAWN_DRY_RUN), with no tmux server at all: the refusal comes
# first, so no claim, no window and no registry row. The placer turns any
# exit but 0/10/13/16 into "SPAWN QUEUE: the launch ... failed" and retries.
echo brief >"$T_TMP/brief.md"
ids() { (cd "$SPOOL_ROOT" && find . -path ./dispatch -prune -o -print | sort); }
before="$(ids)"
out="$(refused env SPOOL_BIN=/opt/x/spool SPAWN_ASK_CLAIM=0 timeout 60 bash "$T_SCRIPTS/spawn-window.sh" claude auto "$T_TMP/repo" "$T_TMP/brief.md" git-refused 2>&1)"; rc=$?
eq "spawn-window: exit 18" 18 "$rc"
has "spawn-window: one REFUSED line with git's message" "spawn-window: REFUSED a new claude lane: $T_TMP/repo is a git checkout" "$out"
has "spawn-window: ... git's own words" "fatal: detected dubious ownership" "$out"
has "spawn-window: ... nothing was spawned" "nothing was claimed or spawned" "$out"
eq "spawn-window: the spool root holds no new id dir and no registry row (dispatch/ holds the tries journal)" "$before" "$(ids)"
check "spawn-window: no worktree made" test ! -e "$T_TMP/repo-wt"

t_done
