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
#   4. the worker's gate env is the hook's: the same log-dir default and the
#      same PRE_PUSH_* names (else the hook misses the record and re-runs)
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
tree="\$(git rev-parse 'HEAD^{tree}')"
echo "call in_hook=\${STUB_IN_HOOK:-0}" >>"$T/gate.calls"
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
  && grep -q GATE-RED-MARKER <<<"$v" && ! grep -q 'in_hook=1' <<<"$calls" && [ "$(git --git-dir="$B" rev-parse master)" = "$before" ] \
  && pass "2. control: a red gate -> REFUSED before the push, the gate's tail, the hook never ran, origin unchanged" \
  || fail "2. red gate (rc $vrc: $v | calls: $(tr '\n' ';' <<<"$calls"))"

# 3
reset_gate red
run PUSH_BRANCH=wip/c-999-pregate >/dev/null; v="$(verdict)"; vrc=$?
[ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_ref "$sha" refs/heads/wip/c-999-pregate && [ ! -e "$T/gate.calls" ] \
  && pass "3. a wip/* ref (never gated by the hook) -> no gate run by the worker, PUSHED there" \
  || fail "3. wip (rc $vrc: $v | calls: $(cat "$T/gate.calls" 2>/dev/null | tr '\n' ';'))"

# 4
H="$PROJ_ROOT/src/bash/features/spawn-agents/hooks/pre-push" F="$PROJ_ROOT/src/bash/run/spl-push-master.func.sh"
hdef="$(sed -n 's/^_pp_log_dir="\(.*\)"$/\1/p' "$H")"
wdef="$(sed -n 's/^  local dir="\(.*\)"$/\1/p' "$F")"
hn="$(sed -n '/^_pp_gate() {/,/^}/p' "$H" | grep -oE 'PRE_PUSH_[A-Z_]+=' | sort -u | tr '\n' ' ')"
wn="$(sed -n '/^_spl_push_master_pregate() {/,/^}/p' "$F" | grep -oE 'PRE_PUSH_[A-Z_]+=' | sort -u | tr '\n' ' ')"
[ -n "$hdef" ] && [ "$hdef" = "$wdef" ] && [ -n "$hn" ] && [ "$hn" = "$wn" ] \
  && grep -q 'PRE_PUSH_PASS="$_pp_log_dir/pre-push.tree.pass"' "$H" && grep -q 'PRE_PUSH_PASS="$dir/pre-push.tree.pass"' "$F" \
  && pass "4. the worker's gate env is the hook's: log dir $hdef, names $hn" \
  || fail "4. env parity (hook '$hdef' [$hn] vs worker '$wdef' [$wn])"

echo "spl-push-master-pregate: $fails failure(s)"
[ "$fails" -eq 0 ]
