#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_paused_seats_free and the pause skips of spec 179 row B5
# (owner HUM-10: "Pause all agents on this discussion. No need to stand by";
# "once a lane is paused - all of the resources it was reserviing must be
# released , but once requested it should be possible to be restartd").
# Hermetic: the hub read (LANE_HUB_CMD: `--paused --box` rows and the
# `--paused --topic` answer), the tmux read (LANE_PANES_CMD), the desks, the
# close+retire, ./run (PAUSED_SEATS_RUN: lane issue, wip push, issue status,
# ask put, enqueue, lease) and the sender are stubs that log; the registry
# and the briefs live in a temp spool root; the worktrees are throwaway repos.
# Topic P is paused 1 hour ago by HUM-10.
#   c-801 lane, Ask-Topic: P, clean, issue not held  -> freed, issue end onhold
#   c-802 single-topic standing seat, issue held     -> freed, issue-end only
#   c-803 multi-topic standing seat (no topic)       -> skipped, untouched
#   c-001 role seat                                  -> skipped
#   c-804 bound, seated on 2 workspaces' desks       -> skipped
#   c-807 bound to another topic                     -> skipped
#   c-808 brief written after the pause              -> skipped
#   c-805 bound, uncommitted file                    -> wip push + ONE PAUSED;
#                                                       closed after the drain
#   c-806 bound, clean, a pre-push running           -> same; its workspace stops
#                                                       at 120 min: still draining
#   c-809 bound, its push RUNNING                    -> PAUSED, same
#   c-810 bound, dirty, its wip push fails           -> same
#   c-812 bound, dirty, no workspace value on its row -> STOPPED and closed at
#                                                       PAUSED_DRAIN_MAX_MIN (SPL-7187)
# 16 (SPL-7187): at the workspace's pause_stop_after_min a lane is STOPPED
# (its process groups TERMed, a stubborn one KILLed) and closed even with a
# push or a pre-push in flight; a failed last snapshot is stopped and closed
# too, with ONE blocker naming the lost work. RED CONTROL 16f: with the old
# "never cut" gate a push in flight is not stopped.
# No real process is ever signalled: the process groups (PAUSED_SEATS_GROUPS_CMD)
# and the signal (PAUSED_SEATS_KILL_CMD) are stubs that log.
# Resume (topic live again): c-801 (todo) and c-805 (onhold) are re-enqueued
# from paused-lanes.tsv (brief, ask, queue row, the holder's note), c-802
# (done) is dropped. Then the rotation, the restart and the watchdog
# takeover each skip a lane bound to the paused topic.
# 7..9 (SPL-7022, R7 N1..N3 of SPL-6968): a failed first snapshot's `-` is
# replaced by a later good ref (red 7b); issue-end retries take no new
# snapshot (red 8b); a lane that ended onhold but whose window is gone gets
# ONE blocker after PAUSED_DEAD_MAX_MIN (red 9b); a live non-claude lane is
# alive (red 9e); a bad PAUSED_DEAD_MAX_MIN is refused (9g).
# 17 (SPL-7358): a lane restarted by the watchdog after the pause (a second
# registry row of the same id) is judged, never skipped as placed after the
# pause; a lane whose FIRST row is after the pause still is (red 17c).
# 19 (SPL-10288): the cost: a call's shell carries at most 2500 functions, so
# it sourced its set of run files (RUN_BASE, RUN_ROT), not all of them.
# RED CONTROL (10b, 10e, 10h): with spl_lane_rotate_paused /
# spl_paused_lane_why answering "not paused" the rotation starts a successor,
# the restart gate and the takeover go on.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SP="$T/spool"
LOG="$T/calls.log"
P="aaaaaaaa-0000-4000-8000-000000000001"
AT="$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
mkdir -p "$SP" "$T/bin" "$T/status"
: >"$LOG"
echo "$P" >"$T/paused"

brief() {  # ID TEXT: the lane's brief, written a day before the pause
  mkdir -p "$SP/$1/lifetime"
  printf '%s\n' "$2" >"$SP/$1/lifetime/brief.md"
  touch -d '-1 day' "$SP/$1/lifetime/brief.md"
}
git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/repo" 2>/dev/null
gr() { git -C "$1" -c user.name=t -c user.email=t@example.com "${@:2}"; }
gr "$T/repo" commit -q --allow-empty -m base && gr "$T/repo" push -q origin HEAD:master
wt() { gr "$T/repo" worktree add -q -b "$1-br" "$T/wt/$1" master && gr "$T/wt/$1" push -q origin "$1-br"; }

brief c-801 $'# Lane brief: row a\n\nClass: bug\nEpic: SPL-2398\nSpec: csi-spl-doc/specs/179-pause-agents-of-a-discussion\nAsk-Topic: '"$P"$'\n\nDo row a.'
wt c-801; echo SPL-9101 >"$SP/c-801/lifetime/issue"
brief c-802 "# Seat brief: topic $P - answer it (standing seat, runs here)"
echo SPL-9102 >"$SP/c-802/lifetime/issue"
brief c-803 $'# Seat brief: channel #ops - every topic there (standing seat, runs here)\n\nAnswer the posts of the channel.'
brief c-001 $'# Orchestrator\n\nAsk-Topic: '"$P"
brief c-804 $'# Seat\n\nTask: dispatch-aaaaaaaa'
brief c-807 $'# Lane\n\nTask: dispatch-cccccccc'
brief c-808 $'# Lane\n\nAsk-Topic: '"$P"
touch "$SP/c-808/lifetime/brief.md"
brief c-805 $'# Lane brief: row b\n\nClass: feature\nAsk-Topic: '"$P"
wt c-805 && echo wip >"$T/wt/c-805/wip.txt"; echo SPL-9105 >"$SP/c-805/lifetime/issue"
for id in c-806 c-809; do brief "$id" $'# Lane\n\nAsk-Topic: '"$P"; wt "$id"; done
# c-809 pushes: its status RUNNING and the commit it pushes still unpushed (R7 W1)
gr "$T/wt/c-809" commit -q --allow-empty -m pushing
brief c-810 $'# Lane\n\nAsk-Topic: '"$P"
wt c-810 && echo wip >"$T/wt/c-810/wip.txt"
brief c-812 $'# Lane\n\nAsk-Topic: '"$P"
wt c-812 && echo wip >"$T/wt/c-812/wip.txt"
brief c-813 $'# Lane\n\nAsk-Topic: '"$P"; echo SPL-9113 >"$SP/c-813/lifetime/issue"; touch "$T/issuefail.c-813"
brief c-814 $'# Lane\n\nAsk-Topic: aaaaaaaa-ffff-4000-8000-000000000009'
# c-801's brief edited after the pause (an appended order): still freed (R7 N2)
touch "$SP/c-801/lifetime/brief.md"
NOW="$(date -u +%Y%m%dT%H%M%SZ)"
{
  for id in c-802 c-803 c-001 c-804 c-807 c-813 c-814; do printf '%s\tclaude\t%%1\t/opt\t20261130T000000Z\n' "$id"; done
  printf 'c-808\tclaude\t%%1\t/opt\t%s\n' "$NOW"
  for id in c-801 c-805 c-806 c-809 c-810 c-812; do printf '%s\tclaude\t%%1\t%s\t20261130T000000Z\n' "$id" "$T/wt/$id"; done
} >"$SP/registry.tsv"
# the hub's live lane rows of box-a: id, issue_held, branch
printf '%s\n' "c-801 false c-801-c001-s179-row-a" "c-802 true -" c-803 c-001 c-804 c-807 c-808 \
  "c-805 false c-805-c001-s179-row-b" c-806 c-809 c-810 c-812 c-813 c-814 >"$T/lanes"
awk '{ print $1 }' "$T/lanes" >"$T/windows"

cat >"$T/bin/hub" <<EOF_HUB
#!/usr/bin/env bash
echo "hub \$*" >>"$LOG"
p="\$(cat "$T/paused")" t=""
while [ \$# -gt 0 ]; do [ "\$1" = --topic ] && t="\$2"; shift; done
if [ -n "\$t" ]; then
  if [ -n "\$p" ] && [ "\${p:0:8}" = "\${t:0:8}" ]; then jq -nc --arg t "\$p" --arg at "$AT" '{fleet: "main", lanes: [], topic: \$t, topic_paused_at: \$at, topic_paused_by: "HUM-10"}'
  else jq -nc --arg t "\$t" '{fleet: "main", lanes: [], topic: \$t}'; fi
  exit 0
fi
[ -n "\$p" ] || { echo '{"fleet": "main", "lanes": []}'; exit 0; }
awk '{ print \$1 "\t" (\$2 == "" ? "false" : \$2) "\t" (\$3 == "" || \$3 == "-" ? "" : \$3) "\t" \$4 }' "$T/lanes" |
  jq -R -s -c --arg t "\$p" --arg at "$AT" '{fleet: "main", lanes: [split("\n")[] | select(length > 0) | split("\t")
    | {agent_id: .[0], agent_box: "box-a", topic: \$t, state: "live", branch: .[2], issue_key: "", topic_paused_at: \$at,
       topic_paused_by: "HUM-10", issue_held: (.[1] == "true"), pause_stop_after_min: (if (.[3] // "") == "" then null else (.[3] | tonumber) end)}]}'
EOF_HUB
cat >"$T/bin/panes" <<EOF_PANES
#!/usr/bin/env bash
sed 's/^/0 /' "$T/windows"
EOF_PANES
cat >"$T/bin/close" <<EOF_CLOSE
#!/usr/bin/env bash
echo "close \$*" >>"$LOG"
grep -vx "\$2" "$T/windows" >"$T/w.tmp"; mv "$T/w.tmp" "$T/windows"
awk -v i="\$2" '\$1 != i' "$T/lanes" >"$T/l.tmp"; mv "$T/l.tmp" "$T/lanes"
awk -F'\t' -v i="\$2" '\$1 != i' "$SP/registry.tsv" >"$T/r.tmp"; mv "$T/r.tmp" "$SP/registry.tsv"
EOF_CLOSE
cat >"$T/bin/desks" <<EOF_DESKS
#!/usr/bin/env bash
case "\$1" in c-804) printf 't1/box-a\\nws2/box-a\\n' ;; c-801) echo t1/box-a ;; esac
EOF_DESKS
cat >"$T/bin/busy" <<EOF_BUSY
#!/usr/bin/env bash
case "\$1" in c-806) echo "running 'do_check_pre_push'" ;; c-809) echo "its push is RUNNING (x/status)" ;; esac
EOF_BUSY
# ./run: one log line per action, the answers the action reads
cat >"$T/bin/run" <<EOF_RUN
#!/usr/bin/env bash
case "\$2" in
  do_spl_lane_issue) echo "run lane_issue \$AGENT_ID \$LANE_ISSUE_OP \$LANE_ISSUE_STATUS \$LANE_ISSUE_REASON" >>"$LOG"; [ ! -e "$T/issuefail.\$AGENT_ID" ] ;;
  do_spl_lane_wip_push) echo "run wip_push \$ID" >>"$LOG"; [ ! -e "$T/wipfail.\$ID" ] ;;
  do_spl_issue_status) printf 'issue-status\t%s\t%s\n' "\$ISSUE_REF" "\$(cat "$T/status/\$ISSUE_REF" 2>/dev/null || echo todo)" ;;
  do_spl_ask_put) echo "run ask_put \$ASK_ID \$ASK_KIND \$ASK_FROM \$ASK_TOPIC \$ASK_DISCUSSION" >>"$LOG" ;;
  do_spl_spawn_enqueue) echo "run enqueue \$ASK_ID \$SPAWN_CLASS \$SPAWN_PLACE \$ASK_DISCUSSION" >>"$LOG" ;;
  do_spl_dispatch_lease) echo "c-002@sat lease" ;;
  *) echo "run ?? \$*" >>"$LOG"; exit 9 ;;
