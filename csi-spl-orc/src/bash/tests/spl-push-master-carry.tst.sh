#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a push to master refused non-fast-forward after a PASSed gate keeps
# that PASS on its next try, with no new gate, when the rebase is clean, the
# range is the same patch and master's new commits share no path with the
# range (SPL-9020, spec 206 section 4f). SPL-8956 took 6 refusals over 2 push
# runs, every gate PASS, each refusal a new ~45 min gated run (c-934, n=1).
# A temp bare origin, a lane clone with a stub gate at csi-spl-iac/run (one
# `full` line per run that did not skip) and a stub hook that does what the
# real one does: a carried push passes (_spl_push_master_carried of the
# func file), else the gate with PRE_PUSH_SKIP_PASSED=1. The stub gate,
# outside the hook, lands a commit on origin master from a second clone once
# (MOVE), so the worker's first push is refused non-fast-forward.
#   1. master moves by a commit on another path -> PUSHED after ONE gate run,
#      the log names the carry and the master sha it rebased onto, the
#      status says carried=1, the hook ran no gate. RED on origin/master: the
#      gate ran twice
#   2. master moves by a commit on a path of the range (far from the lane's
#      line: a clean rebase, the same patch) -> a new gated run, PUSHED, the
#      status says `no-carry: ... touch a path of the range: shared.txt`
#   3. master moves next to the lane's line in that file (a clean rebase, a
#      new patch) -> a new gated run, `no-carry: the rebased range is another
#      patch`
#   4. PUSH_CARRY_MAX=0 -> a disjoint move still gates again (the bound)
#   5. _spl_push_master_carry_why on its own: a disjoint move -> nothing; a
#      range whose content changed over a disjoint move -> another patch; a
#      gated base that is not an ancestor -> named
#   6. _spl_push_master_carried, the hook's check: true only for the marked
#      push (token + held lock) of the carried sha with HEAD on it; false
#      unmarked, for another sha on the master line, with no carry file
#   7. the real hook asks _spl_push_master_carried before its main gate run
#   8. as 1, and another lane's fetch moves this clone's origin/master DURING
#      the gate (the worktrees of a box share their refs, SPL-9319) -> still
#      ONE gate run, carried, and pushes.log holds <moved master>..<sha>. RED
#      when the worker reads its base after the gate: `no carry ... another
#      patch`, two gate runs
#   9. as 2 and 3 with that fetch -> still a new gated run, each with its own
#      true reason
#  10. the first push of a review/ ref with that fetch -> pushes.log holds the
#      base the range was rebased onto, not the master that moved meanwhile
#  11. the REAL hook's non-fast-forward guard (cut from hooks/pre-push) runs
#      first in the stub hook; master moves during the gate and the new sha
#      is NOT in this clone: git hands the ref to the hook, the hook refuses
#      in its own words and git prints no [rejected] (SPL-9399) -> the worker
#      retries, carries the PASS (1 gate run) and pushes. RED on origin/master:
#      `REFUSED push of <sha> (the hook or a rule said no)`, no retry
#  12. controls: the hook refuses for another reason (an R7 review line, a
#      red deploy-gate) -> still REFUSED, one push, no retry
#  13. _spl_push_master_moved on its own: the hook's would-drop line is a
#      move; its delete and cannot-be-resolved lines are not; a would-drop
#      line followed by a later hook refusal (a test's text) is not
#  14. the REAL hook, a carried pass and migrations (SPL-10057): the lane adds
#      0446, master gets 0447 during the gate -> REFUSED in one line naming
#      the file and 0447, nothing lands. RED on origin/master: PUSHED, 0446
#      below 0447 (8cec2358e1 landed so)
#  15. control: the lane adds 0448, master moves on another path -> carried,
#      PUSHED on 1 gate run
#  16. ppm_check on its own: a number of master's or below, or twice in the
#      push -> refused; a hole, an edit of an old file, no migration, a
#      review branch -> nothing said
#  17. as 1 under the land lock, and the gate outlasts the cap of the lane's
#      place in line (SPL-10176): it takes a new place and still keeps its
#      PASS -> ONE gate run, carried, both numbers in the log
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR PUSH_CARRY_MAX \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT SPL_PREPUSH_MODE SPL_PREPUSH_TIER PUSH_CARRY_FROM PUSH_CARRIES

