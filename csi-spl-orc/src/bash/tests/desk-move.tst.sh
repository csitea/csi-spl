#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_desk_move, the per-box desk move of spec 069 section 8.4
# (row B7), and ROOT_KEY_JSON=- (stdin) of do_spl_desk_up. A sandbox: two
# homes (the caller = <box-user>, t-desk-user = <agent-user>) from a stub
# getent, a stub sudo that logs the user and runs the rest as the caller, a
# fake `./run` for the hops, and a fake sidecar (a process whose argv says
# hub-run) that the stubbed desk down / restart / check stop, start and read.
#   1. no desk user (SPOOL_DESK_USER unset, no MOVE_DESK_USER): every command
#      is refused and nothing on disk changes
#   2. plan: one line per desk (size, key count and modes, live pid, seats),
#      prd before dev, the fleet desk last; nothing changes; no key bytes
#   3. move with DRY_RUN=1 (the default): the plan, nothing changes
#   4. move DRY_RUN=0: every desk under the desk user, files and key digest
#      equal, desk 0700, keys 0600; the source renamed to desk.moved-<UTC>;
#      the live sidecar stopped as the box user and started (sudo) as the desk
#      user; box.env names the desk user; a downtime per desk; no key bytes
#   5. RED CONTROL: a planted key mode 0644 stops the move, that desk is rolled
#      back (source in place, no target, sidecar restarted as the box user),
#      later desks are not moved, box.env is not written
#   6. RED CONTROL: a file the copy cannot read (missing in the target) does
#      the same
#   7. a proof that fails after the start rolls the desk back in full
#   8. back: the desks return, a message received after the move is kept,
#      box.env no longer names the desk user
#   9. prune: dry run lists the desk.moved-* copies, DRY_RUN=0 removes them
#  10. ROOT_KEY_JSON=-: stdin reaches the pin as a 0600 file that is removed
#      after; empty stdin is refused; a key path is passed on unchanged
#  11. a proof with no verdict (the presence read refused) while the sidecar is up: the
#      forward and the rollback FAIL lines name the proof and the live pid,
#      never "its sidecar did not come up"; a sidecar that really died after
#      its start is named as not up. RED CONTROL: the old wording fails it
#  12. the quiesce window (spec 069 8.4.1): a local writer that keeps adding
#      files to the desk's spool while the copy runs. It honours
#      desk-quiesce.inc.sh, so it waits on the marker <desk>.quiesce and the
#      exact verify passes; the marker is gone after the move and after a
#      forced rollback; a marker older than DESK_QUIESCE_MAX_SECS is ignored;
#      a live one refuses a writer after DESK_QUIESCE_WAIT_SECS (75);
#      spool-mirror.py waits on it the same way. RED CONTROL: on a tree with
#      no quiesce (origin/master 5675aa1c3) the same writer makes the move
#      FAIL verify ("file(s) missing in the copy")
#  13. a writer that arrives in the quiesce window and writes after it, the
#      way the Store does (mkdir -p, then the file) into the root it resolved
#      before its wait (R7 W1): a clean move refuses it (75, the desk moved
#      away) and leaves no orphan source; a proof that fails keeps the marker
#      until the rollback has the source back, so the writer lands in the
#      restored desk and nothing nests; a writer that ignores the marker and
#      re-creates the source makes the rollback refuse its rename (FATAL),
#      never nest the desk into it. RED CONTROL: d91a4ebea's
#      spl-desk-move.func.sh and desk-quiesce.inc.sh fail A and B
#  14. switch and unswitch (SPL-4985): box.env alone, no desk moves. Refused
#      while the fleet desk is not live under the desk user, or a desk under
#      the box user has a live sidecar. The full run they replace stops at the
#      first stub. RED CONTROL: 48dc6c573 refuses the command
#  15. back, the rollback (SPL-4985, R7 question 3): with MOVE_DESKS, after
#      unswitch, over a stub, a failed verify and a failed proof; unswitch twice
#  16. the proof is login-free (SPL-5318): with every probe password file
#      unreadable, the plan and the move pass on `spool box-presence` read
#      as the desk user (the rollback's as the box user); no `sudo test -r`
#      of any file, do_spl_desk_check (the member login) never runs; socket
#      false on every read -> 'no verdict' after MOVE_CHECK_SECS, rolled
#      back; socket true with the seat not listed -> agent-missing passes.
#      RED CONTROL: origin/master e8b64d900's spl-desk-move.func.sh fails it
#  17. a busy hub (SPL-5318): a 429 or a 503 dial answer waits the doubled
#      back-off and retries; busy every time ends at MOVE_CHECK_429_SECS
#      ('no verdict', bounded, rolled back); the verdict of one read from its
#      JSON or its error (other box, bad JSON, refused key = no verdict); the
#      real read runs as the desk box from its own dir, and a hung read ends
#      at MOVE_PRESENCE_SECS as busy
#  18. the mirror's 60 s seen markers (SPL-5247, sat 2026-11-10: a back failed
#      its verify on 5 <seat>/.mirror/seen/* files a target-side hook pruned):
#      the verify ignores them and still compares every other file;
#      first_sighting() on a desk with a live <desk>.quiesce prunes and writes
#      nothing; a back with a hook pruning on the TARGET path while the copy is
#      verified passes, and the move's target marker is gone after it.
#      RED CONTROL: origin/master 675236324's two files fail 18.1, 18.2, 18.3
#  19. the cost, counted in processes, never seconds (SPL-10288): one desk's
#      move sources only the run files it needs, and none it needs is missing;
#      the fake sidecar starts one sleep. RED CONTROL: every run file sourced
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ME="$(id -un)" DU=t-desk-user OA="$(basename "$PROJ_ROOT" | sed 's/-orc$//')"
BH="$T/home-box" DH="$T/home-desk" KEYB="KEYBYTES-$RANDOM$RANDOM-NEVER-PRINTED"
mkdir -p "$T/stub" "$T/spool" "$T/orc" "$BH" "$DH"
cat >"$T/stub/getent" <<EOF
#!/bin/sh
[ "\$1" = passwd ] || exit 2
case "\$2" in
  $ME) echo "$ME:x:5001:5001::$BH:/bin/sh" ;;
  $DU) echo "$DU:x:5002:5002::$DH:/bin/sh" ;;
  *) exit 2 ;;
