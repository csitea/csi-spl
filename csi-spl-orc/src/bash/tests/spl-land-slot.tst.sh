#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land slot (SPL-7602, csi-spl-doc/specs/016-spool-testability/
# land-slot-2026-12-10.md): do_spl_land_slot and do_spl_push_master's worker on
# a temp bare origin, two lane clones and a stub pre-push hook whose mode a
# file per lane selects (it lets a land-slot-only push through, as the real
# hook does, test-pre-push-hook.sh 16q-s).
#   1. the schedule: start = max(at, end before), end = cap or done; holder,
#      queued, ended; a claim released while queued is ended
#   2. two lanes racing: lane A loses 2 tries to a moved master, claims the
#      slot, its 3rd gate holds; lane B's push waits ("waiting for the land
#      slot"), its hook never runs meanwhile; A lands, releases (why: pushed),
#      then B lands: master is A then B
#   3. a cap that expires: a claim given by hand and never released; lane B
#      waits, then lands after the claim's cap
#   4. a crashed holder: lane A's worker claims, its gate holds, the worker
#      and its hook are killed; lane B lands after A's cap
#   5. LAND_SLOT=0, LAND_SLOT unset (the default, SPL-7958) and a review/
#      branch: no wait while a claim is live; unset reads no slot ref.
#      Cases 2-4 set LAND_SLOT=1 (the slot is opt-in since 2026-12-14)
#   6. do_spl_land_slot: show lists the holder and the queue; claim and
#      release are dry runs unless DRY_RUN=0; release writes <NNNNNN>-done
#   7. hygiene (R7 a-992 W1): a claim made on a box the sweep bans, with
#      AGENT_ID unset, names neither box nor OS user and passes the real
#      do_check_commit_msg_hygiene; red control: the old <id>@<box> fails it
#   8. a claim push refused by the hook fails at once with its error (one
#      push, no "20 lost races"); a lost race (ls-remote shows the number)
#      takes the next number
#   9. the wait (R7 a-992 W2): fetch blips while a claim is live keep the
#      push waiting; LAND_SLOT_FETCH_FAILS failures in a row return 1
#  10. prune: a claim capped (never released) over 24 h ago is deleted
#  11. mawk traditional awk (no {n} regex intervals): claim still picks the
#      next slot above existing refs/land-slot/NNNNNN claims
#  12. per box (SPL-8302, LAND_SLOT_BOX_CAPS): 2 claims of one box under N=1
#      wait one for the other; 3 claims of a box under N=3 hold at once, the
#      4th waits for the first end; another box's claims hold side by side;
#      _spl_land_slot_ahead names the claim that frees the place; the caps
#      come from origin/master's cnf (a box name hashed, a tag kept, a bad
#      value skipped with a WARN), none when land_concurrency is 0. RED
#      CONTROL: the one-line schedule (no caps) queues the 2nd..4th claim of
#      the box and the other box's claims behind them.
#  13. the land train's wait (R7 c-734 W1): _spl_land_slot_wait with no
#      LAND_SLOT_BOX_CAPS set reads the box lines from origin/master's cnf, so
#      the train (land-train@box-1.., behind x@box-2..) and
#      do_spl_push_master's view agree: it holds, it does not wait; an empty
#      LAND_SLOT_BOX_CAPS set by the caller (one line) is kept. RED CONTROL:
#      the wait before the fix waits for 000001 of the other box.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT LAND_SLOT LAND_SLOT_AFTER LAND_SLOT_CAP_S \
  LAND_SLOT_CAP_MIN LAND_SLOT_POLL_S LAND_SLOT_WAIT_MAX_S LAND_SLOT_NOW LAND_SLOT_CMD \
  LAND_SLOT_AGENT LAND_SLOT_SEQ LAND_SLOT_REMOTE LAND_CONCURRENCY LAND_SLOT_BOX_CAPS
export IN_ORC_RUN="spl-push-master spl-land-slot"

B="$T/origin.git" O="$T/other"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/seed" 2>/dev/null
printf 'base\n' >"$T/seed/base.txt"
git -C "$T/seed" add base.txt && git -C "$T/seed" "${G[@]}" commit -qm base && git -C "$T/seed" push -q origin HEAD:master
for r in lane-a lane-b other; do
  git "${G[@]}" clone -q "$B" "$T/$r" 2>/dev/null
  git -C "$T/$r" config user.name lane; git -C "$T/$r" config user.email "$EM"
