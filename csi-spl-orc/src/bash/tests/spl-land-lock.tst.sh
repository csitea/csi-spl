#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land lock (SPL-8236, cnf env.prepush.land_concurrency): N lands
# of one box at a time (SPL-8302, cnf env.prepush.land_concurrency_by_box, 1 for
# a box not listed). do_spl_push_master's worker on a temp bare origin whose
# master carries a cnf with land_concurrency 1, two lane clones and a stub
# pre-push hook (the check) whose mode a file per lane selects.
#   1. the setting: read from origin/master's cnf (1); LAND_CONCURRENCY wins
#      (0); no cnf on master reads 0; 3 reads 1 with a WARN
#   2. two concurrent land pushes: A claims at its first try and its check
#      holds; B claims behind it and waits ("waiting for the land slot"), its
#      check never starts meanwhile; A lands and releases (why: pushed), then
#      B lands on its first try, rebased onto A: master is A then B
#   3. a dead holder: A's worker and its check are killed while A holds; B
#      waits, then lands once A's claim reached its cap; A's claim has no done
#   4. off: LAND_CONCURRENCY=0, or a master with no cnf: a live claim on the
#      remote, no wait; a review/ branch never claims
#   5. per box: master's cnf gives the box 3 (land_concurrency_by_box, by box
#      name): 3 land pushes of that box claim, and their 3 checks run at the
#      same time; all 3 land. (2 claims of one box under 1: case 2.)
#      RED CONTROL: SPL_LAND_LOCK_LIB=<spl-push-master.func.sh before SPL-8302>
#      with SPL_LAND_SLOT_LIB=<spl-land-slot.func.sh before SPL-8302> -> 5
#      FAILS (one check at a time).
#   6. N > PUSH_RETRIES (R7 c-734 W2): the 3 lanes of the box again, with
#      PUSH_RETRIES=1, their checks held on one base and released together:
#      every lane lands, as each refusal by a moved master raises the tries
#      while its claim holds. RED CONTROL: SPL_LAND_LOCK_LIB=<spl-push-master.func.sh
#      before this fix> -> 1 PUSHED, 2 "GAVE-UP ... moved during each of 1 pushes".
#   RED CONTROL: SPL_LAND_LOCK_LIB=<spl-push-master.func.sh before SPL-8236>
#   -> 1, 2 and 3 FAIL (no _spl_push_master_land_conc; B never waits, its check
#   runs while A's holds).
#------------------------------------------------------------------------------
# test-timeout: 300
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT LAND_SLOT LAND_SLOT_AFTER LAND_SLOT_CAP_S \
  LAND_SLOT_CAP_MIN LAND_SLOT_POLL_S LAND_SLOT_WAIT_MAX_S LAND_SLOT_NOW LAND_SLOT_CMD \
  LAND_SLOT_AGENT LAND_SLOT_SEQ LAND_SLOT_REMOTE LAND_CONCURRENCY PUSH_LAND_CONC LAND_SLOT_BOX_CAPS
export IN_ORC_RUN="spl-push-master spl-land-slot"
if [ -n "${SPL_LAND_LOCK_LIB:-}" ]; then
  # the red control: the worker under test is that copy, in place of the tree's
  mkdir -p "$T/orc/src/bash/run" "$T/orc/src/bash/features/spawn-agents"
  cp -r "$PROJ_ROOT/lib" "$T/orc/"; cp -r "$PROJ_ROOT/src/bash/features/spawn-agents/scripts" "$PROJ_ROOT/src/bash/features/spawn-agents/lib" "$T/orc/src/bash/features/spawn-agents/"
  cp "${SPL_LAND_SLOT_LIB:-$PROJ_ROOT/src/bash/run/spl-land-slot.func.sh}" "$T/orc/src/bash/run/spl-land-slot.func.sh"; cp "$SPL_LAND_LOCK_LIB" "$T/orc/src/bash/run/spl-push-master.func.sh"
  PROJ_ROOT="$T/orc"
fi

B="$T/origin.git"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
CNF=csi-spl-cnf/csi-spl/all.env.yaml
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/seed" 2>/dev/null
mkdir -p "$T/seed/${CNF%/*}"
printf 'env:\n  prepush:\n    gate_slots: 2\n    land_concurrency: 1 # one at a time\n' >"$T/seed/$CNF"
git -C "$T/seed" add "$CNF" && git -C "$T/seed" "${G[@]}" commit -qm base && git -C "$T/seed" push -q origin HEAD:master
for r in lane-a lane-b lane-c; do
  git "${G[@]}" clone -q "$B" "$T/$r" 2>/dev/null
  git -C "$T/$r" config user.name lane; git -C "$T/$r" config user.email "$EM"
  git -C "$T/$r" switch -q -c "$r-branch"