esac
EOF
# sudo: log "sudo <user> <cmd>", then run the command as the caller.
cat >"$T/stub/sudo" <<EOF
#!/bin/bash
u=""
while [ \$# -gt 0 ]; do case "\$1" in -n|-H) shift ;; -u) u="\$2"; shift 2 ;; --) shift; break ;; *) break ;; esac; done
echo "sudo \$u \${1##*/}" >>"$T/sudo.log"
[ "\${1##*/}" = test ] && echo "test-args \$u \$2 \$3" >>"$T/sudo.log"
[ "\${1##*/}" = test ] && [ "\$2" = -r ] && [ -e "$T/deny.\$u" ] && grep -qxF -- "\$3" "$T/deny.\$u" && exit 1
[ "\${1##*/}" = tar ] && [ -e "$T/tar-slow" ] && sleep 1.5
[ "\${1##*/}" = find ] && [ -e "$T/find-slow" ] && sleep 1
exec "\$@"
EOF
chmod +x "$T/stub/getent" "$T/stub/sudo"

# REAP: every fake sidecar is a session of its own, killed by its group.
REAP="$T/pgroups"; : >"$REAP"
reap() { local g; while read -r g; do [[ "$g" =~ ^[0-9]+$ && "$g" -gt 1 ]] && kill -KILL -- "-$g" 2>/dev/null; done <"$REAP"; return 0; }
trap 'reap; rm -rf "$T"' EXIT
printf '#!/bin/bash\nsleep 300\n' >"$T/fake-spool"

# load.sh: every lib and only the run files the move and do_spl_desk_up reach,
# in every shell below; all of them cost 1.2 s per run (SPL-10288). DM_RUN="" =
# every run file. A function none of them has is written to $T/missing (case 19).
export DM_RUN="spl-desk-move spl-desk-up spl-desk-up-boxes"
cat >"$T/load.sh" <<EOF
do_log() { echo "\$*"; }
do_require_bin() { return 0; }
command_not_found_handle() { [[ "\$1" != @(_spl|spl|spool|do)_* ]] || echo "\$1" >>"$T/missing"; return 127; }
for f in "\$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "\$f"; done
if [[ -z "\$DM_RUN" ]]; then for f in "\$PROJ_PATH"/src/bash/run/*.func.sh; do source "\$f"; done
else for f in \$DM_RUN; do source "\$PROJ_PATH/src/bash/run/\$f.func.sh" || exit 3; done; fi
EOF

# The stubs of the desk actions the move drives; sourced in-process and by
# the fake ./run of a hop. HOME tells the user apart (the hop sets it).
cat >"$T/over.sh" <<EOF
_fake_start() {  # <desk dir>
  mkdir -p "\$1/spool/.hub"
  setsid bash "$T/fake-spool" hub-run </dev/null >/dev/null 2>&1 &
  echo "\$!" >>"$REAP"; echo "\$!" >"\$1/spool/.hub/hub-run.pid"
}
do_spl_desk_down() {
  local d="\$SPL_STATE_DIR/desk/\$TENANT_ID/\$DESK_BOX" p
  echo "down \$TENANT_ID/\$DESK_BOX home=\$HOME" >>"$T/side.log"
  p="\$(cat "\$d/spool/.hub/hub-run.pid" 2>/dev/null)"
  [[ "\$p" =~ ^[0-9]+$ ]] && kill -KILL -- "-\$p" 2>/dev/null
  rm -f "\$d/spool/.hub/hub-run.pid"; return 0
}
spl_desk_box_restart() {
  echo "start \$2/\$3 seat=\$4 home=\$HOME" >>"$T/side.log"
  if [[ -e "$T/start-dies.\${HOME##*/}" ]]; then  # the pid file names a process that has exited
    mkdir -p "\$1/spool/.hub"; (:) & wait "\$!"; echo "\$!" >"\$1/spool/.hub/hub-run.pid"; return 0
  fi
  _fake_start "\$1"
}
# The proof's read (SPL-5318): `spool box-presence` as the desk box. T/busy
# = that many dial errors first (status T/busy-status, default 429);
# T/verdict = ok | agent-missing | stranded (socket false) | none (an error).
# do_spl_desk_check, the old member-login proof, must never run: check.log.
_spl_dm_presence_env() { echo "env home=\$HOME" >>"$T/presence.log"; }
_spl_dm_presence() {
  local d="\$SPL_STATE_DIR/desk/\$TENANT_ID/\$DESK_BOX" v=ok n seats='["c-101","c-102"]'
  echo "read \$TENANT_ID/\$DESK_BOX home=\$HOME" >>"$T/presence.log"
  n="\$(cat "$T/busy" 2>/dev/null)"
  if [[ "\$n" =~ ^[1-9][0-9]*$ ]]; then
    echo "\$((n - 1))" >"$T/busy"
    echo "spool: hub unreachable: failed to WebSocket dial: expected handshake response status code 101 but got \$(cat "$T/busy-status" 2>/dev/null || echo 429)" >&2; return 1
  fi
  spl_desk_alive "\$d/spool/.hub/hub-run.pid" || v=down
  [[ -s "$T/verdict" ]] && v="\$(cat "$T/verdict")"
  echo "check \$TENANT_ID/\$DESK_BOX \$v home=\$HOME" >>"$T/side.log"
  case "\$v" in
    none) echo "roster-noise-line"; echo "spool: hub refused: unpinned (box key not pinned)" >&2; return 78 ;;
    ok) ;;
    agent-missing) seats='[]' ;;
    *) echo "{\"box\": \"\$DESK_BOX\", \"socket\": false, \"agents\": \$seats}"; return 0 ;;
  esac
  echo "{\"box\": \"\$DESK_BOX\", \"socket\": true, \"agents\": \$seats}"
}
do_spl_desk_check() { echo "check called home=\$HOME pw=\${PROBE_PW_FILE:-}" >>"$T/check.log"; return 1; }
EOF
cat >"$T/orc/run" <<EOF
#!/bin/bash
set -uo pipefail
export PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT"
source "$T/load.sh"
source "$T/over.sh"
do_spl_desk_move
EOF
chmod +x "$T/orc/run"

# mv_run [VAR=value]...: do_spl_desk_move in a fresh bash as the box user
# (killed after MV_TIMEOUT s when that is set).
mv_run() {
  ${MV_TIMEOUT:+timeout "$MV_TIMEOUT"} env -u SPOOL_DESK_USER -u SPL_STATE_DIR PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" HOME="$BH" \
    PATH="$T/stub:$PATH" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/box.env" SPL_ORG_APP="$OA" \
    MOVE_RUN="$T/orc" MOVE_CHECK_SECS=2 MOVE_CHECK_EVERY=1 DESK_QUIESCE_SETTLE_SECS=0 PROBE_PW_FILE="$T/pw-probe" "$@" bash -c '
    set -uo pipefail
    source "'"$T/load.sh"'"
    source "'"$T/over.sh"'"
    do_spl_desk_move' 2>&1
}
root_of() { echo "$1/.local/share/$OA/cloud/$2"; }   # <home> <env>
# mkdesk <env> <ws> <id> [live]: a desk under the box user, one key, two seats
mkdesk() {
  local d; d="$(root_of "$BH" "$1")/desk/$2/$3"
  mkdir -p "$d/keys" "$d/spool/c-101/inbox" "$d/spool/c-102/inbox" "$d/spool/.hub" "$d/retired"
  printf '%s\n' "$KEYB" >"$d/keys/box-$3.key"
  echo pub >"$d/pinned"; echo '{"a":1}' >"$d/spool/c-101/inbox/m1.json"
  chmod 0775 "$(root_of "$BH" "$1")/desk" "$(root_of "$BH" "$1")/desk/$2"
  chmod 0700 "$d" "$d/keys" "$d/spool"; chmod 0600 "$d/keys/box-$3.key" "$d/pinned"
  [[ "${4:-}" == live ]] && (source "$T/over.sh"; _fake_start "$d")
  return 0
}
echo not-a-password >"$T/pw-probe"; chmod 600 "$T/pw-probe"
reset_box() {
  reap; : >"$REAP"; rm -rf "$BH" "$DH" "$T/spool" "$T/side.log" "$T/sudo.log" "$T/verdict" "$T"/start-dies.* "$T"/deny.* "$T/busy" "$T/busy-status" "$T/presence.log" "$T/check.log"
  mkdir -p "$BH" "$DH" "$T/spool"
  printf 'SPOOL_DESK_BOX=box-x\nSPOOL_FLEET_TENANT=ws-fleet\nSPOOL_FLEET_ENV=prd\n' >"$T/box.env"
  mkdesk prd ws-fleet box-x live
  mkdesk prd ws-a box-a live
  mkdesk dev ws-b box-b
}
tree() { find "$BH" "$DH" -printf '%P %m %s\n' 2>/dev/null | LC_ALL=C sort | md5sum; }
has() { grep -qF -- "$2" <<<"$3" && pass "$1" || fail "$1 (no '$2' in: $(tail -n 5 <<<"$3" | tr '\n' '|'))"; }
hasnt() { grep -qF -- "$2" <<<"$3" && fail "$1 (found '$2')" || pass "$1"; }
SRC_P="$(root_of "$BH" prd)" SRC_D="$(root_of "$BH" dev)" DST_P="$(root_of "$DH" prd)" DST_D="$(root_of "$DH" dev)"

# --- 1. no desk user ----------------------------------------------------------
reset_box; before="$(tree)"
for c in plan move back prune; do
  out="$(mv_run MOVE_CMD=$c DRY_RUN=0)"; rc=$?
  [[ $rc -ne 0 ]] && grep -q 'no desk user' <<<"$out" && pass "1. $c refused with no desk user" || fail "1. $c with no desk user: rc=$rc $(tail -n 2 <<<"$out")"
