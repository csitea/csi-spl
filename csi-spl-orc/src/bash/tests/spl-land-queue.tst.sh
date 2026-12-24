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
#      holder; 2h the holder on another machine; 2i a GO to <id>@<another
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
#   7. SPL-9450, a lane off the holder's machine (the lease names c-003@far-box;
#      the hub row reader is a stub, LAND_QUEUE_HUB_CMD): its GO's hub row is
#      from c-003@far-box to it, its inbox copy hashes to the row's body hash
#      -> check OK and enqueue DRY_RUN=0 -> an entry (through the real hook).
#      RED, by the action and by a hand push: 7b no hub row (no GO); 7c a GO
#      for another sha; 7d a GO it wrote itself: its inbox copy says GO <its
#      sha>, the hub's body is the holder's GO for another sha; 7e a GO the
#      lane sent from its own box as c-003 (the hub row's from_box is the
#      lane's); 7f a GO from another seat on the holder's box; 7g a GO to
#      another lane; 7h a copy (copied_from) of a real GO
#   8. SPL-9450, a LANDER lane (its author exited: the GO reached nobody, the
#      PASS row names the author; the hub asks reader is a stub,
#      LAND_QUEUE_ASKS_CMD). On the holder's machine: the LANDER row of the
#      review msg for the sha + the PASS row of that msg, author and sha + the
#      row's ask placed on the hub as this lane -> OK, enqueued through the
#      real hook. RED: 8b a lane that is no lander of that sha; 8c a lander of
#      another sha; 8d a lane that wrote its own proof: a close in this box's
#      ask journal (src journal), an ask put from its own box by a non-role
#      seat; 8e a LANDER row but no PASS row. Off it (8f): the hub ask of the
#      sha placed as this lane -> OK (the rows: the train, on the holder's
#      box); RED 8g a lane that is no lander; 8h no lander ask (the GO
#      path's refusal stands)
#      8i the orchestrator on a third box closed the ask (writer_box is the
#      LAST writer's, the hub's applyAskOp) -> OK, on and off the holder's
#      machine; RED 8j closed by a lane; 8k a role seat's id closed from
#      another box than its own; 8l off-box: an ask put by a role seat id of
#      the lane's own box, not the holder's
#   9. RED (review r1 W3): a FAIL review-go logged for the sha below its PASS
#      row -> refused (b), for a GO'd lane (9a) and a lander (9d); a PASS
#      after the FAIL (9b) or a FAIL of another sha (9c) -> OK
#  10. RED (review r1 W1): outside SPOOL_TEST=1 the test seams do not count
#      (LAND_QUEUE_HUB_CMD 10a, LAND_QUEUE_ASKS_CMD 10b, ASKS_HUB_CMD and
#      LANE_HUB_CMD 10d), and env, tenant, fleet and desk box come from
#      lease.conf, not from the caller, by name to both hub readers (10c,
#      10d: a stub ./run logs what it is given); each reader is bounded: the
#      message read runs under timeout (10c)
# Every case runs on an awk without {n} regex intervals (make_trad_awk), as on
# Debian 12's mawk: with one in the claim's pick, case 4 is RED (SPL-8323).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LEASE_MACHINE LEASE_STALE LEASE_ENV LEASE_TENANT LAND_QUEUE_HUB_CMD SPL_PREPUSH_OVERRIDE SPL_PREPUSH_TIER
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
refused "2h. the holder on another machine, its GO not on the hub" "(a) GO $G4 cannot be read on the hub (holder c-003@far-box on another machine)" "$G4"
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

