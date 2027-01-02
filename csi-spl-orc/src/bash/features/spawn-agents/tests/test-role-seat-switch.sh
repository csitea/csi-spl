#!/usr/bin/env bash
# test-role-seat-switch.sh — SPL-1685: role-seat-switch.sh moves a role seat to
# the id of its new vendor and back (c-001 -> g-001 -> c-001). SPL-4031 (orch
# panel plan B2): the switch links no other letter of the seat any more; mail
# to ANY id of the seat (the old one, another letter, the legacy CLE-001) still
# lands in the one live inbox through the spool binary (liveRoleSeat), no
# orphan dir of the old letter appears, and the lease reads the live seat
# without a link (spl_fleet_seat_id). A desk dir moves the same way; a stale
# dir of another letter merges in, and a clash stops it. SPL-8249: no file of a
# seat is deleted by a merge, and a folder that cannot be entered is a FAIL.
set -uo pipefail
. "$(dirname "$0")/lib.inc.sh"
t_sandbox
t_spool_bin || { echo "FAIL: spool binary did not build"; exit 1; }
SW="$T_SCRIPTS/role-seat-switch.sh"
R="$SPOOL_ROOT"
DR="$T_TMP/desks"; D="$DR/prd/desk/t1/box-a/spool"
export DESK_STATE_ROOT="$DR" SPOOL_DESK_BOX=box-a

nope() { ! "$@" 2>/dev/null; }
sw() { bash "$SW" "$@" 2>&1; }
gone() { test ! -e "$R/$1" -a ! -L "$R/$1"; }
send() { SPOOL_ROOT="$R" SPOOL_NOTIFY_CMD=off "$SPOOL_BIN" send --from c-045 --to "$1" --kind note --body "$2" >/dev/null 2>&1; }
inbox() { ls "$R/$1/inbox" | wc -l | tr -d ' '; }
seat() { ( source "$T_REPO/csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh" >/dev/null 2>&1; SPOOL_ROOT="$R" spl_fleet_seat_id "$1" ); }

mkdir -p "$R/c-001"/{inbox,outbox,archive} "$R/c-045"/{inbox,outbox,archive} "$R/agents" "$D/c-001/inbox"
ln -s c-001 "$R/CLE-001"
echo '{"m":1}' > "$R/c-001/inbox/m1.json"
echo '{"d":1}' > "$D/c-001/inbox/d1.json"
printf 'c-001\tclaude\t%%1\t/x\t20261013T000000Z\nc-045\tclaude\t%%2\t/y\t20261013T000000Z\n' > "$R/registry.tsv"

# 0. usage
check "0. two different seats are refused" nope bash "$SW" c-001 g-002
check "0. a lane is refused" nope bash "$SW" c-045 g-045
check "0. the same id is refused" nope bash "$SW" c-001 c-001

# 1. the dry run touches nothing
out="$(sw c-001 g-001)"
has "1. dry run plans the move" "PLAN move" "$out"
check "1. dry run: c-001 is still the dir" test -d "$R/c-001" -a ! -L "$R/c-001"
check "1. dry run: no g-001" test ! -e "$R/g-001"

# 2. c-001 -> g-001
out="$(sw --apply --desk-envs prd c-001 g-001)"; rc=$?
eq "2. switch exits 0" 0 "$rc"
check "2. g-001 is the real dir" test -d "$R/g-001" -a ! -L "$R/g-001"
for id in a-001 c-001 m-001 q-001; do
  check "2. $id has no entry (no letter link)" gone "$id"
done
eq "2. the legacy CLE-001 alias points at g-001" g-001 "$(readlink "$R/CLE-001")"
send c-001 m2; send CLE-001 m3; send a-001 m4
eq "2. mail to c-001, CLE-001 and a-001 is in the live inbox" 4 "$(inbox g-001)"
check "2. no c-001 entry after the sends" gone c-001
check "2. no a-001 entry after the sends" gone a-001
got="$(SPOOL_ROOT="$R" "$SPOOL_BIN" recv --as c-001 2>/dev/null | grep -o '"msg_id"' | wc -l | tr -d ' ')"
eq "2. recv --as c-001 reads g-001's inbox" 3 "$got"
check "2. no c-001 entry after the recv" gone c-001
eq "2. the lease reads c-001 as g-001" g-001 "$(seat c-001)"
eq "2. the lease reads g-001 as g-001" g-001 "$(seat g-001)"
eq "2. registry row renamed" g-001 "$(awk -F'\t' '$4 == "/x" {print $1}' "$R/registry.tsv")"
eq "2. a lane's row untouched" c-045 "$(awk -F'\t' '$4 == "/y" {print $1}' "$R/registry.tsv")"
check "2. the desk dir is g-001" test -d "$D/g-001" -a ! -L "$D/g-001"
check "2. the desk keeps no c-001 entry" test ! -e "$D/c-001" -a ! -L "$D/c-001"
check "2. the desk mail moved with it" test -f "$D/g-001/inbox/d1.json"
out="$(sw --apply c-001 g-001)"; rc=$?
eq "2. a re-run exits 0" 0 "$rc"
hasnt "2. a re-run moves nothing" "DO move" "$out"

