#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land queue (spec 206 F3 row R09, SPL-7859): do_spl_land_queue
# and the pre-push hook's land-queue check, on a temp bare origin, a fake
# spool (the lease, the holder's outbox, dispatch/automation.log) and the REAL
# hook (each clone's tree links csi-spl-orc to this one, so the hook sources
# this tree's spl-land-queue.func.sh).
#   1. a GO'd lane: GO <sha> from the holder to it + its PASS row, sha not on
#      master -> check OK, enqueue a dry run unless DRY_RUN=0, then entry
#      000001 (through the real hook); a second enqueue of it is a no-op
#   2. RED: no GO -> refused, by the action and by a hand push of the ref:
#      2a a WAIT row only (rc 10, no GO sent); 2b an owner-go hold (rc 4, no
#      GO, no PASS row); 2c a GO but no PASS row; 2d a GO from another seat;
#      2e a GO to another lane; 2f a GO for another sha; 2g no live lease
#      holder; 2h the holder on another machine
#   3. RED: an already-landed docs-only sha with its docs-only GO, its
#      POSTLAND row and its post-land PASS row -> refused (d), by the action
#      and by a hand push
#   4. RED: two enqueues race to one number: lane B's first claim push loses
#      000002 to lane C (its hook lets C in first) -> B takes 000003
#   5. RED: a moved ref (a forced push over 000001) -> refused by the hook;
#      a malformed entry (not empty-tree) and a misnamed ref -> refused
#   6. show lists the queued entries; RED (R7 c-143 W1): another lane's
#      release of 000001 (by the action, by a hand -done, with no AGENT_ID)
#      is refused; release is a dry run unless DRY_RUN=0, its own lane writes
#      000001-done through the hook, show drops it
#   7. RED (SPL-8288): a delete is refused unless it is the land step's prune:
#      7a a hand delete of a queued entry; 7b of a released pair under 24 h
#      old; 7c of a release alone; 7d of an old released pair with no live
#      holder here; then the prune (on release, holder live) deletes the old
#      pair 000002 through the real hook; 7e a reused number (000002 again,
#      a valid GO'd entry) is refused; 7g (R7 c-143 W1 repro) another lane's
#      forged old release of the queued 000003, holder live, is refused and
#      nothing is pruned; 7f the holder's old release of the top entry is
#      kept by the prune and its hand delete refused
#   8. RED (R7 c-231 W1): the train (LT_HOLDER) releases what it landed while
#      its land slot claim is live, after the lease went c-003 -> c-004 or
#      stale during its gate; without a live claim (control) or as another
#      lane with the train's slot number it is refused; N1 the live holder
#      releases an entry with no lane line; also past the claim's cap
#      (R7 c-259 W1) and beside another lane's live claim made before the
#      train's (R7 c-282 W1)
# Every case runs on an awk without {n} regex intervals (make_trad_awk), as on
# Debian 12's mawk: with one in the claim's pick, case 4 is RED (SPL-8323).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID LAND_QUEUE_BY LT_HOLDER LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LEASE_MACHINE LEASE_STALE SPL_PREPUSH_OVERRIDE SPL_PREPUSH_TIER
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
export IN_ORC_RUN="spl-land-queue spl-land-slot spl-dispatch-lease"
# shellcheck source=trad-awk-wrap.inc.sh
source "$TEST_DIR/trad-awk-wrap.inc.sh"
make_trad_awk "$T/trad-awk" || fail "0. could not build the trad-awk wrapper"
export PATH="$T/trad-awk:$PATH"
iv='{6}'  # apart from the awk line: awk-no-intervals.tst.sh scans this file
[[ -z "$(echo 000002 | awk "/^[0-9]$iv\$/")" && "$(echo 000002 | awk '/^[0-9]+$/')" == 000002 ]] \
  && pass "0. awk on PATH has no {n} intervals" || fail "0. awk on PATH still matches {6}"
HOOKS="$PROJ_ROOT/src/bash/features/spawn-agents/hooks"
SR="$T/spool" BX=tb
export SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" SPL_PREPUSH_LOG_DIR="$T/pplog"
mkdir -p "$SR/dispatch" "$SR/c-003/outbox"
: >"$SR/dispatch/automation.log"
lease() { printf '%s %s\n' "$1" "$(($(date +%s) - ${2:-0}))" >"$SR/dispatch/lease"; }
lease c-003

