#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-1766 (owner t1 0bb05176 pick B) - the peer box reaches this box
#          through a reverse ssh tunnel, as a forced command only. Offline:
#          ssh is a stub (a long-lived tunnel, or the peer box in a temp home).
#   1. do_setup_reverse_tunnel refuses a bad command, box and port
#   2. DRY_RUN is the default: no ssh call, nothing recorded
#   3. DRY_RUN=0 start: recorded, one ssh -N -R 127.0.0.1:2222:127.0.0.1:22
#      <dest> to the satellite alias (BOX_SSH_SAT wins), detached and up
#   4. reconcile keeps a live tunnel (no second ssh); a dead one is restarted
#   5. a tunnel that exits at once is a FATAL, not an OK
#   6. stop: tunnel gone, record gone; status says none
#   7. do_box_peer_ssh_grant: one restricted forced-command line per peer,
#      other lines kept, a backup, idempotent; the peer gets its key + Host
#      block; no private key in any output
#   8. the gate runs ping and lease, refuses anything else (exit 3)
#  8b. SPL-7751: state <id> / relay <id> for allow-listed seats only, one line,
#      no URL or token; bad ids, unlisted ids and extra words refused (exit 3)
#   9. the cron row reverse-tunnel; its script is a no-op with nothing recorded
#  10. CONTROL: a tunnel started through the stub IS recorded in the stub log
#  11. SPL-1802: a refused forward (stale listener on the other box) = STUCK:
#      one WARN + a stamp, quiet for REVERSE_TUNNEL_STUCK_EVERY, retried,
#      cleared on recovery; reconcile does not fail on it
#  12. SPL-1802: do_setup_tunnel_sshd_keepalive writes the Match User drop-in,
#      checks it with sshd -t (a refusal removes it), reloads, idempotent
#  13. SPL-1802: do_clear_reverse_tunnel_listener kills the ONE holder pid only
#      when it is an sshd-session of the tunnel user AND the ping fails
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # n, PID2, AK, PUB, M, out and rc are read inside the check strings (eval)
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v ssh-keygen >/dev/null || { echo "SKIP: no ssh-keygen"; exit 0; }

ME="$(id -un)"
mkdir -p "$T/stub/remote-bin" "$T/rt" "$T/home/.ssh" "$T/peer" "$T/spool/dispatch"
printf 'SPOOL_BOX_TAG=hub1\nSPOOL_AGENT_USER=%s\n' "$ME" >"$T/spool/box.env"
echo "c-001 2026-10-14T00:00:00Z" >"$T/spool/dispatch/lease"
printf 'AGENT_USER=%s\nBOX_TAG=sat\n' "$ME" >"$T/peer.env"
echo "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOTHERKEYOTHERKEYOTHERKEYOTHERKEYOTHERK owner" >"$T/home/.ssh/authorized_keys"

# the tunnel: logs its args, then lives with its cmdline kept (no exec: the
# action proves a tunnel by its cmdline); FAKE_TUNNEL_DIE=1: exits at once
cat >"$T/stub/tunnel-ssh" <<'EOF'
#!/usr/bin/env bash
printf 'ssh %s\n' "$*" >>"$STUB_LOG"
[[ "${FAKE_TUNNEL_DIE:-0}" == 1 ]] && { echo "${FAKE_TUNNEL_DIE_MSG:-Error: remote port forwarding failed for listen port 2222}"; exit 255; }
trap 'kill $! 2>/dev/null; exit 0' TERM
sleep 300 & wait
EOF
# ssh <-o x> <dest> <command>: plays the peer box, sudo stubbed to its temp home
cat >"$T/stub/ssh" <<'EOF'
#!/usr/bin/env bash
while [[ "$1" == -o ]]; do shift 2; done
dest="$1" cmd="$2"
printf 'ssh %s %.40s\n' "$dest" "$cmd" >>"$STUB_LOG"
[[ "$cmd" == 'cat /etc/csi-spl-satellite.env' ]] && { cat "$FAKE_PEER_ENV"; exit 0; }
PATH="$FAKE_STUB_DIR/remote-bin:$PATH" eval "$cmd"
EOF
cat >"$T/stub/remote-bin/sudo" <<'EOF'
#!/usr/bin/env bash
while [[ "$1" == -* ]]; do case "$1" in -u) shift 2 ;; *) shift ;; esac; done
HOME="$FAKE_PEER_HOME" exec "$@"
EOF
chmod +x "$T/stub/tunnel-ssh" "$T/stub/ssh" "$T/stub/remote-bin/sudo"

