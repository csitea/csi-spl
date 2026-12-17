#!/usr/bin/env bash
# shellcheck disable=SC2016 # bash -c scripts expand $1.. in the child, on purpose
#------------------------------------------------------------------------------
# Test suite for do_tmux_restart (SPL-8231, owner poll 1627b1df answer A).
# No real tmux server or process is touched: tmux is a stub (hung while
# $T/hung exists; new-session "starts" a fresh server), /proc is a fake tree
# (TMUX_UNHANG_PROC), kill and sudo are stubs.
#   1. REFUSED, exit 2, nothing recorded, signalled or started, without
#      TMUX_RESTART=1 or without a uuid OWNER_GO
#   2. hung server: the go is logged; panes recorded from /proc (pane pid, cwd,
#      TMUX_PANE, the agent's args; hook children left out) into a 0600 file
#      whose path is printed; SIGTERM to the server pid only; new-session on
#      the same socket; re-probe OK, exit 0
#   3. a server that survives TERM gets KILL, the server pid only
#   4. an answering server: panes recorded from tmux list-panes -a
#   5. another uid's socket: the switch passes TMUX_RESTART and OWNER_GO
#   6. ./run -a do_tmux_restart: no go -> run.sh's (required) check refuses;
#      a bad go -> the action refuses (exit 2)
#   8. inside a lane's scope (SPL-8342): with a scope to be had the fresh server
#      starts in it; with none REFUSED, exit 2, nothing recorded or stopped
#   7. RED CONTROL: a copy without the go check restarts with no go, and
#      case 1's check catches it
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
LIB_SH="$UTL_ROOT/src/bash/run/tmux-unhang.func.sh"
FUNC_SH="$UTL_ROOT/src/bash/run/tmux-restart.func.sh"
GO="0cd3d767-1111-4222-8333-444455556666"

T=$(mktemp -d "${TMPDIR:-/tmp}/trs.XXXXXX")
trap 'rm -rf "$T"' EXIT
BIN="$T/bin" P="$T/proc" SOCK="$T/s/default" KLOG="$T/kill.log" TLOG="$T/tmux.log" HOOK="/opt/x/spawn-agents/scripts/tmux-sort-windows.sh"
mkdir -p "$BIN" "$T/s"
unset TMUX TMUX_PANE TMUX_HEALTH_SOCKET SPOOL_TMUX_SOCKET TMUX_RESTART OWNER_GO TMUX_UNHANG TMUX_UNHANG_AS_OWNER
python3 -c 'import socket,sys; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1])' "$SOCK"

cat >"$BIN/tmux" <<EOF
#!/bin/bash
echo "\$*" >>"$TLOG"
case "\$*" in
  *new-session*) rm -f "$T/hung"; exit 0 ;;
esac
[[ -e "$T/hung" ]] && exec sleep 30
case "\$*" in
  *list-panes*) printf 'main:1\tc-001\t4001\t%%1\t/opt/wt/c-001\tclaude --resume x\nmain:2\tbash\t4002\t%%2\t/home/u\t\n' ;;
  *) echo "main: 3 windows" ;;
esac
EOF
cat >"$BIN/kill" <<EOF
#!/bin/bash
sig="\$1"; shift
echo "\$sig \$*" >>"$KLOG"
for p in "\$@"; do
  [[ "\$sig" == -TERM ]] && grep -qx "\$p" "$T/stubborn" 2>/dev/null && continue
  rm -rf "$P/\$p"
done
exit 0
EOF
chmod +x "$BIN/tmux" "$BIN/kill"

fake_proc() {  # PID PPID STARTTIME COMM ARG...
  local pid="$1" ppid="$2" st="$3" comm="$4"; shift 4
  mkdir -p "$P/$pid/fd"
  echo "$comm" >"$P/$pid/comm"
  echo "$pid ($comm) S $ppid $pid $pid 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 $st 1000 100 0" >"$P/$pid/stat"
  printf 'State:\tS (sleeping)\n' >"$P/$pid/status"
  printf '%s\0' "$@" >"$P/$pid/cmdline"
}
build_proc() {
  rm -rf "$P"; mkdir -p "$P/net"
  echo "1000000.50 2.0" >"$P/uptime"
  printf 'Num RefCount Protocol Flags Type St Inode Path\n0: 00000002 00000000 00010000 0001 01 4242 %s\n' "$SOCK" >"$P/net/unix"
  fake_proc 100 1 100 "tmux: server" tmux -S "$SOCK" new-session -d -s main
  ln -s "socket:[4242]" "$P/100/fd/6"
  fake_proc 201 100 5001 sh sh -c "bash $HOOK --hook >/dev/null 2>&1"
  fake_proc 260 100 6000 bash -bash
  ln -s /opt/wt/c-001 "$P/260/cwd"; printf 'HOME=/h\0TMUX_PANE=%%7\0' >"$P/260/environ"
  fake_proc 360 260 6100 claude claude --dangerously-skip-permissions --resume abc
  fake_proc 261 100 6001 bash -bash
  ln -s /opt/wt/c-002 "$P/261/cwd"; printf 'TMUX_PANE=%%9\0' >"$P/261/environ"
  : >"$KLOG"; : >"$TLOG"; : >"$T/hung"; rm -f "$T/stubborn"; rm -rf "$T/state"
}
run_it() {  # [VAR=value ...] -> OUT RC
  OUT="$(env PATH="$BIN:$PATH" TMUX_UNHANG_SOCKET="$SOCK" TMUX_UNHANG_PROC="$P" TMUX_UNHANG_TIMEOUT=1 TMUX_RESTART_GRACE=1 \
    TMUX_UNHANG_TMUX_BIN="$BIN/tmux" TMUX_UNHANG_KILL_CMD="$BIN/kill" TMUX_UNHANG_HOOK_PATHS="$HOOK" \
    TMUX_RESTART_STATE_DIR="$T/state" "$@" \
    bash -c '. "$1" && . "$2" && do_tmux_restart' t "$LIB_SH" "${FUNC_UNDER_TEST:-$FUNC_SH}" 2>&1)"; RC=$?
}
panes_file() { sed -n 's/.*tmux-restart panes file=\([^ ]*\) .*/\1/p' <<<"$OUT" | sed -n 1p; }