B="$T/origin.git"
G=(-c user.name=lane -c user.email=lane@example.com -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/seed" 2>/dev/null
echo base >"$T/seed/base.txt"; git -C "$T/seed" add base.txt; git -C "$T/seed" "${G[@]}" commit -qm base
echo doc >"$T/seed/doc.md"; git -C "$T/seed" add doc.md; git -C "$T/seed" "${G[@]}" commit -qm "docs(doc, SPL-1): landed docs-only"
git -C "$T/seed" push -q origin HEAD:master
DOCS="$(git -C "$T/seed" rev-parse HEAD)"
# A lane clone: the real hook, the tree's csi-spl-orc a link to this one
clone() {
  git "${G[@]}" clone -q "$B" "$T/$1" 2>/dev/null
  git -C "$T/$1" config user.name lane; git -C "$T/$1" config user.email lane@example.com
  git -C "$T/$1" config core.hooksPath "${2:-$HOOKS}"
  ln -s "$PROJ_ROOT" "$T/$1/csi-spl-orc"; echo csi-spl-orc >>"$T/$1/.git/info/exclude"
  echo "$1" >"$T/$1/$1.txt"; git -C "$T/$1" add "$1.txt"; git -C "$T/$1" commit -qm "feat(x, SPL-1): $1"
  git -C "$T/$1" rev-parse HEAD
}
A="$(clone lane-a)"; Bs="$(clone lane-b)"; C="$(clone lane-c)"
uuid() { printf '%08x-0000-4000-8000-%012x\n' "$1" "$1"; }
# go <n> <from> <to> <body>: a message in the holder's outbox; prints its id
go() {
  local id; id="$(uuid "$1")"
  printf '{"body":"%s","files":[],"from":"%s","kind":"task","msg_id":"%s","task_id":"dispatch-x","to":"%s","ts":"2026-12-13T07:07:06Z","v":1}' \
    "$4" "$2" "$id" "$3" >"$SR/c-003/outbox/20261213T070706Z--$2--go-${id:0:8}.json"
  echo "$id"
}
passrow() { echo "PASS 2026-12-13T07:07:08Z $(uuid 9$1) dispatch-x $2 g-525 $3" >>"$SR/dispatch/automation.log"; }
q() {  # <clone> [VAR=value]... -> the action's output, rc in $T/rc
  local wt="$T/$1"; shift
  SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$wt" SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" \
    SPL_PREPUSH_LOG_DIR="$T/pplog" "$@" 2>&1
}
has() { grep -qF -- "$2" <<<"$3" && pass "$1" || { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 12; }; }
lacks() { grep -qF -- "$2" <<<"$3" && { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 12; } || pass "$1"; }
remote_has() { [[ -n "$(git -C "$T/seed" ls-remote "$B" "$1")" ]]; }
# entry <clone> <seq> <lane> <sha> <go> [title]: a hand-made entry commit
entry() {
  git -C "$T/$1" -c user.name=x -c user.email=x@x commit-tree "$(git -C "$T/$1" mktree </dev/null)" \
    -m "${6:-land-queue $2}" -m "lane: $3
sha: $4
go: $5
at: 1"
}
handpush() { git -C "$T/$1" push -q origin "$2" 2>&1; }  # <clone> <refspec>
own() { SNIPPET="_spl_land_slot_owner $1@$BX" in_orc 2>/dev/null; }

# 1. a GO'd lane
GA="$(go 1 c-003 c-101 "GO $A")"; passrow 1 c-101 "$A"
out="$(q lane-a LAND_QUEUE_CMD=check LAND_QUEUE_GO="$GA" AGENT_ID=c-101)"
has "1. check: GO + PASS row + unlanded -> OK" "OK LAND-QUEUE: GO $GA from c-003 to c-101" "$out"
out="$(q lane-a LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GA" AGENT_ID=c-101)"
has "1. enqueue is a dry run unless DRY_RUN=0" "DRY_RUN would enqueue" "$out"
remote_has refs/land-queue/000001 && fail "1. the dry run pushed an entry" || pass "1. the dry run pushed nothing"
out="$(q lane-a LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GA" AGENT_ID=c-101 DRY_RUN=0)"
has "1. enqueue -> entry 000001" "as land queue entry 000001" "$out"
remote_has refs/land-queue/000001 && pass "1. 000001 is on the origin (through the real hook)" || fail "1. 000001 is not on the origin"
grep -q "LAND-QUEUE .*land-queue: refs/land-queue/000001: GO $GA" "$T/pplog/pre-push.log" && pass "1. the hook checked the entry" || fail "1. no LAND-QUEUE line in the hook log"
e1="$(git -C "$T/seed" fetch -q origin 'refs/land-queue/*:refs/land-queue/*' && git -C "$T/seed" log -1 --format=%B refs/land-queue/000001)"
has "1. the entry names the lane with a hashed box" "lane: $(own c-101)" "$e1"
has "1. the entry names the sha and the GO" "sha: $A
go: $GA" "$e1"
lacks "1. the entry names no box literal" "@$BX" "$e1"
out="$(q lane-a LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GA" AGENT_ID=c-101 DRY_RUN=0)"
has "1. a second enqueue of the same sha is a no-op" "is queued already as 000001" "$out"

