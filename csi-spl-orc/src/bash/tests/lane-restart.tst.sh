#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_restart (spec 063 R-L1 / R-L2, sections 6, 7.2, 7.3) in a
#          sandbox. Nothing real is touched: processes live in a fake /proc
#          (LEASE_PROC_ROOT), tmux is a stub keeping panes in a file, the lane's
#          worktree is a throwaway clone of a throwaway bare origin, and ./run,
#          spool-send, ps and the identity map are stubs. The action runs under
#          `set -E` + an ERR trap (./run clears its own), so a stray failing command fails the test.
#   1. dry run: PLAN lines + the distil printed (header with the brief, 1b
#      NOTES, 1c tried and failed = "none recorded", 2 git + spool state and
#      NO pane scrape, 4 outbox, 5 inbox, 8 session tail); nothing written,
#      no respawn
#   2. the gate: a tracked change, an unpushed commit, no process, no task,
#      a bad ID, a bad LANE_RESTART_REASON, a live claude in no tmux pane
#   3. happy: distil 0640 in <hold>/<task>/<ID>.md, respawn-pane -k in the SAME
#      pane as the agent user, never --resume, the seed names the distil, the
#      perm flags, the map adopts the new pid, HUMAN OK, one restart counted,
#      one event per step; 1c lists every tried / failed line; the raw pane
#      only in <ID>.pane.txt
#   4. R-L2: at lane_restarts_before_split it refuses (exit 3), notes the
#      orchestrator "split this task", no respawn
#   4b. spec 115 F2: the refusal closes the lane's try in the tries journal
#      with ONE `fail:F2` row, source lane-restart (task, kind, vendor, start
#      copied from its `run` row; none: the task, "-", claude); a dry run
#      writes none; control: a writer with the source field dropped is red
#   5. 7.3, seat_fail_action: compact (default) -> /compact typed into the old
#      pane + a note; no claude and no old process -> "respawn from the hold
#      dir" + a note; respawn -> the old process killed, respawned once more
#      (DONE) + a note; respawn failing twice -> a note
#   6. the human check: a claude of the box user -> HUMAN FAIL + a note; its
#      fail message prints send.log
#   6b. red control: a sender that drops the note fails case 6 with send.log shown
#   7. LIFECYCLE_EVENTS=0: no event call
#   8. SPL-3500 channel rules: a lane whose brief (lifetime/brief.md) names a
#      mapped channel: the dry run names the rules file and exports nothing;
#      DRY_RUN=0 exports it (non-empty) and the distil names it; a failed
#      export is RULES FAIL, no distil, no respawn; no Channel: line, no change
#   9. spec 184 row L5 (owner Q4 "rot"): the restart re-resolves the
#      model from the setting in force with the lane's task kind
#      (lifetime/category.json "tests", cnf by_kind.tests.claude opus,
#      default.claude sonnet): the launch carries --model 'opus' ONCE and
#      lifetime/model.txt reads opus; the shipped empty cnf adds nothing
#      (case 3). Spec 184 11.2 (SPL-7773), never the CLI default: 9b a model
#      the CLI's live list does not hold is refused (exit 17) before anything
#      is touched: the old claude runs on, no distil, no count, one line, one
#      journal line, one alert (a dry run: the line only); 9c a respawn that
#      starts no claude with the model: one refusal and one alert, then
#      seat_fail_action, whose own respawn carries the model too; 9d a listed
#      model, a full claude-* name and an unread list start as before.
#      Red control: drop the category.json read -> the launch carries
#      --model 'sonnet' and 9a fails.
#  10. SPL-7686: the seat's recorded extra flags (lifetime/launch/extra-flags,
#      the box user's) follow the perm flags; a planted (group-writable)
#      record fails the restart: SPAWN FAIL, no respawn.
#  11. spec 184 section 11 (SPL-10389): once the new claude is up, ONE
#      first-call watcher (a stub model-call-watch.sh) with seat, vendor,
#      model, pane and task, its output in lifetime/model-watch.log; also
#      once after seat_fail_action=respawn; none with no model, with
#      SPAWN_MODEL_WATCH=0, in a dry run or with no pane. A watcher an
#      earlier start left running is stopped before the new one starts.
#  12. SPL-10389: the real model-call-watch.sh finds the log of the session
#      the restart started (its first line is spl_lane_restart_seed's) and
#      stops it on another model; the last call of the session before the
#      restart, on another model, never stops the new one.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
S="$T/spool"; D="$S/dispatch"; H="$T/hold"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$S/c-900/inbox" "$S/c-900/outbox" "$S/c-900/archive"
TCK="$(getconf CLK_TCK)"; UP=100000
echo "$UP.00 0.00" >"$T/proc/uptime"
printf 'SPOOL_AGENT_USER=%s\n' "$(id -un)" >"$S/box.env"
printf 'LEASE_ORCH=c-001\n' >"$D/lease.conf"

# the lane's worktree: a clone of a bare origin, on its own branch, all pushed
git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/wt" 2>/dev/null
g() { git -C "$T/wt" -c user.name=t -c user.email=t@example.com "$@"; }
echo a >"$T/wt/a.txt"; g add a.txt; g commit -q -m "first"; g push -q origin HEAD:master; g checkout -q -b c-900-x
{ echo '{"type":"user","message":{"content":"As your VERY FIRST action, rename. Then read your full task brief at /var/tmp/ctx-063-05-lane-restart.md and implement it."}}'
  echo '{"type":"assistant","message":{"content":[{"type":"text","text":"Wrote the gate."}],"usage":{"input_tokens":10,"cache_read_input_tokens":401000,"cache_creation_input_tokens":2000}}}'
  echo '{"type":"user","message":{"content":"carry on"}}'; } >"$T/transcript.jsonl"

