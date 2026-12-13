#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 206 F1 row R02 (SPL-7831): do_spl_push_master's own gate run
# before the push (_spl_push_master_pregate_run) tells the gate which ref it
# gates, the same way the hook does. A review/<x> push passes
# PRE_PUSH_REF=review (the gate keeps only its cheap parts and takes no gate
# slot, R01), a land on master passes PRE_PUSH_REF=master and the auto tier,
# any other branch PRE_PUSH_REF=other and the fast tier; SPL_PREPUSH_TIER set
# by hand still wins. A temp bare origin, a lane clone with a STUB gate at
# csi-spl-iac/run and the REAL pre-push hook: the stub records what each run
# got, plays the gate's review cut (a run that is not ref=review takes a slot;
# the real cut: check-pre-push-auto-tier.tst.sh) and keeps a tree-pass record
# keyed by tree, ref and tier, so the hook's run finds the worker's pass only
# when both passed the same ref and tier.
#   1. PUSH_BRANCH=review/<x> -> PUSHED there; the worker's run got ref=review
#      tier=fast and took no slot; the hook's run found that pass (the RED on
#      master: no ref passed, the review push took a gate slot)
#   2. master -> PUSHED; ref=master tier=auto, the land gate took its slot
#      once (the worker's), the hook found the pass
#   3. another branch -> ref=other tier=fast, as before
#   4. SPL_PREPUSH_TIER=full -> tier=full on review/<x> and on master
#   5. SPL_PREPUSH_TIER=fast on master -> still tier=auto in the worker's run
#      and the hook's: a hand tier may raise a land, never lower it (R7 g-525
#      W1; RED on 525fc7a97b: tier=fast reached the gate)
#   6. the ref is normalised once (R7 N1, N3): master, refs/heads/master,
#      main and refs/heads/main -> ref=master tier=auto and the land priority;
#      MASTER, Master, refs/heads/MASTER -> ref=other, no priority; full still
#      raises a land, fast and a bogus value are ignored with a log line
#      (RED on 525fc7a97b: refs/heads/master and main had no land priority)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT SPL_PREPUSH_MODE SPL_PREPUSH_TIER SPL_PREPUSH_OVERRIDE
for _v in $(compgen -v); do case "$_v" in PRE_PUSH_*) unset "$_v" ;; esac; done

B="$T/origin.git" L="$T/lane" S="$T/state" PP="$T/pp"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
git -C "$L" config user.name lane; git -C "$L" config user.email "$EM"
mkdir -p "$L/csi-spl-iac" "$T/hooks"
cat >"$L/csi-spl-iac/run" <<STUB
#!/bin/bash
key="\$(git rev-parse 'HEAD^{tree}') ref=\${PRE_PUSH_REF:-} tier=\${PRE_PUSH_TIER:-}"
echo "call ref=\${PRE_PUSH_REF:-} tier=\${PRE_PUSH_TIER:-} skip=\${PRE_PUSH_SKIP_PASSED:-}" >>"$T/gate.calls"
if [ "\${PRE_PUSH_SKIP_PASSED:-0}" = 1 ] && grep -qxF "\$key" "\${PRE_PUSH_PASS:-/nonexistent}" 2>/dev/null; then
  echo "pass-found" >>"$T/gate.calls"; exit 0