# 2. RED: no GO
refused() {  # <label> <expected reason> <go> [sha]: the action on lane-b, then a hand push of the same entry
  local label="$1" why="$2" g="$3" sh="${4:-$Bs}"
  out="$(q lane-b LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID=c-102 LAND_QUEUE_GO="$g" LAND_QUEUE_SHA="$sh")"
  has "$label: the action refuses" "REFUSED LAND-QUEUE: $why" "$out"
  out="$(handpush lane-b "$(entry lane-b 000009 "$(own c-102)" "$sh" "$g"):refs/land-queue/000009")"
  has "$label: the hook refuses a hand push" "land-queue: REFUSED refs/land-queue/000009: $why" "$out"
  remote_has refs/land-queue/000009 && fail "$label: 000009 reached the origin" || pass "$label: nothing reached the origin"
}
echo "WAIT 2026-12-13T07:07:08Z $(uuid 902) dispatch-x c-102 g-525 $Bs some-seat" >>"$SR/dispatch/automation.log"
refused "2a. a WAIT row only" "(a) no message $(uuid 2) in the outbox" "$(uuid 2)"
echo "2026-12-13T07:07:08Z review-go $(uuid 903) action=refused rc=4 task=dispatch-x holder=c-003 note_rc=0 why=owner-go" >>"$SR/dispatch/automation.log"
refused "2b. an owner-go hold" "(a) no message $(uuid 3) in the outbox" "$(uuid 3)"
G4="$(go 4 c-003 c-102 "GO $Bs")"
refused "2c. a GO but no PASS row" "(b) automation.log has no PASS row for c-102" "$G4"
passrow 2 c-102 "$Bs"
G5="$(go 5 c-555 c-102 "GO $Bs")"
refused "2d. a GO from another seat" "(a) message $G5 is from c-555, not the lease holder c-003" "$G5"
G6="$(go 6 c-003 c-777 "GO $Bs")"
refused "2e. a GO to another lane" "(a) message $G6 is to c-777@$BX, not the lane c-102" "$G6"
G7="$(go 7 c-003 c-102 "GO $A")"
refused "2f. a GO for another sha" "(c) GO $G7 is for ${A:0:12}, not the entry's ${Bs:0:12}" "$G7"
lease c-003 999
refused "2g. a stale lease" "(a) no live dispatch lease holder" "$G4"
lease c-003@far-box
refused "2h. the holder on another machine" "(a) the dispatch lease is held by c-003@far-box on another machine" "$G4"
lease c-003
G8="$(go 8 c-003 c-102@$BX "GO $Bs (the reviewed sha $Bs)")"
out="$(q lane-b LAND_QUEUE_CMD=check AGENT_ID=c-102 LAND_QUEUE_GO="$G8")"
has "2. control: the same lane with its GO (to <id>@<box>) and PASS row -> OK" "OK LAND-QUEUE: GO $G8" "$out"

# 3. RED: a landed docs-only sha
GD="$(go 10 c-003 c-102 "GO $DOCS")"
echo "POSTLAND 2026-12-13T07:07:08Z $(uuid 910) dispatch-x c-102 $DOCS due=2026-12-13T08:07:08Z n=1" >>"$SR/dispatch/automation.log"
passrow 10 c-102 "$DOCS"
refused "3. a landed docs-only sha" "(d) ${DOCS:0:12} is on origin/master already" "$GD" "$DOCS"

