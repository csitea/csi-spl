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
#      holder; 2h the holder on another machine: the check says `queued, NOT
#      checked` (SPL-9450, case 7 enqueues it); 2i a GO to <id>@<another
#      box> for the lane <id>@<that box> -> OK (SPL-8524); 2j a GO to another
#      id on another box; 2k a GO to <id>@<another box> for the lane <id> of
#      this box (bare, or <id>@<this box>) -> refused: the same agent is the
#      same id AND the same box (SPL-8524 round 2)
#   3. RED: an already-landed docs-only sha with its docs-only GO, its
#      POSTLAND row and its post-land PASS row -> refused (d), by the action
#      and by a hand push
#   4. RED: two enqueues race to one number: lane B's first claim push loses
#      000002 to lane C (its hook lets C in first) -> B takes 000003
#   5. RED: a moved ref (a forced push over 000001) -> refused by the hook;
#      a malformed entry (not empty-tree) and a misnamed ref -> refused
#   6. show lists the queued entries; release is a dry run unless DRY_RUN=0,
#      writes 000001-done through the hook, show drops it; RED: a hand
#      delete of an entry (000003) or of a release (000001-done) -> refused,
#      both stay on the origin (SPL-8288)
#   7. SPL-9450, off the holder's machine (a live lease held on another one):
#      7a an entry with no GO here at all -> `queued, NOT checked`, by the
#      action (enqueued through the real hook) and by a hand push; RED 7b a
#      sha on master already (d) and 7c a stale lease -> refused, both ways
#   8. SPL-9450, the dispatch seats swap the lease (LEASE_MASTER /
#      LEASE_FAILOVER): a GO the former holder sent -> OK; RED a GO in the
#      outbox of a seat that is no dispatch seat -> refused
#   9. SPL-9450 (review r1 W3, r2 W1, r2 N1; rewrite r1 W1 to W3): each
#      reviewer's newest VERDICT row (verdicts.log) of the sha decides: 9a no
#      log at all -> OK (no review was read since the rows exist; the PASS row
#      is still required); 9b RED a FAIL after the PASS, in each form (header,
#      read, open-w), and another reviewer's PASS after it -> refused, a newer
#      PASS of the SAME reviewer -> OK; review-go's old refusal text alone is
#      no verdict; 9c RED two seats, one FAIL, in either order; one seat's
#      newer PASS clears only its own FAIL; 9d RED a PASS sent before the FAIL
#      and written after it; 9e RED a cut row, last or not, cut anywhere; the
#      whole row of the same msg heals it; 9f RED an unreadable log, a
#      directory, a dangling link; 9g the writer; 9h an unreadable outbox file
#  10. SPL-9450, a lander (its go is the review msg, a LANDER row names it):
#      LANDER + PASS row of that msg -> OK and enqueued; RED the LANDER row of
#      another sha, no PASS row of that msg, a FAIL newer than the PASS, and
#      no LANDER row (and no GO) -> refused, by the action and the hook
# Every case runs on an awk without {n} regex intervals (make_trad_awk), as on
# Debian 12's mawk: with one in the claim's pick, case 4 is RED (SPL-8323).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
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
refused "2d. a GO from another seat" "(a) message $G5 is from c-555, not the dispatch seat c-003 whose outbox holds it" "$G5"
G6="$(go 6 c-003 c-777 "GO $Bs")"
refused "2e. a GO to another lane" "(a) message $G6 is to c-777@$BX, not the lane c-102" "$G6"
G7="$(go 7 c-003 c-102 "GO $A")"
refused "2f. a GO for another sha" "(c) GO $G7 is for ${A:0:12}, not the entry's ${Bs:0:12}" "$G7"
lease c-003 999
refused "2g. a stale lease" "(a) no live dispatch lease holder" "$G4"
lease c-003@far-box
out="$(q lane-b LAND_QUEUE_CMD=check AGENT_ID=c-102 LAND_QUEUE_GO="$G4")"
has "2h. the holder on another machine: the check is left to the train" "OK LAND-QUEUE: queued, NOT checked: the dispatch lease is held by c-003@far-box on another machine" "$out"
lease c-003
G8="$(go 8 c-003 c-102@$BX "GO $Bs (the reviewed sha $Bs)")"
out="$(q lane-b LAND_QUEUE_CMD=check AGENT_ID=c-102 LAND_QUEUE_GO="$G8")"
has "2. control: the same lane with its GO (to <id>@<box>) and PASS row -> OK" "OK LAND-QUEUE: GO $G8" "$out"
# SPL-8524: a holder enqueues the GO of an author on another box (it exited):
# the GO is to <id>@<other box>, the entry's lane is <id>@<other box> -> OK;
# a GO to another id on another box is still refused.
G9="$(go 9 c-003 c-102@far-box "GO $Bs")"
out="$(q lane-b LAND_QUEUE_CMD=check LAND_QUEUE_LANE=c-102@far-box LAND_QUEUE_GO="$G9")"
has "2i. a GO to <id>@<another box> for the lane <id>@<that box> -> OK" "OK LAND-QUEUE: GO $G9" "$out"
out="$(q lane-b LAND_QUEUE_CMD=enqueue LAND_QUEUE_LANE=c-102@far-box LAND_QUEUE_GO="$G9")"
has "2i. the entry's lane carries the author's box, not this one" "DRY_RUN would enqueue ${Bs:0:12} of $(SNIPPET="_spl_land_slot_owner c-102@far-box" in_orc 2>/dev/null) (GO $G9)" "$out"
out="$(q lane-b LAND_QUEUE_CMD=check LAND_QUEUE_LANE='c-102@Far Box' LAND_QUEUE_GO="$G9")"
has "2i. a lane that is no <id>[@<box>] is FATAL" "FATAL LAND-QUEUE: the lane (LAND_QUEUE_LANE, else AGENT_ID) must be <id> or <id>@<box>" "$out"
G12="$(go 12 c-003 c-777@far-box "GO $Bs")"
refused "2j. a GO to another id on another box" "(a) message $G12 is to c-777@far-box, not the lane c-102" "$G12"
# SPL-8524 round 2 (R7 W1): ids repeat across boxes, so a GO to c-102@far-box
# is no GO for c-102 of this box: refused by the action (bare lane, and the
# lane named with this box) and by the hook (refused() pushes an entry whose
# lane is c-102 of this box).
refused "2k. a GO to <id>@<another box> for the bare lane <id> of this box" "(a) message $G9 is to c-102@far-box, not the lane c-102@$BX" "$G9"
out="$(q lane-b LAND_QUEUE_CMD=check LAND_QUEUE_LANE="c-102@$BX" LAND_QUEUE_GO="$G9")"
has "2k. the same with the lane named <id>@<this box>" "REFUSED LAND-QUEUE: (a) message $G9 is to c-102@far-box, not the lane c-102@$BX" "$out"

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
out="$(q lane-a LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000001 DRY_RUN=0)"
has "6. release writes 000001-done" "OK released land queue entry 000001 (hand)" "$out"
remote_has refs/land-queue/000001-done && pass "6. 000001-done is on the origin (through the real hook)" || fail "6. no 000001-done on the origin"
lacks "6. show drops a released entry" "land queue 000001" "$(q lane-a)"
out="$(handpush lane-a ":refs/land-queue/000003")"; rc=$?
[[ "$rc" != 0 ]] && pass "6. a hand delete of an entry fails" || fail "6. a hand delete of an entry exited 0"
has "6. the hook refuses a hand delete of an entry" "land-queue: REFUSED refs/land-queue/000003: refs/land-queue/000003 is deleted" "$out"
remote_has refs/land-queue/000003 && pass "6. 000003 stays on the origin" || fail "6. 000003 was deleted"
out="$(handpush lane-a ":refs/land-queue/000001-done")"
has "6. the hook refuses a hand delete of a release" "land-queue: REFUSED refs/land-queue/000001-done: refs/land-queue/000001-done is deleted" "$out"
remote_has refs/land-queue/000001-done && pass "6. 000001-done stays on the origin" || fail "6. 000001-done was deleted"

