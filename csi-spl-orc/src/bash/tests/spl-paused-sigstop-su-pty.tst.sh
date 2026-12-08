#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7529, the Pause SIGSTOP of a CLI that runs under `su --pty`,
# reproduced on a THROWAWAY chain, never a live seat: script (a terminal) ->
# bash -> sudo su --pty - <this user> -c '<child>', the su-dash form a seat
# runs in (its pane: sh -> bash spawn-claude.sh -> sudo su --pty).
# The child puts its own pty in raw mode and sleeps, like a CLI.
# Measured 2026-12-08 on such a chain: the SIGSTOP of the child's group makes
# su stop itself, sudo's monitor continues su within ~1 ms and su continues the
# child, and su's own terminal (its fd 0) is left cooked (isig icanon echo)
# from that moment; the SIGCONT does not change it. On a seat that terminal
# carries every poke: Enter never reaches the CLI and a Ctrl-C becomes a
# SIGINT that kills su and the seat (c-893, 2026-12-07).
#   1 spl_paused_sigstop_lane on the child (the real signal, the real /proc):
#     nothing stopped, record `skipped`, su's terminal still raw (-isig -icanon)
#   2 spl_paused_sigcont (the drain) after it: nothing to continue, su's
#     terminal still raw
# SKIP (exit 0) where it cannot run: no passwordless sudo, no script(1), or a
# su without --pty.
# RED CONTROL: on origin/master (the SIGSTOP is sent) case 1 fails with
# su's terminal `isig icanon` and case 2 still `isig icanon` after the
# SIGCONT; output in the commit body.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

skip() { echo "SKIP: spl-paused-sigstop-su-pty: $1"; exit 0; }
sudo -n true 2>/dev/null || skip "no passwordless sudo"
command -v script >/dev/null || skip "no script(1)"
su --help 2>&1 | grep -- '--pty' >/dev/null || skip "su has no --pty"

ME="$(id -un)"
SP="$T/spool"
P="bbbbbbbb-0000-4000-8000-000000000001"
AT="$(date -u -d '-10 min' +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "$SP/c-990/lifetime" "$T/state" "$T/bin"
mkfifo "$T/in"
# the seat's topology: a non-interactive bash runs sudo (sudo is not its
# group's leader, as on a seat; measured with sudo as script's direct child,
# the stop left su's terminal raw and so proved nothing)
printf '%s\n' 'echo $$ >"$1/cli.pid"; stty raw -echo; exec sleep 600' >"$T/child.sh"
printf '%s\n' "sudo -n su --pty - $ME -c 'bash $T/child.sh $T'" true >"$T/launch.sh"
# script(1) gives the chain a terminal; the fifo, held open, is its stdin
exec {hold}<>"$T/in"
script -qfec "bash $T/launch.sh" /dev/null <"$T/in" >/dev/null 2>&1 &
spid=$!
cli="" chain=()
# cleanup is defined once the chain is read
cleanup() { kill "$spid" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT

wait_event 20 test -s "$T/cli.pid" || { fail "0 the throwaway chain did not start"; exit 1; }
cli="$(cat "$T/cli.pid")"
ppid_of() { awk '{ sub(/^.*\) /, ""); print $2 }' "/proc/$1/stat" 2>/dev/null; }
state() { awk '{ sub(/^.*\) /, ""); print $1 }' "/proc/$1/stat" 2>/dev/null; }
# the chain between script(1) and the CLI: bash, sudo (and its monitor), su
chain=() p="$cli"
for _ in 1 2 3 4 5 6; do p="$(ppid_of "$p")"; [[ -n "$p" && "$p" != "$spid" && "$p" -gt 1 ]] || break; chain+=("$p"); done
su_pid="${chain[0]}"
su_tty="$(sudo -n readlink "/proc/$su_pid/fd/0")"
outer_tty="$(sudo -n readlink "/proc/${chain[-1]}/fd/0")"
modes() { sudo -n stty -F "$1" -a 2>/dev/null | grep -oE '(^|[ ])-?(isig|icanon)\b' | tr -d ' ' | paste -sd' '; }
stopped() { local q; for q in "${chain[@]}"; do [[ "$(state "$q")" == T ]] && printf '%s ' "$q"; done; }
seen() { echo "outer $outer_tty: $(modes "$outer_tty"); su's $su_tty: $(modes "$su_tty"); stopped: $(stopped)"; }
healthy() { [[ "$(modes "$outer_tty")" == "-isig -icanon" && "$(modes "$su_tty")" == "-isig -icanon" && -z "$(stopped)" ]]; }
broken() { ! healthy; }
cleanup() {  # the throwaway only: its pids, read above; a stopped root su or sudo is continued first
  [[ -n "${chain[*]:-}" ]] && { sudo -n kill -s CONT "${chain[@]}" 2>/dev/null; }
  [[ -n "$cli" ]] && kill -s KILL "$cli" 2>/dev/null
  kill "$spid" 2>/dev/null
  exec {hold}>&-
  rm -rf "$T"
}
[[ "$(tr '\0' ' ' <"/proc/$su_pid/cmdline")" == "su --pty - $ME "* ]] || { fail "0 the CLI's parent is not su --pty: $(tr '\0' ' ' <"/proc/$su_pid/cmdline")"; exit 1; }
wait_event 10 healthy || { fail "0 the chain never settled raw: $(seen)"; exit 1; }
pass "0 throwaway chain: CLI $cli under su --pty $su_pid (chain ${chain[*]}): $(seen)"

printf '#!/usr/bin/env bash\necho %s\n' "$cli" >"$T/bin/pids" && chmod +x "$T/bin/pids"
row="$(jq -nc --arg t "$P" --arg at "$AT" '{agent_id: "c-990", topic: $t, topic_paused_at: $at}')"
run() {
  SNIPPET="$1" in_orc SPOOL_ROOT="$SP" LANE_BOX=box-a ROW="$row" \
    PAUSED_SIGSTOP_PIDS_CMD="$T/bin/pids" PAUSED_SEATS_BUSY_CMD=true PAUSED_SEATS_STATE_DIR="$T/state" 2>&1
}

# 1. the watcher's stop on the real chain
out="$(run 'spl_paused_sigstop_lane "$SPOOL_ROOT" "$ROW" 0')"
rec="$(cut -f1,2 "$SP/c-990/lifetime/paused-sigstop" 2>/dev/null)"
# a stop was sent (master): wait for the su/sudo reaction (~1 ms) the RED
# control shows; none sent: nothing moves
[[ "$rec" != stopped* ]] || wait_event 5 broken
if healthy && [[ "$rec" == "skipped"$'\t'"$cli" && "$out" == *"SKIPPED c-990"*"under su --pty (pid $su_pid)"* ]]; then
  pass "1 a CLI under su --pty is never SIGSTOPped: record skipped, both terminals raw, nothing stopped"
else fail "1 $(seen); record: $rec; out: $out"; fi

# 2. the drain's continue after it
out="$(run 'spl_paused_sigcont "$SPOOL_ROOT" c-990 drain 0 '"$P"' '"$AT")"
if healthy && [[ "$(state "$cli")" == S ]]; then
  pass "2 after the drain's SIGCONT: the CLI runs, both terminals raw, nothing stopped"
else fail "2 after SIGCONT: $(seen); CLI state $(state "$cli"); out: $out"; fi

[[ $fails -eq 0 ]] && echo "spl-paused-sigstop-su-pty: all passed" || { echo "spl-paused-sigstop-su-pty: $fails failure(s)"; exit 1; }