done
for r in lane-a lane-b; do git -C "$T/$r" switch -q -c "$r-branch"; done
mkdir -p "$T/hooks"
# mode.<lane>: ok | raceN (master moves under this lane's next N gates, then
# then.<lane>, else ok) | hold (writes worker.<lane> = the push worker's pid, then holds until
# release.<lane>, 90 s cap). A push of land-slot refs only goes through.
cat >"$T/hooks/pre-push" <<EOF
#!/bin/bash
refs="\$(cat)"
if ! grep -qv ' refs/land-slot/' <<<"\$refs"; then
  echo slot >>"$T/slot.calls"
  [ -e "$T/slot.refuse" ] && { echo "STUB: pre-push REFUSED this land-slot push" >&2; exit 1; }
  if [ -e "$T/slot.race" ]; then
    rm -f "$T/slot.race"; ref="\$(awk 'NR == 1 { print \$3 }' <<<"\$refs")"
    obj="\$(git -C "$O" commit-tree "\$(git -C "$O" mktree </dev/null)" -m "land-slot racer" -m "agent: racer@box-00000000
sha: 0
cap: 1
at: \$(date +%s)")"
    git -C "$O" push -q origin "\$obj:\$ref" || { echo "STUB: the racer push failed" >&2; exit 1; }
  fi
  exit 0
fi
lane="\$(basename "\$PWD")"
echo "\$lane \$(date +%s)" >>"$T/hook.calls"
mode="\$(cat "$T/mode.\$lane" 2>/dev/null || echo ok)"
case "\$mode" in
  race[1-9])
    n="\${mode#race}"; n=\$((n - 1)); if [ "\$n" -gt 0 ]; then echo "race\$n" >"$T/mode.\$lane"; else cat "$T/then.\$lane" 2>/dev/null >"$T/mode.\$lane" || echo ok >"$T/mode.\$lane"; fi
    s=\$(date +%s%N); echo "\$s" >"$O/o-\$s.txt"
    git -C "$O" add "o-\$s.txt" && git -C "$O" ${G[*]} commit -qm "other \$s" && git -C "$O" pull -q --rebase origin master 2>/dev/null
    git -C "$O" push -q origin HEAD:master || { echo "STUB: the other push failed"; exit 1; } ;;
  hold)
    ps -o ppid= -p "\$PPID" | tr -d ' ' >"$T/worker.\$lane"
    for _ in \$(seq 1 900); do [ -e "$T/release.\$lane" ] && break; sleep 0.1; done ;;
esac
exit 0
EOF
chmod +x "$T/hooks/pre-push"
for r in seed lane-a lane-b other; do git -C "$T/$r" config core.hooksPath "$T/hooks"; done
# The seed makes claims by hand (cases 7, 10): its own identity, no global gitconfig needed (CI).
git -C "$T/seed" config user.name lane; git -C "$T/seed" config user.email "$EM"
TB="box-$(printf tb | sha256sum | cut -c1-8)"

commit() { printf '%s\n' "$2" >"$T/$1/$2.txt"; git -C "$T/$1" add "$2.txt" && git -C "$T/$1" "${G[@]}" commit -qm "$2"; }
# run <lane> [VAR=value]... - do_spl_push_master as that lane (AGENT_ID <lane>, box tb)
run() {
  local l="$1"; shift
  SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$T/$l" PUSH_STATE_DIR="$T/state-$l" FETCH_FRESH_MAX_AGE=0 \
    SPOOL_ROOT="$T/spool" AGENT_ID="$l" SPOOL_BOX_TAG=tb LAND_SLOT_POLL_S=1 "$@" 2>&1
}
slot() { SNIPPET='cd "$WT" && do_spl_land_slot' in_orc WT="$T/seed" SPOOL_BOX_TAG=tb "$@" 2>&1; }
st() { run "$1" PUSH_CMD=status >/dev/null; [ "$?" -ne 3 ]; }
verdict() { wait_event "${2:-90}" st "$1"; run "$1" PUSH_CMD=status; }
on_origin() { git --git-dir="$B" merge-base --is-ancestor "$1" master 2>/dev/null; }
logged() { grep -q "$2" "$T/state-$1/log" 2>/dev/null; }
ref_on_origin() { git --git-dir="$B" rev-parse -q --verify "$1" >/dev/null; }
msg_of() { git --git-dir="$B" log -1 --format=%B "$1" 2>/dev/null; }
top_claim() { git --git-dir="$B" for-each-ref --format='%(refname:lstrip=2)' refs/land-slot/ | awk '/^[0-9][0-9][0-9][0-9][0-9][0-9]$/ && $0 > t { t = $0 } END { print t }'; }

