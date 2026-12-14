#!/usr/bin/env bash
# SPL-7927: the stale check never moves a lane's own worktree aside because
# the OTHER of the box's two users owns it. The launcher runs as the box user;
# c-006's worktree was the agent user's, git said "detected dubious ownership",
# and the spawner read that as "not a git work tree" and moved a live lane's
# work to c-006.stale-<UTC> (2026-12-13T22:29Z). Now it asks git as the other
# user too, and a dir that holds a .git is never moved: kept, or refused.
#
# Two users without root: the git on PATH makes REAL git refuse the dirs
# listed in $OWNED (GIT_TEST_ASSUME_DIFFERENT_OWNER=1, no safe.directory)
# unless the sudo stub on PATH ran it "as" the agent user. SUDO_MODE=deny is a
# box whose sudo refuses. No real sudo, no live spool, no tmux server.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
id() { git -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
git init -q --bare "$T_TMP/origin.git"
git init -q -b master "$T_TMP/repo" && id -C "$T_TMP/repo" commit -q --allow-empty -m init
git -C "$T_TMP/repo" remote add origin "$T_TMP/origin.git"
git -C "$T_TMP/repo" push -q origin master 2>/dev/null
git -C "$T_TMP/repo" fetch -q origin 2>/dev/null
mkdir -p "$T_TMP/bin" "$T_TMP/nohome"
OWNED="$T_TMP/agent-owned"; SUDO_LOG="$T_TMP/sudo.log"; : >"$OWNED"; : >"$SUDO_LOG"
REAL_GIT="$(command -v git)"
cat >"$T_TMP/bin/git" <<EOS2
#!/usr/bin/env bash
if [ "\${T_AS:-}" != agentx ] && [ "\${1:-}" = -C ] && grep -qxF "\$2" "$OWNED"; then
  export HOME="$T_TMP/nohome" GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_TEST_ASSUME_DIFFERENT_OWNER=1
fi
exec "$REAL_GIT" "\$@"
EOS2
cat >"$T_TMP/bin/sudo" <<EOS2
#!/usr/bin/env bash
echo "\$*" >>"$SUDO_LOG"
[ "\${SUDO_MODE:-}" != deny ] || { echo "sudo: a password is required" >&2; exit 1; }
[ "\${SUDO_MODE:-}" != warn ] || echo "sudo: unable to resolve host" >&2
while :; do case "\${1:-}" in -n|-H) shift ;; -u) export T_AS="\$2"; shift 2 ;; *) break ;; esac; done
exec "\$@"
EOS2
chmod +x "$T_TMP/bin/git" "$T_TMP/bin/sudo"

# _spawn_worktree as the launcher calls it, with a separate agent user. A live
# _sp_fail execs a shell on the pane: stdin is closed, so it ends at once.
wt() {  # DRY TITLE SLUG [REUSE_ID]
  PATH="$T_TMP/bin:$PATH" SPOOL_AGENT_USER=agentx SPAWN_DRY_RUN="$1" SPAWN_REUSE_ID="${4:-0}" bash -c '
    . "$1/../lib/spool-env.inc.sh"; . "$1/spawn-core.inc.sh"
    _SP_DIR="$1" WORKDIR="$2" TITLE="$3" SLUG="$4"
    _spawn_worktree
    echo "RESULT branch=${BRANCH} rundir=${RUNDIR}"' _ "$T_SCRIPTS" "$T_TMP/repo" "$2" "$3" 2>&1 </dev/null
}
lane() {  # TITLE BRANCH: an agent-owned lane worktree; sets W
  W="$T_TMP/repo-wt/$1"
  git -C "$T_TMP/repo" worktree add -q -b "$2" "$W" origin/master 2>/dev/null
  echo "$W" >>"$OWNED"
}
aside() { ls -d "$1".stale-* 2>/dev/null; }
head_of() { git -C "$1" rev-parse --abbrev-ref HEAD 2>/dev/null; }

# --- 0. the fixture: real git refuses the box user, not the agent user ------
lane c-401 c-401-fix-x
has "fixture: git refuses the box user" "detected dubious ownership" "$(PATH="$T_TMP/bin:$PATH" git -C "$W" rev-parse HEAD 2>&1)"
eq "fixture: git reads it as the agent user" true "$(PATH="$T_TMP/bin:$PATH" sudo -n -u agentx git -C "$W" rev-parse --is-inside-work-tree 2>&1)"