# 3. g-001 -> c-001 (back to claude)
out="$(sw --apply --desk-envs prd g-001 c-001)"; rc=$?
eq "3. switch back exits 0" 0 "$rc"
check "3. c-001 is the real dir again" test -d "$R/c-001" -a ! -L "$R/c-001"
check "3. g-001 has no entry" gone g-001
send g-001 m5
eq "3. mail to the Grok id reaches the claude seat" 5 "$(inbox c-001)"
check "3. no g-001 entry after the send" gone g-001
eq "3. CLE-001 still resolves" 5 "$(inbox CLE-001)"
eq "3. the lease reads g-001 as c-001" c-001 "$(seat g-001)"
eq "3. registry row back" c-001 "$(awk -F'\t' '$4 == "/x" {print $1}' "$R/registry.tsv")"
check "3. the desk is c-001 again" test -d "$D/c-001" -a ! -L "$D/c-001"

# 4. a stale real dir of another letter merges in; a clash stops it
mkdir -p "$R/m-001/inbox"; echo '{"s":1}' > "$R/m-001/inbox/stale.json"
eq "4. CONTROL: two live dirs of one seat: the lease keeps the id as given" g-001 "$(seat g-001)"
out="$(sw --apply c-001 g-001)"; rc=$?
eq "4. a stale m-001 merges: exit 0" 0 "$rc"
check "4. its mail is in the live inbox" test -f "$R/g-001/inbox/stale.json"
check "4. m-001 has no entry now" gone m-001
mkdir -p "$R/q-001/inbox"; echo '{"other":1}' > "$R/q-001/inbox/m1.json"
out="$(sw --apply g-001 c-001)"; rc=$?
check "4. CONTROL: a clashing file name fails" test "$rc" != 0
has "4. ...and names it" "also in" "$out"
check "4. ...and nothing moved" test -d "$R/g-001" -a ! -L "$R/g-001"
rm -rf "$R/q-001"

# 5. a box switched before SPL-4031 (letter links): the lease still follows a
# link, and the next switch removes every one
for id in a-001 c-001 m-001 q-001; do ln -s g-001 "$R/$id"; done
eq "5. a pre-SPL-4031 link: the lease follows it" g-001 "$(seat c-001)"
out="$(sw --apply g-001 c-001)"; rc=$?
eq "5. switch exits 0" 0 "$rc"
eq "5. no letter link of the seat is left" 0 "$(find "$R" -maxdepth 1 -type l -name '?-001' | wc -l | tr -d ' ')"
check "5. c-001 is the real dir" test -d "$R/c-001" -a ! -L "$R/c-001"

