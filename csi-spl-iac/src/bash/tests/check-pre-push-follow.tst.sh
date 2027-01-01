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
#        (the orc map, a copy of the real changed-tests.sh, picks file 1 only)
#     3. a conflict: the rebase is aborted, rc 3, files 3..5 do not run, HEAD
#        and the tree are as before
#     4. master changes the gate's code: rebased, rc 4 (start over); once
#        started over (PRE_PUSH_FOLLOW_RESTARTED=1) it is not rebased again
#     5. a dirty tree is never rebased
#     6. PRE_PUSH_FOLLOW_MAX=1: master moves twice, one rebase
#     7. a test file the rebase removes is skipped, not an error
#     8. without the push worker's state dir (the hook, a hand run) no rebase
#     9. (R7 W1) pass 1 rebases onto a gate change and starts over; pass 2
#        does not rebase and passes: the real _spl_push_master_pregate pushes
#        the followed head. CONTROLS: pass 2 fails, and HEAD moved by hand
#        between the passes, are both still REFUSED
#    10. (R7 W3) a batch with 2 s left of a 600 s budget is cut at about 2 s;
#        _pp_budget <fn> <left> takes the smaller of the two
#    11. _spl_push_master_followed: the followed head only when it is HEAD and
#        no conflict, else the sha and base it was given
#    12. (tests R7 W1, W2) a conflict between two files: _pp_follow_after
#        records the FAIL and stops (_ppw_halt), _ppw_end writes "conflict
#        <sha>", the worker ends "REFUSED rebase onto <sha> conflicts"
#    13. (tests R7 W2) the gate's code moved: _ppw_finish starts the gate over
#        exactly once (pass 2 with PRE_PUSH_FOLLOW_RESTARTED=1). CONTROL: a doc
#        moved: one pass, the followed head pushed
#    14. (tests R7 W2) _pp_orc_follow: a test file master adds while the loop
#        runs, which the new base maps the change to, runs once on the new
#        head. CONTROL: master adds a doc: no extra file
#    15. (SPL-10281 landing) started by a push worker, fd 8 open on its state
#        dir: the worker path passes and refuses as in case 9, that dir stays
#        empty. This file is its own child (--fd8-child: only those two runs)
#    16. (SPL-10322) ten files ran, then master changes an action that only file
#        3 names and that shares a name (do_log) with the lane's change: file 3
#        repeats, not all ten; the log line says 1 of 10 and why. All ten repeat
#        for: a test helper, a failed map, a map that writes an error, a file the
#        map does not know, an rdb file, an outside file orc code names, a path
#        with a space. None for a doc or an outside file nobody names
#    17. (SPL-10322) two rebases, files on three bases: each file is asked about
#        the commits since its own base; a file both sides change; a deleted test
#------------------------------------------------------------------------------
set -uo pipefail
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE PRE_PUSH_FOLLOW PRE_PUSH_FOLLOW_MAX PRE_PUSH_FOLLOW_RESTARTED 2>/dev/null || true
exec 8<&-  # the push worker's fd 8 on its LIVE state dir: _spl_push_master_follow would write there (case 15)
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
  cp "$RUN_DIR/../../../../csi-spl-orc/src/bash/tests/changed-tests.sh" "$M/$T/"
  printf 'do_log() {\n  :\n}\n' >"$M/csi-spl-orc/src/bash/run/run.sh"; [[ -z "${SEED:-}" ]] || "$SEED"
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
      land() { git -C "$M" pull -q --rebase origin master 2>/dev/null; mkdir -p "$(dirname "$M/$1")"; printf "%s\n" "$2" >"$M/$1"; [[ "$2" != DELETE ]] || rm "$M/$1"
        git -C "$M" add -A; git -C "$M" commit -qm "master: $1"; git -C "$M" push -q origin master 2>/dev/null; }
      run_files() { local t="$1" f; shift
        for f; do echo "${f##*/} $(git -C "$t" rev-parse --short HEAD)" >>"$RUNS"
          [[ "${f##*/}" == "${MOVE_AFTER:-}" ]] && land "$MOVE_PATH" "$MOVE_TEXT"
          [[ "${f##*/}" == "${MOVE2_AFTER:-}" ]] && land "$MOVE2_PATH" "${MOVE2_TEXT:-x2}"
        done; return 0; }
      _PP_REF=master _PP_TOP="$R" _PP_LOG="$ST/log" _PPW_BASE=origin/master _PPW_STATE="$(mktemp)"
      SPL_PUSH_MASTER_STATE="${NO_WORKER:+}${NO_WORKER:-$ST}"; [[ -z "${NO_WORKER:-}" ]] || SPL_PUSH_MASTER_STATE=""
      files=""; for i in ${FILES:-1 2 3 4 5}; do files+=" csi-spl-orc/src/bash/tests/t$i.tst.sh"; done
      _ppw_loop "$R" orc "$files" run_files 1 >/dev/null; rc=$?
      cp "$_PPW_STATE" "$ST/ppw"; exit "$rc"' "$RUN_DIR/check-pre-push.func.sh" )
}
head0() { git -C "$R" rev-parse --short HEAD; }
on() { awk -v f="$1" '$1 == f { print $2 }' "$RUNS" | paste -sd, -; }
cnt() { grep -c "^$1 " "$RUNS"; }
st() { sed -n "s/^$1 //p" "$ST/ppw" 2>/dev/null | tail -n1; }