esac
EOF_RUN
cat >"$T/bin/send" <<EOF_SEND
#!/usr/bin/env bash
a=(); while [ \$# -gt 0 ]; do case "\$1" in --body) printf '%s\\n' "\$2" >>"$T/bodies"; shift 2 ;; *) a+=("\$1"); shift ;; esac; done
echo "send \${a[*]}" >>"$LOG"
echo '{"delivery":"local","msg_id":"11111111-2222-4333-8444-555555555555","task_id":"dispatch-aaaaaaaa","ts":"2026-12-01T10:00:00Z"}'
EOF_SEND
# the agent process groups: $T/pg.<id> holds `<pgid> <user>` lines; a group
# lives while $T/alive.<pgid> exists; TERM ends it unless $T/stubborn.<pgid>
cat >"$T/bin/groups" <<EOF_GROUPS
#!/usr/bin/env bash
cat "$T/pg.\$1" 2>/dev/null
EOF_GROUPS
cat >"$T/bin/kill" <<EOF_KILL
#!/usr/bin/env bash
[ "\$1" = 0 ] || echo "kill \$1 \$2 \$3" >>"$LOG"
case "\$1" in
  TERM) [ -e "$T/stubborn.\$2" ] || rm -f "$T/alive.\$2" ;;
  KILL) rm -f "$T/alive.\$2" ;;
  0) [ -e "$T/alive.\$2" ] ;;
esac
EOF_KILL
chmod +x "$T/bin/"*
pg() { printf '%s %s\n' "${@:2}" >"$T/pg.$1"; local g; for g in "${@:2}"; do [[ "$g" =~ ^[0-9]+$ ]] && touch "$T/alive.$g"; done; }

# SPL-10288: a call's shell sources these run files only, not all of them:
# every process an action starts copies its shell's functions first (case 19).
# spl-lane-rotate stays in the base set: the action reads a lane's process with
# its spl_rotate_pids and spl_lane_rotate_busy_child under 2>/dev/null, so
# without them a live or busy lane would read dead or idle with no error.
# spl-paused-sigstop: red control 16k binds its spl_paused_signal.
RUN_BASE="spl-paused-seats-free spl-paused-sigstop spl-archived-seats-free spl-topic-pause spl-lane-map spl-lane-rotate"
# cases 10 and 13 also run the restart gate, the takeover gate and the seeds
RUN_ROT="$RUN_BASE spl-lane-restart spl-wd-takeover spl-agent-restart"
# exported: in_orc (test-lib.inc.sh) reads it, shellcheck does not follow that
export IN_ORC_RUN="$RUN_BASE"
run() {
  SNIPPET="${SNIPPET:-do_spl_paused_seats_free}" in_orc SPOOL_ROOT="$SP" LANE_FLEET=main LANE_BOX=box-a LANE_TENANT=t1 \
    LANE_HUB_CMD="$T/bin/hub" LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" \
    PAUSED_SEATS_CLOSE_CMD="$T/bin/close" PAUSED_SEATS_RUN="$T/bin/run" PAUSED_SEATS_SEND="$T/bin/send" \
    PAUSED_SEATS_BUSY_CMD="$T/bin/busy" PAUSED_SEATS_FROM=c-001 PAUSED_SEATS_STATE_DIR="$T/state" \
    PAUSED_SEATS_GROUPS_CMD="$T/bin/groups" PAUSED_SEATS_KILL_CMD="$T/bin/kill" PAUSED_STOP_GRACE_S=0 "$@" 2>&1
}
n() { grep -c -- "$1" "$LOG"; }
closed() { n "^close --agent $1 --retire$"; }
TSV="$SP/dispatch/paused-lanes.tsv"

# 1. a dry run reads the hub, prints its plan and calls nothing
out="$(run DRY_RUN=1 PAUSED_DRAIN_MAX_MIN=120)"; rc=$?
if [[ $rc -eq 0 && "$out" == *"WOULD free c-801"* && "$out" == *"WOULD snapshot c-805"* ]] && ! grep -qE '^(close|run|send) ' "$LOG"; then
  pass "1 dry run: the plan printed, nothing closed, run or sent"
else fail "1 dry run (rc $rc): $out // $(cat "$LOG")"; fi
grep -q '^hub lane --fleet main --paused --box box-a$' "$LOG" && pass "1b the hub read is lane --paused --box box-a" || fail "1b: $(grep '^hub' "$LOG")"

# 2. the live run, before the drain limit
out="$(run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=120)"; rc=$?
[[ $rc -eq 0 ]] && pass "2 rc 0" || fail "2 rc $rc: $out"
[[ "$(closed c-801)" == 1 ]] && grep -q "^run lane_issue c-801 end onhold discussion paused by HUM-10 at $AT$" "$LOG" &&
  pass "2a a clean lane: issue ended onhold (do_spl_lane_issue), window closed, id retired" || fail "2a c-801: $(grep c-801 "$LOG") // $out"
if [[ "$(closed c-802)" == 1 ]] && ! grep -q '^run lane_issue c-802' "$LOG" &&
   [[ "$(cut -f1,2 "$SP/c-802/lifetime/issue-end")" == "onhold"$'\t'"discussion paused by HUM-10 at $AT" ]]; then
  pass "2b a single-topic standing seat, issue held by the pause: closed, only issue-end written"
else fail "2b c-802: $(grep c-802 "$LOG") // $(cat "$SP/c-802/lifetime/issue-end" 2>&1)"; fi
for id in c-803 c-001 c-804 c-807 c-808 c-814; do
  if [[ "$(closed "$id")" == 0 ]] && grep -q "^INFO $id: " <<<"$out" && ! grep -qE "^(run .*|send .*--to )$id( |$)" "$LOG"; then pass "2c $id skipped: $(grep "^INFO $id: " <<<"$out" | cut -c1-80)"
  else fail "2c $id: $(grep -- "$id" <<<"$out") // $(grep -- "$id" "$LOG")"; fi
done
if [[ "$(closed c-813)" == 0 ]] && ! grep -qP '\tc-813\t' "$TSV" && grep -q 'c-813: its issue SPL-9113 was not put on hold: the lane is kept' <<<"$out"; then
  pass "2h do_spl_lane_issue failed: the lane is kept, no row (R7 N4)"
else fail "2h c-813: $(grep c-813 "$LOG") // $(grep c-813 <<<"$out")"; fi
grep -q '^INFO c-814: its brief binds it to aaaaaaaa-ffff' <<<"$out" && pass "2i the same first 8 hex, another uuid: not bound (R7 N3)" || fail "2i: $(grep c-814 <<<"$out")"
grep -q '^INFO c-808: it was spawned after the pause' <<<"$out" && pass "2j spawned after the pause (registry time): skipped" || fail "2j: $(grep c-808 <<<"$out")"
for id in c-805 c-806 c-809 c-810 c-812; do
  if [[ "$(closed "$id")" == 0 && "$(n "^send --from c-001 --to $id --kind note --task dispatch-aaaaaaaa$")" == 1 && "$(n "^run wip_push $id$")" == 1 ]]; then
    pass "2d $id busy or dirty: wip snapshot + one PAUSED note, not closed"
  else fail "2d $id: $(grep -- "$id" "$LOG")"; fi
done
grep -q "^PAUSED: discussion $P was paused by HUM-10 at $AT\. .*LANE_ISSUE_STATUS=onhold LANE_ISSUE_REASON='discussion paused by HUM-10 at $AT'.*/exit-clean" "$T/bodies" &&
  pass "2e the note starts with PAUSED and gives the onhold end with the pause reason" || fail "2e bodies: $(cat "$T/bodies")"
for id in c-805 c-806 c-809 c-810 c-812; do
  grep -qP "^$AT\t$P\t.*\t$id\t.*\trefs/heads/wip/$id-br\t" "$TSV" && pass "2k $id: its Resume row written with the PAUSED note, its wip ref (R7 W2)" ||
    fail "2k $id: $(grep -P "\t$id\t" "$TSV")"
done
if [[ "$(grep -c . "$TSV")" == 7 ]] && grep -qP "^$AT\t$P\tSPL-9101\tt1\tc-801\tclaude:c001-s179-row-a\tbug\t-\t$SP/dispatch/paused-briefs/c-801-" "$TSV" &&
   grep -qP "^$AT\t$P\tSPL-9102\tt1\tc-802\tclaude:c-802\tfeature\t-\t" "$TSV" && cmp -s "$SP/c-801/lifetime/brief.md" "$(awk -F'\t' '$5 == "c-801" { print $9 }' "$TSV")"; then
  pass "2f paused-lanes.tsv: one row per closed lane (issue, vendor:slug, class, brief copy)"