done
mkdir -p "$T/hooks"
# mode.<lane>: ok | hold (writes worker.<lane> = the push worker's pid, then
# holds until release.<lane>, 90 s cap). A push of land-slot refs only goes through.
cat >"$T/hooks/pre-push" <<EOF
#!/bin/bash
refs="\$(cat)"
grep -qv ' refs/land-slot/' <<<"\$refs" || exit 0
lane="\$(basename "\$PWD")"
echo "\$lane start \$(date +%s)" >>"$T/hook.calls"
if [ "\$(cat "$T/mode.\$lane" 2>/dev/null)" = hold ]; then
  ps -o ppid= -p "\$PPID" | tr -d ' ' >"$T/worker.\$lane"
  for _ in \$(seq 1 900); do [ -e "$T/release.\$lane" ] && break; sleep 0.1; done
fi
echo "\$lane end \$(date +%s)" >>"$T/hook.calls"
exit 0
EOF
chmod +x "$T/hooks/pre-push"
for r in seed lane-a lane-b lane-c; do git -C "$T/$r" config core.hooksPath "$T/hooks"; done
git -C "$T/seed" config user.name lane; git -C "$T/seed" config user.email "$EM"
TB="box-$(printf tb | sha256sum | cut -c1-8)"

commit() { printf '%s\n' "$2" >"$T/$1/$2.txt"; git -C "$T/$1" add "$2.txt" && git -C "$T/$1" "${G[@]}" commit -qm "$2"; }
run() {
  local l="$1"; shift
  SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$T/$l" PUSH_STATE_DIR="$T/state-$l" FETCH_FRESH_MAX_AGE=0 \
    SPOOL_ROOT="$T/spool" AGENT_ID="$l" SPOOL_BOX_TAG=tb LAND_SLOT_POLL_S=1 "$@" 2>&1
}
st() { run "$1" PUSH_CMD=status >/dev/null; [ "$?" -ne 3 ]; }
verdict() { wait_event "${2:-90}" st "$1"; run "$1" PUSH_CMD=status; }
on_origin() { git --git-dir="$B" merge-base --is-ancestor "$1" master 2>/dev/null; }
logged() { grep -q "$2" "$T/state-$1/log" 2>/dev/null; }
ref_on_origin() { git --git-dir="$B" rev-parse -q --verify "$1" >/dev/null; }
msg_of() { git --git-dir="$B" log -1 --format=%B "$1" 2>/dev/null; }
top_claim() { git --git-dir="$B" for-each-ref --format='%(refname:lstrip=2)' refs/land-slot/ | awk '/^[0-9][0-9][0-9][0-9][0-9][0-9]$/ && $0 > t { t = $0 } END { print t }'; }
conc() { SNIPPET='cd "$WT" && _spl_push_master_land_conc origin' in_orc WT="$T/$1" "${@:2}" 2>&1; }
resync() { git -C "$T/$1" fetch -q origin && git -C "$T/$1" "${G[@]}" rebase -q origin/master; }

# 1. the setting
[ "$(conc lane-a)" = 1 ] && pass "1. origin/master's cnf: land_concurrency 1" || fail "1. cnf: '$(conc lane-a)'"
[ "$(conc lane-a LAND_CONCURRENCY=0)" = 0 ] && pass "1. LAND_CONCURRENCY=0 wins over the cnf" || fail "1. env: '$(conc lane-a LAND_CONCURRENCY=0)'"
git "${G[@]}" init -q --bare "$T/nocnf.git"; git -C "$T/seed" push -q "$T/nocnf.git" "$(git -C "$T/seed" commit-tree "$(git -C "$T/seed" mktree </dev/null)" -m empty):refs/heads/master"
git "${G[@]}" clone -q "$T/nocnf.git" "$T/nocnf" 2>/dev/null
[ "$(conc nocnf)" = 0 ] && pass "1. no cnf on master: 0 (off)" || fail "1. no cnf: '$(conc nocnf)'"
out="$(conc lane-a LAND_CONCURRENCY=3)"
[ "$(tail -n 1 <<<"$out")" = 1 ] && grep -q 'WARN land_concurrency 3: only 1 is supported' <<<"$out" \
  && pass "1. 3 reads 1, with a WARN" || fail "1. 3: $out"

# 2. two concurrent land pushes
echo hold >"$T/mode.lane-a"; : >"$T/hook.calls"; commit lane-a a1
run lane-a >/dev/null
wait_event 60 test -s "$T/worker.lane-a"
seqa="$(top_claim)"
[ -n "$seqa" ] && grep -qx "agent: lane-a@$TB" <<<"$(msg_of "refs/land-slot/$seqa")" && logged lane-a "in line as land slot $seqa" \
  && pass "2. A claimed the land lock at its first try ($seqa), before its check" || fail "2. A claim ($seqa): $(cat "$T/state-lane-a/log")"