rt() {
  SNIPPET=do_setup_reverse_tunnel in_orc REVERSE_TUNNEL_STATE_DIR="$T/rt" SSH_BIN="$T/stub/tunnel-ssh" \
    REVERSE_TUNNEL_START_WAIT=1 "$@" >"$T/o" 2>&1
}
calls() { grep -c '^ssh -N' "$T/calls.log" 2>/dev/null; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; sed 's/^/    /' "$T/o"; fi; }

# --- 1. refusals ------------------------------------------------------------------------------
: >"$T/calls.log"
for bad in "REVERSE_TUNNEL_CMD=up" "TO_BOX=../x" "REVERSE_TUNNEL_PORT=22" "REVERSE_TUNNEL_PORT=70000" "DRY_RUN=2"; do
  check "1. refused: $bad" '! rt "$bad" && grep -q FATAL "$T/o"'
done
check "1. no ssh call on a refusal" '[[ $(calls) == 0 ]]'

# --- 2. dry run -------------------------------------------------------------------------------
rt
check "2. dry run by default: nothing recorded, no ssh" 'grep -q "DRY_RUN would" "$T/o" && [[ ! -e $T/rt/sat.conf && $(calls) == 0 ]]'

# --- 3. start ---------------------------------------------------------------------------------
rt DRY_RUN=0
check "3. start: OK started" 'grep -q "OK tunnel to sat started" "$T/o"'
check "3. one ssh -N -R 127.0.0.1:2222:127.0.0.1:22 satellite" '[[ $(calls) == 1 ]] && grep -q -- "-R 127.0.0.1:2222:127.0.0.1:22 satellite\$" "$T/calls.log"'
check "3. ExitOnForwardFailure + keepalive" 'grep -q "ExitOnForwardFailure=yes" "$T/calls.log" && grep -q "ServerAliveInterval=30" "$T/calls.log"'
check "3. its own connection, never a shared ControlMaster" 'grep -q "ControlMaster=no -o ControlPath=none" "$T/calls.log"'
PID1="$(cat "$T/rt/sat.pid" 2>/dev/null)"
check "3. the tunnel pid is alive" 'kill -0 "$PID1" 2>/dev/null'
rt REVERSE_TUNNEL_CMD=stop DRY_RUN=0
rt DRY_RUN=0 BOX_SSH_SAT=sat-alt
check "3. BOX_SSH_SAT wins over the alias" 'grep -q -- "-R 127.0.0.1:2222:127.0.0.1:22 sat-alt\$" "$T/calls.log" && grep -qx "dest=sat-alt" "$T/rt/sat.conf"'
PID1="$(cat "$T/rt/sat.pid")"

# --- 4. reconcile -----------------------------------------------------------------------------
n="$(calls)"
rt REVERSE_TUNNEL_CMD=reconcile DRY_RUN=0
check "4. reconcile keeps a live tunnel: no new ssh" 'grep -q "is up (pid $PID1)" "$T/o" && [[ $(calls) == "$n" ]]'
kill "$PID1"; sleep 0.3
rt REVERSE_TUNNEL_CMD=reconcile DRY_RUN=0
PID2="$(cat "$T/rt/sat.pid" 2>/dev/null)"
check "4. reconcile restarts a dead tunnel" 'grep -q started "$T/o" && [[ $(calls) == $((n + 1)) && "$PID2" != "$PID1" ]] && kill -0 "$PID2"'
rt REVERSE_TUNNEL_CMD=status
check "4. status: up" 'grep -q "reverse-tunnel: sat up (sat-alt -R 127.0.0.1:2222:127.0.0.1:22)" "$T/o"'

