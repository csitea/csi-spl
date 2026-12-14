#!/usr/bin/env bash
# test-seat-exit-resume.sh — do_spl_seat_exit_resume brings a recorded seat
# whose CLI has exited back in its own session, and no other (SPL-7919). The
# real action, the real do_spl_agent_identity_restore and the real
# restore-claude.sh run a stub claude on a private tmux server; the clock is
# SEAT_RESUME_NOW. No live agent, spool root or tmux server is touched.
#
#   1. a seat whose CLI exits is resumed: --resume <its sid>, the permission
#      flag, its worktree, the same pane, one window; never before the grace
#   2. a seat ended or held on purpose is never resumed, one case per record:
#      done, rebirth, heldout (both files), work-window-held, .human-hold, a
#      retired registry row, no identity record, a gone worktree. Control: a
#      done older than the session start (a reused id) is resumed
#   3. a running seat is untouched: same pid, one start
#   4. never a second copy: a live process carries the id while its window is
#      a bare shell; a live process with no id holds the session (refused); a
#      window closed over a live process; two ticks at once
#   5. a seat that exits again each time: N starts with the backoff between
#      them, ONE alert, nothing after; an alert that fails to leave is sent
#      again, once. Brought back by hand, its tries start from zero
#   6. all seats down at once: one start per tick, none at the load limit
#   7. a dead claude login: every due try counted, none started, ONE alert for
#      the box and not one per seat
#   8. a person's command running at the left prompt is not killed, also when
#      the same window has a second pane at a bare prompt
#   9. the dry run starts and writes nothing; a fenced box starts nothing
#  10. what cannot be read is said and starts nothing: no registry.tsv (rc 1,
#      the tries stay), no tmux server (rc 0), no state dir (rc 1)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
unset SPOOL_HUB_URL SPOOL_BOX_ID
H="$T_TMP/home"; W="$T_TMP/wt"; ST="$T_TMP/state"; LC="$T_TMP/login"; ORC="$T_REPO/csi-spl-orc"
mkdir -p "$T_TMP/bin" "$T_TMP/mode" "$H" "$W" "$LC" "$SPOOL_ROOT/agents" "$SPOOL_ROOT/dispatch/wd"
export SPOOL_HARNESS_SIDECAR=off HISTFILE="$T_TMP/hist" CLAUDE_BIN="$T_TMP/bin/claude"
export AI_TRANSCRIPT_HOME="$H" AI_OWNER_HOP=0 LOGIN_STATE_DIR="$LC" SEAT_RESUME_STATE_DIR="$ST"
export IDENTITY_RESTORE_SETTLE=0 ROTATE_LOG="$SPOOL_ROOT/dispatch/rotate.log"
export SEAT_RESUME_LOADAVG="$T_TMP/load" SEAT_RESUME_SEND="$T_TMP/bin/send" STUB_DIR="$T_TMP"
echo "0.10 0.10 0.10 1/1 1" >"$T_TMP/load"