# --- stubs --------------------------------------------------------------------
cat >"$T/bin/proc" <<'EOF'
#!/usr/bin/env bash
d="$T/proc/$1"; mkdir -p "$d"; echo claude >"$d/comm"
printf 'SPOOL_AGENT_ID=%s\0' "${3:-c-900}" >"$d/environ"
echo "$1 (claude) S 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $(( (UP - $2) * TCK ))" >"$d/stat"
printf 'Uid:\t%s\t%s\n' "$(id -u)" "$(id -u)" >"$d/status"
EOF
# tmux: panes "<pane>\t<pid>"; capture -e draws the CLI input box (typed.<pane>)
cat >"$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; L="$T/tmux/log"
cmd="$1"; shift
tgt="" lit=0 esc=0 cwd="" args=()
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -c) cwd="$2"; shift 2 ;; -l) lit=1; shift ;; -a|-p|-J|-k) shift ;; -e) esc=1; shift ;; -F|-S) shift 2 ;; *) args+=("$1"); shift ;; esac; done
case "$cmd" in
  list-panes) awk -F'\t' '{print $2" "$1}' "$P" ;;
  capture-pane) grep -q "^$tgt	" "$P" || exit 1
    printf 'working on the gate\n❯ \n'
    if [ "$esc" = 1 ]; then
      printf '────────\n'
      if [ -s "$T/tmux/typed.$tgt" ]; then awk '{print "❯ " $0}' "$T/tmux/typed.$tgt"; else printf '❯\302\240\033[2mTry "x"\033[0m\n'; fi
      printf '────────\n'
    fi ;;
  respawn-pane) printf 'respawn %s -c %s\n' "$tgt" "$cwd" >>"$L"; printf '%s' "${args[0]}" >"$T/tmux/respawn.cmd"
    mode="$(cat "$T/respawn.mode" 2>/dev/null || echo ok)"
    [ "$mode" = refuse ] && exit 1
    [ "$mode" = refuse-once ] && { echo ok >"$T/respawn.mode"; exit 1; }
    [ "$mode" = nostart-once ] && { echo ok >"$T/respawn.mode"; mode=nostart; }
    date +%s >"$T/respawn.at"
    [ ! -e "$T/old.log" ] || sed "s/NOW/$(date -u +%FT%T.500Z)/" "$T/old.log" >"$T/home/.claude/projects/p/old.jsonl"
    old="$(awk -F'\t' -v p="$tgt" '$1 == p {print $2}' "$P")"; rm -rf "$T/proc/$old"
    if [ "$mode" = nostart ]; then printf '%s\t3001\n' "$tgt" >"$P"
    else "$T/bin/proc" 2001 0; printf '%s\t2001\n' "$tgt" >"$P"; fi ;;
  send-keys) k="${args[0]}"; echo "keys $tgt $k" >>"$L"
    if [ "$lit" = 1 ]; then printf '%s' "$k" >>"$T/tmux/typed.$tgt"
    elif [ "$k" = C-c ]; then : >"$T/tmux/typed.$tgt"
    elif [ "$k" = Enter ]; then echo "submit $tgt $(cat "$T/tmux/typed.$tgt" 2>/dev/null)" >>"$L"; : >"$T/tmux/typed.$tgt"; fi ;;
  *) echo "tmux stub: $cmd" >&2; exit 1 ;;
esac
EOF
cat >"$T/bin/run" <<'EOF'
#!/usr/bin/env bash
echo "$2 $LIFECYCLE_EVENT $LIFECYCLE_OUTCOME $LIFECYCLE_ROLE $LIFECYCLE_AGENT $LIFECYCLE_RID" >>"$T/run.log"
EOF
cat >"$T/bin/send" <<'EOF'
#!/usr/bin/env bash
from="" to="" kind="" task="" body=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2 ;; --to) to="$2"; shift 2 ;; --kind) kind="$2"; shift 2 ;;
  --task) task="$2"; shift 2 ;; --body) body="$2"; shift 2 ;; *) shift ;; esac; done
[ -e "$T/send.drop" ] && case "$body" in *"human's login"*) exit 0 ;; esac
echo "send $from -> $to $kind $task: $body" >>"$T/send.log"
EOF
cat >"$T/bin/kill" <<'EOF'
#!/usr/bin/env bash
echo "kill $*" >>"$T/kill.log"; rm -rf "$T/proc/$2"
EOF
cat >"$T/bin/ai" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$T/ai.log"
EOF
cat >"$T/bin/ps" <<'EOF'
#!/usr/bin/env bash
echo "ps $*" >>"$T/ps.log"
[ -f "$T/ps.stray" ] && printf ' 4242 /opt/human-bin/claude --resume x\n 4243 bash -c claude-launcher\n'
exit 0
EOF
printf '#!/usr/bin/env bash\ncat >>"$T/alert.log"\n' >"$T/bin/alert"
# the first-call watcher: every start is a line in watch.log; "old" plays the
# watcher of an earlier start, still polling
mkdir -p "$T/mw"
cat >"$T/mw/model-call-watch.sh" <<'EOF'
#!/usr/bin/env bash
echo "$* since=${MODEL_WATCH_SINCE:-}" >>"$T/watch.log"
[ "$3" = old ] || exit 0
trap 'kill "$c"; exit 0' TERM
sleep 60 & c=$!; wait
EOF
# the action under set -E and an ERR trap;
# do_spl_lifecycle_event is "present" (brief 03), its calls go to the run stub
# SPL-5154, as dispatch-rotate.tst.sh: the ERR trap records a stray failing
# command (one ERRTRAP line on stderr) and the run goes on; the action runs as
# a plain command, because in a `||` list bash suppresses ERR for the whole
# call. ROTATE_TEST_STRAY=<fn>: <fn> starts with a failing command (red control).
cat >"$T/bin/act" <<'EOF'
#!/usr/bin/env bash
set -E
trap '[[ $BASH_COMMAND == return* ]] || echo "ERRTRAP: $BASH_COMMAND (line $LINENO)" >&2' ERR
do_log() { echo "$*"; }
do_spl_lifecycle_event() { :; }
source "$PROJ_PATH/src/bash/run/spl-lane-restart.func.sh"
if [[ -n "${ROTATE_TEST_STRAY:-}" ]]; then
  eval "stray_$(declare -f "$ROTATE_TEST_STRAY")"
  eval "$ROTATE_TEST_STRAY() { command false; stray_$ROTATE_TEST_STRAY \"\$@\"; }"
fi
do_spl_lane_restart
EOF
chmod +x "$T/bin/"*

