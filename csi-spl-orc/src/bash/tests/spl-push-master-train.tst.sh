#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_push_master and the land train (spec 206 F3 row R11,
# SPL-8286), on a temp bare origin, a fake spool (the lease, the holder's
# outbox, dispatch/automation.log, the lane's inbox / archive and lifetime
# dir), lane worktrees on a branch <id>-x, no hooks, the real land queue
# (R09) and the real train (R10) with a stub gate and a stub send-back.
#   1. RED of the row: a GO'd master push with LAND_TRAIN=1 must not push
#      itself: start enqueues HEAD (the GO found in the lane's archive) ->
#      `QUEUED <sha>`, master unchanged, no worker ran; status exit 3 and
#      `1 of 1 in line`; a second start is `queued already`, one entry
#   2. the train lands it: status exit 0, `PUSHED <top>` with the top on
#      origin's master and `by=land-train entry 000001`; the status file
#      now starts with PUSHED (the readers of the first line see a land)
#   3. LAND_TRAIN 1 but no GO for HEAD -> it pushes itself (PUSHED, today's
#      worker); LAND_TRAIN=0 with a GO -> it pushes itself (the undo); a
#      review/* branch with a GO -> pushed to that branch, not queued
#   4. the setting: cnf env.land_train.enqueue 1 on origin/master enqueues
#      with LAND_TRAIN unset; no key reads nothing (off); PUSH_GO names the GO
#   5. a refused enqueue (a GO with no PASS row, an owner-go hold) -> REFUSED,
#      status exit 1, nothing queued, master unchanged: never a self-push
#   6. a sent-back entry (released by hand, why: hand) -> status REFUSED,
#      exit 1, `ask for a delta GO`
#   7. R7 W1: one lane queues A, then B on top with its own GO; the gate is
#      red on B; the train lands A, sends B back -> B's status is REFUSED,
#      exit 1 (its own <seq>-done, not A's pushes.log line), B not on master
#   8. R7 W2: GO, master moves, the lane rebases (the seed's step) -> start
#      enqueues the GO'd sha (the same patch), never pushes itself
#   RED CONTROL: SPL_PUSH_MASTER_TRAIN_LIB=<spl-push-master.func.sh before
#   SPL-8286> -> every case FAILs (1: the GO'd push lands itself, its worker
#   runs, nothing is queued; the later cases cascade).
#------------------------------------------------------------------------------
# test-timeout: 300
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR PUSH_GO \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT LAND_SLOT LAND_CONCURRENCY PUSH_LAND_CONC LAND_TRAIN \
  LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LAND_TRAIN_CMD LAND_TRAIN_MAX LAND_TRAIN_WAIT_S LAND_TRAIN_RETRIES LAND_TRAIN_REMOTE LAND_TRAIN_STATE \
  LAND_TRAIN_GATE_CMD LAND_TRAIN_SEND_CMD LAND_TRAIN_NOW LEASE_MACHINE LEASE_STALE SPL_PREPUSH_OVERRIDE SPL_CNF
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
export IN_ORC_RUN="spl-push-master spl-land-slot spl-land-queue spl-dispatch-lease spl-land-train spl-accepted-close spl-done-claim-check"
if [ -n "${SPL_PUSH_MASTER_TRAIN_LIB:-}" ]; then
  # the red control: the push worker under test is that copy, in place of the tree's
  mkdir -p "$T/orc/src/bash"; cp -r "$PROJ_ROOT/lib" "$T/orc/"; cp -r "$PROJ_ROOT/src/bash/run" "$PROJ_ROOT/src/bash/features" "$T/orc/src/bash/"
  cp "$SPL_PUSH_MASTER_TRAIN_LIB" "$T/orc/src/bash/run/spl-push-master.func.sh"
  PROJ_ROOT="$T/orc"
fi
SR="$T/spool" BX=tb
export SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX"
mkdir -p "$SR/dispatch" "$SR/c-003/outbox" "$T/tmp" "$T/nohooks"
: >"$SR/dispatch/automation.log"
printf '%s %s\n' c-003 "$(date +%s)" >"$SR/dispatch/lease"

B="$T/origin.git"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
CNF=csi-spl-cnf/csi-spl/all.env.yaml
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/main" 2>/dev/null
git -C "$T/main" config core.hooksPath "$T/nohooks"; git -C "$T/main" config user.name lane; git -C "$T/main" config user.email "$EM"
mkdir -p "$T/main/${CNF%/*}"
printf 'env:\n  land_train:\n    max: 4\n' >"$T/main/$CNF"
git -C "$T/main" add "$CNF" && git -C "$T/main" commit -qm base && git -C "$T/main" push -q origin HEAD:master