# 1. the schedule
out="$(printf '%s\n' '000001 100 50 a@x -' '000002 110 50 b@x 170' '000003 120 50 c@x -' '000004 130 50 d@x 140' |
  SNIPPET='_spl_land_slot_schedule 160' in_orc)"
want='000001 100 150 a@x ended
000002 150 170 b@x holder
000003 170 220 c@x queued
000004 220 220 d@x ended'
[ "$out" = "$want" ] && pass "1. the schedule: start/end/holder/queued/ended, a claim released while queued is ended" || fail "1. schedule: $out"
out="$(printf '%s\n' '000001 100 50 a@x -' | SNIPPET='_spl_land_slot_schedule 149' in_orc)"
[ "$out" = "000001 100 150 a@x holder" ] && pass "1. a claim holds until its cap" || fail "1. cap: $out"
out="$(printf '%s\n' '000001 100 50 a@x -' '000002 110 50 b@x 140' | SNIPPET='_spl_land_slot_schedule 135' in_orc | tail -n 1)"
[ "$out" = "000002 150 150 b@x ended" ] && pass "1. a claim released while queued is ended even before its done time (clock skew, R7 N3)" || fail "1. skew: $out"

# 2. two lanes racing
echo race2 >"$T/mode.lane-a"; echo hold >"$T/then.lane-a"; : >"$T/hook.calls"; commit lane-a a1
run lane-a LAND_SLOT=1 LAND_SLOT_AFTER=2 >/dev/null
wait_event 90 test -s "$T/worker.lane-a"
seq2="$(top_claim)"
[ -n "$seq2" ] && grep -qx "agent: lane-a@$TB" <<<"$(msg_of "refs/land-slot/$seq2")" \
  && pass "2. lane A claimed the slot after 2 refusals by a moved master ($seq2, agent lane-a@$TB)" || fail "2. claim ($seq2): $(tail -n 5 "$T/state-lane-a/log")"
commit lane-b b1
run lane-b LAND_SLOT=1 >/dev/null
wait_event 60 logged lane-b "waiting for the land slot $seq2 (lane-a@tb" && ! grep -q '^lane-b ' "$T/hook.calls" \
  && pass "2. lane B waits while A holds the slot; its gate never started" || fail "2. B wait: $(cat "$T/state-lane-b/log")"
touch "$T/release.lane-a"
va="$(verdict lane-a)"; vb="$(verdict lane-b)"
sha_a="$(git -C "$T/lane-a" rev-parse HEAD)"
grep -qx "PUSHED $sha_a" <<<"$va" && grep -qx 'tries=3' <<<"$va" && on_origin "$sha_a" && pass "2. A lands on its 3rd gate, inside its slot" || fail "2. A verdict: $va"
ref_on_origin "refs/land-slot/$seq2-done" && grep -qx 'why: pushed' <<<"$(msg_of "refs/land-slot/$seq2-done")" \
  && pass "2. A released the slot on PUSHED" || fail "2. release: $(tail -n 5 "$T/state-lane-a/log")"
sha_b="$(git -C "$T/lane-b" rev-parse HEAD)"
order="$(git --git-dir="$B" log --format=%s master | grep -E '^(a1|b1)$' | tr '\n' ' ')"
grep -qx "PUSHED $sha_b" <<<"$vb" && [ "$order" = "b1 a1 " ] && grep -qx 'tries=1' <<<"$vb" \
  && pass "2. then B lands, on its first gate: master is A then B" || fail "2. B verdict ($order): $vb"
rm -f "$T/worker.lane-a" "$T/release.lane-a" "$T/then.lane-a"; echo hold >"$T/then.lane-a"

