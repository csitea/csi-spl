#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_numbered_id_check (spec 193 S2/X1, skill numbered-id-claim)
#          refuses a lane head that adds a spec folder number, section number,
#          case id or plan row id another ref also adds, and prints the next
#          free id. Each case builds a sandbox: a bare origin, the lane clone
#          (branch c-999-lane-x) and a second clone that pushes the other refs.
#   1. an origin review/* ref adds case C2, the lane adds C2: COLLISION, rc 1
#      (the planted defect: the S2 evidence, cases C71-C72 on two lanes)
#   2. the lane takes C3 instead: OK, rc 0
#   3. the trunk adds section 1.2 after the lane branched, the lane adds 1.2
#      elsewhere: COLLISION from the merge-tree; 3b at the same spot (the
#      merge conflicts): NOTE, still COLLISION, rc 1
#   4. a wip/* ref adds spec folder 101-beta, the lane 101-gamma: rc 1
#   5. a live worktree head adds row B2, the lane adds B2: rc 1
#   6. this lane's own older review head is not a collision; nor is a ref
#      that adds the identical line (the same change)
#   7. a ref older than NUMBERED_ID_MAX_AGE_DAYS is skipped; 0 = no limit
#   8. next: spec -> 102, section under 1 -> 1.3, row C -> C3
#   9. a head that adds no id: OK, rc 0; an unknown NUMBERED_ID_CMD: rc 2
#  10. the trunk already holds C2, section 1.2 and spec 101 (a clean rebase):
#      the lane adds them again with other lines: COLLISION with the trunk,
#      rc 1; an edit in place of an existing line is not (red control);
#      10b an edit of one of two rows of an id: rc 0; the trunk row edited
#      and a second row added: rc 1
#  11. the merge-tree writes nothing into the repo's .git/objects; a
#      read-only object store still works (the fixture runs no auto
#      maintenance, whose lock file would race the snapshot)
#  12. a shallow clone and a --depth=1 fetch of a colliding ref: NOTE and
#      COLLISION, rc 1 (it is not skipped silently)
#  13. next spec also reads a ref's specs README row; a bad
#      NUMBERED_ID_MAX_AGE_DAYS: rc 2
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
ACTION="$PROJ_ROOT/src/bash/run/spl-numbered-id-check.func.sh"
SPEC=csi-spl-doc/specs/100-alpha/spec.md

# chk [VAR=val...]: run the action on the lane clone $W, print its output
chk() {
  ( set +u
    export PROJ_PATH="$PROJ_ROOT" NUMBERED_ID_REPO="$W"
    # shellcheck source=../run/spl-numbered-id-check.func.sh
    source "$ACTION"
    for kv in "$@"; do export "${kv?}"; done
    do_spl_numbered_id_check ) 2>&1
}
# gw REPO ARGS: the fixture's git. maintenance.auto=false: a fetch or commit
# of git 2.47+ starts `git maintenance run --auto --detach`, whose
# .git/objects/maintenance.lock can sit in case 11's "before" snapshot and
# be gone by "after" (wf 13, git 2.56.1, SPL-8644)
gw() { git -C "$1" -c user.name=t -c user.email=t@example.com -c maintenance.auto=false "${@:2}"; }
# put REPO PATH TEXT: write a file in a clone and stage it
put() { mkdir -p "$(dirname "$1/$2")"; printf '%s\n' "$3" >"$1/$2"; gw "$1" add "$2"; }
# ins REPO AFTER TEXT: insert TEXT after the line AFTER of $SPEC, stage it
ins() { sed -i "/^$(printf '%s' "$2" | sed 's/[.*[]/\\&/g')\$/a $3" "$1/$SPEC"; gw "$1" add "$SPEC"; }