commit lane-b b1
run lane-b >/dev/null
wait_event 60 logged lane-b "waiting for the land slot $seqa (lane-a@tb" && ! grep -q '^lane-b ' "$T/hook.calls" \
  && pass "2. B waits in line while A holds; B's check never started" || fail "2. B wait: $(cat "$T/state-lane-b/log") | $(cat "$T/hook.calls")"
seqb="$(top_claim)"
[ "$seqb" != "$seqa" ] && grep -qx "agent: lane-b@$TB" <<<"$(msg_of "refs/land-slot/$seqb")" \
  && pass "2. B holds its own place behind A ($seqb)" || fail "2. B claim: $seqb"
touch "$T/release.lane-a"
va="$(verdict lane-a)"; vb="$(verdict lane-b)"
sha_a="$(git -C "$T/lane-a" rev-parse HEAD)"; sha_b="$(git -C "$T/lane-b" rev-parse HEAD)"
grep -qx "PUSHED $sha_a" <<<"$va" && on_origin "$sha_a" && pass "2. A lands" || fail "2. A verdict: $va"
ref_on_origin "refs/land-slot/$seqa-done" && grep -qx 'why: pushed' <<<"$(msg_of "refs/land-slot/$seqa-done")" \
  && pass "2. A released the lock on PUSHED" || fail "2. A release: $(tail -n 5 "$T/state-lane-a/log")"
order="$(git --git-dir="$B" log --format=%s master | grep -E '^(a1|b1)$' | tr '\n' ' ')"
astop="$(awk '$1 == "lane-a" && $2 == "end" { print $3 }' "$T/hook.calls")"
bstart="$(awk '$1 == "lane-b" && $2 == "start" { print $3; exit }' "$T/hook.calls")"
grep -qx "PUSHED $sha_b" <<<"$vb" && grep -qx 'tries=1' <<<"$vb" && [ "$order" = "b1 a1 " ] && [ "${bstart:-0}" -ge "${astop:-9999999999}" ] \
  && pass "2. then B lands on its first try, its check after A's: master is A then B" || fail "2. B verdict ($order, A end $astop, B start $bstart): $vb"
ref_on_origin "refs/land-slot/$seqb-done" && pass "2. B released its claim too" || fail "2. B release"

# 3. a dead holder
rm -f "$T/worker.lane-a" "$T/release.lane-a"; resync lane-a; resync lane-b
commit lane-a a2
run lane-a LAND_SLOT_CAP_S=8 >/dev/null
wait_event 60 test -s "$T/worker.lane-a"
seq3="$(top_claim)"; at3="$(msg_of "refs/land-slot/$seq3" | sed -n 's/^at: //p')"
wpid="$(cat "$T/worker.lane-a")"; hpid="$(pgrep -P "$(pgrep -P "$wpid" git | head -n 1)" 2>/dev/null | head -n 1)" # sigpipe-ok: small lists
kill -9 "$wpid" 2>/dev/null; [ -n "$hpid" ] && kill "$hpid" 2>/dev/null
wait_event 10 bash -c "! kill -0 $wpid 2>/dev/null"
commit lane-b b3
run lane-b >/dev/null
wait_event 30 logged lane-b "waiting for the land slot $seq3 (lane-a@tb" && pass "3. B waits for dead A's claim $seq3" || fail "3. wait: $(cat "$T/state-lane-b/log")"
vb="$(verdict lane-b)"; t3="$(awk '$1 == "lane-b" && $2 == "start" { t = $3 } END { print t }' "$T/hook.calls")"
grep -q '^PUSHED ' <<<"$vb" && [ "${at3:-0}" -gt 0 ] && [ "$t3" -ge $((at3 + 8)) ] && ! ref_on_origin "refs/land-slot/$seq3-done" \
  && pass "3. A never released; B's check ran at A's cap (at $at3 + 8 <= $t3) and B landed" || fail "3. dead holder ($at3 / $t3): $vb"
touch "$T/release.lane-a"

# 4. off
echo ok >"$T/mode.lane-a"; resync lane-b
slot_claim() { SNIPPET='cd "$WT" && do_spl_land_slot' in_orc WT="$T/seed" SPOOL_BOX_TAG=tb LAND_SLOT_CMD=claim LAND_SLOT_AGENT=ghost@tb LAND_SLOT_CAP_S=600 DRY_RUN=0 >/dev/null 2>&1; }
slot_claim; seq4="$(top_claim)"
commit lane-b b4
run lane-b LAND_CONCURRENCY=0 >/dev/null; vb="$(verdict lane-b 30)"
grep -q '^PUSHED ' <<<"$vb" && ! logged lane-b 'waiting for the land slot' && ! logged lane-b 'in line as' \
  && pass "4. LAND_CONCURRENCY=0: no claim, no wait while $seq4 is live" || fail "4. off: $vb"