else fail "2f tsv: $(cat "$TSV" 2>&1)"; fi
[[ -d "$T/wt/c-801" && -f "$T/wt/c-805/wip.txt" ]] && pass "2g no worktree removed" || fail "2g a worktree is gone"

# 3. a second run: nothing more sent; only c-813, whose issue now ends, is closed
nc="$(n '^close ')" ns="$(n '^send ')" nr="$(grep -c . "$TSV")"
rm -f "$T/issuefail.c-813"
out="$(run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=120)"
[[ "$(n '^close ')" == "$((nc + 1))" && "$(closed c-813)" == 1 && "$(n '^send ')" == "$ns" && "$(grep -c . "$TSV")" == "$((nr + 1))" ]] &&
  pass "3 second run: no second PAUSED or row; c-813 closed once its issue ends" || fail "3: $out"

# 4. past PAUSED_DRAIN_MAX_MIN (15): a lane whose row carries no workspace
# value (c-812) is snapshotted once more, STOPPED and closed (SPL-7187); the
# rows of c-806, c-809 and c-810 carry their workspace's 120, so at 60 min
# they still drain (the row beats the env). c-805 exited itself on PAUSED, as
# the note asks (R7 W2). The stop itself, a push in flight and a failed
# snapshot: section 16.
touch "$T/wipfail.c-810"
for f in windows lanes; do awk '$1 != "c-805"' "$T/$f" >"$T/x.tmp"; mv "$T/x.tmp" "$T/$f"; done
awk -F'\t' '$1 != "c-805"' "$SP/registry.tsv" >"$T/x.tmp"; mv "$T/x.tmp" "$SP/registry.tsv"
awk '$1 ~ /^c-8(06|09|10)$/ { print $1, "false", "-", 120; next } { print }' "$T/lanes" >"$T/x.tmp"; mv "$T/x.tmp" "$T/lanes"
pg c-812 4812 lane-user; pg c-809 4809 lane-user
out="$(run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=15)"
[[ "$(closed c-812)" == 1 && "$(n '^run wip_push c-812$')" == 2 && "$(n '^kill TERM 4812 lane-user$')" == 1 ]] && grep -qP "\tc-812\t.*\trefs/heads/wip/c-812-br\t" "$TSV" &&
  grep -q '^STOPPED c-812 (15 min after the pause): SIGTERM to process group(s) 4812$' <<<"$out" &&
  pass "4a no workspace value on the row: stopped and closed at PAUSED_DRAIN_MAX_MIN, its wip ref in paused-lanes.tsv" || fail "4a c-812: $(grep -E 'c-812|4812' "$LOG") // $(grep c-812 <<<"$out")"