# new_box N: origin $O with one spec, the lane clone $W on c-999-lane-x and
# the other clone $X; both fetched.
new_box() {
  local d="$T/b$1"; O="$d/o.git"; W="$d/w"; X="$d/x"
  git init -q --bare -b master "$O"; git clone -q "$O" "$X" 2>/dev/null
  gw "$X" checkout -q -b master
  put "$X" "$SPEC" $'# Alpha\n\n## 1. Intro\n\n### 1.1 First\n\n## 2. Cases\n\n| id | what |\n|---|---|\n| C1 | first |\n| B1 | row one |'
  put "$X" csi-spl-doc/specs/README.md $'| spec | what |\n|---|---|\n| `100-alpha/` | Alpha |'
  gw "$X" commit -qm base; gw "$X" push -q origin master
  git clone -q "$O" "$W"; gw "$W" checkout -q -b c-999-lane-x
}
# other BRANCH MSG: commit the staged change of $X on BRANCH (off master), push it
other() { gw "$X" checkout -q -B "$1" origin/master 2>/dev/null; }
push_other() { gw "$X" commit -qm "$2"; gw "$X" push -q -f origin "HEAD:refs/heads/$1"; gw "$W" fetch -q origin; }
lane() { gw "$W" commit -qm "$1"; }

# 1. planted defect: a review branch and the lane both add C2
new_box 1
other review/other; ins "$X" '| C1 | first |' '| C2 | theirs |'; push_other review/other theirs
ins "$W" '| C1 | first |' '| C2 | mine |'; lane mine
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *'MINE case '"$SPEC"' C2 "| C2 | mine |"'* && "$out" == *"COLLISION case $SPEC C2: origin/review/other adds \"| C2 | theirs |\""* && "$out" == *"FAIL 1 ref(s)"* ]] &&
  pass "1. a review ref adding the same case id: COLLISION, rc 1" || fail "1. rc $rc: $out"

# 2. the lane renumbers to C3
sed -i 's/| C2 | mine |/| C3 | mine |/' "$W/$SPEC"; gw "$W" add "$SPEC"; lane renumber
out="$(chk)"; rc=$?
[[ "$rc" == 0 && "$out" == *"MINE case $SPEC C3"* && "$out" != *COLLISION* && "$out" == *"OK 1 new id(s); trunk and 1 other ref(s)"* ]] &&
  pass "2. the next free case id: OK, rc 0" || fail "2. rc $rc: $out"

# 3. the trunk adds section 1.2 after the lane branched (clean merge)
new_box 3
ins "$X" '### 1.1 First' '### 1.2 Trunk'; gw "$X" commit -qm trunk; gw "$X" push -q origin master
ins "$W" '| B1 | row one |' '### 1.2 Mine'; lane mine; gw "$W" fetch -q origin
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *"COLLISION sec $SPEC 1.2: origin/master adds \"### 1.2 Trunk\""* && "$out" != *NOTE* ]] &&
  pass "3. the trunk adds the same section after the branch point: merge-tree COLLISION" || fail "3. rc $rc: $out"
# 3b. both add it at the same spot: the merge conflicts, the trunk tip is read
gw "$W" reset -q --hard HEAD~1; ins "$W" '### 1.1 First' '### 1.2 Mine'; lane mine-same-spot
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *"NOTE merge-tree origin/master HEAD conflicts"* && "$out" == *"COLLISION sec $SPEC 1.2: origin/master adds"* ]] &&
  pass "3b. a conflicting merge-tree falls back to the trunk tip: COLLISION" || fail "3b. rc $rc: $out"

# 4. spec folder number on a wip branch
new_box 4
other wip/beta; put "$X" csi-spl-doc/specs/101-beta/spec.md '# Beta'; push_other wip/beta beta
put "$W" csi-spl-doc/specs/101-gamma/spec.md '# Gamma'; lane gamma
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *'MINE spec 101 "gamma"'* && "$out" == *'COLLISION spec 101: origin/wip/beta adds "beta"'* ]] &&
  pass "4. a wip ref adding the same spec folder number: COLLISION" || fail "4. rc $rc: $out"

