#!/usr/bin/env bash
# Purpose: home-review-scratch-sweep.sh on a throwaway home in a mktemp dir (a
# bare origin, a main clone, real git, no network), the lane map a fixture:
#   - the refusals: a bad DRY_RUN, a bad HOME_SCRATCH_AGE_H, a repo that is
#     no checkout, an origin ls-remote cannot read
#   - planned: a clone on an origin review branch (on-origin), a clone whose
#     one unpushed commit has a patch-id twin on origin's master
#     (patch-equal:1), a clone of the main repo whose copied branch and tag
#     hold a commit only the main repo has, a linked worktree of the main repo, a Go cache with a
#     read-only dir, a clone under the second root (~/tmp); a dir with no git
#     repo only with HOME_SCRATCH_NOGIT=1
#   - KEEP: unpushed, dirty (an untracked file), stash, locked, in-use (a
#     process cwd), live-owner (an id in the name is a live lane, or a
#     registry.tsv row, written g502 or c-501), recent (a fresh .git/index
#     alone is no activity), no-git; owner-unknown
#     for all when the hub did not answer; a name that is no scratch: no line
#   - the dry run removes nothing and leaves every mtime old; DRY_RUN=0
#     removes the planned dirs (the worktree through git worktree remove)
#     and keeps every kept one
#   - red controls: with each keep check cut from a copy of the script, the
#     dir it guarded is planned
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../scripts/home-review-scratch-sweep.sh"
T="$(mktemp -d)"
trap 'kill "${hp:-}" 2>/dev/null; chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
fails=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }
bash -n "$SCRIPT" || { echo "FAIL bash -n"; exit 1; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
q() { git -C "$@" >/dev/null 2>&1; }
commit() { echo "$3" >"$1/$2"; q "$1" add "$2"; q "$1" commit -m "$2 $3"; }
clone() { git clone -q "$T/origin.git" "$1" 2>/dev/null; [[ -n "${2:-}" ]] && q "$1" switch "$2"; return 0; }

git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/main" 2>/dev/null
M="$T/main" H="$T/home"; mkdir -p "$H/tmp" "$H/scratch"
commit "$M" base 1; q "$M" push origin master
q "$M" switch -c review/a; commit "$M" ra 1; q "$M" push origin review/a; q "$M" switch master; q "$M" fetch origin

clone "$H/rv-c100" review/a
clone "$H/rev-patch"; commit "$H/rev-patch" pp 1
commit "$M" other 1; q "$M" fetch "$H/rev-patch" HEAD; q "$M" cherry-pick FETCH_HEAD; q "$M" push origin master; q "$M" fetch origin
q "$M" worktree add --detach "$H/review-wt" origin/review/a
mkdir -p "$H/g-600-gocache/mod/x@v1"; echo c >"$H/g-600-gocache/mod/x@v1/f"; chmod 555 "$H/g-600-gocache/mod/x@v1"
clone "$H/tmp/g-700-review" review/a
clone "$H/scratch/rv-s1" review/a
clone "$H/rv-unpushed"; commit "$H/rv-unpushed" pu 1
clone "$H/rv-dirty"; echo x >"$H/rv-dirty/untracked"
clone "$H/rv-stash"; echo y >>"$H/rv-stash/base"; q "$H/rv-stash" stash
q "$M" worktree add --detach "$H/rv-locked" origin/review/a; q "$M" worktree lock "$H/rv-locked"
clone "$H/c-501-review" review/a
clone "$H/g502-rev" review/a
clone "$H/rv-held" review/a
clone "$H/rv-recent" review/a
mkdir -p "$H/rv-nogit"; echo log >"$H/rv-nogit/run.log"
clone "$H/go" review/a
q "$M" switch -c lane-x; commit "$M" lx 1; q "$M" tag t-local; q "$M" switch master
git clone -q "$M" "$H/rv-from-main" 2>/dev/null
find "$H" -exec touch -h -d '3 days ago' {} +
touch "$H/rv-recent/base" "$H/rv-c100/.git/index" "$H/rv-c100/.git"
mkdir -p "$T/spool"; printf 'g-502\tgrok\t%%9\t/x\t20261001T000000Z\n' >"$T/spool/registry.tsv"
echo '{"hub":"ok","lanes":[{"agent_id":"c-501","state":"live"},{"agent_id":"c-100","state":"done"}]}' >"$T/lanes.json"
echo '{"hub":"down","lanes":[]}' >"$T/lanes-down.json"
(cd "$H/rv-held" && exec sleep 300) & hp=$!
sleep 0.3

run() { env HOME_SCRATCH_SUDO=0 HOME_SCRATCH_REPO="$M" HOME_SCRATCH_ROOTS="$H $H/tmp $H/scratch" HOME_SCRATCH_LANES="${LANES:-$T/lanes.json}" \
  SPOOL_ROOT="$T/spool" "$@" bash "${S:-$SCRIPT}" >"$T/out" 2>&1; }
has() { grep -qE -- "$1" "$T/out"; }

run DRY_RUN=2; [[ $? == 2 ]] && has REFUSE && pass "1. a bad DRY_RUN is refused" || fail "1. DRY_RUN=2 ($(cat "$T/out"))"
run HOME_SCRATCH_AGE_H=0; [[ $? == 2 ]] && has REFUSE && pass "1. a bad HOME_SCRATCH_AGE_H is refused" || fail "1. AGE_H=0 ($(cat "$T/out"))"
mkdir -p "$T/nogit"; run HOME_SCRATCH_REPO="$T/nogit"
[[ $? == 2 ]] && has REFUSE && pass "1. a repo that is no checkout is refused" || fail "1. no checkout ($(cat "$T/out"))"
git clone -q "$T/origin.git" "$T/broken" 2>/dev/null; q "$T/broken" remote set-url origin "$T/nope.git"
run HOME_SCRATCH_REPO="$T/broken"
[[ $? == 2 ]] && has "REFUSE cannot read origin's branches" && pass "1. an origin that cannot be read is refused" || fail "1. ls-remote ($(cat "$T/out"))"

run; rc=$?
[[ $rc == 0 ]] && pass "2. dry run exits 0" || fail "2. dry run rc=$rc ($(tail -3 "$T/out"))"
for e in "rv-from-main kind=git:1 proof=on-origin" "rv-c100 kind=git:1 proof=on-origin" "rev-patch kind=git:1 proof=patch-equal:1" "review-wt kind=git:1 proof=on-origin" \
  "g-600-gocache kind=cache proof=-" "tmp/g-700-review kind=git:1 proof=on-origin" "scratch/rv-s1 kind=git:1 proof=on-origin"; do
  has "PLAN remove [0-9]+MB $H/$e$" && pass "2. planned: $e" || fail "2. $e ($(grep "${e%% *}" "$T/out"))"
done
for e in "unpushed [0-9a-f]{12} [0-9]+MB $H/rv-unpushed" "dirty [0-9]+MB $H/rv-dirty" "stash [0-9]+MB $H/rv-stash" \
  "locked [0-9]+MB $H/rv-locked" "in-use [0-9]+MB $H/rv-held" "live-owner c-501 [0-9]+MB $H/c-501-review" \
  "live-owner g-502 [0-9]+MB $H/g502-rev" "recent [0-9]+MB $H/rv-recent" "no-git [0-9]+MB $H/rv-nogit"; do
  has "KEEP $e$" && pass "3. KEEP ${e%% *}" || fail "3. KEEP $e ($(grep "${e##* }" "$T/out"))"
done
grep -v ' START ' "$T/out" | grep -E " $H/scratch( |$)" >/dev/null && fail "3. a root (~/scratch) got a line of its own" || pass "3. a root (~/scratch) is scanned, never a candidate itself"
has " $H/go( |$)" && fail "3. a dir whose name is no scratch got a line" || pass "3. a dir whose name is no scratch gets no line"
has "DONE would-remove=7 " && pass "2. the dry run counts 7" || fail "2. count ($(tail -1 "$T/out"))"
[[ -d "$H/rv-c100" && -d "$H/review-wt" ]] && pass "2. the dry run removed nothing" || fail "2. the dry run removed something"
run; has "KEEP recent [0-9]+MB $H/rv-c100$" && fail "2. the dry run left a fresh mtime in rv-c100" || pass "2. a second dry run still plans rv-c100 (no mtime left behind)"

run HOME_SCRATCH_NOGIT=1
has "PLAN remove [0-9]+MB $H/rv-nogit kind=nogit proof=-$" && pass "4. HOME_SCRATCH_NOGIT=1 plans a dir with no git repo" || fail "4. nogit ($(grep rv-nogit "$T/out"))"
LANES="$T/lanes-down.json" run
has "DONE would-remove=0 " && has "KEEP owner-unknown [0-9]+MB $H/rv-c100$" && pass "4. hub silent: every dir is kept (owner-unknown)" || fail "4. hub down ($(grep -E 'rv-c100|DONE' "$T/out"))"

# control <label> <sed -E script> <dir> [ERE]: with that check cut from a
# copy of the script, the guarded dir is planned (or shows the ERE)
control() {
  local want="${4:-PLAN remove [0-9]+MB $H/$3 }"
  sed -E "$2" "$SCRIPT" >"$T/ctl.sh"
  if cmp -s "$SCRIPT" "$T/ctl.sh"; then fail "5. control $1: pattern matched nothing"; return; fi
  S="$T/ctl.sh" run
  has "$want" && pass "5. control: without the $1 check, $3: $want" || fail "5. control $1 ($(grep "$3" "$T/out"))"
}
control unpushed 's/\[\[ -n "\$pid" && -n "\$\{twin\[\$pid\]:-\}" \]\] \|\|/true ||/' rv-unpushed
control dirty '/why="dirty\$at"/d' rv-dirty
control stash '/why="stash\$at"/d' rv-stash
control locked '/why="locked\$at"/d' rv-locked
control in-use '/why="in-use"; return; \}$/d' rv-held
control live-owner '/why="live-owner /d' c-501-review
control recent '/why="recent"/d' rv-recent
control main-ref 's/\[\[ -z "\$ref" \|\| -n "\$\{main_ref\[\$ref \$s\]:-\}" \]\] \|\| //' rv-from-main "KEEP unpushed [0-9a-f]{12} [0-9]+MB $H/rv-from-main$"
control root-skip '/== \*" \$p "\* \]\] && continue/d' scratch "PLAN remove [0-9]+MB $H/scratch kind=git:1"
control no-git 's/\[\[ "\$nogit" == 1 \]\] \|\| why="no-git"/true/' rv-nogit

run DRY_RUN=0; rc=$?
[[ $rc == 0 ]] && pass "6. real run exits 0" || fail "6. real run rc=$rc ($(tail -3 "$T/out"))"
gone=1; for d in scratch/rv-s1 rv-from-main rv-c100 rev-patch review-wt g-600-gocache tmp/g-700-review; do [[ -e "$H/$d" ]] && gone=0; done
(( gone )) && has "REMOVE [0-9]+MB $H/review-wt " && pass "6. the seven planned dirs are removed" || fail "6. not removed ($(ls "$H" "$H/tmp"))"
grep -qF "$H/review-wt" <<<"$(git -C "$M" worktree list --porcelain)" && fail "6. git still lists review-wt" || pass "6. git no longer lists review-wt (git worktree remove)"
for d in rv-unpushed rv-dirty rv-stash rv-locked rv-held c-501-review g502-rev rv-recent rv-nogit go; do
  [[ -d "$H/$d" ]] || fail "6. kept dir $d was removed"
done
[[ -f "$H/rv-dirty/untracked" && -f "$H/rv-nogit/run.log" ]] && pass "6. every kept dir is still there" || fail "6. a kept file is lost"
has "DONE removed=7 " && pass "6. the real run counts 7" || fail "6. count ($(tail -1 "$T/out"))"

echo "home-review-scratch-sweep: ${fails} failure(s)"
[[ "$fails" -eq 0 ]]
