#!/usr/bin/env bash
# test-profiles-relaunch.sh — scripts/profiles-relaunch.sh (do_spl_browser_
# profiles_relaunch, SPL-9074) starts every registered profile once, on its
# port, with a pinned --password-store, and never opens a keyring-sealed
# profile while the login keyring is locked (that start deletes its cookies).
#
# No browser and no real port: a stub Chromium records its args and env,
# takes the profile's SingletonLock and writes its LISTEN line into a fixture
# /proc/net table (MCP_BOT_CDP_PROC_NET); a stub gdbus answers the keyring's
# Locked property from a file. The stubs are stopped by their own pids.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_HERE/../../../tests/wait-event.inc.sh"
t_sandbox
RL="$T_SCRIPTS/profiles-relaunch.sh"
export T_LOG="$T_TMP/launch.log" MCP_BOT_CDP_PROC_NET="$T_TMP/net"
export XDG_RUNTIME_DIR="$T_TMP/xdg" MCP_BOT_GDBUS="$T_TMP/gdbus" MCP_BOT_PROFILES="$T_TMP/profiles.tsv"
mkdir -p "$MCP_BOT_CDP_PROC_NET" "$XDG_RUNTIME_DIR"
HDR='  sl  local_address rem_address   st tx_queue rx_queue tr tm->when retrnsmt   uid  timeout inode'
echo "$HDR" > "$MCP_BOT_CDP_PROC_NET/tcp"; echo "$HDR" > "$MCP_BOT_CDP_PROC_NET/tcp6"
unset MCP_BOT_OWNER_BROWSER PROFILES_ONLY PROFILES_RESTART

cat > "$MCP_BOT_CHROMIUM_BIN" <<'EOF'
#!/bin/bash
dir="" port=""
for a in "$@"; do
  case "$a" in --user-data-dir=*) dir="${a#*=}" ;; --remote-debugging-port=*) port="${a#*=}" ;; esac
done
{ echo "ARGS $*"; env | grep -E '^(DBUS_SESSION_BUS_ADDRESS|WAYLAND_DISPLAY|XDG_CURRENT_DESKTOP)=' | sed 's/^/ENV /'; } >> "$T_LOG"
mkdir -p "$dir"; ln -sfn "host-$$" "$dir/SingletonLock"
printf '   0: 0100007F:%04X 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000 0 0 1\n' "$port" >> "$MCP_BOT_CDP_PROC_NET/tcp"
_gone() {  # the kernel drops a listener when its process ends; the fixture table does too
  grep -v "0100007F:$(printf '%04X' "$port") " "$MCP_BOT_CDP_PROC_NET/tcp" > "$MCP_BOT_CDP_PROC_NET/tcp.$$"
  mv "$MCP_BOT_CDP_PROC_NET/tcp.$$" "$MCP_BOT_CDP_PROC_NET/tcp"; exit 0
}
trap _gone TERM
while :; do sleep 1 & wait $!; done
EOF
printf '#!/bin/sh\ncat "%s/locked"\n' "$T_TMP" > "$MCP_BOT_GDBUS"; chmod +x "$MCP_BOT_GDBUS"
echo '(<true>,)' > "$T_TMP/locked"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/bus"