# 7. off the holder's machine
D="$(clone lane-d)"
lease c-003@far-box
out="$(q lane-d LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID=c-104 LAND_QUEUE_GO="$(uuid 70)")"
has "7a. no GO here -> queued, NOT checked" "OK LAND-QUEUE: queued, NOT checked" "$out"
has "7a. it is enqueued" "of $(own c-104) as land queue entry" "$out"
grep -q "land-queue: refs/land-queue/[0-9]*: queued, NOT checked" "$T/pplog/pre-push.log" && pass "7a. the real hook let it in unchecked" || fail "7a. no unchecked line in the hook log"
out="$(handpush lane-d "$(entry lane-d 000030 "$(own c-104)" "$D" "$(uuid 71)"):refs/land-queue/000030")"
has "7a. a hand push is let in the same way" "land-queue: refs/land-queue/000030: queued, NOT checked" "$(cat "$T/pplog/pre-push.log")"
remote_has refs/land-queue/000030 && pass "7a. 000030 is on the origin" || fail "7a. 000030 is not on the origin"
lease c-003@far-box
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-104 LAND_QUEUE_GO="$(uuid 72)" LAND_QUEUE_SHA="$DOCS")"
has "7b. RED off the holder's machine a sha on master -> refused" "REFUSED LAND-QUEUE: (d) ${DOCS:0:12} is on origin/master already" "$out"
out="$(handpush lane-d "$(entry lane-d 000031 "$(own c-104)" "$DOCS" "$(uuid 72)"):refs/land-queue/000031")"
has "7b. the hook refuses it too" "land-queue: REFUSED refs/land-queue/000031: (d)" "$out"
lease c-003@far-box 999
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-104 LAND_QUEUE_GO="$(uuid 73)")"
has "7c. RED a stale lease held elsewhere -> refused" "REFUSED LAND-QUEUE: (a) no live dispatch lease holder" "$out"
out="$(handpush lane-d "$(entry lane-d 000032 "$(own c-104)" "$D" "$(uuid 73)"):refs/land-queue/000032")"
has "7c. the hook refuses it too" "land-queue: REFUSED refs/land-queue/000032: (a) no live dispatch lease holder" "$out"
lease c-003