fi
[ "\${PRE_PUSH_REF:-}" = review ] || echo "slot" >>"$T/gate.calls"
echo "\$key" >>"\$PRE_PUSH_PASS"; exit 0
STUB
chmod +x "$L/csi-spl-iac/run"
printf 'base\n' >"$L/base.txt"
git -C "$L" add --chmod=+x csi-spl-iac/run && git -C "$L" add base.txt && git -C "$L" "${G[@]}" commit -qm base && git -C "$L" push -q --no-verify origin HEAD:master
git -C "$L" switch -q -c lane-branch
cp "$PROJ_ROOT/src/bash/features/spawn-agents/hooks/pre-push" "$T/hooks/pre-push"; chmod +x "$T/hooks/pre-push"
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
calls() { tr '\n' ';' <"$T/gate.calls" 2>/dev/null; }
# push <case> <branch|-> <want calls> [env...] - one push, its verdict and the gate's calls
push() {
  local c="$1" br="$2" want="$3" v vrc sha ref=master lbl="$2"; shift 3; [ "$br" = - ] && lbl=master
  rm -f "$T/gate.calls" "$S/status"; commit "c$c-${br//\//-}"; sha="$(git -C "$L" rev-parse HEAD)"
  [ "$br" = - ] || ref="refs/heads/$br"
  if [ "$br" = - ]; then run "$@" >/dev/null; else run PUSH_BRANCH="$br" "$@" >/dev/null; fi
  v="$(verdict)"; vrc=$?
  [ "$vrc" -eq 0 ] && grep -qx "PUSHED $sha" <<<"$v" && on_ref "$sha" "$ref" && [ "$(calls)" = "$want" ] \
    && pass "$c. $lbl ${*:-} -> PUSHED, gate calls: $want" \
    || fail "$c. $lbl ${*:-} (rc $vrc: $v | want calls: $want | got: $(calls) | log: $(tail -n 4 "$S/log" 2>/dev/null | tr '\n' ' '))"
}

# 1. review: the worker's run (ref=review, no slot), then the hook's run finds it
push 1 review/c-999-r02 "call ref=review tier=fast skip=1;call ref=review tier=fast skip=1;pass-found;"
# 2. master: ref=master tier=auto, one slot (the worker's run), the hook finds it
push 2 - "call ref=master tier=auto skip=1;slot;call ref=master tier=auto skip=1;pass-found;"
# 3. another branch: as before
push 3 lane-c-999-r02 "call ref=other tier=fast skip=1;slot;call ref=other tier=fast skip=1;pass-found;"
# 4. a hand tier wins on both
push 4 review/c-999-r02 "call ref=review tier=full skip=1;call ref=review tier=full skip=1;pass-found;" SPL_PREPUSH_TIER=full
push 4 - "call ref=master tier=full skip=1;slot;call ref=master tier=full skip=1;pass-found;" SPL_PREPUSH_TIER=full

# 5. a hand fast never lowers the land gate
push 5 - "call ref=master tier=auto skip=1;slot;call ref=master tier=auto skip=1;pass-found;" SPL_PREPUSH_TIER=fast

# 6. the worker's run alone, with a stub gate that records the land priority
W="$T/wt" WS="$T/wt-state"
mkdir -p "$W/csi-spl-iac" "$WS"
printf '#!/bin/bash\necho "ref=$PRE_PUSH_REF tier=$PRE_PUSH_TIER prio=$SPL_GATE_SLOT_PRIO" >"%s"\n' "$T/unit.seen" >"$W/csi-spl-iac/run"
chmod +x "$W/csi-spl-iac/run"
unit() {  # <branch> <want> [env...] - one _spl_push_master_pregate_run, the stub's line
  local br="$1" want="$2" got; shift 2; rm -f "$T/unit.seen"
  SNIPPET='_spl_push_master_pregate_run "$UB" "$UOUT"' in_orc PUSH_WT="$W" PUSH_STATE="$WS" UB="$br" UOUT="$T/unit.out" \
    SPL_PREPUSH_LOG_DIR="$PP" "$@" >"$T/unit.log" 2>&1
  got="$(cat "$T/unit.seen" 2>/dev/null)"
  [ "$got" = "$want" ] && pass "6. $br ${*:-} -> $want" || fail "6. $br ${*:-} (want '$want' got '$got')"
}
for b in master refs/heads/master main refs/heads/main; do unit "$b" "ref=master tier=auto prio=land"; done
for b in MASTER Master refs/heads/MASTER; do unit "$b" "ref=other tier=fast prio="; done
unit refs/heads/master "ref=master tier=full prio=land" SPL_PREPUSH_TIER=full
unit refs/heads/main "ref=master tier=auto prio=land" SPL_PREPUSH_TIER=fast
grep -q 'SPL_PREPUSH_TIER=fast ignored on a land on master' "$T/unit.log" \
  && pass "6. the ignored fast is logged" || fail "6. the ignored fast is not logged ($(tr '\n' ' ' <"$T/unit.log"))"
unit master "ref=master tier=auto prio=land" SPL_PREPUSH_TIER=bogus

echo "spl-push-master-review-ref: $fails failure(s)"
[ "$fails" -eq 0 ]
