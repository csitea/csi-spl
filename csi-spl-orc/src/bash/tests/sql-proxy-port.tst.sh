#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_sql_proxy_start never reports "up" through ANOTHER run's proxy.
#   1. RACE: the port is free at the check, then a decoy listener takes it and
#      our proxy dies on bind -> rc != 0 and a FATAL, never "proxy up" (the
#      2026-10-04 defect: the wait saw the other run's listener, and psql met
#      the other env's instance: password authentication failed). Binary path
#      and docker path.
#   2. SPL_PROXY_PORT unset -> a free port that is not the fixed 55499, and
#      the proxy is started on exactly that port.
#   3. an explicit SPL_PROXY_PORT already in use -> the existing FATAL, and no
#      proxy is started, no retry.
#   4. SPL-8978: a port the function picked itself is not taken over by the next
#      start in that shell or a subshell of it: nested (the first proxy still
#      up, as in do_spl_tenant_create -> spl_th_mark_one) and start, stop, start
#      with the old proxy still holding its port. Binary and docker path.
#   5. a picked port that is taken (before the start, or on bind) is retried on
#      another one, at most 3 tries; three taken in a row = FATAL. A proxy that
#      dies for another reason is not retried.
#   6. a caller-set port is used as given on both starts, and never retried.
# No GCP, no docker, no network beyond 127.0.0.1: gcloud, cloud-sql-proxy and
# docker are stubs. The provider is pinned to gcp: under ./run (APP_PATH set) it
# is else read from the cnf with yq, which the docker cases' short PATH lacks.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
trap 'for p in "$T"/*.pid; do [[ -f "$p" ]] && kill "$(cat "$p")" 2>/dev/null; done; rm -rf "$T"' EXIT

# listen.py <port> <pidfile>: a bare TCP listener on 127.0.0.1:<port> for 60 s
cat >"$T/listen.py" <<'PY'
import os, socket, sys, time
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen()
open(sys.argv[2], "w").write(str(os.getpid()))
time.sleep(60)
PY
free_port() { python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'; }
# wait_listen <pidfile> <port>: the stubs start the decoy asynchronously, so
# wait until it wrote its pidfile AND accepts on <port>; 0 within 5 s, else 1.
wait_listen() {
  for _ in $(seq 1 100); do
    [[ -f "$1" ]] && (exec 3<>"/dev/tcp/127.0.0.1/$2") 2>/dev/null && return 0
    sleep 0.05
  done
  return 1
}

# Stubs. cloud-sql-proxy records its argv; FAKE_PROXY=race starts a decoy on
# --port a moment later (another run winning the port) and dies like a failed
# bind, FAKE_PROXY=listen is a healthy proxy listening on --port. docker run
# does the same race and inspect says the container is not running.
mkdir -p "$T/stub" "$T/dstub" "$T/state"
cat >"$T/stub/cloud-sql-proxy" <<'SH'
#!/usr/bin/env bash
echo "cloud-sql-proxy $*" >>"$STUB_LOG"
while [[ $# -gt 0 ]]; do [[ "$1" == --port ]] && port="$2"; shift; done
case "$FAKE_PROXY" in
  race) (sleep 0.3; exec python3 "$T/listen.py" "$port" "$T/decoy.pid") >/dev/null 2>&1 &
        echo "bind: address already in use"; exit 1 ;;
  listen) exec python3 "$T/listen.py" "$port" "$T/proxy.pid" ;;
esac
SH
cat >"$T/dstub/docker" <<'SH'
#!/usr/bin/env bash
echo "docker $*" >>"$STUB_LOG"
case "$1" in
  run) port=""; while [[ $# -gt 0 ]]; do [[ "$1" == --port ]] && port="$2"; shift; done
       (sleep 0.3; exec python3 "$T/listen.py" "$port" "$T/decoy.pid") >/dev/null 2>&1 &
       echo cafe; exit 0 ;;
  inspect) echo false; exit 0 ;;
  *) exit 1 ;;
esac
SH
printf '#!/bin/sh\necho "gcloud $*" >>"$STUB_LOG"\necho tok\n' >"$T/stub/gcloud"
cp "$T/stub/gcloud" "$T/dstub/gcloud"
chmod +x "$T/stub/"* "$T/dstub/"*