# 3. a cap that expires: a hand claim for a lane that never pushes
slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=ghost@tb LAND_SLOT_CAP_S=6 DRY_RUN=0 >/dev/null
seq3="$(top_claim)"; at3="$(msg_of "refs/land-slot/$seq3" | sed -n 's/^at: //p')"
echo ok >"$T/mode.lane-b"; commit lane-b b2
run lane-b LAND_SLOT=1 >/dev/null
wait_event 30 logged lane-b "waiting for the land slot $seq3 (ghost@tb" && pass "3. B waits for the hand claim $seq3" || fail "3. wait: $(cat "$T/state-lane-b/log")"
vb="$(verdict lane-b)"; t3="$(awk '$1 == "lane-b" { t = $2 } END { print t }' "$T/hook.calls")"
grep -q '^PUSHED ' <<<"$vb" && [ "$t3" -ge $((at3 + 6)) ] && ! ref_on_origin "refs/land-slot/$seq3-done" \
  && pass "3. the claim was never released; B's gate ran at its cap (at $at3 + 6 <= $t3) and B landed" || fail "3. cap ($at3 / $t3): $vb"

# 4. a crashed holder
git -C "$T/lane-a" fetch -q origin && git -C "$T/lane-a" "${G[@]}" rebase -q origin/master
echo race1 >"$T/mode.lane-a"; commit lane-a a2
run lane-a LAND_SLOT=1 LAND_SLOT_AFTER=1 LAND_SLOT_CAP_S=8 >/dev/null
wait_event 90 test -s "$T/worker.lane-a"
seq4="$(top_claim)"; at4="$(msg_of "refs/land-slot/$seq4" | sed -n 's/^at: //p')"
wpid="$(cat "$T/worker.lane-a")"; hpid="$(pgrep -P "$(pgrep -P "$wpid" git | head -n 1)" 2>/dev/null | head -n 1)" # sigpipe-ok: small lists
kill -9 "$wpid" 2>/dev/null; [ -n "$hpid" ] && kill "$hpid" 2>/dev/null
wait_event 10 bash -c "! kill -0 $wpid 2>/dev/null"
commit lane-b b3
run lane-b LAND_SLOT=1 >/dev/null
wait_event 30 logged lane-b "waiting for the land slot $seq4 (lane-a@tb" && pass "4. B waits for crashed A's claim $seq4" || fail "4. wait: $(cat "$T/state-lane-b/log")"
vb="$(verdict lane-b)"; t4="$(awk '$1 == "lane-b" { t = $2 } END { print t }' "$T/hook.calls")"
grep -q '^PUSHED ' <<<"$vb" && grep -qx "agent: lane-a@$TB" <<<"$(msg_of "refs/land-slot/$seq4")" && [ "$seq4" != "$seq3" ] \
  && [ "${at4:-0}" -gt 0 ] && [ "$t4" -ge $((at4 + 8)) ] && ! ref_on_origin "refs/land-slot/$seq4-done" \
  && pass "4. A's worker died without a release; B's gate ran at A's cap and B landed" || fail "4. crash ($at4 / $t4): $vb"
touch "$T/release.lane-a"

# 5. LAND_SLOT=0 and a review/ branch never wait
slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=ghost@tb LAND_SLOT_CAP_S=600 DRY_RUN=0 >/dev/null; seq5="$(top_claim)"
commit lane-b b4
run lane-b LAND_SLOT=0 >/dev/null; vb="$(verdict lane-b 30)"
grep -q '^PUSHED ' <<<"$vb" && ! logged lane-b 'waiting for the land slot' && pass "5. LAND_SLOT=0: no wait while $seq5 is live" || fail "5. off: $vb"
# 5. the default is OFF (owner HUM-10 2026-12-14, SPL-7958: git is the lock):
# no LAND_SLOT in the env, a live claim on the remote -> the push neither
# waits nor reads refs/land-slot/* (lane B holds none of them afterwards)
commit lane-b b4d
git -C "$T/lane-b" for-each-ref --format='delete %(refname)' refs/land-slot/ | git -C "$T/lane-b" update-ref --stdin
run lane-b >/dev/null; vb="$(verdict lane-b 30)"
grep -q '^PUSHED ' <<<"$vb" && ! logged lane-b 'waiting for the land slot' && [ -z "$(git -C "$T/lane-b" for-each-ref refs/land-slot/)" ] \
  && pass "5. no LAND_SLOT (default off): no wait, no refs/land-slot/* read while $seq5 is live" || fail "5. default off: $vb $(git -C "$T/lane-b" for-each-ref refs/land-slot/ | head -n 3)" # sigpipe-ok: a short list