# 7. SPL-9450: a lane off the holder's machine
mkdir -p "$T/hub"
printf '#!/bin/bash\ncat "%s/hub/$1.json"\n' "$T" >"$T/hubrow"; chmod +x "$T/hubrow"
export LAND_QUEUE_HUB_CMD="$T/hubrow"
# hubgo <n> <from id@box> <to id@box> <hub body> [spool body] [copied_from]: the
# hub row (its body hash over the relayed form) and the lane's inbox copy
hubgo() {
  local id h fb="${2##*@}" fid="${2%@*}" tb="${3##*@}" ti="${3%@*}"; id="$(uuid "$1")"
  h="$(printf 'from_agent: %s\n%s' "$2" "$4" | sha256sum | cut -c1-16)"
  printf '{"msg_id":"%s","kind":"task","from_box":"%s","from_id":"%s","to_box":"%s","to_id":"%s","copied_from":%s,"body_len":1,"body_sha256_16":"%s"}\n' \
    "$id" "$fb" "$fid" "$tb" "$ti" "${6:-null}" "$h" >"$T/hub/$id.json"
  mkdir -p "$SR/$ti/inbox"
  printf '{"body":"%s","files":[],"from":"%s","kind":"task","msg_id":"%s","task_id":"dispatch-x","to":"%s","ts":"2026-12-24T07:07:06Z","v":1}' \
    "${5:-$4}" "$2" "$id" "$ti" >"$SR/$ti/inbox/20261224T070706Z--$2--go-${id:0:8}.json"
  echo "$id"
}
lease c-003@far-box
H1="$(hubgo 31 c-003@far-box "c-101@$BX" "GO $A")"
out="$(q lane-a LAND_QUEUE_CMD=check LAND_QUEUE_GO="$H1" AGENT_ID=c-101)"
has "7a. off-box: the holder's GO on the hub, its inbox copy matches -> OK" "OK LAND-QUEUE: GO $H1 from c-003@far-box (its hub row and body hash) to c-101@$BX" "$out"
has "7a. it says the train checks the PASS row on the holder's box" "(b) its PASS row: the train checks it on far-box" "$out"
out="$(q lane-a LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$H1" AGENT_ID=c-101 DRY_RUN=0)"
has "7a. off-box enqueue -> an entry" "as land queue entry 000004" "$out"
remote_has refs/land-queue/000004 && pass "7a. 000004 is on the origin (through the real hook)" || fail "7a. 000004 is not on the origin"
grep -q "land-queue: refs/land-queue/000004: GO $H1 from c-003@far-box" "$T/pplog/pre-push.log" && pass "7a. the hook checked it on the hub" || fail "7a. no hub check line in the hook log"
refused "7b. off-box: no GO on the hub" "(a) GO $(uuid 32) cannot be read on the hub" "$(uuid 32)"
H3="$(hubgo 33 c-003@far-box "c-102@$BX" "GO $A")"
refused "7c. off-box: a GO for another sha" "(c) GO $H3 is for ${A:0:12}, not the entry's ${Bs:0:12}" "$H3"
H4="$(hubgo 34 c-003@far-box "c-102@$BX" "GO $A" "GO $Bs")"
refused "7d. off-box: an inbox copy the lane wrote itself" "(a) no copy of $H4 in the spool of c-102 here matches the hub's body" "$H4"
H5="$(hubgo 35 "c-003@$BX" "c-102@$BX" "GO $Bs")"
refused "7e. off-box: a GO sent from the lane's own box" "(a) message $H5 on the hub is from c-003@$BX, not the lease holder c-003@far-box" "$H5"
H6="$(hubgo 36 c-555@far-box "c-102@$BX" "GO $Bs")"
refused "7f. off-box: a GO from another seat" "(a) message $H6 on the hub is from c-555@far-box, not the lease holder c-003@far-box" "$H6"
H7="$(hubgo 37 c-003@far-box "c-777@$BX" "GO $Bs")"
refused "7g. off-box: a GO to another lane" "(a) message $H7 is to c-777@$BX, not the lane c-102@$BX" "$H7"
H8="$(hubgo 38 c-003@far-box "c-102@$BX" "GO $Bs" "" "\"$(uuid 39)\"")"
refused "7h. off-box: a copy of a GO" "(a) message $H8 on the hub is a copy of $(uuid 39)" "$H8"
H9="$(hubgo 40 c-003@far-box "c-102@$BX" "GO $Bs (the reviewed sha $Bs)")"
out="$(q lane-b LAND_QUEUE_CMD=check AGENT_ID=c-102 LAND_QUEUE_GO="$H9")"
has "7. control: the same lane with the holder's GO on the hub -> OK" "OK LAND-QUEUE: GO $H9 from c-003@far-box" "$out"
unset LAND_QUEUE_HUB_CMD
lease c-003