# --- 6. stop (before 5: 5 needs no live tunnel) -----------------------------------------------
rt REVERSE_TUNNEL_CMD=stop DRY_RUN=0; sleep 0.3
check "6. stop: tunnel and record gone" '! kill -0 "$PID2" 2>/dev/null && [[ ! -e $T/rt/sat.conf ]]'
rt REVERSE_TUNNEL_CMD=status
check "6. status: none recorded" 'grep -q "none recorded" "$T/o"'

# --- 5. a tunnel that dies at once ------------------------------------------------------------
check "5. exits at once = FATAL" '! rt DRY_RUN=0 FAKE_TUNNEL_DIE=1 FAKE_TUNNEL_DIE_MSG="Permission denied (publickey)." && grep -q "FATAL tunnel to sat exited at once: Permission denied" "$T/o"'
check "5. not a stale listener: no stuck stamp" '[[ ! -e $T/rt/sat.stuck ]]'
rt REVERSE_TUNNEL_CMD=stop DRY_RUN=0

# --- 7. grant ---------------------------------------------------------------------------------
grant() {
  SNIPPET=do_box_peer_ssh_grant in_orc SPOOL_ROOT="$T/spool" HOME="$T/home" PEER_SSH_ALLOW_WORKTREE=1 \
    FAKE_PEER_ENV="$T/peer.env" FAKE_STUB_DIR="$T/stub" FAKE_PEER_HOME="$T/peer" "$@" >"$T/o" 2>&1
}
AK="$T/home/.ssh/authorized_keys"
: >"$T/calls.log"
grant
check "7. grant dry run: no ssh, keys untouched" 'grep -q "DRY_RUN would" "$T/o" && [[ ! -s $T/calls.log ]] && ! grep -q spl-peer "$AK"'
grant DRY_RUN=0
check "7. grant: OK" 'grep -q "^OK .*may run the gate verbs" "$T/o"'
check "7. one forced-command line for sat" '[[ $(grep -c " spl-peer:sat\$" "$AK") == 1 ]] && grep -q "^from=\"127.0.0.1,::1\",restrict,command=\"bash $PROJ_ROOT/src/bash/scripts/peer-ssh-gate.sh sat\" ssh-ed25519 " "$AK"'
PUB="$(cut -d" " -f2 "$T/peer/.ssh/id_ed25519_spl_peer_hub1.pub" 2>/dev/null)"
check "7. the key is the peer's own" '[[ -n "$PUB" ]] && grep -qF " $PUB spl-peer:sat" "$AK"'
check "7. the other line kept" 'grep -q "OTHERKEY.* owner\$" "$AK"'
check "7. a backup written" 'ls "$T/home/.ssh/"authorized_keys.bak-spl-peer-* >/dev/null 2>&1'
check "7. peer Host hub1-tunnel block" 'grep -q "^Host hub1-tunnel\$" "$T/peer/.ssh/config" && grep -q "^  Port 2222\$" "$T/peer/.ssh/config"'
check "7. no private key in output" '! grep -q "PRIVATE KEY" "$T/o" "$T/calls.log"'
grant DRY_RUN=0
check "7. idempotent: still one line, one Host block" '[[ $(grep -c " spl-peer:sat\$" "$AK") == 1 && $(grep -c "^Host hub1-tunnel" "$T/peer/.ssh/config") == 1 ]]'
printf 'BOX_TAG=other\nAGENT_USER=%s\n' "$ME" >"$T/peer.env"
check "7. a peer answering as another box is refused" '! grant DRY_RUN=0 && grep -q "answers as box .other." "$T/o"'
check "7. the grant from a worktree is refused" '! grant DRY_RUN=0 PEER_SSH_ALLOW_WORKTREE=0 || ! git -C "$PROJ_ROOT" rev-parse --git-dir | grep -q worktrees'

# --- 8. the gate ------------------------------------------------------------------------------
GATE="$PROJ_ROOT/src/bash/scripts/peer-ssh-gate.sh"
gate() { env SPOOL_ROOT="$T/spool" SSH_ORIGINAL_COMMAND="$1" bash "$GATE" sat >"$T/o" 2>&1; }
check "8. ping -> pong <user>@hub1 from sat" 'gate ping && grep -qx "pong $ME@hub1 from sat" "$T/o"'
check "8. lease -> the lease line" 'gate lease && grep -qx "c-001 2026-10-14T00:00:00Z" "$T/o"'
for bad in "" "bash" "ping; id" "cat /etc/shadow" "lease && rm -rf /"; do
  gate "$bad"; rc=$?
  check "8. refused (exit 3): '$bad'" '[[ $rc == 3 ]] && grep -q refused "$T/o"'