# ---- 1. refused ------------------------------------------------------------------
case1() {
  local ok=1 a
  for a in "TMUX_RESTART=1" "OWNER_GO=$GO" "TMUX_RESTART=0 OWNER_GO=$GO" "TMUX_RESTART=1 OWNER_GO=not-a-uuid" \
    "TMUX_RESTART=1 OWNER_GO=${GO}x"; do
    build_proc
    # shellcheck disable=SC2086 # the pairs split on purpose
    run_it $a
    [[ "$RC" == 2 && "$OUT" == *"REFUSED"* && ! -s "$KLOG" && ! -s "$TLOG" && ! -e "$T/state" ]] || ok=0
  done
  ((ok))
}
if case1; then pass "1. no TMUX_RESTART=1 or no uuid OWNER_GO: REFUSED, exit 2, nothing done"
else fail "1. refusal (rc=$RC kill=$(cat "$KLOG") tmux=$(cat "$TLOG")): $OUT"; fi

# ---- 2. hung server: record from /proc, stop, start -----------------------------
build_proc; run_it TMUX_RESTART=1 OWNER_GO="$GO"
f="$(panes_file)"
if [[ "$RC" == 0 && "$(cat "$KLOG")" == "-TERM 100" && "$(grep -c new-session "$TLOG")" == 1 \
  && "$(grep new-session "$TLOG")" == "-S $SOCK new-session -d -s main" \
  && "$OUT" == *"panes=2 source=proc"* && -f "$f" && "$(stat -c %a "$f")" == 600 \
  && "$(sed -n 2p "$f")" == "?	?	260	%7	/opt/wt/c-001	claude --dangerously-skip-permissions --resume abc" \
  && "$(sed -n 3p "$f")" == "?	?	261	%9	/opt/wt/c-002	-bash" && "$(cut -f3 "$f" | grep -cx 201)" == 0 \
  && "$(grep -c "go=$GO" "$T/state/tmux-restart.log")" == 1 && "$OUT" == *"after: probe OK"* ]]; then
  pass "2. hung server: go logged, panes from /proc in a 0600 file, TERM to the server pid only, fresh server, probe OK"
else
  fail "2. restart (rc=$RC kill=$(cat "$KLOG") tmux=$(cat "$TLOG") file=$(cat "$f" 2>&1)): $OUT"
fi

# ---- 3. TERM survivor -------------------------------------------------------------
build_proc; echo 100 >"$T/stubborn"; run_it TMUX_RESTART=1 OWNER_GO="$GO"
if [[ "$(tr '\n' ';' <"$KLOG")" == "-TERM 100;-KILL 100;" && "$RC" == 0 ]]; then
  pass "3. a server that survives TERM gets KILL, its pid only"
else
  fail "3. survivor (kill: $(cat "$KLOG")): $OUT"
fi

# ---- 4. answering server: tmux list-panes ---------------------------------------
build_proc; rm -f "$T/hung"; run_it TMUX_RESTART=1 OWNER_GO="$GO"
f="$(panes_file)"
if [[ "$RC" == 0 && "$OUT" == *"panes=2 source=tmux"* && "$(sed -n 2p "$f")" == "main:1	c-001	4001	%1	/opt/wt/c-001	claude --resume x" ]]; then
  pass "4. an answering server: panes from tmux list-panes -a"
else
  fail "4. list-panes (rc=$RC file=$(cat "$f" 2>&1)): $OUT"
fi

# ---- 5. the switch passes the go ---------------------------------------------------
cat >"$BIN/sudo-ok" <<EOF
#!/bin/bash
echo "SUDO \$*" >>"$T/sudo.log"
exit 0
EOF
chmod +x "$BIN/sudo-ok"; : >"$T/sudo.log"
env TMUX_RESTART=1 OWNER_GO="$GO" TMUX_UNHANG_SUDO_CMD="$BIN/sudo-ok" TMUX_UNHANG_SOCKET=/x/sock TMUX_RESTART_STATE_DIR="$T/st5" \
  bash -c '. "$1" && . "$2" && tmux_unhang_owner() { echo 99999; }; do_tmux_restart' t "$LIB_SH" "$FUNC_SH" >/dev/null 2>&1