# 8. SPL-9450: a LANDER lane
Dd="$(clone lane-d)"
echo d2 >"$T/lane-d/d2.txt"; git -C "$T/lane-d" add d2.txt; git -C "$T/lane-d" commit -qm "feat(x, SPL-1): d2"; D2="$(git -C "$T/lane-d" rev-parse HEAD)"
RM="$(uuid 51)"
AK="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-go-lander:" + sys.argv[1]))' "$Dd")"
SL="c003-spl1-land-${Dd:0:8}"
echo "LANDER 2026-12-24T07:07:09Z $RM dispatch-x c-201 $Dd SPL-1 pid0 $SL $AK" >>"$SR/dispatch/automation.log"
echo "PASS 2026-12-24T07:07:08Z $RM dispatch-x c-201 g-525 $Dd" >>"$SR/dispatch/automation.log"
# askrow [src] [reason] [from] [writer box] [closed by]: the hub's lander ask
askrow() {
  printf '[{"ask_id":"%s","src":"%s","state":"done","reason":"%s","placement":"%s","from":"%s","writer_box":"%s","closed_by":"%s"}]\n' \
    "$AK" "${1:-hub}" "${2:-placed: c-301@$BX}" "claude:$SL" "${3:-c-003@$BX}" "${4:-$BX}" "${5:-c-001@${4:-$BX}}" >"$T/asks.json"
}
askrow
export LAND_QUEUE_ASKS_CMD="cat $T/asks.json"
lrefused() {  # <label> <expected reason> <lane id> [sha]: the action on lane-d, then a hand push
  out="$(q lane-d LAND_QUEUE_CMD=enqueue DRY_RUN=0 AGENT_ID="$3" LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="${4:-$Dd}")"
  has "$1: the action refuses" "REFUSED LAND-QUEUE: $2" "$out"
  out="$(handpush lane-d "$(entry lane-d 000019 "$(own "$3")" "${4:-$Dd}" "$RM"):refs/land-queue/000019")"
  has "$1: the hook refuses a hand push" "land-queue: REFUSED refs/land-queue/000019: $2" "$out"
  remote_has refs/land-queue/000019 && fail "$1: 000019 reached the origin" || pass "$1: nothing reached the origin"
}
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd")"
has "8a. a lander: LANDER row + PASS row + placed on the hub -> OK" "OK LAND-QUEUE: LANDER of review $RM for ${Dd:0:12} (author c-201, its PASS row): c-301@$BX was placed for claude:$SL" "$out"
out="$(q lane-d LAND_QUEUE_CMD=enqueue AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd" DRY_RUN=0)"
has "8a. the lander's entry is enqueued" "as land queue entry 000005" "$out"
remote_has refs/land-queue/000005 && pass "8a. 000005 is on the origin (through the real hook)" || fail "8a. 000005 is not on the origin"
lrefused "8b. a lane that is no lander of that sha" "(a) ask $AK was placed as c-301@$BX, not as the lane c-302@$BX" c-302
lrefused "8c. a lander of another sha" "(c) the LANDER row of review $RM is for ${Dd:0:12}, not the entry's ${D2:0:12}" c-301 "$D2"
askrow journal
lrefused "8d. its own close in this box's ask journal" "(a) ask $AK reads from this box's journal, not from the hub" c-301
askrow hub "placed: c-301@$BX" "c-301@$BX"
lrefused "8d. an ask it put itself" "(a) ask $AK was put by c-301@$BX, not by a role seat of the lease holder's box $BX" c-301
askrow hub "placed: c-301@$BX" "c-003@far-box" "$BX"
lrefused "8d. an ask from a role seat of another box, put from this one" "(a) ask $AK was put by c-003@far-box, not by a role seat of the lease holder's box $BX" c-301
askrow hub "placed: c-301@$BX" "c-003@$BX" orch-box
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd")"
has "8i. the orchestrator closed the ask on another box -> OK" "OK LAND-QUEUE: LANDER of review $RM" "$out"
askrow hub "placed: c-301@$BX" "c-003@$BX" "$BX" "c-301@$BX"
lrefused "8j. an ask a lane closed" "(a) ask $AK was closed by c-301@$BX from $BX, not by a role seat from its own box" c-301
askrow hub "placed: c-301@$BX" "c-003@$BX" "$BX" c-001@orch-box
lrefused "8k. a role seat id closed from another box" "(a) ask $AK was closed by c-001@orch-box from $BX, not by a role seat from its own box" c-301
askrow
sed -i "/^PASS .* $RM dispatch-x c-201 /d" "$SR/dispatch/automation.log"
lrefused "8e. a LANDER row but no PASS row" "(b) automation.log has no PASS row of review $RM for c-201 ${Dd:0:12}" c-301
echo "PASS 2026-12-24T07:07:08Z $RM dispatch-x c-201 g-525 $Dd" >>"$SR/dispatch/automation.log"
lease c-003@far-box
export LAND_QUEUE_HUB_CMD="$T/hubrow"
askrow hub "placed: c-301@$BX" "c-003@far-box" far-box
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd")"
has "8f. off-box: a lander placed on the hub -> OK" "OK LAND-QUEUE: LANDER of ${Dd:0:12}: c-301@$BX was placed for claude:$SL" "$out"
has "8f. it says the train checks the rows on the holder's box" "(b) its LANDER and PASS rows: the train checks them on far-box" "$out"
lrefused "8g. off-box: a lane that is no lander" "(a) ask $AK was placed as c-301@$BX, not as the lane c-302@$BX" c-302
lrefused "8h. off-box: no lander ask for the sha (the GO path refuses)" "(a) GO $RM cannot be read on the hub" c-301 "$D2"
askrow hub "placed: c-301@$BX" "c-003@far-box" orch-box
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd")"
has "8i. off-box: the orchestrator closed the ask on a third box -> OK" "OK LAND-QUEUE: LANDER of ${Dd:0:12}: c-301@$BX" "$out"
askrow hub "placed: c-301@$BX" "c-003@$BX" "$BX"
lrefused "8l. off-box: an ask put and closed as role seats of the lane's own box" "(a) ask $AK was put by c-003@$BX, not by a role seat of the lease holder's box far-box" c-301
unset LAND_QUEUE_HUB_CMD
lease c-003