if [ "${1:-}" != --fd8-child ]; then  # cases 1 to 8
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

fi

# 9. a start-over whose pass 2 does not rebase (R7 W1): the gate's own pieces
# in do_check_pre_push's order, pass 2 through PRE_PUSH_FOLLOW_RESTART_CMD,
# under the worker's real _spl_push_master_pregate
PASS='. "$RUN_DIR/check-pre-push.func.sh"; do_log() { :; }
  _PP_REF=master _PP_TOP="$R" _PP_LOG=/dev/null _PPW_BASE=origin/master _PPW_STATE="" _PPW_DONE="" _PPW_RC=0
  _PP_FAILED=0 _PP_STOP="" _PP_PASS=/dev/null tkey="" parts="" base=origin/master SPL_PUSH_MASTER_STATE="$ST"
  if [[ "${PRE_PUSH_FOLLOW_RESTARTED:-0}" == 1 && -n "${HAND_MOVE:-}" ]]; then git -C "$R" commit -q --allow-empty -m hand; fi
  _PP_NAMES=() _PP_STAT=() _PP_SECS=(); _ppw_start "$R"; r=0; _ppw_step "$R" origin/master >/dev/null || r=$?
  a=0; _pp_follow_after orc "$R" origin/master || a=$?
  echo "pass=${PRE_PUSH_FOLLOW_RESTARTED:-0} step=$r after=$a failed=$_PP_FAILED stat=${_PP_STAT[*]:-} halt=$(_ppw_halt && echo y || echo n)" >>"$ROOT/passes"
  _pp_follow_again "$R" origin/master >/dev/null; _ppw_finish "$R" >/dev/null && exit "$_PPW_RC"
  (( _PP_FAILED == 0 )) || exit 1
  [[ "${PRE_PUSH_FOLLOW_RESTARTED:-0}" == 1 ]] && exit "${PASS2_RC:-0}"; exit 0'