export T UP TCK PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" SPOOL_TEST=1 SPOOL_DESK_BOX=box-desk SPOOL_BOX_TAG=box SPOOL_BOX_USER=human-x \
  LEASE_PROC_ROOT="$T/proc" ROTATE_TMUX="$T/bin/tmux" ROTATE_RUN="$T/bin/run" ROTATE_SEND="$T/bin/send" ROTATE_AI="$T/bin/ai" ROTATE_KILL="$T/bin/kill" \
  ROTATE_HOLD_DIR="$H" ROTATE_TRANSCRIPT="$T/transcript.jsonl" ROTATE_WORKDIR="$T/wt" ROTATE_AS_AGENT_DIRECT=1 ROTATE_POLL=1 SPOOL_MODEL_ALERT_CMD="$T/bin/alert" \
  LANE_START_WAIT=3 LANE_PS="$T/bin/ps" CLAUDE_BIN=/agent/home/.local/bin/claude ID=c-900 MODEL_WATCH_CMD="$T/mw/model-call-watch.sh"
source "$TEST_DIR/wait-event.inc.sh"

world() {
  rm -rf "$T/proc/"[0-9]* "$T/tmux/"* "$T/"*.log "$S/c-900/NOTES.md" "$S/c-900/lifetime/model-watch.pid" "$T/watch.log" "$T/respawn.mode" "$T/ps.stray" "$T/send.drop" "$H" "$D/lane-restart.log"
  "$T/bin/proc" 1001 7200
  printf '%%2\t1001\n' >"$T/tmux/panes"
  echo '2026-10-03T03:00Z decided restart at 400k, not compact' >"$S/c-900/NOTES.md"
  echo '{"v":1,"msg_id":"m1","ts":"2026-10-03T03:00:00Z","from":"c-001","to":"c-900","kind":"task","task_id":"t1","body":"start the gate"}' >"$S/c-900/inbox/m1.json"
  echo '{"v":1,"msg_id":"m2","ts":"2026-10-03T03:01:00Z","from":"c-900","to":"c-001","kind":"note","task_id":"t1","body":"gate written"}' >"$S/c-900/outbox/m2.json"
}
act() { env "$@" "$T/bin/act"; }
DIST="$H/ctx-063-05-lane-restart/c-900.md"

# --- 1. dry run ---------------------------------------------------------------
world
act >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q ' GATE OK c-900 pid 1001, pane %2, .* clean, task ctx-063-05-lane-restart restart 1 of 2, ctx 403k' "$T/o" &&
  grep -q " DISTIL PLAN -> $DIST (0640)" "$T/o" && grep -q " SPAWN PLAN respawn-pane -k -t %2 as $(id -un), never --resume: Read $DIST, then continue the task" "$T/o" &&
  pass "1. dry run: GATE OK + one PLAN line per step" || fail "1. rc=$rc $(cat "$T/o")"
for want in '# c-900@box-desk lane distil, restart [0-9T]*Z-c-900' 'brief: /var/tmp/ctx-063-05-lane-restart.md' 'context 403k' \
  '## 1b. NOTES' 'decided restart at 400k, not compact' '## 1c. Tried and failed' '^none recorded$' \
  '## 2. In flight: git and spool state' '- branch: c-900-x' '^    clean$' '^    none (all pushed)$' \
  'last spool message sent: 2026-10-03T03:01:00Z -> c-001 note \[t1\] gate written' \
  'last spool message received: 2026-10-03T03:00:00Z <- c-001 task \[t1\] start the gate' \
  '-> c-001 note \[t1\] gate written' '## 5. Unread inbox: 1 message' '<- c-001 task \[t1\] start the gate' \
  '- assistant: Wrote the gate.'; do
  grep -q -- "$want" "$T/o" || fail "1. the distil lacks: $want"
done
grep -q 'working on the gate' "$T/o" && fail "1. the distil carries a raw pane scrape" || pass "1. no raw pane scrape in the distil"
grep -qE '^## (3|6|6b|7)\.' "$T/o" && fail "1. a lane distil carries a role-seat section" || pass "1. the lane distil skips sections 3, 6, 6b, 7"
[[ ! -e "$H" && ! -e "$D/lane-restart.log" && ! -e "$T/tmux/log" && ! -e "$T/run.log" && ! -e "$T/send.log" ]] &&
  pass "1. dry run: nothing written, no respawn, no event" || fail "1. the dry run touched something"

# SPL-5154, the red control of this file's ERRTRAP asserts: a stray planted at
# the start of the action leaves an ERRTRAP line, where the old
# `|| exit $?` stub left none
world; act ROTATE_TEST_STRAY=do_spl_lane_restart >"$T/o" 2>&1
grep -q "^ERRTRAP: command false" "$T/o" && pass "1. control: a planted stray failing command shows as ERRTRAP" || fail "1. stray control: $(cat "$T/o")"

# --- 2. the gate -----------------------------------------------------------------
world; echo b >>"$T/wt/a.txt"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q ' GATE FAIL .*1 uncommitted tracked change(s); land what is green' "$T/o" && [[ ! -e "$T/tmux/log" ]] &&
  pass "2. a tracked change: refused" || fail "2. dirty: rc=$rc $(cat "$T/o")"
g checkout -q a.txt; echo untracked >"$T/wt/u.txt"; g commit -q --allow-empty -m wip
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q ' GATE FAIL .*1 commit(s) not on origin/master' "$T/o" && [[ ! -e "$T/tmux/log" ]] &&
  pass "2. an unpushed commit: refused (an untracked file alone is not)" || fail "2. ahead: rc=$rc $(cat "$T/o")"
g push -q origin HEAD:master
world; rm -rf "$T/proc/1001"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q ' GATE FAIL no live claude carries c-900' "$T/o" && pass "2. no process: refused" || fail "2. absent: $(cat "$T/o")"
world
act DRY_RUN=0 ROTATE_TRANSCRIPT="$T/none.jsonl" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q ' GATE FAIL no task: set LANE_TASK' "$T/o" && pass "2. no brief and no LANE_TASK: refused" || fail "2. task: $(cat "$T/o")"
world
act DRY_RUN=0 ID=bogus >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q "FATAL ID must be a lane id like c-050, got 'bogus'" "$T/o" && [[ ! -e "$T/tmux/log" ]] &&
  pass "2. a bad ID: refused before the gate" || fail "2. bad ID: rc=$rc $(cat "$T/o")"