done
[[ "$(tree)" == "$before" && ! -e "$T/side.log" ]] && pass "1. no desk user: nothing changed, no sidecar touched" || fail "1. no desk user changed the tree or a sidecar"
out="$(mv_run MOVE_CMD=plan MOVE_DESK_USER="$ME")"; rc=$?
[[ $rc -ne 0 ]] && grep -q 'is the box user' <<<"$out" && pass "1. the box user as desk user is refused" || fail "1. desk user = box user: rc=$rc"

# --- 2. plan -------------------------------------------------------------------
reset_box; before="$(tree)"
out="$(mv_run MOVE_DESK_USER="$DU")"; rc=$?
[[ $rc -eq 0 ]] && pass "2. plan exits 0" || fail "2. plan rc=$rc $(tail -n 3 <<<"$out")"
has "2. plan names the prd desk, its target and key modes" "prd ws-a/box-a $SRC_P/desk/ws-a/box-a -> $DST_P/desk/ws-a/box-a" "$out"
has "2. plan: key count and modes" "keys 1 x 600" "$out"
has "2. plan: seats" "seats 2" "$out"
grep -E 'PLAN 1/3 prd ws-a/box-a .* sidecar [0-9]+' <<<"$out" >/dev/null && pass "2. plan: the live pid, prd desk first" || fail "2. plan order/pid: $(grep PLAN <<<"$out" | tr '\n' '|')"
grep -q 'PLAN 2/3 dev ws-b/box-b .* sidecar down' <<<"$out" && pass "2. plan: dev after prd, a down sidecar" || fail "2. plan: dev line $(grep PLAN <<<"$out" | tr '\n' '|')"
grep -q 'PLAN 3/3 prd ws-fleet/box-x .*fleet desk' <<<"$out" && pass "2. plan: the fleet desk last" || fail "2. plan: fleet desk not last"
[[ "$(tree)" == "$before" ]] && pass "2. plan changed nothing" || fail "2. plan changed the tree"
hasnt "2. plan prints no key bytes" "$KEYB" "$out"

# --- 3. move, dry run ---------------------------------------------------------------
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU")"
[[ "$(tree)" == "$before" && ! -e "$T/side.log" ]] && pass "3. move dry run changed nothing" || fail "3. move dry run changed something"
has "3. move dry run says so" "DRY_RUN" "$out"

