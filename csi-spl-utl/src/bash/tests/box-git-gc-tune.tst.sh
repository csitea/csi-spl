#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for do_box_git_gc_tune (SPL-8694). Every repo is a throwaway
# fixture under mktemp -d; no live checkout is read or changed.
#   1. CONTROL (the loop): 2560 unreachable loose blobs aged 2 days,
#      gc.auto=256, legacy gc (gc.cruftPacks=false): `git gc --auto`
#      leaves the loose count ABOVE gc.auto (git default prune 2.weeks.ago)
#   2. DRY_RUN=1 (default): prints the plan, config file byte-identical
#   3. DRY_RUN=0: gc.pruneExpire=1.day.ago; then `git gc --auto` brings the
#      loose count BELOW gc.auto
#   4. the roots survive that gc, all aged 2 days: a linked worktree's
#      staged blob (its index only), a commit only in that worktree's HEAD
#      reflog, and a stash
#   5. a second DRY_RUN=0 writes nothing (config byte-identical)
#   6. cruft packs (gc.cruftPacks=true, git >= 2.40 default): after the
#      action gc leaves the loose count below gc.auto, the roots survive
#   7. failure paths: no git (rc 3), not a main checkout: a plain dir and a
#      linked worktree (rc 4), DRY_RUN=2 and a bad expiry (rc 2), a
#      read-only .git (rc 5, skipped as root), each with config unchanged
#   8. ./run -a do_box_git_gc_tune runs end-to-end (dry run)
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/box-git-gc-tune.func.sh"

T=$(mktemp -d)
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT

export GIT_CONFIG_NOSYSTEM=1 HOME="$T/home"
mkdir -p "$HOME"
G=(git -c user.name=t -c user.email=t@example.com -c maintenance.auto=false -c gc.autoDetach=false)

[[ -f "$FUNC_SH" ]] || { echo "FAIL: $FUNC_SH missing (the action is absent)"; exit 1; }
# shellcheck source=/dev/null
source "$FUNC_SH"

loose() { find "$1/.git/objects" -mindepth 2 -maxdepth 2 -path '*/objects/[0-9a-f][0-9a-f]/*' -type f | wc -l; }

# mk_fixture <dir> <cruft true|false>: a repo with roots in a linked worktree
# and 2560 unreachable blobs, every loose object aged 2 days. Prints the
# root object ids: staged blob, reflog-only commit, stash.
mk_fixture() {
  local r="$1" cruft="$2" w="$1-wt" blob refl stash
  "${G[@]}" init -q -b master "$r"
  "${G[@]}" -C "$r" config gc.auto 256
  "${G[@]}" -C "$r" config gc.cruftPacks "$cruft"
  "${G[@]}" -C "$r" config maintenance.auto false
  echo base >"$r/a.txt"; "${G[@]}" -C "$r" add a.txt; "${G[@]}" -C "$r" commit -qm base
  "${G[@]}" -C "$r" worktree add -q "$w" -b side
  echo only-in-index >"$w/staged.txt"; "${G[@]}" -C "$w" add staged.txt
  blob=$("${G[@]}" -C "$w" rev-parse :staged.txt)
  echo refl >"$w/a.txt"; "${G[@]}" -C "$w" commit -qam reflog-only
  refl=$("${G[@]}" -C "$w" rev-parse HEAD); "${G[@]}" -C "$w" reset -q --soft HEAD~1
  echo stashed >"$r/a.txt"; "${G[@]}" -C "$r" stash -q; stash=$("${G[@]}" -C "$r" rev-parse refs/stash)
  mkdir -p "$r.junk"
  seq 1 2560 | while read -r i; do echo "unreachable $i $r" >"$r.junk/$i"; done
  (cd "$r.junk" && ls) | sed "s|^|$r.junk/|" | "${G[@]}" -C "$r" hash-object -w --stdin-paths >/dev/null
  find "$r/.git/objects" -type f -exec touch -d '2 days ago' {} +
  echo "$blob $refl $stash"
}

roots_ok() {
  local r="$1" o; shift
  for o in "$@"; do "${G[@]}" -C "$r" cat-file -e "$o" 2>/dev/null || return 1; done
}

# 1. CONTROL: the loop without the action
R1="$T/r1"; mk_fixture "$R1" false >/dev/null
"${G[@]}" -C "$R1" gc --auto --quiet >/dev/null 2>&1
n=$(loose "$R1")
if (( n > 256 )); then pass "1 control: without the action gc --auto leaves $n loose > gc.auto 256"
else fail "1 control: expected loose > 256 without the action, got $n"; fi

# 2. DRY_RUN=1 changes nothing
R2="$T/r2"; read -r B2 F2 S2 < <(mk_fixture "$R2" false)
sum0=$(sha256sum <"$R2/.git/config")
out=$(GIT_GC_TUNE_REPO="$R2" do_box_git_gc_tune 2>&1); rc=$?
if [[ $rc == 0 && "$out" == *"DRY-RUN"*"-> 1.day.ago"* && "$(sha256sum <"$R2/.git/config")" == "$sum0" ]]; then
  pass "2 DRY_RUN=1 prints the plan, config unchanged"
else fail "2 DRY_RUN=1: rc=$rc out=$out"; fi
[[ "$out" == *"before gc.pruneExpire=<unset"*"loose_older_1d="* ]] && pass "2 before line names value and counts" || fail "2 before line: $out"