last="$(tail -1 "$T/sudo.log")"
if [[ "$last" == *"-n -u #99999 -- env "*"TMUX_RESTART=1"*"OWNER_GO=$GO"*"do_tmux_restart" && ! -e "$T/st5" ]]; then
  pass "5. another uid's socket: the switch passes TMUX_RESTART and OWNER_GO and runs do_tmux_restart as that uid"
else
  fail "5. switch: $last"
fi

# ---- 6. through ./run ----------------------------------------------------------------
# no go at all: run.sh's (required) check refuses first (rc 11); a bad go: the action's (rc 2)
o6="$(cd "$UTL_ROOT" && env -u TMUX_RESTART -u OWNER_GO TMUX_UNHANG_SOCKET="$SOCK" TMUX_RESTART_STATE_DIR="$T/st6" ./run -a do_tmux_restart 2>&1)"; r6=$?
o6b="$(cd "$UTL_ROOT" && env TMUX_RESTART=1 OWNER_GO=nope TMUX_UNHANG_SOCKET="$SOCK" TMUX_RESTART_STATE_DIR="$T/st6" ./run -a do_tmux_restart 2>&1)"; r6b=$?
if [[ "$r6" != 0 && "$o6" == *"OWNER_GO is not set"* && "$r6b" == 2 && "$o6b" == *"REFUSED"* && ! -e "$T/st6" ]]; then
  pass "6. ./run -a do_tmux_restart: no go -> run.sh refuses (rc $r6); a bad go -> the action refuses (rc 2)"
else
  fail "6. ./run (r6=$r6 r6b=$r6b): $(tail -3 <<<"$o6") / $(tail -3 <<<"$o6b")"
fi

# ---- 8. inside a lane's scope -----------------------------------------------------
mkdir -p "$T/scopeproc/self"
echo "0::/user.slice/spl-lanes.slice/spl-lane-g-167-12.scope" >"$T/scopeproc/self/cgroup"
printf '#!/bin/bash\necho Linger=yes\n' >"$BIN/loginctl"
cat >"$BIN/systemd-run" <<STUB_RUN
#!/bin/bash
echo "\$*" >>"$T/sdrun.log"
[[ -e "$T/refuse" ]] && exit 1
while [[ "\$#" -gt 0 && "\$1" != -- ]]; do shift; done
shift; exec "\$@"
STUB_RUN
cat >"$BIN/tmux-gone" <<STUB_GONE
#!/bin/bash
[[ "\$*" == *new-session* ]] && touch "$T/started"
[[ "\$*" == *list-sessions* && ! -e "$T/started" ]] && { echo "no server running on $SOCK"; exit 1; }
exec "$BIN/tmux" "\$@"
STUB_GONE
chmod +x "$BIN/loginctl" "$BIN/systemd-run" "$BIN/tmux-gone"
: >"$T/refuse"; build_proc; run_it TMUX_RESTART=1 OWNER_GO="$GO" TMUX_SCOPE_PROC="$T/scopeproc"
r8=$RC o8="$OUT" k8="$(cat "$KLOG" "$TLOG")" s8="$(ls "$T/state" 2>/dev/null)"
rm -f "$T/refuse" "$T/sdrun.log"; build_proc; rm -f "$T/hung"
run_it TMUX_RESTART=1 OWNER_GO="$GO" TMUX_SCOPE_PROC="$T/scopeproc" TMUX_UNHANG_TMUX_BIN="$BIN/tmux-gone"
if [[ "$r8" == 2 && "$o8" == *"REFUSED: no tmux server started from inside the lane scope"*"nothing was stopped"* && -z "$k8$s8" \
  && "$RC" == 0 && "$(grep -c -- "--slice=spl-tmux.slice --unit=spl-tmux-.* new-session -d -s main" "$T/sdrun.log")" == 1 ]]; then
  pass "8. inside a lane: the fresh server gets its own scope; with none to be had REFUSED before anything is stopped"
else
  fail "8. lane scope (r8=$r8 k8=$k8 s8=$s8 rc=$RC sdrun=$(cat "$T/sdrun.log" 2>&1)): $o8 / $OUT"
fi

# ---- 7. RED CONTROL ------------------------------------------------------------------
BROKEN="$T/broken.func.sh"
sed 's/if \[\[ "\${TMUX_RESTART:-}" != 1 || ! "\$go" =~ \$uuid_re \]\]; then/if false; then/' "$FUNC_SH" >"$BROKEN"
if ! cmp -s "$FUNC_SH" "$BROKEN" && ! FUNC_UNDER_TEST="$BROKEN" case1; then
  pass "7. RED CONTROL: a copy without the go check restarts with no go, and case 1 fails it"
else
  fail "7. RED CONTROL did not go red"
fi

echo "=========================================="
echo "tmux-restart: $fails failure(s)"
echo "=========================================="
[[ "$fails" -eq 0 ]]
