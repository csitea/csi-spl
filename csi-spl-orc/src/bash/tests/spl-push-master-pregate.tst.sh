#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_push_master runs the deploy-gate BEFORE `git push` opens its
# connection (SPL-7697). On one box the hook's gate waited > 300 s for a box gate
# slot inside the push; GitHub closed the idle SSH connection at ~311 s and git
# died 141 after a green gate (a-611, n=2). A temp bare origin, a lane clone
# that carries a stub gate at csi-spl-iac/run and a stub hook that calls it
# with the real hook's env (PRE_PUSH_PASS under SPL_PREPUSH_LOG_DIR,
# PRE_PUSH_SKIP_PASSED=1). The stub gate plays the slot wait on a full run and
# keeps a tree-pass record; the hook plays GitHub's idle drop (exit 141) when
# that wait ran inside it, i.e. while the connection was open.
#   1. a green gate, push to master -> PUSHED: the gate ran once outside the
#      push (its slot wait), the hook's run found this tree passed (no wait
#      inside the push). The red on master: the wait ran in the hook, GAVE-UP
#      `the hook passed`, not on origin
#   2. control: a red gate -> REFUSED `the pre-push gate failed on <sha>,
#      before the push`, the gate's tail, the hook never ran, origin unchanged
#   3. a wip/* ref, which the hook never gates -> no gate run by the worker,
#      PUSHED on that ref
#   4. the worker's gate call is the hook's main one (`_pp_gate "" 1`): the
#      whole `env -u GIT_* PRE_PUSH_*=<value> ./run` invocation, normalised,
#      and the log-dir default, each read from its own function only. Red
#      controls: a copy with a fixed PRE_PUSH_TIER, no PRE_PUSH_REF (spec 206
#      R02), SKIP_PASSED=0, or `-u GIT_DIR` dropped no longer matches (R7 a-885 W4)
#   5. the state dir moves during a green pregate (agent-id-retire, SPL-2264)
#      -> PUSHED, read in the moved dir, whose log holds the gate's output
#      (R7 a-885 W1, W2; the red: GAVE-UP, green commit unpushed)
#   6. HEAD switches to an already-green commit during the pregate -> REFUSED
#      `HEAD moved during the pre-push gate`, the ungated sha not on origin
#      (R7 a-885 W3; the red: the ungated sha landed)
#   7. a tree without csi-spl-iac/run (not the spool tree) -> no gate run by
#      the worker, PUSHED (the hook lets such a tree through too)
#   8. a gate that leaves a `setsid sleep 600` behind (a leaked test stub,
#      SPL-8514) -> PUSHED, the sleep holds no fd on <state>/lock, `flock -n`
#      on it succeeds, status reads PUSHED, and the next push starts (no "a
#      push is already running"). The red on master (an fd 9 lock inherited
#      by the whole gate): the sleep held the lock, the next push refused
#   9. a worker SIGKILLed while it holds the lock -> the lock is free: its
#      holder process ends with it
#  10. the lane id reaches the gate slot (R7 a-052 W2, SPL-8958): with
#      _SPL_PUSH_GATE_AGENT=c-777 (the worker sets it from AGENT_ID, which it
#      unsets), the worker's own gate and the hook's gate inside the push each
#      see SPL_GATE_SLOT_AGENT=c-777 and no AGENT_ID. RED: a copy of the func
#      file without the SPL_GATE_SLOT_AGENT= words -> both gates see none.
#   Case 2 also checks the red gate's output reached the worker log (W2).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT SPL_PREPUSH_MODE SPL_PREPUSH_TIER