# 8. the dispatch seats swap the lease
printf 'LEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\n' >"$SR/dispatch/lease.conf"
lease c-002
GS="$(go 80 c-003 c-104 "GO $D")"; passrow 80 c-104 "$D"
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-104 LAND_QUEUE_GO="$GS")"
has "8. a GO the former holder c-003 sent counts while c-002 holds" "OK LAND-QUEUE: GO $GS from c-003 to c-104" "$out"
mkdir -p "$SR/c-555/outbox"
G81="$(go 81 c-555 c-104 "GO $D")"; mv "$SR/c-003/outbox/"*"-${G81:0:8}.json" "$SR/c-555/outbox/"
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-104 LAND_QUEUE_GO="$G81")"
has "8. RED a GO in the outbox of a seat that is no dispatch seat -> refused" "REFUSED LAND-QUEUE: (a) no message $G81 in the outbox of a dispatch seat of this machine (c-002,c-003)" "$out"
rm -f "$SR/dispatch/lease.conf"; lease c-003

# 9. the newest verdict of each reviewer of the sha
VL="$SR/dispatch/verdicts.log"
# verdict <minute> <reviewer digit> <PASS|FAIL> <form>: a whole row of g-52<digit>
verdict() { echo "VERDICT 2026-12-24T01:$1:00Z $(uuid 9$1$2) dispatch-x g-52$2@$BX $3 $D $4" >>"$VL"; }
c9() { q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-104 LAND_QUEUE_GO="$GS"; }
ok9() { has "9. $1 -> OK" "OK LAND-QUEUE: GO $GS" "$(c9)"; }
red9() {  # <label> <reason>: refused by the action and by the hook
  out="$(q lane-d LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID=c-104 LAND_QUEUE_GO="$GS")"
  has "9. RED $1 -> refused by the action" "REFUSED LAND-QUEUE: (b) $2" "$out"
  out="$(handpush lane-d "$(entry lane-d 000040 "$(own c-104)" "$D" "$GS"):refs/land-queue/000040")"
  has "9. RED $1 -> refused by the hook" "land-queue: REFUSED refs/land-queue/000040: (b) $2" "$out"
}
nw="the newest review verdict of ${D:0:12} is a FAIL"
[[ ! -e "$VL" ]] && pass "9. setup: no verdicts.log yet" || fail "9. setup: a verdicts.log is there"
ok9 "9a. a missing log (no review was read since the rows exist), the PASS row there"
verdict 10 1 PASS pass
ok9 "control: PASS row + a PASS verdict"
echo "2026-12-24T01:30:00Z review-go $(uuid 919) action=refused rc=1 task=dispatch-x holder=c-003 note_rc=0 why=PASS header but its read: says FAIL from g-529@$BX for ${D:0:12}" >>"$SR/dispatch/automation.log"
ok9 "review-go's refusal text alone is no verdict row"
m9=10
for f in header read open-w; do
  verdict $((m9 += 1)) 1 FAIL "$f"
  red9 "9b. a FAIL ($f) after the PASS" "$nw ($f) from g-521@$BX"
  verdict $((m9 += 1)) 5 PASS pass
  red9 "9b. another reviewer's PASS after that FAIL ($f)" "$nw ($f) from g-521@$BX"
  verdict $((m9 += 1)) 1 PASS pass
  ok9 "9b. a newer PASS of the same reviewer after its FAIL ($f)"
