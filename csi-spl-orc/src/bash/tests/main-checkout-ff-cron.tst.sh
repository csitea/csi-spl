#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: main-checkout-ff-cron.sh (SPL-8010) keeps a box's MAIN checkout on
#          trunk on its own timer, fast-forward only. Hermetic: a scratch
#          bare "origin", a clone of it as the main checkout, a second clone
#          that lands commits; spool-send.sh is a stub that records its calls.
#   1. HEAD == trunk: exit 0, no line, no note
#   2. behind, clean, on master: fast-forwarded to origin/master, one DO line,
#      exit 0 (CONTROL for the coupling: the same state with no tick stays behind)
#   3. a changed tracked file: REFUSED, exit 2, HEAD and the change kept, one
#      note, its task named by box.env's box and not the hostname; the next tick in the same state: the line again, no second note
#   4. an untracked file git does not need: not a refusal, moved
#   5. a detached HEAD and another branch: REFUSED, exit 2, not moved
#   6. a local commit not on trunk (diverged): REFUSED, exit 2, commit kept
#   7. the fetch fails (origin unreachable): FAIL, exit 1, not moved
#   8. another move holds the lock: SKIP, exit 0, not moved
#   9. a linked worktree: REFUSED, exit 2, not moved
#  10. a clean tick forgets the states seen: the same refusal later notes again
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
SCRIPT="${MAIN_FF_SCRIPT:-$PROJ_ROOT/src/bash/scripts/main-checkout-ff-cron.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

g() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master -c advice.detachedHead=false "$@"; }
export GIT_CONFIG_NOSYSTEM=1 HOME="$T/home"
unset SPOOL_DESK_BOX SPOOL_BOX_TAG SPOOL_BOX_ENV
mkdir -p "$HOME" "$T/spool"
printf 'SPOOL_BOX_TAG=pcbox\n' >"$T/spool/box.env"
g init -q --bare "$T/origin.git"
g clone -q "$T/origin.git" "$T/lander" 2>/dev/null
echo one >"$T/lander/a" && echo keep >"$T/lander/b" && g -C "$T/lander" add a b && g -C "$T/lander" commit -q -m one && g -C "$T/lander" push -q origin HEAD:master
g clone -q "$T/origin.git" "$T/main"
MAIN="$T/main"
printf '#!/bin/sh\necho "send $*" >>"%s/sent"\n' "$T" >"$T/send.sh"

land() { echo "$1" >>"$T/lander/a" && g -C "$T/lander" commit -q -am "$1" && g -C "$T/lander" push -q origin HEAD:master; }
tip() { git -C "$T/lander" rev-parse HEAD; }
head_of() { git -C "${1:-$MAIN}" rev-parse HEAD; }
tick() {
  env MAIN_FF_ROOT="${ROOT_UNDER_TEST:-$MAIN}" MAIN_FF_STATE_DIR="$T/marks" MAIN_FF_ALERT_SEND_BIN="$T/send.sh" \
    MAIN_FF_ALERT_FROM=c-001 SPOOL_ROOT="$T/spool" bash "$SCRIPT" >"$T/o" 2>&1
}
sent() { grep -c . "$T/sent" 2>/dev/null || echo 0; }

# --- 1. at trunk ----------------------------------------------------------------------
tick; rc=$?
[[ $rc -eq 0 && ! -s "$T/o" && "$(sent)" == 0 ]] && pass "1. at trunk: exit 0, no line, no note" || fail "1. rc=$rc $(cat "$T/o")"

# --- 2. behind, clean -----------------------------------------------------------------
land two; old="$(head_of)"
git -C "$MAIN" fetch -q origin master
[[ "$(head_of)" == "$old" ]] && pass "2. CONTROL: with no tick the checkout stays behind trunk" || fail "2. control moved"
tick; rc=$?
[[ $rc -eq 0 && "$(head_of)" == "$(tip)" ]] && grep -q "DO $MAIN fast-forwarded ${old:0:9} -> $(tip | cut -c1-9) (1 commit(s))" "$T/o" &&
  [[ "$(git -C "$MAIN" symbolic-ref --short HEAD)" == master ]] &&
  pass "2. behind and clean: fast-forwarded to trunk on master, one DO line" || fail "2. rc=$rc head=$(head_of) $(cat "$T/o")"

# --- 3. a changed tracked file --------------------------------------------------------
land three; old="$(head_of)"
echo local >>"$MAIN/b"
tick; rc=$?
[[ $rc -eq 2 && "$(head_of)" == "$old" ]] && grep -q "REFUSED $MAIN has changed tracked files .*M b): not moved" "$T/o" &&
  grep -q '^local$' "$MAIN/b" && [[ "$(sent)" == 1 ]] && grep -q -- '--from c-001 --to orchestrator --kind note --task main-checkout-ff-pcbox ' "$T/sent" &&
  pass "3. a changed tracked file: REFUSED, exit 2, HEAD and the change kept, one note naming the box of box.env" || fail "3. rc=$rc sent=$(sent) $(cat "$T/o")"
