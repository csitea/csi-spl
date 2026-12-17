#!/usr/bin/env bash
# shellcheck disable=SC2016 # bash -c scripts expand $1.. in the child, on purpose
#------------------------------------------------------------------------------
# Test suite for do_tmux_unhang (SPL-8231): read and un-hang a tmux server as
# its socket owner. Nothing here touches a real tmux server or a real process:
# tmux is a stub (hung while $T/hung exists), /proc is a fake tree under the
# temp dir (TMUX_UNHANG_PROC), kill is a stub that logs and "reaps" the fake
# pids, sudo is a stub.
#   1. hung server, N=3 hook children (each with a grandchild) -> read lists
#      them: probe=HUNG, server pid, state, wchan, hook_children=3, the
#      non-hook children listed hook=no, exit 1; nothing signalled
#   2. TMUX_UNHANG=1 -> SIGTERM to exactly the 3 hook children and their 3
#      grandchildren; the server, the non-hook children (another script, a
#      hook lookalike at another path, extra args) and an exact hook argv that
#      is not a server child are never signalled; re-probe OK, exit 0
#   3. a hook pid that survives TERM gets KILL, and only that one
#   4. TMUX_UNHANG=0 or any other value is read only
#   5. a socket of another uid: switches with sudo -n -u '#<uid>', passing
#      TMUX_UNHANG; no password-less sudo -> NO_SUDO, exit 2, no run
#   6. no socket -> probe DOWN, exit 1; TMUX_UNHANG=1 with no server -> exit 2
#   7. hook paths default to the installed tmux-agent-status.conf's path;
#      7b. and the socket owner's ~/.tmux.conf
#   8. ./run -a do_tmux_unhang dispatches to it
#   9. RED CONTROL: the same case 2 against a copy whose stop skips the hook
#      check signals the non-hook child, and case 2's check catches it
#  10. the switch under run.sh's real do_log word split still runs
#      do_tmux_unhang / do_tmux_restart (do_log sets the global `action`)
#  11. RED CONTROL: without the logger's locals the switch runs "tmux-unhang"
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="$UTL_ROOT/src/bash/run/tmux-unhang.func.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/tun.XXXXXX")
trap 'rm -rf "$T"' EXIT
BIN="$T/bin" P="$T/proc" SOCK="$T/s/default" KLOG="$T/kill.log" HOOK="/opt/x/spawn-agents/scripts/tmux-sort-windows.sh"
mkdir -p "$BIN" "$T/s"
unset TMUX TMUX_PANE TMUX_HEALTH_SOCKET SPOOL_TMUX_SOCKET TMUX_UNHANG TMUX_UNHANG_AS_OWNER
python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$SOCK"

cat >"$BIN/tmux" <<EOF
#!/bin/bash
[[ -e "$T/hung" ]] && exec sleep 30
echo "main: 3 windows"; echo "aux: 1 windows"
EOF
# kill stub: logs, then reaps every fake pid it hit unless it is in $T/stubborn
# (only for TERM); a TERM also "frees" the server
cat >"$BIN/kill" <<EOF
#!/bin/bash
sig="\$1"; shift
echo "\$sig \$*" >>"$KLOG"
for p in "\$@"; do
  [[ "\$sig" == -TERM ]] && grep -qx "\$p" "$T/stubborn" 2>/dev/null && continue
  rm -rf "$P/\$p"
done
[[ "\$sig" == -TERM ]] && rm -f "$T/hung"
exit 0
EOF
chmod +x "$BIN/tmux" "$BIN/kill"

# fake_proc PID PPID STARTTIME COMM ARG... - one fake /proc/<pid>
fake_proc() {
  local pid="$1" ppid="$2" st="$3" comm="$4"; shift 4
  mkdir -p "$P/$pid/fd"
  echo "$comm" >"$P/$pid/comm"
  echo "$pid ($comm) S $ppid $pid $pid 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 $st 1000 100 0" >"$P/$pid/stat"
  printf 'Name:\t%s\nState:\tS (sleeping)\n' "$comm" >"$P/$pid/status"
  echo "do_select" >"$P/$pid/wchan"
  printf '%s\0' "$@" >"$P/$pid/cmdline"
}
build_proc() {
  rm -rf "$P"; mkdir -p "$P/net"
  echo "1000000.50 2.0" >"$P/uptime"
  printf 'Num       RefCount Protocol Flags    Type St Inode Path\n' >"$P/net/unix"
  printf '0000000000000000: 00000002 00000000 00010000 0001 01 4242 %s\n' "$SOCK" >>"$P/net/unix"
  printf '0000000000000000: 00000003 00000000 00000000 0001 03 4243 %s\n' "$SOCK" >>"$P/net/unix"
  fake_proc 90 1 100 "tmux: server" tmux -S /elsewhere new-session   # another server, other socket
  ln -s "socket:[999]" "$P/90/fd/6"
  fake_proc 100 1 100 "tmux: server" tmux -u -S "$SOCK" new-session -d -s main
  ln -s "socket:[4242]" "$P/100/fd/6"
  sed -i 's/^State:.*/State:\tR (running)/' "$P/100/status"
  local i
  for i in 1 2 3; do
    fake_proc "20$i" 100 "5000$i" sh sh -c "bash $HOOK --hook >/dev/null 2>&1"
    fake_proc "30$i" "20$i" "5100$i" bash bash "$HOOK" --hook
  done
  fake_proc 250 100 60000 sh sh -c "bash /opt/x/spawn-agents/scripts/agent-identity-reconcile.sh --apply --delay 8 >/dev/null 2>&1"
  fake_proc 251 100 60001 sh sh -c "bash /tmp/evil/tmux-sort-windows.sh --hook >/dev/null 2>&1"
  fake_proc 252 100 60002 bash bash "$HOOK" --hook --extra
  fake_proc 253 100 60003 bash bash "$HOOK"
  fake_proc 400 1 60004 sh sh -c "bash $HOOK --hook >/dev/null 2>&1"   # exact argv, not a server child
  : >"$KLOG"; : >"$T/hung"; rm -f "$T/stubborn"
}