# 5. a live worktree head adds row B2
new_box 5
gw "$W" worktree add -q -b c-998-other "$T/b5/wt" origin/master 2>/dev/null
ins "$T/b5/wt" '| B1 | row one |' '| B2 | worktree row |'; gw "$T/b5/wt" commit -qm wt
ins "$W" '| B1 | row one |' '| B2 | lane row |'; lane mine
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *"COLLISION row $SPEC B2: worktree:$T/b5/wt adds \"| B2 | worktree row |\""* ]] &&
  pass "5. a live worktree head adding the same row id: COLLISION" || fail "5. rc $rc: $out"

# 6. this lane's own older review head, and an identical line, are not collisions
new_box 6
other review/lane-x; ins "$X" '| C1 | first |' '| C2 | old wording |'; push_other review/lane-x old-self
other review/same; ins "$X" '| C1 | first |' '| C2 | mine |'; push_other review/same same
ins "$W" '| C1 | first |' '| C2 | mine |'; lane mine
out="$(chk)"; rc=$?
[[ "$rc" == 0 && "$out" != *COLLISION* ]] &&
  pass "6. own older review head and an identical line: no collision" || fail "6. rc $rc: $out"
# its red control: the same older head under another lane's name collides
other review/lane-y; ins "$X" '| C1 | first |' '| C2 | old wording |'; push_other review/lane-y other-lane
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *"COLLISION case $SPEC C2: origin/review/lane-y"* && "$out" != *"review/lane-x adds"* ]] &&
  pass "6. red control: the same head under another lane's name collides" || fail "6. control rc $rc: $out"

# 7. a stale ref is skipped unless the age limit is off
new_box 7
other review/stale; ins "$X" '| C1 | first |' '| C2 | stale |'
GIT_COMMITTER_DATE="$(date -u -d '-30 days' -R)" push_other review/stale stale
ins "$W" '| C1 | first |' '| C2 | mine |'; lane mine
out="$(chk)"; rc=$?
[[ "$rc" == 0 && "$out" != *COLLISION* ]] && pass "7. a ref older than 14 days is skipped" || fail "7. rc $rc: $out"
out="$(chk NUMBERED_ID_MAX_AGE_DAYS=0)"; rc=$?
[[ "$rc" == 1 && "$out" == *"origin/review/stale adds"* ]] &&
  pass "7. NUMBERED_ID_MAX_AGE_DAYS=0 reads it" || fail "7. no limit rc $rc: $out"

# 8. next free ids over the trunk, HEAD and the other refs
new_box 8
other wip/beta; put "$X" csi-spl-doc/specs/101-beta/spec.md '# Beta'; push_other wip/beta beta
other review/sec; ins "$X" '### 1.1 First' '### 1.2 Theirs'; push_other review/sec sec
other review/case; ins "$X" '| C1 | first |' '| C2 | theirs |'; push_other review/case case
out="$(chk NUMBERED_ID_CMD=next)"; rc=$?
[[ "$rc" == 0 && "$out" == *"TAKEN 100 origin/master"* && "$out" == *"TAKEN 101 origin/wip/beta"* && "$out" == *$'\nNEXT 102' ]] &&
  pass "8. next spec number: 102" || fail "8. spec rc $rc: $out"
out="$(chk NUMBERED_ID_CMD=next NUMBERED_ID_KIND=section NUMBERED_ID_FILE=$SPEC NUMBERED_ID_PARENT=1)"; rc=$?
[[ "$rc" == 0 && "$out" == *"TAKEN 1.2 origin/review/sec"* && "$out" == *$'\nNEXT 1.3' ]] &&
  pass "8. next section under 1: 1.3" || fail "8. section rc $rc: $out"