world
act DRY_RUN=0 LANE_RESTART_REASON=bogus >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q 'FATAL LANE_RESTART_REASON must be size or manual' "$T/o" && [[ ! -e "$T/tmux/log" ]] &&
  pass "2. a bad LANE_RESTART_REASON: refused" || fail "2. bad reason: rc=$rc $(cat "$T/o")"
world; printf '%%9\t5555\n' >"$T/tmux/panes"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q ' GATE FAIL c-900 pid 1001 sits in no tmux pane' "$T/o" && [[ ! -e "$T/tmux/log" ]] &&
  pass "2. a live claude in no tmux pane: refused" || fail "2. no pane: rc=$rc $(cat "$T/o")"

# --- 3. happy -------------------------------------------------------------------
world; printf '2026-10-03T03:05Z tried a sed-only patch\n2026-10-03T03:06Z failed the sed patch: quoting broke the seed\n' >>"$S/c-900/NOTES.md"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q ' DONE OK c-900 restarted from ' "$T/o" && pass "3. restarted (DONE)" || fail "3. rc=$rc $(cat "$T/o")"
[[ -f "$DIST" && "$(stat -c %a "$DIST")" == 640 ]] && grep -q 'brief: /var/tmp/ctx-063-05-lane-restart.md' "$DIST" &&
  pass "3. the distil is $DIST, mode 0640" || fail "3. distil: $(ls -l "$H"/*/ 2>&1)"
sed -n '/^## 1c/,/^## 2/p' "$DIST" | grep -c -E 'tried a sed-only patch|failed the sed patch' | grep -x 2 >/dev/null && ! sed -n '/^## 1c/,/^## 2/p' "$DIST" | grep 'decided' >/dev/null &&
  pass "3. 1c lists every tried / failed line, nothing else" || fail "3. 1c: $(sed -n '/^## 1c/,/^## 2/p' "$DIST")"
grep -q 'working on the gate' "$H/ctx-063-05-lane-restart/c-900.pane.txt" && ! grep -q 'pane.txt' "$DIST" "$T/tmux/respawn.cmd" &&
  pass "3. the raw pane only in c-900.pane.txt, never named by the distil or the seed" || fail "3. pane.txt"
grep -qx "respawn %2 -c $T/wt" "$T/tmux/log" && pass "3. respawn-pane -k in the SAME pane, cwd = the worktree" || fail "3. respawn: $(cat "$T/tmux/log")"
launch="$(grep -oE 'printf %s [A-Za-z0-9+/=]+ ' "$T/tmux/respawn.cmd" | cut -d' ' -f3 | base64 -d)"
[[ "$launch" == *"--as 'c-900' --mirror -- '/agent/home/.local/bin/claude' --name 'c-900@box' --dangerously-skip-permissions \"Read $DIST, then continue the task\""* &&
  "$launch" != *--resume* && "$(cat "$T/tmux/respawn.cmd")" == *"SPOOL_AGENT_USER='$(id -un)'"*"spool_agent_exec"* ]] &&
  pass "3. as the agent user, its claude, the perm flags, the distil seed, never --resume" || fail "3. launch: $launch | $(cat "$T/tmux/respawn.cmd")"
grep -qx 'adopt c-900 2001' "$T/ai.log" && grep -q ' SPAWN OK c-900 pid 2001 in %2' "$T/o" && pass "3. the map adopts the new pid" || fail "3. adopt"
grep -q ' HUMAN OK no claude of human-x' "$T/o" && grep -q 'ps -u human-x -o pid=,args=' "$T/ps.log" &&
  pass "3. the standing check ran on the human's login" || fail "3. human: $(cat "$T/o")"
[[ "$(grep -c . "$H/ctx-063-05-lane-restart/restarts.tsv")" == 1 ]] && pass "3. one restart counted in the hold dir" || fail "3. count"
phases="$(awk '{printf "%s ", $3}' "$D/lane-restart.log")"
[[ "$phases" == "GATE DISTIL SPAWN HUMAN DONE " ]] && pass "3. one log line per step" || fail "3. phases: $phases"
sleep 1
grep -q 'do_spl_lifecycle_event handoff ok lane c-900' "$T/run.log" && grep -q 'do_spl_lifecycle_event restart ok lane c-900' "$T/run.log" &&
  pass "3. one lifecycle event per step (handoff, restart)" || fail "3. events: $(cat "$T/run.log" 2>/dev/null)"
! grep -q ERRTRAP "$T/o" && pass "3. no stray failing command under the ERR trap" || fail "3. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 4. R-L2 --------------------------------------------------------------------
world; mkdir -p "$H/ctx-063-05-lane-restart"; printf 'a\tc-900\tr1\t400\nb\tc-900\tr2\t410\n' >"$H/ctx-063-05-lane-restart/restarts.tsv"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 3 ]] && grep -q 'restarted 2 time(s), lane_restarts_before_split=2: split this task' "$T/o" && [[ ! -e "$T/tmux/log" ]] &&
  grep -q 'send c-001 -> c-001 note ctx-063-05-lane-restart: split this task: lane c-900@box-desk hit 2 restarts' "$T/send.log" &&
  pass "4. at lane_restarts_before_split: exit 3, no respawn, the orchestrator told to split" || fail "4. rc=$rc $(cat "$T/o") $(cat "$T/send.log" 2>/dev/null)"
world; mkdir -p "$H/ctx-063-05-lane-restart"; printf 'a\tc-900\tr1\t400\n' >"$H/ctx-063-05-lane-restart/restarts.tsv"
act DRY_RUN=0 LANE_RESTARTS_BEFORE_SPLIT=1 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 3 ]] && pass "4. LANE_RESTARTS_BEFORE_SPLIT=1 refuses the second restart" || fail "4. env: rc=$rc"