F="${CARRY_FUNC_FILE:-$PROJ_ROOT/src/bash/run/spl-push-master.func.sh}"
H="${CARRY_HOOK_FILE:-$PROJ_ROOT/src/bash/features/spawn-agents/hooks/pre-push}"
B="$T/origin.git" L="$T/lane" O="$T/other" S="$T/state" PP="$T/pp"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
git -C "$L" config user.name lane; git -C "$L" config user.email "$EM"
mkdir -p "$L/csi-spl-iac" "$T/hooks"
# MOVE: "<file> <line>" lands one commit that rewrites that line of <file> on
# origin master from the other clone, once, while the worker's gate runs.
cat >"$T/move.sh" <<MOVE
#!/bin/bash
read -r f n <"$T/move" || exit 0
rm -f "$T/move"
git -C "$O" pull -q --rebase origin master
if [ -f "$O/\$f" ]; then sed -i "\${n}s/.*/master-\$n/" "$O/\$f"; else echo "master" >"$O/\$f"; fi
git -C "$O" add "\$f" && git -C "$O" -c user.name=lane -c user.email=$EM commit -qm "master moves \$f" && git -C "$O" push -q origin HEAD:master
git -C "$O" rev-parse HEAD >"$T/moved.sha"
[ ! -e "$T/outlast" ] || { t=\$(date +%s); while [ "\$(date +%s)" -lt \$((t + 2)) ]; do sleep 0.2; done; }
[ ! -e "$T/fetch-too" ] || git -C "$L" fetch -q origin master
MOVE
chmod +x "$T/move.sh"
cat >"$L/csi-spl-iac/run" <<STUB
#!/bin/bash
tree="\$(git rev-parse 'HEAD^{tree}')"
if [ "\${PRE_PUSH_SKIP_PASSED:-0}" = 1 ] && grep -qxF "\$tree" "\${PRE_PUSH_PASS:-/nonexistent}" 2>/dev/null; then
  echo "INFO pre-push: PASS -- this exact tree already passed every part above"; exit 0
fi
echo "full in_hook=\${STUB_IN_HOOK:-0}" >>"$T/gate.calls"
[ "\${STUB_IN_HOOK:-0}" = 0 ] && "$T/move.sh"
echo "\$tree" >>"\$PRE_PUSH_PASS"; echo "INFO pre-push: all parts PASSED -- safe to push"
STUB
chmod +x "$L/csi-spl-iac/run"
seq 1 30 | sed 's/^/line-/' >"$L/shared.txt"
M=csi-spl-rdb/src/sql/postgres/spool-hub; mkdir -p "$L/$M"; echo "select 1;" >"$L/$M/0445_base.sql"
git -C "$L" add --chmod=+x csi-spl-iac/run && git -C "$L" add shared.txt "$M" && git -C "$L" "${G[@]}" commit -qm base && git -C "$L" push -q origin HEAD:master
git "${G[@]}" clone -q "$B" "$O" 2>/dev/null
git -C "$L" switch -q -c lane-branch
# The stub hook, as the real one: the carried push passes, else the gate.
cat >"$T/hooks/pre-push" <<HOOK
#!/bin/bash
refs="\$(cat)"
grep -qv ' refs/land-slot/' <<<"\$refs" || exit 0
if [ -e "$T/real-guard" ]; then printf '%s\n' "\$refs" | bash "$T/nff-guard.sh" "\$1" || exit 1; fi
if [ -s "$T/hook-refuse" ]; then cat "$T/hook-refuse" >&2; exit 1; fi
. "$F"
if declare -F _spl_push_master_carried >/dev/null && _spl_push_master_carried "\$refs"; then echo "hook carried" >>"$T/hook.calls"; exit 0; fi
echo "hook gate" >>"$T/hook.calls"
d="\${SPL_PREPUSH_LOG_DIR:-\${XDG_CACHE_HOME:-\$HOME/.cache}/csi-spl}"; mkdir -p "\$d"
( cd "\$(git rev-parse --show-toplevel)/csi-spl-iac" && STUB_IN_HOOK=1 PRE_PUSH_PASS="\$d/pre-push.tree.pass" PRE_PUSH_SKIP_PASSED=1 ./run -a do_check_pre_push ) \
  || { echo "pre-push: REFUSED -- the deploy-gate failed above."; exit 1; }