for id in c-806 c-809 c-810; do
  [[ "$(closed "$id")" == 0 && "$(n "^kill [A-Z]* 4${id#c-}")" == 0 ]] && grep -q "^DRAIN $id .*waits for its /exit-clean or the stop at 120 min$" <<<"$out" &&
    pass "4b $id: its row says 120 min: at 60 min it still drains, nothing signalled" || fail "4b $id: $(grep "$id" <<<"$out")"
done
[[ "$(closed c-805)" == 0 ]] && grep -qP "\tc-805\t.*\trefs/heads/wip/c-805-br\t" "$TSV" &&
  pass "4g a lane that exited itself on PAUSED keeps its Resume row" || fail "4g c-805: $(grep -P '\tc-805\t' "$TSV")"
grep -q '^run ask_put' "$LOG" && fail "4e an ask while the topic is paused" || pass "4e nothing resumed while the topic is paused"

# 5. Resume: the topic is live again. c-809 ended onhold for the pause but
# still runs; c-806 and c-810 still run and never ended.
mkdir -p "$SP/c-809/lifetime" && printf 'onhold\tdiscussion paused by HUM-10 at %s\tx\n' "$AT" >"$SP/c-809/lifetime/issue-end"
: >"$T/paused"; echo "done" >"$T/status/SPL-9102"; echo onhold >"$T/status/SPL-9105"
out="$(run DRY_RUN=0)"
TS="$(date -u -d "$AT" +%Y%m%d%H%M)"
B="$SP/dispatch/briefs/c001-s179-row-a-resume-$TS.md"
if [[ -s "$B" ]] && grep -qx 'Issue: SPL-9101' "$B" && grep -qx "Ask-Topic: $P" "$B" && grep -qx 'Class: bug' "$B" &&
   [[ "$(grep -c '^Ask-Topic:' "$B")" == 1 ]] && grep -q 'Restart card of SPL-9101' "$B" && grep -qx 'Do row a.' "$B"; then
  pass "5a the resume brief: its issue, its topic, the Restart card, the old brief"
else fail "5a brief $B: $(cat "$B" 2>&1) // $out"; fi
ask="$(awk -v p="$P" '/^run ask_put/ && $6 == p { print $3; exit }' "$LOG")"
grep -q "^run ask_put $ask task c-001 $P $P$" "$LOG" && grep -q "^run enqueue $ask bug claude:c001-s179-row-a-resume-$TS $P$" "$LOG" &&
  pass "5b the ask put and queued with SPAWN_PLACE=claude:<slug>-resume-<ts>, its class" || fail "5b: $(grep -E '^run (ask|enq)' "$LOG")"
grep -q "^run enqueue .* feature claude:c001-s179-row-b-resume-$TS $P$" "$LOG" && pass "5c a lane that exited itself on PAUSED, its issue onhold, resumes (R7 W2)" || fail "5c: $(grep enqueue "$LOG")"
grep -qE '^run enqueue .*claude:c-8(06|09|10)-resume' "$LOG" && fail "5h a still running lane re-enqueued: $(grep enqueue "$LOG")" ||
  pass "5h a lane still running is never re-enqueued beside itself"
grep -qP "\tc-809\t" "$TSV" && grep -q 'c-809: ended onhold for the pause but not closed yet' <<<"$out" &&
  pass "5i ended onhold, not closed yet: its row waits" || fail "5i: $(grep c-809 <<<"$out")"
grep -q 'claude:c-802' "$LOG" && fail "5d a done issue was resumed" || pass "5d a done issue: nothing resumed"
[[ "$(n '^send --from c-001 --to c-002@sat --kind note --task dispatch-aaaaaaaa$')" -ge 2 ]] && grep -q '^RESUMED: discussion' "$T/bodies" &&
  pass "5e the dispatch lease holder is told on dispatch-<topic8>" || fail "5e: $(grep c-002 "$LOG")"
left="$(cut -f5 "$TSV" | sort | tr '\n' ' ')"
[[ "$left" != *c-801* && "$left" != *c-802* && "$left" != *c-805* && "$left" != *c-806* && "$left" != *c-810* && "$left" != *c-812* ]] && pass "5f the resumed and dropped rows left paused-lanes.tsv" || fail "5f left: $left"
na="$(n '^run ask_put')"
out="$(run DRY_RUN=0)"
[[ "$(n '^run ask_put')" == "$na" ]] && pass "5g a second run resumes nothing again" || fail "5g: $out"

# 6. the hub does not answer: rc 1, nothing freed or resumed
nc="$(n '^close ')"
out="$(run DRY_RUN=0 LANE_HUB_CMD=false)"; rc=$?
[[ $rc -eq 1 && "$(n '^close ')" == "$nc" && "$out" == *FATAL* ]] && pass "6 a failed hub read frees nothing, rc 1" || fail "6 (rc $rc): $out"

# 7..9: the R7 notes N1..N3 of SPL-6968 (spec 179 row B5), each lane in its
# own spool root, the drain and the resume called directly.
S2="$T/spool2" T2="$S2/dispatch/paused-lanes.tsv"
mkdir -p "$S2"
row2() { jq -nc --arg i "$1" --arg t "$P" --arg at "$AT" '{agent_id: $i, topic: $t, topic_paused_at: $at, topic_paused_by: "HUM-10", branch: ($i + "-br")}'; }
for id in c-901 c-902 c-903 c-904; do
  mkdir -p "$S2/$id/lifetime" && printf '# Lane\n\nAsk-Topic: %s\n' "$P" >"$S2/$id/lifetime/brief.md"
  wt "$id" && echo wip >"$T/wt/$id/wip.txt"
  printf '%s\tclaude\t%%1\t%s\t20261130T000000Z\n' "$id" "$T/wt/$id" >>"$S2/registry.tsv"
done
drain2() { SNIPPET="${2:-}"'spl_paused_seat_drain "$S2" "$ROW" 0 dirty' run S2="$S2" ROW="$(row2 "$1")" PAUSED_DRAIN_MAX_MIN="${3:-15}"; }

# 7. N1: the first snapshot fails (`-` in the row), the drain's last one
# succeeds: the row then holds the good ref. RED CONTROL 7b: without the
# rewrite the row keeps `-`.
touch "$T/wipfail.c-901" "$T/wipfail.c-902"
drain2 c-901 "" 120 >/dev/null; drain2 c-902 "" 120 >/dev/null
[[ "$(awk -F'\t' '$5 == "c-901" { print $8 }' "$T2")" == - ]] && pass "7 a failed first snapshot writes the row with wip -" || fail "7: $(cat "$T2")"
rm -f "$T/wipfail.c-901" "$T/wipfail.c-902"
out="$(drain2 c-901)"
[[ "$(closed c-901)" == 1 && "$(awk -F'\t' '$5 == "c-901" { print $8 }' "$T2")" == refs/heads/wip/c-901-br ]] &&
  pass "7a a later good snapshot replaces the row's wip - (R7 N1)" || fail "7a: $out // $(grep -P '\tc-901\t' "$T2")"
out="$(drain2 c-902 'spl_paused_row_wip_set() { :; }; ')"
[[ "$(closed c-902)" == 1 && "$(awk -F'\t' '$5 == "c-902" { print $8 }' "$T2")" == - ]] &&
  pass "7b RED CONTROL: without the rewrite the row keeps wip -" || fail "7b: $out // $(grep -P '\tc-902\t' "$T2")"
SNIPPET='spl_paused_seat_record "$S2" "$ROW" refs/heads/wip/other' run S2="$S2" ROW="$(row2 c-901)" >/dev/null
[[ "$(awk -F'\t' '$5 == "c-901" { print $8 }' "$T2")" == refs/heads/wip/c-901-br ]] &&
  pass "7c a good ref is never rewritten, only -" || fail "7c: $(grep -P '\tc-901\t' "$T2")"

# 8. N3: past the drain, the issue end fails three runs in a row: ONE last
# snapshot (two in all, with the one at the PAUSED note), the end tried each
# run. RED CONTROL 8b: with the snapped key never read, every run snapshots.
echo SPL-9903 >"$S2/c-903/lifetime/issue"; echo SPL-9904 >"$S2/c-904/lifetime/issue"
touch "$T/issuefail.c-903" "$T/issuefail.c-904"
for _ in 1 2 3; do drain2 c-903 >/dev/null; done
[[ "$(n '^run wip_push c-903$')" == 2 && "$(n '^run lane_issue c-903 end onhold')" == 3 && "$(closed c-903)" == 0 ]] &&
  pass "8 three issue-end retries: one last snapshot, the end tried 3 times (R7 N3)" ||
  fail "8: wip_push $(n '^run wip_push c-903$'), lane_issue $(n '^run lane_issue c-903 '), closed $(closed c-903)"
rm -f "$T/issuefail.c-903"; out="$(drain2 c-903)"
[[ "$(closed c-903)" == 1 && "$(n '^run wip_push c-903$')" == 2 ]] && grep -q 'c-903: its last snapshot is on refs/heads/wip/c-903-br already' <<<"$out" &&
  pass "8a the issue ends: closed on the snapshot it already has" || fail "8a: $out"
for _ in 1 2 3; do drain2 c-904 'spl_paused_seen() { [[ "$1" != snapped ]] || return 1; local d="$PAUSED_SEATS_STATE_DIR" f; f="$d/$1.box-a"; if [[ "${3:-}" == add ]]; then mkdir -p "$d"; echo "$2" >>"$f"; return; fi; grep -qxF -- "$2" "$f" 2>/dev/null; }; ' >/dev/null; done
[[ "$(n '^run wip_push c-904$')" == 4 ]] && pass "8b RED CONTROL: without the check every retry snapshots again (4)" || fail "8b: $(n '^run wip_push c-904$')"
# 8c: the snapshot at the PAUSED note failed (row `-`), then three issue-end
# failures past the drain: the last good snapshot is written to the row at
# once and taken once (R7 N1 of SPL-7022).
mkdir -p "$S2/c-907/lifetime" && printf '# Lane\n\nAsk-Topic: %s\n' "$P" >"$S2/c-907/lifetime/brief.md"
wt c-907 && echo wip >"$T/wt/c-907/wip.txt"
printf 'c-907\tclaude\t%%1\t%s\t20261130T000000Z\n' "$T/wt/c-907" >>"$S2/registry.tsv"
echo SPL-9907 >"$S2/c-907/lifetime/issue"; touch "$T/issuefail.c-907" "$T/wipfail.c-907"
drain2 c-907 "" 120 >/dev/null; rm -f "$T/wipfail.c-907"
for _ in 1 2 3; do drain2 c-907 >/dev/null; done
[[ "$(n '^run wip_push c-907$')" == 2 && "$(awk -F'\t' '$5 == "c-907" { print $8 }' "$T2")" == refs/heads/wip/c-907-br ]] &&
  pass "8c a failed first snapshot, then issue-end retries: one last snapshot, its ref in the row" ||
  fail "8c: wip_push $(n '^run wip_push c-907$'), row $(grep -P '\tc-907\t' "$T2")"

# 9. N2: the topic is live again; c-905 ended onhold for the pause, keeps its
# registry row, and its window is gone. Before PAUSED_DEAD_MAX_MIN: nothing;
# after: ONE blocker, not again on the next runs; a live lane: none.
# RED CONTROL 9b: without spl_paused_lane_dead no blocker is sent.
mkdir -p "$S2/c-905/lifetime" "$S2/c-906/lifetime"
for id in c-905 c-906; do
  printf 'onhold\tdiscussion paused by HUM-10 at %s\tx\n' "$AT" >"$S2/$id/lifetime/issue-end"
  printf '%s\tclaude\t%%1\t/opt\t20261130T000000Z\n' "$id" >>"$S2/registry.tsv"
done
cat >"$T/bin/alive" <<'EOF_ALIVE'
#!/usr/bin/env bash
[ "$1" = c-906 ]
EOF_ALIVE
chmod +x "$T/bin/alive"
line2() { printf '%s\t%s\tSPL-99\tt1\t%s\tclaude:%s\tbug\t-\t-\n' "$AT" "$P" "$1" "$1"; }
res2() { SNIPPET="${2:-}"'spl_paused_lane_resume "$S2" 0 "$LINE"' run S2="$S2" LINE="$(line2 "$1")" PAUSED_SEATS_ALIVE_CMD="$T/bin/alive" PAUSED_DEAD_MAX_MIN=30; }
nb="$(n '^send --from c-001 --to orchestrator --kind blocker')"
out="$(res2 c-905)"; res2 c-906 >/dev/null
DS="$T/state/deadsince.box-a"
[[ "$(n '^send --from c-001 --to orchestrator --kind blocker')" == "$nb" ]] && grep -qP "^c-905\t$P\t$AT\t[0-9]+$" "$DS" && ! grep -q c-906 "$DS" &&
  pass "9 a dead lane under PAUSED_DEAD_MAX_MIN: its first dead time kept, no blocker yet" || fail "9: $out // $(cat "$DS" 2>&1)"
sed -i -E "s/\t[0-9]+$/\t$(( $(date +%s) - 3600 ))/" "$DS"
for _ in 1 2 3; do res2 c-905 >/dev/null; res2 c-906 >/dev/null; done
[[ "$(n '^send --from c-001 --to orchestrator --kind blocker')" == "$((nb + 1))" ]] && grep -q '^\*\*BLOCKER\*\* paused discussion .* lane c-905@box-a, which ended its issue onhold .* no live window or agent process for 60 min' "$T/bodies" &&
  ! grep -q 'lane c-906@box-a' "$T/bodies" && pass "9a past it: ONE blocker for the dead lane over 3 runs, none for the live one (R7 N2)" ||
  fail "9a: $(grep blocker "$LOG") // $(grep -c 'lane c-905@' "$T/bodies")"
rm -f "$T/state/deadblocked.box-a"; nb="$(n '^send --from c-001 --to orchestrator --kind blocker')"
res2 c-905 'spl_paused_lane_dead() { :; }; ' >/dev/null
[[ "$(n '^send --from c-001 --to orchestrator --kind blocker')" == "$nb" ]] &&
  pass "9b RED CONTROL: without the dead-lane check no blocker is sent" || fail "9b: $(grep blocker "$LOG")"
res2 c-905 'spl_paused_lane_alive() { return 0; }; ' >/dev/null
[[ "$(n '^send --from c-001 --to orchestrator --kind blocker')" == "$nb" ]] && ! grep -q c-905 "$DS" &&
  pass "9c a lane alive again: no blocker, its dead time cleared" || fail "9c: $(cat "$DS")"
# 9d: the default liveness read, any vendor: a grok lane with its window and
# its process (a fake proc root) is alive. RED CONTROL 9e: with
# ROTATE_CLI_KINDS=claude (the old reading) it reads dead (R7 W1 of SPL-7022).
mkdir -p "$T/proc/4711" && echo grok >"$T/proc/4711/comm" && printf 'SPOOL_AGENT_ID=g-908\0HOME=/x\0' >"$T/proc/4711/environ"
printf 'grok\0' >"$T/proc/4711/cmdline"
alive2() { SNIPPET='spl_paused_lane_alive g-908; echo rc=$?' run LEASE_PROC_ROOT="$T/proc" PAUSED_SEATS_LIVE='["g-908"]' "$@"; }
[[ "$(alive2)" == *rc=0* ]] && pass "9d a live grok lane reads alive" || fail "9d: $(alive2)"
[[ "$(alive2 ROTATE_CLI_KINDS=claude)" == *rc=1* ]] && pass "9e RED CONTROL: claude-only, the grok lane reads dead" || fail "9e: $(alive2 ROTATE_CLI_KINDS=claude)"
out="$(SNIPPET='spl_paused_lane_alive g-908; echo rc=$?' run LEASE_PROC_ROOT="$T/proc" PAUSED_SEATS_LIVE='["c-001"]')"
[[ "$out" == *rc=1* ]] && pass "9f no window of it: dead" || fail "9f: $out"
for v in abc 1x 0 1441; do
  out="$(run DRY_RUN=0 PAUSED_DEAD_MAX_MIN="$v")"; rc=$?
  [[ $rc -eq 1 && "$out" == *"FATAL PAUSED_DEAD_MAX_MIN must be 1..1440 minutes, got $v"* ]] &&
    pass "9g PAUSED_DEAD_MAX_MIN=$v refused (R7 W2 of SPL-7022)" || fail "9g $v (rc $rc): $out"
done

# 10. the rotation, the restart and the watchdog takeover skip a lane bound
# to the paused topic; RED CONTROL: the check answering "not paused"
IN_ORC_RUN="$RUN_ROT"
echo "$P" >"$T/paused"
brief c-811 $'# Lane\n\nAsk-Topic: '"$P"
ROT='spl_rotate_human_hold() { :; }; spl_lane_rotate_ctx_open() { return 1; }; spl_lane_rotate_limit() { :; }
  spl_lane_rotate_warn() { :; }; spl_lane_rotate_recent() { :; }; spl_lane_rotate_accepted() { return 1; }
  spl_rotate_stalled() { :; }; spl_lane_rotate_busy() { :; }; spl_lane_rotate_workdir() { :; }; spl_lane_rotate_login_ok() { :; }
  spl_lane_rotate_say() { echo "SAY $2"; }; spl_lane_rotate_start() { echo "START $1"; }
  declare -A LR_LIMIT=(); LR_ROLE_ROT=""; LR_ROLES=" "; LR_INFLIGHT=" "; LR_SLOTS=1; LR_K=0
  ROTATE_LANE_WARN_AGE=10 ROTATE_LANE_MAX_AGE=100000 ROTATE_LANE_CAP=1 ROTATE_LANE_SLOT=10'
out="$(SNIPPET="$ROT; spl_lane_rotate_consider c-811 claude 4242 50000 %1 1" run)"
[[ "$out" == *"SAY SKIP c-811: topic aaaaaaaa paused by HUM-10 since $AT"* && "$out" != *START* ]] &&
  pass "10a lane-rotate: SKIP, no successor on a paused topic" || fail "10a: $out"
out="$(SNIPPET="$ROT; spl_lane_rotate_paused() { return 1; }; spl_lane_rotate_consider c-811 claude 4242 50000 %1 1" run)"
[[ "$out" == *"START c-811"* ]] && pass "10b RED CONTROL: without the check lane-rotate starts a successor" || fail "10b: $out"
nh="$(n '^hub ')"
out="$(SNIPPET="$ROT; spl_lane_rotate_consider c-811 claude 4242 5 %1 1" run)"
[[ -z "$out" && "$(n '^hub ')" == "$nh" ]] && pass "10c a lane under the warn age reads no pause (no hub read)" || fail "10c: $out"
RST='spl_lane_restart_log() { echo "LOG $2 $3 $4"; }; spl_rotate_pids() { :; }; id=c-811'
out="$(SNIPPET="$RST; spl_lane_restart_gate rid-1; echo rc=\$?" run)"
[[ "$out" == *"LOG GATE FAIL topic aaaaaaaa is paused (by HUM-10 since $AT); end onhold instead"* && "$out" == *rc=1* ]] &&
  pass "10d lane-restart: GATE FAIL on a paused topic" || fail "10d: $out"
out="$(SNIPPET="$RST; spl_paused_lane_why() { return 1; }; spl_lane_restart_gate rid-1; echo rc=\$?" run)"
[[ "$out" == *"no live claude carries c-811"* ]] && pass "10e RED CONTROL: without the check the restart gate goes on" || fail "10e: $out"
WDT='WD_DIR='"$T"'/wd; spl_wd_ps() { :; }; spl_wd_tmux_lists() { :; }; spl_wd_agents() { printf "%s\t4242\t%%1\n" "$WDT_ID"; }
  spl_wd_log() { :; }; spl_wd_gather() { :; }; spl_wd_skip() { echo stub-skip; }'
out="$(SNIPPET="$WDT; WDT_ID=c-811; spl_wdt_gate c-811 S1 0; echo rc=\$?" run)"
[[ "$out" == *"REFUSED c-811: topic aaaaaaaa paused by HUM-10 since $AT: it ends onhold, never taken over"* && "$out" == *rc=4* ]] &&
  pass "10f wd takeover: refused (exit 4) on a paused topic" || fail "10f: $out"
out="$(SNIPPET="$WDT; WDT_ID=c-001; spl_wdt_gate c-001 S1 0; echo rc=\$?" run)"
[[ "$out" == *"REFUSED c-001: stub-skip"* ]] && pass "10g a role seat is never held by a pause" || fail "10g: $out"
out="$(SNIPPET="$WDT; WDT_ID=c-811; spl_paused_lane_why() { return 1; }; spl_wdt_gate c-811 S1 0; echo rc=\$?" run)"
[[ "$out" == *"REFUSED c-811: stub-skip"* ]] && pass "10h RED CONTROL: without the check the takeover goes on" || fail "10h: $out"
: >"$T/paused"
out="$(SNIPPET="$ROT; spl_lane_rotate_consider c-811 claude 4242 50000 %1 1" run)"
[[ "$out" == *"START c-811"* ]] && pass "10i a live topic rotates as before" || fail "10i: $out"


# 11. SPL-7068 Fix 2: PAUSED send logs the real error, prints PAUSED sent ONLY
# when a msg_id is returned, retries every run until delivered, accepts
# delivered-no-poke (rc 5..7) with msg_id, and works with real spool-send.sh.
IN_ORC_RUN="$RUN_BASE"
S3="$T/spool3"
mkdir -p "$S3/c-911/lifetime" "$S3/c-911/inbox" "$S3/c-911/outbox" "$S3/c-001/outbox"
mkdir -p "$S3/c-912/lifetime" "$S3/c-913/lifetime" "$S3/c-914/lifetime" "$S3/c-914/inbox" "$S3/c-914/outbox"
for id in c-911 c-912 c-913 c-914; do
  printf '# Lane\n\nAsk-Topic: %s\n' "$P" >"$S3/$id/lifetime/brief.md"
  wt "$id" && echo wip >"$T/wt/$id/wip.txt"
  printf '%s\tclaude\t%%1\t%s\t20261130T000000Z\n' "$id" "$T/wt/$id" >>"$S3/registry.tsv"
done
AT_NOW="$(date -u -d '-2 min' +%Y-%m-%dT%H:%M:%SZ)"
row3() { jq -nc --arg i "$1" --arg t "$P" --arg at "$AT_NOW" '{agent_id: $i, topic: $t, topic_paused_at: $at, topic_paused_by: "HUM-10", branch: ($i + "-br")}'; }
cat >"$T/bin/send-fail" <<'EOF_SF'
#!/usr/bin/env bash
echo "ERROR: --from c-001 refused by real-error-marker" >&2
exit 10
EOF_SF
cat >"$T/bin/send-nomsgid" <<'EOF_SN'
#!/usr/bin/env bash
echo "poke: nothing"
exit 0
EOF_SN
cat >"$T/bin/send-rc6" <<EOF_S6
#!/usr/bin/env bash
echo "send-rc6 \$*" >>"$LOG"
echo '{"delivery":"local","msg_id":"66666666-2222-4333-8444-555555555555","task_id":"dispatch-aaaaaaaa","ts":"2026-12-01T10:00:00Z"}'
echo "poke: refused - unsent text in pane" >&2
exit 6
EOF_S6
chmod +x "$T/bin/send-fail" "$T/bin/send-nomsgid" "$T/bin/send-rc6"
drain3() { SNIPPET='spl_paused_seat_drain "$S3" "$ROW" 0 dirty' run SPOOL_ROOT="$S3" S3="$S3" ROW="$(row3 "$1")" PAUSED_DRAIN_MAX_MIN=15 "${@:2}"; }

# 11a. failing send: logs real stderr + rc, prints PAUSED NOT sent (never PAUSED sent)
out="$(drain3 c-911 PAUSED_SEATS_SEND="$T/bin/send-fail")"
if grep -q 'was not sent (rc 10, from c-001): ERROR: --from c-001 refused by real-error-marker' <<<"$out" &&
   grep -q 'DRAIN c-911 .*PAUSED NOT sent (retries next run)' <<<"$out" &&
   ! grep -q 'PAUSED sent' <<<"$out"; then
  pass "11a failed PAUSED send logs real error and prints PAUSED NOT sent (never PAUSED sent)"
else fail "11a: $out"; fi

# 11b. retry on next run succeeds with msg_id without re-running wip_push; third run is silent
nw="$(n '^run wip_push c-911$')"
out="$(drain3 c-911)"
ns_before="$(n '^send --from c-001 --to c-911 ')"
out2="$(drain3 c-911)"
if grep -q 'DRAIN c-911 .*PAUSED sent (msg_id 11111111)' <<<"$out" && [[ "$(n '^run wip_push c-911$')" == "$nw" ]] &&
   [[ "$(n '^send --from c-001 --to c-911 ')" == "$ns_before" ]]; then
  pass "11b retry succeeds with msg_id (no duplicate wip_push), then deduplicates"
else fail "11b: wip $(n '^run wip_push c-911$') vs $nw, send $(n '^send --from c-001 --to c-911 ') vs $ns_before // $out // $out2"; fi

# 11c. rc 0 with no msg_id is NOT treated as sent
out="$(drain3 c-912 PAUSED_SEATS_SEND="$T/bin/send-nomsgid")"
if grep -q 'was not sent (rc 0, from c-001):' <<<"$out" && grep -q 'PAUSED NOT sent' <<<"$out" && ! grep -q 'PAUSED sent' <<<"$out"; then
  pass "11c rc 0 without JSON msg_id is NOT treated as sent"
else fail "11c: $out"; fi

# 11d. rc 6 (delivered to inbox, pane poke refused) WITH msg_id counts as sent and does not resend
out="$(drain3 c-913 PAUSED_SEATS_SEND="$T/bin/send-rc6")"
out2="$(drain3 c-913 PAUSED_SEATS_SEND="$T/bin/send-rc6")"
if grep -q 'delivered (msg_id 66666666), pane poke skipped/refused (rc 6)' <<<"$out" &&
   grep -q 'DRAIN c-913 .*PAUSED sent (msg_id 66666666)' <<<"$out" &&
   [[ "$(n '^send-rc6 ')" == 1 ]]; then
  pass "11d rc 6 with msg_id counts as delivered (PAUSED sent) and is not resent"
else fail "11d: count=$(n '^send-rc6 ') // $out // $out2"; fi

# 11e. real spool-send.sh same-box send to dispatch-aaaaaaaa delivers into inbox
# (hermetic SPOOL_BIN stub when the spool binary is absent on CI runners)
cat >"$T/bin/fake-spool" <<'EOF_FSP'
#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == "send" ]] || { echo "unexpected cmd: ${1:-}" >&2; exit 2; }
shift
f="" to="" k="" t="" b=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) f="$2"; shift 2 ;;
    --to) to="$2"; shift 2 ;;
    --kind) k="$2"; shift 2 ;;
    --task) t="$2"; shift 2 ;;
    --body) b="$2"; shift 2 ;;
    *) shift ;;
  esac