# --- 4b. spec 115 F2: the refusal closes the try as fail:F2 ------------------------
J="$D/attempts.tsv"
# f2_ok <task> <kind> <start>: the journal's last row closes c-900 as fail:F2
# from lane-restart, 7 columns, after the rows it had
f2_ok() {
  tail -n 1 "$J" 2>/dev/null | awk -F'\t' -v t="$1" -v k="$2" -v s="$3" '
    NF == 7 && $1 == t && $2 == k && $3 == "claude" && $4 == "c-900" && $5 ~ s && $6 == "fail:F2" && $7 == "lane-restart" { ok = 1 }
    END { exit !ok }'
}
split4b() {  # split4b [env]: c-900 at its split count, a run row in the journal
  world; mkdir -p "$H/ctx-063-05-lane-restart" "$D"; printf 'a\tc-900\tr1\t400\nb\tc-900\tr2\t410\n' >"$H/ctx-063-05-lane-restart/restarts.tsv"
  printf 'task-x\tsimple_coding\tclaude\tc-900\t1700000000\trun\tspawn-window\n' >"$J"
  act "$@" >"$T/o" 2>&1
}
split4b DRY_RUN=0; rc=$?
[[ $rc -eq 3 && "$(grep -c . "$J")" == 2 ]] && f2_ok task-x simple_coding '^1700000000$' &&
  pass "4b. the split refusal closes the try: task-x simple_coding claude c-900 fail:F2 lane-restart" || fail "4b. rc=$rc $(tr '\t' ' ' <"$J")"
act DRY_RUN=0 >"$T/o" 2>&1
[[ "$(grep -c . "$J")" == 2 ]] && pass "4b. refused again: no second fail:F2 row" || fail "4b. again: $(tr '\t' ' ' <"$J")"
split4b DRY_RUN=1; rc=$?
[[ $rc -eq 3 && "$(grep -c . "$J")" == 1 ]] && pass "4b. a dry run refusal writes no row" || fail "4b. dry: rc=$rc $(tr '\t' ' ' <"$J")"
rm -f "$J"; world; mkdir -p "$H/ctx-063-05-lane-restart"; printf 'a\tc-900\tr1\t400\n' >"$H/ctx-063-05-lane-restart/restarts.tsv"
act DRY_RUN=0 LANE_RESTARTS_BEFORE_SPLIT=1 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 3 && "$(grep -c . "$J")" == 1 ]] && f2_ok ctx-063-05-lane-restart - '^[0-9]+$' &&
  pass "4b. no run row: the task, kind -, claude, now" || fail "4b. no row: rc=$rc $(tr '\t' ' ' <"$J" 2>/dev/null)"