commit lane-b b5
run lane-b PUSH_BRANCH=review/x >/dev/null; vb="$(verdict lane-b 30)"
grep -q '^PUSHED ' <<<"$vb" && ! logged lane-b 'waiting for the land slot' && pass "5. a review/ branch: no wait" || fail "5. review: $vb"

# 6. do_spl_land_slot
out="$(slot)"
grep -q "^land slot $seq5 holder ghost@tb from " <<<"$out" && pass "6. show names the holder" || fail "6. show: $out"
out="$(slot LAND_SLOT_CMD=release LAND_SLOT_SEQ="$seq5")"
grep -q '^DRY_RUN would release' <<<"$out" && ! ref_on_origin "refs/land-slot/$seq5-done" && pass "6. release is a dry run by default" || fail "6. dry: $out"
out="$(slot LAND_SLOT_CMD=release LAND_SLOT_SEQ="$seq5" DRY_RUN=0)"
ref_on_origin "refs/land-slot/$seq5-done" && grep -qx 'why: hand' <<<"$(msg_of "refs/land-slot/$seq5-done")" && [ "$(slot)" = "land slot: free" ] \
  && pass "6. release DRY_RUN=0 writes $seq5-done (why: hand); the slot is free" || fail "6. release: $out | $(slot)"
out="$(slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=x@tb)"
grep -q '^DRY_RUN would claim' <<<"$out" && [ "$(top_claim)" = "$seq5" ] && pass "6. claim is a dry run by default" || fail "6. claim dry: $out"

# 7. hygiene: a claim on a banned box with AGENT_ID unset
BX="t""nk"; ME="$(id -un)"
IAC="$APP_ROOT/csi-spl-iac/src/bash/run"
msg_hyg() {  # <rev> -> rc of the real do_check_commit_msg_hygiene over that commit of $T/seed
  env HYGIENE_TREE="$T/seed" HYGIENE_MSG_RANGES="$1" HYGIENE_WORKFLOW="$APP_ROOT/.github/workflows/10_ci-quality.yml" APP_PATH="$T/seed" bash -c '
    do_log() { echo "$*"; }
    source "'"$IAC"'/check-dist-hygiene.func.sh"; source "'"$IAC"'/check-commit-msg-hygiene.func.sh"
    do_check_commit_msg_hygiene' >"$T/hyg.out" 2>&1
}
before="$(top_claim)"
out="$(SNIPPET='cd "$WT" && do_spl_land_slot' in_orc WT="$T/seed" SPOOL_BOX_TAG="$BX" LAND_SLOT_CMD=claim LAND_SLOT_CAP_S=1 DRY_RUN=0 2>&1)"
seq7="$(top_claim)"; m7="$(msg_of "refs/land-slot/$seq7")"
TX="box-$(printf '%s' "$BX" | sha256sum | cut -c1-8)"
[ "$seq7" != "$before" ] && grep -qx "agent: unknown@$TX" <<<"$m7" && ! grep -qF "$BX" <<<"$m7" && ! grep -qwF "$ME" <<<"$m7" \
  && pass "7. the claim names unknown@$TX: no box name, no OS user" || fail "7. claim ($seq7): $out | $m7"
msg_hyg "$(git --git-dir="$B" rev-parse "refs/land-slot/$seq7")"; rc=$?
[ "$rc" -eq 0 ] && pass "7. the claim passes the real commit-message hygiene sweep" || fail "7. sweep (rc $rc): $(cat "$T/hyg.out")"
red="$(git -C "$T/seed" commit-tree "$(git -C "$T/seed" mktree </dev/null)" -m "land-slot 999999" -m "agent: $ME@$BX")"
msg_hyg "$red"; rc=$?
[ -n "$red" ] && [ "$rc" -ne 0 ] && grep -q 'literal OS user / box / AD id' "$T/hyg.out" \
  && pass "7. red control: the old agent: <user>@<box> line fails the sweep" || fail "7. red control (rc $rc): $(cat "$T/hyg.out")"