# The stub CLI: logs its start; mode/<id> = stay keeps it running as a process
# whose argv[0] is claude and that carries --resume <sid>, else it exits.
cat >"$CLAUDE_BIN" <<'STUB'
#!/usr/bin/env bash
echo "$SPOOL_AGENT_ID|$PWD|${TMUX_PANE:-}|$*" >>"$STUB_DIR/starts"
[ "$(cat "$STUB_DIR/mode/$SPOOL_AGENT_ID" 2>/dev/null)" = stay ] || exit 0  # not 1: the adapter then starts it again without the kick
sid=""; while [ $# -gt 0 ]; do [ "$1" = --resume ] && sid="$2"; shift; done
echo "stub up"
exec -a claude bash -c 'while [ ! -e "$STUB_DIR/stop" ]; do sleep 1; done' claude --resume "$sid"
STUB
printf '#!/bin/sh\n[ -e "%s/send.fail" ] && exit 13\nfor a; do l="$a"; done\nprintf "ALERT %%s\\n" "$l" >>"%s/alerts"\n' "$T_TMP" "$T_TMP" >"$SEAT_RESUME_SEND"
chmod +x "$CLAUDE_BIN" "$SEAT_RESUME_SEND"

FUNC="$ORC/src/bash/run/spl-seat-exit-resume.func.sh"
tick() {  # NOW [VAR=val ...]
  local now="$1"; shift
  env PROJ_PATH="$ORC" FUNC="$FUNC" DRY_RUN=0 SEAT_RESUME_NOW="$now" "$@" bash -c '
    set -uo pipefail; do_log() { echo "$*"; }
    source "$FUNC"
    do_spl_seat_exit_resume' 2>&1
}
pane_f() { tmux -S "$SPOOL_TMUX_SOCKET" display -p -t "$1" "$2"; }
at_prompt() { (. "$T_FEAT/lib/spool-env.inc.sh"; spool_tty_at_shell "$(pane_f "$1" '#{pane_tty}')"); }
starts() { grep -c "^$1|" "$T_TMP/starts" 2>/dev/null || true; }
started_n() { [ "$(starts "$1")" = "$2" ]; }
alerts() { grep -c '^ALERT ' "$T_TMP/alerts" 2>/dev/null || true; }
live_pid() { pgrep -f "^claude .*--resume s-$1\$" | sed -n 1p; }
is_live() { [ -n "$(live_pid "$1")" ]; }
is_gone() { ! is_live "$1"; }
windows() { tmux -S "$SPOOL_TMUX_SOCKET" list-windows -a -F '#{window_name}' | grep -c "^$1"; }
record() {  # ID
  local sl; sl="$(printf '%s' "$W/$1" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$W/$1" "$SPOOL_ROOT/$1/lifetime" "$H/.claude/projects/$sl"
  echo '{"type":"user"}' >"$H/.claude/projects/$sl/s-$1.jsonl"
  printf '%s\tclaude\t%%0\t%s\t20261001T000000Z\n' "$1" "$W/$1" >>"$SPOOL_ROOT/registry.tsv"
  printf '{\n "alive": true,\n "id": "%s",\n "kind": "claude",\n "pid": 4000000,\n "proc_start": "1",\n "session_id": "s-%s",\n "title": "lane",\n "tmux_session": "t",\n "updated_at": "2026-10-01T02:00:00Z",\n "v": 1,\n "worktree": "%s"\n}\n' \
    "$1" "$1" "$W/$1" >"$SPOOL_ROOT/agents/$1.json"
}
# A recorded seat in its window, its first CLI started by the real adapter;
# the pane id in P_<nnn>. MODE exit: waits for the left prompt; stay: for it up.
seat() {  # ID exit|stay
  local p
  record "$1"; echo "$2" >"$T_TMP/mode/$1"
  p="$(t_window "$1 lane" "env RESTORE_KEEP_HOLD=1 bash $T_SCRIPTS/restore-claude.sh $1 $W/$1 s-$1; :")"
  printf -v "P_${1#c-}" '%s' "$p"
  if [ "$2" = stay ]; then wait_event 30 is_live "$1"; else wait_event 30 started_n "$1" 1 && wait_event 30 at_prompt "$p"; fi ||
    nok "fixture: $1 did not reach '$2'"
}
drop() { local p="P_${1#c-}"; tmux -S "$SPOOL_TMUX_SOCKET" kill-pane -t "${!p}" 2>/dev/null; }
settled() { wait_event 30 started_n "$1" "$2" && wait_event 30 at_prompt "$3"; }  # ID N PANE

t_tmux
N=1800000000

# --- 9 the dry run, 1 the resume, 3 a running seat ---------------------------
seat c-901 exit; seat c-902 stay; pid2="$(live_pid c-902)"
echo stay >"$T_TMP/mode/c-901"
out="$(tick $N DRY_RUN=1 SEAT_RESUME_GRACE_S=0)"
has "9. the dry run plans c-901's own session" "PLAN    c-901: try 1 of 4: resume its session s-c-901 in its window" "$out"
eq "9. ... starts nothing" 1 "$(starts c-901)"
check "9. ... and writes no state" test ! -e "$ST"
out="$(tick $N)"
has "1. the first tick only notes it" "DOWN    c-901" "$out"
eq "1. ... no start inside the grace" 1 "$(starts c-901)"
date +%s >"$SPOOL_ROOT/dispatch/wd/fenced"
out="$(tick $((N + 130)))"
has "9. a fenced box starts nothing" "nothing started: fenced" "$out"
eq "9. ... no start" 1 "$(starts c-901)"
mv "$SPOOL_ROOT/dispatch/wd/fenced" "$T_TMP/fenced.was"
out="$(tick $((N + 130)))"
has "1. c-901 is started in its own pane" "[$P_901] in place" "$out"
check "1. ... and runs" wait_event 30 is_live c-901
last="$(grep '^c-901|' "$T_TMP/starts" | tail -1)"
has "1. ... in its own worktree and the same pane" "c-901|$W/c-901|$P_901|" "$last"
has "1. ... its own session" "--resume s-c-901 " "$last "
has "1. ... with the permission flag" "--dangerously-skip-permissions" "$last"
eq "1. ... one window carries it" 1 "$(windows c-901)"
tick $((N + 400)) >/dev/null; tick $((N + 9000)) >/dev/null
eq "3. the running seat c-902 was started once" 1 "$(starts c-902)"
eq "3. ... and is the same process" "$pid2" "$(live_pid c-902)"
eq "1. c-901, up again, is not started again" 2 "$(starts c-901)"
drop c-901; drop c-902

# --- 2 ended or held on purpose ----------------------------------------------
N=$((N + 100000))
ids="c-911 c-912 c-913 c-914 c-915 c-916 c-917 c-918 c-919"
for i in $ids c-920; do seat "$i" exit; echo stay >"$T_TMP/mode/$i"; done
L="$SPOOL_ROOT"
date -u +%FT%TZ >"$L/c-911/lifetime/done"; : >"$L/c-912/lifetime/rebirth"; echo x >"$L/c-913/lifetime/heldout"
echo x >"$L/dispatch/wd/c-914.heldout"; echo "label=w" >"$L/c-915/lifetime/work-window-held"
echo $((N + 5000)) >"$L/c-916/.human-hold"
grep -v '^c-917' "$L/registry.tsv" >"$T_TMP/reg" && grep '^c-917' "$L/registry.tsv" >"$L/registry.retired.tsv" && cp "$T_TMP/reg" "$L/registry.tsv"
mv "$L/agents/c-918.json" "$T_TMP/c-918.json"; mv "$W/c-919" "$W/c-919.gone"
touch -d '2026-10-01T00:00:00Z' "$L/c-920/lifetime/done"; echo '{"started":"2026-10-02T00:00:00Z"}' >"$L/c-920/lifetime/session.json"
out="$(tick $N)"; out+="$(tick $((N + 130)))"; tick $((N + 260)) >/dev/null; tick $((N + 1300)) >/dev/null
for i in $ids; do
  eq "2. $i, ended or held on purpose, is never started" 1 "$(starts "$i")"
  has "2. ... and is named" "LEFT    $i: " "$out"
done
check "2. control: c-920, a done older than its session, is resumed" wait_event 30 started_n c-920 2
for i in $ids c-920; do drop "$i"; done

# --- 4 never a second copy ---------------------------------------------------
N=$((N + 100000))
seat c-921 exit; seat c-922 exit; seat c-923 stay; seat c-924 exit
for i in c-921 c-922 c-924; do echo stay >"$T_TMP/mode/$i"; done
# A live stub CLI outside tmux, no child of this shell: the identity map reads
# only the outermost agent CLI of a process tree, and this test may run in one.
other() {  # SID ENV...
  local sid="$1"; shift
  env "$@" setsid -f bash -c 'exec -a claude bash -c "while [ ! -e \"\$STUB_DIR/stop.other\" ]; do sleep 1; done" claude --resume "$0"' "$sid" </dev/null >/dev/null 2>&1
}
other s-c-921x SPOOL_AGENT_ID=c-921; other s-c-922 -u SPOOL_AGENT_ID
drop c-923
wait_event 5 is_gone c-923 && other s-c-923 SPOOL_AGENT_ID=c-923
for i in c-921x c-922 c-923; do wait_event 30 is_live "$i" || nok "fixture: no live $i"; done
out="$(tick $N)"
hasnt "4. c-921, its id alive elsewhere, does not count as down" "c-921" "$out"
(flock -n 9; tick $((N + 130))) 9>>"$ST/tick.lock" >"$T_TMP/o1"
has "4. a tick that finds another at work skips" "another tick holds" "$(cat "$T_TMP/o1")"
eq "4. ... and starts nothing" 1 "$(starts c-924)"
tick $((N + 130)) >"$T_TMP/o1" & a=$!; tick $((N + 130)) >"$T_TMP/o2" & b=$!; wait "$a" "$b"
tick $((N + 260)) >/dev/null; tick $((N + 400)) >/dev/null
wait_event 30 started_n c-924 2
eq "4. c-921, a live process carries its id: no second copy" 1 "$(starts c-921)"
eq "4. c-922, another process holds its session: refused" 1 "$(starts c-922)"
eq "4. c-923, its window closed: not started" 1 "$(starts c-923)"
eq "4. ... and no new window" 0 "$(windows c-923)"
eq "4. c-924, two ticks at once: started once" 2 "$(starts c-924)"
touch "$T_TMP/stop.other"  # they end themselves
for i in c-921x c-922 c-923; do wait_event 30 is_gone "$i" || nok "fixture: the live $i did not end"; done
for i in c-921 c-922 c-924; do drop "$i"; done

# --- 5 N failed tries, one alert ---------------------------------------------
N=$((N + 100000)); seat c-931 exit; : >"$T_TMP/alerts"
tick $N >/dev/null
tick $((N + 120)) >/dev/null; settled c-931 2 "$P_931"
tick $((N + 180)) >/dev/null
eq "5. no second try inside the backoff" 2 "$(starts c-931)"
tick $((N + 240)) >/dev/null; settled c-931 3 "$P_931"
tick $((N + 780)) >/dev/null
eq "5. the second backoff is longer" 3 "$(starts c-931)"
tick $((N + 840)) >/dev/null; settled c-931 4 "$P_931"
tick $((N + 2640)) >/dev/null; settled c-931 5 "$P_931"
eq "5. no alert before the last try failed" 0 "$(alerts)"
: >"$T_TMP/send.fail"
out="$(tick $((N + 2800)))"
has "5. it gives up" "GAVE UP c-931: down again after 4 tries" "$out"
has "5. an alert that does not leave is said" "was not sent" "$out"
mv "$T_TMP/send.fail" "$T_TMP/send.was"
for k in 2860 2920 9000 90000; do tick $((N + k)) >/dev/null; done
eq "5. exactly one alert" 1 "$(alerts)"
has "5. ... naming the seat" "- c-931: 4 tries" "$(cat "$T_TMP/alerts")"
eq "5. 4 tries and no more" 5 "$(starts c-931)"
echo stay >"$T_TMP/mode/c-931"
tmux -S "$SPOOL_TMUX_SOCKET" respawn-pane -k -t "$P_931" "bash $T_SCRIPTS/restore-claude.sh c-931 $W/c-931 s-c-931"
wait_event 30 is_live c-931
(. "$T_FEAT/lib/agent-identity.inc.sh"; ai_record --apply) >/dev/null  # the box's every-minute reconcile
tick $((N + 90100)) >/dev/null
eq "5. brought back by hand, its tries start from zero" "0 0 0 0 " "$(cat "$ST/c-931")"
drop c-931

# --- 6 all seats at once -----------------------------------------------------
N=$((N + 200000)); all="c-941 c-942 c-943 c-944"
for i in $all; do seat "$i" exit; echo stay >"$T_TMP/mode/$i"; done
total() { grep -cE '^c-94[1-4]\|' "$T_TMP/starts"; }
total_is() { [ "$(total)" = "$1" ]; }
tick $N >/dev/null
echo "$(nproc).00 0 0 1/1 1" >"$T_TMP/load"
out="$(tick $((N + 130)))"
has "6. at the load limit nothing starts" "the box load is 100% of its cpus (limit 80%)" "$out"
eq "6. ... no start" 4 "$(total)"
echo "0.10 0 0 1/1 1" >"$T_TMP/load"
for k in 1 2 3 4; do
  tick $((N + 130 + k * 60)) >/dev/null
  check "6. tick $k starts one seat" wait_event 30 total_is $((4 + k))
done
tick $((N + 600)) >/dev/null
eq "6. all 4 are up, each started once" 8 "$(total)"
for i in $all; do drop "$i"; done

# --- 7 a dead login ----------------------------------------------------------
N=$((N + 100000)); all="c-951 c-952 c-953"; : >"$T_TMP/alerts"
for i in $all; do seat "$i" exit; done
t7() { echo "$((N + $1)) expired x" >"$LC/probe"; tick $((N + $1)); }
out="$(for k in 0 130 250 850 2650; do t7 "$k"; done)"
has "7. a due try is counted, not started" "TRY     c-953: 4 of 4 counted, not started: login expired" "$out"
eq "7. ... no start" 3 "$(grep -cE '^c-95[1-3]\|' "$T_TMP/starts")"
t7 2800 >/dev/null; t7 2860 >/dev/null; seat c-954 exit
for k in 2900 3030 3150 3750 5550 5700 5760; do t7 "$k" >/dev/null; done
has "7. a later seat gave up too" "4 $((N + 5550)) $((N + 2900)) $((N + 5700)) login expired" "$(cat "$ST/c-954")"
eq "7. one alert for the box, not one per seat" 1 "$(alerts)"
has "7. ... naming the login" "The claude login of this box is dead" "$(cat "$T_TMP/alerts")"
echo "$N ok" >"$LC/probe"
for i in $all c-954; do drop "$i"; done

# --- 8 a person's command at the left prompt ---------------------------------
N=$((N + 100000)); seat c-961 exit; echo stay >"$T_TMP/mode/c-961"
tmux -S "$SPOOL_TMUX_SOCKET" send-keys -t "$P_961" "sleep 601" Enter
busy() { ! at_prompt "$P_961"; }
wait_event 30 busy
tick $N >/dev/null; tick $((N + 130)) >/dev/null
eq "8. a command running at the prompt is not killed for a resume" 1 "$(starts c-961)"
P_962="$(tmux -S "$SPOOL_TMUX_SOCKET" split-window -d -t "$P_961" -P -F '#{pane_id}' 'bash --norc')"
wait_event 30 at_prompt "$P_962"
# 0: no pane counts as a start still coming up, as for a seat older than a minute
tick $((N + 300)) IDENTITY_RESTORE_COMING_UP_S=0 >/dev/null; tick $((N + 430)) IDENTITY_RESTORE_COMING_UP_S=0 >/dev/null
eq "8. ... nor for a second pane at a bare prompt" 1 "$(starts c-961)"
check "8. ... the command still runs" busy
drop c-962; drop c-961

# --- 10 what cannot be read --------------------------------------------------
N=$((N + 100000)); seat c-971 exit; echo stay >"$T_TMP/mode/c-971"
tick $N >/dev/null; was="$(cat "$ST/c-971")"
mv "$SPOOL_ROOT/registry.tsv" "$T_TMP/reg.gone"
out="$(tick $((N + 130)))"; rc=$?
has "10. no registry.tsv is said" "FATAL cannot read $SPOOL_ROOT/registry.tsv" "$out"
eq "10. ... rc 1, no start, its state kept" "1 1 $was" "$rc $(starts c-971) $(cat "$ST/c-971")"
mv "$T_TMP/reg.gone" "$SPOOL_ROOT/registry.tsv"
out="$(tick $((N + 130)) SPOOL_TMUX_SOCKET="$T_TMP/no.sock")"; rc=$?
has "10. no tmux server is said" "no tmux server answers on" "$out"
eq "10. ... rc 0, no start" "0 1" "$rc $(starts c-971)"
out="$(tick $((N + 130)) SEAT_RESUME_STATE_DIR="$T_TMP/load/x")"; rc=$?
has "10. a state dir that cannot be made is said" "FATAL cannot create" "$out"
eq "10. ... rc 1, no start" "1 1" "$rc $(starts c-971)"
tick $((N + 130)) >/dev/null
check "10. control: with all three back it is resumed" wait_event 30 started_n c-971 2
drop c-971
t_done