# 9. a FAIL below the PASS row
failrow() { echo "2026-12-24T08:00:00Z review-go $(uuid "$1") action=refused rc=1 task=dispatch-x holder=c-003 note_rc=0 why=REVIEW FAIL from g-525@$BX for ${2:0:12}" >>"$SR/dispatch/automation.log"; }
failrow 61 "$A"
out="$(q lane-b LAND_QUEUE_CMD=check AGENT_ID=c-102 LAND_QUEUE_GO="$G8")"
has "9c. a FAIL of another sha -> OK" "OK LAND-QUEUE: GO $G8" "$out"
failrow 62 "$Bs"
refused "9a. a FAIL newer than the PASS" "(b) review msg $(uuid 62) is a FAIL for ${Bs:0:12}, newer than its PASS row" "$G8"
passrow 63 c-102 "$Bs"
out="$(q lane-b LAND_QUEUE_CMD=check AGENT_ID=c-102 LAND_QUEUE_GO="$G8")"
has "9b. a PASS newer than the FAIL -> OK" "OK LAND-QUEUE: GO $G8" "$out"
askrow
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd")"
has "9d. control: the lander with no FAIL -> OK" "OK LAND-QUEUE: LANDER of review $RM" "$out"
failrow 64 "$Dd"
lrefused "9d. a lander, a FAIL newer than its PASS" "(b) review msg $(uuid 64) is a FAIL for ${Dd:0:12}, newer than its PASS row" c-301