# 8. a refused claim fails at once; a lost race takes the next number
: >"$T/slot.calls"; touch "$T/slot.refuse"; before="$(top_claim)"
out="$(slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=r@tb DRY_RUN=0)"; rc=$?
rm -f "$T/slot.refuse"
[ "$rc" -ne 0 ] && grep -q 'refused, not a lost race' <<<"$out" && grep -q 'STUB: pre-push REFUSED' <<<"$out" \
  && ! grep -q 'lost races' <<<"$out" && [ "$(wc -l <"$T/slot.calls")" -eq 1 ] && [ "$(top_claim)" = "$before" ] \
  && pass "8. a hook refusal fails the claim at once, with the hook's error, after 1 push" || fail "8. refuse (rc $rc, $(wc -l <"$T/slot.calls") pushes): $out"
touch "$T/slot.race"
out="$(slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=w@tb LAND_SLOT_CAP_S=1 DRY_RUN=0)"; rc=$?
n1="$(printf '%06d' $((10#$before + 1)))"; n2="$(printf '%06d' $((10#$before + 2)))"
[ "$rc" -eq 0 ] && grep -qx 'agent: racer@box-00000000' <<<"$(msg_of "refs/land-slot/$n1")" \
  && grep -qx "agent: w@$TB" <<<"$(msg_of "refs/land-slot/$n2")" && grep -q "^OK claimed land slot $n2 " <<<"$out" \
  && pass "8. a lost race ($n1 taken meanwhile) takes the next number $n2" || fail "8. race (rc $rc): $out"

# 9. the wait: fetch blips while a claim is live
wait9() {  # <fetch fails on these calls, e.g. ",2,3,"> <claim ahead until call N> -> output, rc
  SNIPPET='
    n=0
    _spl_land_slot_fetch() { n=$((n + 1)); echo "$n" >"$CNT"; [[ "$FAILS" != *",$n,"* ]]; }
    _spl_land_slot_ahead() { (( n < AHEAD )) && echo "000042 ghost@box-00000000 9999999999"; return 0; }
    _spl_land_slot_wait /nowhere origin me@box-11111111' in_orc CNT="$T/wait9.n" FAILS="$1" AHEAD="$2" LAND_SLOT_POLL_S=0 "${@:3}" 2>&1
}
out="$(wait9 ,2,3, 6)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(cat "$T/wait9.n")" -eq 6 ] && [ "$(grep -c 'cannot fetch' <<<"$out")" -eq 2 ] \
  && pass "9. 2 fetch blips while a claim is live: still waits, goes on only when the claim is gone (6 fetches)" || fail "9. blips (rc $rc, $(cat "$T/wait9.n")): $out"
out="$(wait9 ,1,2,3,4,5,6,7,8,9, 99)"; rc=$?
[ "$rc" -eq 1 ] && [ "$(cat "$T/wait9.n")" -eq 5 ] && grep -q '5 fetches failed in a row; not pushing' <<<"$out" \
  && pass "9. 5 failed fetches in a row: rc 1, fail closed" || fail "9. closed (rc $rc): $out"
out="$(wait9 ,1,3,5,7, 9 LAND_SLOT_FETCH_FAILS=2)"; rc=$?
[ "$rc" -eq 0 ] && [ "$(cat "$T/wait9.n")" -eq 9 ] && pass "9. a good fetch resets the count (LAND_SLOT_FETCH_FAILS=2, 4 single blips)" || fail "9. reset (rc $rc): $out"

# 10. prune deletes a claim capped (never released) over 24 h ago
old=$(( $(date +%s) - 90000 ))
obj="$(git -C "$T/seed" commit-tree "$(git -C "$T/seed" mktree </dev/null)" -m "land-slot 000000" -m "agent: old@$TB
sha: 0
cap: 60
at: $old")"
git -C "$T/seed" push -q origin "$obj:refs/land-slot/000000"
[ -n "$obj" ] && ref_on_origin refs/land-slot/000000 && pass "10. setup: the capped claim 000000 is on origin" || fail "10. setup: no claim 000000 (obj '$obj')"
slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=p@tb LAND_SLOT_CAP_S=1 DRY_RUN=0 >/dev/null; seq10="$(top_claim)"
slot LAND_SLOT_CMD=release LAND_SLOT_SEQ="$seq10" DRY_RUN=0 >/dev/null
! ref_on_origin refs/land-slot/000000 && ref_on_origin "refs/land-slot/$seq10" \
  && pass "10. the release pruned the capped claim 000000 (ended > 24 h ago), kept the highest $seq10" || fail "10. prune: $(git --git-dir="$B" for-each-ref refs/land-slot/)"

