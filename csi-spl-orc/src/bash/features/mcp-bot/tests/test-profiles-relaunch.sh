#!/usr/bin/env bash
# test-profiles-relaunch.sh — scripts/profiles-relaunch.sh (do_spl_browser_
# profiles_relaunch, SPL-9074) starts every registered profile once, on its
# port, always with --password-store=basic and no session bus (the owner's
# choice: no keyring, msgs ae09d7c9 and 600288e5); a profile still holding
# keyring-sealed (v11) cookies is re-sealed first, after its browser stopped.
# Also scripts/profile-to-basic.py (the re-seal, a real AES round trip on a
# fixture), scripts/profiles-to-basic.sh (the one-shot) and
# src/bash/scripts/browser-profiles-boot-cron.sh (the @reboot row).
#
# No browser and no real port: a stub Chromium records its args and env,
# takes the profile's SingletonLock and writes its LISTEN line into a fixture
# /proc/net table (MCP_BOT_CDP_PROC_NET); a stub re-seal (MCP_BOT_TO_BASIC)
# answers the rc from a file and records whether the browser still ran. The
# stubs are stopped by their own pids.
set -uo pipefail
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_HERE/../../../tests/wait-event.inc.sh"
t_sandbox
RL="$T_SCRIPTS/profiles-relaunch.sh"
export T_LOG="$T_TMP/launch.log" MCP_BOT_CDP_PROC_NET="$T_TMP/net"
export XDG_RUNTIME_DIR="$T_TMP/xdg" MCP_BOT_PROFILES="$T_TMP/profiles.tsv"
export MCP_BOT_TO_BASIC="$T_TMP/to-basic" T_SCRIPTS
# a desktop env in the caller, so the env scrub of a start is really tested
export DBUS_SESSION_BUS_ADDRESS="unix:path=$T_TMP/caller-bus" XDG_CURRENT_DESKTOP=GNOME WAYLAND_DISPLAY=wayland-9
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
  # a profile marked .v11-on-exit gets one keyring-sealed row as the browser
  # closes (a cookie written at shutdown); the mark is used up
  if [ -e "$dir/.v11-on-exit" ]; then
    python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("CREATE TABLE IF NOT EXISTS cookies (host_key TEXT, encrypted_value BLOB)"); c.execute("INSERT INTO cookies VALUES (\"h\", CAST(\"v11xx\" AS BLOB))"); c.commit()' "$dir/Default/Cookies"
    rm -f "$dir/.v11-on-exit"
  fi
  grep -v "0100007F:$(printf '%04X' "$port") " "$MCP_BOT_CDP_PROC_NET/tcp" > "$MCP_BOT_CDP_PROC_NET/tcp.$$"
  mv "$MCP_BOT_CDP_PROC_NET/tcp.$$" "$MCP_BOT_CDP_PROC_NET/tcp"; exit 0
}
trap _gone TERM
while :; do sleep 1 & wait $!; done
EOF
# the stub re-seal: rc from a file; on rc 0 the fixture's v11 rows become v10
cat > "$MCP_BOT_TO_BASIC" <<'EOF'
#!/bin/bash
dir="$1"; rc=$(cat "${T_LOG%/*}/mig.rc" 2>/dev/null || echo 0)
[ "${2:-}" = --apply ] || { echo "hosts=1 store=$(python3 "$T_SCRIPTS/cookie-store.py" "$dir")"; exit 0; }
runs=0; l=$(readlink "$dir/SingletonLock" 2>/dev/null) && kill -0 "${l##*-}" 2>/dev/null && runs=1
echo "MIG ${dir##*/} running=$runs bus=${DBUS_SESSION_BUS_ADDRESS:-none}" >> "$T_LOG"
[ "$rc" = 0 ] && python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE cookies SET encrypted_value = CAST(\"v10xx\" AS BLOB)"); c.commit()' "$dir/Default/Cookies"
echo "hosts=1 basic_hosts=1 v10=1 v11=0 migrated=1 failed=0 store=basic"
exit "$rc"
EOF
chmod +x "$MCP_BOT_TO_BASIC"

