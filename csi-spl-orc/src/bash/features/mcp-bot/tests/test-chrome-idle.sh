#!/usr/bin/env bash
# The idle timeout of mcp-start-chrome.sh (section 8), with no real browser:
# a fake `npx` stands in for the MCP server (records the bytes it is sent)
# and sleeping processes carrying --user-data-dir stand in for Chrome.
#  - client bytes reach the server unchanged, including a last line with no
#    newline
#  - requests keep the browser alive; after IDLE_SEC without one the MAIN
#    browser of THIS profile is closed, and nothing else: not a --type= child
#    of it, not another profile's browser
#  - stdin EOF and SIGTERM both end the wrapper with no relay, watchdog or
#    stamp left behind
#  - MCP_BOT_CHROME_IDLE_SEC=0 starts no watchdog and closes nothing
#  - the process count names one wrapper and one watchdog: a `$(...)` copy of
#    the watchdog is not a watchdog, a second real one is (SPL-9448)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$(dirname "${BASH_SOURCE[0]}")/../../../tests/wait-event.inc.sh"
W="$T_SCRIPTS/mcp-start-chrome.sh"
t_sandbox

mkdir -p "$T_TMP/bin"
cat > "$T_TMP/bin/npx" <<'NPX'
#!/usr/bin/env bash
exec cat > "$FAKE_SERVER_IN"
NPX
chmod +x "$T_TMP/bin/npx"
export PATH="$T_TMP/bin:$PATH"

# alive and not a zombie (the fakes are our children until reaped)
up() {
  local s
  s=$(ps -o stat= -p "$1" 2>/dev/null) || return 1
  case "$s" in Z*) return 1 ;; esac
}
# children must not inherit fd 7: a writer they hold keeps stdin from ever EOF-ing
fake() { python3 -c 'import time; time.sleep(300)' "$@" 7>&- & T_PIDS="${T_PIDS:-} $!"; }
# exact cmdline: an unanchored match also counts any caller whose command
# line merely mentions the script path (e.g. a `bash -c "... $W ..."`)
same_cmd() { pgrep -fx -- "bash $W"; }
# "<wrapper> <watchdog> <other>": how many processes running as `bash $W` are
# the wrapper $1, a watchdog (a child of it) and anything else (a second
# wrapper, a watchdog its wrapper left behind). Not counted: a copy the
# watchdog forks for a moment, for each `$(...)` and before each exec, which
# runs as `bash $W` too (SPL-9448: 14 of 528 samples on a busy box showed 3).
# Such a copy is a child of another `bash $W` that is not the wrapper, or,
# orphaned when the watchdog ended, writes to the pipe its parent read.
procs() {  # WRAPPER_PID
  local all pid pp w=0 d=0 x=0
  all=" $(same_cmd | tr '\n' ' ') "
  for pid in $all; do
    pp=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    [ -n "$pp" ] || continue
    if [ "$pid" = "$1" ]; then w=$((w + 1)); continue; fi
    case "$all" in *" $pp "*) [ "$pp" = "$1" ] || continue ;; esac
    [ -p "/proc/$pid/fd/1" ] && continue
    # gone, or exec'd into its command, since the pgrep: not a process of ours
    [ "$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)" = "bash $W " ] || continue
    if [ "$pp" = "$1" ]; then d=$((d + 1)); else x=$((x + 1)); fi
  done
  echo "$w $d $x"
}
# the python relay only: the watchdog's `stat` of the stamp names it too
relays() { pgrep -f -- "^python3 -c .* $MCP_BOT_HOME/run/chrome-activity-[0-9]+$" | wc -l; }
wait_gone() {  # PID SECS
  local i
  for i in $(seq 1 "$(( $2 * 10 ))"); do up "$1" || return 0; sleep 0.1; done
  return 1
}
start() {  # ID — runs the wrapper with stdin on a fifo held open by fd 7
  rm -f "$T_TMP/in"; mkfifo "$T_TMP/in"
  exec 7<>"$T_TMP/in"
  export FAKE_SERVER_IN="$T_TMP/server-in-$1"
  MCP_BOT_AGENT_ID="$1" bash "$W" <"$T_TMP/in" >"$T_TMP/out-$1" 2>"$T_TMP/err-$1" 7>&- &
  WPID=$!; T_PIDS="${T_PIDS:-} $WPID"
  # set up = the relay and the server run; until then the wrapper itself
  # forks short `bash $W` copies with no pipe on stdout
  wait_event 20 started || nok "wrapper $1 started (no relay or server)"
}
started() { [ "$(relays)" = 1 ] && [ -e "$FAKE_SERVER_IN" ]; }

# ── 1. activity, idle close, scope of the kill, EOF exit ────────────────────
export MCP_BOT_CHROME_IDLE_SEC=8 MCP_BOT_CHROME_IDLE_POLL_SEC=1
start t1
PROF="$MCP_BOT_HOME/cr-profile-t1"
fake "--user-data-dir=$PROF";                  MAIN=$!
fake --type=renderer "--user-data-dir=$PROF";  CHILD=$!
fake "--user-data-dir=$PROF-other";            OTHER=$!
: > "$T_TMP/sent"
for i in $(seq 1 12); do
  printf '{"id":%d}\n' "$i" | tee -a "$T_TMP/sent" >&7
  sleep 1