done
mid="eeeeeeee-1111-4222-8333-444444444444"
mkdir -p "$SPOOL_ROOT/$to/inbox"
jq -nc --arg mid "$mid" --arg f "$f" --arg to "$to" --arg k "$k" --arg t "$t" --arg b "$b"   '{v:1,msg_id:$mid,task_id:$t,ts:"2026-12-02T10:00:00Z",from:$f,to:$to,kind:$k,body:$b,files:[]}'   >"$SPOOL_ROOT/$to/inbox/$mid.json"
jq -nc --arg mid "$mid" --arg t "$t" '{delivery:"local",msg_id:$mid,task_id:$t,ts:"2026-12-02T10:00:00Z"}'
EOF_FSP
chmod +x "$T/bin/fake-spool"
out="$(SPOOL_TEST=1 SPOOL_BIN="$T/bin/fake-spool" drain3 c-914 PAUSED_SEATS_SEND="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-send.sh")"
if grep -q 'DRAIN c-914 .*PAUSED sent (msg_id [0-9a-f]\{8\})' <<<"$out" &&
   grep -q '"body": *"PAUSED: discussion' "$S3/c-914/inbox"/*.json 2>/dev/null; then
  pass "11e real spool-send.sh same-box send delivers PAUSED into inbox with msg_id"
else fail "11e: $out // $(ls -la "$S3/c-914/inbox" 2>&1)"; fi
# 11f. Regression for live Cause 2 root cause: when SPL_SPOOL is set (as spl_lane_init
# sets it in production), spl_paused_send must pass SPOOL_BIN via env (not as a
# parameter expansion in command position, which failed with rc 127).
rm -f "$S3/c-914/inbox"/*.json
out="$(SPOOL_TEST=1 SPL_SPOOL="$T/bin/fake-spool" drain3 c-914 PAUSED_SEATS_STATE_DIR="$T/st11f" PAUSED_SEATS_SEND="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-send.sh")"
if grep -q 'DRAIN c-914 .*PAUSED sent (msg_id [0-9a-f]\{8\})' <<<"$out" &&
   ! grep -q 'was not sent' <<<"$out" &&
   grep -q '"body": *"PAUSED: discussion' "$S3/c-914/inbox"/*.json 2>/dev/null; then
  pass "11f real spool-send.sh with SPL_SPOOL set passes SPOOL_BIN via env (no rc 127)"
else fail "11f: $out"; fi

# 12. SPL-7068 Fix 3: busy test ignores long-lived MCP servers (@playwright/mcp,
# spool-mcp.sh, spool mcp, spool mcp-gcp-alerts) and counts pushes, pre-pushes,
# tests and builds. RED CONTROL 12b: with ROTATE_LANE_IGNORE_RE="" @playwright/mcp
# reads busy.
P12="$T/proc12"
mkdir -p "$P12/1000" "$P12/1001" "$P12/1002" "$P12/1003" "$P12/1004" "$P12/1005" "$P12/1006"
mkproc() {  # PID PPID COMM CMDLINE...
  local pid="$1"
  mkdir -p "$P12/$pid"
  printf '%s (%s) S %s 1\n' "$pid" "$3" "$2" >"$P12/$pid/stat"
  printf '%s\n' "$3" >"$P12/$pid/comm"
  printf 'SPOOL_AGENT_ID=c-915\0HOME=/x\0' >"$P12/$pid/environ"
  shift 3
  printf '%s\0' "$@" >"$P12/$pid/cmdline"
}
mkproc 1000 1 claude claude --dangerously-skip-permissions
mkproc 1001 1000 npm npm exec @playwright/mcp@0.0.79 --headless
mkproc 1002 1001 node node /srv/agent/.npm/_npx/1/node_modules/@playwright/mcp/cli.js
mkproc 1003 1002 chrome /usr/bin/chromium --headless playwright-child
mkproc 1004 1000 bash bash /srv/agent/.local/share/csi-spl/mcp/spool-mcp.sh --serve --as c-915 prd box
mkproc 1005 1004 spool /srv/agent/.local/share/csi-spl/mcp/spool mcp --as c-915 --desks /d
mkproc 1006 1000 spool /srv/agent/.local/share/csi-spl/gcp-alerts-mcp/spool mcp-gcp-alerts --org csi
busy12() { SNIPPET='spl_paused_seat_busy "$S3" c-915 ""' run S3="$S3" PAUSED_SEATS_BUSY_CMD="" LEASE_PROC_ROOT="$P12" "$@"; }
out="$(busy12)"
[[ -z "$out" ]] && pass "12a @playwright/mcp (+ children), spool-mcp.sh, spool mcp and spool mcp-gcp-alerts read idle" || fail "12a: $out"
out="$(busy12 ROTATE_LANE_IGNORE_RE="")"
[[ "$out" == *"running 'npm exec @playwright/mcp@0.0.79"* ]] &&
  pass "12b RED CONTROL: without ROTATE_LANE_IGNORE_RE, @playwright/mcp reads busy" || fail "12b: $out"
for cmd in "npx playwright test" "do_check_pre_push" "git push origin HEAD:master" "go test ./..." "go build ./..." "pnpm run build"; do
  rm -rf "$P12/1099"
  # shellcheck disable=SC2086
  mkproc 1099 1000 sh $cmd
  out="$(busy12)"
  [[ "$out" == running* ]] && pass "12c real work '$cmd' still reads busy" || fail "12c '$cmd': $out"
done
rm -rf "$P12/1099"


# 13. SPL-7068 Fix 4: rotation and restart seeds read `spool lane --paused
# --topic <Ask-Topic>` and tell the lane "topic paused: snapshot, then /exit-clean".
IN_ORC_RUN="$RUN_ROT"
echo "$P" >"$T/paused"
SEED_ROT='ROTATE_BOX=box-a ROTATE_RID=20261202T1400Z-c-811 ROTATE_HANDOFF='"$T"'/h13.md ROTATE_ACK_TIMEOUT=900
  spl_work_window_seed_line() { :; }
  spl_lane_rotate_seed c-811 "'"$T"'/seed13.md"; cat "'"$T"'/seed13.md"'
out="$(SNIPPET="$SEED_ROT" run)"
a13="$(grep -n '^## Topic paused: snapshot, then /exit-clean' <<<"$out" | cut -d: -f1)"
b13="$(grep -n '^4\. Then continue the task' <<<"$out" | cut -d: -f1)"
if [[ -n "$a13" && -n "$b13" ]] && (( a13 < b13 )) && grep -q 'topic paused: snapshot, then /exit-clean' <<<"$out"; then
  pass "13a rotation seed injects 'topic paused: snapshot, then /exit-clean' before step 4"
else fail "13a rotation seed (a=$a13 b=$b13): $out"; fi
SEED_ARS='ROTATE_BOX=box-a ARS_SEAT="" ARS_CAUSE=planned ARS_EV=x ARS_N=1 REBIRTH_MAX=3 TASK_RESTART_MAX=3
  spl_work_window_seed_line() { :; }
  : >"'"$T"'/h13.md"
  spl_ars_seed_text c-811 rid13 20261202T1400Z "'"$T"'/h13.md" "'"$SP"'/c-811/lifetime/brief.md" 0 1'
out="$(SNIPPET="$SEED_ARS" run)"
grep -q '^## Topic paused: snapshot, then /exit-clean' <<<"$out" && grep -q 'topic paused: snapshot, then /exit-clean' <<<"$out" &&
  pass "13b restart seed injects 'topic paused: snapshot, then /exit-clean'" || fail "13b restart seed: $out"
# 13c. RED CONTROL: when topic is live, neither seed carries the paused backstop
: >"$T/paused"
out_r="$(SNIPPET="$SEED_ROT" run)"; out_a="$(SNIPPET="$SEED_ARS" run)"
if ! grep -q 'Topic paused' <<<"$out_r" && ! grep -q 'Topic paused' <<<"$out_a"; then
  pass "13c RED CONTROL: live topic puts no Topic paused section in rotation or restart seed"
else fail "13c live topic: rot=$(grep 'Topic paused' <<<"$out_r") ars=$(grep 'Topic paused' <<<"$out_a")"; fi
# 13d. role seat never gets Topic paused in its seed
echo "$P" >"$T/paused"
out_c="$(SNIPPET='spl_paused_topic_seed_line c-001 "'"$SP"'/c-001/lifetime/brief.md"' run)"
[[ -z "$out_c" ]] && pass "13d role seat never gets Topic paused seed line" || fail "13d role seat: $out_c"
IN_ORC_RUN="$RUN_BASE"

# 14. SPL-7146: a resume whose enqueue is refused logs the action's own
# FATAL reason, not the run wrapper's "FATAL Command ... failed at line N"
# (n=14 runs on 2026-12-03 logged only that line). RED CONTROL 14b: with
# the old `tail -1` the warning carries the wrapper's line only.
cat >"$T/bin/run-enqfail" <<EOF_ENQ
#!/usr/bin/env bash
if [ "\$2" = do_spl_spawn_enqueue ]; then
  echo "[INFO] ask x: checking its brief"
  echo "[FATAL] ask 5ca1ab1e not queued: SPAWN_AFTER slug-far is no known row slug"
  echo "FATAL Command 'do_spl_spawn_enqueue' failed at line 185 with status 1."
  exit 1
fi
exec "$T/bin/run" "\$@"
EOF_ENQ
chmod +x "$T/bin/run-enqfail"
: >"$T/paused"
L14="$AT"$'\t'"$P"$'\t'SPL-9140$'\t't1$'\t'c-940$'\t'claude:c001-s7146-row$'\t'bug$'\t'-$'\t'-
res14() { SNIPPET="${1:-}"'spl_paused_lane_resume "$S14" 0 "$L14"' run S14="$SP" L14="$L14" PAUSED_SEATS_RUN="$T/bin/run-enqfail"; }
out="$(res14)"
[[ "$out" == *"WARN c-940: the resume lane was not enqueued: [FATAL] ask 5ca1ab1e not queued: SPAWN_AFTER slug-far is no known row slug"* &&
   "$out" != *"not enqueued: FATAL Command"* ]] &&
  pass "14a a refused resume enqueue: the warning carries the action's own FATAL reason" || fail "14a: $out"
out="$(res14 'spl_paused_why() { tail -1 <<<"$1"; }; ')"
[[ "$out" == *"not enqueued: FATAL Command 'do_spl_spawn_enqueue' failed at line 185"* ]] &&
  pass "14b RED CONTROL: the old last line is the wrapper's, the reason lost" || fail "14b: $out"
why14() { SNIPPET='spl_paused_why "$O14"' run O14="$1"; }
[[ "$(why14 $'[INFO] a\n[WARN] the hub said no\nFATAL Command \'do_spl_ask_put\' failed at line 9 with status 1.')" == '[WARN] the hub said no' ]] &&
  pass "14c no FATAL of its own: the last line before the wrapper's" || fail "14c: $(why14 $'[INFO] a\n[WARN] the hub said no\nFATAL Command \'do_spl_ask_put\' failed at line 9 with status 1.')"
# R7 a-336 W1: the wrapper's two lines (run.sh), compact and full log mode
W14=$'[INFO] start\n[WARN] the hub did not take the queue of ask 5ca1ab1e: 503\nERROR Action failed with status 1\nFATAL Command \'do_spl_spawn_enqueue\' failed at line 185 with status 1.'
[[ "$(why14 "$W14")" == '[WARN] the hub did not take the queue of ask 5ca1ab1e: 503' ]] &&
  pass "14e no FATAL of its own, both wrapper lines: the WARN before them (R7 W1)" || fail "14e: $(why14 "$W14")"
W14=$'[INFO] start\n[WARN] the hub said 503\n \u274c [NOK]  [ERROR] 2026-12-03 11:00:00 CET [csi-spl-orc][@box] [42] Action failed with status 1\n \U0001f4a3 [FATAL]  [FATAL] 2026-12-03 11:00:00 CET [csi-spl-orc][@box] [42] Command \'do_spl_ask_put\' failed at line 185 with status 1.'
[[ "$(why14 "$W14")" == '[WARN] the hub said 503' ]] &&
  pass "14f full log mode, the time and tags between FATAL and Command: the WARN before them (R7 W1)" || fail "14f: $(why14 "$W14")"
W14=$'[FATAL] 2026-12-03 11:00:00 CET [x] ask 5ca1ab1e not queued: the reason\n[ERROR] 2026-12-03 11:00:00 CET [x] Action failed with status 1\n[FATAL] 2026-12-03 11:00:00 CET [x] Command \'do_spl_spawn_enqueue\' failed at line 185 with status 1.'
[[ "$(why14 "$W14")" == *'ask 5ca1ab1e not queued: the reason' ]] &&
  pass "14g full log mode with the action's own FATAL: that line" || fail "14g: $(why14 "$W14")"
[[ "$(why14 'FATAL Command do_x failed at line 1 with status 1')" == 'FATAL Command do_x failed at line 1 with status 1' ]] &&
  pass "14d the wrapper's line alone: it is all there is, kept" || fail "14d: $(why14 'FATAL Command do_x failed at line 1 with status 1')"

# 14h. SPL-9351: the hub parked the resume row: told as PARKED, its row dropped
source "$TEST_DIR/parked-line.inc.sh"
W14="its discussion $P is archived: parked until it is unarchived"
A14="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-paused-resume:" + sys.argv[1]))' "c-940/$P/$AT")"
printf '#!/usr/bin/env bash\n"%s/bin/run" "$@" || exit\n[ "$2" != do_spl_spawn_enqueue ] || cat "%s/parked14"\n' "$T" "$T" >"$T/bin/run-parked"; chmod +x "$T/bin/run-parked"
for m in compact full queued; do
  printf '%s\n' "$L14" >>"$TSV"; : >"$T/bodies"
  if [[ $m == queued ]]; then echo "OK ask ${A14:0:8} queued (bug): position 1 of 1" >"$T/parked14"; else parked_line "$A14" "$W14" claude:c001-s7146-row-resume-1 "$m" >"$T/parked14"; fi
  out="$(SNIPPET='spl_paused_lane_resume "$S14" 0 "$L14"' run S14="$SP" L14="$L14" PAUSED_SEATS_RUN="$T/bin/run-parked")"
  grep -qF "$L14" "$TSV" && fail "14h $m: its row stays, the next run enqueues it again"
  if [[ $m == queued ]]; then
    grep -q "^RESUMED: discussion $P is live again; lane c-940 .* is re-enqueued as claude:" "$T/bodies" && grep -q "RESUMED c-940 as" <<<"$out" && ! grep -q PARKED "$T/bodies" &&
      pass "14h control: a queued resume is told as before" || fail "14h queued: $out | $(cat "$T/bodies")"
  else
    grep -qF "PARKED, not in the queue: $W14. It starts only" "$T/bodies" && grep -qF "(ask ${A14:0:8}, class bug" "$T/bodies" && ! grep -qE 'RESUMED|re-enqueued' <<<"$out$(cat "$T/bodies")" &&
      grep -qF "PARKED c-940, not queued, as claude:" <<<"$out" && pass "14h a resume the hub parked ($m log): PARKED with the reason and the ask, its row dropped" || fail "14h $m: $out | $(cat "$T/bodies")"
  fi
done

# 15. SPL-7169: an R7 review seat's Ask-Topic: is its review ask's task, its
# Topic:/Discussion: the reviewed topic. Bound to any of them, it is drained
# (a-313 was skipped: "its brief binds it to 61f0fd95"). A brief that names
# no paused topic on any line is still skipped. RED CONTROL: with the old
# reading (Ask-Topic:, else the first Task:/Topic:/Discussion: line) 15a skips.
echo "$P" >"$T/paused"
O15="bbbbbbbb-0000-4000-8000-000000000014"
brief c-815 $'# Lane brief: R7 review of row a\n\nTopic: '"$P"$'\nDiscussion: '"$P"$'\nAsk-Topic: '"$O15"
brief c-816 $'# Lane brief: R7 review elsewhere\n\nTopic: cccccccc-0000-4000-8000-000000000016\nDiscussion: cccccccc-0000-4000-8000-000000000016\nAsk-Topic: '"$O15"
row15() { jq -nc --arg a "$1" --arg t "$P" --arg at "$AT" '{agent_id: $a, topic: $t, topic_paused_at: $at}'; }
verdict15() { SNIPPET="spl_paused_seat_verdict $(printf '%q' "$SP") $(printf '%q' "$(row15 "$1")") '[\"c-815\",\"c-816\"]'" run; }
out="$(verdict15 c-815)"
[[ "$out" == free ]] && pass "15a R7 seat, Ask-Topic: <ask>, Topic: <paused>: freed at a safe point" || fail "15a c-815: $out"
out="$(verdict15 c-816)"
[[ "$out" == skip*"binds it to bbbbbbbb-0000-4000-8000-000000000014 cccccccc-0000-4000-8000-000000000016, not to the paused topic" ]] &&
  pass "15b a brief naming no paused topic on any line: skipped" || fail "15b c-816: $out"
out="$(SNIPPET='spl_paused_lane_why c-815' run SPOOL_ROOT="$SP")"
[[ "$out" == "topic aaaaaaaa paused by HUM-10 since $AT" ]] && pass "15c the rotation/restart check finds the reviewed topic paused" || fail "15c: $out"
out="$(SNIPPET='spl_paused_lane_why c-816' run SPOOL_ROOT="$SP")"; rc=$?
[[ $rc -ne 0 && -z "$out" ]] && pass "15d no paused topic on any line: not paused" || fail "15d rc $rc: $out"

# 16. SPL-7187 (owner HUM-10, t1 8ed88c16: "after that the agent to be simply
# sent with a stop process", "let's put 17 minutes", "configurable in the
# workspace settings level"): the stop time is the row's pause_stop_after_min
# (the paused topic's workspace); the pause was 60 min ago (the clock).
#   c-961 push RUNNING, row 30       -> STOPPED (TERM + CONT), then closed
#   c-962 pre-push, a stubborn group -> the stubborn group KILLed after the grace
#   c-963 every snapshot fails       -> STOPPED and closed, ONE blocker: lost work
#   c-964 row 90                     -> at 60 min still drains, nothing signalled
#   c-965 row 30, env 120            -> STOPPED: the workspace's value wins
# RED CONTROL 16f: with spl_paused_seat_stop a no-op (the old drain, which
# never cut a push) c-966 with a push in flight is closed but never signalled.
#   c-967 frozen by the Pause click (a `stopped` paused-sigstop record of
#         this pause)                -> STOPPED, its record `gone` (no SIGCONT on Resume)
#   c-968 a record of ANOTHER pause  -> STOPPED, that record left as is
# 16k RED CONTROL (R7 c-387 W1): the stop bound to SPL-7186's
# spl_paused_signal (STOP|CONT PGID PID; every orc file is sourced) sends
# nothing; the renamed spl_paused_stop_signal does (16a).
S16="$T/spool16" T16="$S16/dispatch/paused-lanes.tsv"
mkdir -p "$S16"
for id in c-961 c-962 c-963 c-964 c-965 c-966 c-967 c-968; do
  mkdir -p "$S16/$id/lifetime" && printf '# Lane\n\nAsk-Topic: %s\n' "$P" >"$S16/$id/lifetime/brief.md"
  wt "$id" && echo wip >"$T/wt/$id/wip.txt"
  printf '%s\tclaude\t%%1\t%s\t20261130T000000Z\n' "$id" "$T/wt/$id" >>"$S16/registry.tsv"
  pg "$id" "5${id#c-}" lane-user
done
pg c-962 5962 lane-user 5972 lane-user; touch "$T/stubborn.5972"
touch "$T/wipfail.c-963"
cat >"$T/bin/busy16" <<'EOF_B16'
#!/usr/bin/env bash
case "$1" in c-961|c-966) echo "its push is RUNNING (x/status)" ;; c-962) echo "running 'do_check_pre_push'" ;; esac
EOF_B16
chmod +x "$T/bin/busy16"
row16() { jq -nc --arg i "$1" --arg t "$P" --arg at "$AT" --argjson m "$2" '{agent_id: $i, topic: $t, topic_paused_at: $at, topic_paused_by: "HUM-10", branch: ($i + "-br"), pause_stop_after_min: $m}'; }
drain16() { SNIPPET="${4:-}"'spl_paused_seat_drain "$S16" "$ROW" 0 "$WHY"' run SPOOL_ROOT="$S16" S16="$S16" ROW="$(row16 "$1" "$2")" WHY="$("$T/bin/busy16" "$1")" \
  PAUSED_SEATS_BUSY_CMD="$T/bin/busy16" PAUSED_DRAIN_MAX_MIN="${3:-15}"; }
out="$(drain16 c-961 30)"
if [[ "$(closed c-961)" == 1 && "$(n '^kill TERM 5961 lane-user$')" == 1 && "$(n '^kill CONT 5961 lane-user$')" == 1 && "$(n '^kill KILL 5961')" == 0 ]] &&
   grep -q '^STOPPED c-961 (30 min after the pause): SIGTERM to process group(s) 5961$' <<<"$out" &&
   [[ "$(grep -nE '^(run wip_push c-961|kill TERM 5961|run lane_issue c-961|close --agent c-961)' "$LOG" | sed -E 's/^[0-9]+:([a-z]+ [-a-z_A-Z]+).*/\1/' | paste -sd,)" == "run wip_push,run wip_push,kill TERM,close --agent" ]]; then
  pass "16a a push in flight at the workspace's 30 min: snapshot, SIGTERM + SIGCONT, closed"