HOOK
chmod +x "$T/hooks/pre-push"
git -C "$L" config core.hooksPath "$T/hooks"

run() { SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$S" FETCH_FRESH_MAX_AGE=0 SPOOL_ROOT="$T/spool" \
  SPL_PREPUSH_LOG_DIR="$PP" LAND_SLOT=0 LAND_CONCURRENCY=0 LAND_TRAIN=0 "$@" 2>&1; }
verdict() {
  local out rc
  for _ in $(seq 1 120); do
    out="$(run PUSH_CMD=status)"; rc=$?
    [ "$rc" -ne 3 ] && { printf '%s\n' "$out"; return "$rc"; }
    sleep 0.5
  done
  printf 'TIMEOUT\n%s\n' "$out"; return 9
}
on_master() { git --git-dir="$B" merge-base --is-ancestor "$1" master 2>/dev/null; }
# round <move file> <move line> <lane line> [env...] - a new lane commit that
# rewrites <lane line> of shared.txt (0: a new file of its own), then one push
round() {
  local mv="$1 $2" ll="$3"; shift 3
  rm -f "$T/gate.calls" "$T/hook.calls" "$T/moved.sha" "$S/status" "$S/log"
  rm -f "$T/move"; [ "${mv%% *}" = - ] || echo "$mv" >"$T/move"
  git -C "$L" pull -q --rebase origin master 2>/dev/null
  if [ "$ll" = 0 ]; then R=$((R + 1)); local lf="${LANE_FILE:-lane-$R.txt}"; echo "lane $R" >"$L/$lf"; git -C "$L" add "$lf"
  else sed -i "${ll}s/.*/lane-$ll-$RANDOM/" "$L/shared.txt"; git -C "$L" add shared.txt; fi
  git -C "$L" "${G[@]}" commit -qm "lane round"
  run "$@" >/dev/null; V="$(verdict)"; VRC=$?
  SHA="$(git -C "$L" rev-parse HEAD)"; FULL="$(grep -c '^full in_hook=0$' "$T/gate.calls" 2>/dev/null)"
  HG="$(grep -c '^hook gate$' "$T/hook.calls" 2>/dev/null)"; MOVED="$(cat "$T/moved.sha" 2>/dev/null)"
}
R=0

# 1
round "other-1.txt" 1 0
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && on_master "$SHA" && [ "$FULL" = 1 ] && [ "$HG" = 1 ] \
  && grep -q '^tries=2$' <<<"$V" && grep -qx "carried=1 last onto=$MOVED" <<<"$V" \
  && grep -qE "carry 1/3: the gate pass of [0-9a-f]{12} carried onto $SHA \(rebased onto $MOVED" "$S/log" \
  && grep -qx 'hook carried' "$T/hook.calls" && ! grep -q 'in_hook=1' "$T/gate.calls" \
  && pass "1. master moved by a disjoint commit -> one rebase + push on the first gate's PASS: 1 gate run, carried onto $MOVED" \
  || fail "1. disjoint move (rc $VRC: $V | full=$FULL hook-gates=$HG moved=$MOVED | log: $(grep -E 'carry|try' "$S/log" | tail -n 6 | tr '\n' ';'))"

# 2
round shared.txt 28 2
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && on_master "$SHA" && [ "$FULL" = 2 ] \
  && grep -qx "no-carry: master's new commits [0-9a-f]\{12\}\.\.[0-9a-f]\{12\} touch a path of the range: shared.txt (onto $MOVED)" <<<"$V" \
  && grep -q "no carry onto $MOVED: master's new commits" "$S/log" \
  && pass "2. master moved by a commit on the range's path (clean rebase, same patch) -> a new gated run (2), the reason in the status" \
  || fail "2. shared path (rc $VRC: $V | full=$FULL)"

# 3
round shared.txt 12 10
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && on_master "$SHA" && [ "$FULL" = 2 ] \
  && grep -q "^no-carry: the rebased range is another patch (patch-id" <<<"$V" \
  && pass "3. master moved next to the lane's line (clean rebase, another patch) -> a new gated run (2), 'another patch' in the status" \
  || fail "3. patch changed (rc $VRC: $V | full=$FULL)"

# 4
round "other-4.txt" 1 0 PUSH_CARRY_MAX=0
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && [ "$FULL" = 2 ] \
  && grep -q "^no-carry: 0 carries this turn already (PUSH_CARRY_MAX)" <<<"$V" \
  && pass "4. PUSH_CARRY_MAX=0 -> a disjoint move gates again (the bound holds)" \
  || fail "4. bound (rc $VRC: $V | full=$FULL)"

# 5
U="$T/u"; git "${G[@]}" init -q "$U"
uc() { echo "$2" >"$U/$1"; git -C "$U" add "$1"; git -C "$U" "${G[@]}" commit -qm "$1"; git -C "$U" rev-parse HEAD; }
b0="$(uc base.txt b)"; git -C "$U" switch -q -c lane
a1="$(uc lane.txt one)"; git -C "$U" switch -q master; b1="$(uc master.txt m)"
git -C "$U" switch -q -c lane2 "$b1"; a2="$(uc lane.txt one)"; a3="$(uc lane.txt two)"
w_same="$(cd "$U" && bash -c '. "$1"; _spl_push_master_carry_why "$2" "$3" "$4" "$5"' _ "$F" "$b0" "$a1" "$b1" "$a2")"; r_same=$?
w_patch="$(cd "$U" && bash -c '. "$1"; _spl_push_master_carry_why "$2" "$3" "$4" "$5"' _ "$F" "$b0" "$a1" "$b1" "$a3")"; r_patch=$?
w_nonanc="$(cd "$U" && bash -c '. "$1"; _spl_push_master_carry_why "$2" "$3" "$4" "$5"' _ "$F" "$a1" "$a1" "$b1" "$a2")"; r_nonanc=$?
[ "$r_same" -eq 0 ] && [ -z "$w_same" ] && [ "$r_patch" -ne 0 ] && grep -q '^the rebased range is another patch' <<<"$w_patch" \
  && [ "$r_nonanc" -ne 0 ] && grep -q 'is not an ancestor of' <<<"$w_nonanc" \
  && pass "5. carry_why: a disjoint move carries; a changed range over a disjoint move is another patch; a non-ancestor base is named" \
  || fail "5. carry_why (same $r_same '$w_same' | patch $r_patch '$w_patch' | non-ancestor $r_nonanc '$w_nonanc')"

# 6
C="$T/c6"; mkdir -p "$C"; head6="$(git -C "$U" rev-parse HEAD)"; other6="$b1"
z=0000000000000000000000000000000000000000
carried() {  # <marked 0|1> <carry sha or ""> <sha on the master line>
  rm -f "$C/carry" "$C/push.token" "$C/held"
  [ -n "$2" ] && echo "$2" >"$C/carry"
  (cd "$U" && bash -c '. "$1"; PUSH_STATE="$2"; _spl_push_master_hold || exit 9
    if [ "$3" = 1 ]; then echo tok >"$2/push.token"; export SPL_PUSH_MASTER_TOKEN=tok SPL_PUSH_MASTER_STATE="$2"
    else export SPL_PUSH_MASTER_TOKEN= SPL_PUSH_MASTER_STATE="$2"; fi
    _spl_push_master_carried "$4 $5 refs/heads/master $6"; rc=$?; _spl_push_master_unhold; exit $rc' _ "$F" "$C" "$1" "$3" "$3" "$z")
}
carried 1 "$head6" "$head6"; c_ok=$?
carried 0 "$head6" "$head6"; c_unmarked=$?
carried 1 "$head6" "$other6"; c_other=$?
carried 1 "" "$head6"; c_none=$?
[ "$c_ok" -eq 0 ] && [ "$c_unmarked" -ne 0 ] && [ "$c_other" -ne 0 ] && [ "$c_none" -ne 0 ] \
  && pass "6. the hook's check: only the marked push of the carried sha passes (unmarked, another sha, no carry file: the gate runs)" \
  || fail "6. _spl_push_master_carried (ok $c_ok, unmarked $c_unmarked, other sha $c_other, no carry $c_none)"

# 7
cl="$(grep -n -m 1 '_spl_push_master_carried "\$_pp_refs"' "$H" | cut -d: -f1)"
gl="$(grep -n -m 1 '^if _pp_gate "" 1; then' "$H" | cut -d: -f1)"
[ -n "$cl" ] && [ -n "$gl" ] && [ "$cl" -lt "$gl" ] \
  && pass "7. the real hook asks _spl_push_master_carried (line $cl) before its main gate run (line $gl)" \
  || fail "7. the real hook has no carry check before its gate (carry line '${cl:-none}', gate line '${gl:-none}')"

# 8
: >"$T/fetch-too"
round "other-8.txt" 1 0
last="$(tail -n 1 "$S/pushes.log" 2>/dev/null)"
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && on_master "$SHA" && [ "$FULL" = 1 ] \
  && grep -qx "carried=1 last onto=$MOVED" <<<"$V" && [ "${last##* }" = "$MOVED..$SHA" ] \
  && pass "8. origin/master moved in this clone during the gate -> the gate's PASS is still carried: 1 gate run, recorded $MOVED..$SHA" \
  || fail "8. ref moved during the gate (rc $VRC: $V | full=$FULL moved=$MOVED record=$last)"

# 9
round shared.txt 24 5; V9a="$V" F9a="$FULL" R9a="$VRC"
round shared.txt 18 16
[ "$R9a" -eq 0 ] && [ "$F9a" = 2 ] && grep -q "^no-carry: master's new commits .* touch a path of the range: shared.txt" <<<"$V9a" \
  && [ "$VRC" -eq 0 ] && [ "$FULL" = 2 ] && grep -q "^no-carry: the rebased range is another patch (patch-id" <<<"$V" \
  && pass "9. the same fetch, a shared path or another patch -> a new gated run (2), each with its own reason" \
  || fail "9. ref moved, no carry due (shared path rc $R9a full=$F9a: $V9a | patch rc $VRC full=$FULL: $V)"

# 10
b10="$(git --git-dir="$B" rev-parse master)"
round "other-10.txt" 1 0 PUSH_BRANCH=review/x-10
last="$(tail -n 1 "$S/pushes.log" 2>/dev/null)"
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && [ -n "$MOVED" ] && [ "${last##* }" = "$b10..$SHA" ] \
  && pass "10. a new review/ ref, master moved during the gate -> recorded from the base it was rebased onto ($b10)" \
  || fail "10. review record (rc $VRC: $V | want $b10..$SHA, record=$last, moved=$MOVED)"

# 11
rm -f "$T/fetch-too"
{ echo '_pp_logline() { :; }; _pp_remote="${1:-?}"; _pp_override=0; _pp_refs="$(cat)"'
  sed -n '/^_pp_zero() {/,/^done <<<"\$_pp_refs"$/p' "$H"; } >"$T/nff-guard.sh"
: >"$T/real-guard"
round "other-11.txt" 1 0
pushes="$(grep -c 'try [0-9]*/[0-9]*: push ' "$S/log" 2>/dev/null)"
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && on_master "$SHA" && [ "$FULL" = 1 ] \
  && grep -q '^tries=2$' <<<"$V" && grep -qx "carried=1 last onto=$MOVED" <<<"$V" \
  && grep -q '^pre-push: REFUSED -- non-fast-forward push to master (would drop 1 commit' "$S/log" \
  && grep -q 'moved during the push; rebase and retry' "$S/log" \
  && pass "11. the real hook's non-ff guard refused a move whose sha this clone lacked -> retried, carried (1 gate run), PUSHED on try 2" \
  || fail "11. hook-worded move (rc $VRC: $V | full=$FULL pushes=$pushes moved=$MOVED | log: $(grep -E 'pre-push: REFUSED|try|carry' "$S/log" | tail -n 6 | tr '\n' ';'))"

# 12
c12() {  # <name> <refusal line>
  printf '%s\n' "$2" >"$T/hook-refuse"
  round - 0 0; local pushes
  pushes="$(grep -c 'try [0-9]*/[0-9]*: push ' "$S/log" 2>/dev/null)"
  [ "$VRC" -ne 0 ] && grep -qx "REFUSED push of $SHA (the hook or a rule said no)" <<<"$V" && [ "$pushes" = 1 ] && ! on_master "$SHA" \
    && pass "12. the hook refuses for another reason ($1) -> REFUSED, 1 push, no retry" \
    || fail "12. $1 (rc $VRC: $V | pushes=$pushes)"
  rm -f "$T/hook-refuse"; git -C "$L" reset -q --hard origin/master
}
c12 "an R7 review line" "pre-push: REFUSED -- a round row commit has no valid R7 review line (rounds-rulebook.md 2.7.4); SPL_PREPUSH_OVERRIDE=1 does not skip this:"
c12 "a red deploy-gate" "pre-push: REFUSED -- the deploy-gate failed above. Fix it, fetch, rebase onto origin/master, re-test and push again."
rm -f "$T/real-guard"

# 13
mv13() { printf '%s\n' "$@" >"$T/out13"; bash -c '. "$1"; _spl_push_master_moved "$2"' _ "$F" "$T/out13"; }
nff="pre-push: REFUSED -- non-fast-forward push to master"
mv13 "$nff (would drop 2 commit(s): abc def). Fetch, rebase onto origin/master, push again; never --force." "error: failed to push some refs to 'x'"; m_drop=$?
mv13 "$nff (a delete of master). Fetch, rebase onto origin/master, push again; never --force." "error: failed to push some refs to 'x'"; m_del=$?
mv13 "$nff (remote master 0123abcde cannot be resolved here). Fetch, rebase onto origin/master, push again; never --force."; m_unres=$?
mv13 "$nff (would drop 1 commit(s): abc). Fetch, rebase" "FAIL 3. a test's text" "pre-push: REFUSED -- the deploy-gate failed above. Fix it"; m_later=$?
mv13 " ! [rejected]        HEAD -> master (fetch first)"; m_git=$?
[ "$m_drop" -eq 0 ] && [ "$m_del" -ne 0 ] && [ "$m_unres" -ne 0 ] && [ "$m_later" -ne 0 ] && [ "$m_git" -eq 0 ] \
  && pass "13. _spl_push_master_moved: the hook's would-drop line and git's [rejected] are a move; delete, unresolved and a later refusal are not" \
  || fail "13. _spl_push_master_moved (drop $m_drop, delete $m_del, unresolved $m_unres, later refusal $m_later, git $m_git)"

# 14
LIB=csi-spl-orc/src/bash/features/spawn-agents/lib/pre-push-migration.inc.sh
git -C "$L" pull -q --rebase origin master; mkdir -p "$L/csi-spl-orc/src/bash/run" "$L/${LIB%/*}"
cp "$F" "$L/csi-spl-orc/src/bash/run/spl-push-master.func.sh"; cp "$PROJ_ROOT/${LIB#*/}" "$L/$LIB" 2>/dev/null
git -C "$L" add csi-spl-orc && git -C "$L" "${G[@]}" commit -qm "the real push code" && git -C "$L" push -q --no-verify origin HEAD:master
cp "$H" "$T/hooks/pre-push"
LANE_FILE="$M/0446_lane.sql" round "$M/0447_other.sql" 1 0
said="$(grep '^pre-push: REFUSED -- migration ' "$S/log")"
[ "$VRC" -ne 0 ] && [ -n "$MOVED" ] && ! on_master "$SHA" && [ "$FULL" = 1 ] && grep -q 'carry 1/3' "$S/log" \
  && [ "$(grep -c . <<<"$said")" = 1 ] && [[ "$said" == *"$M/0446_lane.sql"*"0447, the highest on master"* ]] \
  && pass "14. 0446 carried over a master that got 0447 -> REFUSED by the hook, nothing landed" \
  || fail "14. migration order (rc $VRC: $V | full=$FULL moved=$MOVED said=$said on master: $(git --git-dir="$B" ls-tree --name-only master "$M/" | paste -sd' ' -))"
git -C "$L" reset -q --hard origin/master

# 15
LANE_FILE="$M/0448_lane.sql" round "other-15.txt" 1 0
[ "$VRC" -eq 0 ] && on_master "$SHA" && [ "$FULL" = 1 ] && grep -qx "carried=1 last onto=$MOVED" <<<"$V" \
  && pass "15. 0448 over 0447, master moved elsewhere -> carried and PUSHED on 1 gate run" \
  || fail "15. good migration (rc $VRC: $V | full=$FULL)"

# 16
b16="$(git -C "$L" rev-parse HEAD)"
c16() {  # <want rc> <name> <ref> <file>... - a commit of the files on b16, pushed to <ref>
  local want="$1" name="$2" ref="$3" f out rc; shift 3
  git -C "$L" reset -q --hard "$b16"
  for f in "$@"; do echo "-- $name" >>"$L/$f"; git -C "$L" add "$f"; done
  git -C "$L" "${G[@]}" commit -qm "$name"
  out="$(cd "$L" && bash -c '. "$1"; ppm_check : <<<"HEAD $(git rev-parse HEAD) $2 $3"' _ "$PROJ_ROOT/${LIB#*/}" "$ref" "$b16" 2>&1)"; rc=$?
  [ "$rc" = "$want" ] && [ "$(grep -c . <<<"$out")" = "$want" ] && pass "16. $name -> rc $want" || fail "16. $name" "rc=$rc $out"
}
m=refs/heads/master
c16 1 "the number of master's highest" "$m" "$M/0448_twin.sql"
c16 1 "a number twice in the push" "$m" "$M/0449_a.sql" "$M/0449_b.sql"
c16 0 "a hole and two in order" "$m" "$M/0450_a.sql" "$M/0451_b.sql"
c16 0 "an edit of an old migration" "$m" "$M/0445_base.sql"
c16 0 "no migration" "$m" plain.txt
c16 0 "a review branch" refs/heads/review/x "$M/0440_x.sql"

# 17 the place in the land line ends at its cap (1 s) while the gate runs
rm -f "$T/hook-refuse" "$T/real-guard" "$T/fetch-too"; touch "$T/outlast"
git -C "$L" fetch -q origin && git -C "$L" reset -q --hard origin/master
round other-17.txt 1 0 LAND_CONCURRENCY=1 LAND_SLOT_CAP_S=1 LAND_SLOT_POLL_S=1 SPOOL_BOX_TAG=tb
[ "$VRC" -eq 0 ] && grep -qx "PUSHED $SHA" <<<"$V" && [ "$FULL" = 1 ] && grep -qx "carried=1 last onto=$MOVED" <<<"$V" \
  && grep -qE 'land slot 000001 has ended .* in line anew as land slot 000002' "$S/log" \
  && pass "17. the place ended during the gate -> a new place, the gate's PASS still carried (1 gate run)" \
  || fail "17. capped (rc $VRC: $V | full=$FULL | log: $(grep -E 'carry|try|land' "$S/log" | tail -n 8 | tr '\n' ';'))"
rm -f "$T/outlast"

echo "spl-push-master-carry: $fails failure(s)"
[ "$fails" -eq 0 ]
