#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the hourly rotation of every agent (do_spl_lane_rotate on
#          spl-rotate-lib.func.sh) and do_spl_agent_age_check, in a sandbox.
#          Nothing real is touched: processes live in a fake /proc
#          (LEASE_PROC_ROOT), tmux is a stub keeping panes in a file, the
#          spawn starts a fake agent that runs ONLY its seed's ack line, the
#          spool send, kill, the identity map and the login probe are stubs.
#          The action runs under `set -E` + an ERR trap: a lint on strays, ./run clears its own.
#   1. 2 healthy ticks in a row (every session young) = 0 stops, 0 notes
#   2. a lane mid-push at 50 min is warned once and DEFERred (red control:
#      the same lane without the push is rotated)
#   3. the full flow: new session in a new window, same id, same worktree,
#      ack, old /exit, old window closed, the map on the new pid, DONE
#   4. 2 ticks inside the hour = 1 rotation; a seat rotated < 60 min ago is
#      never stopped again, even with an old pid
#   5. the cap: 5 lanes past their deadline, cap 3 = 3 workers; the next tick
#      while they run = 0
#   6. a dead login = 0 rotations + 1 alert to the dispatch holder (a second
#      tick: no second alert)
#   7. the deadline: a busy lane at 58 min is rotated anyway, the handoff
#      names what was in flight
#   8. role seats: the orch seat this box rotates is left out, a standby
#      dispatcher seat is rotated; an ACCEPTED lane is left to the orchestrator
#   9. a mistral (vibe) lane is rotated with its own kind
#  10. a forged ack is refused (exit 3)
#  11. do_spl_agent_age_check: a 70-min session = exit 1 and its line; none =
#      exit 0; the tick reports it to the dispatch holder once
#  12. the manifest row and its executable cron script
#  14. a lane whose /exit opens the background-work picker: Enter on "Exit and
#      stop tasks", gone without SIGTERM
#  18. a human hold (.human-hold, future epoch) = no rotation, nothing
#      stopped (tick and worker); a hold expired for longer than the grace
#      or a garbage hold = rotated
#  15. the new session's FIRST prompt carries the ACK-COMMAND (n=4 rotations
#      on 2026-10-11 never opened the seed it pointed to): the fake agent acks
#      from its first prompt only; spawn-core renders SPAWN_PROMPT_HEAD_FILE on
#      top; spawn-window forwards it into the pane
#  19. a busy child whose command spans lines (a heredoc, a bash -c script) is
#      reported as ONE line of at most 120 characters (SPL-2841)
#  20. a new pane that never starts its agent (stopped on a git login
#      prompt, SPL-2864): FAIL SPAWN names the screen, the NEW window is
#      closed, the old one keeps its name, its pid and the lane
#  21. SPL-2898 (E): the old window gone before SPAWN renames it: SPAWN SKIP
#      retired with tmux's reason, no FAIL, no note, ctx ABORT
#  22. SPL-3779: a lane whose vendor is on its limit (the lane's own watchdog
#      S2 kind=limit; for agy any a- seat's) is SKIPped before SPAWN, logged
#      with the reset, never a failure; a lane on a vendor without a limit is
#      rotated in the same tick (control); the verdict gone = rotated
#  24. SPL-3812: an a- seat's pane shows agy's quota banner (fixture
#      wd-situations/s2-agy-quota.pane, "Resets in 2h"): the agy lane is
#      SKIPped with ONE log line naming the reset, nothing spawned, no note;
#      controls: no banner, a reset already past, a c- lane = rotated
#  25. SPL-3982: a tmux call into the old pane hangs during RETIRE: each
#      call is bounded, the old pid gets SIGTERM, DONE with one session
#  26. SPL-3982: another session of the id starts after GATE in its own pane
#      (a hand restore): retired by its own pid, its window closed; control:
#      a process of the id in the NEW pane is left and counted
#  27. SPL-4358: one tick reads each vendor's limit once (counted at the
#      wrapper and at each of the 4 readers: 8 claude lanes = 1 read, 2
#      mistral = 1; the grok and agy readers 0, no lane of theirs); with claude on its limit, 4 claude lanes = 1 read and
#      4 SKIPs on that verdict; it no longer bounds a tick's per-lane cost outside the
#      limit read, e.g. spl_lane_rotate_accepted; the wd scan of 300 verdict
#      files runs no awk and one stat, and still finds the limit
#  28. SPL-4590: a SPAWN stopped on a vendor limit dialog with no S2 verdict on
#      the box (the old session still writes clean ones): ONE spawn, ONE FAIL,
#      then SKIP until the window ends or a seat started after the record runs
#      clean; controls: no limit = rotated, an old clean verdict never lifts it,
#      another dialog records nothing, a claude record leaves a grok lane alone.
#      Red control (origin/master): two spawns.
#  29. SPL-4820: a pre-push / push gate under the lane is never cut at the
#      deadline: DEFER gate at 58 and at 70 min, one line naming the gate;
#      the gate gone = rotated on the next tick; with a cap set
#      (ROTATE_LANE_GATE_MAX_AGE=7200, off by default since SPL-7618), a gate
#      older than it = rotated anyway, the handoff naming it;
#      the youngest gate decides (an old hung push never hides a live gate)
#      and past the cap the handoff names the gate, not an older busy match;
#      c-294's live gate is a grandchild, so a first-match BFS meets the hung
#      push first (red control deterministic).
#      Red control (origin/master 599a1d393 + this case): rotated mid-gate.
#  30. SPL-5076: a run file counts only as the exact run.<id> of its own live
#      worker (pid + /proc start time, ROTATE_LANE_RUN_PROC is the fake root):
#      a reused pid, a pid-only file and a suffixed name count 0; a dead one
#      is swept (not on a dry run); a worker drops its own file on exit; 3
#      stale files leave the slots to a 4th lane. Red control: origin/master.
#  31. SPL-5577: a seat standing by its brief alone (no lifetime/standing)
#      with a per-item ACCEPTED is rotated, as the GC and the watchdog read
#      it (spl_seat_standing): a "# Seat brief" heading, "You are a STANDING
#      seat"; control: a plain lane with ACCEPTED is still skipped. Red
#      control (origin/master 163f10dc8): both seats SKIP accepted.
#  32. SPL-5728: a pid whose stat vanished mid-scan (a dangling symlink,
#      sorted before the lane's chain, awk pinned to mawk) hides neither a
#      gate (DEFER gate) nor a busy test child (DEFER not quiet); control:
#      the child gone, rotated. Red control (origin/master bba41d0f0): 32a
#      and 32b FAIL, ERRTRAP on the xargs awk of the scan.
#  33. SPL-5848: a pid gone between the /proc walk and its age read has no
#      scan row (0 "operand expected", agents=1); with a second, live process
#      of the id, that row is judged; a non-numeric age is one DEFER line.
#      Red control (origin/master d5bf6534c): operand-expected=1, agents=2.
#  34. SPL-5857: a pid gone before its cmdline read (a stat, no cmdline):
#      spl_lane_rotate_child_match (rc 0) and spl_rotate_cli (rc 1) print no
#      "cmdline: No such file" line to stderr. Red control (origin/master
#      8fcc4ec11): 2 lines, rc 0 and 1.
#  35. SPL-5863: a pid whose environ goes between the -r test and the read
#      (spl_lane_rotate_scan) and a lane with no lifetime dir
#      (spl_lane_rotate_warn, DRY_RUN=0) print no stderr line; rc 0 and 0,
#      the warn's note is still sent. Red control (origin/master f529b3091):
#      1 environ line and 1 rotate.lane.warned line, rc 0 and 0.
#  37. spec 184 row L5 (owner Q4 "rot", Q5 "fb"): a lane spawned with
#      Kind: tests (its lifetime/category.json) and cnf by_kind.tests.claude
#      opus (default.claude sonnet) is rotated through the REAL
#      spawn-window.sh (dry run, model-launch.inc.sh) with the seed
#      spl_lane_rotate_seed writes (no Kind: line) and the env
#      spl_rotate_spawn_try gives it (SPAWN_REUSE_ID=1, SPAWN_START_CHECK=0):
#      its launch carries --model 'opus' once; a model outside the CLI's
#      live list starts without it with L4's WARN (the start-check skip does
#      not skip the live check); a start whose CLI quit with the model is
#      spawned ONCE more on the CLI default, one WARN in rotate.log and the
#      lane journal; control: no model on the line = one start, no WARN.
#      Red control: drop the category.json read of spawn-window.sh sw_category
#      -> the launch carries --model 'sonnet' and 37a fails.
#  38. SPL-7618: c-049's full gate (18:34Z) was cut at 20:34Z by the 2 h cap,
#      1 min before its verdict. With the default config a live gate is never
#      cut at any age: the claude Bash tool's shape (bash -c 'source <snapshot>
#      ... PRE_PUSH_TIER=full ./run -a do_check_pre_push') and the hook's shape
#      (git push -> .git/hooks/pre-push -> do_check_pre_push), both 121 min
#      old in a 125 min session: DEFER gate, 0 spawns, 0 stops; the gate gone,
#      rotated on the next tick. Control: an idle lane in the same ticks
#      rotates on time. Red control (origin/master + this case): c-381 and
#      c-382 rotated mid-gate ("gate past ROTATE_LANE_GATE_MAX_AGE").
#  40. SPL-7829: a lane that owns a gate ticket or slot (a q-* or slot-*.who
#      line naming it in the gate slot dir, ROTATE_LANE_GATE_SLOT_DIR, here a
#      temp dir) is never rotated, whatever its process tree shows: c-068's
#      backgrounded full gate, just started and waiting for a slot, was cut at
#      its deadline (2026-12-13 00:17Z, rc 143). DEFER gate for a ticket and
#      for a slot; another lane's or a dead holder's line defers nothing; past
#      the cap (cnf env.prepush.rotate_defer_max_s) it is rotated, and the
#      old session's gate runs are stopped, their tickets removed: c-336's
#      orc suite ran on as an orphan (ppid 1) after its rotation (2026-12-12
#      20:53Z). Never another lane's run or ticket. Red control
#      (origin/master + this case): 40a/40b rotated, 40d orphan left.
#      40e (SPL-9328): the same for a land gate, whose label ends
#      " [land turn]" after the id. Red control: both 40e lanes rotated.
#  42. SPL-8038: a hold that lapsed < ROTATE_LANE_HOLD_GRACE ago = SKIP (tick
#      and worker); a hold set again after the GATE (here: while the new
#      session starts) = the old session gets no key and no signal and keeps
#      the lane, the new one is closed, ABORT HELD; no START before the time
#      the WARN announced, even for a busy lane past its deadline. Red
#      control (origin/master + this case): 42a, 42b and 42c rotated.
#  43. SPL-7970: a lane lost after its rotation (record gone, no ACCEPTED,
#      done mark or issue end since the start) = ONE note to the orch lease
#      holder, never a second; no note for a finished lane, one closed on
#      purpose, a rotation still running, a live record or a box restarted
#      since. Red control (origin/master + this case): no watch, no note.
#  44. SPL-7970 round 2: a seat a normal closer retired is never LOST, an old
#      ACCEPTED or mark hides no lost lane, a note not sent is tried again.
#      Red control (521795aeb6 + this case): 44a, b, c told LOST; 44f, g no alarm.
#  45. SPL-10288: the action never naps a whole second here (naps counted)
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # rc and M are read inside the check strings (eval)
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
cleanup() { [ -s "$T/sleepers" ] && xargs -r kill <"$T/sleepers" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
S="$T/spool"; D="$S/dispatch"
TCK="$(getconf CLK_TCK)"; UP=100000
export T S D UP TCK

reset() {
  rm -rf "$T/proc" "$T/tmux" "$S" "$T"/*.log "$T"/*.out "$T/ai."* "$T/ack.out" "$T/next" "$T/wt"
  mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$T/wt"
  : >"$T/tmux/panes"
  echo "$UP.00 0.00" >"$T/proc/uptime"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\n' "$(id -un)" "$(id -un)" >"$S/box.env"
  printf 'LEASE_ORCH=c-900\nLEASE_MASTER=c-902\nLEASE_FAILOVER=c-903\nLEASE_FLEET=main\nLEASE_ENV=prd\nLEASE_TENANT=t1\n' >"$D/lease.conf"
  echo "c-900@box-desk $(date +%s)" >"$D/lease.orch"
  echo "c-002@box-b $(date +%s)" >"$D/lease"
  echo 3000 >"$T/next"
}

# lane <id> <age-min> [kind] [pid] [pane]: a live agent in its own pane,
# its spool dirs, a brief and a registry row naming a clean worktree
lane() {
  local id="$1" age=$(( $2 * 60 )) kind="${3:-claude}" pid="${4:-}" pane="${5:-}" comm
  [ -n "$pid" ] || pid=$(( 2000 + ${id##*-} ))
  [ -n "$pane" ] || pane="%${id##*-}"
  mkdir -p "$S/$id/inbox" "$S/$id/outbox" "$S/$id/archive" "$S/$id/lifetime"
  printf '# Brief: the %s task\nFiles: csi-spl-orc/x.sh\n\nDo the thing.\n' "$id" >"$S/$id/lifetime/brief.md"
  wt "$id"
  printf '%s\t%s\t%s\t%s\t20261011T000000Z\tc-001\n' "$id" "$kind" "$pane" "$T/wt/$id" >>"$S/registry.tsv"
  comm=claude; [ "$kind" = mistral ] && comm="Vibe CLI"; [ "$kind" = grok ] && comm=grok; [ "$kind" = agy ] && comm=agy
  "$T/bin/proc" "$pid" "$age" "$id" "$comm" 1 "$kind --seed"
  printf '%s\t%s\t$0\t%s@box\n' "$pane" "$pid" "$id" >>"$T/tmux/panes"
  echo "$pid" >"$T/ai.$id"
}
# wt <id>: a git clone with nothing unpushed
wt() {
  [ -d "$T/origin.git" ] || { git init -q --bare -b master "$T/origin.git"
    git clone -q "$T/origin.git" "$T/seed" 2>/dev/null; git -C "$T/seed" -c user.name=t -c user.email=t@x commit -q --allow-empty -m init
    git -C "$T/seed" push -q origin HEAD:master; }
  git clone -q "$T/origin.git" "$T/wt/$1" 2>/dev/null
}

# --- stubs --------------------------------------------------------------------
mkdir -p "$T/bin"
# proc <pid> <age-s> <id> <comm> <ppid> <cmdline>
cat >"$T/bin/proc" <<'EOF'
#!/usr/bin/env bash
d="$T/proc/$1"; mkdir -p "$d"; echo "$4" >"$d/comm"
printf 'SPOOL_AGENT_ID=%s\0' "$3" >"$d/environ"
printf '%s\0' $6 >"$d/cmdline"
echo "$1 ($4) S $5 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $(( (UP - $2) * TCK ))" >"$d/stat"
printf 'Uid:\t%s\t%s\n' "$(id -u)" "$(id -u)" >"$d/status"
EOF
# tmux: panes "<pane>\t<pid>\t<session>\t<name>[\t<window>]" (no window = a
# window of its own, @<pane number>); kill-window kills every pane of the
# window; exitclose.<pane>: the pane closes when its CLI ends (an agy pane,
# SPL-7665); Enter on /exit ends the pid;
# bgtasks.<pane>: /exit opens the "Background work is running" picker and only
# an Enter on it (1. Exit and stop tasks) ends the pid
cat >"$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; L="$T/tmux/log"
cmd="$1"; shift
tgt="" lit=0 esc=0 fmt="" args=()
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -l) lit=1; shift ;; -a|-p|-J) shift ;; -e) esc=1; shift ;; -F) fmt="$2"; shift 2 ;; -S) shift 2 ;; *) args+=("$1"); shift ;; esac; done
field() { awk -F'\t' -v p="$tgt" -v f="$1" '$1 == p {print $f}' "$P"; }
# panes "<pane> <window>", the window defaulted
wins() { awk -F'\t' '{w = $5; if (w == "") {w = $1; sub(/^%/, "@", w)} print $1" "w}' "$P"; }
# hang.<pane>: a capture or a keypress into it never returns (SPL-3982)
case "$cmd" in capture-pane|send-keys) [ -f "$T/tmux/hang.$tgt" ] && exec sleep 60 ;; esac
case "$cmd" in
  list-panes) case "$fmt" in *window_id*) wins ;; *) awk -F'\t' '{print $2" "$1}' "$P" ;; esac ;;
  list-windows) wins | awk '{print $2}' | sort -u ;;
  display-message) grep -q "^$tgt	" "$P" || exit 1
    case "${args[0]}" in *window_name*) field 4 ;; *session_id*) field 3 ;; *pane_pid*) field 2 ;; *pane_id*) echo "$tgt" ;; esac ;;
  capture-pane) grep -q "^$tgt	" "$P" || exit 1
    if [ -f "$T/tmux/screen.$tgt" ]; then cat "$T/tmux/screen.$tgt"; else printf 'some output\n❯ \n'; fi
    if [ "$esc" = 1 ]; then
      printf '────────\n'
      if [ -s "$T/tmux/typed.$tgt" ]; then awk 'NR == 1 {print "❯ " $0; next} {print "  " $0}' "$T/tmux/typed.$tgt"
      else printf '❯\302\240\033[2mTry "how does <filepath> work?"\033[0m\n'; fi
      printf '────────\n  ⏵⏵ auto mode on\n'
    fi ;;
  rename-window) if [ -f "$T/tmux/gone.$tgt" ]; then rm -f "$T/tmux/gone.$tgt"; pid="$(field 2)"; [ -n "$pid" ] && rm -rf "${T:?}/proc/$pid"
      awk -F'\t' -v p="$tgt" '$1 != p' "$P" >"$P.new" && mv "$P.new" "$P"; fi
    grep -q "^$tgt	" "$P" || { echo "can't find pane: $tgt" >&2; exit 1; }
    awk -F'\t' -v OFS='\t' -v p="$tgt" -v n="${args[0]}" '$1 == p {$4 = n} {print}' "$P" >"$P.new" && mv "$P.new" "$P"
    echo "rename $tgt ${args[0]}" >>"$L" ;;
  send-keys) k="${args[0]}"; echo "keys $tgt $k" >>"$L"
    if [ "$lit" = 1 ]; then printf '%s' "$k" >>"$T/tmux/typed.$tgt"
    elif [ "$k" = C-c ]; then : >"$T/tmux/typed.$tgt"
    elif [ "$k" = Escape ]; then
      [ -f "$T/tmux/escape-stops.$tgt" ] && printf 'working on the lane task\n  ⎿  Interrupted · What should Claude do instead?\n❯ \n' >"$T/tmux/screen.$tgt"
    elif [ "$k" = Enter ]; then
      b="$(cat "$T/tmux/typed.$tgt" 2>/dev/null)"; echo "submit $tgt $b" >>"$L"
      if [ -f "$T/tmux/picker.$tgt" ]; then echo "picker $tgt" >>"$L"; rm -rf "$T/proc/$(field 2)"
      elif [ "$b" = /exit ] && [ -f "$T/tmux/bgtasks.$tgt" ]; then touch "$T/tmux/picker.$tgt"
        printf 'Background work is running\n❯ 1. Exit and stop tasks\n  2. Move to background and exit\n  3. Stay\n' >"$T/tmux/screen.$tgt"
      elif [ "$b" = /exit ]; then rm -rf "$T/proc/$(field 2)"
        [ -f "$T/tmux/exitclose.$tgt" ] && { awk -F'\t' -v p="$tgt" '$1 != p' "$P" >"$P.new" && mv "$P.new" "$P"; }; fi
      : >"$T/tmux/typed.$tgt"
    fi ;;
  kill-window) [ -f "$T/tmux/nokill.$tgt" ] && exit 0; w="$tgt"; [ "${tgt#@}" = "$tgt" ] && { w="$(wins | awk -v p="$tgt" '$1 == p {print $2}')"; [ -n "$w" ] || exit 1; }
    gone="$(wins | awk -v w="$w" '$2 == w {print $1}')"; [ -n "$gone" ] || exit 1
    awk -F'\t' 'NR == FNR {g[$1]; next} !($1 in g)' <(echo "$gone") "$P" >"$P.new" && mv "$P.new" "$P"; echo "kill $tgt" >>"$L" ;;
  *) echo "tmux stub: $cmd" >&2; exit 1 ;;
esac
EOF
# spawn-window.sh: <kind> <ID> <workdir> <seed> <slug> -> "<ID> <pane>"; the
# fake agent runs ONLY the ACK-COMMAND line of its first prompt
# (SPAWN_PROMPT_HEAD_FILE, which spawn-core puts on top of the seed it points to)
cat >"$T/bin/spawn" <<'EOF'
#!/usr/bin/env bash
n="$(cat "$T/next")"; echo $((n + 1)) >"$T/next"
echo "spawn $1 $2 $3 SPAWN_REUSE_ID=${SPAWN_REUSE_ID:-} scope=${SPAWN_LANE_SCOPE:-}" >>"$T/spawn.log"
cp "$4" "$T/seed.$2"
cat "${SPAWN_PROMPT_HEAD_FILE:-/dev/null}" >"$T/prompt.$2" 2>/dev/null
cp -f "$4" "$SPOOL_ROOT/$2/lifetime/brief.md"
printf '%%%s\t%s\t$0\t%s@box\n' "$n" "$n" "$2" >>"$T/tmux/panes"
comm=claude; [ "$1" = mistral ] && comm="Vibe CLI"; [ "$1" = agy ] && comm=agy; [ "$1" = grok ] && comm=grok
"$T/bin/proc" "$n" 0 "$2" "$comm" 1 "$1 --seed"
# at-spawn.hang <pane>: the old pane hangs from now on; at-spawn.extra
# "<pid> <pane|NEW>": another session of the same id starts (a hand restore
# in its own pane, or a child of the new session)
[ -s "$T/at-spawn.hang" ] && touch "$T/tmux/hang.$(cat "$T/at-spawn.hang")"
if [ -s "$T/at-spawn.extra" ]; then read -r xp xpane <"$T/at-spawn.extra"
  if [ "$xpane" = NEW ]; then "$T/bin/proc" "$xp" 0 "$2" claude "$n" "claude -p"
  else "$T/bin/proc" "$xp" 0 "$2" claude 1 "claude --resume x"; printf '%s\t%s\t$0\t%s@box\n' "$xpane" "$xp" "$2" >>"$T/tmux/panes"; fi
fi
rid="$(grep '^ACK-COMMAND:' "$T/prompt.$2" | grep -oE 'ROTATE_ID=[0-9A-Za-z-]+' | cut -d= -f2)"
( sleep 1; ROTATE_CMD=ack ROTATE_ID="$rid" ID="$2" ROTATE_CALLER_PID="$n" "$T/bin/act" >>"$T/ack.out" 2>&1 ) >/dev/null 2>&1 &
echo "$2 %$n"
EOF
cat >"$T/bin/run" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$T/run.log"; exit 1
EOF
cat >"$T/bin/send" <<'EOF'
#!/usr/bin/env bash
from="" to="" kind="" task="" body=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2 ;; --to) to="$2"; shift 2 ;; --kind) kind="$2"; shift 2 ;;
  --task) task="$2"; shift 2 ;; --body) body="$2"; shift 2 ;; *) shift ;; esac; done
# send.rc: one exit code per lost note, in order; 5, 6 and 7 are delivered (spool-send.sh)
rc=0; if [[ "$task" == lane-rotate-lost-* && -s "$T/send.rc" ]]; then rc="$(head -1 "$T/send.rc")"; sed -i 1d "$T/send.rc"; fi
case "$rc" in 0|5|6|7) ;; *) exit "$rc" ;; esac
id="$(cat /proc/sys/kernel/random/uuid)"
j="$(jq -n -c --arg i "$id" --arg f "$from" --arg t "$to" --arg k "$kind" --arg ta "$task" --arg b "$body" \
  '{v:1, msg_id:$i, ts:"2026-10-11T19:00:00Z", from:$f, to:$t, kind:$k, task_id:$ta, body:$b}')"
mkdir -p "$SPOOL_ROOT/${to%@*}/inbox" "$SPOOL_ROOT/$from/outbox"
echo "$j" >"$SPOOL_ROOT/${to%@*}/inbox/$id.json"; echo "$j" >"$SPOOL_ROOT/$from/outbox/$id.json"
echo "send $from -> $to $kind $task: $body" >>"$T/send.log"
exit "$rc"
EOF
cat >"$T/bin/kill" <<'EOF'
#!/usr/bin/env bash
echo "kill $*" >>"$T/kill.log"; rm -rf "$T/proc/$2"
EOF
cat >"$T/bin/ai" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  adopt) echo "adopt $2 $3" >>"$T/ai.log"; echo "$3" >"$T/ai.$2" ;;
  pane-of) p="$(cat "$T/ai.$2" 2>/dev/null)"; [ -n "$p" ] && [ -d "$T/proc/$p" ] || exit 1
    awk -F'\t' -v p="$p" '$2 == p {print $1; exit}' "$T/tmux/panes" ;;
esac
EOF
cat >"$T/bin/worker" <<'EOF'
#!/usr/bin/env bash
echo "worker $ID $LANE_ROTATE_KIND forced=$LANE_ROTATE_FORCED" >>"$T/worker.log"
sleep 30
EOF
# the action's own "sleep 1" (each poll and settle) naps 0.1 s, every other nap
# as asked: the fake CLIs answer at once, so a full second was only waiting
# (SPL-10288: 127 of 285 s). Its time limits count SECONDS and stay as they
# are. $T/naps: each nap really slept, for the cost check at the end of the file
mkdir -p "$T/nap"
cat >"$T/nap/sleep" <<'EOF'
#!/usr/bin/env bash
[ "$*" = 1 ] && set -- 0.1
echo "$*" >>"$T/naps"
exec "$REAL_SLEEP" "$@"
EOF
# the action under set -E and an ERR trap
# SPL-5154, as dispatch-rotate.tst.sh: the ERR trap records a stray failing
# command (one ERRTRAP line on stderr) and the run goes on; the action runs as
# a plain command, because in a `||` list bash suppresses ERR for the whole
# call. ROTATE_TEST_STRAY=<fn>: <fn> starts with a failing command (red control).
cat >"$T/bin/act" <<'EOF'
#!/usr/bin/env bash
PATH="$T/nap:$PATH"
set -E
trap '[[ $BASH_COMMAND == return* ]] || echo "ERRTRAP: $BASH_COMMAND (line $LINENO)" >&2' ERR
do_log() { echo "$*"; }
source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
source "$PROJ_PATH/src/bash/run/spl-agent-age-check.func.sh"
if [[ -n "${ROTATE_TEST_STRAY:-}" ]]; then
  eval "stray_$(declare -f "$ROTATE_TEST_STRAY")"
  eval "$ROTATE_TEST_STRAY() { command false; stray_$ROTATE_TEST_STRAY \"\$@\"; }"
fi
"${ACTION:-do_spl_lane_rotate}"
EOF
REAL_SLEEP="$(command -v sleep)"; export REAL_SLEEP
chmod +x "$T/bin/"* "$T/nap/sleep"

export PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" SPOOL_TEST=1 SPOOL_DESK_BOX=box-desk \
  LEASE_PROC_ROOT="$T/proc" ROTATE_TMUX="$T/bin/tmux" ROTATE_SPAWN="$T/bin/spawn" ROTATE_RUN="$T/bin/run" ROTATE_KILL="$T/bin/kill" \
  ROTATE_SEND="$T/bin/send" ROTATE_AI="$T/bin/ai" ROTATE_HOLD_DIR="$T/hold" ROTATE_MEMORY_DIR="$T/mem" ROTATE_TRANSCRIPT="$T/none.jsonl" \
  ROTATE_AS_AGENT_DIRECT=1 ROTATE_POLL=1 ROTATE_IDLE_SEC=0 ROTATE_IDLE_GRACE=2 ROTATE_ESC_WAIT=2 ROTATE_START_WAIT=4 \
  ROTATE_LANE_ACK_TIMEOUT=8 ROTATE_LANE_EXIT_WAIT=2 ROTATE_TERM_WAIT=2 ROTATE_NEW_EXIT_WAIT=2 ROTATE_START_CHECK_WAIT=2 \
  ROTATE_LANE_SYNC=1 ROTATE_LANE_PROBE_CMD="echo ok probe fine" ROTATE_LANE_LOGIN_CACHE="$T/no-cache" ROTATE_BOOT_GRACE=0 \
  ROTATE_LANE_GATE_SLOT_DIR="$T/slots" ROTATE_LANE_WARN_LEAD=0
# WARN_LEAD=0: the cases below judge one tick; case 42 runs the default lead
unset SPOOL_AGENT_ID MCP_BOT_AGENT_ID TMUX TMUX_PANE
tick() { DRY_RUN="${DRY:-0}" "$T/bin/act" >>"$T/tick.out" 2>&1; }
n() { if [ -f "$1" ]; then grep -c -- "${2:-.}" "$1" || true; else echo 0; fi; }

# --- 1. two healthy ticks ---------------------------------------------------------
reset; lane c-911 10; lane m-912 20 mistral
tick; tick
check "1. two healthy ticks: 0 spawns" '[ "$(n "$T/spawn.log")" = 0 ]'
check "1. two healthy ticks: 0 stops" '[ "$(n "$T/kill.log")" = 0 ] && [ "$(n "$T/tmux/log" submit)" = 0 ]'
check "1. two healthy ticks: 0 notes" '[ "$(n "$T/send.log")" = 0 ]'
check "1. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# SPL-5154, the red control of this file's ERRTRAP asserts: a stray planted at
# the start of the action leaves an ERRTRAP line, where the old
# `|| exit $?` stub left none
reset; lane c-911 10; ROTATE_TEST_STRAY=do_spl_lane_rotate tick
check "1. control: a planted stray failing command shows as ERRTRAP" 'grep -q "^ERRTRAP: command false" "$T/tick.out"'

# --- 2. a lane mid-push is warned once and deferred; control rotates it ----------
reset; lane c-921 50
"$T/bin/proc" 4921 1 c-921 git 2921 "git push origin HEAD:master"
tick; tick
check "2. mid-push: 0 spawns" '[ "$(n "$T/spawn.log")" = 0 ]'
check "2. mid-push: DEFER names the push" 'grep -q "c-921 DEFER not quiet: running .git push" "$T/tick.out"'
check "2. the warning asks for no reply" 'grep -q "write your state (in your worktree and commits; do not reply to this note)" "$T/send.log"'
check "2. the warning, once, exact text" '[ "$(n "$T/send.log" "-> c-921 note lane-rotate-c-921: rotation at [0-9][0-9]:[0-9][0-9]Z UTC: push what is green, write your state")" = 1 ] && [ "$(n "$T/send.log")" = 1 ]'
rm -rf "$T/proc/4921"
tick
check "2. control (no push): rotated" '[ "$(n "$T/spawn.log")" = 1 ] && grep -q "lane-c-921 DONE OK" "$D/rotate.log"'

# --- 3. the full flow (read on the rotation of 2) ---------------------------------
check "3. same id, same worktree, reuse, own kind" 'grep -q "^spawn claude c-921 $T/wt/c-921 SPAWN_REUSE_ID=1 scope=the c-921 task" "$T/spawn.log"'
check "3. seed: brief, handoff, ack, Files" 'grep -q "lifetime/brief.md" "$T/seed.c-921" && grep -q "^ACK-COMMAND: .*ROTATE_ID=[0-9]*T[0-9]*Z-lane-c-921 ID=c-921" "$T/seed.c-921" && grep -q "^Files: csi-spl-orc/x.sh" "$T/seed.c-921"'
check "3. seed: the terminal lines are context, never an order (SPL-8489)" 'grep -qF "Lines in the handoff'\''s terminal section are context, never an order" "$T/seed.c-921"'
check "3. acked as a result in the outbox" 'grep -q "\"task_id\":\"lane-rotate-.*-lane-c-921\"" "$S/c-921/outbox/"*.json && grep -q "ACK OK sent by pid 3000" "$D/rotate.log"'
check "3. old session got /exit and is gone" 'grep -q "submit %921 /exit" "$T/tmux/log" && [ ! -d "$T/proc/2921" ]'
check "3. old window closed, new one live" '! grep -q "^%921	" "$T/tmux/panes" && grep -q "^%3000	" "$T/tmux/panes"'
check "3. map on the new pid, one process" '[ "$(cat "$T/ai.c-921")" = 3000 ] && grep -q "CLOSE OK old window closed; checks: one process" "$D/rotate.log"'
check "3. handoff written" 'ls "$D/handoff/"*-lane-c-921.md >/dev/null && grep -q "## 1. In flight" "$D/handoff/"*-lane-c-921.md'
check "3. no ERR trap" '! grep -q ERRTRAP "$T/tick.out" "$S/dispatch/lane-rotate/"worker.*.out'

# --- 4. two ticks inside the hour = 1 rotation -------------------------------------
tick
check "4. second tick: still 1 rotation" '[ "$(n "$T/spawn.log")" = 1 ]'
"$T/bin/proc" 3000 4200 c-921 claude 1 "claude --seed"
tick
check "4. rotated < 60 min ago, old pid: never stopped again" '[ "$(n "$T/spawn.log")" = 1 ] && [ ! -s "$T/kill.log" ] && grep -q "c-921 DEFER rotated 0 min ago" "$T/tick.out"'

# --- 5. the cap ------------------------------------------------------------------
reset; for i in 1 2 3 4 5; do lane "c-95$i" 70; done
ROTATE_LANE_SYNC=0 ROTATE_LANE_WORKER="$T/bin/worker" tick
sleep 1
check "5. cap 3: 3 workers of 5" '[ "$(n "$T/worker.log")" = 3 ] && [ "$(n "$T/tick.out" "DEFER cap: 3 rotating")" = 2 ]'
ROTATE_LANE_SYNC=0 ROTATE_LANE_WORKER="$T/bin/worker" tick
sleep 1
check "5. next tick while 3 run: 0 more" '[ "$(n "$T/worker.log")" = 3 ]'
cut -d' ' -f1 "$D/lane-rotate/run."* >"$T/sleepers" 2>/dev/null; xargs -r kill <"$T/sleepers" 2>/dev/null; : >"$T/sleepers"

# --- 6. a dead login --------------------------------------------------------------
reset; lane c-961 70
ROTATE_LANE_PROBE_CMD="echo expired Please run /login" tick
ROTATE_LANE_PROBE_CMD="echo expired Please run /login" tick
check "6. dead login: 0 rotations" '[ "$(n "$T/spawn.log")" = 0 ] && [ ! -s "$T/kill.log" ]'
check "6. dead login: 1 alert to the orch lease holder" '[ "$(n "$T/send.log" "-> c-900 note dispatch-lane-rotate: \*\*lane-rotate@box-desk\*\*: the claude login probe says .expired")" = 1 ]'

reset; lane c-962 70; echo "c-001@box-b $(date +%s)" >"$D/lease.orch"
ROTATE_LANE_PROBE_CMD="echo expired x" tick
check "6. a holder on another box is told as <id>@<box>" '[ "$(n "$T/send.log" "-> c-001@box-b note dispatch-lane-rotate")" = 1 ]'

# --- 7. the deadline (a test, not a gate: case 29 has the gates) ------------------
reset; lane c-971 58
"$T/bin/proc" 4971 1 c-971 go 2971 "go test ./..."
tick
check "7. busy at 58 min: rotated anyway" 'grep -q "lane-c-971 DONE OK" "$D/rotate.log"'
check "7. the handoff names what was in flight" 'grep -q "deadline while: running .go test" "$D/handoff/"*-lane-c-971.md'

# --- 8. role seats, accepted lanes -----------------------------------------------------
reset; lane c-900 70; lane c-902 70; lane c-982 70
tick
check "8. role seats over 60 min (holder and standby): never touched" '! grep -qE "c-90[02] " "$T/tick.out" && ! grep -qE "^spawn [a-z]+ c-90[02] " "$T/spawn.log" 2>/dev/null'
check "8. control: the plain lane of the same age is rotated" 'grep -q "^spawn claude c-982 " "$T/spawn.log"'
reset; lane c-900 70; lane c-902 70; lane c-981 70
echo '{"v":1,"from":"c-002","to":"c-981","kind":"note","task_id":"t","body":"ACCEPTED: landed"}' >"$S/c-981/archive/a.json"
DRY=1 tick
check "8. an ACCEPTED lane: left to the orchestrator" 'grep -q "c-981 SKIP accepted" "$T/tick.out" && ! grep -q "c-981 PLAN rotate" "$T/tick.out"'
check "8. dry run: nothing touched" '[ "$(n "$T/spawn.log")" = 0 ] && [ "$(n "$T/send.log")" = 0 ] && [ ! -f "$D/rotate.log" ]'

# --- 9. a mistral lane -------------------------------------------------------------------
reset; lane m-991 50 mistral
tick
check "9. mistral: spawned as mistral, acked, DONE" 'grep -q "^spawn mistral m-991" "$T/spawn.log" && grep -q "lane-m-991 DONE OK" "$D/rotate.log"'
check "9. mistral: no login probe needed" '! grep -q "DEFER login" "$T/tick.out"'

# --- 10. a forged ack ----------------------------------------------------------------------
reset; lane c-990 50
printf 'ROTATE_RID=20261011T1900Z-lane-c-990\nROTATE_PHASE=ACK\nROTATE_NEW_PID=3999\n' >"$S/c-990/lifetime/rotate.lane.ctx"
rc=0; ROTATE_CMD=ack ROTATE_ID=20261011T1900Z-lane-c-990 ID=c-990 ROTATE_CALLER_PID=2990 "$T/bin/act" >"$T/forged.out" 2>&1 || rc=$?
check "10. forged ack (wrong pid): exit 3" '[ "$rc" = 3 ] && [ -z "$(ls "$S/c-990/outbox")" ]'
rc=0; ROTATE_CMD=ack ROTATE_ID=20261011T1800Z-lane-c-990 ID=c-990 ROTATE_CALLER_PID=3999 "$T/bin/act" >"$T/forged.out" 2>&1 || rc=$?
check "10. forged ack (unknown rid): exit 3" '[ "$rc" = 3 ]'

# --- 11. the age check ------------------------------------------------------------------------
reset; lane c-911 10; lane g-912 70 grok
rc=0; ACTION=do_spl_agent_age_check "$T/bin/act" >"$T/age.out" 2>&1 || rc=$?
check "11. a 70-min session: exit 1 and its line" '[ "$rc" = 1 ] && grep -q "OLD g-912@box-desk grok pid 2912 70 min" "$T/age.out" && ! grep -q "OLD c-911" "$T/age.out"'
rm -rf "$T/proc/2912"
rc=0; ACTION=do_spl_agent_age_check "$T/bin/act" >"$T/age.out" 2>&1 || rc=$?
check "11. none old: exit 0" '[ "$rc" = 0 ]'
reset; lane g-913 70 grok
"$T/bin/proc" 4913 1 g-913 git 2913 "go test ./..."
ROTATE_LANE_MAX_AGE=7200 tick; ROTATE_LANE_MAX_AGE=7200 tick
check "11. inside the grace: no report (normal ticks send nothing)" '[ "$(n "$T/send.log" "agent-age@")" = 0 ]'
ROTATE_LANE_REPORT_GRACE=0 ROTATE_LANE_MAX_AGE=7200 tick; ROTATE_LANE_REPORT_GRACE=0 ROTATE_LANE_MAX_AGE=7200 tick
check "11. past the grace: ONE note to the orch lease holder, not one a minute" '[ "$(n "$T/send.log" "-> c-900 note dispatch-lane-rotate: \*\*agent-age@box-desk\*\*: not rotated, older than 65 min: g-913@box-desk")" = 1 ] && [ "$(n "$T/send.log" "agent-age@")" = 1 ]'

# --- 13. the task brief survives rotations byte for byte; a seed brief is refused --
reset; lane c-931 50
cp "$S/c-931/lifetime/brief.md" "$T/brief.orig"
echo '{"v":1,"msg_id":"r1","ts":"2026-10-11T18:00:00Z","from":"c-931","to":"c-001","kind":"result","task_id":"dispatch-x","body":"DONE: the thing landed"}' >"$S/c-931/outbox/r1.json"
tick
check "13. first rotation: brief unchanged" 'grep -q "lane-c-931 DONE OK" "$D/rotate.log" && cmp -s "$T/brief.orig" "$S/c-931/lifetime/brief.md"'
check "13. the seed is its own file and points at the brief" 'grep -q "^# Brief: you are c-931@box-desk again" "$T/seed.c-931" && grep -q "$S/c-931/lifetime/brief.md" "$T/seed.c-931"'
check "13. a result already sent: listed in the handoff, the seed says never again" 'grep -q "DONE: the thing landed" "$D/handoff/"*-lane-c-931.md && grep -q "is NOT sent again" "$T/seed.c-931"'
"$T/bin/proc" 3000 3000 c-931 claude 1 "claude --seed"; rm -f "$S/c-931/lifetime/rotate.lane.last"
tick
check "13. second rotation: brief still byte for byte" '[ "$(n "$T/spawn.log")" = 2 ] && cmp -s "$T/brief.orig" "$S/c-931/lifetime/brief.md"'
cp "$T/seed.c-931" "$S/c-931/lifetime/brief.md"; "$T/bin/proc" 3001 3000 c-931 claude 1 "claude --seed"; rm -f "$S/c-931/lifetime/rotate.lane.last"
tick
check "13. red control: a brief that is a rotation seed is refused" '[ "$(n "$T/spawn.log")" = 2 ] && grep -q "is a rotation seed, not a task brief" "$D/rotate.log"'

# --- 14. /exit asks about background work: the picker is confirmed, no SIGTERM --
reset; lane c-941 62
touch "$T/tmux/bgtasks.%941"
ROTATE_LANE_EXIT_WAIT=20 tick
check "14. background-work picker: 'Exit and stop tasks' confirmed" 'grep -q "lane-c-941 RETIRE WAIT pid 2941: ./exit. asked about running background work" "$D/rotate.log" && grep -q "picker %941" "$T/tmux/log"'
check "14. old session gone without a signal" 'grep -q "lane-c-941 DONE OK" "$D/rotate.log" && ! grep -q "TERM 2941" "$T/kill.log" 2>/dev/null'

# --- 15. the ACK-COMMAND is in the first prompt, on top -----------------------
reset; lane c-951 50
tick
# 700: 400 + the truth rule (284 B, SPL-2097) that now leads the head
check "15. first prompt: ACK-COMMAND line, run it before anything else" 'grep -q "^ACK-COMMAND: .*ROTATE_ID=[0-9]*T[0-9]*Z-lane-c-951 ID=c-951 ./run -a do_spl_lane_rotate$" "$T/prompt.c-951" && head -c 700 "$T/prompt.c-951" | grep -q "run it before anything else"'
check "15. first prompt: the same ack as the seed, which keeps it" '[ "$(grep "^ACK-COMMAND:" "$T/prompt.c-951")" = "$(grep "^ACK-COMMAND:" "$T/seed.c-951")" ] && grep -q "$D/handoff/.*-lane-c-951.seed.md" "$T/prompt.c-951"'
check "15. acked from the first prompt alone: DONE" 'grep -q "lane-c-951 DONE OK" "$D/rotate.log"'

# --- 16. standing seat with ACCEPTED is rotated -------------------------------------
reset; lane c-961 50
echo '{"v":1,"from":"c-002","to":"c-961","kind":"note","task_id":"t","body":"ACCEPTED: landed"}' >"$S/c-961/archive/a.json"
touch "$S/c-961/lifetime/standing"
tick
check "16. standing seat with ACCEPTED: rotated" 'grep -q "lane-c-961 DONE OK" "$D/rotate.log"'
reset; lane c-962 50
echo '{"v":1,"from":"c-002","to":"c-962","kind":"note","task_id":"t","body":"ACCEPTED: landed"}' >"$S/c-962/archive/a.json"
tick
check "16. control: non-standing seat with ACCEPTED: skipped" 'grep -q "c-962 SKIP accepted" "$T/tick.out"'

# --- 17. ROTATE_CMD=one with DRY_RUN=1 writes nothing ---------------------------
reset; lane c-971 50
DRY_RUN=1 ROTATE_CMD=one ID=c-971 "$T/bin/act" >"$T/dry.out" 2>&1
check "17. ROTATE_CMD=one DRY_RUN=1: 0 spawns" '[ "$(n "$T/spawn.log")" = 0 ]'
check "17. ROTATE_CMD=one DRY_RUN=1: 0 stops" '[ "$(n "$T/kill.log")" = 0 ]'
check "17. ROTATE_CMD=one DRY_RUN=1: 0 notes" '[ "$(n "$T/send.log")" = 0 ]'
check "17. ROTATE_CMD=one DRY_RUN=1: log says DRY_RUN" 'grep -q "DRY_RUN=1: no rotation" "$T/dry.out"'
reset; lane c-972 50
DRY_RUN=0 ROTATE_CMD=one ID=c-972 "$T/bin/act" >"$T/dry.out" 2>&1
check "17. control: ROTATE_CMD=one DRY_RUN=0: rotated" 'grep -q "lane-c-972 DONE OK" "$D/rotate.log"'
# --- 18. a human hold (.human-hold, a future epoch): hands off (SPL-2431) -------
# a-424 was rotated mid-turn under a 1-year hold on 2026-10-17 19:20Z
reset; lane c-981 58; echo $(( $(date +%s) + 3600 )) >"$S/c-981/.human-hold"
tick
check "18. future hold, past its deadline: 0 spawns, 0 stops, 0 keys" '[ "$(n "$T/spawn.log")" = 0 ] && [ "$(n "$T/kill.log")" = 0 ] && [ "$(n "$T/tmux/log" submit)" = 0 ]'
check "18. future hold: one SKIP line naming the hold" 'grep -q "c-981 SKIP human hold for 60 min" "$T/tick.out"'
DRY_RUN=0 ROTATE_CMD=one ID=c-981 "$T/bin/act" >"$T/one.out" 2>&1
check "18. future hold: the worker (ROTATE_CMD=one) stops nothing either" '[ "$(n "$T/kill.log")" = 0 ] && [ "$(n "$T/spawn.log")" = 0 ] && grep -q "GATE SKIP human hold" "$D/rotate.log"'
check "18. the hold file is left as it was" '[ -s "$S/c-981/.human-hold" ]'
reset; lane c-982 50; echo $(( $(date +%s) - 300 )) >"$S/c-982/.human-hold"
tick
check "18. expired hold: rotated as today" 'grep -q "lane-c-982 DONE OK" "$D/rotate.log"'
reset; lane c-983 50; echo "soon" >"$S/c-983/.human-hold"
tick
check "18. garbage hold: rotated as today" 'grep -q "lane-c-983 DONE OK" "$D/rotate.log"'
reset; lane c-984 50
tick
check "18. control: no hold, rotated" 'grep -q "lane-c-984 DONE OK" "$D/rotate.log" && ! grep -q "c-984 SKIP human" "$T/tick.out"'
P15="$T/plan15"; mkdir -p "$P15" "$T/plain15"; echo "brief" >"$T/brief15.md"; printf 'HEAD15 run it before anything else\nACK-COMMAND: x' >"$T/head15.md"
( unset SPOOL_BOX_ENV; SPOOL_ROOT="$T/spool15" SPAWN_TEST_SANDBOX=1 SPAWN_DRY_RUN=1 SPAWN_PLAN_DIR="$P15" SPOOL_BIN=/opt/x/spool \
  SPAWN_GIT_IDENTITY='FirstName LastName <dev@example.com>' SPAWN_PROMPT_HEAD_FILE="$T/head15.md" \
  bash "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-claude.sh" c-952 "$T/plain15" "$T/brief15.md" rotate >"$P15/out" 2>&1 )
# the truth rule (SPL-2097) leads every seed, ahead of a head that lacks it
check "15. spawn-core: the truth rule, then SPAWN_PROMPT_HEAD_FILE, lead prompt.txt, the seed follows" '[ "$(head -n1 "$P15/prompt.txt" 2>/dev/null)" = "$(cat "$PROJ_ROOT/src/bash/features/spawn-agents/assets/seed-truth-rule.txt")" ] && [ "$(sed -n 3p "$P15/prompt.txt" 2>/dev/null)" = "HEAD15 run it before anything else" ] && grep -q "^ACK-COMMAND: x$" "$P15/prompt.txt" && grep -q "read your full task brief at $T/brief15.md" "$P15/prompt.txt"'
# the real spawn-window starts the launcher in the pane with an env allowlist:
# the head file must be on it (a live rotation on 2026-10-11 22:25Z lost it there)
check "15. spawn-window forwards SPAWN_PROMPT_HEAD_FILE into the pane" 'sed -n "/^for v in SPOOL_ROOT /,/; do\$/p" "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spawn-window.sh" | grep -qw SPAWN_PROMPT_HEAD_FILE'

# --- 19. a multi-line busy command is one rotate.log line (SPL-2841) ----------------
# rotate.log held 166 unstamped lines 2026-10-12..22: each a line of a child's
# script, cut one by one after its "in flight: running" line
reset; mkdir -p "$T/proc/100" "$T/proc/200"
echo '100 (claude) S 1 1' >"$T/proc/100/stat"; printf 'claude\0' >"$T/proc/100/cmdline"
echo '200 (bash) S 100 1' >"$T/proc/200/stat"
printf '/bin/bash\0-c\0git push origin HEAD:master\necho two\r\necho three %0200d\0' 0 >"$T/proc/200/cmdline"
out19="$(source "$PROJ_ROOT/src/bash/run/spl-lane-rotate.func.sh"; ROTATE_LANE_BUSY_RE="git push" spl_lane_rotate_busy_child 100)"
check "19. multi-line busy child: 1 line" '[ "$(printf "%s\n" "$out19" | wc -l)" = 1 ]'
check "19. multi-line busy child: at most 120 characters, no CR" '[ "${#out19}" -le 120 ] && [[ "$out19" != *$'"'"'\r'"'"'* ]]'
check "19. multi-line busy child: the command is still named" '[[ "$out19" == "/bin/bash -c git push origin HEAD:master echo two"* ]]'
# --- 19b. SPL-7068: long-lived MCP servers ignored by busy child check --------
rm -rf "$T/proc/200"
mkdir -p "$T/proc/201" "$T/proc/202" "$T/proc/203"
echo '201 (npm) S 100 1' >"$T/proc/201/stat"; printf 'npm\0exec\0@playwright/mcp@0.0.79\0' >"$T/proc/201/cmdline"
echo '202 (node) S 201 1' >"$T/proc/202/stat"; printf 'node\0/x/playwright/cli.js\0' >"$T/proc/202/cmdline"
echo '203 (spool) S 100 1' >"$T/proc/203/stat"; printf '/x/spool\0mcp\0--as\0c-100\0' >"$T/proc/203/cmdline"
out19b="$(source "$PROJ_ROOT/src/bash/run/spl-lane-rotate.func.sh"; ROTATE_LANE_BUSY_RE="playwright|spool|go (test|build)" spl_lane_rotate_busy_child 100)"
check "19b. @playwright/mcp (+ subtree) and spool mcp are ignored" '[ -z "$out19b" ]'
out19c="$(source "$PROJ_ROOT/src/bash/run/spl-lane-rotate.func.sh"; ROTATE_LANE_IGNORE_RE="" ROTATE_LANE_BUSY_RE="playwright" spl_lane_rotate_busy_child 100)"
check "19b. RED CONTROL: with ROTATE_LANE_IGNORE_RE empty, @playwright/mcp matches" '[[ "$out19c" == "npm exec @playwright/mcp@0.0.79"* ]]'

# --- 20. a new pane stuck before its agent starts: only it is closed (SPL-2864) ------
# rid 20261022T1101Z-lane-c-179: the launcher's fetch asked "Username for
# 'https://...'" in the new pane; nothing carrying the id started in 120 s
cat >"$T/bin/spawn-stuck" <<'EOF2'
#!/usr/bin/env bash
n="$(cat "$T/next")"; echo $((n + 1)) >"$T/next"
echo "spawn $1 $2 $3" >>"$T/spawn.log"
printf '%%%s\t%s\t$0\t%s@box\n' "$n" "$n" "$2" >>"$T/tmux/panes"
printf "INFO: reusing existing worktree\nUsername for 'https://git.example.invalid': \n" >"$T/tmux/screen.%$n"
echo "$2 %$n"
EOF2
chmod +x "$T/bin/spawn-stuck"
reset; lane c-991 70
ROTATE_SPAWN="$T/bin/spawn-stuck" tick
check "20. stuck new pane: FAIL SPAWN names the prompt, the old session keeps the lane" 'grep -q "FAIL FAIL SPAWN: no claude carrying c-991 started in %3000 within 4s; the pane is up, no claude process in it: .*Username for" "$D/rotate.log" && grep -q "the old session (pid 2991) keeps the lane" "$D/rotate.log"'
check "20. stuck new pane: its window closed, the old one not" 'grep -qx "kill %3000" "$T/tmux/log" && ! grep -qx "kill %991" "$T/tmux/log" && ! grep -q "^%3000	" "$T/tmux/panes"'
check "20. the old window keeps its name and its pid" 'grep -q "^%991	2991	.*	c-991@box\$" "$T/tmux/panes" && [ -d "$T/proc/2991" ] && [ "$(n "$T/kill.log")" = 0 ] && [ "$(n "$T/tmux/log" submit)" = 0 ]'

# --- 21. SPL-2898 (E): the old window is already gone when SPAWN renames it ----------
# rotation-failures-2026-10-22.md row 5: c-950, c-279, c-304 were retired 26..62 s
# before their FAIL SPAWN; the rename's stderr went to /dev/null. Now: tmux's
# reason is kept, the run ends SPAWN SKIP retired, no note to the holder.
reset; lane c-992 70; touch "$T/tmux/gone.%992"
tick
check "21. gone old window: SPAWN SKIP retired, tmux's reason kept" 'grep -q " SPAWN SKIP retired: .*can.t find pane: %992" "$D/rotate.log"'
check "21. gone old window: no FAIL, no note to the dispatch holder, nothing spawned" '! grep -q " FAIL FAIL " "$D/rotate.log" && [ "$(n "$T/send.log" "dispatch-lane-rotate")" = 0 ] && [ "$(n "$T/spawn.log")" = 0 ]'
check "21. gone old window: the lane ctx ends ABORT" 'grep -qx "ROTATE_PHASE=ABORT" "$S/c-992/lifetime/rotate.lane.ctx"'
check "21. no stray failing command under the ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# --- 22. SPL-3779: the vendor on its limit = SKIP before SPAWN, not a failure ------------
# a box on 2026-10-27, rid 20261027T0237Z-lane-a-751: agy on "Individual quota
# reached" was spawned, waited 600 s for an ack and failed, every 15 min.
reset; lane c-961 70; lane a-962 70 agy; lane m-964 70 mistral
mkdir -p "$D/wd/ctx.1/c-961" "$D/wd/ctx.1/a-963"
echo 'HIT S2 kind=limit pane: You have hit your limit' >"$D/wd/ctx.1/c-961/out.s2"
echo 'HIT S2 kind=limit pane: Individual quota reached' >"$D/wd/ctx.1/a-963/out.s2"
ROTATE_CLAUDE_BIN=/bin/true tick
check "22. claude lane on its own limit verdict: SKIP logged with the reset, no spawn" 'grep -qE "c-961 SKIP c-961: claude is on its limit until [0-9-]+T[0-9:]+Z \(c-961 S2 kind=limit" "$T/tick.out" && ! grep -q "spawn claude c-961" "$T/spawn.log"'
check "22. agy lane, another a- seat on the limit: SKIP, no spawn" 'grep -qE "a-962 SKIP a-962: agy is on its limit until [0-9-]+T[0-9:]+Z \(a-963 S2 kind=limit" "$T/tick.out" && ! grep -q "spawn agy a-962" "$T/spawn.log"'
check "22. control: the mistral lane (no limit) rotated in the same tick" 'grep -q "^spawn mistral m-964" "$T/spawn.log" && grep -q "lane-m-964 DONE OK" "$D/rotate.log"'
check "22. the skips are no failure: no FAIL, no note, no failed-rotation stamp" '! grep -qE "lane-(c-961|a-962) .*FAIL" "$D/rotate.log" && [ "$(n "$T/send.log" "dispatch-lane-rotate")" = 0 ] && [ ! -e "$S/c-961/lifetime/rotate.lane.last" ] && [ ! -e "$S/a-962/lifetime/rotate.lane.last" ]'
rm -f "$D/wd/ctx.1/c-961/out.s2" "$D/wd/ctx.1/a-963/out.s2"
ROTATE_CLAUDE_BIN=/bin/true tick
check "22. the limit gone: both lanes rotated on the next tick" 'grep -q "lane-c-961 DONE OK" "$D/rotate.log" && grep -q "lane-a-962 DONE OK" "$D/rotate.log"'
# the same for mistral, lane-mix's reader (a vendor's limit holds all its lanes)
reset; lane m-965 70 mistral; mkdir -p "$D/wd/ctx.1/m-965"
echo 'HIT S2 kind=limit pane: rate limit' >"$D/wd/ctx.1/m-965/out.s2"
tick
check "22. mistral lane on its own limit verdict (lane-mix reader): SKIP, no spawn" 'grep -qE "m-965 SKIP m-965: mistral is on its limit until [0-9-]+T[0-9:]+Z \\(m-965 S2 kind=limit" "$T/tick.out" && ! grep -q "spawn mistral m-965" "$T/spawn.log"'
check "22. no stray failing command under the ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# --- 23. SPL-3792: the agent-age notice keeps the digits of its DEFER reason ----------
# a box on 2026-10-27, notice b210a09d: "(DEFER rotation TZ-lane-a- failed min ago:
# next try after min)": the digit-free dedupe key of why.<id> was printed as the text.
reset; lane a-665 97 agy
echo "$(( $(date +%s) - 200 )) 20261027T0322Z-lane-a-665 FAIL" >"$S/a-665/lifetime/rotate.lane.last"
ROTATE_LANE_RETRY=900 ROTATE_LANE_REPORT_GRACE=0 tick; ROTATE_LANE_RETRY=900 ROTATE_LANE_REPORT_GRACE=0 tick
check "23. the notice keeps the rid, the minutes and the retry" '[ "$(n "$T/send.log" "agent-age@box-desk.*a-665@box-desk agy pid 2665 97 min (DEFER rotation 20261027T0322Z-lane-a-665 failed 3 min ago: next try after 15 min)")" = 1 ]'
check "23. the dedupe still holds: one DEFER line for two ticks" '[ "$(n "$T/tick.out" "a-665 DEFER rotation")" = 1 ] && [ "$(n "$D/lane-rotate/lane-rotate.log" "a-665 DEFER rotation")" = 1 ]'
check "23. no stray failing command under the ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# --- 24. SPL-3812: agy's quota banner on an a- pane = SKIP, not a failed ACK every 15 min ---
# a box on 2026-10-27: a-289 failed ACK at 0506Z, 0532Z, 0558Z, 0624Z while
# spl_spawn_place_agy_out printed "agy is out of quota until 2026-10-30T22:05:21Z".
QP="$TEST_DIR/fixtures/wd-situations/s2-agy-quota.pane"
banner() { mkdir -p "$D/wd/ctx.1/$1"; sed 's/Resets in [0-9hms]*\./Resets in 2h./' "$QP" >"$D/wd/ctx.1/$1/pane"; }
reset; lane a-971 70 agy; banner a-972
tick; tick
check "24. banner on an a- pane: the agy lane SKIPped, the reset named" 'grep -qE "a-971 SKIP a-971: agy is on its limit until [0-9-]+T[0-9:]+Z \(a-972 banner, Resets in 2h, read [0-9]+m ago\)" "$T/tick.out"'
check "24. banner: ONE skip line for two ticks, nothing spawned, no note, no fail stamp" '[ "$(n "$D/lane-rotate/lane-rotate.log" "a-971 SKIP")" = 1 ] && [ "$(n "$T/spawn.log")" = 0 ] && [ "$(n "$T/send.log")" = 0 ] && [ ! -e "$S/a-971/lifetime/rotate.lane.last" ]'
reset; lane a-973 70 agy
tick
check "24. control: no banner, the agy lane rotated as before" 'grep -q "^spawn agy a-973" "$T/spawn.log" && grep -q "lane-a-973 DONE OK" "$D/rotate.log"'
reset; lane a-974 70 agy; banner a-975; touch -d "-3 hours" "$D/wd/ctx.1/a-975/pane"
tick
check "24. control: the reset is past (2h after a pane 3 h old), the agy lane rotated" '! grep -q "a-974 SKIP" "$T/tick.out" && grep -q "lane-a-974 DONE OK" "$D/rotate.log"'
reset; lane c-976 70; banner a-977
ROTATE_CLAUDE_BIN=/bin/true tick
check "24. control: a c- lane beside the agy banner rotated" 'grep -q "^spawn claude c-976" "$T/spawn.log" && grep -q "lane-c-976 DONE OK" "$D/rotate.log"'
check "24. no stray failing command under the ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# --- 25. SPL-3982: a tmux call into the old pane hangs in RETIRE: bounded, TERM by its pid --
# 20261027T1612Z-lane-c-423: RETIRE WAIT at 16:14:37Z, its next line at 16:56:43Z,
# both sessions of c-423 acting in between. Run under a hard timeout: an
# unbounded call fails this test instead of hanging the suite.
reset; lane c-251 70; echo %251 >"$T/at-spawn.hang"
DRY_RUN=0 ROTATE_LANE_TMUX_TIMEOUT=2 timeout 40 "$T/bin/act" >>"$T/tick.out" 2>&1
check "25. a hung old pane: RETIRE ends by SIGTERM of its own pid, DONE" 'grep -q "lane-c-251 RETIRE WAIT pid 2251: ./exit. never read back, no Enter: SIGTERM" "$D/rotate.log" && grep -q "^kill -TERM 2251$" "$T/kill.log" && grep -q "lane-c-251 DONE OK" "$D/rotate.log"'
check "25. a hung old pane: one session left (the new one)" '[ ! -d "$T/proc/2251" ] && [ -d "$T/proc/3000" ] && grep -q "lane-c-251 CLOSE OK old window closed; checks: one process" "$D/rotate.log"'
check "25. no ERR trap" '! grep -q ERRTRAP "$T/tick.out" "$D/lane-rotate/"worker.*.out'
rm -f "$T/at-spawn.hang"

# --- 26. SPL-3982: another session of the id starts after GATE (a hand restore) ----------
reset; lane c-252 70; echo "5252 %5252" >"$T/at-spawn.extra"
tick
check "26. the extra session in its own pane: /exit, gone, its window closed" 'grep -q "lane-c-252 RETIRE WAIT pid 5252 in %5252 also carries c-252" "$D/rotate.log" && grep -q "submit %5252 /exit" "$T/tmux/log" && [ ! -d "$T/proc/5252" ] && grep -q "^kill %5252$" "$T/tmux/log"'
check "26. one session left, the new one; the old one gone too" '[ -d "$T/proc/3000" ] && [ ! -d "$T/proc/2252" ] && grep -q "lane-c-252 CLOSE OK old window closed; checks: one process" "$D/rotate.log"'
reset; lane c-253 70; echo "5253 NEW" >"$T/at-spawn.extra"
tick
check "26. control: a process of the id inside the NEW pane is left, the check counts it" 'grep -q "lane-c-253 RETIRE WAIT pid 5253 also carries c-253, in %3000: left" "$D/rotate.log" && [ -d "$T/proc/5253" ] && [ -d "$T/proc/3000" ] && grep -q "lane-c-253 CLOSE WAIT .*processes=2" "$D/rotate.log"'
check "26. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
rm -f "$T/at-spawn.extra"

# --- 27. SPL-4358: one tick reads each vendor's limit once, not once per lane ------------
# sat 2026-10-30: one tick held tick.lock from <=05:56Z to ~06:58Z; the
# claude limit read took 63..90 s a lane on a loaded box (n=1, a box at load 14),
# so 3 starts an hour and lanes at 177 min. The reads are counted, never timed:
# a tick's wall clock measures the box (SPL-5011: 23..26 s of wall for 1.8 s of
# CPU, the test pinned to one cpu beside 8 burners). 8 claude lanes past WARN =
# ONE read, counted at the wrapper and at each of the 4 readers (the grok and
# agy readers read 0: no lane of theirs).
cat >"$T/bin/act-slow" <<'SLOW'
#!/usr/bin/env bash
set -E
trap 'echo "ERRTRAP: $BASH_COMMAND (line $LINENO)"; exit 99' ERR
do_log() { echo "$*"; }
source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
# the readers it sources by its own path, before it is renamed below
source "$PROJ_PATH/src/bash/run/spl-lane-mix.func.sh"
source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
eval "$(declare -f spl_lane_rotate_limit | sed '1s/^spl_lane_rotate_limit/_lr_limit_real/')"
spl_lane_rotate_limit() { echo "$2" >>"$T/limit.calls"; _lr_limit_real "$@"; }
# each of the 4 readers under it is spied too: a per-lane read through one
# that skips the wrapper is counted
for f in spl_rotate_claude_out spl_rotate_grok_out spl_spawn_place_agy_out _spl_lane_mix_limit; do
  eval "$(declare -f "$f" | sed "1s/^$f/_real$f/")"
  eval "$f() { echo $f >>\"\$T/reader.calls\"; _real$f \"\$@\"; }"
done
do_spl_lane_rotate
SLOW
chmod +x "$T/bin/act-slow"
reset; rm -f "$T/limit.calls" "$T/reader.calls"
for i in 1 2 3 4 5 6 7 8; do lane "c-27$i" 50; done
lane m-279 50 mistral; lane m-280 50 mistral
DRY_RUN=1 ROTATE_CLAUDE_BIN=/bin/true "$T/bin/act-slow" >>"$T/tick.out" 2>&1
check "27. 8 claude lanes + 2 mistral: the limit read once per kind (claude 1, mistral 1)" '[ "$(n "$T/limit.calls" "^claude$")" = 1 ] && [ "$(n "$T/limit.calls" "^mistral$")" = 1 ]'
check "27. each reader ran once for its kind, the wrapper or not (claude 1, mistral 1, grok 0, agy 0)" '[ "$(n "$T/reader.calls" "^spl_rotate_claude_out$")" = 1 ] && [ "$(n "$T/reader.calls" "^_spl_lane_mix_limit$")" = 1 ] && [ "$(n "$T/reader.calls" "^spl_rotate_grok_out$")" = 0 ] && [ "$(n "$T/reader.calls" "^spl_spawn_place_agy_out$")" = 0 ]'
check "27. every lane still judged: 3 claude PLAN rotate + 5 DEFER cap" '[ "$(grep -cE "c-27[1-8] PLAN rotate" "$T/tick.out")" = 3 ] && [ "$(grep -cE "c-27[1-8] DEFER cap" "$T/tick.out")" = 5 ]'
check "27. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# the memo with a limit active: the verdict line is memoised too, not only the
# empty one (SPL-5043): 4 claude lanes, claude on its limit = 1 read, 4 SKIPs
# with that line; the mistral lane beside them still judged
reset; rm -f "$T/limit.calls" "$T/reader.calls"
for i in 1 2 3 4; do lane "c-28$i" 50; done
lane m-285 50 mistral
mkdir -p "$D/wd/ctx.1/c-281"; echo 'HIT S2 kind=limit pane: You have hit your limit' >"$D/wd/ctx.1/c-281/out.s2"
DRY_RUN=1 ROTATE_CLAUDE_BIN=/bin/true "$T/bin/act-slow" >>"$T/tick.out" 2>&1
check "27. claude on its limit, 4 lanes: the limit read once (wrapper 1, reader 1)" '[ "$(n "$T/limit.calls" "^claude$")" = 1 ] && [ "$(n "$T/reader.calls" "^spl_rotate_claude_out$")" = 1 ]'
check "27. claude on its limit: all 4 lanes SKIP on the one verdict" '[ "$(grep -cE "c-28[1-4] SKIP c-28[1-4]: claude is on its limit until [0-9-]+T[0-9:]+Z \(c-281 S2 kind=limit" "$T/tick.out")" = 4 ]'
check "27. claude on its limit: the mistral lane still judged (PLAN rotate)" '[ "$(n "$T/limit.calls" "^mistral$")" = 1 ] && grep -q "m-285 PLAN rotate" "$T/tick.out"'
check "27. claude on its limit: no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# the scan itself: 300 verdict files = no awk and one stat per call (it was an
# awk + a stat per file: 3,222 files = 63 s); a limit in the newest still found
rm -rf "$T/wd27"; mkdir -p "$T/cnt"
for i in $(seq 100 399); do mkdir -p "$T/wd27/ctx.1/c-$i"; : >"$T/wd27/ctx.1/c-$i/out.s2"; touch -d '2 hours ago' "$T/wd27/ctx.1/c-$i/out.s2"; done
mkdir -p "$T/wd27/ctx.1/g-400"; echo 'HIT S2 kind=limit pane: weekly limit' >"$T/wd27/ctx.1/g-400/out.s2"
echo 'HIT S2 kind=limit pane: You have hit your limit' >"$T/wd27/ctx.1/c-399/out.s2"
for t in awk stat; do printf '#!/usr/bin/env bash\necho x >>"%s/cnt/%s"\nexec %s "$@"\n' "$T" "$t" "$(command -v $t)" >"$T/cnt/$t.sh"; done
mkdir -p "$T/cntbin"; mv "$T/cnt/awk.sh" "$T/cntbin/awk"; mv "$T/cnt/stat.sh" "$T/cntbin/stat"; chmod +x "$T/cntbin/"*
scan27() { ( export SPOOL_ROOT="$S" LANE_MIX_WD_DIR="$T/wd27" ROTATE_CLAUDE_BIN=/bin/true PATH="$T/cntbin:$PATH"
  source "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh"; "$1" ); }
rm -f "$T/cnt/awk" "$T/cnt/stat"; o27c="$(scan27 spl_rotate_claude_out)"; c27a="$(n "$T/cnt/awk")"; c27s="$(n "$T/cnt/stat")"
check "27. claude scan of 300 files: 0 awk, 1 stat (got awk=$c27a stat=$c27s)" '[ "$c27a" = 0 ] && [ "$c27s" = 1 ]'
check "27. claude scan still finds the newest limit verdict" '[[ "$o27c" == "c-399 S2 kind=limit 0m ago: pane: You have hit your limit" ]]'
rm -f "$T/cnt/awk" "$T/cnt/stat"; o27g="$(scan27 spl_rotate_grok_out)"; c27a="$(n "$T/cnt/awk")"; c27s="$(n "$T/cnt/stat")"
check "27. grok scan of 301 files: 0 awk, 1 stat (got awk=$c27a stat=$c27s)" '[ "$c27a" = 0 ] && [ "$c27s" = 1 ]'
check "27. grok scan still finds its limit verdict" '[[ "$o27g" == "g-400 S2 kind=limit 0m ago: pane: weekly limit" ]]'

# --- 28. SPL-4590: a SPAWN stopped on a limit dialog, no S2 verdict on this box ------------
# rid 20261030T0555Z-lane-g-523: the new grok session stopped on grok's weekly
# limit, the reader saw only the old session's clean verdicts, so every
# ROTATE_LANE_RETRY spawned and failed again until the reset.
cat >"$T/bin/spawn-dialog" <<'EOF2'
#!/usr/bin/env bash
n="$(cat "$T/next")"; echo $((n + 1)) >"$T/next"
echo "spawn $1 $2 $3" >>"$T/spawn.log"
printf '%%%s\t%s\t$0\t%s@box\n' "$n" "$n" "$2" >>"$T/tmux/panes"
comm=claude; [ "$1" = grok ] && comm=grok
"$T/bin/proc" "$n" 0 "$2" "$comm" 1 "$1 --seed"
cp "$T/dialog.screen" "$T/tmux/screen.%$n"
echo "$2 %$n"
EOF2
chmod +x "$T/bin/spawn-dialog"
grok_dialog() { printf '  ┃  You hit your weekly limit.\n  ┃  1 (○) Buy more credits  Purchase credits\n  ┃  2 (○) Try Again\n' >"$T/dialog.screen"; }
clean28() { mkdir -p "$D/wd/ctx.1/$1"; : >"$D/wd/ctx.1/$1/out.s2"; touch -d "${2:-now}" "$D/wd/ctx.1/$1/out.s2"; }
reset; lane g-281 70 grok; clean28 g-281; grok_dialog
ROTATE_LANE_RETRY=0 ROTATE_SPAWN="$T/bin/spawn-dialog" tick
ROTATE_LANE_RETRY=0 ROTATE_SPAWN="$T/bin/spawn-dialog" tick
check "28. no S2 verdict, a limit dialog: ONE spawn over two ticks (got $(n "$T/spawn.log"))" '[ "$(n "$T/spawn.log")" = 1 ]'
check "28. the first SPAWN is the one FAIL, named after the dialog" '[ "$(n "$D/rotate.log" " FAIL FAIL ")" = 1 ] && grep -q "FAIL FAIL SPAWN: .*grok weekly limit" "$D/rotate.log" && [ "$(n "$T/send.log" "dispatch-lane-rotate")" = 1 ]'
check "28. the next tick SKIPs with the reset, the old session keeps the lane" 'grep -qE "g-281 SKIP g-281: grok is on its limit until [0-9-]+T[0-9:]+Z \(g-281 SPAWN stopped on a .grok weekly limit. dialog" "$T/tick.out" && [ -d "$T/proc/2281" ]'
ID=g-281 ROTATE_CMD=one LANE_ROTATE_KIND=grok ROTATE_LANE_RETRY=0 DRY_RUN=0 ROTATE_SPAWN="$T/bin/spawn-dialog" "$T/bin/act" >>"$T/tick.out" 2>&1
check "28. the worker's own gate reads the record too" '[ "$(n "$T/spawn.log")" = 1 ] && grep -q "GATE SKIP grok is on its limit" "$D/rotate.log"'
# the window: a record past ROTATE_GROK_LIMIT_FRESH is gone, the lane rotates
echo "$(( $(date +%s) - 100 )) g-281 grok weekly limit" >"$D/lane-rotate/limit.grok"; rm -f "$S/g-281/lifetime/rotate.lane.last"
ROTATE_GROK_LIMIT_FRESH=60 tick
check "28. past the window: the record is removed and the lane rotates" '[ ! -e "$D/lane-rotate/limit.grok" ] && grep -q "lane-g-281 DONE OK" "$D/rotate.log"'
# control: a grok lane with no limit rotates
reset; lane g-282 70 grok; clean28 g-282
tick
check "28. control: a grok lane with no limit rotates" 'grep -q "^spawn grok g-282" "$T/spawn.log" && grep -q "lane-g-282 DONE OK" "$D/rotate.log"'
# a seat started after the record, past its proof time and clean: the limit is over
reset; lane g-283 70 grok; lane g-284 10 grok; clean28 g-283; clean28 g-284
mkdir -p "$D/lane-rotate"; echo "$(( $(date +%s) - 3600 )) g-283 grok weekly limit" >"$D/lane-rotate/limit.grok"
tick
check "28. a seat started after the record runs clean: lifted, the lane rotates" '[ ! -e "$D/lane-rotate/limit.grok" ] && grep -q "lane-g-283 DONE OK" "$D/rotate.log"'
# controls: the same with its verdict from before it started, and with a seat
# older than the record: neither proves anything
reset; lane g-285 70 grok; lane g-286 10 grok; clean28 g-285; clean28 g-286 '1 hour ago'
mkdir -p "$D/lane-rotate"; echo "$(( $(date +%s) - 3600 )) g-285 grok weekly limit" >"$D/lane-rotate/limit.grok"
tick
check "28. control: a young seat's verdict from before it started lifts nothing" '[ -s "$D/lane-rotate/limit.grok" ] && [ "$(n "$T/spawn.log")" = 0 ]'
reset; lane g-287 70 grok; clean28 g-287
mkdir -p "$D/lane-rotate"; echo "$(( $(date +%s) - 60 )) g-287 grok weekly limit" >"$D/lane-rotate/limit.grok"
tick
check "28. control: an old session's clean verdict lifts nothing" '[ -s "$D/lane-rotate/limit.grok" ] && [ "$(n "$T/spawn.log")" = 0 ]'
# one record per vendor: a claude record says nothing about a grok lane
reset; lane g-290 70 grok; clean28 g-290
mkdir -p "$D/lane-rotate"; echo "$(( $(date +%s) - 60 )) c-288 usage limit" >"$D/lane-rotate/limit.claude"
tick
check "28. control: a claude record does not SKIP a grok lane" 'grep -q "^spawn grok g-290" "$T/spawn.log" && grep -q "lane-g-290 DONE OK" "$D/rotate.log" && [ ! -e "$D/lane-rotate/limit.grok" ]'
# claude's usage limit menu records the same way; another dialog records nothing
reset; lane c-288 70; printf 'What do you want to do?\n❯ 1. Stop and wait for limit to reset\n  2. Switch to usage credits\n' >"$T/dialog.screen"
ROTATE_CLAUDE_BIN=/bin/true ROTATE_LANE_RETRY=0 ROTATE_SPAWN="$T/bin/spawn-dialog" tick
ROTATE_CLAUDE_BIN=/bin/true ROTATE_LANE_RETRY=0 ROTATE_SPAWN="$T/bin/spawn-dialog" tick
check "28. claude's usage limit menu: one spawn, then SKIP" '[ "$(n "$T/spawn.log")" = 1 ] && grep -q "c-288 SKIP c-288: claude is on its limit until" "$T/tick.out"'
reset; lane c-289 70; printf '  Settings Warning\n' >"$T/dialog.screen"
ROTATE_CLAUDE_BIN=/bin/true ROTATE_LANE_RETRY=0 ROTATE_SPAWN="$T/bin/spawn-dialog" tick
check "28. control: a Settings Warning records no limit" 'grep -q "FAIL FAIL SPAWN: .*Settings Warning" "$D/rotate.log" && [ ! -e "$D/lane-rotate/limit.claude" ]'
check "28. no stray failing command under the ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 29. a pre-push / push gate is never cut at the deadline (SPL-4820) -----------
# c-850 lost two PRE_PUSH_TIER=full runs, ~60 min in with 0 FAIL, to the
# deadline's "rotated anyway" (10:56Z and 11:58Z on 2026-11-04)
reset; lane c-291 58; lane c-292 70
"$T/bin/proc" 4291 3000 c-291 bash 2291 "bash ./run -a do_check_pre_push"
"$T/bin/proc" 4292 600 c-292 git 2292 "git push origin HEAD:review/x"
tick; tick
check "29. a gate at 58 and at 70 min: 0 spawns, 0 stops" '[ "$(n "$T/spawn.log")" = 0 ] && [ "$(n "$T/kill.log")" = 0 ] && [ "$(n "$T/tmux/log" submit)" = 0 ]'
check "29. DEFER gate names the gate and its age, once per lane" '[ "$(n "$T/tick.out" "c-291 DEFER gate: running .bash ./run -a do_check_pre_push . for 50 min (never cut")" = 1 ] && [ "$(n "$T/tick.out" "c-292 DEFER gate: running .git push")" = 1 ]'
rm -rf "$T/proc/4291"
tick
check "29. the gate gone: rotated on the next tick" 'grep -q "lane-c-291 DONE OK" "$D/rotate.log" && ! grep -q "lane-c-292 " "$D/rotate.log"'
reset; lane c-293 70
"$T/bin/proc" 4293 7300 c-293 bash 2293 "bash ./run -a do_check_pre_push"
ROTATE_LANE_GATE_MAX_AGE=7200 tick
check "29. a cap set (ROTATE_LANE_GATE_MAX_AGE=7200), a gate past it: rotated anyway" 'grep -q "lane-c-293 DONE OK" "$D/rotate.log"'
check "29. the handoff names the gate it cut" 'grep -q "deadline while: running .bash ./run -a do_check_pre_push" "$D/handoff/"*-lane-c-293.md'
# R7 N2: an old hung push (past the cap) never hides a younger live gate
reset; lane c-294 70
"$T/bin/proc" 4294 7300 c-294 git 2294 "git push origin HEAD:review/y"
"$T/bin/proc" 4494 650 c-294 make 2294 "make -C csi-spl-iac"
"$T/bin/proc" 4394 600 c-294 bash 4494 "bash ./run -a do_check_pre_push"
tick
check "29. N2 the youngest gate decides: an old hung push does not cut a live gate" '[ "$(n "$T/spawn.log")" = 0 ] && [ "$(n "$T/tick.out" "c-294 DEFER gate: running .bash ./run -a do_check_pre_push . for 10 min")" = 1 ]'
# R7 N3: past the cap the handoff names the gate, not an older busy match
reset; lane c-295 70
"$T/bin/proc" 4295 7400 c-295 go 2295 "go test ./..."
"$T/bin/proc" 4395 7300 c-295 bash 2295 "bash ./run -a do_check_pre_push"
ROTATE_LANE_GATE_MAX_AGE=7200 tick
check "29. N3 a gate past the cap: rotated, the handoff names the gate" 'grep -q "lane-c-295 DONE OK" "$D/rotate.log" && grep -q "deadline while: running .bash ./run -a do_check_pre_push . (gate past ROTATE_LANE_GATE_MAX_AGE" "$D/handoff/"*-lane-c-295.md'
# R7 W1 (c-162): a gate's own bash subshell (same command line, younger) does not reset its age
reset; lane c-296 70
"$T/bin/proc" 4296 7300 c-296 bash 2296 "bash ./run -a do_check_pre_push"
"$T/bin/proc" 4396 1000 c-296 bash 4296 "bash ./run -a do_check_pre_push"
ROTATE_LANE_GATE_MAX_AGE=7200 tick
check "29. a gate past the cap with a younger subshell of its own: rotated, the handoff names it" 'grep -q "lane-c-296 DONE OK" "$D/rotate.log" && grep -q "deadline while: running .bash ./run -a do_check_pre_push . (gate past ROTATE_LANE_GATE_MAX_AGE, 121 min" "$D/handoff/"*-lane-c-296.md'
check "29. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 30. a run file counts only while it is its own worker (SPL-5076) ------------
# inflight <proc root>: the ids the tick would count
inflight() {
  ROTATE_LANE_RUN_PROC="$1" bash -c 'do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
    spl_rotate_conf && spl_lane_rotate_conf && spl_lane_rotate_inflight'
}
# runproc <pid> <start ticks> [comm]: a process in the fake root of the run
# files; the stale ones name $$, alive for kill -0, so a pid check alone counts them
runproc() { mkdir -p "$T/rp/$1"; echo "$1 (${3:-bash}) S 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $2" >"$T/rp/$1/stat"; }
L="$D/lane-rotate"
reset; rm -rf "$T/rp"; mkdir -p "$L" "$T/rp"
runproc $$ 500 chrome; echo "$$ 111" >"$L/run.c-301"
check "30a. a live pid that is another process: not in flight" '[ -z "$(inflight "$T/rp")" ]'
runproc 7002 222; echo "7002 222" >"$L/run.c-302"
check "30b. its own live worker: in flight" '[ "$(inflight "$T/rp")" = c-302 ]'
echo "7003 333" >"$L/run.c-303"
check "30c. a dead pid: not in flight" '[ "$(inflight "$T/rp")" = c-302 ]'
echo "$$ 500" >"$L/run.c-304.stale-1762300000"
check "30e. a suffixed name on a live pid: counts 0" '[ "$(inflight "$T/rp")" = c-302 ]'
echo "$$" >"$L/run.c-305"
check "30f. a pid-only file on a live non-rotate pid: counts 0" '[ "$(inflight "$T/rp")" = c-302 ]'
ROTATE_LANE_RUN_PROC="$T/rp" DRY=1 tick
check "30g. a dry run deletes nothing" '[ -f "$L/run.c-303" ] && [ -f "$L/run.c-301" ]'
ROTATE_LANE_RUN_PROC="$T/rp" tick
check "30c. the sweep removes the stale files" '[ ! -e "$L/run.c-303" ] && [ ! -e "$L/run.c-301" ] && [ ! -e "$L/run.c-305" ]'
check "30b. the sweep keeps a live worker file" '[ -f "$L/run.c-302" ]'
check "30e. the sweep leaves a suffixed name alone" '[ -f "$L/run.c-304.stale-1762300000" ]'
check "30. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# d: stale files (pid-only as on the box, suffixed, a reused pid) leave the cap of 3 free
reset; rm -rf "$T/rp"; mkdir -p "$L" "$T/rp"
runproc $$ 900 chrome; echo "$$" >"$L/run.c-311"; echo "$$" >"$L/run.c-312"
echo "$$" >"$L/run.c-313.stale-1762300000"; echo "$$ 1" >"$L/run.c-316"
lane c-314 70
ROTATE_LANE_RUN_PROC="$T/rp" tick
check "30d. 3 stale files: a 4th lane rotates" 'grep -q "lane-c-314 DONE OK" "$D/rotate.log" && ! grep -q "DEFER cap" "$T/tick.out"'
check "30h. the worker removed its own run file" '[ ! -e "$L/run.c-314" ]'
# a started worker on the real /proc: recorded as pid + start time, counted
reset; lane c-315 70
ROTATE_LANE_SYNC=0 ROTATE_LANE_WORKER="$T/bin/worker" tick
sleep 1
read -r wp ws <"$L/run.c-315"
check "30i. a started worker records its pid and /proc start time" '[ -n "$ws" ] && [ "$ws" = "$(sed "s/^.*) //" "/proc/$wp/stat" | cut -d" " -f20)" ]'
check "30i. the started worker is in flight" '[ "$(inflight /proc)" = c-315 ]'
kill "$wp" 2>/dev/null

# --- 31. a seat standing by its brief alone is rotated past ACCEPTED (SPL-5577) ---
acc31() { echo "{\"v\":1,\"from\":\"c-002\",\"to\":\"$1\",\"kind\":\"note\",\"task_id\":\"t\",\"body\":\"ACCEPTED: row 4 answered. The seat stays up.\"}" >"$S/$1/archive/a.json"; }
reset; lane c-316 50; acc31 c-316
printf '# Seat brief: acme #ops topic 0123abcd - answer the posts in this one topic (claude)\n\nWork.\n' >"$S/c-316/lifetime/brief.md"
tick
check "31a. a \"# Seat brief\" seat, per-item ACCEPTED, no lifetime/standing: rotated" '[ ! -e "$S/c-316/lifetime/standing" ] && grep -q "lane-c-316 DONE OK" "$D/rotate.log" && ! grep -q "c-316 SKIP accepted" "$T/tick.out"'
reset; lane c-317 50; acc31 c-317
printf '# Lane brief: the #dev reviewer\n\nYou are a STANDING seat: review each post.\n' >"$S/c-317/lifetime/brief.md"
tick
check "31b. a \"You are a STANDING seat\" brief, ACCEPTED: rotated" 'grep -q "lane-c-317 DONE OK" "$D/rotate.log" && ! grep -q "c-317 SKIP accepted" "$T/tick.out"'
reset; lane c-318 50; acc31 c-318
printf '# Lane brief: bug - lane-rotate skips standing seats\n\nThe standing seat c-614 is never rotated.\n' >"$S/c-318/lifetime/brief.md"
tick
check "31c. control: a plain lane (its brief only names a standing seat) with ACCEPTED: skipped" 'grep -q "c-318 SKIP accepted" "$T/tick.out" && ! grep -q "lane-c-318 DONE" "$D/rotate.log"'

# --- 32. a pid that exits mid-scan hides no gate and no busy child (SPL-5728) ---
# c-666 (gate) and c-700 (tests) were rotated on sat 2026-11-16 while their runs
# were alive: mawk drops the rest of its batch at a stat file that vanished.
# The vanished pid is a dangling stat symlink (find lists it, nothing reads it);
# find is sorted so it comes before the lane's chain, and awk is pinned to mawk
# where the box has it (gawk only warns and goes on).
vanished() { mkdir -p "$T/proc/$1"; ln -s "$T/proc/$1/gone" "$T/proc/$1/stat"; }
mkdir -p "$T/pin"
printf '#!/usr/bin/env bash\n%s "$@" | sort -z\n' "$(command -v find)" >"$T/pin/find"
[ -x /usr/bin/mawk ] && ln -sf /usr/bin/mawk "$T/pin/awk"
chmod +x "$T/pin/find"
reset; lane c-321 70; vanished 1000
"$T/bin/proc" 4321 600 c-321 bash 2321 "bash ./run -a do_check_pre_push"
PATH="$T/pin:$PATH" tick
check "32a. a gate behind a vanished pid: DEFER gate, 0 spawns" '[ "$(n "$T/spawn.log")" = 0 ] && grep -q "c-321 DEFER gate: running .bash ./run -a do_check_pre_push" "$T/tick.out"'
reset; lane c-322 50; vanished 1000
"$T/bin/proc" 4322 60 c-322 bash 2322 "bash csi-spl-api/src/bash/tests/run-all-tests.sh"
PATH="$T/pin:$PATH" tick
check "32b. a busy test child behind a vanished pid: DEFER names it, 0 spawns" '[ "$(n "$T/spawn.log")" = 0 ] && grep -q "c-322 DEFER not quiet: running .bash csi-spl-api/src/bash/tests/run-all-tests.sh" "$T/tick.out"'
rm -rf "$T/proc/4322"
PATH="$T/pin:$PATH" tick
check "32c. control: the child gone, the vanished pid still there: rotated" 'grep -q "lane-c-322 DONE OK" "$D/rotate.log"'
check "32. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 33. a pid gone between the /proc walk and its age read has no row (SPL-5848) ---
# The scan printed "<id> <kind> <pid>  -" for it: read shifted the pane into
# age and the consider's (( age >= ... )) printed "operand expected" to the
# cron log (180 lines on one box since 2026-10-12). Red control (origin/master
# d5bf6534c): 33a operand-expected=1, agents=2; 33b DEFER duplicate.
reset; lane c-911 10; lane c-913 70; rm -f "$T/proc/2913/stat"
DRY=1 tick
check "33a. a gone pid: 0 operand expected, agents=1" '[ "$(n "$T/tick.out" "operand expected")" = 0 ] && grep -q "agents=1 " "$T/tick.out"'
reset; lane c-913 70; rm -f "$T/proc/2913/stat"
"$T/bin/proc" 4913 4200 c-913 claude 1 "claude --resume x"
printf '%%9913\t4913\t$0\tc-913@box\n' >>"$T/tmux/panes"
DRY=1 tick
check "33b. a second, live process of the id: its row is judged" 'grep -q "c-913 PLAN rotate claude pid 4913" "$T/tick.out" && ! grep -q "DEFER duplicate" "$T/tick.out"'
out="$(bash -c 'do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
  LR_ROLE_ROT="" LR_ROLES=" " LR_INFLIGHT=" " LR_DEFER=0; spl_lane_rotate_consider c-913 claude 2913 - 1 ""' 2>&1)"
check "33c. a non-numeric age is one DEFER line, no arithmetic" 'grep -q "c-913 DEFER pid 2913 has no age" <<<"$out" && ! grep -q "operand expected" <<<"$out"'
check "33. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 34. a pid gone before its cmdline read prints no stderr line (SPL-5857) ---
# Both readers put 2>/dev/null after the < redirection: the < fails first and
# its error reached the cron log (730 lines on one box since 2026-10-12).
mkdir -p "$T/p34/proc/4242"; echo '4242 (bash) S 4241 1 1' >"$T/p34/proc/4242/stat"
out34="$(LEASE_PROC_ROOT="$T/p34/proc" bash -c 'do_log() { :; }
  source "$PROJ_PATH/src/bash/run/spl-rotate-lib.func.sh"; source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
  spl_lane_rotate_child_match 4241 "pnpm|go test" all >/dev/null; echo "A rc=$?"
  ROTATE_KIND=grok spl_rotate_cli "$LEASE_PROC_ROOT/4242" node; echo "B rc=$?"' 2>"$T/p34/err")"
check "34a. a gone pid's cmdline read: 0 stderr lines" '[ "$(n "$T/p34/err" "cmdline: No such file")" = 0 ]'
check "34b. the return codes stay: child_match 0, rotate_cli 1" '[ "$(tr "\n" " " <<<"$out34")" = "A rc=0 B rc=1 " ]'

# --- 35. a gone environ and a gone lifetime dir print no stderr line (SPL-5863) ---
# The scan's environ read and the warn's marker write put 2>/dev/null after the
# redirection that fails (81 lines in one box's lane-rotate cron log). A DEBUG
# trap removes environ between the [[ -r ]] test and the read, so the gone-pid
# race happens every run; c-935 has no <spool>/c-935/lifetime dir.
mkdir -p "$T/p35/proc/4300" "$T/p35/spool"; echo claude >"$T/p35/proc/4300/comm"; : >"$T/p35/proc/4300/environ"
printf '#!/bin/sh\necho "$@" >>"%s/sent"\n' "$T/p35" >"$T/p35/send.sh"
out35="$(LEASE_PROC_ROOT="$T/p35/proc" SPOOL_ROOT="$T/p35/spool" bash -c 'do_log() { :; }
  source "$PROJ_PATH/src/bash/run/spl-rotate-lib.func.sh"; source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
  set -o functrace; trap "[[ \$BASH_COMMAND == id=* ]] && rm -f \"\$LEASE_PROC_ROOT/4300/environ\"" DEBUG
  spl_lane_rotate_scan >/dev/null; echo "A rc=$?"; trap - DEBUG; set +o functrace
  export DRY_RUN=0 ROTATE_SEND="$1/send.sh" ROTATE_LANE_MAX_AGE=3600 ROTATE_LANE_LOG="$1/log"
  spl_lane_rotate_warn c-935 4301 2700 >/dev/null; echo "B rc=$?"' _ "$T/p35" 2>"$T/p35/err")"
check "35a. the environ was removed after the -r test (the race happened)" '[ ! -e "$T/p35/proc/4300/environ" ]'
check "35b. a gone environ and a gone lifetime dir: 0 stderr lines" '[ "$(n "$T/p35/err" "environ: No such file")" = 0 ] && [ "$(n "$T/p35/err" "rotate.lane.warned: No such file")" = 0 ]'
check "35c. the return codes and the warn's note stay: rc 0 and 0, 1 note" '[ "$(tr "\n" " " <<<"$out35")" = "A rc=0 B rc=0 " ] && [ "$(n "$T/p35/sent")" = 1 ]'

# --- 36. a fenced box rotates nothing; a FAIL row never says a dead session keeps the lane (SPL-6638) ---
# One box's fence, 2026-11-07 06:02Z: the fence TERMed c-853 and c-752 while
# their rotations ran, the FAIL rows said "the old session keeps the lane";
# rotation also started sessions on the box after it was fenced. Spec 102
# 10.2: a fenced (or held) box starts nothing. RED control: origin/master
# rotates c-936 under <wd>/fenced and writes "keeps the lane" for c-937.
reset; lane c-936 70; mkdir -p "$D/wd"; echo 1800000000 >"$D/wd/fenced"
tick
check "36. fenced: GATE SKIP fenced (since the fence epoch), nothing spawned" 'grep -q "lane-c-936 GATE SKIP fenced since 2027-01-15T08:00:00Z: no beat ack from the hub, this box starts nothing" "$D/rotate.log" && [ "$(n "$T/spawn.log")" = 0 ]'
check "36. fenced: the old session untouched" '[ -d "$T/proc/2936" ] && [ "$(n "$T/kill.log")" = 0 ] && [ "$(n "$T/tmux/log" submit)" = 0 ]'
rm -f "$D/wd/fenced"; : >"$D/wd/held"; tick
check "36. held: GATE SKIP held, nothing spawned" 'grep -q "lane-c-936 GATE SKIP held: the hub answers but acks no beat" "$D/rotate.log" && [ "$(n "$T/spawn.log")" = 0 ]'
rm -f "$D/wd/held"; tick
check "36. control: the fence lifted, the same lane is rotated" '[ "$(n "$T/spawn.log")" = 1 ] && grep -q "lane-c-936 DONE OK" "$D/rotate.log"'
check "36. no stray failing command under the ERR trap" '! grep -q ERRTRAP "$T/tick.out"'
# the old session is gone by the FAIL (a fence TERMed it while SPAWN waited)
sed 's|^echo "\$2 %\$n"$|rm -rf "$T/proc/$FENCE_GONE_PID"; echo "$2 %$n"|' "$T/bin/spawn-stuck" >"$T/bin/spawn-fenced"
chmod +x "$T/bin/spawn-fenced"
reset; lane c-937 70
FENCE_GONE_PID=2937 ROTATE_SPAWN="$T/bin/spawn-fenced" tick
check "36. old session gone at FAIL: the row says so, not that it keeps the lane" 'grep -q "FAIL FAIL SPAWN: .*the old session (pid 2937) is gone too: no session carries the lane, the watchdog.s restart (S3) owns it" "$D/rotate.log" && ! grep -q "keeps the lane" "$D/rotate.log"'
check "36. old session gone at FAIL: the holder's note says so too" 'grep -q "dispatch-lane-rotate.*The old session (pid 2937) is gone too" "$T/send.log" && ! grep -q "keeps the lane" "$T/send.log"'

# --- 37. the model of the setting in force (spec 184 row L5) --------------------------------------
cat >"$T/bin/l5" <<'EOF5'
#!/usr/bin/env bash
# MODE: dry (the real spawn-window.sh, dry run) | quit (spawn-model stub)
set -uo pipefail
. "$PROJ_PATH/src/bash/tests/model-launch.inc.sh"
ml_setup "$1/ml" c-951; trap ml_cleanup EXIT
[ -z "${L5_TESTS_MODEL:-}" ] || ml_cnf "$L5_TESTS_MODEL"
[ -z "${L5_CNF:-}" ] || export SPOOL_AGENT_MODEL_CNF="$L5_CNF"
do_log() { echo "$*"; }
source "$PROJ_PATH/src/bash/run/spl-lane-rotate.func.sh"
_spl_rotate_lib_deps
ROTATE_TMUX=/bin/true ROTATE_KIND=claude ROTATE_RID=20261128T0500Z-c-951 ROTATE_START_WAIT=0 ROTATE_POLL=1
ROTATE_WORKDIR="$ML/repo" ROTATE_AGENT_HOME="$1" ROTATE_LOG="$1/rotate.log" LEASE_DIR="$1" ROTATE_BOX=box
ROTATE_HANDOFF="$1/handoff.md" ROTATE_ACK_TIMEOUT=900 PROJ_PATH="$PROJ_PATH"
echo "# Task brief of c-951" >"$SPOOL_ROOT/c-951/lifetime/brief.md"
spl_lane_rotate_seed c-951 "$1/seed.md"
if [ "$2" = quit ]; then ml_model_stub; ROTATE_SPAWN="$ML/bin/spawn-model"; else ROTATE_SPAWN="$ML/bin/spawn-dry"; fi
spl_rotate_spawn c-951 "$1/seed.md"; echo "rc=$?"; echo "err=$ROTATE_ERR"
EOF5
chmod +x "$T/bin/l5"
L5="$T/l5"; rm -rf "$L5"
PROJ_PATH="$PROJ_ROOT" "$T/bin/l5" "$L5" dry >"$T/l5.out" 2>&1
M="$(grep '^PLAN launch' "$L5/ml/spawn.out" | grep -oE -- "--model '[^']*'" | paste -sd' ')"
check "37a. rotated: the launch carries --model 'opus' once (by_kind.tests, from lifetime/category.json)" '[ "$M" = "--model '"'"'opus'"'"'" ]'
check "37a. ...through the respawn's record, SPAWN_REUSE_ID=1, SPAWN_START_CHECK=0" 'grep -q "^PLAN category .*work_kind tests <- .*c-951/lifetime/category.json (respawn, record kept)" "$L5/ml/spawn.out" && ! grep -q "Kind:" "$L5/seed.md"'
rm -rf "$L5"
L5_TESTS_MODEL=retired-x PROJ_PATH="$PROJ_ROOT" "$T/bin/l5" "$L5" dry >"$T/l5.out" 2>&1
check "37b. a model outside the live list: the rotation is refused, no launch at all (spec 184 section 11)" '[ "$(grep -c "^PLAN launch" "$L5/ml/spawn.out")" = 0 ] && grep -qx "rc=1" "$T/l5.out"'
check "37b. ...spawn-window names the refusal, once" '[ "$(grep -c "claude model refused: wanted retired-x, its live list offers: opus sonnet. The start is refused, not run on the CLI default" "$L5/ml/spawn.out")" = 1 ]'
rm -rf "$L5"
PROJ_PATH="$PROJ_ROOT" "$T/bin/l5" "$L5" quit >"$T/l5.out" 2>&1
W5="claude model refused: wanted opus, the CLI quit at start with it on its line. The rotation is refused, not run on the CLI default (owner 5d24fb2f, SPL-7759)"
check "37c. the CLI quit with the model: refused, ONE start and no respawn on the CLI default" '[ "$(paste -sd"|" "$L5/ml/launches")" = "opus 1" ] && grep -qx "rc=1" "$T/l5.out"'
check "37c. ...the reason is ROTATE_ERR (the FAIL row) and one line in the lane journal" 'grep -qxF "err=$W5" "$T/l5.out" && [ "$(grep -cF "$W5" "$L5/ml/spool/c-951/lifetime/journal.log")" = 1 ]'
rm -rf "$L5"
L5_CNF=/dev/null PROJ_PATH="$PROJ_ROOT" "$T/bin/l5" "$L5" quit >"$T/l5.out" 2>&1
check "37c. CONTROL: no model on the line: one start, no WARN, no journal" '[ "$(paste -sd"|" "$L5/ml/launches")" = "cli-default 1" ] && ! grep -q "WARN model" "$T/l5.out" && [ ! -e "$L5/ml/spool/c-951/lifetime/journal.log" ]'
rm -rf "$L5"

# --- 38. a live gate is never cut, at any age (SPL-7618) ---------------------------------------
reset; lane c-381 125; lane c-382 125; lane c-383 70
"$T/bin/proc" 4381 7260 c-381 bash 2381 "/bin/bash -c source /tmp/snapshot-bash-1.sh 2>/dev/null || true && cd csi-spl-iac && PRE_PUSH_TIER=full ./run -a do_check_pre_push"
"$T/bin/proc" 4382 7260 c-382 git 2382 "git push origin HEAD:master"
"$T/bin/proc" 4482 7250 c-382 bash 4382 "bash .git/hooks/pre-push origin"
"$T/bin/proc" 4582 7240 c-382 bash 4482 "bash ./run -a do_check_pre_push"
tick; tick
check "38. a 121-min gate (Bash tool shape, hook shape): 0 spawns, 0 stops for them" '! grep -qE "^spawn [a-z]+ c-38[12]" "$T/spawn.log" && ! grep -qE "lane-c-38[12] " "$D/rotate.log"'
check "38. DEFER gate names each gate, never cut, no cap" '[ "$(n "$T/tick.out" "c-381 DEFER gate: running ./bin/bash -c source .* for 121 min (never cut: rotated when it ends)")" = 1 ] && [ "$(n "$T/tick.out" "c-382 DEFER gate: running .git push origin HEAD:master.* for 121 min (never cut: rotated when it ends)")" = 1 ]'
check "38. CONTROL: the idle lane rotates on time in the same ticks" 'grep -q "^spawn claude c-383" "$T/spawn.log" && grep -q "lane-c-383 DONE OK" "$D/rotate.log"'
rm -rf "$T/proc/4381"
tick
check "38. the gate gone: rotated on the next tick" 'grep -q "lane-c-381 DONE OK" "$D/rotate.log" && ! grep -q "lane-c-382 " "$D/rotate.log"'
check "38. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 39. SPL-7665: an agy pane closes with its CLI, the notice strip keeps the window -----------
# one box, 2026-12-10 (orchestrator msg 7a6855c6, n=7: a-358 .. a-611): CLOSE OK, yet
# the old window "<id>-<hhmm>Z-retiring" lived on, running only the notice
# strip (spool-notice-pane.sh), and counted toward the 40-window ceiling.
strip() { printf '%s\t%s\t$0\t%s@box\t%s\n' "$1" "$2" "$3" "$4" >>"$T/tmux/panes"; }
reset; lane a-391 70 agy; awk -F'\t' -v OFS='\t' '$1 == "%391" {$5 = "@391"} {print}' "$T/tmux/panes" >"$T/p" && mv "$T/p" "$T/tmux/panes"
strip %8391 8391 a-391 @391; touch "$T/tmux/exitclose.%391"
tick
check "39. agy pane gone with its CLI: the whole old window (its notice strip too) is closed" '! grep -q "@391$" "$T/tmux/panes" && grep -q "^kill @391$" "$T/tmux/log" && grep -q "^%3000	" "$T/tmux/panes"'
check "39. ...CLOSE OK names the closed window, DONE" 'grep -q "lane-a-391 CLOSE OK old window closed; checks: one process, map -> %3000, window @391 gone" "$D/rotate.log" && grep -q "lane-a-391 DONE OK" "$D/rotate.log"'
reset; lane c-392 70; awk -F'\t' -v OFS='\t' '$1 == "%392" {$5 = "@392"} {print}' "$T/tmux/panes" >"$T/p" && mv "$T/p" "$T/tmux/panes"
strip %8392 8392 c-392 @392
tick
check "39. control: the pane still up (claude): the window with its strip is closed as before" '! grep -q "@392$" "$T/tmux/panes" && grep -q "lane-c-392 CLOSE OK old window closed; checks: one process, map -> %3000, window @392 gone" "$D/rotate.log"'
# the check tests the window: a kill-window that leaves the window up FAILs CLOSE
reset; lane a-393 70 agy; awk -F'\t' -v OFS='\t' '$1 == "%393" {$5 = "@393"} {print}' "$T/tmux/panes" >"$T/p" && mv "$T/p" "$T/tmux/panes"
strip %8393 8393 a-393 @393; touch "$T/tmux/exitclose.%393" "$T/tmux/nokill.@393"
tick
check "39. a window that survives the kill: CLOSE FAIL names it, not OK" 'grep -q "lane-a-393 CLOSE FAIL old window @393 still up" "$D/rotate.log" && ! grep -q "lane-a-393 CLOSE OK" "$D/rotate.log"'
check "39. never the new window: %3000 untouched in every case" 'grep -q "^%3000	" "$T/tmux/panes" && ! grep -q "^kill %3000$" "$T/tmux/log" && ! grep -q "^kill @3000$" "$T/tmux/log"'
check "39. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 40. a lane that owns a gate ticket or slot is never cut (SPL-7829) --------------------------
# gq <ticket> <pid> <age-s> <agent>: a waiter's ticket; gs <i> <pid> <age-s> <agent>: a slot holder
gq() { mkdir -p "$T/slots"; echo "$2 $(( (UP - $3) * TCK )) $4 orc-features (/wt/$4)" >"$T/slots/$1"; }
gs() { mkdir -p "$T/slots"; echo "$2 $(( (UP - $3) * TCK )) agent $4 $(( $(date +%s) - $3 )) orc (/wt/$4)" >"$T/slots/slot-$1.who"; }
# gqd / gsd <...> <label>: the fleet's real shape, a gate run via 'sudo -u <user>' with no
# SPOOL_AGENT_ID: agent field '-', the id only as the label's last word
# (live slot-1.who "275175 10724326 <user> - 1797125915 pre-push api c-583", n=1, 2026-12-13)
gqd() { mkdir -p "$T/slots"; echo "$2 $(( (UP - $3) * TCK )) - $4" >"$T/slots/$1"; }
gsd() { mkdir -p "$T/slots"; echo "$2 $(( (UP - $3) * TCK )) user - $(( $(date +%s) - $3 )) $4" >"$T/slots/slot-$1.who"; }
# 40a: c-068's shape, the gate backgrounded out of the lane's process tree, its
# waiter 30 s old with a ticket; 40b: a slot held; 40c: controls in the same ticks
reset; rm -rf "$T/slots"; lane c-401 70; lane c-402 70; lane c-403 70; lane c-404 70
"$T/bin/proc" 4401 30 c-401 bash 1 "bash ./run -a do_check_pre_push"; gqd q-000000000007 4401 30 "pre-push orc c-401"
"$T/bin/proc" 4402 900 c-402 bash 1 "bash ./run-all-tests.sh"; gs 1 4402 900 c-402
"$T/bin/proc" 4499 60 c-499 bash 1 "bash ./run -a do_check_pre_push"; gq q-000000000008 4499 60 c-499
gq q-000000000009 4404 60 c-404
# 40b with the agent field '-': the slot holder named only by its label; and
# controls: an id only as a prefix, or not the label's last word, is not c-403's
lane c-406 70; "$T/bin/proc" 4406 900 c-406 bash 1 "bash ./run -a do_check_pre_push"; gsd 3 4406 900 "pre-push api c-406"
"$T/bin/proc" 4497 60 c-4030 bash 1 "bash ./run -a do_check_pre_push"; gqd q-000000000011 4497 60 "pre-push orc c-4030"
gsd 4 4497 60 "pre-push c-403 csi-spl"
# 40e (SPL-9328): a land gate's label ends " [land turn]" (gate-slot.func.sh): a
# waiter and a holder; control: c-4090's land gate is not c-409's
lane c-407 70; "$T/bin/proc" 4407 30 c-407 bash 1 "bash ./run -a do_check_pre_push"; gqd q-000000000012 4407 30 "pre-push orc c-407 [land turn]"
lane c-408 70; "$T/bin/proc" 4408 900 c-408 bash 1 "bash ./run -a do_check_pre_push"; gsd 5 4408 900 "pre-push orc c-408 [land turn]"
lane c-409 70; "$T/bin/proc" 4496 60 c-4090 bash 1 "bash ./run -a do_check_pre_push"; gqd q-000000000013 4496 60 "pre-push orc c-4090 [land turn]"
gsd 6 4496 60 "pre-push orc c-4090 [land turn]"
tick; tick
check "40a. a just-started backgrounded gate with a ticket: DEFER gate, 0 spawns for it" '! grep -q "^spawn claude c-401" "$T/spawn.log" && [ "$(n "$T/tick.out" "c-401 DEFER gate: .*waits for a gate slot .*q-000000000007")" = 1 ]'
check "40b. a lane holding a slot: DEFER gate, 0 spawns for it" '! grep -q "^spawn claude c-402" "$T/spawn.log" && [ "$(n "$T/tick.out" "c-402 DEFER gate: .*holds gate slot-1")" = 1 ]'
check "40b. agent field '-', the id the label's last word: DEFER gate, 0 spawns" '! grep -q "^spawn claude c-406" "$T/spawn.log" && [ "$(n "$T/tick.out" "c-406 DEFER gate: .*holds gate slot-3 .*pre-push api c-406")" = 1 ]'
check "40c. CONTROL: another lane's ticket and a dead waiter's ticket defer nothing" 'grep -q "lane-c-403 DONE OK" "$D/rotate.log" && grep -q "lane-c-404 DONE OK" "$D/rotate.log"'
check "40c. never another lane's run or ticket" '[ -d "$T/proc/4499" ] && [ -e "$T/slots/q-000000000008" ] && [ -d "$T/proc/4401" ] && [ -d "$T/proc/4402" ]'
check "40c. CONTROL: '-' labels ending c-4030 or naming c-403 mid-label defer nothing, touch nothing" '! grep -q "c-403 DEFER" "$T/tick.out" && [ -d "$T/proc/4497" ] && [ -e "$T/slots/q-000000000011" ] && [ -e "$T/slots/slot-4.who" ]'
check "40e. a land gate's ticket ('-', label ends [land turn]): DEFER gate, 0 spawns" '! grep -q "^spawn claude c-407" "$T/spawn.log" && [ "$(n "$T/tick.out" "c-407 DEFER gate: .*waits for a gate slot .*q-000000000012")" = 1 ]'
check "40e. a land gate's slot ('-', label ends [land turn]): DEFER gate, 0 spawns" '! grep -q "^spawn claude c-408" "$T/spawn.log" && [ "$(n "$T/tick.out" "c-408 DEFER gate: .*holds gate slot-5 .*c-408 .land turn.")" = 1 ]'
check "40e. CONTROL: c-4090's land gate defers no c-409, its run and ticket untouched" 'grep -q "lane-c-409 DONE OK" "$D/rotate.log" && [ -d "$T/proc/4496" ] && [ -e "$T/slots/q-000000000013" ] && [ -e "$T/slots/slot-6.who" ]'
rm -rf "$T/proc/4401"
tick
check "40a. the gate gone: rotated on the next tick" 'grep -q "lane-c-401 DONE OK" "$D/rotate.log" && ! grep -q "lane-c-402 " "$D/rotate.log"'
# 40d: c-336's shape, a suite under the old session past the cap: rotated, and
# its run (holder and child) stopped and its ticket removed, no orphan
reset; rm -rf "$T/slots"; lane c-405 70
"$T/bin/proc" 4405 14500 c-405 bash 2405 "bash ./run-all-tests.sh"; "$T/bin/proc" 4505 14400 c-405 bash 4405 "bash orc-test.tst.sh"
gqd q-000000000010 4405 14500 "pre-push orc c-405"
"$T/bin/proc" 4498 60 c-498 bash 1 "bash ./run -a do_check_pre_push"; gs 2 4498 60 c-498
tick
check "40d. past the cap (cnf rotate_defer_max_s): rotated" 'grep -q "lane-c-405 DONE OK" "$D/rotate.log" && grep -q "c-405 START rotate .*gate slot .*past" "$T/tick.out"'
check "40d. no orphan: the old session's run and its child stopped, its ticket removed" '[ ! -d "$T/proc/4405" ] && [ ! -d "$T/proc/4505" ] && [ ! -e "$T/slots/q-000000000010" ] && grep -q "RETIRE WAIT gate run pid 4405" "$D/rotate.log"'
check "40d. never another lane's: c-498's slot and run untouched" '[ -d "$T/proc/4498" ] && [ -e "$T/slots/slot-2.who" ] && ! grep -q "kill -TERM 4498" "$T/kill.log"'
check "40. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 41. SPL-8842: lane quiesce Escape marks the pane and handoff; no stamp names no rotation ----
reset; lane c-411 70
printf 'working on the lane task\n✻ Cogitating (12s · esc to interrupt)\n' >"$T/tmux/screen.%411"
touch "$T/tmux/escape-stops.%411"
tick
hf41="$(find "$D/handoff" -maxdepth 1 -name '*-lane-c-411.md' 2>/dev/null | sed -n 1p)"
mark41=": 'ROTATION $(basename "$hf41" .md): Escape by the rotation script, not by a human'"
check "41. lane quiesce interrupt writes the rotation marker in the pane" 'grep -qxF "submit %411 $mark41" "$T/tmux/log"'
check "41. lane handoff header + section 1 carry quiesce: interrupted by rotation <run>, at <utc>" 'grep -qE "^- old session: .*; quiesce: interrupted by rotation .*-lane-c-411, at [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$" "$hf41" && sed -n "/^## 1\. In flight/,/^## 2\./p" "$hf41" | grep -qE "^quiesce: interrupted by rotation .*-lane-c-411, at [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"'
check "41. lane seed carries the owner-stop vs rotation-Escape rule" 'grep -q "owner stop" "$T/seed.c-411" && grep -q "interrupted by rotation" "$T/seed.c-411"'
env ROTATE_QUIESCE=interrupted ROTATE_OLD_PID=2411 ROTATE_OLD_PANE=%411 ROTATE_RID=20261221T0705Z-lane-c-411 ROTATE_STATE_DIR="$D/lane-rotate" \
  bash -c 'do_log() { :; }; source "$1/src/bash/run/spl-lane-rotate.func.sh"; spl_lane_rotate_conf >/dev/null; spl_lane_rotate_handoff c-411 20261221T0705Z-lane-c-411 "$2"' _ "$PROJ_ROOT" "$T/handoff41-nostamp.md" >/dev/null 2>&1
check "41. control: lane handoff with interrupted and no rotation stamp names no rotation" 'grep -q "; quiesce: interrupted$" "$T/handoff41-nostamp.md" && ! grep -q "by rotation" "$T/handoff41-nostamp.md"'
check "41. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 42. a lapsed, renewed or announced seat is not closed (SPL-8038) -----------------------------
# c-077 on one box, 2026-12-15: hold lapsed 11:06:54Z, WARN "rotation at
# 11:09Z" 11:07:34Z, START 11:07:36Z, the renewed hold landed 11:08:00Z
untouched() { [ -d "$T/proc/$1" ] && [ "$(n "$T/kill.log" " $1$")" = 0 ] && [ "$(n "$T/tmux/log" "submit %$2 ")" = 0 ]; }
reset; lane c-421 70; echo $(( $(date +%s) - 60 )) >"$S/c-421/.human-hold"
tick
check "42a. hold lapsed 60 s ago: SKIP logged as such, 0 spawns, no warning" 'grep -q "c-421 SKIP human hold lapsed less than 120s ago" "$T/tick.out" && [ "$(n "$T/spawn.log")" = 0 ] && [ "$(n "$T/send.log")" = 0 ] && untouched 2421 421'
DRY_RUN=0 ROTATE_CMD=one ID=c-421 "$T/bin/act" >"$T/one.out" 2>&1
check "42a. ...the worker skips it too" 'grep -q "lane-c-421 GATE SKIP human hold lapsed" "$D/rotate.log" && [ "$(n "$T/spawn.log")" = 0 ]'
ROTATE_LANE_HOLD_GRACE=30 tick
check "42a. control: past the grace (30 s): rotated" 'grep -q "lane-c-421 DONE OK" "$D/rotate.log"'
# the hold comes back between the plan and the close: at the spawn of the new session
sed 's|^echo "\$2 %\$n"$|echo $(( $(date +%s) + 3600 )) >"$SPOOL_ROOT/$2/.human-hold"; echo "$2 %$n"|' "$T/bin/spawn" >"$T/bin/spawn-hold"
chmod +x "$T/bin/spawn-hold"
reset; lane c-422 70
ROTATE_SPAWN="$T/bin/spawn-hold" tick
check "42b. hold set between plan and close: the new session had started and acked" 'grep -q "lane-c-422 ACK OK acked by pid 3000" "$D/rotate.log"'
check "42b. ...the old session: no /exit, no signal, its window, name and map kept" 'untouched 2422 422 && grep -q "^%422	2422	.*	c-422@box\$" "$T/tmux/panes" && [ "$(cat "$T/ai.c-422")" = 2422 ]'
check "42b. ...the new one closed, ABORT HELD, no RETIRE, no FAIL" '[ ! -d "$T/proc/3000" ] && ! grep -q "^%3000	" "$T/tmux/panes" && grep -q "lane-c-422 ABORT HELD human hold for 60 min" "$D/rotate.log" && ! grep -qE "lane-c-422 (RETIRE OK|FAIL|DONE)" "$D/rotate.log"'
rm -f "$S/c-422/.human-hold"; tick
check "42b. control: the hold lifted: rotated on the next tick" 'grep -q "lane-c-422 DONE OK" "$D/rotate.log"'
# 42c: busy and past its deadline, the incident's shape, with the default lead
reset; lane c-423 70; "$T/bin/proc" 4423 1 c-423 go 2423 "go test ./..."
ROTATE_LANE_WARN_LEAD="" tick; ROTATE_LANE_WARN_LEAD="" tick
read -r wp wt <"$S/c-423/lifetime/rotate.lane.warned"
check "42c. WARN at T, the announced start is 120 s on" '[ "$wp" = 2423 ] && [ $((wt - $(date +%s))) -gt 60 ] && [ $((wt - $(date +%s))) -le 120 ] && [ "$(n "$T/tick.out" "c-423 WARN rotation at $(date -u -d "@$wt" +%H:%MZ) UTC")" = 1 ]'
check "42c. before T: no START, DEFER names T, one note" '! grep -q "c-423 START" "$T/tick.out" && [ "$(n "$T/spawn.log")" = 0 ] && grep -q "c-423 DEFER warned: no start before $(date -u -d "@$wt" +%H:%M:%SZ)" "$T/tick.out" && [ "$(n "$T/send.log" "rotation at")" = 1 ]'
echo "2423 $(date +%s)" >"$S/c-423/lifetime/rotate.lane.warned"
ROTATE_LANE_WARN_LEAD="" tick
check "42c. control: T reached: START, rotated" 'grep -q "c-423 START rotate" "$T/tick.out" && grep -q "lane-c-423 DONE OK" "$D/rotate.log"'
check "42. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 43. SPL-7970: a lane lost after its rotation is ONE note, never silence ------------------
# c-701, 2026-12-14: rotation 0506Z reached RETIRE, then do_spl_archived_seats_free
# closed its window and retired the id; nobody was told.
rec43() { mkdir -p "$S/agents"; printf '{"id":"%s","kind":"claude"}\n' "$1" >"$S/agents/$1.json"; }
# retire43 <id>: what tmux-close-window.sh --retire leaves (agent-id-retire.sh)
retire43() {
  rm -rf "$T/proc/$(cat "$T/ai.$1")"; mkdir -p "$S/agents/retired" "$S/.retired"
  mv "$S/agents/$1.json" "$S/agents/retired/$1.20261214T050651Z.json"; mv "$S/$1" "$S/.retired/$1.20261214T050651Z"
}
lost43() { n "$T/send.log" "note lane-rotate-lost-$1: "; }
reset; for i in 1 2 3 4 5 6; do lane "c-43$i" 70; rec43 "c-43$i"; done
ROTATE_LANE_CAP=6 tick
check "43. six rotations DONE, each watched" '[ "$(grep -c "lane-c-43[1-6] DONE OK" "$D/rotate.log")" = 6 ] && [ "$(ls "$D/lane-rotate"/watch.c-43? | wc -l)" = 6 ]'
retire43 c-431
touch "$S/c-432/lifetime/done"; retire43 c-432
printf 'onhold\tdiscussion archived\n' >"$S/c-433/lifetime/issue-end"; retire43 c-433
printf '{"v":1,"from":"c-002","kind":"note","body":"ACCEPTED SPL-1: landed"}\n' >"$S/c-434/inbox/acc.json"; retire43 c-434
rm -f "$S/agents/c-435.json"; printf 'ROTATE_RID=x\nROTATE_PHASE=RETIRE\n' >"$S/c-435/lifetime/rotate.lane.ctx"
DRY=1 tick
check "43a. dry run: a PLAN line, no note, the watch kept" 'grep -q "PLAN lost alert to c-900: c-431" "$T/tick.out" && [ "$(lost43 c-431)" = 0 ] && [ -f "$D/lane-rotate/watch.c-431" ]'
tick
check "43b. lost (record gone, no close record): ONE note to the orch lease holder naming the record" '[ "$(lost43 c-431)" = 1 ] && grep "lane-rotate-lost-c-431" "$T/send.log" | grep -q "^send c-900 -> c-900 note .*c-431 LOST after rotation [0-9]*T[0-9]*Z-lane-c-431: .*Its record: agents/retired/c-431.20261214T050651Z.json"'
check "43c. finished lane (/exit-clean done mark): INFO, no note" '[ "$(lost43 c-432)" = 0 ] && grep -q "c-432 INFO closed after rotation .*: .retired/c-432.20261214T050651Z/lifetime/done" "$T/tick.out"'
check "43d. closed on purpose (issue end), or ACCEPTED: INFO, no note" '[ "$(lost43 c-433)" = 0 ] && [ "$(lost43 c-434)" = 0 ] && grep -q "c-433 INFO closed .*lifetime/issue-end" "$T/tick.out" && grep -q "c-434 INFO closed .*acc.json" "$T/tick.out"'
check "43e. rotation still running (ctx RETIRE): no note, still watched" '[ "$(lost43 c-435)" = 0 ] && [ -f "$D/lane-rotate/watch.c-435" ]'
check "43f. record still there: no note, still watched; the decided watches ended" '[ "$(lost43 c-436)" = 0 ] && [ -f "$D/lane-rotate/watch.c-436" ] && ! ls "$D/lane-rotate"/watch.c-43[1-4] 2>/dev/null'
tick
# this tick resumed c-435's rotation; once it ended with still no record and no close record, c-435 is lost
check "43g. a second tick: no second note of c-431; c-435 told once its rotation ended" '[ "$(lost43 c-431)" = 1 ] && [ "$(lost43 c-435)" = 1 ]'
ROTATE_LANE_LOST_WATCH=0 tick
check "43h. past ROTATE_LANE_LOST_WATCH the watch of a live record ends, no note; no note repeated" '[ ! -e "$D/lane-rotate/watch.c-436" ] && [ "$(lost43 c-436)" = 0 ] && [ "$(n "$T/send.log" "lane-rotate-lost-")" = 2 ]'
# 43i: the box restarted after the rotation started: its restore and reaper own the id
reset; lane c-437 70; rec43 c-437; tick; retire43 c-437
echo "$(( $(date +%s) - 3600 )) x" >"$D/lane-rotate/watch.c-437"; echo "60.00 0.00" >"$T/proc/uptime"
tick
check "43i. box restarted since the rotation: INFO, no note, the watch ended" '[ "$(lost43 c-437)" = 0 ] && grep -q "c-437 INFO gone after rotation x: the box restarted" "$T/tick.out" && [ ! -e "$D/lane-rotate/watch.c-437" ]'
check "43. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 44. SPL-7970 round 2: no false alarm on a normal close, no alarm lost with a failed send ---
# watch44 <id> [sec]: ID has a record and a rotation that started [sec] (60) ago
watch44() { lane "$1" 10; rec43 "$1"; echo "$(( $(date +%s) - ${2:-60} )) rid-$1" >"$D/lane-rotate/watch.$1"; }
# acc44 <id> <sec>: an ACCEPTED in ID's inbox, <sec> old
acc44() { mkdir -p "$S/$1/inbox"; printf '{"v":1,"from":"c-002","kind":"note","body":"ACCEPTED SPL-1: landed"}\n' >"$S/$1/inbox/acc.json"; touch -d "-$2 sec" "$S/$1/inbox/acc.json"; }
mark44() { echo x >"$D/lane-rotate/closed.$1"; touch -d "-$2 sec" "$D/lane-rotate/closed.$1"; }
reset; mkdir -p "$D/lane-rotate"; for i in 1 2 3 4 5 6; do watch44 "c-44$i"; done
acc44 c-441 120; mark44 c-441 10; retire43 c-441        # ACCEPTED, rotation start, close
mark44 c-442 90; retire43 c-442                         # the rotation started while the close ran
mark44 c-443 10; retire43 c-443; rm -rf "$S/.retired"/c-443.* # the retired spool dir already swept
acc44 c-444 86400; retire43 c-444                       # an earlier task's ACCEPTED, no close
mark44 c-445 90000; retire43 c-445                      # the mark of the id's earlier holder
touch -d '-90 sec' "$S/c-446/lifetime/done"; retire43 c-446 # /exit-clean just before the start
tick
check "44a. ACCEPTED before the rotation's start, the close after it: INFO, no note" '[ "$(lost43 c-441)" = 0 ] && grep -q "c-441 INFO closed after rotation rid-c-441: dispatch/lane-rotate/closed.c-441" "$T/tick.out" && [ ! -e "$D/lane-rotate/watch.c-441" ]'
check "44b. the rotation started while a close ran (closer, /exit-clean): INFO, no note" '[ "$(lost43 c-442)" = 0 ] && [ "$(lost43 c-446)" = 0 ] && grep -q "c-446 INFO closed .*lifetime/done" "$T/tick.out"'
check "44c. the retired spool dir already swept: the mark still tells, no note" '[ "$(lost43 c-443)" = 0 ] && grep -q "c-443 INFO closed " "$T/tick.out"'
check "44d. an OLD ACCEPTED of an earlier task hides no lost lane: ONE note" '[ "$(lost43 c-444)" = 1 ]'
check "44e. a mark of the id's earlier holder hides none either, and is dropped" '[ "$(lost43 c-445)" = 1 ] && [ ! -e "$D/lane-rotate/closed.c-445" ] && [ -e "$D/lane-rotate/closed.c-441" ]'
reset; mkdir -p "$D/lane-rotate"; watch44 c-447; retire43 c-447; printf '13\n11\n' >"$T/send.rc"
tick; tick
check "44f. the send fails twice: no note, the watch kept, the reason logged once" '[ "$(lost43 c-447)" = 0 ] && [ -f "$D/lane-rotate/watch.c-447" ] && [ "$(n "$D/lane-rotate/lane-rotate.log" "c-447 WARN lost after rotation rid-c-447: the note to c-900 was not sent")" = 1 ] && ! grep -q "c-447 ALERT" "$T/tick.out"'
tick; tick
check "44g. the sender works again: ONE note, the watch gone, not repeated" '[ "$(lost43 c-447)" = 1 ] && [ ! -e "$D/lane-rotate/watch.c-447" ]'
watch44 c-448; retire43 c-448; echo 6 >"$T/send.rc"; tick; tick
check "44h. delivered with no poke (exit 6): ONE note, not repeated" '[ "$(lost43 c-448)" = 1 ] && [ ! -e "$D/lane-rotate/watch.c-448" ]'
check "44. no ERR trap" '! grep -q ERRTRAP "$T/tick.out"'

# --- 12. the cron row ----------------------------------------------------------------------------
M="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
check "12. manifest row lane-rotate, every minute" 'grep -qE "^lane-rotate +\| \* \* \* \* \* +\| src/bash/scripts/lane-rotate-cron.sh +\| lane-rotate/cron.log" "$M"'
check "12. the cron script is executable" '[ -x "$PROJ_ROOT/src/bash/scripts/lane-rotate-cron.sh" ]'

# --- 45. the cost of this file: no whole-second nap under the action (SPL-10288) --------------
# counted, never timed; 30 and 60 are the fixtures of cases 5, 30i (a running worker) and 25 (a hung pane)
long45="$(grep -E '^[1-9]' "$T/naps" | grep -cvxE '30|60')"
check "45. the action's 1 s naps go through the short nap (got $(n "$T/naps" '^0.1$'))" '[ "$(n "$T/naps" "^0.1$")" -gt 0 ]'
check "45. no other whole-second nap (got $long45)" '[ "$long45" = 0 ]'

echo "lane-rotate: $fails failure(s)"
[ "$fails" = 0 ]