B="$T/origin.git" L="$T/lane" S="$T/state" PP="$T/pp"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
git -C "$L" config user.name lane; git -C "$L" config user.email "$EM"
mkdir -p "$L/csi-spl-iac" "$T/hooks"
# The stub gate: a full run plays the gate-slot wait and records the tree; a
# run with PRE_PUSH_SKIP_PASSED=1 on a recorded tree returns at once.
cat >"$L/csi-spl-iac/run" <<STUB
#!/bin/bash
if [ "\${STUB_IN_HOOK:-0}" = 0 ]; then
  case "\$(cat "$T/gate.mode" 2>/dev/null)" in
    retire) mv "$S" "\$(cat "$T/retire.to")" ;;
    switch) git -C .. switch -q --detach origin/master ;;
    leak) setsid sleep 600 </dev/null >/dev/null 2>&1 & echo "\$!" >"$T/leak.pid" ;;
  esac
fi
tree="\$(git rev-parse 'HEAD^{tree}')"
echo "call in_hook=\${STUB_IN_HOOK:-0}" >>"$T/gate.calls"
echo "slot_agent=\${SPL_GATE_SLOT_AGENT:-none} agent_id=\${AGENT_ID:-none} in_hook=\${STUB_IN_HOOK:-0}" >>"$T/gate.agent"
if [ "\${PRE_PUSH_SKIP_PASSED:-0}" = 1 ] && grep -qxF "\$tree" "\${PRE_PUSH_PASS:-/nonexistent}" 2>/dev/null; then
  echo "INFO pre-push: PASS -- this exact tree already passed every part above"; exit 0
fi
echo "slot-wait in_hook=\${STUB_IN_HOOK:-0}" >>"$T/gate.calls"
[ "\${STUB_IN_HOOK:-0}" = 1 ] && touch "$T/waited-in-hook"
[ "\$(cat "$T/gate.mode" 2>/dev/null)" = red ] && { echo "FATAL pre-push: 1 part(s) FAILED GATE-RED-MARKER"; exit 1; }
echo "\$tree" >>"\$PRE_PUSH_PASS"; echo "INFO pre-push: all parts PASSED -- safe to push"
STUB
chmod +x "$L/csi-spl-iac/run"
printf 'base\n' >"$L/base.txt"
git -C "$L" add --chmod=+x csi-spl-iac/run && git -C "$L" add base.txt && git -C "$L" "${G[@]}" commit -qm base && git -C "$L" push -q origin HEAD:master
git -C "$L" switch -q -c lane-branch
# The stub hook: the real hook's gate call (hooks/pre-push _pp_gate); a wait
# that ran inside it held the connection idle -> GitHub's drop, exit 141.
cat >"$T/hooks/pre-push" <<HOOK
#!/bin/bash
refs="\$(cat)"
grep -qvE '^[^ ]+ [^ ]+ refs/heads/wip/' <<<"\$refs" || exit 0
[ -x "\$(git rev-parse --show-toplevel)/csi-spl-iac/run" ] || exit 0
d="\${SPL_PREPUSH_LOG_DIR:-\${XDG_CACHE_HOME:-\$HOME/.cache}/csi-spl}"; mkdir -p "\$d"
echo "pre-push: running the deploy-gate"
( cd "\$(git rev-parse --show-toplevel)/csi-spl-iac" && STUB_IN_HOOK=1 PRE_PUSH_PASS="\$d/pre-push.tree.pass" PRE_PUSH_SKIP_PASSED=1 ./run -a do_check_pre_push ) \
  || { echo "pre-push: REFUSED -- the deploy-gate failed above."; exit 1; }
[ -e "$T/waited-in-hook" ] && { echo "Connection to ssh.github.com closed by remote host."; exit 141; }
exit 0
HOOK
chmod +x "$T/hooks/pre-push"
git -C "$L" config core.hooksPath "$T/hooks"