done

# --- 8b. SPL-7751: state <id> and relay <id>, allow-listed, one line each -----------------------
# a fake seat: a parent shell (the heartbeat pid) whose child is a "node" running as an extension
# relay that listens on a free port (python3 named node through a symlink, so comm is node)
mkdir -p "$T/fake-bin" "$T/spool/c-715" "$T/spool/c-014"
ln -sf "$(command -v python3)" "$T/fake-bin/node"
bash -c '"$1" -c "import socket,time; s=socket.socket(); s.bind((\"127.0.0.1\",0)); s.listen(); open(\"$2\",\"w\").write(str(s.getsockname()[1])); time.sleep(120)" playwright-mcp --extension & wait' _ "$T/fake-bin/node" "$T/relay.port" &
SEAT=$!
for _ in $(seq 1 50); do [[ -s "$T/relay.port" ]] && break; sleep 0.1; done
RPORT="$(cat "$T/relay.port" 2>/dev/null)"
printf '{"pid": %s, "state": "working", "tool": "Bash", "progress_ts": "%s"}\n' "$SEAT" "$(date -u +%FT%TZ)" >"$T/spool/c-715/heartbeat.json"
printf '{"pid": %s, "state": "idle"}\n' "$SEAT" >"$T/spool/c-014/heartbeat.json"
gate8() { env SPOOL_ROOT="$T/spool" PEER_GATE_SS=ss SSH_ORIGINAL_COMMAND="$1" bash "$GATE" sat >"$T/o" 2>&1; }
gate8 "state c-715"; rc=$?
check "8b. no allow-list file: state of any id refused (exit 3)" '[[ $rc == 3 ]] && grep -q "id not allowed" "$T/o"'
printf '# seats sat may read\nc-715\n' >"$T/spool/dispatch/peer-gate.allow"
gate8 "state c-715"; rc=$?
check "8b. state of a listed seat: one line, alive, working, its tool" '[[ $rc == 0 && $(wc -l <"$T/o") == 1 ]] && grep -qE "^state c-715 alive=1 state=working tool=Bash since_output_s=[0-9]+$" "$T/o"'
gate8 "relay c-715"; rc=$?
check "8b. relay of a listed seat: its port, start, 0 connections" '[[ $rc == 0 && -n "$RPORT" ]] && grep -qE "^relay c-715 pid=[0-9]+ port=$RPORT started=20[0-9-]+T[0-9:]+Z connections=0$" "$T/o"'
python3 -c "import socket,sys,time; c=socket.create_connection(('127.0.0.1',int(sys.argv[1]))); time.sleep(5)" "$RPORT" &
CONN=$!; sleep 0.5
gate8 "relay c-715"
check "8b. relay counts an established connection" 'grep -qE "connections=1$" "$T/o"'
kill "$CONN" 2>/dev/null
check "8b. no output carries a URL or a token" '! grep -qiE "://|token" "$T/o"'
for bad in "state c-014" "relay c-014"; do
  gate8 "$bad"; rc=$?
  check "8b. refused (exit 3), not on the allow-list: '$bad'" '[[ $rc == 3 ]] && grep -q "id not allowed" "$T/o" && ! grep -q "^state\|^relay" "$T/o"'
done
for bad in "state" "relay " "state c-71" "state C-715" "relay ../c-715" "state c-715 x" "relay c-715;id" "state c-715 && id"; do
  gate8 "$bad"; rc=$?
  check "8b. refused (exit 3), bad form: '$bad'" '[[ $rc == 3 ]] && grep -q refused "$T/o"'