printf '#!/bin/bash\nt="$(git -C "$1" rev-parse HEAD^{tree})"\ngit -C "$1" cat-file -e HEAD:bad.txt 2>/dev/null && { echo "GATE $t FAIL" >>"%s/gate.log"; exit 1; }\necho "GATE $t PASS" >>"%s/gate.log"\n' "$T" "$T" >"$T/gate.sh"
printf '#!/bin/bash\necho "SEND $*" >>"%s/send.log"\n' "$T" >"$T/send.sh"

uuid() { printf '%08x-0000-4000-8000-%012x\n' "$1" "$1"; }
N=0
# go <lane> <sha> [nopass]: the holder's GO in its outbox and the lane's
# archive, and the PASS row review-go writes after it; its id in GO_ID
go() {
  local id m; N=$((N + 1)); id="$(uuid "$N")"; GO_ID="$id"
  m="$(printf '{"body":"GO %s","files":[],"from":"c-003","kind":"task","msg_id":"%s","task_id":"dispatch-t%s","to":"%s","ts":"2026-12-17T07:07:%02dZ","v":1}' "$2" "$id" "$N" "$1" "$N")"
  printf '%s' "$m" >"$SR/c-003/outbox/20261217T070706Z--c-003--go-${id:0:8}.json"
  mkdir -p "$SR/$1/archive"; printf '%s' "$m" >"$SR/$1/archive/20261217T070706Z--c-003--go-${id:0:8}.json"
  [[ -n "${3:-}" ]] || echo "PASS 2026-12-17T07:07:08Z $(uuid 9$N) dispatch-t$N $1 g-525 $2" >>"$SR/dispatch/automation.log"
}
# lanewt <id>: a linked worktree of the main clone on branch <id>-x at origin/master
lanewt() {
  local d="$T/wt/$1"
  git -C "$T/main" fetch -q origin
  git -C "$T/main" worktree add -q -b "$1-x" "$d" origin/master 2>/dev/null
  mkdir -p "$SR/$1/lifetime"
  echo "$d"
}
commit() { printf '%s\n' "$3" >"$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "feat(x, SPL-1): $2"; git -C "$1" rev-parse HEAD; }
run() {  # <id> [VAR=value]...
  local l="$1"; shift
  SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$T/wt/$l" FETCH_FRESH_MAX_AGE=0 AGENT_ID="$l" TMPDIR="$T/tmp" "$@" 2>&1
}
st() { run "$1" PUSH_CMD=status >/dev/null; [ "$?" -ne 3 ]; }
verdict() { wait_event 90 st "$1"; run "$1" PUSH_CMD=status; }
train() {
  SNIPPET='cd "$WT" && do_spl_land_train' in_orc WT="$T/main" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" LAND_TRAIN_SEND_CMD="bash $T/send.sh" \
    LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )) 2>&1
}
has() { grep -qF -- "$2" <<<"$3" && pass "$1" || { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 15; }; }
master() { git --git-dir="$B" rev-parse master; }
on_master() { git --git-dir="$B" merge-base --is-ancestor "$1" master 2>/dev/null; }
pid() { git -C "$T/main" show "$1" | git patch-id --stable | cut -d" " -f1; }
on_master_patch() { git -C "$T/main" fetch -q origin; [[ -n "$(pid "$1")" && "$(pid "$1")" == "$(pid origin/master)" ]]; }
queued() { git --git-dir="$B" for-each-ref --format='%(refname)' refs/land-queue/ | grep -cE '/[0-9]{6}$'; }
first() { sed -n 1p "$SR/$1/lifetime/push-master/status" 2>/dev/null; }

# 1. RED of the row: a GO'd master push with LAND_TRAIN=1 enqueues, never pushes itself
W="$(lanewt c-101)"; A="$(commit "$W" a.txt a)"; go c-101 "$A"
M0="$(master)"
out="$(run c-101 LAND_TRAIN=1)"; rc=$?
has "1. start enqueues the GO'd head" "queued as land queue entry 000001" "$out"
[[ "$rc" == 0 && "$(master)" == "$M0" ]] && ! on_master "$A" && pass "1. master unchanged: the GO'd push did not push itself" || fail "1. rc $rc, master moved or A on master"
[[ "$(first c-101)" == "QUEUED $A" ]] && pass "1. the status file says QUEUED <sha>" || fail "1. status first line: $(first c-101)"
grep -q "try 1/" "$SR/c-101/lifetime/push-master/log" 2>/dev/null && fail "1. a push worker ran" || pass "1. no push worker ran"
notrunning() { [[ "$(first c-101)" != RUNNING ]]; }
wait_event 60 notrunning
[[ "$(master)" == "$M0" ]] && ! on_master "$A" && pass "1. after any worker would have ended, master is still unchanged" || fail "1. the GO'd head was pushed by the lane itself"
out="$(run c-101 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 3 ]] && pass "1. status exit 3 while queued" || fail "1. status exit $rc"
has "1. status reads the queue" "land queue: entry 000001 queued, 1 of 1 in line" "$out"
out="$(run c-101 LAND_TRAIN=1)"
has "1. a second start finds it queued" "queued as land queue entry 000001" "$out"
[[ "$(queued)" == 1 ]] && pass "1. still one entry" || fail "1. entries: $(queued)"

# 2. the train lands it; status reads it as PUSHED <top>
out="$(train)"
has "2. the train lands the entry" "LANDED LAND-TRAIN: " "$out"
out="$(run c-101 PUSH_CMD=status)"; rc=$?
top="$(sed -n '1s/^PUSHED //p' <<<"$out")"
[[ "$rc" == 0 && "$top" == "$(master)" ]] && pass "2. status exit 0, PUSHED <master's new top>" || { fail "2. rc $rc, top '$top'"; printf '%s\n' "$out" | sed 's/^/    | /'; }
has "2. it names the train entry" "by=land-train entry 000001" "$out"
on_master_patch "$A" && pass "2. the GO'd patch is master's top" || fail "2. A's patch is not on master"
[[ "$(first c-101)" == "PUSHED $top" ]] && pass "2. the status file now starts with PUSHED" || fail "2. status first line: $(first c-101)"

# 3. no GO for HEAD, LAND_TRAIN=0, a review/ branch: today's push
W="$(lanewt c-102)"; C="$(commit "$W" c.txt c)"
out="$(run c-102 LAND_TRAIN=1)"
has "3. no GO for HEAD: it says so" "no GO ${C:0:12} for c-102: it pushes itself" "$out"
out="$(verdict c-102)"
has "3. no GO for HEAD: PUSHED by its own worker" "PUSHED $C" "$out"
W="$(lanewt c-103)"; D="$(commit "$W" d.txt d)"; go c-103 "$D"
out="$(run c-103 LAND_TRAIN=0)"; out="$(verdict c-103)"
has "3. LAND_TRAIN=0 with a GO: it pushes itself (the undo)" "PUSHED $D" "$out"
W="$(lanewt c-104)"; E="$(commit "$W" e.txt e)"; go c-104 "$E"
out="$(run c-104 LAND_TRAIN=1 PUSH_BRANCH=review/c-104)"; out="$(verdict c-104)"
has "3. a review/ branch with a GO: pushed there" "PUSHED $E" "$out"
git --git-dir="$B" merge-base --is-ancestor "$E" review/c-104 2>/dev/null && ! on_master "$E" && [[ "$(queued)" == 1 ]] &&
  pass "3. on review/c-104, not on master, not queued" || fail "3. the review push went elsewhere"

# 4. the setting
git -C "$T/main" fetch -q origin && git -C "$T/main" checkout -q --detach origin/master
v="$(SNIPPET='cd "$WT" && _spl_push_master_cnf origin land_train enqueue' in_orc WT="$T/main" 2>&1)"
[[ -z "$v" ]] && pass "4. no enqueue key on master reads nothing (off)" || fail "4. read '$v'"
printf 'env:\n  land_train:\n    max: 4\n    enqueue: 1 # the train\n' >"$T/main/$CNF"
git -C "$T/main" add "$CNF" && git -C "$T/main" commit -qm "cnf: enqueue" && git -C "$T/main" push -q origin HEAD:master
W="$(lanewt c-105)"; F="$(commit "$W" f.txt f)"; go c-105 "$F" ; GF="$GO_ID"
rm -f "$SR/c-105/archive/"*.json
out="$(run c-105)"
has "4. cnf enqueue 1, no GO in the archive: it pushes itself" "no GO ${F:0:12} for c-105" "$out"
verdict c-105 >/dev/null
W="$(lanewt c-106)"; H="$(commit "$W" h.txt h)"; go c-106 "$H"; GH="$GO_ID"
rm -f "$SR/c-106/archive/"*.json
out="$(run c-106 PUSH_GO="$GH")"
has "4. cnf enqueue 1 + PUSH_GO: queued" "queued as land queue entry 000002" "$out"
on_master "$H" && fail "4. H was pushed" || pass "4. H not pushed by the lane"
: "$GF"

# 5. a refused enqueue never pushes
W="$(lanewt c-107)"; K="$(commit "$W" k.txt k)"; go c-107 "$K" nopass
M1="$(master)"
out="$(run c-107 LAND_TRAIN=1)"; rc=$?
has "5. the queue's refusal is reported" "REFUSED the land queue refused ${K:0:12}" "$out"
has "5. its reason: no PASS row" "(b) automation.log has no PASS row" "$out"
[[ "$rc" == 1 && "$(master)" == "$M1" && "$(queued)" == 2 ]] && pass "5. exit 1, master unchanged, nothing queued" || fail "5. rc $rc, entries $(queued)"
out="$(run c-107 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && pass "5. status exit 1" || fail "5. status exit $rc"

# 6. a sent-back entry (released with no land)
out="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$T/main" LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000002 DRY_RUN=0 2>&1)"
has "6. setup: entry 000002 released by hand" "OK released land queue entry 000002" "$out"
out="$(run c-106 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && pass "6. status exit 1" || fail "6. status exit $rc"
has "6. it says the train sent it back" "released (hand), not landed" "$out"
has "6. and what to do" "ask for a delta GO" "$out"