printf '%s\n' "$PASS" >"$ROOT/pass.sh"
worker() {  # [env...] -> "<rc> <first status line>"
  ( cd "$R" && env "$@" R="$R" ST="$ST" RUN_DIR="$RUN_DIR" ROOT="$ROOT" PRE_PUSH_FOLLOW_RESTART_CMD="bash $ROOT/pass.sh" bash -c '
      . "$RUN_DIR/../../../../csi-spl-orc/src/bash/run/spl-push-master.func.sh"
      PUSH_STATE="$ST" out="$ROOT/push.out" PUSH_SLOT_REMOTE=""
      _spl_push_master_pregate_run() { bash "$ROOT/pass.sh"; }
      rc=0; _spl_push_master_pregate master "$(git rev-parse HEAD)" >/dev/null || rc=$?
      echo "$rc $(head -n1 "$ST/status" 2>/dev/null | cut -c1-35)"' )
}
gate9() { fresh; land csi-spl-iac/src/bash/run/check-pre-push.func.sh gate2; rm -f "$ST/status" "$ROOT/passes"; }
if [ "${1:-}" = --fd8-child ]; then gate9; worker; gate9; worker PASS2_RC=1; exit 0; fi
gate9; got="$(worker)"; f="$(cat "$ST/followed" 2>/dev/null)"
eq "9. start-over, pass 2 without a rebase, passed: pushed (rc 0, no status)" "0 " "$got"
eq "9. ... followed holds <base> <head>, head = HEAD on origin/master" "$(git -C "$R" rev-parse origin/master) $(git -C "$R" rev-parse HEAD)" "$f"
gate9; eq "9. CONTROL: pass 2 fails: REFUSED" "1 REFUSED the pre-push gate failed on" "$(worker PASS2_RC=1)"
gate9; eq "9. CONTROL: HEAD moved by hand between the passes: REFUSED" "1 REFUSED HEAD moved during the pre-p" "$(worker HAND_MOVE=1)"

# 10. a batch keeps to the part's deadline (R7 W3)
fresh; mkdir -p "$R/$T"; printf 'exec sleep 20\n' >"$R/$T/run-all-tests.sh"
got="$( cd "$R" && RUN_DIR="$RUN_DIR" R="$R" bash -c '
  . "$RUN_DIR/check-pre-push.func.sh"; do_log() { :; }
  unset PRE_PUSH_ORC_FULL_TIMEOUT _PP_RUN_LEFT; export PRE_PUSH_PART_TIMEOUT=600; envv=(env)
  b="$(_pp_budget _pp_part_orc 5) $(_pp_budget _pp_part_orc 600) $(_pp_budget _pp_part_orc 900) $(_pp_budget _pp_part_orc)"
  _PPW_DEADLINE=$(( SECONDS + 2 )); t0=$SECONDS; rc=0
  _pp_orc_batch "$R" csi-spl-orc/src/bash/tests/t1.tst.sh >/dev/null 2>&1 || rc=$?
  echo "$b $rc $(( SECONDS - t0 ))"' )"
read -r b1 b2 b3 b4 rc10 el10 <<<"$got"
eq "10. _pp_budget: left 5, 600 (equal), 900 (larger), none -> 5 600 600 600" "5 600 600 600" "$b1 $b2 $b3 $b4"
eq "10. a batch with 2 s left of 600 s is timed out (rc 124)" 124 "$rc10"
eq "10. ... in under 8 s (the stub sleeps 20)" yes "$([ "${el10:-99}" -lt 8 ] && echo yes || echo no)"

# 11. the worker's choice of what to push
fol() {  # <followed line or ""> -> _spl_push_master_followed s0 b0
  if [[ -n "$1" ]]; then printf '%s\n' "$1" >"$ST/followed"; else rm -f "$ST/followed"; fi
  ( cd "$R" && ST="$ST" RUN_DIR="$RUN_DIR" bash -c '. "$RUN_DIR/../../../../csi-spl-orc/src/bash/run/spl-push-master.func.sh"
      PUSH_STATE="$ST"; _spl_push_master_followed s0 b0' )
}
fresh; hh=$(git -C "$R" rev-parse HEAD)
eq "11. followed <b> <HEAD> -> HEAD and b" "$hh bb" "$(fol "bb $hh")"
eq "11. CONTROL: followed names another head -> the given two" "s0 b0" "$(fol "bb 0000000000000000000000000000000000000000")"
eq "11. CONTROL: conflict -> the given two" "s0 b0" "$(fol "conflict $hh")"
eq "11. CONTROL: no file -> the given two" "s0 b0" "$(fol "")"

# 12. a conflict met between two files, through the worker
fresh; land csi-spl-orc/src/bash/run/lib.sh other; rm -f "$ROOT/passes"; got="$(worker)"; f="$(cat "$ST/followed" 2>/dev/null)"
eq "12. a conflict: the worker refuses it as a conflict" "1 REFUSED rebase onto $(git -C "$B" rev-parse --short=12 master) co" "$got"
eq "12. ... _ppw_end wrote conflict <sha>" "conflict $(git -C "$B" rev-parse master)" "$f"
eq "12. ... _pp_follow_after: rc 0 (stop), one FAIL, halt" "pass=0 step=3 after=0 failed=1 stat=FAIL halt=y" "$(cat "$ROOT/passes")"

# 13. the one-time start-over
gate9; worker >/dev/null
eq "13. the gate's code moved: two passes, the second RESTARTED and not rebased" "pass=0 step=4 after=0 failed=0 stat= halt=y|pass=1 step=0 after=1 failed=0 stat= halt=n" "$(paste -sd'|' "$ROOT/passes")"
fresh; land csi-spl-doc/b.md x; rm -f "$ROOT/passes"; got="$(worker)"
eq "13. CONTROL: a doc moved: one pass, pushed" "pass=0 step=0 after=1 failed=0 stat= halt=n|0 " "$(paste -sd'|' "$ROOT/passes")|$got"

# 14. a test file the new base adds to the plan
orc14() {  # <master path to land after t2> -> "<runs of t6>"
  fresh
  printf '%s\n' '[ "${1:-}" = --print-jobs ] && { echo 1; exit 0; }' \
    'for f in $ORC_TEST_ONLY; do echo "$f $(git rev-parse --short HEAD)" >>"$RUNS"; done' \
    'if [ "$ORC_TEST_ONLY" = t2.tst.sh ]; then git -C "$M" pull -q --rebase origin master 2>/dev/null; mkdir -p "$(dirname "$M/$MOVE")"; echo x >"$M/$MOVE"' \
    '  git -C "$M" add -A; git -C "$M" commit -qm move; git -C "$M" push -q origin master 2>/dev/null; fi' >"$R/$T/run-all-tests.sh"
  printf '%s\n' 'for f in csi-spl-orc/src/bash/tests/t*.tst.sh; do printf "run\t%s\n" "${f##*/}"; done' >"$R/$T/changed-tests.sh"
  git -C "$R" add -A; git -C "$R" commit -qm stubs
  ( cd "$R" && MOVE="$1" R="$R" M="$M" RUNS="$RUNS" ST="$ST" RUN_DIR="$RUN_DIR" bash -c '
      . "$RUN_DIR/check-pre-push.func.sh"; do_log() { :; }
      _PP_REF=master _PP_TOP="$R" _PP_LOG=/dev/null _PPW_BASE=origin/master _PPW_STATE="$(mktemp)" SPL_PUSH_MASTER_STATE="$ST"
      export PRE_PUSH_PART_TIMEOUT=600 M RUNS MOVE; envv=(env); plan=""
      for i in 1 2 3 4 5; do plan+="run	t$i.tst.sh"$'"'"'\n'"'"'; done
      _pp_orc_follow "$R" "$R/csi-spl-orc/src/bash/tests" "$plan" >/dev/null 2>&1' )
  awk '$1 == "t6.tst.sh" { print $2 }' "$RUNS" | paste -sd, -
}
got="$(orc14 "$T/t6.tst.sh")"
eq "14. master adds t6 mid-loop, the new plan maps it: run once on the new head" "$(git -C "$R" rev-parse --short HEAD)" "$got"
eq "14. CONTROL: master adds a doc: no extra file" "" "$(orc14 csi-spl-doc/c.md)"

# 15. fd 8 inherited from a push worker
mkdir "$ROOT/live"; got="$(bash "$0" --fd8-child 8<"$ROOT/live" 2>/dev/null | paste -sd'|' -)"
eq "15. fd 8 open on a push worker's state dir: passed, then REFUSED, as in case 9" "0 |1 REFUSED the pre-push gate failed on" "$got"
eq "15. ... nothing written in that dir" "" "$(ls -A "$ROOT/live")"

# 16. ten files t10..t19 ran, master moves, t20 runs on the new head
ACT=csi-spl-orc/src/bash/run/spl-third.func.sh DOLOG=$'do_log() {\n  :\n}\n'
ten() {  # the seed of cases 16 and 17: t12 names the action, the lane's lib.sh do_log
  for i in {10..20}; do echo "echo t$i" >"$M/$T/t$i.tst.sh"; done
  echo "do_spl_third helper.inc.sh orc-shard-weights.txt" >>"$M/$T/t12.tst.sh"; echo "lib_fn" >>"$M/$T/t14.tst.sh"
  printf '%sdo_spl_third() {\n  echo a\n}\n' "$DOLOG" >"$M/$ACT"
  printf 'do_spl_other() {\n  echo o\n}\n' >"$M/csi-spl-orc/src/bash/run/spl-other.func.sh"
  echo "do_spl_other" | tee -a "$M/$T/t10.tst.sh" "$M/$T/t13.tst.sh" >/dev/null
  printf '# 1\n# 2\n# 3\n# 4\ndo_log reads csi-spl-utl/known.conf\nlib_fn() {\n  echo one\n}\n' >"$M/csi-spl-orc/src/bash/run/lib.sh"
  [[ -z "${MAP:-}" ]] || printf '%s\n' "$MAP" >"$M/$T/changed-tests.sh"
}
again() { awk '{ n[$1]++ } END { for (f in n) if (n[f] > 1) print f }' "$RUNS" | sed 's/\.tst\.sh//' | sort | paste -sd' ' -; }
ALL="t10 t11 t12 t13 t14 t15 t16 t17 t18 t19"
t16() {  # <path> <text> -> the files that ran twice
  SEED=ten fresh; loop FILES="$(echo {10..20})" MOVE_AFTER=t19.tst.sh MOVE_PATH="$1" MOVE_TEXT="$2"; again
}
eq "16. one action, a shared name with the lane: only the file that names it" t12 "$(t16 "$ACT" "${DOLOG}do_spl_third() { echo b; }")"
eq "16. ... one log line: how many and why" "1 of 10 files that ran on an older master repeat: names $ACT" "$(sed -n 's/.* follow: \(.* older master repeat.*\) tree=.*/\1/p' "$ST/log")"
eq "16. CONTROL: a test helper, named by one test: all ten" "$ALL" "$(t16 "$T/helper.inc.sh" x)"
eq "16. CONTROL: the map fails: all ten" "$ALL" "$(MAP='exit 1' t16 "$ACT" x)"
eq "16. CONTROL: the map answers, and writes an error: all ten" "$ALL" "$(MAP='printf "run\tt12.tst.sh\tx\n"; echo "mktemp: no space" >&2' t16 "$ACT" x)"
eq "16. CONTROL: an orc file the map does not know: all ten" "$ALL" "$(t16 csi-spl-orc/src/bash/run/unknown.func.sh x)"
eq "16. CONTROL: an rdb file: all ten" "$ALL" "$(t16 csi-spl-rdb/src/sql/postgres/spool-hub/0001_x.sql x)"
eq "16. CONTROL: an outside file orc code names, no test: all ten" "$ALL" "$(t16 csi-spl-utl/known.conf x)"
eq "16. CONTROL: a path with a space: all ten" "$ALL" "$(t16 "csi-spl-utl/nobody1 nobody2.conf" x)"
eq "16. the weights of the test shards: only the file that names them" t12 "$(t16 "$T/orc-shard-weights.txt" x)"
eq "16. an outside file nobody names, a doc: none" "|" "$(t16 csi-spl-utl/nobody.conf x)|$(t16 csi-spl-doc/b.md x)"

# 17. files on three bases
SEED=ten fresh; loop FILES="$(echo {10..20})" MOVE_AFTER=t12.tst.sh MOVE_PATH=csi-spl-orc/src/bash/run/spl-other.func.sh \
  MOVE_TEXT="do_spl_other() { echo p; }" MOVE2_AFTER=t15.tst.sh MOVE2_PATH="$ACT" MOVE2_TEXT="do_spl_third() { echo b; }"
eq "17. t10 and t12 (first base) repeat, t13 (second base, it has that commit) not" "t10 t12" "$(again)"
eq "17. the lane and master change one file: the test that names it" t14 "$(t16 csi-spl-orc/src/bash/run/lib.sh $'# 0\n# 2\n# 3\n# 4\ndo_log reads csi-spl-utl/known.conf\nlib_fn() {\n  echo one\n}')"
eq "17. master deletes a test that ran: no repeat, no error" "" "$(t16 "$T/t15.tst.sh" DELETE)"

echo "-- check-pre-push-follow.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
