#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_install_box_hub_units (SPL-7885) on a fake root and a fake
# systemctl, and the two scripts it installs on a fake spool binary.
#   1. check on an empty root: every line MISSING / DRIFT, rc 3, nothing written
#   2. apply is a plan by default; DRY_RUN=0 writes 2 scripts and 2 units,
#      reloads, enables; a running unit is never restarted
#   3. a second apply changes nothing; check is rc 0; one changed byte is DRIFT
#   4. a hand-made spool-ws-hubs.service is refused until WS_HUBS_SKIP is named,
#      and the named list survives a later apply without the parameter
#   5. bad input is refused
#   6. spool-tenant-hub.sh: runs hub-run with its own pid in hub-run.pid, and
#      exits 1 without a second hub-run while one is alive
#   7. spool-ws-hubs.sh: starts the pinned desk only: not the own tenant, not a
#      skipped, unpinned or keyless one; a second pass starts no second one
#   8. both scripts fail fast on a missing env file
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
R="$T/root" U="$T/units" CL="$T/sysctl.log" ME="$(id -un)"
mkdir -p "$T/stub" "$U" "$R"
cat >"$T/stub/systemctl" <<EOF
#!/bin/sh
case "\$1" in
  is-enabled) [ -f "$U/\$2" ] && echo enabled || echo disabled ;;
  is-active) [ -f "$U/\$2" ] && echo active || echo inactive ;;
  enable) echo "systemctl \$*" >>"$CL"; touch "$U/\$3" ;;
  *) echo "systemctl \$*" >>"$CL" ;;
esac
EOF
chmod +x "$T/stub/systemctl"
: >"$CL"
act() {
  SNIPPET='do_install_box_hub_units' IN_ORC_RUN=install-box-hub-units in_orc BOX_HUB_ROOT="$R" BOX_HUB_SUDO= \
    SPOOL_FLEET_TENANT=w1 SPOOL_AGENT_USER="$ME" SPOOL_BOX_USER="$ME" "$@" 2>&1
}
SD="$R/etc/systemd/system" B="$R/usr/local/bin"

out="$(act)"; rc=$?
[ "$rc" = 3 ] && [ "$(grep -c '^MISSING file' <<<"$out")" = 4 ] && [ "$(grep -c '^DRIFT unit' <<<"$out")" = 2 ] && [ ! -e "$R/etc" ] \
  && pass "1. check on an empty root: 4 files missing, 2 units off, rc 3, nothing written" || fail "1. check (rc $rc: $out)"

out="$(act BOX_HUB_UNITS_CMD=apply)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^PLAN ' <<<"$out")" = 6 ] && [ ! -e "$R/etc" ] && [ ! -s "$CL" ] \
  && pass "2. apply is a plan by default" || fail "2. plan (rc $rc: $out)"
touch "$U/spool-w1-hub.service"
out="$(act BOX_HUB_UNITS_CMD=apply DRY_RUN=0 WS_HUBS_SKIP="x1 x2")"; rc=$?
[ "$rc" = 0 ] && [ -x "$B/spool-w1-hub" ] && [ -x "$B/spool-ws-hubs" ] && [ -f "$SD/spool-w1-hub.service" ] && [ -f "$SD/spool-ws-hubs.service" ] \
  && pass "2. DRY_RUN=0 writes 2 scripts and 2 units" || fail "2. apply (rc $rc: $out)"
[ "$(cat "$CL")" = "$(printf 'systemctl daemon-reload\nsystemctl enable --now spool-ws-hubs.service')" ] \
  && pass "2. one reload, only the stopped unit is started, nothing restarted" || fail "2. calls: $(cat "$CL")"
bad=0
for f in "$SD/spool-w1-hub.service" "$SD/spool-ws-hubs.service"; do
  for l in "User=$ME" Restart=always StartLimitIntervalSec=0 WantedBy=multi-user.target 'Environment=SPOOL_TMUX_SOCKET=/tmp/tmux-'; do
    grep -q "^$l" "$f" || { bad=1; echo "  $f lacks $l"; }
  done
done
[ "$bad" = 0 ] && pass "2. both units: agent user, Restart=always, no start limit, at boot" || fail "2. unit content"
grep -qx 'ExecStart=/usr/local/bin/spool-w1-hub' "$SD/spool-w1-hub.service" && pass "2. the unit runs its root-owned copy" || fail "2. ExecStart"

: >"$CL"; cp -r "$R" "$T/r1"
out="$(act BOX_HUB_UNITS_CMD=apply DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^OK ' <<<"$out")" = 6 ] && diff -r "$R" "$T/r1" >/dev/null && ! grep -q enable "$CL" \
  && pass "3. a second apply changes nothing" || fail "3. second apply (rc $rc: $out)"
out="$(act)"; rc=$?
[ "$rc" = 0 ] && pass "3. check is rc 0 after it" || fail "3. check (rc $rc: $out)"
echo '# x' >>"$B/spool-ws-hubs"
out="$(act)"; rc=$?
[ "$rc" = 3 ] && grep -qx 'DRIFT file /usr/local/bin/spool-ws-hubs' <<<"$out" && pass "3. CONTROL one added line is DRIFT, rc 3" || fail "3. drift (rc $rc: $out)"