else fail "16a c-961: $out // $(grep -E 'c-961|5961' "$LOG")"; fi
out="$(drain16 c-962 30 15 'PAUSED_STOP_GRACE_S=0; ')"
[[ "$(n '^kill TERM 5962 lane-user$')" == 1 && "$(n '^kill TERM 5972 lane-user$')" == 1 && "$(n '^kill KILL 5972 lane-user$')" == 1 && "$(n '^kill KILL 5962')" == 0 && "$(closed c-962)" == 1 ]] &&
  grep -q '^STOPPED c-962 (30 min after the pause): SIGTERM to process group(s) 5962 5972, SIGKILL to 5972 after 0s$' <<<"$out" &&
  pass "16b a pre-push in flight: every group TERMed, the one still alive after the grace KILLed" || fail "16b c-962: $out // $(grep -E '59[67]2' "$LOG")"
nb="$(n '^send --from c-001 --to orchestrator --kind blocker --task paused-seats-free$')"
out="$(drain16 c-963 30)"
if [[ "$(closed c-963)" == 1 && "$(n '^kill TERM 5963 lane-user$')" == 1 && "$(n '^send --from c-001 --to orchestrator --kind blocker --task paused-seats-free$')" == "$((nb + 1))" ]] &&
   grep -q 'lane c-963@box-a still ran 30 min after the pause () and its last wip snapshot failed\. It is STOPPED and closed anyway (SPL-7187)\. Not saved: 1 changed and 0 unpushed commit(s) in .*/wt/c-963 since the pause (no snapshot)\.' "$T/bodies" &&
   [[ "$(awk -F'\t' '$5 == "c-963" { print $8 }' "$T16")" == - ]]; then
  pass "16c every snapshot failed: stopped and closed anyway, ONE blocker naming the lost work, row wip -"