# 4. RED: two enqueues race to one number. Lane B's hook first lets lane C's
# entry 000002 in (a valid one, pushed with no hook), then runs the real hook.
GC="$(go 11 c-003 c-103 "GO $C")"; passrow 11 c-103 "$C"
EC="$(entry lane-c 000002 "$(own c-103)" "$C" "$GC")"
mkdir -p "$T/racehooks"
cat >"$T/racehooks/pre-push" <<EOF
#!/bin/bash
if [ ! -e "$T/raced" ]; then : >"$T/raced"; git -C "$T/lane-c" -c core.hooksPath=/dev/null push -q origin "$EC:refs/land-queue/000002"; fi
exec bash "$HOOKS/pre-push" "\$@"
EOF
chmod +x "$T/racehooks/pre-push"
git -C "$T/lane-b" config core.hooksPath "$T/racehooks"
out="$(q lane-b LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID=c-102 LAND_QUEUE_GO="$G8")"
git -C "$T/lane-b" config core.hooksPath "$HOOKS"
has "4. the lane that lost the race takes the next number" "as land queue entry 000003" "$out"
[[ "$(git -C "$T/seed" ls-remote "$B" refs/land-queue/000002 | cut -f1)" == "$EC" ]] && pass "4. 000002 stays lane C's" || fail "4. 000002 is not lane C's entry"
git -C "$T/seed" fetch -q --prune origin '+refs/land-queue/*:refs/land-queue/*'
has "4. 000003 is lane B's" "lane: $(own c-102)" "$(git -C "$T/seed" log -1 --format=%B refs/land-queue/000003)"

# 5. RED: a moved ref, a malformed entry, a misnamed ref
EM="$(entry lane-a 000001 "$(own c-101)" "$A" "$GA")"
out="$(handpush lane-a "+$EM:refs/land-queue/000001")"
has "5. a forced push over 000001 -> refused" "land-queue: REFUSED refs/land-queue/000001: refs/land-queue/000001 exists on origin" "$out"
[[ "$(git -C "$T/seed" ls-remote "$B" refs/land-queue/000001 | cut -f1)" != "$EM" ]] && pass "5. 000001 did not move" || fail "5. 000001 moved"
out="$(handpush lane-a "$A:refs/land-queue/000020")"
has "5. a non-empty-tree entry -> refused" "REFUSED refs/land-queue/000020: not an empty-tree, parentless 'land-queue 000020' commit" "$out"
out="$(handpush lane-a "$EM:refs/land-queue/x1")"
has "5. a misnamed ref -> refused" "REFUSED refs/land-queue/x1: refs/land-queue/x1 is not refs/land-queue/NNNNNN[-done]" "$out"
out="$(SPL_PREPUSH_OVERRIDE=1 handpush lane-b "$(entry lane-b 000021 "$(own c-102)" "$Bs" "$(uuid 2)"):refs/land-queue/000021")"
has "5. SPL_PREPUSH_OVERRIDE=1 does not skip the check" "REFUSED refs/land-queue/000021" "$out"

# 6. show, release, delete
out="$(q lane-a)"
has "6. show lists 000001" "land queue 000001 queued c-101@$BX ${A:0:12} go ${GA:0:8}" "$out"
has "6. show lists 000003" "land queue 000003 queued c-102@$BX ${Bs:0:12}" "$out"
out="$(q lane-a LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000001)"
has "6. release is a dry run unless DRY_RUN=0" "DRY_RUN would release land queue entry 000001" "$out"
out="$(q lane-b LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000001 DRY_RUN=0 AGENT_ID=c-102)"
has "6. RED: another lane's release of 000001 -> refused" "FATAL LAND-QUEUE: the release of 000001 was refused" "$out"
D1="$(git -C "$T/lane-b" -c user.name=x -c user.email=x@x commit-tree "$(git -C "$T/lane-b" mktree </dev/null)" -m "land-queue 000001 done" -m "why: hand
at: 1")"
git -C "$T/lane-b" fetch -q origin '+refs/land-queue/*:refs/land-queue/*'
out="$(AGENT_ID=c-102 handpush lane-b "$D1:refs/land-queue/000001-done")"
has "6. RED: another lane's hand -done of 000001 -> refused by the hook" "REFUSED refs/land-queue/000001-done: c-102 is neither the lane of 000001 (c-101@$BX)" "$out"
out="$(handpush lane-b "$D1:refs/land-queue/000001-done")"
has "6. RED: a hand -done with no AGENT_ID -> refused" "REFUSED refs/land-queue/000001-done: no pusher id" "$out"
remote_has refs/land-queue/000001-done && fail "6. another lane released 000001" || pass "6. 000001 stays queued"
out="$(q lane-a LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000001 DRY_RUN=0 AGENT_ID=c-101)"
has "6. its own lane's release writes 000001-done" "OK released land queue entry 000001 (hand)" "$out"
remote_has refs/land-queue/000001-done && pass "6. 000001-done is on the origin (through the real hook)" || fail "6. no 000001-done on the origin"
lacks "6. show drops a released entry" "land queue 000001" "$(q lane-a)"
remote_has refs/land-queue/000001 && pass "6. a fresh released pair is kept by the release's prune" || fail "6. 000001 was pruned under 24 h"

