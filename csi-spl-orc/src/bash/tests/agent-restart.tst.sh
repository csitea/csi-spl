#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the one restart path of spec 102 section 4.1 (T008):
#          do_spl_agent_restart in a sandbox, through the ROTATE seams
#          (ROTATE_SPAWN, ROTATE_TMUX, ROTATE_KILL, ROTATE_AI, ROTATE_RUN),
#          WD_PS_CMD, WD_SEND and LEASE_PROC_ROOT. Processes are a ps stub +
#          a fake /proc, tmux a stub keeping panes in a file, spawn-window.sh,
#          ./run, spool-send.sh, kill and the identity map stubs that log, the
#          clock LEASE_NOW; a lane's worktree is a real clone of a bare
#          remote (the wip ref is real). It runs under set -E + an ERR trap: a lint on strays, ./run clears its own.
#   1. a lane rebirth: one process, same id and worktree, the wip ref pushed
#      before the spawn, the rebirth marker consumed, session.json #2, RS-*
#      phases ending DONE OK, ONE REBORN line to the orchestrator, no blocker
#   2. control: a crash right after a rebirth is S3, not rebirth (a blocker,
#      no REBORN); CAUSE=rebirth then finds no rebirth hit (exit 3); the
#      session, rebirth and restart counts carry across a new registry row
#      of the reused id (SPL-2443)
#   3. a lane with a live process (S4): stop first, TERM before the spawn
#   4. a seat: the new session acks before the old one retires; control: no
#      ack -> the old session keeps the seat, the new one is gone, exit 1
#   5. 4 lanes restart at once on 4 slots; control: a 5th at the same time
#      finds no free slot (exit 4)
#   6. limits: the 4th restart in an hour -> held out, ONE admin alert, still
#      held 2 h later; control: the 3rd in an hour runs
#   7. a failed lane spawn leaves no process, keeps the rebirth marker, clears
#      the watchdog's episode flag, is counted; the next try runs
#   8. a refusal by a guard (rotate.hold, the id lock) is not a restart done:
#      exit 4, the episode flag cleared, nothing counted; control: the guard
#      gone, it runs (c-101's report, 2026-10-06 and 10-07)
#   9. done and retired ids are never restarted (exit 3); control: a reused
#      id with a live registry row runs; a handoff that cannot be written
#      fails the restart (RS-HANDOFF FAIL, never OK) and spawns nothing
#  10. a hard end: a live session past HARD_END is restarted even with a
#      human client active (R3); control: a younger session -> exit 3
#  11. a dry run touches nothing
#  12. the human guard keys on the agent's window (c-491): a rebirth with the
#      owner active in another window of the same session runs; control: in
#      THAT window it is refused, nothing spawned, the marker kept; the hard
#      end with the owner in that window still runs (R3)
#  13. the new session parked on a "Settings Warning" dialog: RS-SPAWN FAIL
#      at once naming it, the new process signalled (nothing typed into the
#      dialog), ALERT = ask + owner DM, the alert recorded for recovery.
#      Control: case 1, the same rebirth on a plain screen, runs to DONE OK
#  13c. SPL-6615: the new session on 'auth/login' in the shared-credential
#      refresh gap (wiped, expiresAt 0): restored and probing ok -> dropped,
#      ONE respawn, DONE OK, no ask; still wiped -> RS-SPAWN FAIL + ask, one
#      spawn. Control: an hour-old live credential -> no gap, FAIL at once
#  14. an id with an open FAIL alert restarted to DONE OK: its ask closed and
#      ONE "recovered at <ts> by do_spl_agent_restart <rid> (<cause>), now pid
#      <pid>" line to the owner on that ask's thread. Control: no open alert,
#      no ask close and no line
#  15. RS-REPORT with the relay down (sat reboot drill 2026-10-08, n=3: the
#      orch lease on another box, no desk sidecar yet, spool-send exit 13):
#      the REBORN line is journaled (RS-REPORT QUEUED), the resend loop
#      delivers it once the relay is back (RS-REPORT OK, queue empty); a
#      crash blocker journaled with the loop off is sent, oldest first, by
#      the next restart's report. Control: ARS_REPORT_QUEUE=0 (the old code)
#      -> "RS-REPORT FAIL the REBORN line was not delivered", nothing kept
#  16. an m- (mistral / vibe) lane idle on its open plan after a Stop
#      (c-001@sat 2026-10-09, m-617 / m-618, n=2): the m- id passes, S1 hits,
#      the old pid stops first, a mistral session spawns. Controls: the plan
#      complete (exit 3), an x- id (FATAL)
#  17. a lane restored in flight continues its brief (owner rule A, t1
#      3192c200; c-539@sat 2026-10-09 read its handoff and stopped idle):
#      its seed carries "4. Then CONTINUE the brief", a brief.md nested four
#      seeds deep is cut back to the real brief (one seed header, the brief
#      path in section A). Controls: an unanswered blocker -> "4. Then WAIT",
#      a final result -> "4. Then FINISH", neither tells it to continue; an
#      answered blocker -> CONTINUE again; a message newer than the result
#      (m-682 2026-10-09: a reject 27 s after it) -> "4. Then ACT" naming
#      it, no FINISH; a restart ACK newer than the result still FINISHes
#  18. a standing seat whose last message is a result (a-591 2026-10-16,
#      perf round 6 R7 reviewer; m-159, a-563 before it): its seed says
#      "4. Then STAND BY", quotes the brief's seat line, no FINISH. The
#      brief markers, one per form the briefs write: a "## Seat rule"
#      heading, "You are a STANDING seat:", "- STANDING seat:", "stay up as
#      ... row reviewer". Controls: the same seat blocked -> WAIT, reopened
#      -> ACT, in flight -> CONTINUE; a row brief naming the round's
#      standing reviewer, or a "## How (seat rule: ...)" heading -> FINISH
#  19. S3 left behind (SPL-2511; m-419 sat 2026-10-18, n=1): the session
#      ended (the wrapper's screen, bash in front) and two `pnpm dev` node
#      pids it started, outside the pane, still carry the id: restarted,
#      not refused as a duplicate, the jobs neither killed nor taken for the
#      old session. Red control: the same pids without the ended screen ->
#      exit 4 duplicate (the old rule for every case)
#  20. the vendor at its usage limit (SPL-2900, fix D of the rotation
#      failures doc, row 3: <box-2> 10-18 00:54Z, n=1, c-002 restarted for a
#      stall opened on the 'usage limit' dialog): a fresh S2 kind=limit
#      verdict of a claude seat -> RS-GATE SKIP vendor limit, exit 4 (the
#      next tick asks again), nothing spawned, counted or alerted; the same
#      for a grok lane on grok's weekly limit. Red control (origin/master):
#      RS-SPAWN, then RS-SPAWN FAIL on the dialog + ALERT. Controls: a newer
#      clean verdict of another claude seat (claude works again) and a
#      verdict past ROTATE_CLAUDE_LIMIT_FRESH -> restarted to DONE OK.
#      SPL-3276 (sat 10-24 18:46Z, n=1, c-158 restarted onto its own weekly
#      limit): the seat's OWN fresh S2 kind=limit verdict refuses even when
#      another claude seat wrote a newer 0-byte out.s2. Red control
#      (origin/master): restarted
#      SPL-5617 (sat 2026-11-14, n=9): the box's login probe ok since that
#      own verdict opens the gate (restarted); control: probe limited ->
#      refused. Red control (origin/master): refused with the probe ok
#      SPL-5926 (one box 2026-11-18, n=1, a-919 restarted by the GC onto
#      its agy quota): agy's quota banner in the watchdog's pane capture
#      -> RS-GATE SKIP vendor limit, exit 4; control: no banner ->
#      restarted. Red control (origin/master): RS-GATE OK, spawned
#  21. S3 left behind is never a live harness (SPL-4248; g-523 main box
#      2026-10-29, n=1): the id's first window shows the ended screen, its
#      live grok runs in a second pane: exit 3 no S3 hit, nothing spawned,
#      the grok kept (origin/master: a second grok). Control: no live
#      harness anywhere -> restarted
#  22. a restart the box caused is not counted (SPL-4359; one box 2026-10-30,
#      n=2 seats, a DNS outage fenced 16 lanes, c-423 held at 12): a lane at
#      task_restart_max (12) with the fence's marker <wd>/fence.restart.<id>
#      is restarted on S3, not held, its restarts stay 12, its hourly line
#      says box-event, the marker is consumed. Controls: the next S3 with no
#      fence between is held; 12 plain S3 restarts are held; a marker past
#      WD_FENCE_RESTART_TTL counts. Cause reboot at 12 is restarted; 3
#      box-event lines in the hour do not hold the next S3
#  23. a restored lane restarted (SPL-5140; c-186 2026-11-07, n=1, two
#      sessions of one id for 111 s): the restore wrapper above the claude
#      is stopped by its own pid BEFORE the claude, in a window the fleet
#      server sees and in one it does not, so nothing resumes the id. Red
#      control (origin/master): the wrapper resumes a second session.
#      Controls: a parent that is no restore wrapper is not signalled; a
#      wrapper that survives SIGKILL stops the restart, the claude untouched.
#      A seat (start first): the wrapper goes after the ack, before the old claude
#  24. a standing seat spawned as a lane id (SPL-5326; one box 2026-11-11 05:04Z,
#      5 topic seats fenced and restarted as lanes): its brief heading "# Seat
#      brief:" or lifetime/standing restarts it in the seat slot 0, on the lane
#      path still (its wip pushed, no restart ack). Control: the same lane with
#      a "# Lane brief:" heading takes a lane slot (1)
#  25. a rotated standing seat whose last own message is a result (SPL-5334;
#      c-981 2026-11-11, n=1, read only: its newest outbox file is the
#      lane-rotate ACK, its brief a "# Seat brief:" heading none of
#      spl_ars_seat_line's forms match): its seed says STAND BY and quotes the
#      heading, no FINISH (origin/master: FINISH on the ACK line). Controls:
#      the same with a "# Lane brief:" heading -> FINISH; a rotated lane in
#      flight (a note, then the ACK) -> CONTINUE (origin/master: FINISH); a
#      rotated lane with an unanswered blocker -> WAIT (the rotation note and
#      the ACK's inbox copy answer nothing; origin/master: FINISH)
#  26. SPL-10288: the cost of this file: the bash, small tools and yq one
#      restart starts, and the real 1 s sleeps of a wait that runs out, are
#      counted, never timed
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T0=1800000000   # 2027-01-15T08:00:00Z
iso() { date -u -d "@$1" +%FT%TZ; }
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$T/hold" "$T/mem"
echo "100000.00 0.00" > "$T/proc/uptime"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"

# --- stubs --------------------------------------------------------------------
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/bin/ps"
# tmux: panes "$T/tmux/panes" as "<pane>\t<pane_pid>\t<session>\t<window>\t<fg>"; a change holds the lock
# (parallel runs), a read needs none (a change renames a whole file in)
cat > "$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; L="$T/tmux/log"; cmd="$1"; shift; tgt="" fmt="" a=""
esc=0
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -F) fmt="$2"; shift 2 ;; -e) esc=1; shift ;; -a|-p|-J|-l) shift ;; -S) shift 2 ;; *) a="$1"; shift ;; esac; done
row() { while IFS=$'\t' read -ra R; do [ "${R[0]}" = "$tgt" ] && return 0; done < "$P"; return 1; }
case "$cmd" in rename-window|kill-window) exec 9>>"$T/tmux/lock"; flock 9 ;; esac
case "$cmd" in
  list-panes) if [ "$fmt" = '#{pane_pid} #{pane_id}' ]; then while IFS=$'\t' read -ra R; do echo "${R[1]} ${R[0]}"; done < "$P"; else cat "$P"; fi ;;
  list-clients) cat "$T/tmux/clients" 2>/dev/null ;;
  display-message) row || exit 1
    case "$a" in *window_name*) echo "${R[3]}" ;; *session_id*) echo "${R[2]}" ;; *) echo "$tgt" ;; esac ;;
  capture-pane) row || exit 1
    if [ -f "$T/tmux/screen.$tgt" ]; then cat "$T/tmux/screen.$tgt"; else printf 'working on the brief\n'; fi
    if [ "$esc" = 1 ] && [ ! -f "$T/tmux/screen.$tgt" ]; then printf '────────\n❯ \n────────\n'; fi ;;
  rename-window) awk -F'\t' -v OFS='\t' -v p="$tgt" -v n="$a" '$1 == p {$4 = n} {print}' "$P" > "$P.new.$$" && mv "$P.new.$$" "$P"
    echo "rename $tgt $a" >> "$L" ;;
  send-keys) echo "keys $tgt $a" >> "$L" ;;
  kill-window) awk -F'\t' -v p="$tgt" '$1 != p' "$P" > "$P.new.$$" && mv "$P.new.$$" "$P"; echo "kill $tgt" >> "$L" ;;