else fail "16c c-963: $out // $(grep -E 'c-963|5963' "$LOG") // $(grep c-963 "$T/bodies")"; fi
out="$(drain16 c-963 30)"
[[ "$(n '^send --from c-001 --to orchestrator --kind blocker')" == "$((nb + 1))" ]] && pass "16d the lost-work blocker is not sent again" || fail "16d: $(grep blocker "$LOG")"
out="$(drain16 c-964 90)"
[[ "$(closed c-964)" == 0 && "$(n '^kill [A-Z]* 5964')" == 0 ]] && grep -q '^DRAIN c-964 .*the stop at 90 min$' <<<"$out" &&
  pass "16e the clock: 60 min into a 90 min stop time, still draining, nothing signalled" || fail "16e c-964: $out"
out="$(drain16 c-965 30 120)"
[[ "$(closed c-965)" == 1 && "$(n '^kill TERM 5965 lane-user$')" == 1 ]] && pass "16g the workspace's 30 beats PAUSED_DRAIN_MAX_MIN=120" || fail "16g c-965: $out"
out="$(drain16 c-966 30 15 'spl_paused_seat_stop() { :; }; ')"
[[ "$(closed c-966)" == 1 && "$(n '^kill [A-Z]* 5966')" == 0 ]] &&
  pass "16f RED CONTROL: without the stop a push in flight is never signalled (16a goes red)" || fail "16f: $(grep -E '5966|c-966' "$LOG")"