run_it() {  # [VAR=value ...] -> output in $OUT, exit in $RC
  OUT="$(env PATH="$BIN:$PATH" TMUX_UNHANG_SOCKET="$SOCK" TMUX_UNHANG_PROC="$P" TMUX_UNHANG_TIMEOUT=1 TMUX_UNHANG_GRACE=1 \
    TMUX_UNHANG_TMUX_BIN="$BIN/tmux" TMUX_UNHANG_KILL_CMD="$BIN/kill" TMUX_UNHANG_HOOK_PATHS="$HOOK" "$@" \
    bash -c '. "$1" && do_tmux_unhang' t "${FUNC_UNDER_TEST:-$FUNC_SH}" 2>&1)"; RC=$?
}
signalled() { tr ' ' '\n' <"$KLOG" | grep -E '^[0-9]+$' | sort -n | tr '\n' ' '; }

# ---- 1. read ------------------------------------------------------------------
build_proc; run_it
if [[ "$RC" == 1 && "$OUT" == *"probe=HUNG server_pid=100 children=7 hook_children=3 tmux_sort=6"* \
  && "$OUT" == *"server pid=100 state=R (running) wchan=do_select"* \
  && "$(grep -c 'hook=yes' <<<"$OUT")" == 3 && "$(grep -c 'hook=no' <<<"$OUT")" == 4 \
  && "$OUT" == *"child pid=201 etime=999500s hook=yes args=sh -c bash $HOOK --hook >/dev/null 2>&1"* && ! -s "$KLOG" ]]; then
  pass "1. hung server, 3 hook children: read lists them, exit 1, nothing signalled"
else
  fail "1. read (rc=$RC kill=$(cat "$KLOG")): $OUT"
fi

# ---- 2. unhang ------------------------------------------------------------------
case2() {
  build_proc; run_it TMUX_UNHANG=1
  [[ "$(signalled)" == "201 202 203 301 302 303 " && "$(grep -c '^-TERM' "$KLOG")" == 1 && "$(grep -c '^-KILL' "$KLOG")" == 0 \
    && "$RC" == 0 && "$(grep -c 'probe=OK server_pid=100 children=4 hook_children=0' <<<"$OUT")" == 1 ]]
}
if case2; then
  pass "2. TMUX_UNHANG=1 stops exactly the hook children and their own children; server, non-hook and non-child untouched; re-probe OK"
else
  fail "2. unhang (rc=$RC signalled=$(signalled)): $OUT"
fi

# ---- 3. TERM survivor ----------------------------------------------------------
build_proc; echo 202 >"$T/stubborn"; run_it TMUX_UNHANG=1
if [[ "$(grep '^-KILL' "$KLOG")" == "-KILL 202" && "$OUT" == *"SIGKILL 1 pid(s) still alive after 1s: 202"* ]]; then
  pass "3. a hook pid that survives TERM gets KILL, only that one"
else
  fail "3. survivor (kill log: $(cat "$KLOG")): $OUT"
fi

# ---- 4. other values are read only -------------------------------------------
ok=1
for v in 0 yes 11 ""; do
  build_proc; run_it TMUX_UNHANG="$v"
  [[ ! -s "$KLOG" && "$RC" == 1 ]] || ok=0
done
if ((ok)); then pass "4. TMUX_UNHANG other than 1 is read only"; else fail "4. read only (kill log: $(cat "$KLOG"))"; fi