grep -qx 'Environment="WS_HUBS_SKIP=x1 x2"' "$SD/spool-ws-hubs.service" && pass "4. the skip list survives an apply without the parameter" || fail "4. skip list lost"
sed -i '/WS_HUBS_SKIP/d' "$SD/spool-ws-hubs.service"
out="$(act BOX_HUB_UNITS_CMD=apply DRY_RUN=0)"; rc=$?
[ "$rc" = 1 ] && grep -q 'name the workspaces it must not touch' <<<"$out" && pass "4. a hand-made unit is refused without WS_HUBS_SKIP" || fail "4. hand-made (rc $rc: $out)"

bad=0
for kv in BOX_HUB_UNITS_CMD=go DRY_RUN=2 SPOOL_FLEET_TENANT=../x SPOOL_AGENT_USER=root SPOOL_AGENT_USER=no-such-user-x WS_HUBS_SKIP='a;b' BOX_HUB_SOCKET=rel; do
  out="$(act "$kv")"; rc=$?
  [ "$rc" = 1 ] && grep -q FATAL <<<"$out" || { bad=1; echo "  accepted: $kv (rc $rc)"; }
done
[ "$bad" = 0 ] && pass "5. bad input is refused" || fail "5. bad input"

# --- the scripts -------------------------------------------------------------
F="$PROJ_ROOT/src/bash/features/box-hub-units" H="$T/home" C="$T/cloud"
mkdir -p "$H/.spool" "$C/bin" "$T/bin"
# the fake spool: logs its workspace and pid, then stays up as "... hub-run"
cat >"$T/bin/spool" <<EOF
#!/bin/bash
echo "\$SPOOL_TENANT \$\$" >>"$T/hubs.log"
for _ in {1..300}; do read -rt 0.1 _ <> <(:); [ ! -e "$T/stop" ] || exit 0; done
EOF
chmod +x "$T/bin/spool"; cp "$T/bin/spool" "$C/bin/spool"
printf 'export SPOOL_HUB_URL=https://hub.example SPOOL_TENANT=w1 SPOOL_BOX_ID=box1 SPOOL_ROOT=%s\nexport PATH=%s:$PATH\n' "$T/spool" "$T/bin" >"$H/.spool/env"
: >"$T/hubs.log"
hubs() { grep -c "^$1 " "$T/hubs.log"; }
n_hubs() { [ "$(hubs "$1")" = "$2" ]; }

HOME="$H" bash "$F/spool-tenant-hub.sh" >/dev/null 2>&1 &
wait_event 10 n_hubs w1 1 || true
[ "$(awk '$1 == "w1" {print $2}' "$T/hubs.log")" = "$(cat "$T/spool/.hub/hub-run.pid" 2>/dev/null)" ] \
  && pass "6. hub-run runs with its own pid in hub-run.pid" || fail "6. pid ($(cat "$T/hubs.log"))"
out="$(HOME="$H" bash "$F/spool-tenant-hub.sh" 2>&1)"; rc=$?
[ "$rc" = 1 ] && grep -q 'not starting a second one' <<<"$out" && n_hubs w1 1 && pass "6. no second hub-run while one is alive" || fail "6. second (rc $rc: $out)"

for w in w1 w2 skipme nopin nokey; do
  mkdir -p "$C/desk/$w/box1/keys"; echo 1 >"$C/desk/$w/box1/pinned"; echo k >"$C/desk/$w/box1/keys/box-box1.key"
done
rm "$C/desk/nopin/box1/pinned" "$C/desk/nokey/box1/keys/box-box1.key"
pass_once() { HOME="$H" WS_HUBS_CLOUD="$C" WS_HUBS_SKIP=skipme WS_HUBS_ONCE=1 bash "$F/spool-ws-hubs.sh" >/dev/null 2>&1; }
pass_once; wait_event 10 n_hubs w2 1 || true
[ "$(awk '{print $1}' "$T/hubs.log" | sort | paste -sd' ')" = "w1 w2" ] && pass "7. only the pinned desk with a key is started" || fail "7. started: $(cat "$T/hubs.log")"
[ "$(awk '$1 == "w2" {print $2}' "$T/hubs.log")" = "$(cat "$C/desk/w2/box1/spool/.hub/hub-run.pid")" ] && pass "7. its pid file names it" || fail "7. pid file"
pass_once
n_hubs w2 1 && pass "7. a second pass starts no second one" || fail "7. second pass: $(cat "$T/hubs.log")"
touch "$T/stop"; wait

for s in spool-tenant-hub spool-ws-hubs; do
  HOME="$T/none" WS_HUBS_ONCE=1 bash "$F/$s.sh" >/dev/null 2>&1; rc=$?
  [ "$rc" = 1 ] && pass "8. $s fails fast without its env file" || fail "8. $s rc $rc"
done

[ "$fails" = 0 ] && echo "box-hub-units: all passed" || { echo "box-hub-units: $fails FAILED"; exit 1; }