# _cookies PROFILE PREFIX... -> a fixture cookie store with one row per prefix
_cookies() {
  local p="$MCP_BOT_HOME/$1"; shift
  mkdir -p "$p/Default"
  python3 - "$p/Default/Cookies" "$@" <<'EOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("CREATE TABLE cookies (encrypted_value BLOB)")
c.executemany("INSERT INTO cookies VALUES (?)", [(p.encode() + b"xx",) for p in sys.argv[2:]]); c.commit()
EOF
}
_stub_pids() { local l; for l in "$MCP_BOT_HOME"/*/SingletonLock; do l=$(readlink "$l" 2>/dev/null) && echo "${l##*-}"; done; }
_stop_stubs() { local p; for p in $(_stub_pids); do kill "$p" 2>/dev/null; wait_event 5 pid_gone "$p"; done; }
trap '_stop_stubs; t_cleanup' EXIT
run() { env "$@" bash "$RL" 2>/dev/null; }

# ── registry and dry run ───────────────────────────────────────────────────
out=$(run DRY_RUN=0); rc=$?
eq "no registry: rc 0" 0 "$rc"; has "no registry: says so" "NONE" "$out"
printf '# name port mode store url\n\ncr-mail-c-001 9361 headless auto https://mail.example.com/#inbox\n' > "$MCP_BOT_PROFILES"
out=$(run); rc=$?
eq "dry run: rc 0" 0 "$rc"; has "dry run: plans the start" "PLAN   cr-mail-c-001: would start port=9361 store=basic headless=1" "$out"
check "dry run: no browser started" test ! -s "$T_LOG"

# ── start, then idempotent ─────────────────────────────────────────────────
out=$(run DRY_RUN=0); rc=$?
eq "start: rc 0" 0 "$rc"; has "start: START line" "START  cr-mail-c-001 port=9361" "$out"
args=$(grep '^ARGS' "$T_LOG")
has "start: store pinned basic" "--password-store=basic" "$args"
has "start: headless" "--headless=new" "$args"
has "start: CDP on 127.0.0.1 only" "--remote-debugging-address=127.0.0.1" "$args"
has "start: the url (with its #) passed" "https://mail.example.com/#inbox" "$args"
check "start: no session bus or desktop in its env" bash -c "! grep -q '^ENV ' '$T_LOG'"
out=$(run DRY_RUN=0); rc=$?
eq "again: rc 0" 0 "$rc"; has "again: UP, not started twice" "UP     cr-mail-c-001 port=9361" "$out"
eq "again: one launch only" 1 "$(grep -c '^ARGS' "$T_LOG")"

# ── a keyring-sealed profile waits for the unlocked keyring ────────────────
_cookies cr-gmail-c-002 v10 v11
printf 'cr-gmail-c-002 9362 headless\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "locked keyring: rc 4 (waiting)" 4 "$rc"; has "locked keyring: WAIT" "WAIT   cr-gmail-c-002" "$out"
eq "locked keyring: not started" 1 "$(grep -c '^ARGS' "$T_LOG")"
run DRY_RUN=0 PROFILES_WAIT_SEC=30 PROFILES_POLL_SEC=1 > "$T_TMP/wait.out" & wpid=$!
wait_event 10 grep -q '^WAIT' "$T_TMP/wait.out"
echo '(<false>,)' > "$T_TMP/locked"
wait_event 30 pid_gone "$wpid"; wait "$wpid"; rc=$?
eq "unlocked during the wait: rc 0" 0 "$rc"
has "unlocked during the wait: START" "START  cr-gmail-c-002 port=9362 pid=" "$(cat "$T_TMP/wait.out")"
args=$(grep '^ARGS' "$T_LOG" | tail -1)
has "keyring profile: store pinned gnome-libsecret" "--password-store=gnome-libsecret" "$args"
has "keyring profile: gets the session bus" "ENV DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus" "$(cat "$T_LOG")"

# ── refusals ───────────────────────────────────────────────────────────────
_cookies cr-v11-c-003 v11
printf 'cr-v11-c-003 9363 headless basic\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "basic on a v11 profile: rc 1" 1 "$rc"; has "basic on a v11 profile: refused" "would delete them" "$out"
printf '   0: 0100007F:%04X 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000 0 0 1\n' 9364 >> "$MCP_BOT_CDP_PROC_NET/tcp"
printf 'cr-port-c-004 9364 headless\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "port held by another: rc 1" 1 "$rc"; has "port held by another: refused" "REFUSE cr-port-c-004: port 9364 is held" "$out"
printf 'cr-bad 93x headless\n' > "$MCP_BOT_PROFILES"
out=$(run); rc=$?
eq "bad row: rc 1" 1 "$rc"; has "bad row: names its line" "line 1" "$out"
out=$(run PROFILES_RESTART=1); rc=$?
eq "restart without PROFILES_ONLY: rc 2" 2 "$rc"

# ── visible needs the owner's switch (SPL-8422) ────────────────────────────
printf 'cr-own-c-005 9365 visible\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "visible without the switch: rc 0" 0 "$rc"
has "visible without the switch: headless" "--headless=new" "$(grep '^ARGS' "$T_LOG" | tail -1)"
python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/wayland-0"
out=$(run DRY_RUN=0 MCP_BOT_OWNER_BROWSER=1 PROFILES_ONLY=cr-own-c-005 PROFILES_RESTART=1); rc=$?
eq "owner restart with a window: rc 0" 0 "$rc"
has "owner restart: stops the headless one" "STOP   cr-own-c-005" "$out"
args=$(grep '^ARGS' "$T_LOG" | tail -1)
has "owner restart: a window" "--ozone-platform=wayland" "$args"
check "owner restart: not headless" bash -c "! grep -q -- '--headless' <<< '$args'"

# ── cookie-store.py ────────────────────────────────────────────────────────
_cookies cr-v10-c-006 v10 v10
mkdir -p "$MCP_BOT_HOME/cr-new-c-007"
eq "cookie-store: v10 only = basic" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-v10-c-006")"
eq "cookie-store: any v11 = libsecret" libsecret "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-gmail-c-002")"
eq "cookie-store: no store = empty" empty "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-new-c-007")"

t_done