! grep -q ERRTRAP "$T/o" && pass "4b. no stray failing command under the ERR trap" || fail "4b. ERRTRAP: $(grep ERRTRAP "$T/o")"
# control: the same run over a copy of run/ whose writer drops the source field
mkdir -p "$T/fp/src/bash"; cp -r "$PROJ_ROOT/src/bash/run" "$T/fp/src/bash/"
for e in "$PROJ_ROOT"/* "$PROJ_ROOT"/src/* "$PROJ_ROOT"/src/bash/*; do [[ -e "$T/fp/${e#"$PROJ_ROOT"/}" ]] || ln -s "$e" "$T/fp/${e#"$PROJ_ROOT"/}"; done
sed -i 's/ fail:F2 "\$src" >&9/ fail:F2 >\&9/; s/%s\\t%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n/%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n/' "$T/fp/src/bash/run/spl-watchdog.func.sh"
if grep -q 'fail:F2 "\$src"' "$T/fp/src/bash/run/spl-watchdog.func.sh"; then
  fail "4b. control: the source field was not dropped from the copy"
else
  split4b DRY_RUN=0 PROJ_PATH="$T/fp"; rc=$?
  if [[ $rc -ne 3 ]] || ! tail -n 1 "$J" | awk -F'\t' 'NF == 6 && $6 == "fail:F2" { ok = 1 } END { exit !ok }'; then
    fail "4b. control: the copy wrote no 6-column fail:F2 row (rc=$rc): $(tail -n 3 "$T/o")"
  elif f2_ok task-x simple_coding '^1700000000$'; then fail "4b. control: the row check passed with no source field"
  else pass "4b. control: no source field -> the row check is red ($(tail -n 1 "$J" | tr '\t' ' '))"; fi
fi

# --- 5. 7.3 fallbacks -------------------------------------------------------------
world; echo refuse >"$T/respawn.mode"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q 'submit %2 /compact' "$T/tmux/log" && grep -q ' FALLBACK DONE seat_fail_action=compact: /compact typed into %2' "$T/o" &&
  grep -q 'send c-001 -> c-001 note ctx-063-05-lane-restart: lane restart .*: SPAWN failed (tmux refused respawn-pane on %2); seat_fail_action=compact: /compact typed' "$T/send.log" &&
  pass "5. respawn refused, seat_fail_action default compact: /compact into the old pane + a note" || fail "5. refuse: rc=$rc $(cat "$T/o") $(cat "$T/tmux/log")"
sleep 1; grep -q 'do_spl_lifecycle_event compact ok' "$T/run.log" && pass "5. ... and a compact event" || fail "5. compact event: $(cat "$T/run.log")"
world; echo nostart >"$T/respawn.mode"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q ' SPAWN FAIL no claude carrying c-900 started in %2 within 3s' "$T/o" && ! grep -q '/compact' "$T/tmux/log" &&
  grep -q 'SPAWN failed (no claude carrying c-900 started in %2 within 3s); seat_fail_action=compact, but the old process is gone .*respawn it from the hold dir' "$T/send.log" &&
  pass "5. no new claude: the orchestrator told to respawn from the hold dir" || fail "5. nostart: rc=$rc $(cat "$T/o")"

world; echo refuse-once >"$T/respawn.mode"
act DRY_RUN=0 SEAT_FAIL_ACTION=respawn >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'kill -TERM 1001' "$T/kill.log" && [[ "$(grep -c '^respawn %2' "$T/tmux/log")" == 2 ]] && ! grep -q /compact "$T/tmux/log" &&
  grep -q ' FALLBACK OK seat_fail_action=respawn: .*respawned from the distil (pid 2001)' "$T/o" && grep -q ' DONE OK ' "$T/o" &&
  grep -q 'seat_fail_action=respawn: the pane.s process killed, respawned' "$T/send.log" &&
  pass "5. seat_fail_action=respawn: old process killed, respawned once more, DONE + a note" || fail "5. respawn: rc=$rc $(cat "$T/o")"
world; echo nostart >"$T/respawn.mode"
act DRY_RUN=0 SEAT_FAIL_ACTION=respawn >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q 'the second respawn failed too .*close the lane and respawn it from the hold dir' "$T/send.log" &&
  pass "5. seat_fail_action=respawn failing twice: a note" || fail "5. respawn twice: rc=$rc $(cat "$T/o")"
act DRY_RUN=0 SEAT_FAIL_ACTION=bogus >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -q 'FATAL SEAT_FAIL_ACTION must be compact or respawn' "$T/o" && pass "5. a bad SEAT_FAIL_ACTION is refused" || fail "5. bogus: rc=$rc"

# --- 6. the human check -------------------------------------------------------------
human_check() {
  world; touch "$T/ps.stray"; [[ -z "${1:-}" ]] || touch "$T/send.drop"
  act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
  [[ $rc -eq 1 ]] && grep -q " HUMAN FAIL claude of the human's login human-x: 4242 " "$T/o" && ! grep -q 4243 "$T/o" &&
    grep -q "a claude runs as the human's login human-x (pids: 4242)" "$T/send.log" &&
    pass "6. a claude of the human's login: HUMAN FAIL + a note (a launcher shell is not counted)" || fail "6. rc=$rc $(cat "$T/o") send.log: $(cat "$T/send.log" 2>/dev/null)"
}
human_check
# 6b. red control: the sender drops the note; case 6's fail message must show send.log
f0=$fails; human_check drop >"$T/o6b"; fails=$f0
grep -q '^FAIL: 6\. rc=1 ' "$T/o6b" && grep -q ' HUMAN FAIL claude of the human' "$T/o6b" && grep -qF 'send.log:' "$T/o6b" &&
  pass "6b. a lost note: case 6's fail message prints send.log" || fail "6b. $(cat "$T/o6b")"

# --- 7. LIFECYCLE_EVENTS=0 --------------------------------------------------------------
world
act DRY_RUN=0 LIFECYCLE_EVENTS=0 >"$T/o" 2>&1; rc=$?
sleep 1
[[ $rc -eq 0 && ! -e "$T/run.log" ]] && pass "7. LIFECYCLE_EVENTS=0: restarted, no event call" || fail "7. rc=$rc $(cat "$T/run.log" 2>/dev/null)"

# --- 8. channel rules (SPL-3500) --------------------------------------------------------
RULES="$S/c-900/lifetime/channel-rules.md"
mkdir -p "$S/c-900/lifetime"
printf '# Seat\n\nChannel: acme #ops\n' >"$S/c-900/lifetime/brief.md"
printf 'acme\tops\t0a1b2c3d-1111-2222-3333-444455556666\tprd\tc-901\n' >"$S/channel-rules.tsv"
export CHANNEL_RULES_EXPORT_CMD='printf "# Rules of %s\n\n- rule one\n" "$CR_TENANT"'
world; rm -f "$RULES"
act >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$RULES" ]] && grep -q -- "- CHANNEL RULES (acme #ops): before you act .* read $RULES, the export of qto doc 0a1b2c3d" "$T/o" &&
  pass "8. dry run: the distil names the rules file, nothing exported" || fail "8. dry: rc=$rc $(cat "$T/o")"
world; rm -f "$RULES"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && -s "$RULES" ]] && grep -q 'rule one' "$RULES" && grep -q -- "- CHANNEL RULES (acme #ops)" "$DIST" && ! grep -q 'rule one' "$DIST" &&
  pass "8. DRY_RUN=0: the doc exported (non-empty), the distil names it, no rule copied" || fail "8. live: rc=$rc $(cat "$T/o")"
world; rm -f "$RULES"
act DRY_RUN=0 CHANNEL_RULES_EXPORT_CMD='exit 7' CHANNEL_RULES_RETRY_DELAYS='0 0' >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 && ! -e "$RULES" && ! -e "$DIST" && ! -e "$T/tmux/log" ]] && grep -q ' RULES FAIL .*FATAL channel rules: the export of qto doc' "$T/o" &&
  pass "8. a failed export: RULES FAIL, no distil, no respawn" || fail "8. fail: rc=$rc $(cat "$T/o")"
printf '# Seat\n\nNo channel.\n' >"$S/c-900/lifetime/brief.md"
world
act >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && ! grep -q 'CHANNEL RULES' "$T/o" && pass "8. no Channel: line: no rules line" || fail "8. none: rc=$rc"
unset CHANNEL_RULES_EXPORT_CMD

# --- 9. the model of the setting in force (spec 184 row L5) ----------------------
printf '{"work_kind":"tests","category_path":""}\n' >"$S/c-900/lifetime/category.json"
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "sonnet" }\n      by_kind: { tests: { claude: "opus" } }\n' >"$T/model.yaml"
# a claude stub whose --help names the aliases, as claude 2.1.323 does
printf '#!/usr/bin/env bash\n[ "${1:-}" = --help ] && echo "  --model <model>   Provide an alias (e.g. '"'"'opus'"'"' or '"'"'sonnet'"'"') or a full name"\nexit 0\n' >"$T/bin/claude"
chmod +x "$T/bin/claude"
launch9() { grep -oE 'printf %s [A-Za-z0-9+/=]+ ' "$T/tmux/respawn.cmd" | cut -d' ' -f3 | base64 -d; }
world; rm -f "$S/c-900/lifetime/journal.log" "$S/c-900/lifetime/model.txt"
act DRY_RUN=0 SPOOL_AGENT_MODEL_CNF="$T/model.yaml" >"$T/o" 2>&1; rc=$?
l="$(launch9)"
[[ $rc -eq 0 && "$(grep -o -- "--model '[a-z]*'" <<<"$l" | paste -sd' ')" == "--model 'opus'" ]] &&
  [[ "$l" == *"--dangerously-skip-permissions --model 'opus' \"Read $DIST"* ]] &&
  pass "9a. the restart takes the lane's kind: --model 'opus' once, after the perm flags" || fail "9a. rc=$rc launch: $l"
[[ "$(cat "$S/c-900/lifetime/model.txt" 2>/dev/null)" == opus ]] && pass "9a. lifetime/model.txt reads opus" || fail "9a. model.txt: $(cat "$S/c-900/lifetime/model.txt" 2>&1)"
J9="$S/c-900/lifetime/journal.log"
n9() { cat "$2" 2>/dev/null | grep -cF -- "$1"; }  # TEXT FILE -> its count of lines with TEXT, 0 without a FILE
cnf9() { printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: { tests: { claude: "%s" } }\n' "$1" >"$T/model2.yaml"; }
cnf9 retired-x
W9='claude model refused: wanted retired-x, its live list offers: opus sonnet.'
for dry in 1 0; do
  world; rm -f "$J9"; echo opus >"$S/c-900/lifetime/model.txt"
  act DRY_RUN=$dry SPOOL_AGENT_MODEL_CNF="$T/model2.yaml" CLAUDE_BIN="$T/bin/claude" >"$T/o" 2>&1; rc=$?
  [[ $rc -eq 17 && -d "$T/proc/1001" && ! -e "$T/tmux/log" && ! -e "$H" && "$(cat "$S/c-900/lifetime/model.txt")" == opus ]] &&
    [[ "$(n9 " GATE FAIL $W9" "$T/o")" == 1 ]] && ! grep -q ERRTRAP "$T/o" &&
    pass "9b. DRY_RUN=$dry, a model outside the live list: exit 17, the old claude runs on, no respawn, distil or count" || fail "9b. DRY_RUN=$dry rc=$rc $(cat "$T/o" "$T/tmux/log" 2>&1)"
  n=$((1 - dry))
  [[ "$(n9 "$W9" "$J9")" == "$n" && "$(n9 "c-900: $W9" "$T/alert.log")" == "$n" ]] &&
    pass "9b. DRY_RUN=$dry: $n journal line, $n alert" || fail "9b. DRY_RUN=$dry journal: $(cat "$J9" 2>&1) alert: $(cat "$T/alert.log" 2>&1)"
done
W9='claude model refused: wanted opus, no session started with it on its line.'
for a in compact:1 respawn:2; do
  world; rm -f "$J9"; echo nostart >"$T/respawn.mode"
  act DRY_RUN=0 SEAT_FAIL_ACTION="${a%:*}" SPOOL_AGENT_MODEL_CNF="$T/model.yaml" >"$T/o" 2>&1; rc=$?
  [[ $rc -eq 1 && "$(n9 'respawn %2' "$T/tmux/log")" == "${a#*:}" && "$(launch9)" == *"--model 'opus'"* ]] && grep -q ' FALLBACK DONE ' "$T/o" &&
    [[ "$(n9 " SPAWN FAIL $W9" "$T/o")" == 1 && "$(n9 "$W9" "$J9")" == 1 && "$(n9 "c-900: $W9" "$T/alert.log")" == 1 ]] &&
    pass "9c. no claude started with the model, ${a%:*}: ${a#*:} respawn(s), none without it, one refusal, one alert" || fail "9c. ${a%:*}: rc=$rc $(cat "$T/tmux/log") $(launch9) | $(cat "$T/o" "$T/alert.log" 2>&1)"
done
world; rm -f "$J9"; echo refuse >"$T/respawn.mode"
act DRY_RUN=0 SPOOL_AGENT_MODEL_CNF="$T/model.yaml" >"$T/o" 2>&1
! grep -q 'model refused' "$T/o" && [[ ! -e "$T/alert.log" ]] && grep -q 'submit %2 /compact' "$T/tmux/log" &&
  pass "9c. tmux refused the respawn: not said to be the model's fault, no alert" || fail "9c. refuse: $(cat "$T/o")"
for a in "opus $T/bin/claude" "claude-opus-9-9 $T/bin/claude" "retired-x $T/bin/none"; do
  cnf9 "${a% *}"; world
  act DRY_RUN=0 SPOOL_AGENT_MODEL_CNF="$T/model2.yaml" CLAUDE_BIN="${a#* }" >"$T/o" 2>&1; rc=$?
  [[ $rc -eq 0 && "$(launch9)" == *"--model '${a% *}' "* && ! -e "$T/alert.log" ]] &&
    pass "9d. ${a% *}, list of ${a##*/}: started with it" || fail "9d. $a: rc=$rc $(launch9) | $(cat "$T/o")"