commit lane-b b5
run lane-b PUSH_BRANCH=review/x >/dev/null; vb="$(verdict lane-b 30)"
grep -q '^PUSHED ' <<<"$vb" && ! logged lane-b 'waiting for the land slot' && [ "$(top_claim)" = "$seq4" ] \
  && pass "4. a review/ branch: no claim, no wait" || fail "4. review: $vb"
git -C "$T/nocnf" config user.name lane; git -C "$T/nocnf" config user.email "$EM"; git -C "$T/nocnf" config core.hooksPath "$T/hooks"
git -C "$T/nocnf" switch -q -c nocnf-branch
git -C "$T/seed" push -q "$T/nocnf.git" "refs/land-slot/$seq4:refs/land-slot/$seq4" 2>/dev/null
commit nocnf n1
run nocnf >/dev/null; vn="$(verdict nocnf 30)"
grep -q '^PUSHED ' <<<"$vn" && ! logged nocnf 'waiting for the land slot' && ! logged nocnf 'in line as' \
  && pass "4. a master with no cnf: no claim, no wait" || fail "4. no cnf: $vn"

# 5. per box: 3 lands of one box at once
SNIPPET='cd "$WT" && do_spl_land_slot' in_orc WT="$T/seed" SPOOL_BOX_TAG=tb LAND_SLOT_CMD=release LAND_SLOT_SEQ="$seq4" DRY_RUN=0 >/dev/null 2>&1
git -C "$T/seed" fetch -q origin && git -C "$T/seed" reset -q --hard origin/master
printf '    land_concurrency_by_box:\n      tb: 3 # this test box, by name\n' >>"$T/seed/$CNF"
git -C "$T/seed" add "$CNF" && git -C "$T/seed" "${G[@]}" commit -qm 'cnf: tb 3' && git -C "$T/seed" push -q origin HEAD:master
rm -f "$T"/release.lane-* "$T"/worker.lane-*; : >"$T/hook.calls"
for l in lane-a lane-b lane-c; do echo hold >"$T/mode.$l"; resync "$l"; commit "$l" "per-box-${l#lane-}"; run "$l" >/dev/null; done
started() { [ "$(awk '$2 == "start" { n++ } END { print n + 0 }' "$T/hook.calls")" -ge 3 ]; }
if wait_event 60 started && ! grep -q ' end ' "$T/hook.calls"; then
  pass "5. N=3 for the box: 3 land pushes of it run their checks at the same time"
else
  fail "5. per box: $(cat "$T/hook.calls") | $(cat "$T/state-lane-c/log")"
fi
logged lane-a '3 of this box at a time' && pass "5. the claim line names the box's 3" || fail "5. log: $(grep 'land lock' "$T/state-lane-a/log")"
touch "$T/release.lane-a" "$T/release.lane-b" "$T/release.lane-c"
ok5=0; for l in lane-a lane-b lane-c; do v="$(verdict "$l" 120)"; grep -q '^PUSHED ' <<<"$v" && ok5=$((ok5 + 1)); done
[ "$ok5" = 3 ] && pass "5. all 3 land" || fail "5. landed $ok5 of 3"

# 6. N > PUSH_RETRIES (R7 c-734 W2): 3 lands of the box gate on one base, 1 try each by default
rm -f "$T"/release.lane-* "$T"/worker.lane-*; : >"$T/hook.calls"
for l in lane-a lane-b lane-c; do resync "$l"; commit "$l" "retry-${l#lane-}"; run "$l" PUSH_RETRIES=1 >/dev/null; done
if wait_event 60 started && ! grep -q ' end ' "$T/hook.calls"; then
  pass "6. setup: 3 checks of the box held at once on one base"
else
  fail "6. setup: $(cat "$T/hook.calls")"
fi
touch "$T/release.lane-a" "$T/release.lane-b" "$T/release.lane-c"
ok6=0; v6=""; for l in lane-a lane-b lane-c; do v="$(verdict "$l" 120)"; v6+="$l: $(head -n 1 <<<"$v") | "; grep -q '^PUSHED ' <<<"$v" && ok6=$((ok6 + 1)); done
[ "$ok6" = 3 ] && pass "6. PUSH_RETRIES=1, N=3: every lane lands (tries grow with the claims holding)" || fail "6. landed $ok6 of 3: $v6"
grep -qs 'land lock: [0-9]* other claim(s) hold now; tries 1 -> ' "$T"/state-lane-*/log \
  && pass "6. the log names the raised tries" || fail "6. no raised-tries line"

echo "-- spl-land-lock.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