done
printf '{"pid": 999999999, "state": "idle"}\n' >"$T/spool/c-715/heartbeat.json"
gate8 "state c-715"
check "8b. a dead seat pid: alive=0" 'grep -q "^state c-715 alive=0 " "$T/o"'
gate8 "relay c-715"
check "8b. no relay under a dead seat: none" 'grep -qx "relay c-715 none" "$T/o"'
pkill -P "$SEAT" 2>/dev/null; kill "$SEAT" 2>/dev/null

# --- 9. cron ----------------------------------------------------------------------------------
M="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
check "9. manifest row reverse-tunnel every minute" 'grep -qE "^reverse-tunnel +\| \* \* \* \* \* +\| src/bash/scripts/reverse-tunnel-cron.sh +\| reverse-tunnel/cron.log" "$M"'
out="$(REVERSE_TUNNEL_ALLOW_WORKTREE=1 REVERSE_TUNNEL_STATE_DIR="$T/rt-empty" bash "$PROJ_ROOT/src/bash/scripts/reverse-tunnel-cron.sh" 2>&1)"; rc=$?
check "9. cron with nothing recorded: exit 0, silent" '[[ $rc == 0 && -z "$out" ]]'

# --- 10. control ------------------------------------------------------------------------------
: >"$T/calls.log"
rt DRY_RUN=0
check "10. CONTROL: a started tunnel is in the stub log" '[[ $(calls) == 1 ]]'
rt REVERSE_TUNNEL_CMD=stop DRY_RUN=0

# --- 11. stuck: the other box refuses the forward ------------------------------------------
printf 'dest=satellite\nport=2222\n' >"$T/rt/sat.conf"
: >"$T/calls.log"
rt REVERSE_TUNNEL_CMD=reconcile DRY_RUN=0 FAKE_TUNNEL_DIE=1; rc=$?
check "11. stuck: reconcile exit 0, one WARN STUCK naming the clear action" '[[ $rc == 0 && $(grep -c "WARN STUCK tunnel to sat" "$T/o") == 1 ]] && grep -q do_clear_reverse_tunnel_listener "$T/o" && ! grep -q FATAL "$T/o"'
check "11. stuck: the stamp says since, count=1, port" 'grep -q "^since=20" "$T/rt/sat.stuck" && grep -qx "count=1" "$T/rt/sat.stuck" && grep -qx "port=2222" "$T/rt/sat.stuck"'
rt REVERSE_TUNNEL_CMD=reconcile DRY_RUN=0 FAKE_TUNNEL_DIE=1
check "11. stuck again within N min: retried, but no second WARN" '[[ $(calls) == 2 ]] && ! grep -q WARN "$T/o" && grep -qx "count=2" "$T/rt/sat.stuck"'
rt REVERSE_TUNNEL_CMD=status
check "11. status: stuck since" 'grep -q "reverse-tunnel: sat stuck since 20.* (2 tries" "$T/o"'
sed -i 's/^reported=.*/reported=1/' "$T/rt/sat.stuck"
rt REVERSE_TUNNEL_CMD=reconcile DRY_RUN=0 FAKE_TUNNEL_DIE=1
check "11. after N min: reported again" 'grep -q "WARN STUCK .*(3 tries)" "$T/o"'
out="$(REVERSE_TUNNEL_ALLOW_WORKTREE=1 REVERSE_TUNNEL_STATE_DIR="$T/rt" REVERSE_TUNNEL_START_WAIT=1 SSH_BIN="$T/stub/tunnel-ssh" \
  STUB_LOG="$T/calls.log" FAKE_TUNNEL_DIE=1 bash "$PROJ_ROOT/src/bash/scripts/reverse-tunnel-cron.sh" 2>&1)"
check "11. a cron minute while stuck and reported: silent (no per-minute FATAL)" '[[ -z "$out" ]] || { echo "$out"; false; }'
rt REVERSE_TUNNEL_CMD=reconcile DRY_RUN=0
check "11. recovery: started, says it was stuck, stamp gone" 'grep -q "started (pid [0-9]*), recovered from stuck since" "$T/o" && [[ ! -e $T/rt/sat.stuck ]]'
rt REVERSE_TUNNEL_CMD=stop DRY_RUN=0