# 6. SPL-8249: every file of a merged dir arrives, not only the mail
fresh() { chmod -R u+rwx "$T_TMP/s6" 2>/dev/null; rm -rf "$T_TMP/s6"; R="$T_TMP/s6/spool" D="$T_TMP/s6/desks/prd/desk/t1/box-a/spool"; mkdir -p "$R"; }
sw6() { SPOOL_ROOT="$R" DESK_STATE_ROOT="$T_TMP/s6/desks" bash "$SW" "$@" 2>&1; }
files() { ( cd "$1" && find . ! -type d | LC_ALL=C sort | tr '\n' ' ' ); }
full() {  # DIR: a seat folder as a live seat leaves it
  mkdir -p "$1"/{inbox,outbox,archive,lifetime/old,.pokes}
  echo p >"$1/lifetime/prompt.txt"; echo o >"$1/lifetime/old/a b.txt"; echo h >"$1/handoff.md"
  echo b >"$1/heartbeat.json"; echo m >"$1/inbox/m1.json"; echo n >"$1/.pokes/notices.log"; ln -s handoff.md "$1/last"
}
fresh; full "$R/m-001"; mkdir -p "$R/c-001/lifetime" "$R/c-001/.pokes"; echo x >"$R/c-001/lifetime/seed"; echo m >"$R/c-001/own"; echo L >"$R/c-001/.pokes/notices.log"
want="./.pokes/notices.log ./handoff.md ./heartbeat.json ./inbox/m1.json ./last ./lifetime/old/a b.txt ./lifetime/prompt.txt ./lifetime/seed ./own "
out="$(sw6 c-001 g-001)"
for f in lifetime/seed own .pokes/notices.log; do has "6a. the plan names $f" "$R/c-001/$f -> " "$out"; done
check "6a. the plan moves nothing" test -f "$R/c-001/own" -a -f "$R/m-001/handoff.md"
out="$(sw6 --apply c-001 g-001)"; rc=$?
eq "6a. a merge with a sub-dir in both exits 0" 0 "$rc"
eq "6a. no file is gone" "$want" "$(files "$R/g-001")"
eq "6a. the .pokes logs are joined" "L n" "$(LC_ALL=C sort "$R/g-001/.pokes/notices.log" | xargs)"
eq "6a. the link is still a link" handoff.md "$(readlink "$R/g-001/last")"
check "6a. no other dir is left" test ! -e "$R/c-001" -a ! -e "$R/m-001"
before="$(files "$R")"; out="$(sw6 --apply c-001 g-001)"; rc=$?
eq "6a. already switched: exit 0, nothing done" "0 $before" "$rc $(files "$R")"

# 6a2. SPL-10486: two live folders of one seat, each with its own poke ledger
fresh; full "$R/c-001"; mkdir -p "$R/g-001/lifetime"; echo row1 >"$R/c-001/lifetime/poke-ledger.tsv"; echo row2 >"$R/g-001/lifetime/poke-ledger.tsv"
out="$(sw6 --apply c-001 g-001)"; rc=$?
eq "6a2. exit 0, the ledger holds the rows of both" "0 row1 row2" "$rc $(xargs <"$R/g-001/lifetime/poke-ledger.tsv")"

# 6b. a fresh empty OLD beside a full NEW: the full one is the live one
fresh; full "$R/g-001"; mkdir -p "$R/c-001"/{inbox,outbox,archive}; want="$(files "$R/g-001")"; ino="$(stat -c %i "$R/g-001")"
out="$(sw6 --apply c-001 g-001)"; rc=$?
eq "6b. exit 0, every file of NEW is there" "0 $want" "$rc $(files "$R/g-001")"
eq "6b. the full folder itself stayed" "$ino" "$(stat -c %i "$R/g-001")"
check "6b. the empty OLD is gone" gone c-001

# 6c. another handoff.md in both: stop, name it, nothing moved; 6d. the same
# switch goes on once the clash is solved, with a copy already moved before
fresh; full "$R/c-001"; mkdir -p "$R/g-001/inbox" "$R/g-001/lifetime"; echo z >"$R/g-001/handoff.md"; echo k >"$R/g-001/keep"; echo p >"$R/g-001/lifetime/prompt.txt"
before="$(files "$R")"; out="$(sw6 --apply c-001 g-001)"; rc=$?
eq "6c. a clash exits 1, nothing moved" "1 $before" "$rc $(files "$R")"
has "6c. ...and names the file" "$R/g-001/handoff.md is also in $R/c-001" "$out"
echo h >"$R/g-001/handoff.md"; want="$(files "$R/c-001")"
out="$(sw6 --apply c-001 g-001)"; rc=$?
eq "6d. identical copies are dropped, the rest moves: exit 0" 0 "$rc"
eq "6d. every file is there" "$(printf '%s./keep' "$want" | tr ' ' '\n' | sort | xargs)" "$(files "$R/g-001" | tr ' ' '\n' | sort | xargs)"

# 7. SPL-8249 bug 1: a folder this user cannot enter is a FAIL line, and the
# seat's spool dir has not moved
if [ "$(id -u)" = 0 ]; then nok "7. run this test as a normal user: root enters every folder"; fi
for l in desks/prd/desk desks/prd/desk/t1 desks/prd/desk/t1/box-a desks/prd/desk/t1/box-a/spool/c-001; do
  fresh; full "$R/c-001"; mkdir -p "$D/c-001/inbox"; chmod 000 "$T_TMP/s6/$l"
  out="$(sw6 --apply --desk-envs prd c-001 g-001)"; rc=$?
  eq "7. $l is locked: exit 1" 1 "$rc"
  has "7. ...a FAIL line names it" "$T_TMP/s6/$l cannot be entered" "$(grep '^FAIL' <<<"$out")"
  check "7. ...and nothing moved" test -d "$R/c-001" -a ! -e "$R/g-001"