esac
EOF
# spawn-window.sh <kind> <ID> <workdir> <seed> <slug> -> "<ID> <pane>"; a seat
# acks on task restart-<rid> (the rid is in the seed's first line) unless noack
cat > "$T/bin/spawn" <<'EOF'
#!/usr/bin/env bash
id="$2"; n="${id##*-}"; pid=$(( 3000 + 10#$n )); pane="%3$n"
br="$(git -C "$3" symbolic-ref -q --short HEAD 2>/dev/null)"
wip="$( [ -n "$br" ] && git -C "$3" ls-remote origin "refs/heads/wip/$br" 2>/dev/null | cut -c1-12)"
echo "spawn $1 $2 wd=$3 SPAWN_REUSE_ID=${SPAWN_REUSE_ID:-} seed=$4 wip=${wip:-none}" >> "$T/spawn.log"
echo "spawn $2" >> "$T/order.log"
[ -n "${SPAWN_GATE:-}" ] && for _ in $(seq 1200); do [ -e "$SPAWN_GATE" ] && break; sleep 0.1; done
mode="$(cat "$T/spawn.mode.$id" 2>/dev/null || echo ok)"
( exec 9>>"$T/tmux/lock"; flock 9; printf '%s\t%s\t$1\t%s@box1\tclaude\n' "$pane" "$pid" "$id" >> "$T/tmux/panes" )
if [ "$mode" != nostart ]; then mkdir -p "$T/proc/$pid"; echo "$1" > "$T/proc/$pid/comm"
  printf 'SPOOL_AGENT_ID=%s\0' "$id" > "$T/proc/$pid/environ"; printf 'Uid:\t%s\t%s\n' "$EUID" "$EUID" > "$T/proc/$pid/status"; fi
if [ "$mode" = ok ] && grep -q 'acknowledge the restart' "$4"; then
  rid="$(sed -n '1s/.*(\(.*\))$/\1/p' "$4")"
  jq -n --arg id "$id" --arg t "restart-$rid" '{v: 1, kind: "result", from: $id, task_id: $t, msg_id: "m1"}' > "$S/$id/outbox/ack.json"
  echo "ack $id" >> "$T/order.log"
fi
echo "$id $pane"
EOF
cat > "$T/bin/run" <<'EOF'
#!/usr/bin/env bash
echo "$2 PEER_SEAT=${PEER_SEAT:-} ASK_KIND=${ASK_KIND:-} DESK_TO=${DESK_TO:-}" >> "$T/run.log"
echo "$2 ASK_ID=${ASK_ID:-} DESK_TASK=${DESK_TASK:-} DESK_KIND=${DESK_KIND:-} BODY=${ASK_REASON:-}${DESK_BODY:-}" >> "$T/run2.log"
case "$2" in
  do_spl_asks_open) echo '{"asks":[]}' ;;
  do_spl_ask_put|do_spl_desk_reply|do_spl_fleet_notice|do_spl_peer_poll|do_spl_ask_close) exit 0 ;;
  *) exit 1 ;;
esac
EOF
cat > "$T/bin/kill" <<'EOF'
#!/usr/bin/env bash
echo "kill $*" >> "$T/kill.log"; echo "kill $2" >> "$T/order.log"; rm -rf "$T/proc/$2"
# a restore wrapper still alive resumes the id it ran (restore-core.inc.sh, the kick fallback)
if [ -s "$T/wrapped.$2" ]; then read -r w id dup < "$T/wrapped.$2"
  if [ -d "$T/proc/$w" ]; then mkdir -p "$T/proc/$dup"; echo claude > "$T/proc/$dup/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$id" > "$T/proc/$dup/environ"; echo "resume $id" >> "$T/order.log"; fi; fi
EOF
cat > "$T/bin/ai" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  adopt) echo "$3" > "$T/ai.$2" ;;
  pane-of) p="$(cat "$T/ai.$2" 2>/dev/null)"; [ -n "$p" ] && [ -d "$T/proc/$p" ] || exit 1
    awk -F'\t' -v p="$p" '$2 == p {print $1; exit}' "$T/tmux/panes" ;;