# 3. DRY_RUN=0 sets it; gc --auto then prunes below gc.auto
out=$(GIT_GC_TUNE_REPO="$R2" DRY_RUN=0 do_box_git_gc_tune 2>&1); rc=$?
v=$(git config --file "$R2/.git/config" --get gc.pruneExpire)
if [[ $rc == 0 && "$v" == 1.day.ago && "$out" == *"after gc.pruneExpire=1.day.ago"* ]]; then pass "3 DRY_RUN=0 sets gc.pruneExpire=1.day.ago"
else fail "3 DRY_RUN=0: rc=$rc v=$v out=$out"; fi
"${G[@]}" -C "$R2" gc --auto --quiet >/dev/null 2>&1
n=$(loose "$R2")
if (( n < 256 )); then pass "3 after the action gc --auto leaves $n loose < gc.auto 256"
else fail "3 after the action expected loose < 256, got $n"; fi

# 4. roots survive
if roots_ok "$R2" "$B2" "$F2" "$S2"; then pass "4 worktree index blob, worktree reflog commit and stash survive"
else fail "4 a root object was pruned ($B2 $F2 $S2)"; fi

# 5. idempotent
sum1=$(sha256sum <"$R2/.git/config")
out=$(GIT_GC_TUNE_REPO="$R2" DRY_RUN=0 do_box_git_gc_tune 2>&1); rc=$?
if [[ $rc == 0 && "$out" == *"already 1.day.ago"* && "$(sha256sum <"$R2/.git/config")" == "$sum1" ]]; then pass "5 second run writes nothing"
else fail "5 second run: rc=$rc out=$out"; fi

# 6. cruft packs
R6="$T/r6"; read -r B6 F6 S6 < <(mk_fixture "$R6" true)
GIT_GC_TUNE_REPO="$R6" DRY_RUN=0 do_box_git_gc_tune >/dev/null 2>&1
"${G[@]}" -C "$R6" gc --auto --quiet >/dev/null 2>&1
n=$(loose "$R6")
if (( n < 256 )) && roots_ok "$R6" "$B6" "$F6" "$S6"; then pass "6 cruft packs: $n loose < 256, roots survive"
else fail "6 cruft packs: loose=$n or a root pruned"; fi

# 7. failure paths
R7="$T/r7"; "${G[@]}" init -q "$R7"; sum7=$(sha256sum <"$R7/.git/config")
out=$(GIT_GC_TUNE_REPO="$R7" GIT_GC_TUNE_GIT="$T/no-such-git" DRY_RUN=0 do_box_git_gc_tune 2>&1); rc=$?
[[ $rc == 3 && "$out" == *"no git binary"* ]] && pass "7 no git -> rc 3" || fail "7 no git: rc=$rc out=$out"
mkdir -p "$T/plain"
out=$(GIT_GC_TUNE_REPO="$T/plain" DRY_RUN=0 do_box_git_gc_tune 2>&1); rc=$?
[[ $rc == 4 && "$out" == *"not a main checkout"* ]] && pass "7 plain dir -> rc 4" || fail "7 plain dir: rc=$rc out=$out"
sumw=$(sha256sum <"$R2/.git/config")
out=$(GIT_GC_TUNE_REPO="$R2-wt" DRY_RUN=0 GIT_GC_TUNE_PRUNE_EXPIRE=now do_box_git_gc_tune 2>&1); rc=$?
[[ $rc == 4 && "$(sha256sum <"$R2/.git/config")" == "$sumw" ]] && pass "7 linked worktree -> rc 4, nothing written" || fail "7 linked worktree: rc=$rc out=$out"
out=$(GIT_GC_TUNE_REPO="$R7" DRY_RUN=2 do_box_git_gc_tune 2>&1); rc=$?
[[ $rc == 2 ]] && pass "7 DRY_RUN=2 -> rc 2" || fail "7 DRY_RUN=2: rc=$rc out=$out"
for bad in bogus 'x y' '1.day.ago;id'; do
  out=$(GIT_GC_TUNE_REPO="$R7" DRY_RUN=0 GIT_GC_TUNE_PRUNE_EXPIRE="$bad" do_box_git_gc_tune 2>&1); rc=$?
  [[ $rc == 2 ]] && pass "7 bad expiry '$bad' -> rc 2" || fail "7 bad expiry '$bad': rc=$rc out=$out"
done
if [[ $EUID == 0 ]]; then echo "SKIP: 7 read-only .git (running as root)"
else
  chmod a-w "$R7/.git" "$R7/.git/config"
  out=$(GIT_GC_TUNE_REPO="$R7" DRY_RUN=0 do_box_git_gc_tune 2>&1); rc=$?
  chmod u+w "$R7/.git" "$R7/.git/config"
  [[ $rc == 5 && "$out" == *"not writable"* ]] && pass "7 read-only .git -> rc 5" || fail "7 read-only: rc=$rc out=$out"
fi
[[ "$(sha256sum <"$R7/.git/config")" == "$sum7" ]] && pass "7 failure paths left config unchanged" || fail "7 config changed by a failing run"

# 8. ./run end-to-end (dry run)
out=$(cd "$UTL_ROOT" && GIT_GC_TUNE_REPO="$R7" ./run -a do_box_git_gc_tune 2>&1); rc=$?
[[ $rc == 0 && "$out" == *"DRY-RUN box-git-gc-tune"* ]] && pass "8 ./run -a do_box_git_gc_tune (dry run)" || fail "8 ./run: rc=$rc out=$(tail -5 <<<"$out")"

echo "---"
if (( fails == 0 )); then echo "ALL PASS box-git-gc-tune.tst.sh"; exit 0; fi
echo "$fails FAILED box-git-gc-tune.tst.sh"; exit 1