done
fresh; full "$R/c-001"
out="$(sw6 --apply --desk-envs "dev prd" c-001 g-001)"; rc=$?
eq "7. CONTROL: a box with no desk: exit 0" 0 "$rc"
chmod -R u+rwx "$T_TMP/s6"

# 8. SPL-10486: a closed desk root of another user. An id stub makes this caller
# "other-user"; the sudo stub opens the folder only for the command it runs.
ME="$(id -un)"; RD="$T_TMP/s6/desks"; mkdir -p "$T_TMP/idbin"
printf '#!/bin/sh\n[ "$*" != -un ] || { echo other-user; exit 0; }\nexec %s "$@"\n' "$(command -v id)" >"$T_TMP/idbin/id"
printf '#!/bin/bash\necho "$1" >>"%s"; shift\nchmod 700 "%s"; PATH="${PATH#*:}" "$@"; rc=$?; chmod 000 "%s"; exit $rc\n' "$T_TMP/as.log" "$RD" "$RD" >"$T_TMP/as-owner"
chmod +x "$T_TMP/idbin/id" "$T_TMP/as-owner"
sw8() { PATH="$T_TMP/idbin:$PATH" SPL_DESK_AS_CMD="${AS8:-$T_TMP/as-owner}" sw6 --desk-envs "dev prd" "$@"; }
peek() { chmod 700 "$RD"; "$@"; local r=$?; chmod 000 "$RD"; return "$r"; }
modes() { peek find "$RD" -mindepth 1 -type d -printf '%m\n' | sort | uniq -c | xargs; }
fresh; full "$R/c-001"; V="$RD/dev/desk/t1/box-a/spool"; full "$D/c-001"; full "$V/c-001"; want="$(files "$D/c-001")"; chmod 000 "$RD"
before="$(modes)"; : >"$T_TMP/as.log"
out="$(sw8 c-001 g-001)"; rc=$?
has "8a. the plan over a closed desk root: exit 0, the desk move" "0 PLAN move      $D/c-001 -> $D/g-001" "$rc $(grep "move .*$D" <<<"$out")"
eq "8a. ...as the folder's owner" "$ME" "$(sort -u "$T_TMP/as.log")"
check "8a. ...and moved nothing" peek test -d "$D/c-001" -a -d "$V/c-001" -a -d "$R/c-001"
out="$(AS8=false sw8 --apply c-001 g-001)"; rc=$?
has "8b. no sudo to the owner: exit 1, a FAIL line names the folder" "1 FAIL     desks: $RD is $ME's" "$rc $out"
check "8b. ...and nothing moved" peek test -d "$D/c-001" -a -d "$V/c-001" -a -d "$R/c-001"
peek sh -c "mkdir '$D/g-001'; echo z >'$D/g-001/handoff.md'"
out="$(sw8 --apply c-001 g-001)"; rc=$?
has "8c. a clash inside the closed root: exit 1, the file is named" "1 FAIL     $D: $D/g-001/handoff.md is also in" "$rc $out"
check "8c. ...and nothing moved" peek test -d "$V/c-001" -a -d "$R/c-001"
peek rm -rf "$D/g-001"; out="$(sw8 --apply c-001 g-001)"; rc=$?
check "8d. the switch: exit 0, spool, dev and prd are g-001" peek test "$rc" = 0 -a -d "$R/g-001" -a -d "$V/g-001" -a -d "$D/g-001" -a ! -e "$D/c-001"
eq "8d. every desk file came along" "$want" "$(peek files "$D/g-001")"
eq "8d. the rights of the root and inside it are the same" "0 $before" "$(stat -c %a "$RD") $(modes)"
peek mv "$D/g-001" "$D/c-001"; out="$(sw8 --apply c-001 g-001)"; rc=$?
check "8e. a stop between dev and prd: the next run ends it" peek test "$rc" = 0 -a -d "$D/g-001" -a ! -e "$D/c-001"
out="$(sw8 --apply g-001 c-001)"; rc=$?
check "8f. back to claude: all three are c-001" peek test "$rc" = 0 -a -d "$R/c-001" -a -d "$V/c-001" -a -d "$D/c-001"
chmod 700 "$RD"; rm -rf "$RD"; out="$(AS8=false sw8 --apply c-001 g-001)"; rc=$?
eq "8g. no desk root at all: no hop, exit 0" 0 "$rc"
t_done