out="$(chk NUMBERED_ID_CMD=next NUMBERED_ID_KIND=row NUMBERED_ID_FILE=$SPEC)"; rc=$?
[[ "$rc" == 0 && "$out" == *"TAKEN C2 origin/review/case"* && "$out" == *$'\nNEXT C3' && "$out" != *B1* ]] &&
  pass "8. next case id: C3" || fail "8. row rc $rc: $out"
out="$(chk NUMBERED_ID_CMD=next NUMBERED_ID_KIND=row)"; rc=$?
[[ "$rc" == 2 && "$out" == *"needs NUMBERED_ID_FILE"* ]] && pass "8. row without a file: rc 2" || fail "8. no file rc $rc: $out"

# 9. nothing numbered added; a bad command
new_box 9
put "$W" notes.md 'no ids'; lane notes
out="$(chk)"; rc=$?
[[ "$rc" == 0 && "$out" == "OK HEAD adds no numbered id over origin/master" ]] && pass "9. no new id: OK" || fail "9. rc $rc: $out"
out="$(chk NUMBERED_ID_CMD=bogus)"; rc=$?
[[ "$rc" == 2 && "$out" == *"is not check or next"* ]] && pass "9. unknown command: rc 2" || fail "9. bogus rc $rc: $out"

# 10. ids the trunk already holds at the merge base (after a clean rebase)
new_box 10
put "$X" csi-spl-doc/specs/101-beta/spec.md '# Beta'; ins "$X" '### 1.1 First' '### 1.2 Trunk'
ins "$X" '| C1 | first |' '| C2 | trunk |'; gw "$X" commit -qm trunk; gw "$X" push -q origin master
gw "$W" fetch -q origin; gw "$W" rebase -q origin/master
put "$W" csi-spl-doc/specs/101-gamma/spec.md '# Gamma'; ins "$W" '| B1 | row one |' '### 1.2 Mine'
ins "$W" '| C2 | trunk |' '| C2 | mine |'; lane mine
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *'MINE case '"$SPEC"' C2 "| C2 | mine |"'* && "$out" == *"COLLISION case $SPEC C2: origin/master adds \"| C2 | trunk |\""* &&
   "$out" == *"COLLISION sec $SPEC 1.2: origin/master adds \"### 1.2 Trunk\""* && "$out" == *'COLLISION spec 101: origin/master adds "beta"'* ]] &&
  pass "10. ids already on the trunk, added again after a rebase: COLLISION, rc 1" || fail "10. rc $rc: $out"
# its red control: an edit in place (the trunk line gone) is no new id
gw "$W" reset -q --hard origin/master; sed -i 's/| C2 | trunk |/| C2 | reworded |/; s/### 1.2 Trunk/### 1.2 Retitled/' "$W/$SPEC"
gw "$W" add "$SPEC"; lane edit
out="$(chk)"; rc=$?
[[ "$rc" == 0 && "$out" == "OK HEAD adds no numbered id over origin/master" ]] &&
  pass "10. red control: an edit in place is not a collision" || fail "10. control rc $rc: $out"
# 10b. an id in two tables: rewording one row is an edit; rewording the trunk
# row and adding a second one is a duplicate
gw "$W" reset -q --hard origin/master; printf '%s\n' '' '| id | decided |' '|---|---|' '| C2 | decided A |' >>"$W/$SPEC"
gw "$W" add "$SPEC"; lane two-tables; gw "$W" push -q origin HEAD:master; gw "$W" fetch -q origin
sed -i 's/| C2 | trunk |/| C2 | updated |/' "$W/$SPEC"; gw "$W" add "$SPEC"; lane edit-one
out="$(chk)"; rc=$?
[[ "$rc" == 0 && "$out" == "OK HEAD adds no numbered id over origin/master" ]] &&
  pass "10b. an edit of one of two rows of an id: no collision" || fail "10b. rc $rc: $out"