# ---- 5. switch to the socket owner -----------------------------------------------
cat >"$BIN/sudo-ok" <<EOF
#!/bin/bash
echo "SUDO \$*" >>"$T/sudo.log"
while [[ "\$1" != -- ]]; do shift; done; shift
exec "\$@"
EOF
printf '#!/bin/bash\necho "sudo: a password is required" >&2; exit 1\n' >"$BIN/sudo-no"
chmod +x "$BIN/sudo-ok" "$BIN/sudo-no"
: >"$T/sudo.log"
o5="$(env TMUX_UNHANG=1 TMUX_UNHANG_SUDO_CMD="$BIN/sudo-ok" TMUX_UNHANG_TIMEOUT=2 bash -c \
  '. "$1" && tmux_unhang_owner() { echo 99999; }; tmux_unhang_as_owner 99999 /x/sock' t "$FUNC_SH" 2>&1)"
last="$(tail -1 "$T/sudo.log")"
o5b="$(env TMUX_UNHANG_SUDO_CMD="$BIN/sudo-no" bash -c '. "$1" && tmux_unhang_as_owner 99999 /x/sock' t "$FUNC_SH" 2>&1)"; r5b=$?
o5c="$(env TMUX_UNHANG_AS_OWNER=1 TMUX_UNHANG_SOCKET=/x/sock bash -c \
  '. "$1" && tmux_unhang_owner() { echo 99999; }; do_tmux_unhang' t "$FUNC_SH" 2>&1)"; r5c=$?
if [[ "$(head -1 "$T/sudo.log")" == "SUDO -n -u #99999 -- true" && "$last" == "SUDO -n -u #99999 -- env TMUX_UNHANG_AS_OWNER=1 TMUX_UNHANG_SOCKET=/x/sock "*"TMUX_UNHANG_TIMEOUT=2"*"TMUX_UNHANG=1 bash -c "* \
  && "$o5" == *"probe=DOWN"* && "$r5b" == 2 && "$o5b" == *"NO_SUDO socket=/x/sock owner_uid=99999"* \
  && "$(wc -l <"$T/sudo.log")" == 2 && "$r5c" == 2 && "$o5c" == *"NOT_OWNER"*"after the switch"* ]]; then
  pass "5. another uid's socket: sudo -n -u '#uid' with TMUX_UNHANG passed; no sudo -> NO_SUDO exit 2; no second switch"
else
  fail "5. switch (sudo log: $(cat "$T/sudo.log"); o5=$o5; r5b=$r5b o5b=$o5b; r5c=$r5c o5c=$o5c)"
fi

# ---- 6. no socket ----------------------------------------------------------------
build_proc
o6="$(env TMUX_UNHANG_SOCKET="$T/none/default" TMUX_UNHANG_PROC="$P" TMUX_UNHANG_TMUX_BIN="$BIN/tmux" bash -c '. "$1" && do_tmux_unhang' t "$FUNC_SH" 2>&1)"; r6=$?
o6b="$(env TMUX_UNHANG=1 TMUX_UNHANG_SOCKET="$T/none/default" TMUX_UNHANG_PROC="$P" TMUX_UNHANG_KILL_CMD="$BIN/kill" bash -c '. "$1" && do_tmux_unhang' t "$FUNC_SH" 2>&1)"; r6b=$?
if [[ "$r6" == 1 && "$o6" == *"probe=DOWN server_pid=none"* && "$r6b" == 2 && ! -s "$KLOG" ]]; then
  pass "6. no socket: DOWN exit 1; TMUX_UNHANG=1 with no server exits 2, nothing signalled"
else
  fail "6. no socket (r6=$r6 r6b=$r6b): $o6 / $o6b"
fi

# ---- 7. hook paths from the installed conf ---------------------------------------
mkdir -p "$T/pfx/share/spool-agent"
printf '%s\n' "set-hook -g after-new-window 'run-shell -b \"bash /inst/scripts/tmux-sort-windows.sh --hook >/dev/null 2>&1\"'" \
  "set-hook -g window-linked 'run-shell -b \"bash /inst/scripts/tmux-sort-windows.sh --hook >/dev/null 2>&1\"'" >"$T/pfx/share/spool-agent/tmux-agent-status.conf"
o7="$(env SPOOL_INSTALL_PREFIX="$T/pfx" bash -c '. "$1" && tmux_unhang_hook_paths' t "$FUNC_SH")"
if [[ "$o7" == *"/inst/scripts/tmux-sort-windows.sh"* && "$(grep -c inst <<<"$o7")" == 1 && "$o7" == *"/csi-spl-orc/src/bash/features/spawn-agents/scripts/tmux-sort-windows.sh"* ]]; then
  pass "7. hook paths: this checkout's and the installed conf's (once)"
else
  fail "7. hook paths: $o7"