# --- 4. move ---------------------------------------------------------------------
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && pass "4. move exits 0" || fail "4. move rc=$rc $(tail -n 6 <<<"$out")"
ok=1
for x in "$DST_P/desk/ws-a/box-a" "$DST_P/desk/ws-fleet/box-x" "$DST_D/desk/ws-b/box-b"; do
  [[ -f "$x/keys/box-${x##*/}.key" && -f "$x/spool/c-101/inbox/m1.json" ]] || { ok=0; fail "4. $x not complete"; }
  [[ "$(stat -c %a "$x" "$x/keys" "$x/keys/box-${x##*/}.key" | tr '\n' ' ')" == "700 700 600 " ]] || { ok=0; fail "4. modes of $x"; }
done
(( ok )) && pass "4. every desk under the desk user, desk 0700, keys 0600"
[[ "$(stat -c %a "$DST_P/desk" "$DST_P/desk/ws-a" | tr '\n' ' ')" == "700 700 " ]] && pass "4. desk/ and <workspace>/ are 0700" || fail "4. parent modes $(stat -c %a "$DST_P/desk" "$DST_P/desk/ws-a" | tr '\n' ' ')"
[[ ! -e "$SRC_P/desk" && ! -e "$SRC_D/desk" ]] && pass "4. the box user has no desk/ left" || fail "4. source desk/ still there"
ls -d "$SRC_P"/desk.moved-*/ws-a/box-a >/dev/null 2>&1 && pass "4. the source is kept as desk.moved-<UTC>" || fail "4. no desk.moved copy"
grep -q '^down ws-a/box-a home='"$BH" "$T/side.log" && pass "4. the live sidecar stopped as the box user" || fail "4. stop: $(tr '\n' '|' <"$T/side.log")"
grep -q '^start ws-a/box-a seat=c-101 home='"$DH" "$T/side.log" && pass "4. started as the desk user" || fail "4. start: $(tr '\n' '|' <"$T/side.log")"
grep -q "^sudo $DU" "$T/sudo.log" && pass "4. the desk user's side runs through sudo" || fail "4. no sudo to $DU"
grep -q '^start ws-b/box-b' "$T/side.log" && fail "4. a desk that was down got started" || pass "4. a desk that was down stays down"
[[ "$(grep -E '^(down|start)' "$T/side.log" | awk '{print $2}' | uniq | tr '\n' ' ')" == "ws-a/box-a ws-fleet/box-x " ]] && pass "4. the fleet desk moves last" || fail "4. order $(tr '\n' '|' <"$T/side.log")"
grep -qx "SPOOL_DESK_USER=$DU" "$T/box.env" && pass "4. box.env names the desk user" || fail "4. box.env $(tr '\n' ' ' <"$T/box.env")"
grep -Eq 'OK moved prd ws-a/box-a .*downtime [0-9]+ s' <<<"$out" && pass "4. a downtime per desk" || fail "4. no downtime line"
has "4. one JSON summary" '"cmd": "move"' "$out"
hasnt "4. move prints no key bytes" "$KEYB" "$out"
out4="$out"

# --- 5. RED CONTROL: a key 0644 ----------------------------------------------------
reset_box; chmod 0644 "$SRC_P/desk/ws-a/box-a/keys/box-box-a.key"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && pass "5. a key 0644 stops the move (rc=$rc)" || fail "5. a key 0644 moved"
has "5. names the key mode" "key mode 644" "$out"
[[ -d "$SRC_P/desk/ws-a/box-a/keys" && ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "5. rolled back: source in place, no target" || fail "5. not rolled back"
grep -q '^start ws-a/box-a seat=c-101 home='"$BH" "$T/side.log" && pass "5. the sidecar restarted as the box user" || fail "5. restart: $(tr '\n' '|' <"$T/side.log")"
[[ -d "$SRC_D/desk/ws-b/box-b" && -d "$SRC_P/desk/ws-fleet/box-x" ]] && pass "5. later desks not moved" || fail "5. later desks moved"
grep -q SPOOL_DESK_USER "$T/box.env" && fail "5. box.env written" || pass "5. box.env not written"
hasnt "5. no key bytes" "$KEYB" "$out"

# --- 6. RED CONTROL: a file missing in the target ------------------------------------
if [[ "$(id -u)" == 0 ]]; then pass "6. skipped: root reads a 000 file"; else
  reset_box; echo x >"$SRC_P/desk/ws-a/box-a/spool/c-101/inbox/m2.json"; chmod 000 "$SRC_P/desk/ws-a/box-a/spool/c-101/inbox/m2.json"
  out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
  [[ $rc -ne 0 ]] && pass "6. a missing file stops the move" || fail "6. moved with a missing file"
  has "6. names the missing file count" "1 file(s) missing" "$out"
  [[ -d "$SRC_P/desk/ws-a/box-a" && ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "6. rolled back" || fail "6. not rolled back"
  chmod 600 "$SRC_P/desk/ws-a/box-a/spool/c-101/inbox/m2.json"
fi

# --- 7. a failed proof ------------------------------------------------------------
reset_box; echo stranded >"$T/verdict"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && pass "7. a failed proof stops the move" || fail "7. proof failure ignored"
[[ -f "$SRC_P/desk/ws-a/box-a/keys/box-box-a.key" && ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "7. rolled back in full" || fail "7. not rolled back"
grep -q '^down ws-a/box-a home='"$DH" "$T/side.log" && pass "7. the desk user's sidecar stopped" || fail "7. no stop as desk user"
[[ -d "$SRC_P/desk/ws-fleet/box-x" ]] && pass "7. the box stops there" || fail "7. went on"

# --- 8. back -----------------------------------------------------------------------
reset_box
mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0 >/dev/null
echo '{"b":2}' >"$DST_P/desk/ws-a/box-a/spool/c-101/inbox/after.json"
: >"$T/side.log"
out="$(mv_run MOVE_CMD=back SPOOL_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && pass "8. back exits 0" || fail "8. back rc=$rc $(tail -n 6 <<<"$out")"
[[ -f "$SRC_P/desk/ws-a/box-a/spool/c-101/inbox/after.json" && -f "$SRC_D/desk/ws-b/box-b/keys/box-box-b.key" ]] && pass "8. desks back, a later message kept" || fail "8. not back"
[[ ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "8. the desk user's copy is set aside" || fail "8. desk user copy still live"
grep -q '^start ws-a/box-a seat=c-101 home='"$BH" "$T/side.log" && pass "8. started as the box user" || fail "8. start $(tr '\n' '|' <"$T/side.log")"
grep -q SPOOL_DESK_USER=. "$T/box.env" && fail "8. box.env still names the desk user" || pass "8. box.env cleared"

# --- 9. prune -------------------------------------------------------------------------
out="$(mv_run MOVE_CMD=prune MOVE_DESK_USER="$DU" MOVE_PRUNE_DAYS=0)"
n="$(ls -d "$SRC_P"/desk.moved-* "$DST_P"/desk.moved-* 2>/dev/null | wc -l)"
[[ $n -ge 2 ]] && has "9. prune dry run lists them" "DRY_RUN would remove" "$out" || fail "9. no copies to prune ($n)"
out="$(mv_run MOVE_CMD=prune MOVE_DESK_USER="$DU" MOVE_PRUNE_DAYS=0 DRY_RUN=0)"
[[ "$(ls -d "$SRC_P"/desk.moved-* "$DST_P"/desk.moved-* 2>/dev/null | wc -l)" == 0 && -d "$SRC_P/desk/ws-a/box-a" ]] && pass "9. prune removed only the copies" || fail "9. prune: $(tail -n 3 <<<"$out")"
out="$(mv_run MOVE_CMD=prune MOVE_DESK_USER="$DU")"
has "9. nothing left to prune" "nothing to prune" "$out"

# --- 10. ROOT_KEY_JSON=- ------------------------------------------------------------------
# up_run <stdin text> [VAR=value]...: do_spl_desk_up DRY_RUN=0 up to the pin, which
# records what it got: the path, its mode, whether it holds the stdin bytes.
up_run() {
  local in="$1"; shift
  printf '%s' "$in" | env -u SPOOL_DESK_USER PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" HOME="$BH" SPL_STATE_DIR="$T/up" SPL_ORG_APP="$OA" \
    PATH="$T/stub:$PATH" ENV=dev TENANT_ID=t1 DESK_AGENT=c-101 DRY_RUN=0 "$@" bash -c '
    set -uo pipefail
    source "'"$T/load.sh"'"
    spl_box_ws_guard() { return 0; }; do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid SPL_WUI_URL=https://wui.invalid; return 0; }
    spl_desk_up_caller_ok() { return 0; }; spl_host_spool() { return 0; }; spl_desk_cap_check() { return 0; }
    spl_desk_pin() { echo "PIN path=$5 mode=$(stat -c %a "$5" 2>/dev/null) body=$(cat "$5" 2>/dev/null)" >&2; echo "$5" >"'"$T/pin.path"'"; return 7; }
    do_spl_desk_up' 2>&1
}
out="$(up_run "rootkey-json-xyz" ROOT_KEY_JSON=-)"
grep -q 'PIN path=/.* mode=600 body=rootkey-json-xyz' <<<"$out" && pass "10. stdin reaches the pin as a 0600 file" || fail "10. stdin: $(grep PIN <<<"$out")"
[[ ! -e "$(cat "$T/pin.path")" ]] && pass "10. the stdin copy is removed after the pin" || fail "10. stdin copy left at $(cat "$T/pin.path")"
out="$(up_run "" ROOT_KEY_JSON=-)"; rc=$?
[[ $rc -ne 0 ]] && grep -q 'stdin is empty' <<<"$out" && pass "10. empty stdin refused" || fail "10. empty stdin: rc=$rc $(tail -n 2 <<<"$out")"
echo '{"k":1}' >"$T/rk.json"; chmod 600 "$T/rk.json"
out="$(up_run "ignored" ROOT_KEY_JSON="$T/rk.json")"
grep -q "PIN path=$T/rk.json mode=600" <<<"$out" && pass "10. a key path is passed on unchanged" || fail "10. path: $(grep PIN <<<"$out")"

# --- 11. a proof with no verdict is not a sidecar down -----------------------------------
reset_box; echo none >"$T/verdict"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && pass "11. a proof with no verdict stops the move" || fail "11. no-verdict proof ignored"
has "11. the proof line says no verdict" "says 'no verdict'" "$out"
has "11. the read's error reaches the move's log" "FAIL proof output: spool: hub refused: unpinned (box key not pinned)" "$out"
hasnt "11. a check line that is no FATAL or FAIL stays out of the log" "roster-noise-line" "$out"
grep -Eq "FAIL the desk prd ws-a/box-a failed as $DU: its sidecar is up \(pid [0-9]+\) but the proof did not pass" <<<"$out" && pass "11. the forward line names the proof and the live pid" || fail "11. forward line: $(grep 'FAIL the desk' <<<"$out")"
grep -Eq "FAIL prd ws-a/box-a is back on disk as $ME, but its sidecar is up \(pid [0-9]+\) but the proof did not pass" <<<"$out" && pass "11. the rollback line names the proof and the live pid" || fail "11. rollback line: $(grep 'back on disk' <<<"$out")"
hasnt "11. no false 'sidecar did not come up'" "did not come up" "$out"
reset_box; echo none >"$T/verdict"; : >"$T/start-dies.${BH##*/}"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"
has "11. a sidecar that died after its start is named as not up" "is back on disk as $ME, but its sidecar is not up (no live hub-run behind its pid file)" "$out"

# --- 12. the quiesce window -------------------------------------------------------------
QLIB="$PROJ_ROOT/src/bash/features/spawn-agents/lib/desk-quiesce.inc.sh"
QR="$SRC_P/desk/ws-a/box-a/spool" QM="$SRC_P/desk/ws-a/box-a.quiesce"
# writer: a local writer of the desk ws-a/box-a; one new inbox file per 0.1 s
# until the marker, up to 2 min: a start slower than a fixed 4 s (a loaded box)
# used to end it before the marker, leaving an empty writer.log.
# It honours the quiesce lib when the tree has one: a wait ends it.
writer() {
  # shellcheck source=../features/spawn-agents/lib/desk-quiesce.inc.sh
  ( [[ -f "$QLIB" ]] && source "$QLIB"
    for i in $(seq 1200); do
      if declare -F desk_quiesce_wait >/dev/null; then
        o="$(DESK_QUIESCE_WAIT_SECS=20 desk_quiesce_wait "$QR" 2>&1)" || { echo "refused $o" >>"$T/writer.log"; exit 0; }
        [[ -n "$o" ]] && { echo "waited $o" >>"$T/writer.log"; exit 0; }
      fi
      [[ -d "$QR/c-101/inbox" ]] || exit 0
      echo w >"$QR/c-101/inbox/w$i.json"; sleep 0.1
    done ) &
  WPID=$!
}
reset_box; rm -f "$T/writer.log"; : >"$T/tar-slow"
writer; sleep 0.3
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a" DESK_QUIESCE_SETTLE_SECS=0.5 DRY_RUN=0)"; rc=$?
wait "$WPID" 2>/dev/null; rm -f "$T/tar-slow"
[[ $rc -eq 0 ]] && pass "12. a desk with a live local writer moves (exact verify ok)" || fail "12. move with a writer rc=$rc: $(grep -E 'FAIL' <<<"$out" | tr '\n' '|')"
grep -Eq '^(waited|refused) desk-quiesce: the desk of .* is quiesced \(do_spl_desk_move ' "$T/writer.log" 2>/dev/null && pass "12. the writer waited on the marker" || fail "12. writer: $(cat "$T/writer.log" 2>/dev/null)"
has "12. the move names the quiesce window" "INFO quiesce $QM" "$out"
[[ ! -e "$QM" ]] && pass "12. the marker is gone after the move" || fail "12. marker left after the move"
reset_box; rm -f "$T/writer.log"; : >"$T/tar-slow"; chmod 0644 "$SRC_P/desk/ws-a/box-a/keys/box-box-a.key"
writer; sleep 0.3
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a" DESK_QUIESCE_SETTLE_SECS=0.5 DRY_RUN=0)"; rc=$?
wait "$WPID" 2>/dev/null; rm -f "$T/tar-slow"
[[ $rc -ne 0 && -d "$QR" && ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "12. a forced rollback (key 0644) still rolls back" || fail "12. rollback rc=$rc"
[[ ! -e "$QM" ]] && pass "12. the marker is gone after the rollback" || fail "12. marker left after the rollback"
hasnt "12. the rollback is not a list race" "missing in the copy" "$out"
# shellcheck source=../features/spawn-agents/lib/desk-quiesce.inc.sh
source "$QLIB"
echo old >"$QM"; touch -d '-10 minutes' "$QM"
o="$(DESK_QUIESCE_WAIT_SECS=5 desk_quiesce_wait "$QR" 2>&1)"; rc=$?
[[ $rc -eq 0 && -z "$o" ]] && pass "12. a marker older than DESK_QUIESCE_MAX_SECS is ignored" || fail "12. stale marker: rc=$rc $o"
echo live >"$QM"
o="$(DESK_QUIESCE_WAIT_SECS=1 desk_quiesce_wait "$QR" 2>&1)"; rc=$?
[[ $rc -eq 75 ]] && grep -q 'nothing was written' <<<"$o" && pass "12. a live marker refuses after the wait (75)" || fail "12. live marker: rc=$rc $o"
o="$(DESK_QUIESCE_WAIT_SECS=1 python3 -I - "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-mirror.py" "${QR%/spool}" <<'PY' 2>&1
import importlib.util, sys
spec = importlib.util.spec_from_file_location("mirror", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
live = m.quiesce_clear(sys.argv[2], sleep=lambda s: None)
import os; os.remove(sys.argv[2] + ".quiesce")
print("live", live, "clear", m.quiesce_clear(sys.argv[2], sleep=lambda s: None))
PY
)"
[[ "$o" == "live False clear True" ]] && pass "12. spool-mirror.py waits on the marker, then writes" || fail "12. mirror: $o"

# --- 13. a writer that waits out the window, then writes ------------------------------
# late_writer <honour|ignore>: waits for the marker; honour = desk_quiesce_wait,
# ignore = waits for the rename aside (an old binary). Then the Store's write.
late_writer() {
  ( for i in $(seq 200); do [[ -e "$QM" ]] && break; sleep 0.05; done
    [[ -e "$QM" ]] || { echo "no marker seen" >>"$T/writer.log"; exit 0; }
    if [[ "$1" == honour ]]; then
      o="$(DESK_QUIESCE_WAIT_SECS=30 desk_quiesce_wait "$QR" 2>&1)" || { echo "refused $o" >>"$T/writer.log"; exit 0; }
    else
      for i in $(seq 200); do [[ -e "${QR%/spool}" ]] || break; sleep 0.05; done
    fi
    mkdir -p "$QR/c-101/inbox" && echo late >"$QR/c-101/inbox/late.json" && echo "wrote" >>"$T/writer.log" ) &
  WPID=$!
}
QD="${QR%/spool}"
reset_box; rm -f "$T/writer.log"; : >"$T/tar-slow"
late_writer honour
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a" DRY_RUN=0)"; rc=$?
wait "$WPID" 2>/dev/null; rm -f "$T/tar-slow"
[[ $rc -eq 0 ]] && pass "13A. the move with a late writer exits 0" || fail "13A. rc=$rc: $(grep FAIL <<<"$out" | tr '
' '|')"
grep -q "^refused desk-quiesce: " "$T/writer.log" 2>/dev/null && grep -qF "moved $QD away while this writer waited; nothing was written" "$T/writer.log" 2>/dev/null &&
  pass "13A. the writer is refused: the desk moved away while it waited" || fail "13A. writer: $(cat "$T/writer.log" 2>/dev/null)"
[[ ! -e "$QD" ]] && pass "13A. no orphan desk at the source path" || fail "13A. orphan at $QD: $(find "$QD" -type f -printf '%P ' 2>/dev/null)"
[[ ! -e "$QM" ]] && pass "13A. the marker is gone after the move" || fail "13A. marker left"
reset_box; rm -f "$T/writer.log"; : >"$T/tar-slow"; echo none >"$T/verdict"
late_writer honour
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a" DRY_RUN=0)"; rc=$?
wait "$WPID" 2>/dev/null; rm -f "$T/tar-slow"
[[ $rc -ne 0 ]] && has "13B. a failed proof rolls back" "is back on disk as $ME" "$out" || fail "13B. rc=$rc"
[[ ! -e "$QD/box-a" && -f "$QD/keys/box-box-a.key" ]] && pass "13B. the desk is back in place, not nested" || fail "13B. nested: $(find "$QD" -maxdepth 1 -printf '%P ' 2>/dev/null)"
[[ "$(cat "$T/writer.log" 2>/dev/null)" == wrote && -f "$QR/c-101/inbox/late.json" ]] && pass "13B. the writer wrote into the restored desk" || fail "13B. writer: $(cat "$T/writer.log" 2>/dev/null)"
[[ ! -e "$QM" ]] && pass "13B. the marker is gone after the rollback" || fail "13B. marker left"
reset_box; rm -f "$T/writer.log"; : >"$T/tar-slow"; echo none >"$T/verdict"
late_writer ignore
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a" DRY_RUN=0)"; rc=$?
wait "$WPID" 2>/dev/null; rm -f "$T/tar-slow"
[[ $rc -ne 0 ]] && has "13C. a re-created source refuses the rename back" "FATAL $QD exists again" "$out" || fail "13C. rc=$rc"
[[ ! -e "$QD/box-a" ]] && ls "$SRC_P"/desk.moved-*/ws-a/box-a/keys/box-box-a.key >/dev/null 2>&1 &&
  pass "13C. nothing nests: the desk stays aside with its keys" || fail "13C. nested or lost: $(find "$SRC_P" -name 'box-box-a.key' | tr '\n' ' ')"
[[ ! -e "$QM" ]] && pass "13C. the marker is gone after the refusal" || fail "13C. marker left"

# --- 14. switch / unswitch ---------------------------------------------------
reset_box
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a prd/ws-fleet/box-x" DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && pass "14. the two live desks moved, MOVE_DESKS" || fail "14. move rc=$rc $(tail -n 4 <<<"$out")"
hasnt "14. MOVE_DESKS left box.env alone" "SPOOL_DESK_USER" "$(cat "$T/box.env")"
mkdir -p "$SRC_P/desk/ws-a/box-a/spool/c-002/.mirror"
before="$(tree)"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "14. the full run stops at the stub: why switch exists" "already exists: not overwritten" "$out" || fail "14. full run rc=$rc"
hasnt "14. so the full run never writes box.env" "SPOOL_DESK_USER" "$(cat "$T/box.env")"
reset_box
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a prd/ws-fleet/box-x" DRY_RUN=0)"
mkdir -p "$SRC_P/desk/ws-a/box-a/spool/c-002/.mirror"
before="$(tree)"; : >"$T/side.log"
out="$(mv_run MOVE_CMD=switch MOVE_DESK_USER="$DU")"; rc=$?
[[ $rc -eq 0 ]] && has "14. dry run says so" "OK DRY_RUN box.env would get SPOOL_DESK_USER=$DU" "$out" || fail "14. dry rc=$rc $out"
hasnt "14. dry run writes nothing" "SPOOL_DESK_USER" "$(cat "$T/box.env")"
out="$(mv_run MOVE_CMD=switch MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && has "14. switch writes box.env" "SPOOL_DESK_USER=$DU" "$(cat "$T/box.env")" || fail "14. switch rc=$rc $out"
has "14. a stub is named and stays" "INFO switch: prd ws-a/box-a stays under $ME" "$out"
has "14. a sidecar-less desk is named and stays" "INFO switch: dev ws-b/box-b stays under $ME" "$out"
[[ "$(tree)" == "$before" && ! -s "$T/side.log" ]] && pass "14. switch moved no desk, touched no sidecar" || fail "14. switch changed the tree or a sidecar"
out="$(mv_run MOVE_CMD=unswitch MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && hasnt "14. unswitch removes it" "SPOOL_DESK_USER" "$(cat "$T/box.env")" || fail "14. unswitch rc=$rc $out"
[[ "$(tree)" == "$before" ]] && pass "14. unswitch moved no desk" || fail "14. unswitch changed the tree"
out="$(mv_run MOVE_CMD=switch MOVE_DESKS=prd/ws-a/box-a MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "14. MOVE_DESKS would hide a live desk: refused" "MOVE_DESKS must be unset" "$out" || fail "14. MOVE_DESKS rc=$rc"
out="$(mv_run MOVE_CMD=switch MOVE_ENVS=prd MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "14. MOVE_ENVS would hide a live desk of the other env: refused" "MOVE_ENVS must be unset" "$out" || fail "14. MOVE_ENVS rc=$rc"
reset_box
out="$(mv_run MOVE_CMD=switch MOVE_DESK_USER="$DU" DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "14. RED CONTROL: fleet desk not moved: refused" "the fleet desk prd/ws-fleet/box-x is not pinned under $DU" "$out" || fail "14. unmoved fleet rc=$rc"
has "14. RED CONTROL: a live sidecar under the box user is named" "prd ws-a/box-a has a live sidecar under $ME" "$out"
hasnt "14. RED CONTROL: box.env unchanged" "SPOOL_DESK_USER" "$(cat "$T/box.env")"

# --- 15. back, the rollback of 8.4 (SPL-4985, R7 question 3 and N1..N3) -------------
# 15.1 back with MOVE_DESKS on a switched box: that one desk, box.env alone
reset_box
mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS="prd/ws-a/box-a prd/ws-fleet/box-x" DRY_RUN=0 >/dev/null
mv_run MOVE_CMD=switch MOVE_DESK_USER="$DU" DRY_RUN=0 >/dev/null
out="$(mv_run MOVE_CMD=back MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && pass "15.1 back of one desk needs no MOVE_DESK_USER on a switched box" || fail "15.1 back rc=$rc $(tail -n 4 <<<"$out")"
[[ -d "$SRC_P/desk/ws-a/box-a/keys" && ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "15.1 the desk is back" || fail "15.1 not back"
[[ -d "$DST_P/desk/ws-fleet/box-x/keys" ]] && pass "15.1 the other desk stays" || fail "15.1 the other desk moved"
has "15.1 MOVE_DESKS leaves box.env alone" "SPOOL_DESK_USER=$DU" "$(cat "$T/box.env")"
# 15.2 the plan's order: back, then unswitch, with no stub and no MOVE_DESK_USER
out="$(mv_run MOVE_CMD=unswitch DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && hasnt "15.2 unswitch after back clears box.env" "SPOOL_DESK_USER" "$(cat "$T/box.env")" || fail "15.2 unswitch rc=$rc $out"
# 15.3 unswitch twice: the second has nothing to do (R7 N3)
out="$(mv_run MOVE_CMD=unswitch DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && has "15.3 a second unswitch is a no-op" "nothing to unswitch" "$out" || fail "15.3 second unswitch rc=$rc $out"
# 15.4 back after unswitch: the only default is gone (R7 N1)
reset_box
mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0 >/dev/null
before="$(tree)"
out="$(mv_run MOVE_CMD=back MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "15.4 back with no desk user names the input" "MOVE_DESK_USER" "$out" || fail "15.4 back rc=$rc"
[[ "$(tree)" == "$before" ]] && pass "15.4 nothing moved" || fail "15.4 the tree changed"
# 15.5 a stub at the target refuses, with the desk still served (R7 N2)
mkdir -p "$SRC_P/desk/ws-a/box-a/spool/c-002"
out="$(mv_run MOVE_CMD=back MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "15.5 a stub at the target refuses" "already exists: not overwritten" "$out" || fail "15.5 back rc=$rc"
[[ -d "$DST_P/desk/ws-a/box-a/keys" ]] && pass "15.5 the desk stays with the desk user" || fail "15.5 the desk left"
rm -rf "$SRC_P/desk/ws-a/box-a"
# 15.6 a back whose verify fails rolls back, and a second back passes (R7 N5: the
# aside base is the one thing a failed back may leave changed, the second repairs it)
echo '{"m":1}' >"$DST_P/desk/ws-a/box-a/spool/c-101/inbox/since.json"
chmod 0644 "$DST_P/desk/ws-a/box-a/keys/box-box-a.key"; : >"$T/side.log"
out="$(mv_run MOVE_CMD=back MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "15.6 a failed verify stops the back" "key mode 644" "$out" || fail "15.6 back rc=$rc"
[[ -d "$DST_P/desk/ws-a/box-a/keys" && ! -e "$SRC_P/desk/ws-a/box-a" ]] && pass "15.6 the desk stays with the desk user" || fail "15.6 not rolled back"
grep -q '^start ws-a/box-a seat=c-101 home='"$DH" "$T/side.log" && pass "15.6 its sidecar restarted as the desk user" || fail "15.6 restart: $(tr '\n' '|' <"$T/side.log")"
[[ -z "$(find "$DST_P/desk/ws-a" "$SRC_P/desk/ws-a" -name '*.quiesce' 2>/dev/null)" ]] && pass "15.6 no quiesce marker left" || fail "15.6 a marker stayed"
chmod 0600 "$DST_P/desk/ws-a/box-a/keys/box-box-a.key"
out="$(mv_run MOVE_CMD=back MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && pass "15.6 the second back passes" || fail "15.6 second back rc=$rc $(tail -n 4 <<<"$out")"
[[ -f "$SRC_P/desk/ws-a/box-a/spool/c-101/inbox/since.json" ]] && pass "15.6 it keeps the message received since the move" || fail "15.6 the message is lost"
[[ "$(stat -c %a "$SRC_P/desk/ws-a/box-a/keys/box-box-a.key")" == 600 ]] && pass "15.6 the key is 600 again" || fail "15.6 key mode $(stat -c %a "$SRC_P/desk/ws-a/box-a/keys/box-box-a.key")"
# 15.7 a back whose proof fails restores the desk and its sidecar
reset_box
mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0 >/dev/null
echo stranded >"$T/verdict"; : >"$T/side.log"
out="$(mv_run MOVE_CMD=back MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && pass "15.7 a failed proof stops the back" || fail "15.7 proof failure ignored"
[[ -f "$DST_P/desk/ws-a/box-a/keys/box-box-a.key" && ! -e "$SRC_P/desk/ws-a/box-a" ]] && pass "15.7 the desk is the desk user's again" || fail "15.7 not rolled back"
grep -q '^start ws-a/box-a seat=c-101 home='"$DH" "$T/side.log" && pass "15.7 its sidecar restarted as the desk user" || fail "15.7 restart: $(tr '\n' '|' <"$T/side.log")"
rm -f "$T/verdict"

# --- 16. the proof is login-free (SPL-5318) -----------------------------------------
# Every probe password file is unreadable to both users: the move still runs,
# and its proof is the desk's own box-presence read, never a member login.
reset_box; echo "$T/pw-probe" >"$T/deny.$DU"; echo "$T/pw-probe" >"$T/deny.$ME"
out="$(mv_run MOVE_DESK_USER="$DU")"; rc=$?
[[ $rc -eq 0 ]] && hasnt "16.1 plan: no probe credential is checked" "FATAL" "$out" || fail "16.1 plan rc=$rc $(grep -E 'FATAL' <<<"$out" | tr '\n' '|')"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a MOVE_DESK_PW_FILE="$T/pw-probe" MOVE_BOX_PW_FILE="$T/pw-probe" DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && has "16.2 unreadable password files: the move passes on the presence read" "INFO proof ws-a/box-a: ok (box-presence, signed by the desk key)" "$out" || fail "16.2 rc=$rc $(tail -n 4 <<<"$out")"
grep -qx "read ws-a/box-a home=$DH" "$T/presence.log" && pass "16.2 the proof reads box-presence as the desk user" || fail "16.2 presence.log $(tr '\n' '|' <"$T/presence.log" 2>/dev/null)"
grep -E '^test-args [^ ]+ -r ' "$T/sudo.log" && fail "16.3 a file was read-tested as another user: $(grep -E '^test-args [^ ]+ -r ' "$T/sudo.log" | tr '\n' '|')" || pass "16.3 no password file is tested (no sudo -u <user> test -r)"
[[ ! -e "$T/check.log" ]] && pass "16.3 no member login: do_spl_desk_check never ran" || fail "16.3 do_spl_desk_check ran: $(tr '\n' '|' <"$T/check.log")"
reset_box; echo stranded >"$T/verdict"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -ne 0 ]] && has "16.4 socket false on every read: no verdict, named" "box-presence says 'no verdict' (socket false: no hub socket for box-a on the instance(s) that answered) after 2 s" "$out" || fail "16.4 rc=$rc $(grep FAIL <<<"$out" | tr '\n' '|')"
n="$(grep -c "^read ws-a/box-a home=$DH" "$T/presence.log")"
[[ "$n" == 3 ]] && pass "16.4 re-read every MOVE_CHECK_EVERY for MOVE_CHECK_SECS (3 reads in 2 s)" || fail "16.4 reads $n, want 3"
grep -qx "read ws-a/box-a home=$BH" "$T/presence.log" && pass "16.4 the rollback's proof reads box-presence as the box user" || fail "16.4 no rollback read: $(tr '\n' '|' <"$T/presence.log")"
reset_box; echo agent-missing >"$T/verdict"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && has "16.5 socket true, seat not listed: agent-missing passes" "INFO proof ws-a/box-a: agent-missing" "$out" || fail "16.5 rc=$rc $(tail -n 3 <<<"$out")"

# --- 17. a busy hub: bounded back-off (SPL-5318) -------------------------------------
reset_box; echo 1 >"$T/busy"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a MOVE_CHECK_429_SECS=5 DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && has "17.1 a 429 then an answer: verdict ok" "INFO proof ws-a/box-a: ok" "$out" || fail "17.1 rc=$rc $(grep -E 'FAIL|busy' <<<"$out" | tr '\n' '|')"
has "17.1 the wait is named, with the hub's status" "hub busy or unreachable (spool: hub unreachable: failed to WebSocket dial: expected handshake response status code 101 but got 429), retrying in 1 s" "$out"
reset_box; echo 1 >"$T/busy"; echo 503 >"$T/busy-status"
out="$(mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a MOVE_CHECK_429_SECS=5 DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 ]] && has "17.2 a 503 backs off the same way" "got 503), retrying in 1 s" "$out" || fail "17.2 rc=$rc $(grep -E 'FAIL|busy' <<<"$out" | tr '\n' '|')"
reset_box; echo 99 >"$T/busy"; t0="$(date +%s)"
out="$(MV_TIMEOUT=60 mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a MOVE_CHECK_429_SECS=3 DRY_RUN=0)"; rc=$?; t1="$(date +%s)"
[[ $rc -ne 0 && $rc -ne 124 ]] && has "17.3 busy every time: no verdict" "says 'no verdict' (the hub stayed busy or unreachable)" "$out" || fail "17.3 rc=$rc (124 = the back-off never ended)"
has "17.3 the bound is named" "the hub is busy or unreachable; the next try is in 4 s, past the 0 s left of MOVE_CHECK_429_SECS (3)" "$out"
n="$(grep -c "^read ws-a/box-a home=$DH" "$T/presence.log")"
[[ "$n" == 3 && $((t1 - t0)) -lt 60 ]] && pass "17.3 bounded: 3 reads in the forward proof (1 s + 2 s), $((t1 - t0)) s in all" || fail "17.3 reads $n, $((t1 - t0)) s"
[[ -f "$SRC_P/desk/ws-a/box-a/keys/box-box-a.key" && ! -e "$DST_P/desk/ws-a/box-a" ]] && pass "17.3 the desk is rolled back" || fail "17.3 not rolled back"
reset_box
# 17.4 the verdict of one read, alone (no stub): the JSON, else the error
pv() {
  env PROJ_PATH="$PROJ_ROOT" bash -c '
    source "'"$T/load.sh"'"
    _spl_dm_presence_verdict "$1" box-a c-101' _ "$1" 2>&1
}
for row in \
  'ok|{"box": "box-a", "socket": true, "agents": ["c-100", "c-101"]}' \
  'agent-missing|{"box": "box-a", "socket": true, "agents": ["c-100"]}' \
  'agent-missing|{"box": "box-a", "socket": true, "agents": null}' \
  'offline|{"box": "box-a", "socket": false, "agents": ["c-101"]}' \
  'no verdict|{"box": "box-b", "socket": true, "agents": ["c-101"]}' \
  'no verdict|{not json' \
  'busy|spool: hub unreachable: failed to WebSocket dial: expected handshake response status code 101 but got 502' \
  'busy|spool: hub refused: internal (box presence unavailable)' \
  'busy|' \
  'no verdict|spool: hub refused: unpinned (box key not pinned)' \
  'no verdict|spool: hub refused: unauthorized (got 401)'; do
  want="${row%%|*}" in="${row#*|}"
  got="$(pv "$in")"
  [[ "$got" == "$want" ]] && pass "17.4 '${in:0:60}' -> $want" || fail "17.4 '${in:0:60}' -> '$got', want '$want'"
done
# 17.5 the real read: the desk's own root, keys, box id, tenant and hub; one
# box-presence argument; a read that hangs ends at MOVE_PRESENCE_SECS (busy)
cat >"$T/fake-presence" <<'EOF2'
#!/bin/bash
[ -e "${0%/*}/presence-hang" ] && exec sleep 30
echo "args=$* root=$SPOOL_ROOT keys=$SPOOL_KEYS_DIR box=$SPOOL_BOX_ID tenant=$SPOOL_TENANT hub=$SPOOL_HUB_URL pw=${PROBE_PW_FILE:-}"
EOF2
chmod +x "$T/fake-presence"
pr() {
  env PROJ_PATH="$PROJ_ROOT" SPL_STATE_DIR="$T/st" TENANT_ID=ws-a DESK_BOX=box-a SPL_HUB_URL=https://hub.invalid SPL_SPOOL="$T/fake-presence" MOVE_PRESENCE_SECS=1 bash -c '
    source "'"$T/load.sh"'"
    out="$(_spl_dm_presence 2>&1)"; echo "rc=$? $out"; _spl_dm_presence_verdict "$out" box-a c-101' 2>&1
}
out="$(pr)"
has "17.5 the read runs as the desk box, from its own dir" "rc=0 args=box-presence root=$T/st/desk/ws-a/box-a/spool keys=$T/st/desk/ws-a/box-a/keys box=box-a tenant=ws-a hub=https://hub.invalid pw=" "$out"
: >"$T/presence-hang"; t0="$(date +%s)"; out="$(pr)"; t1="$(date +%s)"; rm -f "$T/presence-hang"
[[ "$(tail -n 1 <<<"$out")" == busy && $((t1 - t0)) -lt 10 ]] && pass "17.5 a hung read ends at MOVE_PRESENCE_SECS and counts as busy ($((t1 - t0)) s)" || fail "17.5 hung read: $((t1 - t0)) s, $(tr '\n' '|' <<<"$out")"

# --- 18. the mirror's seen markers and the move (SPL-5247) -------------------------
MIRROR="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-mirror.py"
# 18.1 the verify: seen markers differ between source and target, nothing else
reset_box
V1="$T/v/src/desk/ws/id" V2="$T/v/dst/desk/ws/id"
mkdir -p "${V1%/*}" "${V2%/*}"; cp -a "$SRC_P/desk/ws-a/box-a" "$V1"
mkdir -p "$V1/spool/c-101/.mirror/seen"; : >"$V1/spool/c-101/.mirror/seen/only-src"
cp -a "$V1" "$V2"; rm "$V2/spool/c-101/.mirror/seen/only-src"; : >"$V2/spool/c-101/.mirror/seen/only-dst"
# vfy <base>: _spl_dm_verify V1 V2 <base> as the caller
vfy() {
  ( do_log() { echo "$*"; }
    # shellcheck source=../run/spl-desk-move.func.sh
    source "$PROJ_ROOT/src/bash/run/spl-desk-move.func.sh"
    # shellcheck disable=SC2034 # read by the sourced _spl_dm_as
    DM_ME="$ME" DM_FROM="$ME" DM_TO="$ME"
    _spl_dm_verify "$V1" "$V2" "$1" ) 2>&1
}
out="$(vfy "")"; rc=$?
[[ $rc -eq 0 ]] && pass "18.1 a forward verify ignores the seen markers" || fail "18.1 forward rc=$rc $out"
out="$(vfy "$T/v/base")"; rc=$?
[[ $rc -eq 0 ]] && pass "18.1 a back verify ignores the seen markers" || fail "18.1 back rc=$rc $out"
mv "$V2/pinned" "$T/v/pinned"
out="$(vfy "$T/v/base")"; rc=$?
[[ $rc -ne 0 ]] && has "18.1 every other file is still compared" "1 file(s) missing in the copy" "$out" || fail "18.1 a missing pinned passed"
mv "$T/v/pinned" "$V2/pinned"
# 18.2 first_sighting on a desk under a move: nothing pruned, nothing written
fs() {  # <desk> -> "<result> <files in seen>"; one seen marker 10 min old first
  python3 -I - "$MIRROR" "$1" <<'PYT'
import importlib.util, os, sys, time
spec = importlib.util.spec_from_file_location("mirror", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
d = os.path.join(sys.argv[2], "spool", "c-101", ".mirror", "seen"); os.makedirs(d, exist_ok=True)
for f in os.listdir(d): os.remove(os.path.join(d, f))
o = os.path.join(d, "old"); open(o, "w").close(); os.utime(o, (time.time() - 600,) * 2)
r = m.first_sighting(os.path.join(sys.argv[2], "spool", "c-101"), "s1", "prompt", "hello", time.time())
print(r, " ".join(sorted("old" if f == "old" else "new" for f in os.listdir(d))))
PYT
}
for side in V1 V2; do
  dk="${!side}"
  echo live >"$dk.quiesce"
  o="$(fs "$dk" 2>&1)"
  [[ "$o" == "False old" ]] && pass "18.2 first_sighting on the $side desk under a live marker: nothing pruned or written" || fail "18.2 $side live marker: $o"
  touch -d '-10 minutes' "$dk.quiesce"
  o="$(fs "$dk" 2>&1)"
  [[ "$o" == "True new" ]] && pass "18.2 a stale marker ($side) is ignored: it prunes and writes" || fail "18.2 $side stale marker: $o"
  rm -f "$dk.quiesce"
  o="$(fs "$dk" 2>&1)"
  [[ "$o" == "True new" ]] && pass "18.2 no marker ($side): it prunes and writes" || fail "18.2 $side no marker: $o"
done
# 18.3 the sat case: a back while a hook of the box user prunes on the target
# path; the slowed source listing holds the window between copy and verify open
reset_box
mv_run MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0 >/dev/null
SEEN="$DST_P/desk/ws-a/box-a/spool/c-101/.mirror/seen" TGT="$SRC_P/desk/ws-a/box-a"
mkdir -p "$SEEN"; for i in 1 2 3 4 5; do : >"$SEEN/m$i"; touch -d '-10 minutes' "$SEEN/m$i"; done
rm -f "$T/hook.stop"
python3 -I - "$MIRROR" "$TGT" "$T/hook.stop" >"$T/hook.log" 2>&1 <<'PYT' &
import importlib.util, os, sys, time
spec = importlib.util.spec_from_file_location("mirror", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
i = 0
while not os.path.exists(sys.argv[3]) and i < 2400:
    i += 1
    if os.path.isdir(sys.argv[2]):
        held = os.path.exists(sys.argv[2] + ".quiesce")
        r = m.first_sighting(os.path.join(sys.argv[2], "spool", "c-101"), "s1", "prompt", str(i), time.time())
        if held and os.path.exists(sys.argv[2] + ".quiesce"):
            print("held", r)
    time.sleep(0.05)
PYT
HPID=$!
: >"$T/find-slow"
out="$(mv_run MOVE_CMD=back MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0)"; rc=$?
rm -f "$T/find-slow"; : >"$T/hook.stop"; wait "$HPID" 2>/dev/null
[[ $rc -eq 0 ]] && pass "18.3 a back with a target-side hook passes its verify" || fail "18.3 back rc=$rc $(grep -E 'FAIL' <<<"$out" | tr '\n' '|')"
has "18.3 the move marks the target" "INFO quiesce $TGT.quiesce" "$out"
grep -q '^held False' "$T/hook.log" && ! grep -q '^held True' "$T/hook.log" && pass "18.3 the hook wrote nothing while the target was marked" || fail "18.3 hook: $(sort "$T/hook.log" | uniq -c | tr '\n' '|')"
[[ -z "$(find "$SRC_P/desk/ws-a" "$DST_P/desk/ws-a" -name '*.quiesce' 2>/dev/null)" ]] && pass "18.3 no quiesce marker left" || fail "18.3 a marker stayed"

# --- 19. the cost (SPL-10288) ------------------------------------------------------
[[ ! -s "$T/missing" ]] && pass "19. no run file is missing from DM_RUN" || fail "19. add to DM_RUN the run file of: $(sort -u "$T/missing" | xargs)"
mkdir -p "$T/shim"
for c in dirname sleep; do
  printf '#!/bin/sh\necho %s >>%q\nexec %q "$@"\n' "$c" "$T/starts" "$(command -v "$c")" >"$T/shim/$c"; chmod +x "$T/shim/$c"
done
# cost [VAR=value]...: one live desk's move (3 shells); DN, SL = the dirname and sleep starts
cost() {
  reset_box; : >"$T/starts"
  out="$(mv_run PATH="$T/shim:$T/stub:$PATH" MOVE_CMD=move MOVE_DESK_USER="$DU" MOVE_DESKS=prd/ws-a/box-a DRY_RUN=0 "$@")"; rc=$?
  DN="$(grep -cx dirname "$T/starts")" SL="$(grep -cx sleep "$T/starts")"
}
cost
[[ $rc -eq 0 && "$DN" -le 20 ]] && pass "19. one move: $DN dirname (<= 20)" || fail "19. rc=$rc, $DN dirname, over 20: are all run files sourced again?"
[[ "$SL" -le 3 ]] && pass "19. one move: $SL sleep (<= 3)" || fail "19. $SL sleep, over 3: does the fake sidecar poll again?"
cost DM_RUN=
[[ $rc -eq 0 && "$DN" -gt 20 ]] && pass "19. RED CONTROL: every run file sourced -> $DN dirname" || fail "19. RED CONTROL rc=$rc, $DN dirname"

echo "--- 4. move output (the measure) ---"; grep -E '^(PLAN|OK moved|INFO)' <<<"$out4" | sed -n 1,12p
[[ $fails -eq 0 ]] && echo "ALL PASS" || echo "$fails FAILED"
exit $((fails > 0))