# start [VAR=value]... - spl-cloud-cnf sourced in a fresh bash, then
# spl_sql_proxy_start; prints its log and "RC=<rc> PORT=<port>".
start() {
  env T="$T" STUB_LOG="$T/calls.log" SPL_STATE_DIR="$T/state" PATH="$T/stub:$PATH" \
    GCP_ACCOUNT=sa@example.com SPL_SQL_CONN=p:r:i SPL_ORG_APP=csi-spl ENV=dev SPL_SQL_PROXY_IMAGE=img \
    SPOOL_CLOUD_PROVIDER=gcp "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh"
    spl_sql_proxy_start; rc=$?
    echo "RC=$rc PORT=$SPL_PROXY_PORT"
    spl_sql_proxy_stop'
}
export PROJ_ROOT
reset() { for p in "$T"/*.pid; do [[ -f "$p" ]] && { kill "$(cat "$p")" 2>/dev/null; rm -f "$p"; }; done; : >"$T/calls.log"; sleep 0.2; }

# --- 1. race: our proxy died, someone else listens -> refused ---------------
reset; port=$(free_port)
out=$(start FAKE_PROXY=race SPL_PROXY_PORT="$port" 2>&1)
wait_listen "$T/decoy.pid" "$port" && pass "control: the decoy took 127.0.0.1:$port after the free check" || fail "control: no decoy listened on $port"
if grep -q "RC=0" <<<"$out" || grep -q "proxy up" <<<"$out"; then
  fail "race (binary): reported up through another run's listener: $(tr '\n' ' ' <<<"$out")"
else
  grep -q FATAL <<<"$out" && pass "race (binary): our proxy died -> FATAL, rc != 0" || fail "race (binary): no FATAL: $out"
fi
grep -q "address already in use" <<<"$out" && pass "race (binary): the FATAL carries the proxy log tail" || fail "race (binary): no proxy log tail in: $(tr '\n' ' ' <<<"$out")"

# the docker path: PATH without the host's cloud-sql-proxy, so docker runs it
reset; port=$(free_port)
out=$(start SPL_PROXY_PORT="$port" PATH="$T/dstub:/usr/bin:/bin" 2>&1)
grep -q "^docker run" "$T/calls.log" && pass "control: the docker path ran" || fail "control: docker path not taken: $(cat "$T/calls.log")"
if grep -q "RC=0" <<<"$out" || grep -q "proxy up" <<<"$out"; then
  fail "race (docker): reported up through another run's listener: $(tr '\n' ' ' <<<"$out")"
else
  grep -q FATAL <<<"$out" && pass "race (docker): our container is not running -> FATAL, rc != 0" || fail "race (docker): no FATAL: $out"
fi

# --- 2. unset port -> a free port, not 55499 ---------------------------------
# 55499 lies in the kernel's ephemeral range, so a free-port pick could return
# it by chance (wf 10 run 39710971456). Held here, only a fixed 55499 gets it.
reset
python3 "$T/listen.py" 55499 "$T/hold.pid" &
if wait_listen "$T/hold.pid" 55499 || (exec 3<>/dev/tcp/127.0.0.1/55499) 2>/dev/null; then pass "control: 127.0.0.1:55499 is held, so no free-port pick returns it"
else fail "control: nothing listens on 55499"; fi
out=$(start FAKE_PROXY=listen 2>&1)
got=$(sed -n 's/^RC=0 PORT=\([0-9]*\)$/\1/p' <<<"$out")
if [[ -n "$got" && "$got" != 55499 ]]; then pass "unset SPL_PROXY_PORT: up on free port $got, not 55499"
else fail "unset SPL_PROXY_PORT: $(tr '\n' ' ' <<<"$out")"; fi
grep -q -- "--port $got " "$T/calls.log" && pass "the proxy was started on that port" || fail "proxy argv: $(cat "$T/calls.log")"

# --- 3. explicit port in use -> the existing FATAL ---------------------------
reset; port=$(free_port)
python3 "$T/listen.py" "$port" "$T/busy.pid" & for _ in $(seq 1 50); do [[ -f "$T/busy.pid" ]] && break; sleep 0.1; done
out=$(start FAKE_PROXY=listen SPL_PROXY_PORT="$port" 2>&1)
grep -q "FATAL 127.0.0.1:$port is already in use" <<<"$out" && grep -q "RC=1" <<<"$out" \
  && pass "explicit SPL_PROXY_PORT in use: the existing FATAL" || fail "explicit port in use: $(tr '\n' ' ' <<<"$out")"
grep -q cloud-sql-proxy "$T/calls.log" && fail "explicit port in use: a proxy was started anyway" || pass "explicit port in use: no proxy started"

# --- 4..6. two starts in one shell, and retries (SPL-8978) --------------------
# hold <port> <pidfile>: another listener on <port>, up when this returns
hold() { python3 "$T/listen.py" "$1" "$2" & wait_listen "$2" "$1" || fail "control: nothing listens on $1"; }
flat() { tr '\n' ' ' <<<"$1"; }
mkdir -p "$T/lstub" "$T/d2stub"
cp "$T/stub/gcloud" "$T/lstub/"; cp "$T/stub/gcloud" "$T/d2stub/"
# a proxy that binds --port and lets go of it only on SIGKILL (slow to stop);
# a taken port: the bind error and exit 1. FAKE_PROXY=badauth dies otherwise.
cat >"$T/lstub/cloud-sql-proxy" <<'SH'
#!/usr/bin/env bash
echo "cloud-sql-proxy $*" >>"$STUB_LOG"
while [[ $# -gt 0 ]]; do [[ "$1" == --port ]] && port="$2"; shift; done
[[ "${FAKE_PROXY:-}" == badauth ]] && { echo "invalid token"; exit 1; }
exec python3 -c 'import signal, sys
signal.signal(signal.SIGTERM, signal.SIG_IGN)
sys.argv = sys.argv[1:]
try: exec(open(sys.argv[0]).read())
except OSError as e: sys.exit("bind: " + e.strerror.lower())' "$T/listen.py" "$port" "$T/lp-$port.pid"
SH
# docker: run refuses a name in use, inspect = the container's process is alive;
# stop leaves it running, so the port and the name stay taken.
cat >"$T/d2stub/docker" <<'SH'
#!/usr/bin/env bash
echo "docker $*" >>"$STUB_LOG"
case "$1" in
  run) while [[ $# -gt 0 ]]; do case "$1" in --port) port="$2" ;; --name) name="$2" ;; esac; shift; done
       mkdir "$T/con-$name" 2>/dev/null || { echo "name $name in use" >&2; exit 125; }
       python3 "$T/listen.py" "$port" "$T/lp-$port.pid" >/dev/null 2>&1 & echo $! >"$T/con-$name/id" ;;
  inspect) kill -0 "$(cat "$T/con-${!#}/id")" 2>/dev/null && echo true || echo false ;;
esac
SH
chmod +x "$T/lstub/cloud-sql-proxy" "$T/d2stub/docker"
# shell <script> [VAR=value]...: <script> in one bash with the lib sourced. ports
# in $PICKS (a file, one per line) are what spl_free_port gives, in order.
shell() {
  local script="$1"; shift
  env -u SPL_PROXY_PORT T="$T" STUB_LOG="$T/calls.log" SPL_STATE_DIR="$T/state" PATH="$T/lstub:$PATH" \
    GCP_ACCOUNT=sa@example.com SPL_SQL_CONN=p:r:i SPL_ORG_APP=csi-spl ENV=dev SPL_SQL_PROXY_IMAGE=img \
    SPOOL_CLOUD_PROVIDER=gcp "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh"
    [[ -z "${PICKS:-}" ]] || spl_free_port() { sed -n 1p "$PICKS"; sed -i 1d "$PICKS"; }
    go() { spl_sql_proxy_start; echo "$1=$? PORT=$SPL_PROXY_PORT"; }
    '"$script"
}
rc_of() { sed -n "s/^$1=\([0-9]*\) PORT=.*/\1/p" <<<"$2"; }
port_of() { sed -n "s/^$1=[0-9]* PORT=//p" <<<"$2"; }
kreset() { for p in "$T"/lp-*.pid; do [[ -f "$p" ]] && kill -9 "$(cat "$p")" 2>/dev/null; done; rm -rf "$T"/lp-*.pid "$T"/con-*; reset; }
starts() { grep -cE '^(cloud-sql-proxy|docker run)' "$T/calls.log"; }
trap 'kreset; rm -rf "$T"' EXIT

NESTED='go A; out=$(go B; spl_sql_proxy_stop); echo "$out"; spl_sql_proxy_alive && echo OUTER_ALIVE; spl_sql_proxy_stop'
SEQ='go A; spl_sql_proxy_stop; (exec 3<>"/dev/tcp/127.0.0.1/$SPL_PROXY_PORT") 2>/dev/null && echo STILL_HELD; go B; spl_sql_proxy_stop'
for path in binary docker; do
  [[ $path == binary ]] && P="$T/lstub:$PATH" || P="$T/d2stub:/usr/bin:/bin"
  for how in nested seq; do
    kreset
    [[ $how == nested ]] && { script="$NESTED"; ctl=OUTER_ALIVE; } || { script="$SEQ"; ctl=STILL_HELD; }
    out=$(shell "$script" PATH="$P" 2>&1)
    grep -q "$ctl" <<<"$out" && pass "control ($path, $how): the first proxy still holds its port" || fail "control ($path, $how): no $ctl: $(flat "$out")"
    if [[ "$(rc_of A "$out")$(rc_of B "$out")" == 00 && "$(port_of A "$out")" != "$(port_of B "$out")" ]]; then
      pass "second start ($path, $how): up on another port"
    else fail "second start ($path, $how): $(flat "$out")"; fi
  done

  # the picked port is taken: before the start, then (docker and binary) all 3
  kreset; b1=$(free_port); hold "$b1" "$T/b1.pid"; b2=$(free_port); hold "$b2" "$T/b2.pid"; b3=$(free_port); hold "$b3" "$T/b3.pid"
  ok=$(free_port)
  printf '%s\n' "$b1" "$ok" >"$T/picks"
  out=$(shell 'go A; spl_sql_proxy_stop' PATH="$P" PICKS="$T/picks" 2>&1)
  [[ "$(rc_of A "$out")" == 0 && "$(port_of A "$out")" == "$ok" && $(grep -c '^INFO.*taken' <<<"$out") == 1 ]] && ! grep -q FATAL <<<"$out" \
    && pass "picked port taken ($path): one INFO, up on the next pick" || fail "picked port taken ($path): $(flat "$out")"
  kreset; hold "$b1" "$T/b1.pid"; hold "$b2" "$T/b2.pid"; hold "$b3" "$T/b3.pid"
  printf '%s\n' "$b1" "$b2" "$b3" "$ok" >"$T/picks"
  out=$(shell 'go A' PATH="$P" PICKS="$T/picks" 2>&1)
  [[ "$(rc_of A "$out")" == 1 && $(grep -c '^INFO.*taken' <<<"$out") == 2 && $(grep -c FATAL <<<"$out") == 1 && "$(cat "$T/picks")" == "$ok" ]] \
    && pass "three taken ports ($path): FATAL after 3 tries" || fail "three taken ports ($path): $(flat "$out")"

  # lost on bind: free at the check, taken when the proxy binds (gcloud, called
  # between the two, starts the other listener once)
  kreset; ok=$(free_port); printf '%s\n' "$b1" "$ok" >"$T/picks"; rm -rf "$T/gstub"; mkdir "$T/gstub"
  printf '#!/bin/bash\n[[ -f "$T/b1.pid" ]] || { python3 "$T/listen.py" %s "$T/b1.pid" >/dev/null 2>&1 & for _ in {1..100}; do [[ -f "$T/b1.pid" ]] && break; sleep 0.05; done; }\necho tok\n' "$b1" >"$T/gstub/gcloud"
  chmod +x "$T/gstub/gcloud"
  out=$(shell 'go A; spl_sql_proxy_stop' PATH="$T/gstub:$P" PICKS="$T/picks" 2>&1)
  [[ "$(rc_of A "$out")" == 0 && "$(port_of A "$out")" == "$ok" && "$(starts)" == 2 ]] \
    && pass "port lost on bind ($path): a second proxy is up on the next pick" || fail "port lost on bind ($path): starts=$(starts) $(flat "$out")"
done

kreset
out=$(shell 'go A' FAKE_PROXY=badauth 2>&1)
[[ "$(rc_of A "$out")" == 1 && "$(starts)" == 1 ]] && grep -q "invalid token" <<<"$out" \
  && pass "a proxy that dies for another reason: FATAL with its log, no retry" || fail "badauth: starts=$(starts) $(flat "$out")"

# caller-set, in the environment and in the shell (spl-desk-welcome): kept over
# two starts, and a taken one fails at once
kreset; port=$(free_port)
out=$(shell 'go A; kill -9 $_SPL_PROXY_PID; wait $_SPL_PROXY_PID 2>/dev/null; go B; spl_sql_proxy_stop; go C' SPL_PROXY_PORT="$port" 2>&1)
[[ "$(rc_of A "$out")$(rc_of B "$out")$(rc_of C "$out")" == 001 && "$(port_of A "$out") $(port_of B "$out") $(port_of C "$out")" == "$port $port $port" && "$(starts)" == 2 ]] \
  && pass "caller-set port: the same on each start; taken on the third = FATAL, no retry" || fail "caller-set port: $(flat "$out")"
kreset; hold "$port" "$T/busy.pid"
out=$(shell 'go A; spl_sql_proxy_stop; SPL_PROXY_PORT='"$port"'; go B' 2>&1)
[[ "$(rc_of A "$out")$(rc_of B "$out")" == 01 && "$(port_of B "$out")" == "$port" ]] && grep -q "FATAL 127.0.0.1:$port is already in use" <<<"$out" && ! grep -q '^INFO.*taken' <<<"$out" \
  && pass "a port set in the shell after a pick is the caller's: taken = FATAL, no retry" || fail "set after a pick: $(flat "$out")"

kreset
[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAIL"; exit 1; }