fi
# 7b. the owner's own ~/.tmux.conf (deb: hooks there, no installed conf)
mkdir -p "$T/home7"
printf '%s\n' "set-hook -g after-new-window 'run-shell -b \"bash /main/csi-spl-orc/src/bash/features/spawn-agents/scripts/tmux-sort-windows.sh --hook >/dev/null 2>&1\"'" >"$T/home7/.tmux.conf"
o7b="$(env -u SPOOL_INSTALL_PREFIX TMUX_UNHANG_CONF_HOME="$T/home7" bash -c '. "$1" && tmux_unhang_hook_paths' t "$FUNC_SH")"
if [[ "$o7b" == *"/main/csi-spl-orc/src/bash/features/spawn-agents/scripts/tmux-sort-windows.sh"* && "$(grep -c /main/ <<<"$o7b")" == 1 ]]; then
  pass "7b. hook paths: also the owner's ~/.tmux.conf"
else
  fail "7b. hook paths from ~/.tmux.conf: $o7b"
fi

# ---- 8. through ./run ------------------------------------------------------------
build_proc
o8="$(cd "$UTL_ROOT" && env PATH="$BIN:$PATH" TMUX_UNHANG_SOCKET="$SOCK" TMUX_UNHANG_PROC="$P" TMUX_UNHANG_TIMEOUT=1 \
  TMUX_UNHANG_TMUX_BIN="$BIN/tmux" TMUX_UNHANG_HOOK_PATHS="$HOOK" ./run -a do_tmux_unhang 2>&1)"; r8=$?
if [[ "$r8" == 1 && "$o8" == *"hook_children=3"* ]]; then
  pass "8. ./run -a do_tmux_unhang runs it"
else
  fail "8. ./run (rc=$r8): $(tail -5 <<<"$o8")"
fi

# ---- 9. RED CONTROL ------------------------------------------------------------------
BROKEN="$T/broken.func.sh"
sed 's/^    tmux_unhang_is_hook "\$proc" "\$c" "\$paths" || continue$/    true/' "$FUNC_SH" >"$BROKEN"
if ! cmp -s "$FUNC_SH" "$BROKEN" && ! FUNC_UNDER_TEST="$BROKEN" case2 && [[ " $(signalled)" == *" 250 "* ]]; then
  pass "9. RED CONTROL: a stop without the hook check signals the non-hook child 250, and case 2 fails it"
else
  fail "9. RED CONTROL did not go red (signalled=$(signalled))"
fi

# ---- 10. the switch under run.sh's real do_log word split ------------------------
# ./run's do_log sets the global `action` to the 2nd word of every line; case 5
# runs without do_log, so it never saw the switch exec "tmux-unhang" (exit 127 on
# deb, 2026-12-17). Here the logger is run.sh's own _do_log_split_words.
RUN_SH="$UTL_ROOT/src/bash/run/run.sh"
switch_last_arg() { # <func file> <action or empty> -> the last word sudo was asked to run
  : >"$T/sudo.log"
  env TMUX_UNHANG_SUDO_CMD="$BIN/sudo-log" bash -c '. "$1" && eval "$(sed -n "/^_do_log_split_words() {/,/^}/p" "$2")" \
    && do_log() { _do_log_split_words "$@"; echo "$*"; } && tmux_unhang_as_owner 99999 /x/sock ${3:+"$3"}' \
    t "$1" "$RUN_SH" "$2" >/dev/null 2>&1
  awk 'END { print $NF }' "$T/sudo.log"
}
printf '#!/bin/bash\necho "SUDO $*" >>"%s/sudo.log"\n' "$T" >"$BIN/sudo-log"
chmod +x "$BIN/sudo-log"
a10="$(switch_last_arg "$FUNC_SH" "")" b10="$(switch_last_arg "$FUNC_SH" do_tmux_restart)"
if grep -q '^_do_log_split_words() {' "$RUN_SH" && [[ "$a10" == do_tmux_unhang && "$b10" == do_tmux_restart ]]; then
  pass "10. under run.sh's do_log the switch still runs do_tmux_unhang / do_tmux_restart"
else
  fail "10. switch under do_log ran '$a10' / '$b10' (want do_tmux_unhang / do_tmux_restart)"
fi

# ---- 11. RED CONTROL for 10 -------------------------------------------------------
BROKEN11="$T/broken11.func.sh"
sed 's/^  local type_of_msg action rest_of_msg msg$/  :/' "$FUNC_SH" >"$BROKEN11"
r11="$(switch_last_arg "$BROKEN11" "")"
if ! cmp -s "$FUNC_SH" "$BROKEN11" && [[ "$r11" == tmux-unhang ]]; then
  pass "11. RED CONTROL: without the logger's locals the switch runs 'tmux-unhang', and case 10 would fail it"
else
  fail "11. RED CONTROL did not go red (ran '$r11')"
fi

echo "=========================================="
echo "tmux-unhang: $fails failure(s)"
echo "=========================================="
[[ "$fails" -eq 0 ]]