rec16() { printf 'stopped\t5%s\t99\t5%s\t%s\t%s\t%s\tclick\n' "${1#c-}" "${1#c-}" "$AT" "$P" "$2" >"$S16/$1/lifetime/paused-sigstop"; }
rec16 c-967 "$AT"; rec16 c-968 2026-01-01T00:00:00Z
out="$(drain16 c-967 30)"
[[ "$(closed c-967)" == 1 && "$(n '^kill TERM 5967 lane-user$')" == 1 && "$(cut -f1 "$S16/c-967/lifetime/paused-sigstop")" == gone ]] &&
  grep -q $'\tstopped 30 min after the pause at .* (SPL-7187)$' "$S16/c-967/lifetime/paused-sigstop" &&
  pass "16j a lane the Pause click froze: TERM + CONT, then its paused-sigstop record is gone" || fail "16j c-967: $out // $(cat "$S16/c-967/lifetime/paused-sigstop")"
out="$(drain16 c-968 30)"
[[ "$(closed c-968)" == 1 && "$(cut -f1,7 "$S16/c-968/lifetime/paused-sigstop")" == $'stopped\t2026-01-01T00:00:00Z' ]] &&
  pass "16j another pause's record is left as is" || fail "16j c-968: $(cat "$S16/c-968/lifetime/paused-sigstop")"
out="$(drain16 c-966 30 15 'spl_paused_stop_signal() { spl_paused_signal "$@"; }; ')"
[[ "$(n '^kill [A-Z]* 5966')" == 0 ]] && grep -q '^STOPPED c-966 ' <<<"$out" &&
  pass "16k RED CONTROL: bound to SPL-7186's spl_paused_signal the stop signals nothing yet logs STOPPED (W1)" || fail "16k: $out // $(grep 5966 "$LOG")"
SNIPPET='spl_paused_stop_min "$R"' run R='{"pause_stop_after_min": 0}' PAUSED_DRAIN_MAX_MIN=20 | grep -x 20 >/dev/null &&
  SNIPPET='spl_paused_stop_min "$R"' run R='{}' PAUSED_DRAIN_MAX_MIN= | grep -x 17 >/dev/null &&
  SNIPPET='spl_paused_stop_min "$R"' run R='{"pause_stop_after_min": 1441}' | grep -x 17 >/dev/null &&
  pass "16h a row value outside 1..1440 is ignored: the env, else 17" || fail "16h"
out="$(run DRY_RUN=0 PAUSED_STOP_GRACE_S=121)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL PAUSED_STOP_GRACE_S must be 0..120 seconds, got 121"* ]] && pass "16i a bad PAUSED_STOP_GRACE_S is refused" || fail "16i (rc $rc): $out"

# 17 (SPL-7358): a watchdog restart is not a placement. c-971 was placed
# before the pause and restarted by the watchdog 4 min after it (a second
# registry row of the same id, as c-693 2026-12-04 08:28Z / 08:32Z): it
# is judged as a lane of the paused topic (free here, clean and idle), never
# skipped as "spawned after the pause". c-972 placed after the pause (its
# first row after it): still skipped. RED CONTROL 17c: the old reading of
# the LAST row skips c-971.
S17="$T/spool17"; mkdir -p "$S17"
RS="$(date -u -d "$AT 4 min" +%Y%m%dT%H%M%SZ)"
for id in c-971 c-972; do
  mkdir -p "$S17/$id/lifetime" && printf '# Lane\n\nAsk-Topic: %s\n' "$P" >"$S17/$id/lifetime/brief.md"
  wt "$id"
done
{ printf 'c-971\tclaude\t%%1\t%s\t20261130T000000Z\tc-001\n' "$T/wt/c-971"
  printf 'c-971\tclaude\t%%2\t%s\t%s\t-\n' "$T/wt/c-971" "$RS"
  printf 'c-972\tclaude\t%%3\t%s\t%s\tc-001\n' "$T/wt/c-972" "$RS"; } >"$S17/registry.tsv"
verdict17() { SNIPPET="${2:-}"'spl_paused_seat_verdict "$S17" "$ROW" "[\"c-971\",\"c-972\"]"' run S17="$S17" ROW="$(row2 "$1")"; }
out="$(verdict17 c-971)"
[[ "$out" == free ]] && pass "17a placed before the pause, restarted 4 min after it: judged (free), not skipped as spawned after the pause" || fail "17a c-971: $out"
out="$(verdict17 c-972)"
[[ "$out" == skip*"spawned after the pause"* ]] && pass "17b placed after the pause: skipped, placed on the paused topic on purpose" || fail "17b c-972: $out"
out="$(verdict17 c-971 'spl_paused_seat_spawned() { local t; t="$(awk -F"\t" -v a="$2" '"'"'$1 == a { t = $5 } END { print t }'"'"' "$1/registry.tsv")"; [[ "$t" =~ ^([0-9]{8})T([0-9]{2})([0-9]{2})([0-9]{2})Z$ ]] && date -u -d "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}:${BASH_REMATCH[4]}" +%s; }; ')"
[[ "$out" == skip*"spawned after the pause"* ]] && pass "17c RED CONTROL: the last registry row reads the restart as a placement (skipped)" || fail "17c: $out"

# 18 (SPL-10393): the role seat check cannot be loaded: nothing is judged or
# closed. RED CONTROL: without the call in the action the hub is read and c-001 judged.
: >"$LOG"
out="$(SNIPPET='unset -f spl_is_role_seat; spl_archived_seats_role_check() { do_log "FATAL no role seat check"; return 1; }; do_spl_paused_seats_free' run DRY_RUN=0)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FATAL no role seat check"* && ! -s "$LOG" ]] && pass "18 no role seat check: FATAL, rc 1, nothing read or closed" || fail "18 rc $rc: $out // $(cat "$LOG")"

# 19 (SPL-10288): the functions each set's shell carries
for s in "$RUN_BASE" "$RUN_ROT"; do
  n="$(SNIPPET='declare -F | wc -l' run IN_ORC_RUN="$s")"
  [[ "$n" -gt 100 && "$n" -le 2500 ]] && pass "19 a call's shell carries $n functions (at most 2500)" ||
    fail "19 a call's shell carries $n functions, at most 2500: every process it starts copies them (IN_ORC_RUN: $s)"
done

[[ $fails -eq 0 ]] && echo "spl-paused-seats-free: all passed" || { echo "spl-paused-seats-free: $fails failure(s)"; exit 1; }