done
check "requests every 1s keep the browser up past IDLE_SEC=8" up "$MAIN"
eq "one wrapper, its one watchdog, nothing else" "1 1 0" "$(procs "$WPID")"
sleep 11
check "idle > 8s closes the main browser" wait_gone "$MAIN" 2
check "its --type= child is not targeted" up "$CHILD"
check "another profile's browser is untouched" up "$OTHER"
has "the close is logged with its pid" "closing browser pid $MAIN " "$(cat "$T_TMP/err-t1")"
eq "exactly one close" 1 "$(grep -c 'closing browser pid' "$T_TMP/err-t1")"
eq "nothing written to the MCP stdout channel" "" "$(cat "$T_TMP/out-t1")"
printf 'tail-no-newline' | tee -a "$T_TMP/sent" >&7
exec 7>&-
check "stdin EOF ends the wrapper" wait_gone "$WPID" 10
check "server got the client bytes unchanged" cmp -s "$T_TMP/sent" "$FAKE_SERVER_IN"
eq "no relay left" 0 "$(relays)"
eq "no wrapper or watchdog left" "0 0 0" "$(procs "$WPID")"
eq "no stamp left" "" "$(cd "$MCP_BOT_HOME/run" && compgen -G 'chrome-activity-*' || true)"

# ── 2. SIGTERM while the client still holds stdin open ──────────────────────
export MCP_BOT_CHROME_IDLE_SEC=600
start t2
kill -TERM "$WPID"
check "SIGTERM ends the wrapper" wait_gone "$WPID" 10
sleep 0.5
eq "no relay left after SIGTERM" 0 "$(relays)"
eq "no wrapper or watchdog left after SIGTERM" "0 0 0" "$(procs "$WPID")"
exec 7>&-

# ── 3. IDLE_SEC=0 disables the watchdog ─────────────────────────────────────
export MCP_BOT_CHROME_IDLE_SEC=0
start t3
fake "--user-data-dir=$MCP_BOT_HOME/cr-profile-t3"; MAIN3=$!
eq "the wrapper and no watchdog" "1 0 0" "$(procs "$WPID")"
sleep 3
check "browser stays up with the timeout off" up "$MAIN3"
exec 7>&-
check "stdin EOF ends the wrapper" wait_gone "$WPID" 10

# ── 4. a copy the watchdog forks is not a second watchdog ───────────────────
# A `stat` that waits while $HOLD exists keeps the watchdog's
# `$(stat ... || date +%s)` copy in place, so the moment a busy box catches
# now and then is there every time.
export HOLD="$T_TMP/hold-stat"
cat > "$T_TMP/bin/stat" <<'STAT'
#!/usr/bin/env bash
while [ -e "$HOLD" ]; do sleep 0.1; done
exec /usr/bin/stat "$@"
STAT
chmod +x "$T_TMP/bin/stat"
: > "$HOLD"
export MCP_BOT_CHROME_IDLE_SEC=600
start t4
held() { [ "$(same_cmd | wc -l)" -ge 3 ]; }
check "the watchdog's copy is held" wait_event 20 held
eq "the count by command line alone sees 3 (the SPL-9448 red)" 3 "$(same_cmd | wc -l)"
eq "the copy is not counted: one wrapper, one watchdog" "1 1 0" "$(procs "$WPID")"
eq "the held stat is not a relay" 1 "$(relays)"
rm -f "$HOLD"
exec 7>&-
check "stdin EOF ends the wrapper" wait_gone "$WPID" 10

# ── 5. a second real watchdog is counted ────────────────────────────────────
# Wrapper t5b is killed with no cleanup: its watchdog lives on until its next
# poll (30 s) beside wrapper t5a and its own watchdog.
start t5a
A="$WPID"
rm -f "$T_TMP/in-b"; mkfifo "$T_TMP/in-b"
exec 8<>"$T_TMP/in-b"
FAKE_SERVER_IN="$T_TMP/server-in-t5b" MCP_BOT_CHROME_IDLE_POLL_SEC=30 \
  MCP_BOT_AGENT_ID=t5b bash "$W" <"$T_TMP/in-b" >/dev/null 2>"$T_TMP/err-t5b" 7>&- 8>&- &
B=$!; T_PIDS="$T_PIDS $B"
b_dog() { pgrep -P "$B" -fx -- "bash $W"; }
# as in start(): before its relay (the 2nd beside t5a's) and its server run, a
# `bash $W` child of t5b can be a short copy it forks, not the watchdog
b_has_dog() {
  [ "$(relays)" = 2 ] && [ -e "$T_TMP/server-in-t5b" ] && b_dog >/dev/null
}
check "wrapper t5b has its watchdog" wait_event 20 b_has_dog
BDOG=$(b_dog); T_PIDS="$T_PIDS $BDOG"
kill -KILL "$B"; wait "$B" 2>/dev/null
check "wrapper t5b is gone" wait_gone "$B" 10
check "its watchdog is still up" up "$BDOG"
eq "the left-behind watchdog makes the count red" "1 1 1" "$(procs "$A")"
exec 7>&-
check "stdin EOF ends wrapper t5a" wait_gone "$A" 10
eq "only the left-behind watchdog is left" "0 0 1" "$(procs "$A")"
BSLEEP=$(pgrep -P "$BDOG" -x sleep)
kill "$BDOG" ${BSLEEP:+"$BSLEEP"} 2>/dev/null
exec 8>&-
check "the left-behind watchdog ends" wait_gone "$BDOG" 10
eq "nothing left" "0 0 0" "$(procs "$A")"

t_done
