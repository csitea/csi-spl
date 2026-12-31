#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land gate follows master between two test files (SPL-10281,
#          check-pre-push-follow.func.sh). A throwaway repo, its bare origin
#          and a second clone that lands on master; five stub test files run
#          one at a time by a stub runner that writes "<file> <HEAD>".
#     1. master moves after file 2 of 5 (a doc): files 3..5 run on the new
#        commit, files 1 and 2 do not run again; one rebase, 0 repeated
#        CONTROL: PRE_PUSH_FOLLOW=0 -> no rebase, every file on the old base
#     2. master's new commit touches file 1: file 1 runs again, file 2 not
#        (the part's carry rule finds no input of the lane in file 1)
#     3. a conflict: the rebase is aborted, rc 3, files 3..5 do not run, HEAD
#        and the tree are as before
#     4. master changes the gate's code: rebased, rc 4 (start over); once
#        started over (PRE_PUSH_FOLLOW_RESTARTED=1) it is not rebased again
#     5. a dirty tree is never rebased
#     6. PRE_PUSH_FOLLOW_MAX=1: master moves twice, one rebase
#     7. a test file the rebase removes is skipped, not an error
#     8. without the push worker's state dir (the hook, a hand run) no rebase
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE PRE_PUSH_FOLLOW PRE_PUSH_FOLLOW_MAX PRE_PUSH_FOLLOW_RESTARTED 2>/dev/null || true
RUN_DIR=$(cd "$(dirname "$0")/../run" && pwd)
fails=0
eq() { if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1 -- want '$2' got '$3'"; fails=$((fails + 1)); fi; }
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
ROOT=$(mktemp -d); trap 'rm -rf "$ROOT"' EXIT
R="$ROOT/lane" M="$ROOT/master" B="$ROOT/origin.git" T=csi-spl-orc/src/bash/tests
ST="$ROOT/state"; RUNS="$ROOT/runs"

fresh() {  # origin with master, the lane clone with one commit, the master clone
  rm -rf "$R" "$M" "$B" "$ST" "$RUNS"; mkdir -p "$ST"; : >"$RUNS"
  git init -q --bare -b master "$B"; git clone -q "$B" "$M" 2>/dev/null
  mkdir -p "$M/$T" "$M/csi-spl-orc/src/bash/run" "$M/csi-spl-doc" "$M/csi-spl-iac/src/bash/run"
  for i in 1 2 3 4 5; do echo "echo t$i" >"$M/$T/t$i.tst.sh"; done
  printf 'lib_fn() {\n  echo one\n}\n' >"$M/csi-spl-orc/src/bash/run/lib.sh"
  echo gate >"$M/csi-spl-iac/src/bash/run/check-pre-push.func.sh"; echo d >"$M/csi-spl-doc/a.md"
  git -C "$M" add -A; git -C "$M" commit -qm seed; git -C "$M" push -q origin master 2>/dev/null
  git clone -q "$B" "$R" 2>/dev/null
  sed -i 's/echo one/echo LANE/' "$R/csi-spl-orc/src/bash/run/lib.sh"; git -C "$R" commit -qam lane
}
land() {  # <path> <text>: a commit on master, through the second clone
  git -C "$M" pull -q --rebase origin master 2>/dev/null
  mkdir -p "$(dirname "$M/$1")"; printf '%s\n' "$2" >"$M/$1"
  git -C "$M" add -A; git -C "$M" commit -qm "master: $1"; git -C "$M" push -q origin master 2>/dev/null
}
# one _ppw_loop run in a fresh shell; MOVE_AFTER=<file> MOVE_PATH/MOVE_TEXT land after it
loop() {  # [env...] -> rc
  ( env "$@" R="$R" RUNS="$RUNS" ST="$ST" M="$M" B="$B" bash -c '
      . "$0"; do_log() { :; }
      land() { git -C "$M" pull -q --rebase origin master 2>/dev/null; mkdir -p "$(dirname "$M/$1")"; printf "%s\n" "$2" >"$M/$1"
        git -C "$M" add -A; git -C "$M" commit -qm "master: $1"; git -C "$M" push -q origin master 2>/dev/null; }
      run_files() { local t="$1" f; shift
        for f; do echo "${f##*/} $(git -C "$t" rev-parse --short HEAD)" >>"$RUNS"
          [[ "${f##*/}" == "${MOVE_AFTER:-}" ]] && land "$MOVE_PATH" "$MOVE_TEXT"
          [[ "${f##*/}" == "${MOVE2_AFTER:-}" ]] && land "$MOVE2_PATH" x2
        done; return 0; }
      _PP_REF=master _PP_TOP="$R" _PP_LOG=/dev/null _PPW_BASE=origin/master _PPW_STATE="$(mktemp)"
      SPL_PUSH_MASTER_STATE="${NO_WORKER:+}${NO_WORKER:-$ST}"; [[ -z "${NO_WORKER:-}" ]] || SPL_PUSH_MASTER_STATE=""
      files=""; for i in 1 2 3 4 5; do files+=" csi-spl-orc/src/bash/tests/t$i.tst.sh"; done
      _ppw_loop "$R" orc "$files" run_files 1 >/dev/null; rc=$?
      cp "$_PPW_STATE" "$ST/ppw"; exit "$rc"' "$RUN_DIR/check-pre-push.func.sh" )
}
head0() { git -C "$R" rev-parse --short HEAD; }
on() { awk -v f="$1" '$1 == f { print $2 }' "$RUNS" | paste -sd, -; }
cnt() { grep -c "^$1 " "$RUNS"; }
st() { sed -n "s/^$1 //p" "$ST/ppw" 2>/dev/null | tail -n1; }

# 1. a doc lands after file 2
fresh; h=$(head0); loop MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-doc/b.md MOVE_TEXT=x; rc=$?; h2=$(head0)
eq "1. rc 0" 0 "$rc"
eq "1. the lane was rebased" yes "$([ "$h" != "$h2" ] && git -C "$R" merge-base --is-ancestor origin/master HEAD && echo yes || echo no)"
eq "1. files 1, 2 ran on the old head" "$h $h" "$(on t1.tst.sh) $(on t2.tst.sh)"
eq "1. files 3..5 ran on the new head" "$h2 $h2 $h2" "$(on t3.tst.sh) $(on t4.tst.sh) $(on t5.tst.sh)"
eq "1. files 1, 2 not repeated (a doc touches no input)" "1 1" "$(cnt t1.tst.sh) $(cnt t2.tst.sh)"
eq "1. one rebase, 0 repeated" "1 0" "$(st n) $(st repeated)"
fresh; h=$(head0); loop PRE_PUSH_FOLLOW=0 MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-doc/b.md MOVE_TEXT=x
eq "1. CONTROL: PRE_PUSH_FOLLOW=0: no rebase, all on the old head" "$h $h" "$(head0) $(on t5.tst.sh)"

# 2. master touches test file 1
fresh; loop MOVE_AFTER=t2.tst.sh MOVE_PATH=$T/t1.tst.sh MOVE_TEXT="echo t1b"; h2=$(head0)
eq "2. file 1 ran again, file 2 not" "2 1" "$(cnt t1.tst.sh) $(cnt t2.tst.sh)"
eq "2. ... the repeat on the new head" "$h2" "$(on t1.tst.sh | cut -d, -f2)"
eq "2. ... files 3..5 once" "1 1 1" "$(cnt t3.tst.sh) $(cnt t4.tst.sh) $(cnt t5.tst.sh)"
eq "2. repeated 1" 1 "$(st repeated)"
fresh; loop MOVE_AFTER=t2.tst.sh MOVE_PATH=$T/helper.inc.sh MOVE_TEXT="h() { :; }"
eq "2. CONTROL: master adds a test helper: files 1 and 2 run again" "2 2" "$(cnt t1.tst.sh) $(cnt t2.tst.sh)"

# 3. a conflict
fresh; h=$(head0); loop MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-orc/src/bash/run/lib.sh MOVE_TEXT=other; rc=$?
eq "3. a conflict: rc 3" 3 "$rc"
eq "3. ... files 3..5 did not run" "0 0 0" "$(cnt t3.tst.sh) $(cnt t4.tst.sh) $(cnt t5.tst.sh)"
eq "3. ... HEAD as before, no rebase left, the tree clean" "$h no ''" "$(head0) $([ -d "$R/.git/rebase-merge" ] && echo yes || echo no) '$(git -C "$R" status --porcelain)'"
eq "3. ... the conflict noted" yes "$([ -n "$(st conflict)" ] && echo yes || echo no)"

# 4. the gate's own code moves
fresh; h=$(head0); loop MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-iac/src/bash/run/check-pre-push.func.sh MOVE_TEXT=gate2; rc=$?
eq "4. the gate code moved: rebased, rc 4 (start over)" "4 yes" "$rc $([ "$(head0)" != "$h" ] && echo yes || echo no)"
eq "4. ... files 3..5 not run by this pass" 0 "$(cnt t3.tst.sh)"
fresh; h=$(head0); loop PRE_PUSH_FOLLOW_RESTARTED=1 MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-iac/src/bash/run/check-pre-push.func.sh MOVE_TEXT=gate2; rc=$?
eq "4. started over once already: no rebase, rc 0, all files run" "0 $h 1" "$rc $(head0) $(cnt t5.tst.sh)"

# 5. a dirty tree
fresh; h=$(head0); echo u >"$R/untracked.txt"; loop MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-doc/b.md MOVE_TEXT=x
eq "5. a dirty tree is not rebased" "$h" "$(head0)"

# 6. the cap
fresh; loop PRE_PUSH_FOLLOW_MAX=1 MOVE_AFTER=t1.tst.sh MOVE_PATH=csi-spl-doc/b.md MOVE_TEXT=x MOVE2_AFTER=t3.tst.sh MOVE2_PATH=csi-spl-doc/c.md
eq "6. PRE_PUSH_FOLLOW_MAX=1: one rebase" 1 "$(st n)"
eq "6. ... the lane is not on the newest master" no "$([ "$(st last)" = "$(git -C "$B" rev-parse master)" ] && echo yes || echo no)"

# 7. a file the rebase removes
fresh; git -C "$M" rm -q "$T/t4.tst.sh"; git -C "$M" commit -qm "rm t4"
loop MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-doc/b.md MOVE_TEXT=x; rc=$?
eq "7. a removed file is skipped: rc 0, t4 not run, t5 run" "0 0 1" "$rc $(cnt t4.tst.sh) $(cnt t5.tst.sh)"

# 8. not the push worker
fresh; h=$(head0); loop NO_WORKER=1 MOVE_AFTER=t2.tst.sh MOVE_PATH=csi-spl-doc/b.md MOVE_TEXT=x
eq "8. no worker state dir: no rebase" "$h" "$(head0)"

echo "-- check-pre-push-follow.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