esac
EOF
# send: the relay is down while $T/relay.down exists (spool-send exit 13, nothing sent)
printf '#!/usr/bin/env bash\n[ -e "%s/relay.down" ] && exit 13\necho "send $*" >> "%s/sent"\n' "$T" "$T" > "$T/bin/send"
printf '#!/usr/bin/env bash\ncat "%s/tr.$1" 2>/dev/null\n' "$T" > "$T/bin/tr"
# SPL-5154, as dispatch-rotate.tst.sh: the ERR trap records a stray failing
# command (one ERRTRAP line on stderr) and the run goes on; the action runs as
# a plain command, because in a `||` list bash suppresses ERR for the whole
# call. ROTATE_TEST_STRAY=<fn>: <fn> starts with a failing command (red control).
cat > "$T/bin/act" <<'EOF'
#!/usr/bin/env bash
set -E
trap '[[ $BASH_COMMAND == return* ]] || echo "ERRTRAP: $BASH_COMMAND (line $LINENO)" >&2' ERR
do_log() { echo "$*"; }
# SPL-10288, the same restart with fewer processes and no real waiting.
# The clock: a wait of whole seconds moves this shell's SECONDS on by as much and
# naps 0.01 s; every peer here is a stub that has acted before it returns. Real
# time stays real for a part of a second (the id lock's holder is a real
# process), for the detached resend loop (15) and with ROTATE_TEST_REAL=1 (13, "at once").
sleep() {
  [[ -n "${NAP:-}" ]] || exec {NAP}<> <(:)
  if [[ "$1" == 0.05 ]] && (( NAPS++ < 5 )); then read -rt 0.01 -u "$NAP" || :; return 0; fi  # the first looks at the id lock
  if [[ "${ROTATE_TEST_REAL:-0}" == 1 || ! "$1" =~ ^[0-9]+$ || "${FUNCNAME[1]:-}" == spl_ars_report_retry_bg ]]; then command sleep "$@"; return; fi
  SECONDS=$((SECONDS + $1)); read -rt 0.01 -u "$NAP" || :
}
NAPS=0
# The plain forms of these tools are answered by this shell with the same output;
# any other form runs the real one. yq on the repo's cnf runs once per question.
date() {
  case "$#:$*" in *%N*) command date "$@" ;; 1:+*) printf "%(${1:1})T\n" -1 ;; "2:-u +"*) TZ=UTC0 printf "%(${2:1})T\n" -1 ;;
    "4:-u -d @"*" +"*) TZ=UTC0 printf "%(${4:1})T\n" "${3:1}" ;; *) command date "$@" ;; esac
}
dirname() { if [[ $# == 1 && "$1" == /*/*[^/] && "$1" != *//* ]]; then echo "${1%/*}"; else command dirname "$@"; fi; }
basename() { if [[ $# == 1 && "$1" == /*[^/] ]]; then echo "${1##*/}"; else command basename "$@"; fi; }
cat() {
  local l
  if [[ $# == 1 && -f "$1" && -r "$1" && "$1" != "$T/proc/"* ]]; then mapfile l < "$1"; printf '%s' "${l[@]}"; else command cat "$@"; fi
}
rm() {  # -f of files that are not there: nothing to do
  local f
  if [[ "$1" == -f ]]; then for f in "${@:2}"; do [[ "$f" != -* && ! -e "$f" && ! -L "$f" ]] || { command rm "$@"; return; }; done
  else command rm "$@"; fi
}
mkdir() { if [[ $# == 2 && "$1" == -p && -d "$2" ]]; then return 0; else command mkdir "$@"; fi; }
yq() {
  local k="$*" o
  [[ "${!#}" == */csi-spl-cnf/csi-spl/all.env.yaml ]] || { command yq "$@"; return; }
  k="$T/yq/${k//\//_}"; if [[ -e "$k" ]]; then cat "$k"; return; fi
  o="$(command yq "$@")" || return; echo "$o" > "$k.$BASHPID" && mv "$k.$BASHPID" "$k"; echo "$o"
}
# the tmux and ai stubs in a subshell, not a new bash for each call; a child script runs the files
for b in tmux ai; do eval "function $T/bin/$b() ( trap - ERR; source '$T/bin/$b' )"; done
timeout() { if [[ "$1 $4" == "-k $T/bin/tmux" ]]; then "${@:4}"; else command timeout "$@"; fi; }
source "$PROJ_PATH/src/bash/run/spl-agent-restart.func.sh"
if [[ -n "${ROTATE_TEST_STRAY:-}" ]]; then
  eval "stray_$(declare -f "$ROTATE_TEST_STRAY")"
  eval "$ROTATE_TEST_STRAY() { command false; stray_$ROTATE_TEST_STRAY \"\$@\"; }"
fi
do_spl_agent_restart
EOF
chmod +x "$T/bin/"*

export T S PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" \
  WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" LEASE_TRANSCRIPT_CMD="$T/bin/tr" \
  ROTATE_SPAWN="$T/bin/spawn" ROTATE_RUN="$T/bin/run" ROTATE_KILL="$T/bin/kill" ROTATE_AI="$T/bin/ai" PEER_RUN="$T/bin/run" \
  ROTATE_HOLD_DIR="$T/hold" ROTATE_MEMORY_DIR="$T/mem" ROTATE_AS_AGENT_DIRECT=1 ROTATE_POLL=1 ROTATE_TERM_WAIT=2 \
  ROTATE_NEW_EXIT_WAIT=1 ROTATE_ACK_TIMEOUT=3 WD_START_WAIT=3 LEASE_NOW="$T0" ROTATE_TRANSCRIPT="$T/old.jsonl" \
  HANDOFF_CAPTURE_CMD="echo working on the brief" WIP_GIT_NAME="FirstName LastName" WIP_GIT_EMAIL="dev@example.com" \
  GIT_CONFIG_GLOBAL=/dev/null LOGIN_STATE_DIR="$T/lc"
unset SPOOL_AGENT_ID REQ_FROM WD_EVIDENCE CLAUDE_BIN DRY_RUN

git init -q --bare "$T/remote.git"; mkdir "$T/yq"
# a lane's worktree is a copy of one real clone with one commit (SPL-10288)
git clone -q "$T/remote.git" "$T/wt0" 2>/dev/null; git -C "$T/wt0" checkout -q -b lane0; echo base > "$T/wt0/f.txt"
git -C "$T/wt0" add f.txt; git -C "$T/wt0" -c user.name=x -c user.email=x@example.com commit -q -m base
world() {
  rm -rf "$T/proc/"[0-9]* "$T/tmux/"* "$T/"*.log "$T/sent" "$T/relay.down" "$T/spawn.mode."* "$T/ai."* "$D" "$S/peer" "$S"/[cgm]-[0-9]* "$S/registry"*
  mkdir -p "$D" "$S/peer"
  printf 'LEASE_ENV=prd\nLEASE_TENANT=t1\nASKS_OWNER=HUM-10\n' > "$D/lease.conf"
  : > "$T/ps"; : > "$T/tmux/panes"; : > "$T/tmux/clients"
  printf '%s\n' '{"type":"user","timestamp":"2027-01-15T06:00:00Z","message":{"content":"Read your full task brief at /briefs/T999.md and implement it."}}' > "$T/old.jsonl"
}
# lane <id> <pane> <pid|-> [comm]: a lane with a real worktree (dirty), its window and maybe its process
lane() {
  local id="$1" pane="$2" pid="$3" comm="${4:-claude}" wt="$T/wt-$1" shellpid
  shellpid=$(( ${pane#%} + 5000 ))
  rm -rf "$wt"; cp -a "$T/wt0" "$wt"; git -C "$wt" branch -q -m "lane-$id"; echo dirty >> "$wt/f.txt"
  mkdir -p "$S/$id/inbox" "$S/$id/outbox" "$S/$id/lifetime"
  printf '%s\t%s\t%s\t%s\t20270115T0600Z\n' "$id" "$comm" "$pane" "$wt" >> "$S/registry.tsv"
  win "$id" "$pane" "$pid" "$comm"
}
win() {  # win <id> <pane> <pid|-> [comm]
  local id="$1" pane="$2" pid="$3" comm="${4:-claude}" shellpid
  shellpid=$(( ${pane#%} + 5000 ))
  if [[ "$pid" == - ]]; then
    printf '%s\t%s\t$1\t%s@box1\tbash\n' "$pane" "$shellpid" "$id" >> "$T/tmux/panes"
    echo "$shellpid 1 3600 bash" >> "$T/ps"
  else
    printf '%s\t%s\t$1\t%s@box1\t%s\n' "$pane" "$pid" "$id" "$comm" >> "$T/tmux/panes"
    echo "$pid 1 ${AGE:-3600} $comm" >> "$T/ps"
    mkdir -p "$T/proc/$pid"; echo "$comm" > "$T/proc/$pid/comm"
    printf 'SPOOL_AGENT_ID=%s\0' "$id" > "$T/proc/$pid/environ"
    printf 'Uid:\t%s\t%s\n' "$EUID" "$EUID" > "$T/proc/$pid/status"
  fi
}
hb() {  # hb <id> <state> <progress age> [jq extra]
  # .pid = the pane's harness pid, as the hook writes it: the watchdog reads a
  # heartbeat only when its .id and .pid are the process judged (SPL-4015)
  local pid; pid=$(awk -F'\t' -v w="$1@box1" '$4 == w && $5 != "bash" {p = $2} END {print p + 0}' "$T/tmux/panes")
  jq -n --arg st "$2" --arg p "$(iso $((T0 - $3)))" --argjson pid "$pid" \
    "{v: 1, id: \"$1\", pid: \$pid, state: \$st, event: \"Stop\", ts: \$p, progress_ts: \$p, tool: null, tool_since: null, api_error: null, calls: []} ${4:-}" \
    > "$S/$1/heartbeat.json"
}
reborn() { touch "$S/$1/lifetime/rebirth"; }   # /exit-clean --rebirth ran
crash() {  # crash <id>: the new session (spawned by the stub) died, its pane on a shell
  local n="${1##*-}"; rm -rf "$T/proc/$(( 3000 + 10#$n ))"
  awk -F'\t' -v OFS='\t' -v p="%3$n" '$1 == p {$5 = "bash"} {print}' "$T/tmux/panes" > "$T/tmux/p.new" && mv "$T/tmux/p.new" "$T/tmux/panes"
}
go() { env "$@" "$T/bin/act" > "$T/o" 2>&1; echo $?; }
alive() { [[ -d "$T/proc/$1" ]]; }
nproc() { grep -lx "SPOOL_AGENT_ID=$1" "$T/proc"/[0-9]*/environ 2>/dev/null | wc -l; }
rlog() { grep -c " [0-9]*T[0-9]*Z-rs-$1 $2 " "$D/rotate.log" 2>/dev/null || true; }

# SPL-5154, the red control of this file's ERRTRAP asserts: a stray planted at
# the start of the action leaves an ERRTRAP line, where the old
# `|| exit $?` stub left none
world; lane c-931 %31 -; reborn c-931
go ID=c-931 CAUSE=rebirth DRY_RUN=0 ROTATE_TEST_STRAY=do_spl_agent_restart >/dev/null
grep -q "^ERRTRAP: command false" "$T/o" && pass "0. control: a planted stray failing command shows as ERRTRAP" || fail "0. stray control: $(cat "$T/o")"

# --- 1. a lane rebirth ----------------------------------------------------------
# a counter in front of six tools, read by case 26
mkdir "$T/count"
for b in bash date dirname basename sleep yq; do
  printf '#!%s\necho "%s $*" >> "$T/started"\nexec %s "$@"\n' "$BASH" "$b" "$(command -v "$b")" > "$T/count/$b"
done
chmod +x "$T/count/"*
world; lane c-931 %31 -; reborn c-931
rc="$(PATH="$T/count:$PATH" go ID=c-931 CAUSE=rebirth DRY_RUN=0)"
bad=""
[[ "$rc" == 0 ]] || bad+=" rc=$rc"
[[ "$(nproc c-931)" == 1 ]] && alive 3931 || bad+=" processes=$(nproc c-931)"
grep -q "^spawn claude c-931 wd=$T/wt-c-931 SPAWN_REUSE_ID=1 " "$T/spawn.log" || bad+=" spawn:$(cat "$T/spawn.log" 2>/dev/null)"
grep -q ' wip=[0-9a-f]\{12\}$' "$T/spawn.log" || bad+=" wip-not-pushed-before-spawn"
[[ ! -e "$S/c-931/lifetime/rebirth" && -e "$S/c-931/lifetime/last-rebirth" ]] || bad+=" marker-not-consumed"
[[ "$(jq -r '"\(.n) \(.rebirths) \(.restarts) \(.cause)"' "$S/c-931/lifetime/session.json" 2>/dev/null)" == "1 1 1 rebirth" ]] || bad+=" session.json=$(cat "$S/c-931/lifetime/session.json" 2>/dev/null)"
for p in RS-GATE RS-RETIRE RS-CLEANUP RS-WIP RS-HANDOFF RS-SEED RS-SPAWN RS-REPORT DONE; do [[ "$(rlog c-931 $p)" -ge 1 ]] || bad+=" no-$p"; done
[[ "$(tail -1 "$D/rotate.log" | cut -d' ' -f3,4)" == "DONE OK" ]] || bad+=" last=$(tail -1 "$D/rotate.log")"
[[ "$(grep -c -- '--to orchestrator --kind note --task restart-c-931 --no-ask --body REBORN c-931@box1 #1 cause=rebirth handoff=' "$T/sent")" == 1 ]] || bad+=" reborn:$(cat "$T/sent" 2>/dev/null)"
grep -q -- '--ask blocker' "$T/sent" && bad+=" blocker-sent"
grep -q '^## 1. header' "$S/c-931/handoff/"*-rs-c-931.md && grep -q 'brief at /briefs/T999.md' "$S/c-931/handoff/"*-rs-c-931.seed.md || bad+=" handoff/seed"
grep -q ERRTRAP "$T/o" && bad+=" errtrap"
[[ -z "$bad" ]] && pass "1. a lane rebirth: one process, same id + worktree, wip pushed before the spawn, marker consumed, RS-* to DONE OK, ONE REBORN line" ||
  fail "1. rebirth:$bad -- $(tail -5 "$T/o")"

# --- 2. a crash right after a rebirth is S3 ---------------------------------------------
crash c-931; rm -f "$T/sent"
rc="$(go ID=c-931 CAUSE=rebirth DRY_RUN=0 LEASE_NOW=$((T0 + 600)))"
[[ "$rc" == 3 ]] && grep -q 'no rebirth hit' "$T/o" && pass "2. control: after a rebirth no rebirth hit is left (CAUSE=rebirth -> exit 3)" || fail "2. rebirth again rc=$rc: $(cat "$T/o")"
rc="$(go ID=c-931 CAUSE=S3 DRY_RUN=0 LEASE_NOW=$((T0 + 600)))"
[[ "$rc" == 0 ]] && grep -q -- '--kind note --ask blocker --task wd-c-931-' "$T/sent" && ! grep -q 'REBORN' "$T/sent" &&
  [[ "$(jq -r .cause "$S/c-931/lifetime/session.json")" == S3 ]] &&
  pass "2. a crash right after a rebirth is reported as S3 (a blocker), not rebirth" || fail "2. crash rc=$rc: $(cat "$T/sent" 2>/dev/null) $(tail -3 "$T/o")"
# the real spawn appends a registry row under the reused id each session: the
# counts still carry (SPL-2443: a-240 10-17 read "session #1, rebirths 0" after
# every GC restart, the caps never saw the loop). Red on the last-row match.
printf 'c-931\tclaude\t%%3931\t%s\t20270115T0810Z\t-\n' "$T/wt-c-931" >> "$S/registry.tsv"
crash c-931; win c-931 %3931 -   # the S3 restart above retired the stub's reused pane id: the new session's window, crashed
rc="$(go ID=c-931 CAUSE=S3 DRY_RUN=0 LEASE_NOW=$((T0 + 1200)))"
[[ "$rc" == 0 && "$(jq -r '"\(.n) \(.rebirths) \(.restarts) \(.spawned)"' "$S/c-931/lifetime/session.json")" == "3 1 3 20270115T0600Z" ]] &&
  pass "2. a new registry row per session: session #3, rebirths 1, restarts 3 carried, spawned = the first row" ||
  fail "2. counts across rows rc=$rc: $(cat "$S/c-931/lifetime/session.json" 2>/dev/null) $(tail -3 "$T/o")"

# --- 3. a live lane (S4): stop first -------------------------------------------------------
world; lane c-932 %32 4932; hb c-932 in-tool 1000 '| .tool = "Bash" | .tool_since = .progress_ts'
rc="$(go ID=c-932 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 ]] && ! alive 4932 && alive 3932 && [[ "$(head -2 "$T/order.log" | tr '\n' ' ')" == "kill 4932 spawn c-932 " ]] &&
  pass "3. a live lane: TERM the old pid first, then the spawn" || fail "3. stop first rc=$rc: $(cat "$T/order.log" 2>/dev/null) $(tail -3 "$T/o")"

# --- 4. a seat: start first, ack before retire ---------------------------------------------
world; echo "c-004 claude" > "$S/peer/seats"; lane c-004 %4 4004; hb c-004 in-tool 1000 '| .tool = "Bash" | .tool_since = .progress_ts'
rc="$(go ID=c-004 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 ]] && ! alive 4004 && alive 3004 && [[ "$(tr '\n' ' ' < "$T/order.log")" == "spawn c-004 ack c-004 kill 4004 " ]] && [[ "$(rlog c-004 RS-ACK)" == 1 ]] &&
  pass "4. a seat: the new session acks before the old one retires" || fail "4. seat rc=$rc: $(cat "$T/order.log" 2>/dev/null) $(tail -4 "$T/o")"
world; echo "c-004 claude" > "$S/peer/seats"; lane c-004 %4 4004; hb c-004 in-tool 1000 '| .tool = "Bash" | .tool_since = .progress_ts'; echo noack > "$T/spawn.mode.c-004"
mv "$T/started" "$T/started.1"
rc="$(PATH="$T/count:$PATH" go ID=c-004 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 1 ]] && alive 4004 && ! alive 3004 && grep -q 'RS-ACK FAIL' "$D/rotate.log" && ! grep -q '^kill 4004' "$T/order.log" &&
  pass "4. control: no ack -> the old session keeps the seat, the new one is gone (exit 1)" || fail "4. noack rc=$rc: $(cat "$T/order.log") $(tail -4 "$T/o")"

# --- 5. 4 lanes at once on 4 slots ------------------------------------------------------------
world; for n in 41 42 43 44 45; do lane "c-9$n" "%$n" -; reborn "c-9$n"; done
# spawning() <n>: wait (up to 60 s) until <n> of the four reached their spawn.
# The spawns hold their slots on SPAWN_GATE, not for a fixed time: on a starved
# runner (gate 10 run 37793965167, c-551) a 3 s spawn ended before the 5th
# restart began. Each restart writes its own output file (a shared $T/o got
# the 4th restart's lines in o.45)
spawning() { local _; for _ in $(seq 600); do [ "$(grep -c '^spawn c-94[1-4]$' "$T/order.log" 2>/dev/null)" = "$1" ] && return 0; sleep 0.1; done; return 1; }
go1() { local n="$1"; shift; env "$@" "$T/bin/act" > "$T/o.$n" 2>&1; echo $? > "$T/rc.$n"; }
rm -f "$T/gate"
for n in 41 42 43 44; do go1 "$n" ID="c-9$n" CAUSE=rebirth DRY_RUN=0 SPAWN_GATE="$T/gate" & done
spawning 4; touch "$T/gate"; wait
ok=0; for n in 41 42 43 44; do [[ "$(cat "$T/rc.$n")" == 0 ]] && ok=$((ok + 1)); done
slots="$(grep -o 'RS-GATE OK .*; slot [0-9]' "$D/rotate.log" | grep -o 'slot [0-9]' | sort -u | tr '\n' ' ')"
[[ "$ok" == 4 && "$slots" == "slot 1 slot 2 slot 3 slot 4 " ]] && pass "5. 4 lanes restart at once on 4 slots" || fail "5. ok=$ok slots='$slots' $(cat "$T/o.4"*)"
world; for n in 41 42 43 44 45; do lane "c-9$n" "%$n" -; reborn "c-9$n"; done
rm -f "$T/gate"
for n in 41 42 43 44; do go1 "$n" ID="c-9$n" CAUSE=rebirth DRY_RUN=0 RESTART_SLOTS=4 SPAWN_GATE="$T/gate" & done
spawning 4; go1 45 ID=c-945 CAUSE=rebirth DRY_RUN=0 RESTART_SLOTS=4; touch "$T/gate"; wait
r="$(cat "$T"/rc.4[1-5] | sort | tr '\n' ' ')"
[[ "$r" == "0 0 0 0 4 " ]] && grep -q 'no free restart slot' "$T/o.45" && pass "5. control: a 5th at the same time finds no free slot (exit 4)" || fail "5. 5th: $r $(cat "$T/o.45")"

# --- 6. limits ------------------------------------------------------------------------------------
world; lane c-933 %33 -; reborn c-933; printf '%s S3\n' $((T0 - 1200)) $((T0 - 600)) > "$S/c-933/lifetime/restarts"
rc="$(go ID=c-933 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 0 && "$(grep -c . "$S/c-933/lifetime/restarts")" == 3 ]] && pass "6. control: the 3rd restart in an hour runs (counted: 3)" || fail "6. third rc=$rc: $(tail -3 "$T/o")"
world; lane c-934 %34 -; reborn c-934; printf '%s S3\n' $((T0 - 1800)) $((T0 - 1200)) $((T0 - 600)) > "$S/c-934/lifetime/restarts"
rc="$(go ID=c-934 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 4 && ! -e "$T/spawn.log" && -s "$S/c-934/lifetime/heldout" ]] && grep -q 'held out: 3 restarts in the last hour' "$T/o" &&
  [[ "$(grep -c '^do_spl_fleet_notice .*DESK_TO=\( \|$\)' "$T/run.log")" == 1 ]] &&
  pass "6. the 4th restart in an hour: held out, ONE admin alert, nothing spawned" || fail "6. fourth rc=$rc: $(cat "$T/o")"
rc="$(go ID=c-934 CAUSE=rebirth DRY_RUN=0 LEASE_NOW=$((T0 + 7200)))"
[[ "$rc" == 4 && ! -e "$T/spawn.log" ]] && grep -q 'held out until the admin clears it' "$T/o" && [[ "$(grep -c '^do_spl_fleet_notice' "$T/run.log")" == 1 ]] &&
  pass "6. still held 2 h later (no expiry), no second alert" || fail "6. 2 h later rc=$rc: $(cat "$T/o")"

# --- 7. a failed lane spawn ---------------------------------------------------------------------------
world; lane c-935 %35 -; reborn c-935; echo nostart > "$T/spawn.mode.c-935"; mkdir -p "$D/wd"; echo "$T0" > "$D/wd/c-935.ep.S3.takeover"
rc="$(go ID=c-935 CAUSE=rebirth DRY_RUN=0 WD_EVIDENCE="rebirth: x")"
[[ "$rc" == 1 && "$(nproc c-935)" == 0 ]] && [[ "$(awk -F'\t' '$1 == "%35" {print $4}' "$T/tmux/panes")" == c-935@box1 && -z "$(awk -F'\t' '$1 == "%3935"' "$T/tmux/panes")" ]] &&
  [[ -e "$S/c-935/lifetime/rebirth" && ! -e "$D/wd/c-935.ep.S3.takeover" && "$(grep -c . "$S/c-935/lifetime/restarts")" == 1 ]] && grep -q 'RS-SPAWN FAIL' "$D/rotate.log" &&
  pass "7. a failed spawn: no process, the old window kept, the marker kept, the episode flag cleared, counted" || fail "7. failed rc=$rc: $(tail -4 "$T/o")"
rm -f "$T/spawn.mode.c-935"
rc="$(go ID=c-935 CAUSE=rebirth DRY_RUN=0 LEASE_NOW=$((T0 + 60)))"
[[ "$rc" == 0 && "$(nproc c-935)" == 1 ]] && pass "7. the next try runs" || fail "7. retry rc=$rc: $(tail -4 "$T/o")"

# --- 8. a guard refusal is not a restart done ----------------------------------------------------------
world; lane c-936 %36 -; reborn c-936; echo "c-002 $T0 r1" > "$D/rotate.hold"; mkdir -p "$D/wd"; echo "$T0" > "$D/wd/c-936.ep.S3.takeover"
rc="$(go ID=c-936 CAUSE=rebirth DRY_RUN=0 WD_EVIDENCE="rebirth: x")"
[[ "$rc" == 4 && ! -e "$D/wd/c-936.ep.S3.takeover" && ! -e "$S/c-936/lifetime/restarts" && ! -e "$T/spawn.log" ]] && grep -q 'rotate.hold names c-002' "$T/o" &&
  pass "8. refused by rotate.hold: exit 4, the episode flag cleared (the next tick retries), nothing counted" || fail "8. hold rc=$rc: $(cat "$T/o")"
# X holds c-936 until killed (the sleep keeps the pid its lock follows)
SPOOL_ROOT="$S" bash -c 'source "$PROJ_PATH/src/bash/run/spl-rotate-lib.func.sh"; spl_agent_id_lock c-936 X r 0 && exec sleep 600' & hp=$!
for _ in $(seq 300); do grep -q '^X ' "$S/c-936/lifetime/restart.holder" 2>/dev/null && break; sleep 0.1; done
rm -f "$D/rotate.hold"; echo "$T0" > "$D/wd/c-936.ep.S3.takeover"
rc="$(go ID=c-936 CAUSE=rebirth DRY_RUN=0 WD_EVIDENCE="rebirth: x")"; kill "$hp" 2>/dev/null; wait "$hp" 2>/dev/null
[[ "$rc" == 4 && ! -e "$D/wd/c-936.ep.S3.takeover" && ! -e "$S/c-936/lifetime/restarts" ]] && grep -q 'id lock' "$T/o" &&
  pass "8. refused by the id lock: the same" || fail "8. idlock rc=$rc: $(cat "$T/o")"
rc="$(go ID=c-936 CAUSE=rebirth DRY_RUN=0 WD_EVIDENCE="rebirth: x")"
[[ "$rc" == 0 && "$(nproc c-936)" == 1 ]] && pass "8. control: the guards gone, the retry runs" || fail "8. retry rc=$rc: $(tail -3 "$T/o")"

# --- 9. done, retired, an unwritable handoff ----------------------------------------------------------------
world; lane c-937 %37 -; echo '{"started":"2027-01-15T07:00:00Z"}' > "$S/c-937/lifetime/session.json"; touch -d "@$((T0 - 60))" "$S/c-937/lifetime/done"
rc="$(go ID=c-937 CAUSE=S3 DRY_RUN=0)"
[[ "$rc" == 3 && ! -e "$T/spawn.log" ]] && grep -q 'done' "$T/o" && pass "9. done (lifetime/done newer than the session): exit 3" || fail "9. done rc=$rc: $(cat "$T/o")"
world; lane c-938 %38 -; cp "$S/registry.tsv" "$S/registry.retired.tsv"; : > "$S/registry.tsv"
rc="$(go ID=c-938 CAUSE=S3 DRY_RUN=0)"
[[ "$rc" == 3 && ! -e "$T/spawn.log" ]] && grep -q 'retired' "$T/o" && pass "9. retired (registry.retired.tsv, no live row): exit 3" || fail "9. retired rc=$rc: $(cat "$T/o")"
cp "$S/registry.retired.tsv" "$S/registry.tsv"
rc="$(go ID=c-938 CAUSE=S3 DRY_RUN=0)"
[[ "$rc" == 0 ]] && pass "9. control: a reused id with a live registry row runs" || fail "9. reused rc=$rc: $(tail -3 "$T/o")"
# SPL-7744: an open row, no window, no process; control: no row at all
world; printf 'c-939\tclaude\t%%39\t%s\t20270115T0600Z\n' "$T" > "$S/registry.tsv"
rc="$(go ID=c-939 CAUSE=gc DRY_RUN=0)"
[[ "$rc" == 3 && ! -e "$T/spawn.log" ]] && grep -q 'REFUSED c-939: registered on this box.*no window.*IDENTITY_RESTORE_IDS=c-939 ' "$T/o" && ! grep -q 'not an agent of this box' "$T/o" &&
  pass "9. registered, no window, no process: exit 3, its restore named" || fail "9. windowless rc=$rc: $(cat "$T/o")"
rc="$(go ID=c-998 CAUSE=gc DRY_RUN=0)"
[[ "$rc" == 3 ]] && grep -q 'REFUSED c-998: not an agent of this box' "$T/o" && pass "9. control: an unknown id is not an agent of this box (exit 3)" || fail "9. unknown rc=$rc: $(cat "$T/o")"
world; lane c-939 %39 -; rm -rf "$S/c-939/handoff"; echo x > "$S/c-939/handoff"
rc="$(go ID=c-939 CAUSE=S3 DRY_RUN=0)"
[[ "$rc" == 1 && ! -e "$T/spawn.log" ]] && grep -q 'RS-HANDOFF FAIL' "$D/rotate.log" && ! grep -q 'RS-HANDOFF OK' "$D/rotate.log" &&
  pass "9. a handoff that cannot be written: RS-HANDOFF FAIL (never OK), nothing spawned" || fail "9. handoff rc=$rc: $(cat "$D/rotate.log" 2>/dev/null)"

# --- 10. the hard end ----------------------------------------------------------------------------------------
world; AGE=7300 lane c-940 %40 4940; hb c-940 working 10; echo "\$1 $((T0 - 20))" > "$T/tmux/clients"
rc="$(go ID=c-940 CAUSE=hard-end DRY_RUN=0)"
[[ "$rc" == 0 ]] && ! alive 4940 && alive 3940 && grep -q 'hard_killed: true' "$S/c-940/handoff.md" &&
  pass "10. a session past HARD_END: restarted with a human client active (R3), hard_killed in the handoff" || fail "10. hard end rc=$rc: $(tail -4 "$T/o")"
world; AGE=3600 lane c-940 %40 4940; hb c-940 working 10
rc="$(go ID=c-940 CAUSE=hard-end DRY_RUN=0)"
[[ "$rc" == 3 ]] && alive 4940 && pass "10. control: a session 1 h old -> exit 3" || fail "10. young rc=$rc: $(cat "$T/o")"

# --- 11. a dry run ----------------------------------------------------------------------------------------
world; lane c-941 %41 -; reborn c-941
rc="$(go ID=c-941 CAUSE=rebirth)"
[[ "$rc" == 0 && ! -e "$T/spawn.log" && ! -e "$D/rotate.log" && ! -e "$T/sent" && -e "$S/c-941/lifetime/rebirth" && ! -e "$S/c-941/lifetime/restarts" ]] &&
  grep -q 'RS-SPAWN PLAN' "$T/o" && pass "11. a dry run: PLAN lines, nothing touched" || fail "11. dry rc=$rc: $(cat "$T/o")"

# --- 12. the human guard keys on the agent's window ----------------------------------------------
# wid <pane> <window id>: the window column tmux prints after the fg command
wid() { awk -F'\t' -v OFS='\t' -v p="$1" -v w="$2" '$1 == p {$6 = w} {print}' "$T/tmux/panes" > "$T/tmux/p.new" && mv "$T/tmux/p.new" "$T/tmux/panes"; }
world; lane c-941 %41 -; wid %41 @41; reborn c-941; echo "\$1 $((T0 - 20)) @7" > "$T/tmux/clients"
rc="$(go ID=c-941 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 0 ]] && alive 3941 && pass "12. a rebirth, the owner active in another window of its session: restarted" || fail "12. other window rc=$rc: $(tail -4 "$T/o")"
world; lane c-941 %41 -; wid %41 @41; reborn c-941; echo "\$1 $((T0 - 20)) @41" > "$T/tmux/clients"
rc="$(go ID=c-941 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 4 && ! -e "$T/spawn.log" && -e "$S/c-941/lifetime/rebirth" ]] && grep -q 'REFUSED c-941: a human client was active 20s ago' "$T/o" &&
  pass "12. control: the owner active in THAT window: refused (exit 4), nothing spawned, the marker kept" || fail "12. that window rc=$rc: $(tail -4 "$T/o")"
world; AGE=7300 lane c-942 %42 4942; wid %42 @42; hb c-942 working 10; echo "\$1 $((T0 - 20)) @42" > "$T/tmux/clients"
rc="$(go ID=c-942 CAUSE=hard-end DRY_RUN=0)"
[[ "$rc" == 0 ]] && ! alive 4942 && pass "12. control: the hard end with the owner in THAT window still restarts (R3)" || fail "12. hard end rc=$rc: $(tail -4 "$T/o")"

# --- 13. a dialog on the new session fails the start at once ------------------------------------
world; lane c-943 %43 -; reborn c-943
printf '  Settings Warning\n  ❯ 1. Continue\n    2. Fix with Claude\n    3. Exit and fix manually\n' > "$T/tmux/screen.%3943"
# "at once" = well inside the check's wait: a whole restart under it took
# 17 s on a loaded runner (gate 10 run 37976556608) against the old 15 of 20
t0=$SECONDS; rc="$(go ID=c-943 CAUSE=rebirth DRY_RUN=0 ROTATE_START_CHECK_WAIT=120 ROTATE_TEST_REAL=1)"; took=$((SECONDS - t0))
[[ "$rc" == 1 && "$took" -lt 60 && "$(nproc c-943)" == 0 ]] &&
  grep -q "RS-SPAWN FAIL the new session in %3943 is stopped on a 'Settings Warning' dialog" "$D/rotate.log" &&
  grep -q '^kill -TERM 3943$' "$T/kill.log" && ! grep -q '^keys %3943 ' "$T/tmux/log" 2>/dev/null &&
  pass "13. Settings Warning on the new session: RS-SPAWN FAIL at once (${took}s), named, signalled, nothing typed" ||
  fail "13. rc=$rc took=${took}s $(tail -5 "$T/o") keys: $(grep %3943 "$T/tmux/log" 2>/dev/null)"
grep -q '^do_spl_ask_put .*ASK_KIND=blocker' "$T/run.log" && grep -q '^do_spl_fleet_notice .*DESK_TO=\( \|$\)' "$T/run.log" &&
  grep -qE '^[0-9a-f-]{36} [0-9]{8}T[0-9]{4}Z-rs-c-943 RS-SPAWN$' "$S/c-943/lifetime/alerts.open" &&
  pass "13. ... ALERT = ask + owner DM, recorded in lifetime/alerts.open" || fail "13. alert: $(cat "$T/run.log") $(cat "$S/c-943/lifetime/alerts.open" 2>&1)"
! grep -q ERRTRAP "$T/o" && pass "13. no stray failing command under the ERR trap" || fail "13. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 13b. the Settings Error menu: a settings file the session cannot read ----------------------
# The screen as claude 2.1.292 drew it on 2026-10-20 (n=7 rotations, a
# throwaway probe): the agent user started in the box user's home, whose 0600
# ~/.claude/settings.json it reads as project settings. Before 13b's pattern
# this was "no input box ... and no known dialog" and a 900 s ack wait.
world; lane c-950 %50 -; reborn c-950
printf '%s\n' '  Settings Error' '' '  /srv/boxuser/.claude/settings.json' \
  "  └ Settings file could not be read: EACCES: permission denied, open '/srv/boxuser/.claude/settings.json'" '' \
  '  Files with errors are skipped entirely, not just the invalid settings.' '' \
  '  ❯ 1. Fix with Claude' '    2. Exit and fix manually' '    3. Continue without these settings' '' \
  '  Enter to confirm · Esc to cancel' > "$T/tmux/screen.%3950"
t0=$SECONDS; rc="$(go ID=c-950 CAUSE=rebirth DRY_RUN=0 ROTATE_START_CHECK_WAIT=120 ROTATE_TEST_REAL=1)"; took=$((SECONDS - t0))
[[ "$rc" == 1 && "$took" -lt 60 && "$(nproc c-950)" == 0 ]] &&
  grep -q "RS-SPAWN FAIL the new session in %3950 is stopped on a 'Settings Error' dialog (not answered: fix its cause, a settings file the session cannot read" "$D/rotate.log" &&
  grep -q '^kill -TERM 3950$' "$T/kill.log" && ! grep -q '^keys %3950 ' "$T/tmux/log" 2>/dev/null &&
  pass "13b. Settings Error menu on the new session: RS-SPAWN FAIL at once (${took}s), named with its hint, nothing typed" ||
  fail "13b. rc=$rc took=${took}s $(tail -5 "$T/o") $(grep -a 'c-950' "$D/rotate.log" | tail -3) keys: $(grep %3950 "$T/tmux/log" 2>/dev/null)"
# control: the old wording of a Settings Warning still names a Settings Warning (first match wins)
# shellcheck source=../features/spawn-agents/lib/start-check.inc.sh
source "$PROJ_PATH/src/bash/features/spawn-agents/lib/start-check.inc.sh"
[[ "$(printf '  Settings Warning\n  ❯ 1. Continue\n    3. Exit and fix manually\n' | spool_start_dialog)" == 'Settings Warning' &&
   "$(printf '  Applying the settings now\n────\n❯ \n────\n' | spool_start_dialog)" == '' ]] &&
  pass "13b. control: a Settings Warning stays a Settings Warning; a bare 'settings' is no dialog" || fail "13b. control: the matcher order or a bare-settings match"

# --- 13c. auth/login in the shared-credential refresh gap (SPL-6615) --------------------------
# As dispatch-rotate.tst.sh 14b: the credential stub's stat prints the first
# line of cred.stat and drops it while more follow; a probe prints cred.probe
# ("ok ok" when absent), logs the call, and an ok probe runs cred.onok once
# (the healed login: the next session starts on a plain screen).
cat > "$T/bin/cred" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  stat) head -1 "$T/cred.stat"; if [ "$(wc -l < "$T/cred.stat")" -gt 1 ]; then sed -i 1d "$T/cred.stat"; fi ;;
  probe) echo probe >> "$T/cred.log"; v="$(cat "$T/cred.probe" 2>/dev/null || echo 'ok ok')"; echo "$v"
    case "$v" in ok*) if [ -f "$T/cred.onok" ]; then mv "$T/cred.onok" "$T/cred.onok.ran"; bash "$T/cred.onok.ran"; fi ;; esac ;;
esac
EOF
chmod +x "$T/bin/cred"
login_gap() {  # login_gap <id> <stat line>...: a lane whose new session lands on 'auth/login'
  local id="$1" n="${1##*-}"; shift
  world; rm -f "$T/cred."*; lane "$id" "%$n" -; reborn "$id"; printf '%s\n' "$@" > "$T/cred.stat"
  printf '  Not logged in · Please run /login\n' > "$T/tmux/screen.%3$n"
  printf 'rm -f "$T/tmux/screen.%%3%s"\n' "$n" > "$T/cred.onok"
}
now=$(date +%s)
# (a) wiped, then restored by the login check: one respawn, DONE OK
login_gap c-951 "aaaaaaaaaaaa 0 $now" "bbbbbbbbbbbb 1790000000000 $now"
rc="$(go ID=c-951 CAUSE=rebirth DRY_RUN=0 ROTATE_LOGIN_CRED_CMD="$T/bin/cred")"
[[ "$rc" == 0 && "$(grep -c '^spawn claude c-951 ' "$T/spawn.log")" == 2 && "$(nproc c-951)" == 1 && "$(grep -c . "$T/cred.log" 2>/dev/null)" == 1 ]] &&
  grep -q "RS-SPAWN WAIT %3951: a 'auth/login' dialog; screen: Not logged in" "$D/rotate.log" &&
  grep -q "RS-SPAWN WAIT %3951: auth/login in the login gap (credential aaaaaaaaaaaa expiresAt 0, written [0-9]*s ago)" "$D/rotate.log" &&
  grep -q "RS-SPAWN WAIT credential bbbbbbbbbbbb probes ok after [0-9]*s" "$D/rotate.log" &&
  grep -q "RS-SPAWN WAIT %3951 (pid 3951) dropped: the login healed, one respawn" "$D/rotate.log" &&
  grep -q 'RS-SPAWN OK new pid 3951 in %3951' "$D/rotate.log" && ! grep -q 'RS-SPAWN FAIL' "$D/rotate.log" &&
  [[ "$(tail -1 "$D/rotate.log" | cut -d' ' -f3,4)" == "DONE OK" ]] &&
  pass "13c. auth/login in the login gap, the credential restored: dropped, ONE respawn, DONE OK" ||
  fail "13c. gap healed rc=$rc spawns=$(grep -c '^spawn claude c-951 ' "$T/spawn.log") $(grep -a c-951 "$D/rotate.log" | tail -8)"
grep -q '^kill -TERM 3951$' "$T/kill.log" && grep -q '^kill %3951$' "$T/tmux/log" && ! grep -q '^keys %3951 ' "$T/tmux/log" &&
  ! grep -q '^do_spl_ask_put ' "$T/run.log" 2>/dev/null &&
  pass "13c. ... the parked session signalled, its window closed, nothing typed, no ask" || fail "13c. drop: $(cat "$T/kill.log" "$T/tmux/log" "$T/run.log" 2>&1)"
! grep -q ERRTRAP "$T/o" && pass "13c. no stray failing command under the ERR trap" || fail "13c. ERRTRAP: $(grep ERRTRAP "$T/o")"
# (b) wiped, and it stays wiped: RS-SPAWN FAIL and its ask, as before; a wiped one is never probed
login_gap c-952 "aaaaaaaaaaaa 0 $now"
rc="$(go ID=c-952 CAUSE=rebirth DRY_RUN=0 ROTATE_LOGIN_CRED_CMD="$T/bin/cred" ROTATE_LOGIN_RACE_WAIT=2)"
[[ "$rc" == 1 && "$(grep -c '^spawn claude c-952 ' "$T/spawn.log")" == 1 && "$(nproc c-952)" == 0 && ! -e "$T/cred.log" ]] &&
  grep -q "RS-SPAWN WAIT %3952: no credential probed ok within 2s (now aaaaaaaaaaaa expiresAt 0): the start fails" "$D/rotate.log" &&
  grep -q "RS-SPAWN FAIL the new session in %3952 is stopped on a 'auth/login' dialog" "$D/rotate.log" &&
  grep -q '^do_spl_ask_put .*ASK_KIND=blocker' "$T/run.log" &&
  pass "13c. auth/login, the credential stays wiped: RS-SPAWN FAIL + ask, one spawn" ||
  fail "13c. stays wiped rc=$rc $(grep -a c-952 "$D/rotate.log" | tail -6) $(cat "$T/run.log" 2>&1)"
# control: auth/login on an hour-old live credential is no gap: FAIL at once, no probe
login_gap c-953 "cccccccccccc 1790000000000 $(( now - 3600 ))"
rc="$(go ID=c-953 CAUSE=rebirth DRY_RUN=0 ROTATE_LOGIN_CRED_CMD="$T/bin/cred")"
[[ "$rc" == 1 && "$(grep -c '^spawn claude c-953 ' "$T/spawn.log")" == 1 && ! -e "$T/cred.log" ]] &&
  grep -q "RS-SPAWN WAIT %3953: auth/login, credential cccccccccccc expiresAt 1790000000000 written 36[0-9][0-9]s ago: not the login gap" "$D/rotate.log" &&
  grep -q "RS-SPAWN FAIL the new session in %3953 is stopped on a 'auth/login' dialog" "$D/rotate.log" &&
  pass "13c. control: auth/login on an hour-old live credential: no wait, no respawn, RS-SPAWN FAIL" || fail "13c. control rc=$rc $(grep -a c-953 "$D/rotate.log" | tail -5)"
! grep -q ERRTRAP "$T/o" && pass "13c. control: no stray failing command under the ERR trap" || fail "13c. ERRTRAP: $(grep ERRTRAP "$T/o")"
rm -f "$T/cred."*

# --- 14. recovered ------------------------------------------------------------------------------
world; lane c-944 %44 -; reborn c-944
echo "1a2b3c4d-1111-4222-8333-944455556666 20270115T0700Z-rs-c-944 RS-SPAWN" > "$S/c-944/lifetime/alerts.open"
rc="$(go ID=c-944 CAUSE=rebirth DRY_RUN=0)"
line="c-944@box1 recovered at [0-9T:-]*Z by do_spl_agent_restart [0-9]*T[0-9]*Z-rs-c-944 (rebirth), now pid 3944"
[[ "$rc" == 0 && ! -e "$S/c-944/lifetime/alerts.open" ]] &&
  grep -q "^do_spl_ask_close ASK_ID=1a2b3c4d-1111-4222-8333-944455556666 .*BODY=$line\$" "$T/run2.log" &&
  grep -q "^do_spl_fleet_notice ASK_ID= DESK_TASK= DESK_KIND=note BODY=$line\$" "$T/run2.log" &&
  [[ "$(grep -c 'recovered at' "$T/run2.log")" == 2 ]] &&
  pass "14. an open alert + DONE OK: the ask closed, one recovered line on its thread, the file gone" || fail "14. rc=$rc $(cat "$T/run2.log" 2>&1) $(tail -3 "$T/o")"
world; rm -f "$T/run2.log"; lane c-945 %45 -; reborn c-945
rc="$(go ID=c-945 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 0 ]] && ! grep -q 'do_spl_ask_close\|recovered at' "$T/run2.log" 2>/dev/null &&
  pass "14. control: no open alert, no ask close and no line" || fail "14. control rc=$rc $(cat "$T/run2.log" 2>&1)"

# --- 15. RS-REPORT with the relay down ------------------------------------------------------
Q="$D/wd/report.queue"
world; lane c-946 %46 -; reborn c-946; touch "$T/relay.down"
rc="$(go ID=c-946 CAUSE=rebirth DRY_RUN=0 ARS_REPORT_RETRY=1)"
[[ "$rc" == 0 && ! -e "$T/sent" && -n "$(compgen -G "$Q/*-rs-c-946.json")" ]] &&
  grep -q 'RS-REPORT QUEUED the REBORN line was not delivered (spool-send exit 13): journaled in ' "$D/rotate.log" &&
  ! grep -q 'RS-REPORT FAIL' "$D/rotate.log" &&
  pass "15. relay down: the REBORN line journaled (RS-REPORT QUEUED), not lost" || fail "15. queued rc=$rc: $(grep RS-REPORT "$D/rotate.log") $(ls "$Q" 2>&1)"
rm -f "$T/relay.down"
# The flush deletes its claim, then logs RS-REPORT OK: wait for that line too,
# or an empty queue between the two reads as a missing OK (wf 10 38944967172).
for _ in $(seq 100); do [[ -z "$(ls "$Q" 2>/dev/null)" ]] && grep -q REBORN "$T/sent" 2>/dev/null &&
  grep -q 'rs-c-946 RS-REPORT OK' "$D/rotate.log" 2>/dev/null && break; sleep 0.1; done
[[ -z "$(ls -A "$Q")" && "$(grep -c -- '--to orchestrator --kind note --task restart-c-946 --no-ask --body REBORN c-946@box1 #1 cause=rebirth' "$T/sent" 2>/dev/null)" == 1 ]] &&
  grep -q 'rs-c-946 RS-REPORT OK REBORN c-946@box1 #1 cause=rebirth handoff=.* (journaled [0-9]*s)$' "$D/rotate.log" &&
  pass "15. relay back: the resend loop delivers it once (RS-REPORT OK), the queue empty" || fail "15. resend: $(cat "$T/sent" 2>&1) $(grep RS-REPORT "$D/rotate.log") $(ls -A "$Q")"
world; lane c-947 %47 -; lane c-948 %48 -; reborn c-948; touch "$T/relay.down"
rc="$(go ID=c-947 CAUSE=S3 DRY_RUN=0 ARS_REPORT_RETRY=0)"
[[ "$rc" == 0 ]] && grep -q 'rs-c-947 RS-REPORT QUEUED the blocker was not delivered' "$D/rotate.log" && [[ -n "$(ls "$Q")" ]] ||
  fail "15. blocker queued rc=$rc: $(grep RS-REPORT "$D/rotate.log")"
rm -f "$T/relay.down"
rc="$(go ID=c-948 CAUSE=rebirth DRY_RUN=0 ARS_REPORT_RETRY=0 LEASE_NOW=$((T0 + 60)))"
[[ "$rc" == 0 && -z "$(ls -A "$Q")" ]] && [[ "$(grep -oE -- '--kind [a-z]*( --ask [a-z]*)? --task [a-z]*-c-94[78]' "$T/sent" | tr '\n' ' ')" == "--kind note --ask blocker --task wd-c-947 --kind note --task restart-c-948 " ]] &&
  grep -q 'rs-c-947 RS-REPORT OK blocker on task wd-c-947-[0-9TZ]* to the peers (journaled 60s)$' "$D/rotate.log" &&
  pass "15. a journaled crash blocker is sent by the next restart's report, oldest first" || fail "15. next report rc=$rc: $(cat "$T/sent" 2>&1) $(grep RS-REPORT "$D/rotate.log")"
world; lane c-949 %49 -; reborn c-949; touch "$T/relay.down"
rc="$(go ID=c-949 CAUSE=rebirth DRY_RUN=0 ARS_REPORT_QUEUE=0)"
[[ "$rc" == 0 && ! -e "$Q" ]] && grep -q 'rs-c-949 RS-REPORT FAIL the REBORN line was not delivered' "$D/rotate.log" &&
  pass "15. control: ARS_REPORT_QUEUE=0 (the old code) -> RS-REPORT FAIL as in the drill log, nothing kept" || fail "15. control rc=$rc: $(grep RS-REPORT "$D/rotate.log") $(ls -A "$Q" 2>&1)"

# --- 16. an m- (mistral / vibe) lane: S1 on its open plan ------------------------------------
# c-001@sat 2026-10-09 (n=2): m-617 / m-618 idle mid-plan after a Stop, inbox
# empty; `ID=m-618 CAUSE=S1 do_spl_agent_restart` was "FATAL ID must be an
# agent id". The m- id passes the gate, the S1 re-run hits on the plan, the
# old Vibe CLI pid is stopped first and a mistral session spawns in the same
# worktree. Controls: the plan complete -> no S1 hit (exit 3); an id of no
# agent kind (x-) -> FATAL
VFX="$PROJ_ROOT/src/bash/tests/fixtures/wd-situations"
vlane() {  # vlane <id> <pane> <pid> <pane fixture>: an m- lane whose harness is "Vibe CLI", idle after a Stop
  lane "$1" "$2" "$3" mistral
  sed -i "s/^$3 1 \([0-9]*\) mistral\$/$3 1 \1 Vibe CLI/" "$T/ps"; echo "Vibe CLI" > "$T/proc/$3/comm"
  cp "$4" "$T/tmux/screen.$2"
  hb "$1" idle 600 "| .harness = \"vibe\" | .pid = $3"
}
world; vlane m-950 %50 4950 "$VFX/vibe-idle-plan.pane"
rc="$(go ID=m-950 CAUSE=S1 DRY_RUN=0)"
[[ "$rc" == 0 ]] && ! alive 4950 && alive 3950 && [[ "$(head -2 "$T/order.log" | tr '\n' ' ')" == "kill 4950 spawn m-950 " ]] &&
  grep -q "^spawn mistral m-950 wd=$T/wt-m-950 SPAWN_REUSE_ID=1 " "$T/spawn.log" &&
  grep -q 'rs-m-950 RS-GATE OK m-950 (mistral) cause=S1 S1 age=600 plan .* 1/7 ' "$D/rotate.log" &&
  pass "16. an m- lane idle on its open plan: S1 restarts it (old pid first, a mistral spawn, same worktree)" ||
  fail "16. m- S1 rc=$rc: $(cat "$T/order.log" "$T/spawn.log" 2>/dev/null) $(grep RS-GATE "$D/rotate.log" 2>/dev/null) $(tail -3 "$T/o")"
world; vlane m-951 %51 4951 "$VFX/vibe-idle-done.pane"
rc="$(go ID=m-951 CAUSE=S1 DRY_RUN=0)"
[[ "$rc" == 3 ]] && alive 4951 && [[ ! -s "$T/spawn.log" ]] && grep -q 'REFUSED m-951: no S1 hit' "$T/o" &&
  pass "16. control: the same lane with its list complete: no S1 hit, exit 3, nothing spawned" || fail "16. done control rc=$rc: $(tail -3 "$T/o")"
world
rc="$(go ID=x-952 CAUSE=S1 DRY_RUN=0)"
[[ "$rc" == 1 ]] && grep -q "FATAL ID must be an agent id (c-NNN), got: 'x-952'" "$T/o" &&
  pass "16. control: an id of no agent kind (x-952) is FATAL" || fail "16. x- control rc=$rc: $(tail -2 "$T/o")"

# --- 17. a lane restored in flight continues its brief ---------------------------------------
seed17() { cat "$S/$1/handoff/"*-rs-"$1".seed.md 2>/dev/null; }
msg17() {  # msg17 <id> <dir> <kind> <age s>: one spool message of that kind, <age> seconds old
  local f
  f="$S/$1/$2/$(date -u +%Y%m%dT%H%M%SZ)-$3-$RANDOM.json"
  mkdir -p "$S/$1/$2"
  jq -n --arg k "$3" '{v: 1, ts: "2027-01-15T07:00:00Z", from: "c-970", to: "c-002", kind: $k, task_id: "dispatch-3192c200", body: "the \($k) text"}' > "$f"
  touch -d "@$(( $(date +%s) - $4 ))" "$f"
}
world; lane c-970 %70 -; reborn c-970
{ for n in 4 3 2 1; do
    printf '# Brief: you are c-970@box1, restarted by the watchdog (2027011%sT0600Z-rs-c-970)\n\n1. Section A is your brief: continue it.\n\n## A. Your brief (%s)\n\n' "$n" "$S/c-970/lifetime/brief.md"
  done
  printf 'Read your full task brief at /briefs/T970.md and implement it.\n\n## B. The handoff\n\n# handoff c-970\n'
} > "$S/c-970/lifetime/brief.md"
rc="$(go ID=c-970 CAUSE=rebirth DRY_RUN=0)"
sd="$(seed17 c-970)"
bad=""
[[ "$rc" == 0 ]] || bad+=" rc=$rc"
grep -q '^4\. Then CONTINUE the brief now' <<<"$sd" || bad+=" no-continue"
grep -q 'Do not stop at an empty prompt after reading the handoff' <<<"$sd" || bad+=" no-do-not-stop"
[[ "$(grep -c '^# Brief: you are c-970@' <<<"$sd")" == 1 ]] || bad+=" nested-seeds=$(grep -c '^# Brief: you are c-970@' <<<"$sd")"
grep -q 'brief at /briefs/T970.md' <<<"$sd" || bad+=" no-brief-path"
[[ "$(head -1 "$S/c-970/lifetime/brief.md")" == "Read your full task brief at /briefs/T970.md and implement it." ]] || bad+=" brief.md=$(head -1 "$S/c-970/lifetime/brief.md")"
[[ -z "$bad" ]] && pass "17. a lane in flight: its seed says CONTINUE the brief; a brief nested 4 seeds deep is cut back to the real one" ||
  fail "17. in flight:$bad -- $(head -c 1500 <<<"$sd")"
world; lane c-971 %71 -; reborn c-971; msg17 c-971 archive task 600; msg17 c-971 outbox blocker 300
rc="$(go ID=c-971 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-971)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then WAIT: your brief is blocked' <<<"$sd" && grep -q 'the blocker text' <<<"$sd" && ! grep -q 'CONTINUE' <<<"$sd" &&
  pass "17. control: an unanswered blocker -> the seed says WAIT, not CONTINUE" || fail "17. blocked rc=$rc: $(grep -A3 '^4\.' <<<"$sd")"
world; lane c-972 %72 -; reborn c-972; msg17 c-972 outbox result 300
rc="$(go ID=c-972 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-972)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then FINISH: your brief is done' <<<"$sd" && ! grep -q 'CONTINUE' <<<"$sd" &&
  pass "17. control: a final result sent -> the seed says FINISH, not CONTINUE" || fail "17. done rc=$rc: $(grep -A3 '^4\.' <<<"$sd")"
world; lane c-973 %73 -; reborn c-973; msg17 c-973 outbox blocker 600; msg17 c-973 archive note 300
rc="$(go ID=c-973 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-973)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then CONTINUE the brief now' <<<"$sd" &&
  pass "17. control: a blocker answered since -> CONTINUE again" || fail "17. answered rc=$rc: $(grep -A3 '^4\.' <<<"$sd")"

world; lane c-974 %74 -; reborn c-974; msg17 c-974 outbox result 300; msg17 c-974 archive reject 100
rc="$(go ID=c-974 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-974)"
[[ "$rc" == 0 ]] && ! grep -q 'FINISH' <<<"$sd" && grep -q '^4\. Then ACT on the newer message' <<<"$sd" &&
  grep -q '<- c-970 \[dispatch-319\] the reject text' <<<"$sd" &&
  pass "17. a message newer than the result (m-682) -> the seed says ACT on it, names it, no FINISH" ||
  fail "17. reopened rc=$rc: $(grep -A3 '^4\.' <<<"$sd")"
world; lane c-975 %75 -; reborn c-975; msg17 c-975 outbox result 300
jq -n '{v: 1, ts: "2027-01-15T07:00:00Z", from: "c-975", to: "c-975", kind: "result", task_id: "restart-x", body: "ACK"}' > "$S/c-975/inbox/ack.json"
touch -d "@$(( $(date +%s) - 100 ))" "$S/c-975/inbox/ack.json"
rc="$(go ID=c-975 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-975)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then FINISH: your brief is done' <<<"$sd" &&
  pass "17. control: only a restart ACK newer than the result -> still FINISH" || fail "17. ack rc=$rc: $(grep -A3 '^4\.' <<<"$sd")"

# --- 18. a standing seat is told to STAND BY, not FINISH ------------------------------------
brief18() { mkdir -p "$S/$1/lifetime"; printf '%b\n' "$2" > "$S/$1/lifetime/brief.md"; }
step18() { grep -A3 '^4\.' <<<"$1"; }
seat18() {  # seat18 <id> <pane> <label> <brief text> <quoted line>: a seat with a result -> STAND BY
  local sd
  world; lane "$1" "$2" -; reborn "$1"; brief18 "$1" "$4"; msg17 "$1" outbox result 300
  rc="$(go ID="$1" CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 "$1")"
  [[ "$rc" == 0 ]] && grep -q '^4\. Then STAND BY: you are a standing seat' <<<"$sd" && grep -qF "$5" <<<"$sd" &&
    grep -q 'Your last result does not end your role' <<<"$sd" && grep -q 'unless the dispatch lease holder ends the round' <<<"$sd" &&
    ! grep -q 'FINISH' <<<"$sd" && pass "18. $3 -> STAND BY, quotes the seat line, no FINISH" || fail "18. $3 rc=$rc: $(step18 "$sd")"
}
seat18 c-980 %80 'a "## Seat rule" heading (a-591)' \
  '# Brief: perf round 6 R7 reviewer\n\n## Seat rule\n\nStay up, a verdict is never ACCEPTED.\n\n## Do\n\nReview.' 'Stay up, a verdict is never ACCEPTED.'
seat18 c-981 %81 '"You are a STANDING seat:" (round 11 reviewers)' \
  '# Lane brief: round 11 R7 REVIEWER SEAT\n\n- You are a STANDING seat: after a result, stay up for the next request.' 'You are a STANDING seat: after a result'
seat18 c-982 %82 '"- STANDING seat:" (round 12 reviewer)' \
  '# Brief: round 12 agy REVIEWER seat\n\n- STANDING seat: per-row verdicts to you read GOOD.' 'STANDING seat: per-row verdicts to you read GOOD.'
seat18 c-983 %83 '"stay up as an R7 row reviewer" (panel seats)' \
  '# Brief: panel seat\n\n7. STAY UP. Sign v1.0. Then stay up as an R7 row reviewer (rows of the other vendors) until ACCEPTED.' 'stay up as an R7 row reviewer (rows of the other vendors)'
SEAT18='# Brief: R7 reviewer\n\n## Seat rule\n\nStay up, a verdict is never ACCEPTED.'
world; lane c-984 %84 -; reborn c-984; brief18 c-984 "$SEAT18"; msg17 c-984 archive task 600; msg17 c-984 outbox blocker 300
rc="$(go ID=c-984 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-984)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then WAIT: your brief is blocked' <<<"$sd" && ! grep -q 'STAND BY' <<<"$sd" &&
  pass "18. control: a standing seat with an unanswered blocker -> WAIT, as before" || fail "18. seat blocked rc=$rc: $(step18 "$sd")"
world; lane c-985 %85 -; reborn c-985; brief18 c-985 "$SEAT18"; msg17 c-985 outbox result 300; msg17 c-985 archive task 100
rc="$(go ID=c-985 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-985)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then ACT on the newer message' <<<"$sd" && ! grep -q 'STAND BY' <<<"$sd" &&
  pass "18. control: a standing seat with a message newer than its result -> ACT, as before" || fail "18. seat reopened rc=$rc: $(step18 "$sd")"
world; lane c-986 %86 -; reborn c-986; brief18 c-986 "$SEAT18"
rc="$(go ID=c-986 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-986)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then CONTINUE the brief now' <<<"$sd" && ! grep -q 'STAND BY' <<<"$sd" &&
  pass "18. control: a standing seat in flight -> CONTINUE, as before" || fail "18. seat in flight rc=$rc: $(step18 "$sd")"
world; lane c-987 %87 -; reborn c-987; msg17 c-987 outbox result 300
brief18 c-987 '# Lane brief: reliability row 01\n\n## How (seat rule: you have no prd t1 desk seat)\n\n- R7 review: the round'"'"'s standing reviewer c-285@sat reviews non-claude rows; the standing seat that replaced it.'
rc="$(go ID=c-987 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-987)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then FINISH: your brief is done' <<<"$sd" && ! grep -q 'STAND BY' <<<"$sd" &&
  pass "18. control: a row brief naming another lane's standing reviewer, a '## How (seat rule: ...)' heading -> FINISH" ||
  fail "18. plain done rc=$rc: $(step18 "$sd")"

# --- 19. S3 left behind: the ended session's jobs still carry the id ------------------------
left19() {  # left19 <id> <pane> [ended]: a bash pane, two node jobs (ppid 1) carrying the id
  local id="$1" pane="$2" n="${1##*-}" pid
  world; lane "$id" "$pane" -
  for pid in "79$n" "89$n"; do
    echo "$pid 1 20000 node" >> "$T/ps"; mkdir -p "$T/proc/$pid"; echo node > "$T/proc/$pid/comm"
    printf 'SPOOL_AGENT_ID=%s\0' "$id" > "$T/proc/$pid/environ"; printf 'Uid:\t%s\t%s\n' "$EUID" "$EUID" > "$T/proc/$pid/status"
  done
  if [[ -n "${3:-}" ]]; then
    printf '%s\n' '════' " Restored claude session '$id' ended. Pane kept open so the" ' window stays visible.' '════' 'bash-5.2$' > "$T/tmux/screen.$pane"
  else printf 'bash-5.2$\n' > "$T/tmux/screen.$pane"; fi
}
left19 c-960 %60 ended
rc="$(go ID=c-960 CAUSE=S3 DRY_RUN=0)"
bad=""
[[ "$rc" == 0 ]] || bad+=" rc=$rc"
grep -q '^spawn claude c-960 ' "$T/spawn.log" 2>/dev/null || bad+=" no-spawn"
alive 79960 && alive 89960 || bad+=" a-job-was-killed"
[[ ! -s "$T/kill.log" ]] || bad+=" kill:$(cat "$T/kill.log")"
grep -q 'duplicate' "$T/o" "$D/rotate.log" 2>/dev/null && bad+=" duplicate"
[[ -z "$bad" ]] && pass "19. S3 left behind: restarted, its two node jobs kept, no duplicate refusal" || fail "19. left behind:$bad $(tail -3 "$T/o")"
left19 c-961 %61
rc="$(go ID=c-961 CAUSE=S3 DRY_RUN=0)"
[[ "$rc" == 4 ]] && grep -q 'duplicate: 2 live processes carry c-961' "$T/o" "$D/rotate.log" 2>/dev/null && [[ ! -s "$T/spawn.log" ]] &&
  pass "19. red control: the same jobs with no ended screen -> exit 4 duplicate, nothing spawned" || fail "19. red control rc=$rc: $(tail -3 "$T/o")"

# --- 21. S3 left behind: a stale window, the live harness in another pane --------------------
ended21() { printf '%s\n' '════' " Restored grok session '$1' ended. Pane kept open so the" ' window stays visible.' '════' 'bash-5.2$' > "$T/tmux/screen.$2"; }
world; lane g-970 %70 - grok; win g-970 %71 79970 grok; ended21 g-970 %70
rc="$(go ID=g-970 CAUSE=S3 DRY_RUN=0)"
bad=""
[[ "$rc" == 3 ]] || bad+=" rc=$rc"
[[ ! -s "$T/spawn.log" ]] || bad+=" spawned:$(cat "$T/spawn.log")"
alive 79970 || bad+=" the-live-grok-was-killed"
grep -q 'no S3 hit' "$T/o" "$D/rotate.log" 2>/dev/null || bad+=" no-refusal"
[[ -z "$bad" ]] && pass "21. S3 (SPL-4248): stale ended pane %70, live grok in %71 -> exit 3 no S3 hit, nothing spawned, the grok kept" ||
  fail "21. two panes:$bad $(tail -3 "$T/o")"
world; lane g-971 %72 - grok; ended21 g-971 %72
rc="$(go ID=g-971 CAUSE=S3 DRY_RUN=0)"
[[ "$rc" == 0 ]] && grep -q '^spawn grok g-971 ' "$T/spawn.log" 2>/dev/null &&
  pass "21. control: the same ended pane and no live harness anywhere -> restarted" || fail "21. control rc=$rc: $(tail -3 "$T/o")"

# --- 20. the vendor at its usage limit: no restart -------------------------------------------
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/claude"; chmod +x "$T/bin/claude"
verdict() {  # verdict <id> <age s> <S2 line|clean>: a watchdog verdict of <id>, <age> s old (real clock)
  local f="$D/wd/ctx.1/$1/out.s2"
  mkdir -p "${f%/*}"
  if [[ "$3" == clean ]]; then echo "MISS S2" > "$f"; else echo "HIT $3" > "$f"; fi
  touch -d "@$(( $(date +%s) - $2 ))" "$f"
}
limit20() {  # limit20 <id> <pane> [comm] [screen]: a lane at rebirth whose new session would open on the limit dialog
  local n="${1##*-}"
  world; rm -f "$T/run.log"; lane "$1" "$2" - "${3:-claude}"; reborn "$1"
  printf "%s\n" "${4:-  Claude usage limit reached · resets 3am (UTC)}" "  ❯ 1. Stop and wait for limit to reset" > "$T/tmux/screen.%3$n"
}
limit20 c-962 %62; verdict c-002 600 'S2 kind=limit usage limit reached'
rc="$(go ID=c-962 CAUSE=rebirth DRY_RUN=0 ROTATE_CLAUDE_BIN="$T/bin/claude")"
bad=""
[[ "$rc" == 4 ]] || bad+=" rc=$rc"
grep -q 'RS-GATE SKIP vendor limit: claude cannot act (c-002 S2 kind=limit 10m ago: usage limit reached)' "$D/rotate.log" 2>/dev/null || bad+=" no-skip-line"
[[ ! -s "$T/spawn.log" ]] || bad+=" spawned"
grep -q 'RS-SPAWN' "$D/rotate.log" 2>/dev/null && bad+=" rs-spawn"
grep -q '^do_spl_ask_put\|^do_spl_fleet_notice' "$T/run.log" 2>/dev/null && bad+=" alert"
[[ ! -s "$S/c-962/lifetime/restarts" ]] || bad+=" counted"
[[ -e "$S/c-962/lifetime/rebirth" ]] || bad+=" marker-consumed"
grep -q ERRTRAP "$T/o" && bad+=" errtrap"
[[ -z "$bad" ]] && pass "20. a fresh claude limit verdict: RS-GATE SKIP vendor limit, exit 4, nothing spawned, counted or alerted" ||
  fail "20. claude limit:$bad -- $(tail -3 "$T/o") $(grep -a c-962 "$D/rotate.log" 2>/dev/null | cut -d' ' -f3- | tr '\n' ';')"
limit20 g-963 %63 grok "  You hit your weekly limit"; verdict g-004 3600 'S2 kind=limit You hit your weekly limit'
rc="$(go ID=g-963 CAUSE=rebirth DRY_RUN=0 ROTATE_CLAUDE_BIN="$T/bin/claude")"
[[ "$rc" == 4 && ! -s "$T/spawn.log" ]] && grep -q 'RS-GATE SKIP vendor limit: grok cannot act (g-004 S2 kind=limit 60m ago' "$D/rotate.log" 2>/dev/null &&
  pass "20. a grok lane on grok's weekly limit: RS-GATE SKIP vendor limit, nothing spawned" ||
  fail "20. grok limit rc=$rc $(tail -3 "$T/o") $(grep -a g-963 "$D/rotate.log" 2>/dev/null | cut -d' ' -f3- | tr '\n' ';')"
limit20 c-964 %64; rm -f "$T/tmux/screen.%3964"; verdict c-002 600 'S2 kind=limit usage limit reached'; verdict c-003 60 clean
rc="$(go ID=c-964 CAUSE=rebirth DRY_RUN=0 ROTATE_CLAUDE_BIN="$T/bin/claude")"
[[ "$rc" == 0 ]] && grep -q '^spawn claude c-964 ' "$T/spawn.log" && ! grep -q 'RS-GATE SKIP' "$D/rotate.log" &&
  pass "20. control: a newer clean verdict of another claude seat -> restarted to DONE OK" || fail "20. clean control rc=$rc $(tail -3 "$T/o")"
limit20 c-965 %65; rm -f "$T/tmux/screen.%3965"; verdict c-002 30000 'S2 kind=limit usage limit reached'
rc="$(go ID=c-965 CAUSE=rebirth DRY_RUN=0 ROTATE_CLAUDE_BIN="$T/bin/claude")"
[[ "$rc" == 0 ]] && grep -q '^spawn claude c-965 ' "$T/spawn.log" && ! grep -q 'RS-GATE SKIP' "$D/rotate.log" &&
  pass "20. control: a limit verdict past ROTATE_CLAUDE_LIMIT_FRESH -> restarted to DONE OK" || fail "20. stale control rc=$rc $(tail -3 "$T/o")"

limit20 c-966 %66; verdict c-966 600 'S2 kind=limit usage limit reached'
mkdir -p "$D/wd/ctx.1/c-003"; : > "$D/wd/ctx.1/c-003/out.s2"
rc="$(go ID=c-966 CAUSE=rebirth DRY_RUN=0 ROTATE_CLAUDE_BIN="$T/bin/claude")"
[[ "$rc" == 4 && ! -s "$T/spawn.log" ]] && grep -q 'RS-GATE SKIP vendor limit: claude cannot act (c-966 S2 kind=limit 10m ago: usage limit reached)' "$D/rotate.log" 2>/dev/null &&
  pass "20. SPL-3276: the seat's own limit verdict refuses, another seat's newer 0-byte out.s2 does not open the gate" ||
  fail "20. own limit rc=$rc $(tail -3 "$T/o") $(grep -a c-966 "$D/rotate.log" 2>/dev/null | cut -d' ' -f3- | tr '\n' ';')"
# SPL-5617 (sat 2026-11-14, n=9): a dead seat runs S3 alone, so its newest
# out.s2 is the limit verdict from before it died; the box's login probe ok
# since that verdict opens the gate. Control: the probe limited still refuses.
# Red control (origin/master): refused with the probe ok too
for v in limited ok; do
  limit20 c-967 %67; rm -f "$T/tmux/screen.%3967"; verdict c-967 600 'S2 kind=limit usage limit reached'
  mkdir -p "$T/lc"; echo "$(( $(date +%s) - 60 )) $v probe" > "$T/lc/probe"
  rc="$(go ID=c-967 CAUSE=rebirth DRY_RUN=0 ROTATE_CLAUDE_BIN="$T/bin/claude")"
  if [[ "$v" == limited ]]; then
    [[ "$rc" == 4 && ! -s "$T/spawn.log" ]] && grep -q 'RS-GATE SKIP vendor limit: claude cannot act (c-967 S2 kind=limit 10m ago' "$D/rotate.log" 2>/dev/null &&
      pass "20. SPL-5617 control: the seat's own limit verdict, the box's probe limited: still refused" || fail "20. probe limited rc=$rc $(tail -3 "$T/o")"
  else
    [[ "$rc" == 0 ]] && grep -q '^spawn claude c-967 ' "$T/spawn.log" && ! grep -q 'RS-GATE SKIP' "$D/rotate.log" &&
      pass "20. SPL-5617: the box's login probe ok since the seat's own limit verdict -> restarted to DONE OK" || fail "20. probe ok rc=$rc $(tail -3 "$T/o")"
  fi
  rm -f "$T/lc/probe"
done
# SPL-5926 (one box 2026-11-18 18:00Z, n=1: a-919 on its agy quota, the GC
# restarted it onto the same banner): agy's "Individual quota reached ...
# Resets in 150h" in the watchdog's pane capture refuses, read by the placer's
# own spl_spawn_place_agy_out. Control: the same agy lane, no banner ->
# restarted. Red control (839d2dcbb): RS-GATE OK, spawned
for v in banner none; do
  world; rm -f "$T/run.log"; lane a-968 %68 - agy
  mkdir -p "$D/wd/ctx.1/a-968"
  if [[ "$v" == banner ]]; then
    printf '⚠ Individual quota reached. Please upgrade your subscription to increase your limits. Resets in 150h.\n' > "$D/wd/ctx.1/a-968/pane"
  else
    printf '> working on the brief\n' > "$D/wd/ctx.1/a-968/pane"
  fi
  rc="$(go ID=a-968 CAUSE=gc DRY_RUN=0)"
  if [[ "$v" == banner ]]; then
    [[ "$rc" == 4 && ! -s "$T/spawn.log" ]] && grep -q 'RS-GATE SKIP vendor limit: agy cannot act (agy is out of quota until .*a-968 banner, Resets in 150h' "$D/rotate.log" 2>/dev/null &&
      pass "20. SPL-5926: an agy lane on its quota banner (Resets in 150h): RS-GATE SKIP vendor limit, exit 4, nothing spawned" ||
      fail "20. agy quota rc=$rc $(tail -3 "$T/o") $(grep -a a-968 "$D/rotate.log" 2>/dev/null | cut -d' ' -f3- | tr '\n' ';')"
  else
    [[ "$rc" == 0 ]] && grep -q '^spawn agy a-968 ' "$T/spawn.log" && ! grep -q 'RS-GATE SKIP' "$D/rotate.log" &&
      pass "20. SPL-5926 control: the same agy lane, no quota banner -> restarted" || fail "20. agy no banner rc=$rc $(tail -3 "$T/o")"
  fi
done

# --- 22. a restart the box caused is not counted (SPL-4359) -----------------------------------
# one box 2026-10-30 (n=2 seats): a DNS outage fenced the box, the fence TERMed 16
# lanes, UNFENCED wrote fence.restart.<id>, the S3 restarts followed; c-423 at
# session.json restarts 12 was held at task_restart_max. Red on origin/master:
# 22a is held (task cap), 22d holds the 4th (3 box events counted)
sj22() { jq -n --arg id "$1" --argjson r "$2" '{v: 1, id: $id, n: $r, rebirths: 0, restarts: $r, spawned: "20270115T0600Z"}' > "$S/$1/lifetime/session.json"; }
world; lane c-972 %73 -; sj22 c-972 12; mkdir -p "$D/wd"; echo "$((T0 - 2000)) $((T0 - 60))" > "$D/wd/fence.restart.c-972"
rc="$(go ID=c-972 CAUSE=S3 DRY_RUN=0 WD_EVIDENCE=dead)"
bad=""
[[ "$rc" == 0 ]] || bad+=" rc=$rc"
grep -q '^spawn claude c-972 ' "$T/spawn.log" 2>/dev/null || bad+=" not-spawned"
[[ ! -e "$S/c-972/lifetime/heldout" ]] || bad+=" heldout:$(cat "$S/c-972/lifetime/heldout")"
[[ "$(jq -r '"\(.n) \(.restarts)"' "$S/c-972/lifetime/session.json")" == "13 12" ]] || bad+=" session.json=$(cat "$S/c-972/lifetime/session.json")"
[[ "$(cat "$S/c-972/lifetime/restarts")" == "$T0 S3 box-event" ]] || bad+=" restarts=$(cat "$S/c-972/lifetime/restarts")"
[[ ! -e "$D/wd/fence.restart.c-972" ]] || bad+=" marker-kept"
grep -q "RS-GATE OK .*box event (fenced $(iso $((T0 - 2000))) to $(iso $((T0 - 60)))): not counted" "$D/rotate.log" || bad+=" no-gate-line"
[[ -z "$bad" ]] && pass "22. a lane at task_restart_max (12), fence + unfence: restarted, not held, restarts stay 12, the marker consumed" ||
  fail "22. fence restart:$bad -- $(tail -3 "$T/o")"
crash c-972; win c-972 %3972 -
rc="$(go ID=c-972 CAUSE=S3 DRY_RUN=0 WD_EVIDENCE=dead LEASE_NOW=$((T0 + 600)))"
[[ "$rc" == 4 && -s "$S/c-972/lifetime/heldout" ]] && grep -q 'task cap task_restart_max reached (12)' "$S/c-972/lifetime/heldout" &&
  pass "22. control: the next S3 with no fence between is held at the task cap" || fail "22. after the marker rc=$rc: $(tail -3 "$T/o")"
world; lane c-973 %74 -; sj22 c-973 12
rc="$(go ID=c-973 CAUSE=S3 DRY_RUN=0 WD_EVIDENCE=dead)"
[[ "$rc" == 4 && ! -s "$T/spawn.log" ]] && grep -q 'task cap task_restart_max reached (12)' "$S/c-973/lifetime/heldout" 2>/dev/null &&
  pass "22. control: 12 plain S3 restarts, no fence: held at the task cap, nothing spawned" || fail "22. plain S3 rc=$rc: $(tail -3 "$T/o")"
world; lane c-974 %75 -; sj22 c-974 12; mkdir -p "$D/wd"; echo "$((T0 - 9000)) $((T0 - 3700))" > "$D/wd/fence.restart.c-974"
rc="$(go ID=c-974 CAUSE=S3 DRY_RUN=0 WD_EVIDENCE=dead)"
[[ "$rc" == 4 && ! -s "$T/spawn.log" ]] && pass "22. control: a marker older than WD_FENCE_RESTART_TTL counts again (held)" || fail "22. stale marker rc=$rc: $(tail -3 "$T/o")"
world; lane c-975 %76 -; sj22 c-975 12
rc="$(go ID=c-975 CAUSE=reboot DRY_RUN=0)"
[[ "$rc" == 0 && "$(jq -r .restarts "$S/c-975/lifetime/session.json")" == 12 ]] && grep -q '^spawn claude c-975 ' "$T/spawn.log" &&
  pass "22. cause reboot at task_restart_max: restarted, not counted" || fail "22. reboot rc=$rc: $(tail -3 "$T/o")"
world; lane c-976 %77 -; printf '%s S3 box-event\n' $((T0 - 1800)) $((T0 - 1200)) $((T0 - 600)) > "$S/c-976/lifetime/restarts"
rc="$(go ID=c-976 CAUSE=S3 DRY_RUN=0 WD_EVIDENCE=dead)"
[[ "$rc" == 0 && "$(grep -c . "$S/c-976/lifetime/restarts")" == 4 ]] &&
  pass "22. 3 box-event restarts in the hour do not count: the next S3 runs (hourly limit 3)" || fail "22. hourly rc=$rc: $(tail -3 "$T/o")"

# --- 23. a restored lane: the wrapper goes before the claude -------------------------------
# wrapped <pid> <id> <cmd>: <pid> runs under su (<pid>+1000) under <cmd> <id> (<pid>+2000)
pstat() { mkdir -p "$T/proc/$1"; echo "$2" > "$T/proc/$1/comm"; echo "$1 ($2) S $3 0 0" > "$T/proc/$1/stat"; printf '%b' "$4" > "$T/proc/$1/cmdline"; }
wrapped() {
  pstat $(( $1 + 2000 )) bash 1 "$3$2\0"
  pstat $(( $1 + 1000 )) su $(( $1 + 2000 )) 'su\0-\0'
  echo "$1 (claude) S $(( $1 + 1000 )) 0 0" > "$T/proc/$1/stat"
  echo "$(( $1 + 2000 )) $2 $(( $1 + 3000 ))" > "$T/wrapped.$1"
}
RW='bash\0/opt/x/spawn-agents/scripts/restore-claude.sh\0'
HB23='| .tool = "Bash" | .tool_since = .progress_ts'
world; lane c-977 %78 4977; hb c-977 in-tool 1000 "$HB23"; wrapped 4977 c-977 "$RW"
rc="$(go ID=c-977 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 && "$(head -3 "$T/order.log" | tr '\n' ' ')" == "kill 6977 kill 4977 spawn c-977 " && "$(nproc c-977)" == 1 ]] && ! grep -q resume "$T/order.log" &&
  pass "23. a restored lane: the wrapper by its own pid, then the claude, then the spawn; one session" || fail "23. fleet pane rc=$rc procs=$(nproc c-977): $(tr '\n' ' ' < "$T/order.log") $(tail -3 "$T/o")"
world; lane c-978 %79 4978; hb c-978 in-tool 1000 "$HB23"; wrapped 4978 c-978 "$RW"
awk -F'\t' '$1 != "%79"' "$T/tmux/panes" > "$T/tmux/p.new" && mv "$T/tmux/p.new" "$T/tmux/panes"
rc="$(go ID=c-978 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 && "$(nproc c-978)" == 1 ]] && grep -q 'kill -KILL 6978' "$T/kill.log" && ! grep -q resume "$T/order.log" &&
  pass "23. a window on a server the fleet does not see: the wrapper is stopped all the same" || fail "23. private server rc=$rc procs=$(nproc c-978): $(tr '\n' ' ' < "$T/order.log" 2>/dev/null) $(tail -3 "$T/o")"
world; lane c-979 %80 4979; hb c-979 in-tool 1000 "$HB23"; wrapped 4979 c-979 'bash\0/opt/x/other.sh\0'; rm -f "$T/wrapped.4979"
rc="$(go ID=c-979 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 ]] && ! grep -q ' 6979' "$T/kill.log" && alive 6979 &&
  pass "23. control: a parent that is no restore wrapper is not signalled" || fail "23. other parent rc=$rc: $(cat "$T/kill.log")"
world; lane c-980 %81 4980; hb c-980 in-tool 1000 "$HB23"; wrapped 4980 c-980 "$RW"
printf '#!/usr/bin/env bash\necho "kill $*" >> "$T/kill.log"\n' > "$T/bin/kill.stuck"; chmod +x "$T/bin/kill.stuck"
rc="$(go ID=c-980 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash" ROTATE_KILL="$T/bin/kill.stuck")"
[[ "$rc" != 0 && ! -s "$T/spawn.log" ]] && ! grep -q 'kill -TERM 4980' "$T/kill.log" && alive 4980 && grep -q 'RS-RETIRE FAIL .*restore wrapper' "$D/rotate.log" &&
  pass "23. control: a wrapper that survives SIGKILL stops the restart, the claude untouched, nothing spawned" || fail "23. stuck rc=$rc: $(cat "$T/kill.log") $(tail -3 "$T/o")"
world; lane c-004 %82 4004; hb c-004 in-tool 1000 "$HB23"; wrapped 4004 c-004 "$RW"
rc="$(go ID=c-004 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 && "$(grep -v '^ack' "$T/order.log" | sed -n 1,3p | tr '\n' ' ')" == "spawn c-004 kill 6004 kill 4004 " && "$(nproc c-004)" == 1 ]] && ! grep -q resume "$T/order.log" &&
  pass "23. a restored seat: after the ack the wrapper goes first, then the old claude; one session" || fail "23. seat rc=$rc procs=$(nproc c-004): $(tr '\n' ' ' < "$T/order.log") $(tail -3 "$T/o")"
world; lane c-981 %83 4981; hb c-981 in-tool 1000 "$HB23"; wrapped 4981 c-111 "$RW"; rm -f "$T/wrapped.4981"
rc="$(go ID=c-981 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash")"
[[ "$rc" == 0 ]] && ! grep -q ' 6981' "$T/kill.log" && alive 6981 &&
  pass "23. control: the restore wrapper of another id is not signalled" || fail "23. other id rc=$rc: $(cat "$T/kill.log")"
world; lane c-004 %84 4004; hb c-004 in-tool 1000 "$HB23"; wrapped 4004 c-004 "$RW"
rc="$(go ID=c-004 CAUSE=S4 DRY_RUN=0 WD_EVIDENCE="tool=Bash" ROTATE_KILL="$T/bin/kill.stuck")"
[[ "$rc" == 0 ]] && grep -q 'kill -KILL 6004' "$T/kill.log" && grep -q 'kill -TERM 4004' "$T/kill.log" && grep -q 'RS-RETIRE FAIL .*restore wrapper' "$D/rotate.log" &&
  pass "23. a seat whose wrapper survives SIGKILL: the acked restart still signals the old claude, and says so" || fail "23. seat stuck rc=$rc: $(cat "$T/kill.log") $(tail -3 "$T/o")"

# --- 24. a standing seat spawned as a lane id takes the seat slot (SPL-5326) ------------------
# slot24 ID: the slot of ID's RS-GATE OK line
slot24() { grep -o "Z-rs-$1 RS-GATE OK .*; slot [0-9]" "$D/rotate.log" | grep -o '[0-9]$'; }
world; lane c-955 %55 -; reborn c-955
printf '# Seat brief: acme #ops topic 0123abcd - answer the posts in this one topic (standing seat, claude, runs ON box1)\n\nWork.\n' > "$S/c-955/lifetime/brief.md"
rc="$(go ID=c-955 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 0 && "$(slot24 c-955)" == 0 && "$(rlog c-955 RS-WIP)" == 1 && "$(rlog c-955 RS-ACK)" == 0 ]] &&
  pass "24. a '# Seat brief:' lane id restarts in the seat slot 0, on the lane path (wip pushed, no ack)" ||
  fail "24. seat brief rc=$rc slot=$(slot24 c-955) wip=$(rlog c-955 RS-WIP) ack=$(rlog c-955 RS-ACK): $(tail -4 "$T/o")"
world; lane c-956 %56 -; reborn c-956; : > "$S/c-956/lifetime/standing"
rc="$(go ID=c-956 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 0 && "$(slot24 c-956)" == 0 ]] &&
  pass "24. lifetime/standing: the seat slot 0" || fail "24. standing rc=$rc slot=$(slot24 c-956): $(tail -4 "$T/o")"
world; lane c-957 %57 -; reborn c-957
printf '# Lane brief: bug - a standing seat is fenced as a lane\n\nWork.\n' > "$S/c-957/lifetime/brief.md"
rc="$(go ID=c-957 CAUSE=rebirth DRY_RUN=0)"
[[ "$rc" == 0 && "$(slot24 c-957)" == 1 ]] &&
  pass "24. control: a '# Lane brief:' lane takes a lane slot (1)" || fail "24. lane brief rc=$rc slot=$(slot24 c-957): $(tail -4 "$T/o")"

# --- 25. a rotated standing seat: the lane-rotate ACK is not its result (SPL-5334) ----------
rot25() {  # rot25 <id> <age s>: the orch's rotation note, then the lane's own ACK (outbox + its inbox copy)
  local f d t="lane-rotate-20270115T0700Z-lane-$1"
  mkdir -p "$S/$1/archive"
  f="$S/$1/archive/rot-note-$RANDOM.json"
  jq -n --arg id "$1" '{v: 1, ts: "2027-01-15T07:00:00Z", from: "c-001", to: $id, kind: "note", task_id: "lane-rotate-\($id)", body: "rotation at 07:00Z UTC: push what is green"}' > "$f"
  touch -d "@$(( $(date +%s) - $2 - 50 ))" "$f"
  for d in outbox archive; do
    f="$S/$1/$d/ack-rotation-$RANDOM.json"
    jq -n --arg id "$1" --arg t "$t" '{v: 1, ts: "2027-01-15T07:01:00Z", from: $id, to: $id, kind: "result", task_id: $t, body: "ACK rotation \($t): took the role; reads the handoff and the inbox next."}' > "$f"
    touch -d "@$(( $(date +%s) - $2 ))" "$f"
  done
}
SEAT25='# Seat brief: workspace topic 0956269e - rebase its branch, then stay as the topic seat (standing seat, claude)\n\n- Stay idle between posts; the spool poke wakes you.'
world; lane c-958 %58 -; reborn c-958; brief18 c-958 "$SEAT25"; msg17 c-958 outbox result 600; rot25 c-958 200
rc="$(go ID=c-958 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-958)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then STAND BY: you are a standing seat ("Seat brief: workspace topic 0956269e' <<<"$sd" &&
  grep -q 'the result text' <<<"$sd" && ! grep -q 'FINISH' <<<"$sd" && ! grep -q 'ACK rotation' <<<"$sd" &&
  pass "25. a rotated '# Seat brief:' seat, its result before the lane-rotate ACK -> STAND BY, quotes the heading, no FINISH" ||
  fail "25. seat rc=$rc: $(step18 "$sd")"
world; lane c-959 %59 -; reborn c-959; msg17 c-959 outbox result 600; rot25 c-959 200
brief18 c-959 '# Lane brief: bug - a seed for a done lane\n\nWork.'
rc="$(go ID=c-959 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-959)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then FINISH: your brief is done' <<<"$sd" && grep -q 'the result text' <<<"$sd" && ! grep -q 'STAND BY' <<<"$sd" &&
  pass "25. control: a done '# Lane brief:' lane, rotated since -> still FINISH, on its own result" || fail "25. lane done rc=$rc: $(step18 "$sd")"
world; lane c-960 %60 -; reborn c-960; msg17 c-960 outbox note 600; rot25 c-960 200
brief18 c-960 '# Lane brief: bug - a lane in flight\n\nWork.'
rc="$(go ID=c-960 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-960)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then CONTINUE the brief now' <<<"$sd" && ! grep -q 'FINISH' <<<"$sd" &&
  pass "25. control: a rotated lane in flight (a note, then the ACK) -> CONTINUE, not FINISH" || fail "25. lane in flight rc=$rc: $(step18 "$sd")"
world; lane c-961 %61 -; reborn c-961; msg17 c-961 outbox blocker 600; rot25 c-961 200
brief18 c-961 '# Lane brief: bug - a blocked lane\n\nWork.'
rc="$(go ID=c-961 CAUSE=rebirth DRY_RUN=0)"; sd="$(seed17 c-961)"
[[ "$rc" == 0 ]] && grep -q '^4\. Then WAIT: your brief is blocked' <<<"$sd" && grep -q 'the blocker text' <<<"$sd" &&
  pass "25. a rotated lane with an unanswered blocker -> WAIT, the rotation answers nothing" || fail "25. lane blocked rc=$rc: $(step18 "$sd")"

# --- 26. the cost of this file (SPL-10288): processes counted, never seconds ----------------
# started.1: the rebirth of case 1; started: the ack wait of case 4 that runs out
nb="$(grep -c '^bash ' "$T/started.1")"; ny="$(grep -c '^yq ' "$T/started.1")"; nt="$(grep -cE '^(date|dirname|basename) ' "$T/started.1")"
ns="$(grep -cx 'sleep [1-9][0-9]*' "$T/started")"
(( nb > 0 && nb <= 25 && nt <= 8 && ny <= 1 )) && pass "26. one restart starts at most 25 bash, 8 date, dirname and basename, 1 yq" ||
  fail "26. one restart started $nb bash, $nt small tools, $ny yq: $(cut -d' ' -f1 "$T/started.1" | sort | uniq -c | tr '\n' ' ')"
(( ns == 0 )) && pass "26. an ack wait that runs out starts no real sleep of whole seconds" || fail "26. $ns real sleeps of whole seconds in one ack wait"

echo "agent-restart: $fails failure(s)"
exit $(( fails > 0 ))