# --- 1. agent-owned, on the lane's branch: kept ------------------------------
out="$(wt 1 c-401 "fix x")"
has "own branch dry: the plan reuses it" "PLAN worktree   reuse ${W} (branch c-401-fix-x)" "$out"
hasnt "own branch dry: ... never stale" "stale ${W}" "$out"
out="$(wt 0 c-401 "fix x")"
has "own branch live: the lane gets it" "RESULT branch=c-401-fix-x rundir=${W}" "$out"
eq "own branch live: nothing moved aside" "" "$(aside "$W")"
eq "own branch live: ... still the same worktree" c-401-fix-x "$(head_of "$W")"

# --- 2. c-006's case: a rotation, agent-owned, unpushed commit + dirty tree --
lane c-402 c-402-brief
echo a >"$W/f.txt"; git -C "$W" add f.txt; id -C "$W" commit -q -m "lane work, not pushed"
tip="$(git -C "$W" rev-parse HEAD)"; echo b >"$W/f.txt"
out="$(wt 0 c-402 rotate 1)"
has "rotation: the lane stays on its branch" "RESULT branch=c-402-brief rundir=${W}" "$out"
eq "rotation: nothing moved aside" "" "$(aside "$W")"
eq "rotation: ... at its commit" "$tip" "$(git -C "$W" rev-parse HEAD 2>/dev/null)"
eq "rotation: ... with its edit" b "$(cat "$W/f.txt" 2>/dev/null)"

# --- 3. a NEW lane on an agent-owned dir with a dirty tree: not switched -----
lane c-403 c-403-old
echo a >"$W/f.txt"; git -C "$W" add f.txt
out="$(wt 0 c-403 "new lane")"
has "dirty: the WARN is raised through the agent user's git" "WARN: ${W} has tracked changes on c-403-old" "$out"
eq "dirty: the branch is kept" c-403-old "$(head_of "$W")"

# --- 4. ... and a clean one moves to the new lane's branch, in place ---------
lane c-404 c-404-old
out="$(wt 0 c-404 "new lane")"
has "clean: the new lane's branch" "RESULT branch=c-404-new-lane rundir=${W}" "$out"
eq "clean: ... the worktree is on it" c-404-new-lane "$(head_of "$W")"
eq "clean: nothing moved aside" "" "$(aside "$W")"

# --- 4b. a warning beside sudo's answer is not a refusal ---------------------
lane c-408 c-408-fix-x
out="$(SUDO_MODE=warn wt 0 c-408 "fix x")"
has "sudo warning: the lane still gets its worktree" "RESULT branch=c-408-fix-x rundir=${W}" "$out"

# --- 5. neither user can read it: refused loudly, never moved ---------------
lane c-405 c-405-brief
echo a >"$W/f.txt"; git -C "$W" add f.txt; id -C "$W" commit -q -m "lane work, not pushed"
tip="$(git -C "$W" rev-parse HEAD)"
for dry in 1 0; do
  out="$(SUDO_MODE=deny wt "$dry" c-405 rotate 1)"
  err="$(grep '^ERROR:' <<<"$out")"
  has "unreadable (dry=$dry): an ERROR names the dir" "ERROR: ${W} holds a .git" "$err"
  has "unreadable (dry=$dry): ... with git's own words" "detected dubious ownership" "$err"
  has "unreadable (dry=$dry): ... and why the other user could not" "a password is required" "$err"
  hasnt "unreadable (dry=$dry): the spawn does not go on" "RESULT" "$out"
  eq "unreadable (dry=$dry): nothing moved aside" "" "$(aside "$W")"
done
eq "unreadable: the unpushed commit is still there" "$tip" "$(git -C "$W" rev-parse HEAD 2>/dev/null)"

# --- 6. a .git that points nowhere: its files may be work, so refused --------
B="$T_TMP/repo-wt/c-406"
mkdir -p "$B"; echo "gitdir: $T_TMP/gone" >"$B/.git"; echo work >"$B/f.txt"
out="$(wt 0 c-406 "new lane")"
has "broken .git: an ERROR names the dir" "ERROR: ${B} holds a .git" "$out"
eq "broken .git: nothing moved aside" "" "$(aside "$B")"
eq "broken .git: its file is untouched" work "$(cat "$B/f.txt" 2>/dev/null)"

# --- 7. CONTROL: a truly stale dir (no .git) still moves aside ---------------
S="$T_TMP/repo-wt/c-407"
mkdir -p "$S/.claude"; echo transcript >"$S/.claude/marker"
out="$(wt 0 c-407 "new lane")"
has "stale: a fresh worktree on the lane's branch" "RESULT branch=c-407-new-lane rundir=${S}" "$out"
eq "stale: ... made in its place" c-407-new-lane "$(head_of "$S")"
eq "stale: exactly one dir moved aside" 1 "$(aside "$S" | grep -c .)"
eq "stale: ... with its transcript" transcript "$(cat "$(aside "$S")/.claude/marker" 2>/dev/null)"

t_done