# 10. the caller's environment does not divert the check. No case here can
# reach the hub: 10a, 10b have no lease.conf (no env, no fleet: no read), and
# 10c, 10d run a copy of the tree's layout whose ./run is a stub.
lease c-003@far-box
askrow hub "placed: c-301@$BX" "c-003@far-box" far-box
out="$(q lane-a LAND_QUEUE_CMD=check LAND_QUEUE_GO="$H1" AGENT_ID=c-101 SPOOL_TEST=0 SPOOL_DESK_BOX="$BX" LAND_QUEUE_HUB_CMD="$T/hubrow")"
has "10a. LAND_QUEUE_HUB_CMD outside SPOOL_TEST=1 is not read" "REFUSED LAND-QUEUE: (a) GO $H1 cannot be read on the hub" "$out"
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd" SPOOL_TEST=0 SPOOL_DESK_BOX="$BX")"
has "10b. LAND_QUEUE_ASKS_CMD outside SPOOL_TEST=1 is not read" "the hub's asks cannot be read" "$out"
unset LAND_QUEUE_ASKS_CMD
mkdir -p "$T/orc/src/bash"
ln -s "$PROJ_ROOT/lib" "$T/orc/lib"; ln -s "$PROJ_ROOT/src/bash/run" "$PROJ_ROOT/src/bash/features" "$T/orc/src/bash/"
cat >"$T/orc/run" <<EOF
#!/bin/bash
echo "\$2 ENV=\$ENV TENANT_ID=\${TENANT_ID:-} env=\${ASKS_ENV:-} tenant=\${ASKS_TENANT:-} fleet=\${ASKS_FLEET:-} desk=\${ASKS_DESK_BOX:-} lane=\${LANE_ENV:-}\${LANE_TENANT:-}\${LANE_FLEET:-}\${LANE_DESK_BOX:-} seam=\${ASKS_HUB_CMD:-}\${LANE_HUB_CMD:-} parent=\$(ps -o comm= -p "\$PPID")" >>"$T/run.log"
case "\$2" in
  do_spl_db_message_show) cat "$T/hub/\$MSG_ID.json" 2>/dev/null ;;
  do_spl_asks_open) printf '{"hub":"ok","asks":%s}\n' "\$(cat "$T/asks.json")" ;;
esac
EOF
chmod +x "$T/orc/run"
printf 'LEASE_ENV=prd\nLEASE_TENANT=t9\nLEASE_FLEET=main\nLEASE_DESK_BOX=desk-x\n' >"$SR/dispatch/lease.conf"
DIVERT=(SPOOL_TEST=0 SPOOL_DESK_BOX="$BX" PROJ_PATH="$T/orc" LEASE_ENV=dev LEASE_TENANT=e2e LEASE_FLEET=mine LEASE_DESK_BOX=my-desk
  LEASE_MACHINE=far-box ASKS_ENV=dev ASKS_TENANT=e2e ASKS_FLEET=mine ASKS_DESK_BOX=my-desk ASKS_HUB_CMD=/bin/true LANE_ENV=dev
  LANE_TENANT=e2e LANE_FLEET=mine LANE_DESK_BOX=my-desk LANE_HUB_CMD=/bin/true)
: >"$T/run.log"
out="$(q lane-a LAND_QUEUE_CMD=check LAND_QUEUE_GO="$H1" AGENT_ID=c-101 "${DIVERT[@]}")"
has "10c. the GO is read with lease.conf's env and tenant -> OK" "OK LAND-QUEUE: GO $H1 from c-003@far-box" "$out"
has "10c. the message read: lease.conf's env and tenant" "do_spl_db_message_show ENV=prd TENANT_ID=t9 " "$(cat "$T/run.log")"
has "10c. the message read is under timeout" "parent=timeout" "$(grep '^do_spl_db_message_show' "$T/run.log")"
: >"$T/run.log"
out="$(q lane-d LAND_QUEUE_CMD=check AGENT_ID=c-301 LAND_QUEUE_GO="$RM" LAND_QUEUE_SHA="$Dd" "${DIVERT[@]}")"
has "10d. the lander's ask is read in lease.conf's fleet -> OK" "OK LAND-QUEUE: LANDER of ${Dd:0:12}" "$out"
has "10d. the asks read: lease.conf's values by name, no caller setting, no seam" \
  " env=prd tenant=t9 fleet=main desk=desk-x lane= seam= " "$(grep '^do_spl_asks_open' "$T/run.log")"
rm -f "$SR/dispatch/lease.conf"
lease c-003

echo "spl-land-queue: $fails failure(s)"
[[ "$fails" == 0 ]]