# 7. R7 W1: a sent-back entry never reads PUSHED from another entry's land
W="$(lanewt c-110)"; A7="$(commit "$W" a7.txt a7)"; go c-110 "$A7"
out="$(run c-110 LAND_TRAIN=1)"
has "7. setup: A queued" "queued as land queue entry 000003" "$out"
B7="$(commit "$W" bad.txt b7)"; go c-110 "$B7"
out="$(run c-110 LAND_TRAIN=1)"
has "7. setup: B queued on top of A" "queued as land queue entry 000004" "$out"
out="$(train)"
has "7. setup: the train lands one lane" "LANDED LAND-TRAIN: " "$out"
git --git-dir="$B" log --format=%s master | grep 'a7.txt' >/dev/null && pass "7. A landed" || fail "7. A not on master"
out="$(run c-110 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && pass "7. B's status exit 1" || { fail "7. B's status exit $rc"; printf '%s\n' "$out" | sed 's/^/    | /'; }
has "7. B reads its own release: sent back" "released (sent-back), not landed" "$out"
git --git-dir="$B" log --format=%s master | grep 'bad.txt' >/dev/null && fail "7. B is on master" || pass "7. B is not on master"

# 8. R7 W2: the GO'd head rebased onto a moved master is still the train's
W="$(lanewt c-111)"; P8="$(commit "$W" p8.txt p8)"; go c-111 "$P8"
git -C "$T/main" fetch -q origin && git -C "$T/main" checkout -q --detach origin/master
printf 'q\n' >"$T/main/q8.txt"; git -C "$T/main" add q8.txt && git -C "$T/main" commit -qm "feat(x, SPL-1): q8.txt" && git -C "$T/main" push -q origin HEAD:master
git -C "$W" fetch -q origin && git -C "$W" rebase -q origin/master
P8R="$(git -C "$W" rev-parse HEAD)"
[[ "$P8R" != "$P8" ]] && pass "8. setup: the rebase gave HEAD a new sha" || fail "8. setup: HEAD unchanged"
M8="$(master)"
out="$(run c-111 LAND_TRAIN=1)"; rc=$?
has "8. it finds the GO'd sha by its patch" "the GO'd ${P8:0:12} is queued, not HEAD" "$out"
has "8. and queues it" "queued as land queue entry 000005" "$out"
[[ "$rc" == 0 && "$(master)" == "$M8" ]] && pass "8. exit 0, master unchanged: no self-push" || fail "8. rc $rc, master moved"
[[ "$(first c-111)" == "QUEUED $P8" ]] && pass "8. the status file says QUEUED <the GO'd sha>" || fail "8. status first line: $(first c-111)"

echo "spl-push-master-train: $fails failure(s)"
[[ "$fails" == 0 ]]