done
: >"$VL"; verdict 20 1 PASS pass; verdict 21 2 FAIL header
red9 "9c. two seats, CODE PASS then TESTS FAIL" "$nw (header) from g-522@$BX"
: >"$VL"; verdict 20 2 FAIL header; verdict 21 1 PASS pass
red9 "9c. two seats, TESTS FAIL then CODE PASS" "$nw (header) from g-522@$BX"
verdict 22 1 FAIL read; verdict 23 2 PASS pass
red9 "9c. both FAILed, one seat's newer PASS clears only its own" "$nw (read) from g-521@$BX"
verdict 24 1 PASS pass
ok9 "9c. both seats' newer PASS"
: >"$VL"; verdict 31 1 FAIL header; verdict 30 1 PASS pass
red9 "9d. the same reviewer's PASS sent before its FAIL, written after it" "$nw (header) from g-521@$BX"
: >"$VL"; verdict 31 1 FAIL header; sed -i 's/ [0-9a-f]* header$/ '"$A"' header/' "$VL"; verdict 31 1 PASS pass
ok9 "9d. a FAIL of another sha"
# a log that cannot be read whole: any line of it may be a FAIL of this sha
whole="$(: >"$VL"; verdict 41 1 FAIL header; cat "$VL")"
for cut in "${whole% *}" "${whole%ader}" "${whole% * *}" "${whole:0:60}" VERD; do
  : >"$VL"; verdict 40 1 PASS pass; printf '%s' "$cut" >>"$VL"
  red9 "9e. a half-written last row ('..${cut: -9}')" "cannot read line 2 of the review verdicts"
done
: >"$VL"; verdict 40 1 PASS pass; printf '%s\n' "${whole% *}" >>"$VL"; verdict 42 1 PASS pass
red9 "9e. a cut row that is not the last one" "cannot read line 2 of the review verdicts"
: >"$VL"; verdict 40 1 PASS pass; printf '%s\n%s\n' "${whole% *}" "$whole" >>"$VL"
red9 "9e. a cut row, then the whole row of the same review msg: that row counts" "$nw (header) from g-521@$BX"
verdict 42 1 PASS pass
ok9 "9e. and its reviewer's newer PASS clears it"
printf '%s' "$whole" >"$VL"
red9 "9e. a whole row that only misses its newline counts" "$nw (header) from g-521@$BX"
: >"$VL"; verdict 40 1 PASS pass
if [[ "$(id -u)" != 0 ]]; then
  chmod 000 "$VL"; red9 "9f. an unreadable log" "cannot read the review verdicts in $VL"; chmod 600 "$VL"