# 11. slot pick under traditional awk (no {n} interval support, as on mawk 1.3.4 20200120)
# shellcheck source=trad-awk-wrap.inc.sh
source "$TEST_DIR/trad-awk-wrap.inc.sh"
make_trad_awk "$T/trad-awk" || fail "11. could not build trad-awk wrapper"
if [ -x "$T/trad-awk/awk" ] && [ -n "$(printf '000043\n' | "$T/trad-awk/awk" '/^[0-9]{6}$/' 2>/dev/null)" ]; then
  fail "11. trad-awk wrapper still matches {6} intervals"
fi
out="$(PATH="$T/trad-awk:$PATH" slot LAND_SLOT_CMD=claim LAND_SLOT_AGENT=m@tb LAND_SLOT_CAP_S=1 DRY_RUN=0)"; rc=$?
seq11="$(PATH="$T/trad-awk:$PATH" top_claim)"
want11="$(printf '%06d' $((10#$seq10 + 1)))"
[ "$rc" -eq 0 ] && [ "$seq11" = "$want11" ] && grep -q "^OK claimed land slot $want11 " <<<"$out" \
  && pass "11. traditional awk (no {n} intervals) picks $want11 above $seq10" || fail "11. trad-awk (rc $rc, seq11='$seq11' want '$want11'): $out"

# 12. per box
rows12="$(printf '%s\n' '000001 100 50 a@box-aaaaaaaa -' '000002 101 50 b@box-aaaaaaaa -' '000003 102 50 c@box-aaaaaaaa -' \
  '000004 103 50 d@box-aaaaaaaa -' '000005 104 50 x@box-bbbbbbbb -' '000006 105 50 y@box-bbbbbbbb -')"
sched12() { SNIPPET='_spl_land_slot_schedule 120' in_orc "$@" <<<"$rows12"; }
out="$(sched12 LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')"
want='000001 100 150 a@box-aaaaaaaa holder
000002 101 151 b@box-aaaaaaaa holder
000003 102 152 c@box-aaaaaaaa holder
000004 150 200 d@box-aaaaaaaa queued
000005 104 154 x@box-bbbbbbbb holder
000006 154 204 y@box-bbbbbbbb queued'
[ "$out" = "$want" ] && pass "12. N=3: 3 claims of a box hold at once, the 4th waits for the first end; box b (not listed, 1) holds beside them, its 2nd waits" \
  || fail "12. N=3: $out"
out="$(sched12 LAND_SLOT_BOX_CAPS='per-box' | awk '$4 ~ /@box-aaaaaaaa$/ { print $1, $2, $5 }')"
[ "$out" = "$(printf '%s\n' '000001 100 holder' '000002 150 queued' '000003 200 queued' '000004 250 queued')" ] \
  && pass "12. N=1 (box not listed): 2 claims of one box wait one for the other" || fail "12. N=1: $out"
out="$(sched12 | awk '$5 == "holder" { n++ } END { print n + 0 }')"
[ "$out" = 1 ] && pass "12. red control: one line (no caps) holds 1 claim of the 6" || fail "12. red control: $out holders"
out="$(printf '%s\n' '000001 100 50 a@box-aaaaaaaa 110' '000002 101 50 b@box-aaaaaaaa -' '000003 102 50 c@box-aaaaaaaa -' |
  SNIPPET='_spl_land_slot_schedule 120' in_orc LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=2' | awk '{ print $2, $5 }' | tr '\n' ' ')"
[ "$out" = "100 ended 101 holder 110 holder " ] && pass "12. a release frees its place at once: the 3rd claim holds from the done time" || fail "12. release: $out"
ahead12() { SNIPPET='_spl_land_slot_rows() { cat; }; _spl_land_slot_ahead x "$ME" 120' in_orc ME="$1" "${@:2}" <<<"$rows12"; }
[ -z "$(ahead12 c@box-aaaaaaaa LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')" ] && [ -z "$(ahead12 x@box-bbbbbbbb LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')" ] \
  && [ "$(ahead12 d@box-aaaaaaaa LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')" = "000001 a@box-aaaaaaaa 150" ] \
  && [ "$(ahead12 y@box-bbbbbbbb LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')" = "000005 x@box-bbbbbbbb 154" ] \
  && pass "12. ahead: the 3rd claim and the other box's 1st go now; the 4th waits for the claim whose end frees its place" \
  || fail "12. ahead: c '$(ahead12 c@box-aaaaaaaa LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')' d '$(ahead12 d@box-aaaaaaaa LAND_SLOT_BOX_CAPS='per-box box-aaaaaaaa=3')'"