# _cookies PROFILE PREFIX... -> a fixture cookie store with one row per prefix
_cookies() {
  local p="$MCP_BOT_HOME/$1"; shift
  mkdir -p "$p/Default"
  python3 - "$p/Default/Cookies" "$@" <<'EOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); c.execute("CREATE TABLE cookies (host_key TEXT, encrypted_value BLOB)")
c.executemany("INSERT INTO cookies VALUES ('h', ?)", [(p.encode() + b"xx",) for p in sys.argv[2:]]); c.commit()
EOF
}
_stub_pids() { local l; for l in "$MCP_BOT_HOME"/*/SingletonLock; do l=$(readlink "$l" 2>/dev/null) && echo "${l##*-}"; done; }
_stop_stubs() { local p; for p in $(_stub_pids); do kill "$p" 2>/dev/null; wait_event 5 pid_gone "$p"; done; }
trap '_stop_stubs; t_cleanup' EXIT
run() { env "$@" bash "$RL" 2>/dev/null; }
launches() { grep -c '^ARGS' "$T_LOG"; }

# ── registry and dry run ───────────────────────────────────────────────────
out=$(run DRY_RUN=0); rc=$?
eq "no registry: rc 0" 0 "$rc"; has "no registry: says so" "NONE" "$out"
printf '# name port mode store url\n\ncr-mail-c-001 9361 headless auto https://mail.example.com/#inbox\n' > "$MCP_BOT_PROFILES"
out=$(run); rc=$?
eq "dry run: rc 0" 0 "$rc"; has "dry run: plans the start" "PLAN    cr-mail-c-001: would start port=9361 store=basic headless=1" "$out"
check "dry run: no browser started" test ! -s "$T_LOG"

# ── start, then idempotent ─────────────────────────────────────────────────
out=$(run DRY_RUN=0); rc=$?
eq "start: rc 0" 0 "$rc"; has "start: START line" "START   cr-mail-c-001 port=9361" "$out"
args=$(grep '^ARGS' "$T_LOG")
has "start: store pinned basic" "--password-store=basic" "$args"
has "start: headless" "--headless=new" "$args"
has "start: CDP on 127.0.0.1 only" "--remote-debugging-address=127.0.0.1" "$args"
has "start: the url (with its #) passed" "https://mail.example.com/#inbox" "$args"
check "start: no session bus or desktop in its env (the caller had them)" bash -c "! grep -q '^ENV ' '$T_LOG'"
out=$(run DRY_RUN=0); rc=$?
eq "again: rc 0" 0 "$rc"; has "again: UP, not started twice" "UP      cr-mail-c-001 port=9361" "$out"
eq "again: one launch only" 1 "$(launches)"
printf 'cr-mail-c-001 9369 headless\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "runs, registry port silent: rc 1" 1 "$rc"; has "runs, registry port silent: refused, not UP" "nothing listens on port 9369" "$out"

# ── a keyring-sealed profile is re-sealed, then started basic, no wait ─────
_cookies cr-gmail-c-002 v10 v11
printf 'cr-gmail-c-002 9362 headless basic account=me-example https://mail.example.com/\n' > "$MCP_BOT_PROFILES"
out=$(run); rc=$?
eq "v11 dry run: rc 0" 0 "$rc"; has "v11 dry run: plans the re-seal, names the account" "after re-sealing its v11 rows account=me-example" "$out"
out=$(run DRY_RUN=0); rc=$?
eq "v11: rc 0 (no keyring wait)" 0 "$rc"
has "v11: MIGRATE line" "MIGRATE cr-gmail-c-002 hosts=1" "$out"
has "v11: then START" "START   cr-gmail-c-002 port=9362" "$out"
has "v11: re-seal gets the session bus" "MIG cr-gmail-c-002 running=0 bus=unix:path=$XDG_RUNTIME_DIR/bus" "$(cat "$T_LOG")"
args=$(grep '^ARGS' "$T_LOG" | tail -1)
has "v11: started with basic" "--password-store=basic" "$args"
check "v11: the account label is not a url" bash -c "! grep -q 'account=' <<< '$args'"
check "v11: the browser gets no session bus" bash -c "! grep -q '^ENV ' '$T_LOG'"
eq "v11: re-sealed on disk" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-gmail-c-002")"

# restart of a running v11 profile: the re-seal runs after the stop (c-995 N1)
_cookies cr-run-c-008 v11
printf 'cr-run-c-008 9368 headless\n' > "$MCP_BOT_PROFILES"
setsid "$MCP_BOT_CHROMIUM_BIN" --user-data-dir="$MCP_BOT_HOME/cr-run-c-008" --remote-debugging-port=9368 >/dev/null 2>&1 &
wait_event 10 test -L "$MCP_BOT_HOME/cr-run-c-008/SingletonLock"
out=$(run DRY_RUN=0 PROFILES_ONLY=cr-run-c-008 PROFILES_RESTART=1); rc=$?
eq "restart v11: rc 0" 0 "$rc"
has "restart v11: stopped first" "STOP    cr-run-c-008" "$out"
eq "restart v11: re-sealed once, with its browser gone (c-995 N1)" "MIG cr-run-c-008 running=0" "$(grep '^MIG cr-run-c-008' "$T_LOG" | cut -d' ' -f1-3)"
# restart of a running basic profile whose browser seals a v11 row as it
# closes: the store is read again after the stop, so the re-seal still runs
# before the start (R7 W1 on f7a5cf11f8)
_cookies cr-late-c-012 v10
printf 'cr-late-c-012 9370 headless\n' > "$MCP_BOT_PROFILES"
setsid "$MCP_BOT_CHROMIUM_BIN" --user-data-dir="$MCP_BOT_HOME/cr-late-c-012" --remote-debugging-port=9370 >/dev/null 2>&1 &
wait_event 10 test -L "$MCP_BOT_HOME/cr-late-c-012/SingletonLock"
eq "late v11: basic before the stop" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-late-c-012")"
touch "$MCP_BOT_HOME/cr-late-c-012/.v11-on-exit"
out=$(run DRY_RUN=0 PROFILES_ONLY=cr-late-c-012 PROFILES_RESTART=1); rc=$?
eq "late v11: rc 0" 0 "$rc"
check "late v11: the stub sealed a row as it closed" test ! -e "$MCP_BOT_HOME/cr-late-c-012/.v11-on-exit"
eq "late v11: STOP, MIGRATE, START in that order" "STOP MIGRATE START" "$(awk '$2 ~ /^cr-late-c-012/ {print $1}' <<< "$out" | xargs)"
eq "late v11: re-sealed with its browser gone" "MIG cr-late-c-012 running=0" "$(grep '^MIG cr-late-c-012' "$T_LOG" | cut -d' ' -f1-3)"
eq "late v11: re-sealed on disk" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-late-c-012")"

# keyring locked: WAIT, never a start that deletes the cookies
_cookies cr-lock-c-003 v11
printf 'cr-lock-c-003 9363 headless\n' > "$MCP_BOT_PROFILES"
echo 4 > "$T_TMP/mig.rc"; n=$(launches)
out=$(run DRY_RUN=0); rc=$?
eq "keyring locked: rc 4" 4 "$rc"; has "keyring locked: WAIT" "WAIT    cr-lock-c-003" "$out"
eq "keyring locked: not started" "$n" "$(launches)"
# a re-seal that crashed (1), saw the browser run (2), could not read a store
# (3) or lacks a python module (6): FAIL, never a basic start that deletes the
# rows (R7 W1 on b984ab332f); the sign-ins stay on disk. One profile per rc,
# so a start in one round cannot make the next round's profile UP (R7 N3 on
# f7a5cf11f8)
for m in 1 2 3 6; do
  _cookies "cr-rc$m-c-003" v11
  printf 'cr-rc%s-c-003 938%s headless\n' "$m" "$m" > "$MCP_BOT_PROFILES"
  echo "$m" > "$T_TMP/mig.rc"; n=$(launches)
  out=$(run DRY_RUN=0); rc=$?
  eq "re-seal rc $m: rc 1" 1 "$rc"; has "re-seal rc $m: FAIL" "FAIL    cr-rc$m-c-003: the re-seal failed (rc $m)" "$out"
  eq "re-seal rc $m: not started" "$n" "$(launches)"
  eq "re-seal rc $m: no browser holds it" "" "$(readlink "$MCP_BOT_HOME/cr-rc$m-c-003/SingletonLock" 2>/dev/null)"
  eq "re-seal rc $m: its v11 rows kept" libsecret "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-rc$m-c-003")"
done
printf 'cr-lock-c-003 9363 headless\n' > "$MCP_BOT_PROFILES"
# only a row that did not unseal with the keyring's key (5) is the owner's
# "sign in once more" (poll 592e7bbb answer A): started basic anyway
echo 5 > "$T_TMP/mig.rc"
out=$(run DRY_RUN=0); rc=$?
eq "no re-seal: rc 0" 0 "$rc"; has "no re-seal: SIGNIN" "SIGNIN  cr-lock-c-003" "$out"
has "no re-seal: says the whole file's v11 rows go" "this start drops every v11 row of that file" "$out"
has "no re-seal: started" "START   cr-lock-c-003" "$out"
echo 0 > "$T_TMP/mig.rc"

# a cookie store that cannot be read is not "no v11": FAIL, no re-seal, no start
_cookies cr-bad-c-011 v11
echo 'not a sqlite file, padded past its 100-byte header so sqlite reads it....................................' > "$MCP_BOT_HOME/cr-bad-c-011/Default/Cookies"
printf 'cr-bad-c-011 9366 headless\n' > "$MCP_BOT_PROFILES"
n=$(launches)
out=$(run); rc=$?
eq "unreadable store, dry run: rc 1" 1 "$rc"; has "unreadable store, dry run: FAIL" "FAIL    cr-bad-c-011: its cookie store cannot be read" "$out"
out=$(run DRY_RUN=0); rc=$?
eq "unreadable store: rc 1" 1 "$rc"; has "unreadable store: FAIL" "FAIL    cr-bad-c-011: its cookie store cannot be read" "$out"
eq "unreadable store: not started" "$n" "$(launches)"
check "unreadable store: no re-seal tried" bash -c "! grep -q '^MIG cr-bad-c-011' '$T_LOG'"

# ── refusals ───────────────────────────────────────────────────────────────
printf 'cr-ks-c-009 9367 headless libsecret\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "store libsecret: rc 1" 1 "$rc"; has "store libsecret: refused, dropped" "libsecret was dropped" "$out"
printf '   0: 0100007F:%04X 00000000:0000 0A 00000000:00000000 00:00000000 00000000  1000 0 0 1\n' 9364 >> "$MCP_BOT_CDP_PROC_NET/tcp"
printf 'cr-port-c-004 9364 headless\n' > "$MCP_BOT_PROFILES"
out=$(run DRY_RUN=0); rc=$?
eq "port held by another: rc 1" 1 "$rc"; has "port held by another: refused" "REFUSE  cr-port-c-004: port 9364 is held" "$out"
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
has "owner restart: stops the headless one" "STOP    cr-own-c-005" "$out"
args=$(grep '^ARGS' "$T_LOG" | tail -1)
has "owner restart: a window" "--ozone-platform=wayland" "$args"
check "owner restart: not headless" bash -c "! grep -q -- '--headless' <<< '$args'"
has "owner restart: the window still gets the basic store" "--password-store=basic" "$args"

# ── cookie-store.py ────────────────────────────────────────────────────────
_cookies cr-v10-c-006 v10 v10; _cookies cr-v11-c-010 v11
mkdir -p "$MCP_BOT_HOME/cr-new-c-007"
eq "cookie-store: v10 only = basic" basic "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-v10-c-006")"
eq "cookie-store: any v11 = libsecret" libsecret "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-v11-c-010")"
eq "cookie-store: no store = empty" empty "$(python3 "$T_SCRIPTS/cookie-store.py" "$MCP_BOT_HOME/cr-new-c-007")"

t_done