fi
mv "$VL" "$VL.x"; mkdir "$VL"; red9 "9f. a log that is no file" "cannot read the review verdicts in $VL"; rmdir "$VL"
ln -s "$T/nowhere" "$VL"; red9 "9f. a dangling link" "cannot read the review verdicts in $VL"; rm "$VL"; mv "$VL.x" "$VL"
ok9 "9f. control: the same log readable again"
remote_has refs/land-queue/000040 && fail "9. a refused entry reached the origin" || pass "9. no refused entry reached the origin"
# 9g. the writer: a cut last line never swallows the next row; a PASS of unknown age gets none
w9() { SNIPPET="spl_review_verdict_write $SR/dispatch/automation.log $*" in_orc IN_ORC_RUN="$IN_ORC_RUN spl-review-verdict" 2>&1; }
printf '%s' "${whole% *}" >"$VL"; w9 "$(uuid 950)" dispatch-x "g-521@$BX" PASS "$D" pass 2026-12-24T02:00:00Z
has "9g. the row after a cut line is whole" "VERDICT 2026-12-24T02:00:00Z $(uuid 950) dispatch-x g-521@$BX PASS $D pass" "$(sed -n 2p "$VL")"
w9 "$(uuid 9411)" dispatch-x "g-521@$BX" FAIL "$D" header 2026-12-24T01:41:00Z
[[ "$(wc -l <"$VL")" == 3 ]] && pass "9g. a msg whose row was cut is written again" || { fail "9g. not written again"; cat "$VL"; }
ok9 "9g. so the log reads whole again (the PASS is the newer one)"
w9 "$(uuid 951)" dispatch-x "g-523@$BX" PASS "$D" pass -; w9 "$(uuid 952)" dispatch-x "g-523@$BX" FAIL "$D" header -
[[ "$(grep -c "g-523@$BX PASS" "$VL")" == 0 && "$(grep -c "g-523@$BX FAIL" "$VL")" == 1 ]] && pass "9g. no readable ts: a FAIL gets its row, a PASS none" || { fail "9g. no-ts rows"; cat "$VL"; }
: >"$VL"
# 9h. an unreadable message beside the GO prints no noise (N2)
if [[ "$(id -u)" != 0 ]]; then
  mkdir -p "$SR/c-003/outbox"; bad="$SR/c-003/outbox/20261212T000000Z--c-003--x-${GS:0:8}.json"; : >"$bad"; chmod 000 "$bad"
  out="$(c9)"; lacks "9h. an unreadable outbox file prints no error" "ermission denied" "$out"; has "9h. the GO beside it is found" "OK LAND-QUEUE: GO $GS" "$out"; rm -f "$bad"
fi

# 10. a lander
E="$(clone lane-e)"
lrow() { echo "LANDER 2026-12-24T07:07:09Z $1 dispatch-w $2 $3 SPL-1 pid0 c003-spl1-land-${3:0:8} $(uuid 1999)" >>"$SR/dispatch/automation.log"; }
R10="$(uuid 100)"; lrow "$R10" c-222 "$E"; echo "PASS 2026-12-24T07:07:08Z $R10 dispatch-w c-222 g-525 $E" >>"$SR/dispatch/automation.log"
out="$(q lane-e LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID=c-301 LAND_QUEUE_GO="$R10")"
has "10. a lander: LANDER + PASS row of the review msg -> OK" "OK LAND-QUEUE: LANDER of review $R10 for ${E:0:12} (author c-222, its PASS row), queued by c-301@$BX" "$out"
has "10. the lander's entry is enqueued" "of $(own c-301) as land queue entry" "$out"
lref() {  # <label> <reason> <go> [sha]: the action on lane-e as c-302, then a hand push
  out="$(q lane-e LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID=c-302 LAND_QUEUE_GO="$3" LAND_QUEUE_SHA="${4:-$E}")"
  has "$1: the action refuses" "REFUSED LAND-QUEUE: $2" "$out"
  out="$(handpush lane-e "$(entry lane-e 000050 "$(own c-302)" "${4:-$E}" "$3"):refs/land-queue/000050")"
  has "$1: the hook refuses a hand push" "land-queue: REFUSED refs/land-queue/000050: $2" "$out"
}
git -C "$T/lane-e" commit -q --allow-empty -m "feat(x, SPL-1): e2"; E2="$(git -C "$T/lane-e" rev-parse HEAD)"
lref "10. RED the LANDER row of another sha" "(c) the LANDER row of review $R10 is for ${E:0:12}, not the entry's ${E2:0:12}" "$R10" "$E2"
R11="$(uuid 101)"; lrow "$R11" c-222 "$E"
lref "10. RED no PASS row of that review msg" "(b) automation.log has no PASS row of review $R11 for c-222" "$R11"
lref "10. RED no LANDER row and no GO" "(a) no message $(uuid 102) in the outbox of a dispatch seat of this machine (c-003) and no LANDER row names it" "$(uuid 102)"
echo "VERDICT 2026-12-24T09:00:00Z $(uuid 103) dispatch-w g-530@$BX FAIL $E header" >>"$SR/dispatch/verdicts.log"
lref "10. RED a FAIL newer than the lander's PASS" "(b) the newest review verdict of ${E:0:12} is a FAIL (header)" "$R10"
remote_has refs/land-queue/000050 && fail "10. a refused lander entry reached the origin" || pass "10. no refused lander entry reached the origin"

echo "spl-land-queue: $fails failure(s)"
[[ "$fails" == 0 ]]