done
rm -f "$S/c-900/lifetime/category.json"

# --- 10. SPL-7686 extra flags -------------------------------------------------
XF="$S/c-900/lifetime/launch/extra-flags"
world; mkdir -p "${XF%/*}"; chmod 0755 "${XF%/*}"; echo '--mcp-config /x/m.json' >"$XF"; chmod 0644 "$XF"
act DRY_RUN=0 SPOOL_BOX_USER="$(id -un)" >"$T/o" 2>&1; rc=$?
l="$(launch9)"
[[ $rc -eq 0 && "$l" == *"--dangerously-skip-permissions --mcp-config /x/m.json -- \"Read $DIST"* ]] &&
  pass "10. the recorded extra flags follow the perm flags, then -- before the seed" || fail "10. rc=$rc launch: $l | $(cat "$T/o")"
# SPL-7718: claude reads --mcp-config <configs...> as commander does: every
# word up to the next one starting with - is a config. The seed claude sees:
seed_claude_sees() {
  local a cfg=0
  while (($#)); do
    a="$1"; shift
    case "$a" in
      --) printf '%s' "${1:-}"; return ;;
      --mcp-config) cfg=1 ;;
      --name|--model|--resume) cfg=0; shift ;;
      -*) cfg=0 ;;
      *) ((cfg)) || { printf '%s' "$a"; return; } ;;
    esac
  done
}
argv="${l#*--mirror -- }"; eval "set -- $argv"; shift
[[ "$(seed_claude_sees "$@")" == "Read $DIST, then continue the task" ]] &&
  pass "10b. SPL-7718: claude gets the seed as its prompt, not as a second --mcp-config file" ||
  fail "10b. SPL-7718: claude sees seed '$(seed_claude_sees "$@")' in: $argv"