# 7. RED: a delete is the land step's prune only. delete <label> <refspec>... -> refused, nothing removed
deleted() {
  local label="$1" rc; shift
  out="$(git -C "$T/lane-a" push -q origin "$@" 2>&1)"; rc=$?
  has "$label: refused" "land-queue: REFUSED" "$out"
  [[ "$rc" != 0 ]] && pass "$label: the push failed (rc $rc)" || fail "$label: the push passed"
  for r in "$@"; do remote_has "refs/land-queue/${r#:refs/land-queue/}" || fail "$label: ${r#:} left the origin"; done
}
deleted "7a. a hand delete of the queued entry 000003" ":refs/land-queue/000003"
has "7a. the reason" "a delete is only the land step's prune" "$out"
deleted "7b. a hand delete of the released pair 000001, under 24 h old" ":refs/land-queue/000001" ":refs/land-queue/000001-done"
has "7b. the reason" "000001 was released under 24 h ago" "$out"
OLD=$(( $(date +%s) - 90000 ))
lease c-003 999
out="$(q lane-c LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000002 DRY_RUN=0 LAND_QUEUE_NOW="$OLD" AGENT_ID=c-103)"
has "7. 000002 released 25 h ago by its lane (holder stale: no prune)" "OK released land queue entry 000002 (hand)" "$out"
remote_has refs/land-queue/000002 && pass "7. with no live holder here the release prunes nothing" || fail "7. 000002 was pruned with no live holder"
git -C "$T/lane-a" fetch -q origin '+refs/land-queue/*:refs/land-queue/*'
deleted "7c. a hand delete of the old release 000002-done alone" ":refs/land-queue/000002-done"
has "7c. the reason" "delete 000002 and 000002-done together" "$out"
deleted "7d. a hand delete of the old pair 000002 with no live holder here" ":refs/land-queue/000002" ":refs/land-queue/000002-done"
has "7d. the reason" "only the land step on the holder's box prunes" "$out"
lease c-003
out="$(SNIPPET='cd "$WT" && _spl_land_queue_prune "$WT" origin' in_orc WT="$T/lane-a" SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" SPL_PREPUSH_LOG_DIR="$T/pplog" 2>&1)"
has "7. the prune deletes the old released pair 000002" "OK pruned land queue pair 000002" "$out"
! remote_has refs/land-queue/000002 && ! remote_has refs/land-queue/000002-done && pass "7. 000002 and its release left the origin (through the real hook)" || fail "7. the prune left 000002 on the origin"
grep -q "LAND-QUEUE .*refs/land-queue/000002: the land step's prune of the released pair 000002" "$T/pplog/pre-push.log" && pass "7. the hook logged the prune" || fail "7. no prune line in the hook log"
remote_has refs/land-queue/000001 && remote_has refs/land-queue/000003 && pass "7. the prune left the fresh pair and the queued top" || fail "7. the prune took too much"
out="$(handpush lane-c "$EC:refs/land-queue/000002")"
has "7e. a reused number (000002 again) -> refused" "REFUSED refs/land-queue/000002: 000002 is not above the top entry 000003 on origin" "$out"
remote_has refs/land-queue/000002 && fail "7e. 000002 came back" || pass "7e. 000002 stays gone"
out="$(q lane-a LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000003 DRY_RUN=0 LAND_QUEUE_NOW="$OLD" AGENT_ID=c-101)"
has "7g. RED: lane-a's forged old release of lane-b's queued 000003 (holder live) -> refused" "FATAL LAND-QUEUE: the release of 000003 was refused" "$out"
lacks "7g. nothing pruned" "OK pruned" "$out"
remote_has refs/land-queue/000003 && ! remote_has refs/land-queue/000003-done && pass "7g. 000003 stays queued on the origin" || fail "7g. 000003 left the line"
out="$(q lane-a LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000003 DRY_RUN=0 LAND_QUEUE_NOW="$OLD" AGENT_ID=c-003)"
has "7f. the top 000003 released 25 h ago by the live holder" "OK released land queue entry 000003 (hand)" "$out"
remote_has refs/land-queue/000003 && pass "7f. the prune keeps the top entry" || fail "7f. the prune deleted the top entry"
deleted "7f. a hand delete of the old top pair 000003" ":refs/land-queue/000003" ":refs/land-queue/000003-done"
has "7f. the reason" "000003 is the top entry" "$out"