[ "$(ahead12 x@box-bbbbbbbb)" = "000004 d@box-aaaaaaaa 300" ] && pass "12. red control: one line, the other box's claim waits behind box a's" || fail "12. one line ahead: $(ahead12 x@box-bbbbbbbb)"
C12="$T/caps12"; git "${G[@]}" init -q --bare "$C12.git"; git "${G[@]}" clone -q "$C12.git" "$C12" 2>/dev/null
mkdir -p "$C12/csi-spl-cnf/csi-spl"
printf 'env:\n  other:\n    land_concurrency_by_box:\n      boxq: 9\n  prepush:\n    land_concurrency: 1\n    # why\n    land_concurrency_by_box:\n      boxa: 3 # crowded\n      "box-0123abcd": 4\n      boxz: 0\n      boxbad: lots\n    slot_skip:\n      p50_s: 30\n' \
  >"$C12/csi-spl-cnf/csi-spl/all.env.yaml"
git -C "$C12" add -A && git -C "$C12" "${G[@]}" commit -qm cnf && git -C "$C12" push -q origin HEAD:master && git -C "$C12" fetch -q origin
caps12() { SNIPPET='_spl_land_slot_box_caps "$WT" origin' in_orc WT="$C12" "$@" 2>&1; }
TA="box-$(printf boxa | sha256sum | cut -c1-8)"
out="$(caps12)"
[ "$(tail -n 1 <<<"$out")" = "per-box $TA=3 box-0123abcd=4" ] && grep -q "WARN land_concurrency_by_box.boxz '0'" <<<"$out" && grep -q "WARN land_concurrency_by_box.boxbad 'lots'" <<<"$out" \
  && pass "12. caps from origin/master's cnf: a box name hashed ($TA), a tag kept, 0 and 'lots' skipped with a WARN, another section's map ignored" || fail "12. caps: $out"
[ -z "$(caps12 LAND_CONCURRENCY=0)" ] && pass "12. land_concurrency 0: no caps (one line)" || fail "12. caps off: $(caps12 LAND_CONCURRENCY=0)"

# 13. the land train's wait reads the box lines too (R7 c-734 W1)
rows13="$(printf '%s\n' '000001 100 600 x@box-22222222 -' '000002 101 600 land-train@box-11111111 -')"
wait13() {
  SNIPPET='_spl_land_slot_fetch() { :; }; _spl_land_slot_rows() { printf "%s\n" "$ROWS"; }
    _spl_land_slot_wait "$WT" origin land-train@box-11111111' in_orc WT="$C12" ROWS="$rows13" LAND_SLOT_NOW=120 \
    LAND_SLOT_POLL_S=0 LAND_SLOT_WAIT_MAX_S=0 "$@" 2>&1
}
pm13="$(SNIPPET='_spl_land_slot_rows() { printf "%s\n" "$ROWS"; }; cd "$WT" && PUSH_WT="$WT" PUSH_LANE=land-train@box-11111111 &&
  _spl_push_master_lock_on origin master && _spl_land_slot_ahead "$WT" "$PUSH_LANE" 120' in_orc WT="$C12" ROWS="$rows13" 2>/dev/null)"; rc=$?
out="$(wait13)"
[ "$rc" -eq 0 ] && [ -z "$pm13" ] && ! grep -q 'waiting for the land slot' <<<"$out" \
  && pass "13. the train's wait (no caps set) and do_spl_push_master's view agree: the train holds its own box's place, never waits on another box's 000001" \
  || fail "13. train view: '$out' | push-master view (rc $rc): '$pm13'"
out="$(wait13 LAND_SLOT_BOX_CAPS=)"
grep -q 'waiting for the land slot 000001' <<<"$out" && pass "13. a caller that sets the one line (LAND_SLOT_BOX_CAPS empty) keeps it" || fail "13. set empty: $out"

echo "-- spl-land-slot.tst.sh: $fails failed"
[ "$fails" -eq 0 ]