# --- 12. sshd keep-alive for the tunnel login ----------------------------------------------
mkdir -p "$T/sshd.d"
cat >"$T/stub/fake-sshd" <<'STUB'
#!/usr/bin/env bash
echo "sshd $*" >>"$STUB_LOG"
[[ "$1" == -t ]] && { [[ "${FAKE_SSHD_BAD:-0}" == 1 ]] && { echo "bad config"; exit 255; }; exit 0; }
[[ "$1" == -T ]] && sed -n 's/^  ClientAliveInterval /clientaliveinterval /p' "$SSHD_CONF_D"/*.conf
exit 0
STUB
chmod +x "$T/stub/fake-sshd"
ka() {
  SNIPPET=do_setup_tunnel_sshd_keepalive in_orc RT_SUDO="" SSHD_CONF_D="$T/sshd.d" SSHD_BIN="$T/stub/fake-sshd" \
    SSHD_RELOAD_CMD="$T/stub/fake-sshd reload" "$@" >"$T/o" 2>&1
}
KA="$T/sshd.d/65-spl-reverse-tunnel.conf"
check "12. refused: no TUNNEL_LOGIN_USER" '! ka DRY_RUN=0 && grep -q "FATAL TUNNEL_LOGIN_USER" "$T/o" && [[ ! -e $KA ]]'
check "12. refused: interval 0" '! ka DRY_RUN=0 TUNNEL_LOGIN_USER=tun TUNNEL_CLIENT_ALIVE_INTERVAL=0 && [[ ! -e $KA ]]'
: >"$T/calls.log"
ka TUNNEL_LOGIN_USER=tun
check "12. dry run: nothing written, no reload" 'grep -q "DRY_RUN would" "$T/o" && [[ ! -e $KA && ! -s $T/calls.log ]]'
ka TUNNEL_LOGIN_USER=tun DRY_RUN=0
check "12. Match User tun, ClientAlive 15 x 4, closed by Match all" 'grep -qx "Match User tun" "$KA" && grep -qx "  ClientAliveInterval 15" "$KA" && grep -qx "  ClientAliveCountMax 4" "$KA" && [[ $(tail -n1 "$KA") == "Match all" ]]'
check "12. sshd -t, then the reload, then sshd -T for that user" '[[ $(grep -c "^sshd -t" "$T/calls.log") == 1 ]] && grep -q "^sshd reload" "$T/calls.log" && grep -q "^sshd -T -C user=tun," "$T/calls.log" && grep -q "^OK .*installed" "$T/o"'
: >"$T/calls.log"
ka TUNNEL_LOGIN_USER=tun DRY_RUN=0
check "12. idempotent: unchanged, no reload" 'grep -q unchanged "$T/o" && ! grep -q reload "$T/calls.log"'
rm -f "$KA"
check "12. sshd -t refuses: FATAL, file removed again, no reload" '! ka TUNNEL_LOGIN_USER=tun DRY_RUN=0 FAKE_SSHD_BAD=1 && [[ ! -e $KA ]] && ! grep -q "^sshd reload" "$T/calls.log"'

# --- 13. clear the stale listener ----------------------------------------------------------
# ss: the holder (FAKE_HOLDER_PID) listens while alive; ps: says what it is;
# ssh <from>-tunnel ping: answers only with FAKE_PING_OK=1
cat >"$T/stub/ss" <<'STUB'
#!/usr/bin/env bash
echo "ss $*" >>"$STUB_LOG"
kill -0 "$FAKE_HOLDER_PID" 2>/dev/null &&
  printf 'LISTEN 0 128 127.0.0.1:2222 0.0.0.0:* users:(("sshd-session",pid=%s,fd=10))\n' "$FAKE_HOLDER_PID"
exit 0
STUB
cat >"$T/stub/ps" <<'STUB'
#!/usr/bin/env bash
echo "$FAKE_PS"
STUB
cat >"$T/stub/ping-ssh" <<'STUB'
#!/usr/bin/env bash
printf 'ssh %s\n' "$*" >>"$STUB_LOG"
[[ "${FAKE_PING_OK:-0}" == 1 ]] && { echo "pong x@hub1 from sat"; exit 0; }
echo "Connection timed out during banner exchange" >&2; exit 255
STUB
chmod +x "$T/stub/ss" "$T/stub/ps" "$T/stub/ping-ssh"
sleep 300 & HOLDER=$!
cl() {
  SNIPPET=do_clear_reverse_tunnel_listener in_orc RT_SUDO="" SSH_BIN="$T/stub/ping-ssh" REVERSE_TUNNEL_PING_GAP=0 \
    FAKE_HOLDER_PID="$HOLDER" TUNNEL_PING_AS="$ME" SATELLITE_ENV_FILE="$T/none" "$@" >"$T/o" 2>&1
}
check "13. refused: no REVERSE_TUNNEL_FROM_BOX / TUNNEL_LOGIN_USER" '! cl TUNNEL_LOGIN_USER=tun && ! cl REVERSE_TUNNEL_FROM_BOX=hub1 && kill -0 "$HOLDER"'
: >"$T/calls.log"
cl REVERSE_TUNNEL_FROM_BOX=hub1 TUNNEL_LOGIN_USER=tun FAKE_PS="tun sshd-session" FAKE_PING_OK=1 DRY_RUN=0
check "13. the tunnel answers: nothing killed" 'grep -q answers "$T/o" && kill -0 "$HOLDER" && grep -q "ssh .*hub1-tunnel ping" "$T/calls.log"'
check "13. another process holds the port: refused, not killed" '! cl REVERSE_TUNNEL_FROM_BOX=hub1 TUNNEL_LOGIN_USER=tun FAKE_PS="tun python3" DRY_RUN=0 && grep -q "not touched" "$T/o" && kill -0 "$HOLDER"'
check "13. an sshd-session of another user: refused, not killed" '! cl REVERSE_TUNNEL_FROM_BOX=hub1 TUNNEL_LOGIN_USER=tun FAKE_PS="root sshd-session" DRY_RUN=0 && kill -0 "$HOLDER"'
: >"$T/calls.log"
cl REVERSE_TUNNEL_FROM_BOX=hub1 TUNNEL_LOGIN_USER=tun FAKE_PS="tun sshd-session"
check "13. dry run: would kill that pid, nothing killed, pinged twice" 'grep -q "would: kill -TERM $HOLDER" "$T/o" && kill -0 "$HOLDER" && [[ $(grep -c "hub1-tunnel ping" "$T/calls.log") == 2 ]]'
cl REVERSE_TUNNEL_FROM_BOX=hub1 TUNNEL_LOGIN_USER=tun FAKE_PS="tun sshd-session" DRY_RUN=0
check "13. stale and not answering: that ONE pid killed, port free" 'grep -q "^OK freed 127.0.0.1:2222 (stale sshd-session $HOLDER" "$T/o" && ! kill -0 "$HOLDER" 2>/dev/null'
cl REVERSE_TUNNEL_FROM_BOX=hub1 TUNNEL_LOGIN_USER=tun FAKE_PS="tun sshd-session" DRY_RUN=0
check "13. nothing listening: nothing to clear" 'grep -q "nothing listens" "$T/o"'
kill "$HOLDER" 2>/dev/null

# --- 14. no tree for spl_run_paths, no REVERSE_TUNNEL_STATE_DIR (r71-01) -----------------------
out="$(env -u REVERSE_TUNNEL_STATE_DIR -u APP_PATH -u PROJ_PATH -u SPL_VAR_APP_DIR SPL_RUN_PATHS_TOP= ORC="$PROJ_ROOT" REVERSE_TUNNEL_CMD=status bash -c '
  do_log() { echo "$*"; }
  source "$ORC/src/bash/run/setup-reverse-tunnel.func.sh"
  do_setup_reverse_tunnel; echo "rc=$?"' 2>&1)"
printf '%s\n' "$out" >"$T/o"
check "14. no tree, no state dir: rc 1, its own FATAL line" 'grep -qx "FATAL cannot derive the reverse tunnel state dir (no tree for spl_run_paths): set REVERSE_TUNNEL_STATE_DIR" "$T/o" && grep -qx "rc=1" "$T/o"'

[[ $fails -eq 0 ]] && echo "reverse-tunnel: ALL PASS" || echo "reverse-tunnel: $fails FAIL"
exit "$fails"