commit() { printf '%s\n' "$1" >"$L/$1.txt"; git -C "$L" add "$1.txt" && git -C "$L" "${G[@]}" commit -qm "$1"; }
run() { SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$S" FETCH_FRESH_MAX_AGE=0 SPOOL_ROOT="$T/spool" \
  SPL_PREPUSH_LOG_DIR="$PP" LAND_SLOT=0 "$@" 2>&1; }
verdict() {
  local out rc
  for _ in $(seq 1 120); do
    out="$(run PUSH_CMD=status)"; rc=$?
    [ "$rc" -ne 3 ] && { printf '%s\n' "$out"; return "$rc"; }
    sleep 0.5
  done
  printf 'TIMEOUT\n%s\n' "$out"; return 9
}
on_ref() { git --git-dir="$B" merge-base --is-ancestor "$1" "${2:-master}" 2>/dev/null; }
reset_gate() { rm -f "$T/gate.calls" "$T/waited-in-hook" "$S/status"; echo "${1:-ok}" >"$T/gate.mode"; }

# 1
reset_gate ok; commit one
run >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"; calls="$(cat "$T/gate.calls" 2>/dev/null)"
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_ref "$sha" && [ ! -e "$T/waited-in-hook" ] \
  && [ "$(grep -c '^slot-wait in_hook=0$' <<<"$calls")" -eq 1 ] && ! grep -q '^slot-wait in_hook=1' <<<"$calls" \
  && grep -qx 'call in_hook=1' <<<"$calls" \
  && pass "1. green gate -> PUSHED: the gate's slot wait ran once, before the push; the hook's run found the tree passed" \
  || fail "1. pregate (rc $vrc: $v | calls: $(tr '\n' ';' <<<"$calls") | log: $(tail -n 5 "$S/log"))"

# 2
reset_gate red; commit two; before="$(git --git-dir="$B" rev-parse master)"
run >/dev/null; v="$(verdict)"; vrc=$?
sha="$(git -C "$L" rev-parse HEAD)"; calls="$(cat "$T/gate.calls" 2>/dev/null)"
[ "$vrc" -eq 1 ] && grep -qx "REFUSED the pre-push gate failed on $sha, before the push (SPL-7697)" <<<"$v" \
  && grep -q GATE-RED-MARKER <<<"$v" && grep -q GATE-RED-MARKER "$S/log" && ! grep -q 'in_hook=1' <<<"$calls" && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] \
  && pass "2. control: a red gate -> REFUSED before the push, the gate's tail (status and log), the hook never ran, origin unchanged" \
  || fail "2. red gate (rc $vrc: $v | calls: $(tr '\n' ';' <<<"$calls"))"

# 3
reset_gate red
run PUSH_BRANCH=wip/c-999-pregate >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_ref "$sha" refs/heads/wip/c-999-pregate && [ ! -e "$T/gate.calls" ] \
  && pass "3. a wip/* ref (never gated by the hook) -> no gate run by the worker, PUSHED there" \
  || fail "3. wip (rc $vrc: $v | calls: $(cat "$T/gate.calls" 2>/dev/null | tr '\n' ';'))"

# 4
H="$PROJ_ROOT/src/bash/features/spawn-agents/hooks/pre-push" F="$PROJ_ROOT/src/bash/run/spl-push-master.func.sh"
# fn_body <file> <function> - the function's lines, joined across `\` continuations
fn_body() { sed -n "/^$2() {/,/^}/p" "$1" | sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}'; }
# gate_call <body> - the `env ... do_check_pre_push` words, one space apart
gate_call() { grep -oE 'env -u .*do_check_pre_push' <<<"$1" | tr -s ' \t' ' '; }
hb="$(fn_body "$H" _pp_gate)"
hcall="$(gate_call "$hb" | sed -e 's/PRE_PUSH_ONLY="\$1"/PRE_PUSH_ONLY=""/' -e 's/PRE_PUSH_SKIP_PASSED="\$2"/PRE_PUSH_SKIP_PASSED=1/' \
  -e 's/PRE_PUSH_LOG="\$_pp_log"/PRE_PUSH_LOG="$_pp_log_dir\/pre-push.log"/' -e 's/\$_pp_log_dir/$dir/g')"