# 8. RED (R7 c-231 W1): the train releases what it landed after the lease
#    changed hands, or went stale, during its gate; N1: the live holder
#    releases an entry with no lane line
newsha() {  # <clone> <n>: a fresh lane commit, printed
  echo "$2" >"$T/$1/$1-$2.txt"; git -C "$T/$1" add "$1-$2.txt"; git -C "$T/$1" commit -qm "feat(x, SPL-1): $1 $2"
  git -C "$T/$1" rev-parse HEAD
}
A8="$(newsha lane-a 8)"; G81="$(go 81 c-003 c-101 "GO $A8")"; passrow 81 c-101 "$A8"
B8="$(newsha lane-b 8)"; G82="$(go 82 c-003 c-102 "GO $B8")"; passrow 82 c-102 "$B8"
has "8. lane-a's new sha queued as 000004" "as land queue entry 000004" "$(q lane-a LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$G81" AGENT_ID=c-101 DRY_RUN=0)"
has "8. lane-b's new sha queued as 000005" "as land queue entry 000005" "$(q lane-b LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$G82" AGENT_ID=c-102 DRY_RUN=0)"
rel() {  # <clone> <seq> [VAR=value]...: _spl_land_queue_release as the train calls it
  local wt="$T/$1" sq="$2"; shift 2
  SNIPPET='cd "$WT" && _spl_land_queue_release "$WT" origin "$SQ" landed-test' in_orc WT="$wt" SQ="$sq" SPOOL_ROOT="$SR" \
    SPOOL_BOX_TAG="$BX" SPL_PREPUSH_LOG_DIR="$T/pplog" "$@" 2>&1
}
lease c-004
out="$(rel lane-c 000004 LT_HOLDER=c-003)"
has "8. RED control: the train (holder read c-003) with no live slot claim, lease now c-004 -> refused" "FATAL LAND-QUEUE: the release of 000004 was refused" "$out"
TS="$(SNIPPET='cd "$WT" && _spl_land_slot_claim "$WT" origin "$(_spl_land_slot_owner land-train@$(spl_box_name))" "$SH"' in_orc WT="$T/lane-c" SH="$A8" SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" SPL_PREPUSH_LOG_DIR="$T/pplog" 2>/dev/null)"
[[ "$TS" =~ ^[0-9]{6}$ ]] && pass "8. the train claims land slot $TS" || fail "8. no train slot claim (got '$TS')"
out="$(rel lane-c 000004 LAND_QUEUE_TRAIN="$TS" AGENT_ID=c-102)"
has "8. RED: another lane with the train's slot number but no LT_HOLDER -> refused" "FATAL LAND-QUEUE: the release of 000004 was refused" "$out"
out="$(rel lane-c 000004 LT_HOLDER=c-003)"
has "8. W1: lease handed c-003 -> c-004 during the gate, the train releases 000004" "OK released land queue entry 000004 (landed-test)" "$out"
grep -q "refs/land-queue/000004-done: released by the land train (c-003, land slot $TS running)" "$T/pplog/pre-push.log" && pass "8. the hook logged the train's release" || fail "8. no train release line in the hook log"
lease c-003 200
out="$(rel lane-c 000005 LT_HOLDER=c-003)"
has "8. W1: lease 200 s old (stale) during the gate, the train releases 000005" "OK released land queue entry 000005 (landed-test)" "$out"
lacks "8. show drops both landed entries" "queued" "$(q lane-a | grep -E 'land queue 00000[45]')"
mkent() {  # <seq>: an entry with no lane line, pushed past the hook (scratch origin only)
  local e; e="$(git -C "$T/lane-a" -c user.name=x -c user.email=x@x commit-tree "$(git -C "$T/lane-a" mktree </dev/null)" -m "land-queue $1" -m "sha: $A8
at: 1")"
  git -C "$T/lane-a" push -q --no-verify origin "$e:refs/land-queue/$1" 2>/dev/null
}
# R7 c-259 W1: the train's gate outlives its claim's cap (3600 s here); the
# claim is still running (no -done, under the train's bound 7200 + 600 s)
mkent 000006; mkent 000007; mkent 000008
PAST=$(( $(date +%s) + 3700 )); OVER=$(( $(date +%s) + 7900 ))
lease c-004
out="$(rel lane-c 000006 LT_HOLDER=c-003 LAND_SLOT_NOW="$PAST")"
has "8. W1 r3: lease handed c-003 -> c-004, gate past the cap, the train releases 000006" "OK released land queue entry 000006 (landed-test)" "$out"
lease c-003 400
out="$(rel lane-c 000007 LT_HOLDER=c-003 LAND_SLOT_NOW="$PAST")"
has "8. W1 r3: lease 400 s old, gate past the cap, the train releases 000007" "OK released land queue entry 000007 (landed-test)" "$out"
lease c-004
out="$(rel lane-c 000008 LT_HOLDER=c-003 LAND_SLOT_NOW="$OVER")"
has "8. RED: past the train's own bound (7200 + 600 s) the claim no longer counts -> refused" "FATAL LAND-QUEUE: the release of 000008 was refused" "$out"
SNIPPET='cd "$WT" && _spl_land_slot_release "$WT" origin "$TS" train' in_orc WT="$T/lane-c" TS="$TS" SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" SPL_PREPUSH_LOG_DIR="$T/pplog" >/dev/null 2>&1
mkent 000009
lease c-004
out="$(rel lane-c 000009 LT_HOLDER=c-003)"
has "8. the train's slot released (-done): its stale holder id releases nothing" "FATAL LAND-QUEUE: the release of 000009 was refused" "$out"
out="$(rel lane-c 000009 LT_HOLDER=c-003 LAND_SLOT_NOW="$PAST")"
has "8. the released claim, past its cap too: nothing" "FATAL LAND-QUEUE: the release of 000009 was refused" "$out"
out="$(rel lane-c 000009 AGENT_ID=c-004)"
has "8. N1: the live holder releases 000009 (no lane line)" "OK released land queue entry 000009 (landed-test)" "$out"
# R7 c-282 W1: another lane's land slot claim, made before the train's, is
# still live (per-box landing runs them side by side); the release reads no
# LAND_SLOT_BOX_CAPS, so the one-line schedule calls the train's claim queued.
# The train's claim still counts: running is its own at, not the schedule.
slot() {  # <owner> <sha>: a land slot claim on the scratch origin, its number printed
  SNIPPET='cd "$WT" && _spl_land_slot_claim "$WT" origin "$(_spl_land_slot_owner "$OW")" "$SH"' in_orc WT="$T/lane-c" OW="$1" SH="$2" \
    SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX" SPL_PREPUSH_LOG_DIR="$T/pplog" 2>/dev/null
}
OS="$(slot c-201@box-0badc0de "$B8")"
[[ "$OS" =~ ^[0-9]{6}$ ]] && pass "8. another box's lane claims land slot $OS" || fail "8. no other slot claim (got '$OS')"
TS2="$(slot land-train "$A8")"
[[ "$TS2" =~ ^[0-9]{6}$ ]] && pass "8. the train claims land slot $TS2 after $OS" || fail "8. no second train slot claim (got '$TS2')"
mkent 000010; mkent 000011
lease c-004
out="$(rel lane-c 000010 LT_HOLDER=c-003)"
has "8. W1 r4: another lane's claim live ahead, lease c-003 -> c-004, the train releases 000010" "OK released land queue entry 000010 (landed-test)" "$out"
lease c-003 400
out="$(rel lane-c 000011 LT_HOLDER=c-003)"
has "8. W1 r4: another lane's claim live ahead, lease 400 s old, the train releases 000011" "OK released land queue entry 000011 (landed-test)" "$out"

echo "spl-land-queue: $fails failure(s)"
[[ "$fails" == 0 ]]