tick; rc=$?
[[ $rc -eq 2 && "$(sent)" == 1 ]] && grep -q 'REFUSED' "$T/o" &&
  pass "3. the same state next tick: reported again, no second note" || fail "3b. rc=$rc sent=$(sent)"
git -C "$MAIN" checkout -q -- b

# --- 4. an untracked file -------------------------------------------------------------
echo scratch >"$MAIN/untracked.txt"
tick; rc=$?
[[ $rc -eq 0 && "$(head_of)" == "$(tip)" && -f "$MAIN/untracked.txt" ]] &&
  pass "4. an untracked file git does not need: moved, the file kept" || fail "4. rc=$rc $(cat "$T/o")"
rm -f "$MAIN/untracked.txt"

# --- 5. detached and another branch ---------------------------------------------------
land five; old="$(head_of)"
git -C "$MAIN" checkout -q --detach HEAD
tick; rc=$?
[[ $rc -eq 2 && "$(head_of)" == "$old" ]] && grep -q "REFUSED $MAIN is on 'a detached HEAD', not master" "$T/o" &&
  pass "5. a detached HEAD: REFUSED, exit 2, not moved" || fail "5. rc=$rc $(cat "$T/o")"
git -C "$MAIN" checkout -q -b side
tick; rc=$?
[[ $rc -eq 2 && "$(head_of)" == "$old" ]] && grep -q "REFUSED $MAIN is on 'side', not master" "$T/o" &&
  pass "5. another branch: REFUSED, exit 2, not moved" || fail "5b. rc=$rc $(cat "$T/o")"
git -C "$MAIN" checkout -q master

# --- 6. diverged ----------------------------------------------------------------------
echo mine >"$MAIN/c" && g -C "$MAIN" add c && g -C "$MAIN" commit -q -m mine; mine="$(head_of)"
tick; rc=$?
[[ $rc -eq 2 && "$(head_of)" == "$mine" ]] && grep -q "REFUSED $MAIN has commits that are not on origin/master" "$T/o" &&
  pass "6. a local commit not on trunk: REFUSED, exit 2, the commit kept" || fail "6. rc=$rc $(cat "$T/o")"
git -C "$MAIN" reset -q --hard "$old"

# --- 7. fetch fails -------------------------------------------------------------------
git -C "$MAIN" remote set-url origin "$T/nowhere.git"
tick; rc=$?
[[ $rc -eq 1 && "$(head_of)" == "$old" ]] && grep -q "FAIL git fetch origin master in $MAIN" "$T/o" &&
  pass "7. the fetch fails: FAIL, exit 1, not moved" || fail "7. rc=$rc $(cat "$T/o")"
git -C "$MAIN" remote set-url origin "$T/origin.git"

# --- 8. lock held ---------------------------------------------------------------------
lock="$(git -C "$MAIN" rev-parse --absolute-git-dir)/main-checkout-ff.lock"
exec 8>"$lock"; flock -n 8
tick; rc=$?
exec 8>&-
[[ $rc -eq 0 && "$(head_of)" == "$old" ]] && grep -q "SKIP another move of $MAIN holds" "$T/o" &&
  pass "8. another move holds the lock: SKIP, exit 0, not moved" || fail "8. rc=$rc $(cat "$T/o")"

# --- 9. a linked worktree -------------------------------------------------------------
g -C "$MAIN" worktree add -q --detach "$T/wt" "$old" 2>/dev/null
ROOT_UNDER_TEST="$T/wt" tick; rc=$?
[[ $rc -eq 2 && "$(head_of "$T/wt")" == "$old" ]] && grep -q "REFUSED $T/wt is a linked worktree" "$T/o" &&
  pass "9. a linked worktree: REFUSED, exit 2, not moved" || fail "9. rc=$rc $(cat "$T/o")"

# --- 10. a clean tick forgets ---------------------------------------------------------
tick >/dev/null; land ten; h="$(head_of)"; echo local >>"$MAIN/b"; rm -f "$T/sent"
tick; tick; n1="$(sent)"
git -C "$MAIN" checkout -q -- b; tick; rc=$?
[[ $rc -eq 0 && "$(head_of)" == "$(tip)" ]] || fail "10. setup: the clean tick did not move (rc=$rc $(cat "$T/o"))"
git -C "$MAIN" reset -q --hard "$h"; echo local >>"$MAIN/b"
tick; rc=$?
[[ $n1 == 1 && $rc -eq 2 && "$(sent)" == 2 ]] && pass "10. a clean tick forgets the states seen: the same refusal later notes again" ||
  fail "10. rc=$rc first=$n1 sent=$(sent)"

echo
[[ $fails -eq 0 ]] && { echo "OK main-checkout-ff-cron: all cases passed"; exit 0; }
echo "FAILED main-checkout-ff-cron: $fails case(s)"; exit 1