gw "$W" reset -q --hard origin/master; sed -i 's/| C2 | trunk |/| C2 | trunk typo fixed |/' "$W/$SPEC"
ins "$W" '| C2 | trunk typo fixed |' '| C2 | mine |'; lane edit-and-dup
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *'MINE case '"$SPEC"' C2 "| C2 | mine |"'* && "$out" == *"COLLISION case $SPEC C2: origin/master adds \"| C2 | trunk |\""* ]] &&
  pass "10b. the trunk row reworded and a second row added: COLLISION, rc 1" || fail "10b. dup rc $rc: $out"

# 11. read-only: the merge-tree objects stay out of the repo (case 3's shape)
new_box 11
ins "$X" '### 1.1 First' '### 1.2 Trunk'; gw "$X" commit -qm trunk; gw "$X" push -q origin master
ins "$W" '| B1 | row one |' '### 1.2 Mine'; lane mine; gw "$W" fetch -q origin
before="$(find "$W/.git/objects" -type f | sort | md5sum)"
out="$(chk)"; rc=$?
after="$(find "$W/.git/objects" -type f | sort | md5sum)"
[[ "$rc" == 1 && "$before" == "$after" && "$out" == *"COLLISION sec $SPEC 1.2: origin/master adds"* ]] &&
  pass "11. the merge-tree adds no object to .git/objects" || fail "11. rc $rc objects changed=$([[ "$before" != "$after" ]] && echo yes): $out"
if [ "$(id -u)" != 0 ]; then
  chmod -R a-w "$W/.git/objects"; out="$(chk)"; rc=$?; chmod -R u+w "$W/.git/objects"
  [[ "$rc" == 1 && "$out" != *FATAL* && "$out" == *"COLLISION sec $SPEC 1.2"* ]] &&
    pass "11. a read-only object store: still COLLISION, no FATAL" || fail "11. read-only rc $rc: $out"
fi

# 12. a shallow clone and a shallow fetch of a colliding ref
new_box 12
gw "$X" commit -q --allow-empty -m trunk-2; gw "$X" push -q origin master
other review/other; ins "$X" '| C1 | first |' '| C2 | theirs |'; push_other review/other theirs
W="$T/b12/s"; git clone -q --depth=1 "file://$O" "$W" 2>/dev/null; gw "$W" checkout -q -b c-999-lane-x
gw "$W" fetch -q --depth=1 origin '+refs/heads/review/*:refs/remotes/origin/review/*'
ins "$W" '| C1 | first |' '| C2 | mine |'; lane mine
out="$(chk)"; rc=$?
[[ "$rc" == 1 && "$out" == *"NOTE shallow repo"* && "$out" == *"NOTE origin/review/other: no merge base"* &&
   "$out" == *"COLLISION case $SPEC C2: origin/review/other adds \"| C2 | theirs |\""* ]] &&
  pass "12. a shallow fetch of a colliding ref: NOTE and COLLISION, rc 1" || fail "12. rc $rc: $out"

# 13. next spec reads a specs README row a ref adds; a bad age limit
new_box 13
other review/readme; printf '%s\n' '| `101-beta/` | Beta |' >>"$X/csi-spl-doc/specs/README.md"
gw "$X" add csi-spl-doc/specs/README.md; push_other review/readme readme
out="$(chk NUMBERED_ID_CMD=next)"; rc=$?
[[ "$rc" == 0 && "$out" == *"TAKEN 101 origin/review/readme"* && "$out" == *$'\nNEXT 102' ]] &&
  pass "13. next spec reads a ref's README row: 102" || fail "13. rc $rc: $out"
out="$(chk NUMBERED_ID_MAX_AGE_DAYS=-1)"; rc=$?
[[ "$rc" == 2 && "$out" == *"is not a whole number"* ]] && pass "13. a bad NUMBERED_ID_MAX_AGE_DAYS: rc 2" || fail "13. age rc $rc: $out"

[[ "$fails" == 0 ]] && echo "ALL PASS" || { echo "FAILED: $fails"; exit 1; }