hdef="$(sed -n 's/^_pp_log_dir="\(.*\)"$/\1/p' "$H")"
parity() {  # <func file> - 0 when its pregate call and log dir equal the hook's
  local wb wcall wdef
  wb="$(fn_body "$1" _spl_push_master_pregate_run)"
  wcall="$(gate_call "$wb")"
  wdef="$(sed -n 's/^  local dir="\(.*\)"$/\1/p' <<<"$wb")"
  [ -n "$hcall" ] && [ "$hcall" = "$wcall" ] && [ -n "$hdef" ] && [ "$hdef" = "$wdef" ]
}
grep -qE '^if _pp_gate "" 1; then' "$H" && grep -qxF '_pp_log="$_pp_log_dir/pre-push.log"' "$H" && parity "$F" \
  && pass "4. the worker's gate call is the hook's main one, value for value: $hcall" \
  || fail "4. env parity (hook [$hcall] '$hdef' vs worker [$(gate_call "$(fn_body "$F" _spl_push_master_pregate_run)")])"
for m in 's/PRE_PUSH_TIER="\$tier" /PRE_PUSH_TIER="fast" /' 's/ PRE_PUSH_REF="\$ref"//' 's/PRE_PUSH_SKIP_PASSED=1 /PRE_PUSH_SKIP_PASSED=0 /' 's/env -u GIT_DIR /env /'; do
  sed "$m" "$F" >"$T/mut.func.sh"
  ! cmp -s "$F" "$T/mut.func.sh" && ! parity "$T/mut.func.sh" && pass "4. red control: '$m' -> no longer the hook's call" || fail "4. red control '$m' still matches (or did not apply)"
done

# 5
reset_gate retire; commit five; sha="$(git -C "$L" rev-parse HEAD)"
TO="$T/retired/lifetime/push-master"; mkdir -p "${TO%/*}"; echo "$TO" >"$T/retire.to"
run >/dev/null
v="no status file in $TO"; vrc=9
for _ in $(seq 1 120); do
  if [ -f "$TO/status" ]; then
    v="$(SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$TO" PUSH_CMD=status 2>&1)"; vrc=$?
    [ "$vrc" -ne 3 ] && break
  fi
  sleep 0.5
done
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_ref "$sha" && [ ! -e "$S" ] \
  && grep -q 'all parts PASSED' "$TO/log" && grep -q 'state dir moved' "$TO/log" \
  && pass "5. state dir moved during a green pregate -> PUSHED, read in the moved dir; its log holds the gate's output" \
  || fail "5. retire (rc $vrc: $v | log: $(tail -n 6 "$TO/log" 2>/dev/null))"
mv "$TO" "$S"

# 6
reset_gate switch; commit six; sha="$(git -C "$L" rev-parse HEAD)"; before="$(git --git-dir="$B" rev-parse master)"
run >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 1 ] && grep -q "^REFUSED HEAD moved during the pre-push gate: $sha" <<<"$v" && ! on_ref "$sha" \
  && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] && ! grep -q 'in_hook=1' "$T/gate.calls" \
  && pass "6. HEAD switched during the pregate -> REFUSED before the push, the ungated sha not on origin" \
  || fail "6. switch (rc $vrc: $v)"
git -C "$L" switch -q lane-branch

# 7
reset_gate red; git -C "$L" rm -q csi-spl-iac/run && git -C "$L" "${G[@]}" commit -qm "no gate"; sha="$(git -C "$L" rev-parse HEAD)"
run >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_ref "$sha" && [ ! -e "$T/gate.calls" ] \
  && pass "7. a tree without csi-spl-iac/run -> no gate run by the worker, PUSHED" \
  || fail "7. no gate tree (rc $vrc: $v | calls: $(cat "$T/gate.calls" 2>/dev/null | tr '\n' ';'))"