world; chmod 0664 "$XF"
act DRY_RUN=0 SPOOL_BOX_USER="$(id -un)" >"$T/o" 2>&1; rc=$?
! grep -q "^respawn " "$T/tmux/log" 2>/dev/null && grep -q 'SPAWN FAIL the recorded extra flags of c-900 are refused' "$T/o" &&
  pass "10. a group-writable record: SPAWN FAIL, no respawn" || fail "10. planted: rc=$rc $(cat "$T/tmux/log" 2>/dev/null) $(cat "$T/o")"
rm -rf "${XF%/*}"

# --- 11. the first-call watcher after a restart (spec 184 section 11, SPL-10389) ----
printf '{"work_kind":"tests","category_path":""}\n' >"$S/c-900/lifetime/category.json"
WL="$T/watch.log" WP="$S/c-900/lifetime/model-watch.pid"
w11() { [[ "$(grep -c "^c-900 claude opus %2 ctx-063-05-lane-restart since=[0-9]" "$WL" 2>/dev/null)" == "$1" ]]; }
world
act DRY_RUN=0 SPOOL_AGENT_MODEL_CNF="$T/model.yaml" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && wait_event 10 w11 1 && [[ -s "$WP" && -e "$S/c-900/lifetime/model-watch.log" ]] &&
  pass "11. restarted on opus: one watcher with seat, vendor, model, pane and task" || fail "11. rc=$rc watch: $(cat "$WL" 2>&1) | $(cat "$T/o")"
world; echo refuse-once >"$T/respawn.mode"
act DRY_RUN=0 SEAT_FAIL_ACTION=respawn SPOOL_AGENT_MODEL_CNF="$T/model.yaml" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && wait_event 10 w11 1 && pass "11. seat_fail_action=respawn: one watcher for the one claude that came up" || fail "11. respawn: rc=$rc $(cat "$WL" 2>&1)"
# calls count from after the respawn: the last one of the ended session does not
at="$(cat "$T/respawn.at")" since="$(sed -n 's/.*since=//p' "$WL")"
(( since > at )) && pass "11. the watcher counts calls from after the respawn only" || fail "11. since=$since, respawned at $at"
# none: no model (the shipped cnf), the switch off, a dry run, no pane; the pid
# file is written in the action itself, so its absence after the run is final
for c in "none" "off SPAWN_MODEL_WATCH=0 SPOOL_AGENT_MODEL_CNF=$T/model.yaml" "dry DRY_RUN=1 SPOOL_AGENT_MODEL_CNF=$T/model.yaml" "nopane SPOOL_AGENT_MODEL_CNF=$T/model.yaml"; do
  world; [[ "${c%% *}" != nopane ]] || printf '%%9\t5555\n' >"$T/tmux/panes"
  read -ra e <<<"${c#* }"; [[ "$c" == none ]] && e=()
  act DRY_RUN=0 "${e[@]}" >"$T/o" 2>&1
  [[ ! -e "$WP" && ! -e "$WL" ]] && pass "11. ${c%% *}: no watcher" || fail "11. ${c%% *}: $(cat "$WL" 2>&1)"
done
# a watcher of the session before the restart is stopped, the new one starts
world; mkdir -p "$S/c-900/lifetime"
setsid bash "$T/mw/model-call-watch.sh" c-900 claude old %2 </dev/null >/dev/null 2>&1 & old=$!
echo "$old" >"$WP"; wait_event 10 grep -qs '^c-900 claude old ' "$WL"
act DRY_RUN=0 SPOOL_AGENT_MODEL_CNF="$T/model.yaml" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && wait_event 10 pid_gone "$old" && wait_event 10 w11 1 && [[ "$(cat "$WP")" != "$old" ]] &&
  pass "11. the watcher of the earlier start is stopped before the new one starts" || fail "11. old: rc=$rc $(cat "$WL" 2>&1)"
kill "$old" 2>/dev/null

# --- 12. the real watcher on the restarted session's own log (SPL-10389) --------------
P="$T/home/.claude/projects/p" MC="$S/c-900/lifetime/model-check.txt"; mkdir -p "$P"
printf '#!/usr/bin/env bash\necho "$*" >>"$T/stop.log"\n' >"$T/bin/stop"; chmod +x "$T/bin/stop"
# slog SEED MODEL TS: a session log: the typed seed, one model call
slog() {
  jq -nc --arg s "$1" --arg m "$2" --arg t "$3" \
    '{type: "user", message: {content: $s}}, {type: "assistant", timestamp: $t, message: {model: $m}}'
}
seed="$(source "$PROJ_ROOT/src/bash/run/spl-lane-restart.func.sh"; LANE_DISTIL="$DIST" spl_lane_restart_seed)"
for c in "opus 0 ok opus" "sonnet 1 wanted opus, got claude-sonnet-5-5"; do
  read -r m stops want <<<"$c"
  world; rm -f "$P"/* "$MC"
  # the tmux stub writes it at the respawn, NOW: the old session's last call
  slog "Read and follow your seed: $S/c-900/lifetime/prompt.txt" claude-haiku-5-5 NOW >"$T/old.log"
  act DRY_RUN=0 SPOOL_AGENT_MODEL_CNF="$T/model.yaml" SPOOL_AGENT_HOME="$T/home" MODEL_WATCH_CMD= MODEL_WATCH_STOP_CMD="$T/bin/stop" \
    MODEL_WATCH_POLL_S=0.2 MODEL_WATCH_WAIT_S=20 >"$T/o" 2>&1; rc=$?
  slog "$seed" "claude-$m-5-5" "$(date -u -d '+3 seconds' +%FT%TZ)" >"$T/new.log"
  # a live log is written at its call: same mtime, in place at once
  touch -d '+3 seconds' "$T/new.log"; mv "$T/new.log" "$P/new.jsonl"
  wait_event 30 test -s "$MC"
  [[ $rc -eq 0 && -s "$P/old.jsonl" ]] && grep -q "$want" "$MC" && [[ "$(cat "$T/stop.log" 2>/dev/null | wc -l)" == "$stops" ]] &&
    pass "12. the new session ran $m: $want" || fail "12. $m: rc=$rc $(cat "$MC" "$T/stop.log" 2>&1)"
done
rm -f "$T/old.log" "$S/c-900/lifetime/category.json"

echo
[[ $fails -eq 0 ]] && { echo "lane-restart: all passed"; exit 0; } || { echo "lane-restart: $fails failed"; exit 1; }