# 8
git -C "$L" checkout -q HEAD~1 -- csi-spl-iac/run && git -C "$L" "${G[@]}" commit -qm "gate back"
reset_gate leak; rm -f "$T/leak.pid"; commit eight; sha="$(git -C "$L" rev-parse HEAD)"
trap 'kill "$(cat "$T/leak.pid" 2>/dev/null)" 2>/dev/null; rm -rf "$T"' EXIT
run >/dev/null; v="$(verdict)"; vrc=$?
lp="$(cat "$T/leak.pid" 2>/dev/null)"; held=0
for f in "/proc/$lp/fd/"*; do [ "$(readlink "$f" 2>/dev/null)" = "$S/lock" ] && held=$((held + 1)); done
reset_gate ok; commit nine
next="$(run)"; v2="$(verdict)"; vrc2=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && [ -n "$lp" ] && [ "$(cat "/proc/$lp/comm" 2>/dev/null)" = sleep ] \
  && [ "$held" -eq 0 ] && flock -n "$S/lock" true && ! grep -q 'already running' <<<"$next" \
  && [ "$vrc2" -eq 0 ] && grep -qx "PUSHED $(git -C "$L" rev-parse HEAD)" <<<"$v2" \
  && pass "8. a gate that leaves a setsid sleep behind -> PUSHED, the sleep holds no lock fd, the lock is free, the next push PUSHED" \
  || fail "8. leaked gate child (rc $vrc: $v | sleep ${lp:-none} lock fds $held | next: $next | rc2 $vrc2: $v2)"
[ -n "$lp" ] && kill "$lp" 2>/dev/null

# 9
W="$T/w9"; mkdir -p "$W"
bash -c 'source "$1" && PUSH_STATE="$2" && _spl_push_master_hold && : >"$2/held" && exec sleep 600' _ "$F" "$W" </dev/null >/dev/null 2>&1 & wp=$!
wait_event 10 test -e "$W/held"; ! flock -n "$W/lock" true; busy=$?
kill -9 "$wp" 2>/dev/null; wait "$wp" 2>/dev/null
wait_event 10 flock -n "$W/lock" true; free=$?
[ "$busy" -eq 0 ] && [ "$free" -eq 0 ] \
  && pass "9. the worker is SIGKILLed while its holder holds the lock -> the lock is free (the holder ends with it)" \
  || fail "9. killed worker (held while alive: $busy, free after the kill: $free)"

# 10
# agent10 <func file> - both gates' view of the lane id, one line each
agent10() {
  rm -f "$T/gate.agent" "$T/gate.calls" "$T/waited-in-hook"; echo ok >"$T/gate.mode"
  ( cd "$L" && unset AGENT_ID && PUSH_WT="$L" PUSH_STATE="$S" _SPL_PUSH_GATE_AGENT=c-777 SPL_PREPUSH_LOG_DIR="$T/pp10-$RANDOM" bash -c '
      source "$1" && _spl_push_master_pregate_run review/c-777-gate "$2/o10a" && _spl_push_master_git_push origin review/c-777-gate "$2/o10b" "$(git rev-parse HEAD)"' _ "$1" "$T" ) >/dev/null 2>&1
  cat "$T/gate.agent" 2>/dev/null
}
commit ten
want=$'slot_agent=c-777 agent_id=none in_hook=0\nslot_agent=c-777 agent_id=none in_hook=1'
got="$(agent10 "$F")"
[ "$got" = "$want" ] && pass "10. the lane id reaches both gates as SPL_GATE_SLOT_AGENT, AGENT_ID stays unset" \
  || fail "10. gate agent (got: $(tr '\n' ';' <<<"$got"))"
sed 's/ SPL_GATE_SLOT_AGENT="[^"]*"//' "$F" >"$T/mut10.func.sh"
got="$(agent10 "$T/mut10.func.sh")"
! cmp -s "$F" "$T/mut10.func.sh" && [ "$got" != "$want" ] && ! grep -q c-777 <<<"$got" \
  && pass "10. red control: without SPL_GATE_SLOT_AGENT neither gate sees the lane id" || fail "10. red control (got: $(tr '\n' ';' <<<"$got"))"

echo "spl-push-master-pregate: $fails failure(s)"
[ "$fails" -eq 0 ]
