#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_fleet_stopped_alarm (SPL-4964) on a stub hub, a stub master and
# a stub post (FLEET_STOPPED_CMD appends the text to a file).
#   1. REPLAY of 2026-11-06: fixtures/fleet-stopped-20261106/box-stats.tsv holds
#      the real load5 samples of that day (hub box_stats, boxes renamed), the
#      head the last commit before the gap, 124 asks queued (consensus 3.2) and
#      the real hold text. With the cnf's own limits: EXACTLY one post, by
#      12:00Z, naming the hold. Load crosses the mark several times that day, so
#      "one" is the episode rule's doing. The bound is 12:00Z and not one minute
#      because tick alignment alone moves the first fire by 5 min (seen
#      11:35Z and 11:40Z on the same samples).
#   2. The same replay at the consensus's 25%, ceiling off: no post at all. It is
#      why the cnf says 40 (holder c-003, msg 11e3b858). With the ceiling: one.
#   RED CONTROL: the same replay with the state file removed after every tick
#   posts many times, so case 1's "exactly one" is the state's doing.
#   3. An empty queue: no post through the whole replay.
#   4. A landing ends the episode: no post inside quiet_min, a second post after.
#   5. An emptied queue re-arms, quiet_min after it was last empty, on a channel
#      that remembers the first post and when another machine held the role while
#      it emptied; a load bounce alone does not (case 1).
#   6. One box at or over the mark holds the alarm; a box with a stale sample
#      does not count.
#      Past the ceiling a busy box no longer holds it: one post, which says so.
#   7. No fresh sample on any box: no verdict, no post (an empty set must not
#      read as "every box idle"), until the ceiling.
#   8. The hub or master not answering: no verdict, no post.
#   9. Another machine's post newer than the landing: no second post, recorded;
#      one older than the landing does not count, whatever replies it has since
#      had; a newer title that only holds the words does not count; the post's
#      own title, at the hub's 140 cut, tells another machine; an unreadable channel waits,
#      for read_fail_max_min, then one post.
#  10. Not the orch holder's machine: no post, the head still tracked. Nobody
#      holding the role: the post says so, and the seat is the desk's announced one.
#  11. DRY_RUN=1 (the default) prints the post, posts nothing, writes no state.
#  12. A failed post is not recorded: the next tick posts it.
#  13. A commit that waited in the gate: its old committer time does not read as
#      "nothing landed", the first sight of the head counts.
#  14. Limits missing from the cnf: a FATAL, nothing posted.
#  15. The manifest row runs the cron script every 5 min; the real cnf channel.
#  16. The cost, counted in processes (SPL-10288): 10 replay ticks start one yq
#      each, and a run sources only the files it needs; no needed one is missing.
#  17. Rows held on purpose, by a work window or an After: line (SPL-10370): no
#      post while no row may start, nor for quiet_min after one may; a quota
#      hold, an unknown hold and an unreadable brief still count as a stop.
#  18. An After: hold that rests on a failed read (hub lane map, git, a brief) is
#      no hold on purpose: it posts, after quiet_min; one really read is silent.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# Only the run files the alarm reaches: all of them cost 1 s per run (SPL-10288).
# A function none of them has is written to $T/missing, and case 16 reads it.
export IN_ORC_RUN="spl-fleet-stopped-alarm spl-asks-open spl-asks-tick spl-spawn-queue spl-spawn-place spl-spawn-after spl-lane-map spl-lane-issue" MISSING="$T/missing"
command_not_found_handle() { [[ "$1" != @(spl|spool|do)_* ]] || echo "$1" >>"$MISSING"; return 127; }
export -f command_not_found_handle
FIX="$TEST_DIR/fixtures/fleet-stopped-20261106/box-stats.tsv"
HOLD_TEXT='waiting: claude weekly >= 90% on box-a, box-b'
epoch() { date -u -d "$1" +%s; }
HEAD_SHA=67d283262aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
HEAD_CT=$(epoch 2026-11-06T09:30:08Z)

mkdir -p "$T/spool/asks" "$T/spool/dispatch"
printf '#!/bin/sh\ncat >>%q\n' "$T/posts" >"$T/post-ok"; chmod +x "$T/post-ok"
printf '#!/bin/sh\ncat >/dev/null\nexit 1\n' >"$T/post-fail"; chmod +x "$T/post-fail"
# A post the channel remembers, as the real one does.
cat >"$T/post-mem" <<E
#!/bin/bash
body="\$(cat)"
printf '%s\n' "\$body" >>"$T/posts"
ts="\$(date -u -d "@\$(cat "$T/now")" +%FT%TZ)"
jq --arg ts "\$ts" --arg sub "\$(head -1 <<<"\$body" | cut -c1-140)" '.topics += [{task_id: "x", subject: \$sub, last_ts: \$ts}]' "$T/topics.json" >"$T/topics.tmp" && mv "$T/topics.tmp" "$T/topics.json"
E
chmod +x "$T/post-mem"
# The hub: the queue from $T/queue.json, samples from $T/samples.tsv up to the
# clock in $T/now, the channel from $T/topics.json; $T/down fails every call.
cat >"$T/hub" <<E
#!/bin/bash
[ -e "$T/down" ] && exit 1
echo "\$*" >>"$T/hub.log"
case "\$1" in
  ask) cat "$T/queue.json" ;;
  box-stats)
    awk -F'\t' -v now="\$(date -u -d "@\$(cat "$T/now")" +%FT%TZ)" 'BEGIN { printf "{\"rows\":["; s="" }
      \$1 <= now { printf "%s{\"at\":\"%s\",\"box\":\"%s\",\"cpus\":%s,\"load5\":%s}", s, \$1, \$2, \$3, \$4; s="," }
      END { print "]}" }' "$T/samples.tsv" ;;
  topics) if [ -e "$T/topics-down" ]; then exit 1; else cat "$T/topics.json"; fi ;;
  *) exit 2 ;;
esac
E
chmod +x "$T/hub"
cat >"$T/land" <<E
#!/bin/sh
[ -e "$T/land-down" ] && exit 1
cat "$T/head"
E
chmod +x "$T/land"
queue() {  # N
  jq -n --argjson n "$1" '{asks: [range($n) | {ask_id: "a\(.)", state: "queued", position: (. + 1), enqueued_at: "2026-11-06T08:00:00Z"}]}' >"$T/queue.json"
}
reset_case() {
  : >"$T/posts"; : >"$T/hub.log"; rm -f "$T/st" "$T/st2" "$T/down" "$T/topics-down" "$T/land-down"
  echo '{"topics":[]}' >"$T/topics.json"
  printf '%s %s\n' "$HEAD_SHA" "$HEAD_CT" >"$T/head"
  cp "$FIX" "$T/samples.tsv"; queue 124
  printf 'a0\t%s\t%s\na1\t%s\t%s\n' "$(epoch 2026-11-06T16:00:00Z)" "$HOLD_TEXT" "$(epoch 2026-11-06T16:00:00Z)" "$HOLD_TEXT" >"$T/spool/asks/.place.wait"
}
# idle_at HH:MM: one fresh sample of an idle box.
idle_at() { printf '2026-11-06T%s:00Z\tbox-a\t16\t1\n' "$1" >"$T/samples.tsv"; }
n() { [ -s "$T/posts" ] && grep -c . "$T/posts" || echo 0; }

OFF=FLEET_STOPPED_QUIET_MAX_MIN=100000
COMMON=(SPOOL_ROOT="$T/spool" ASKS_HUB_CMD="$T/hub" ASKS_FLEET=main ASKS_ENV=dev ASKS_TENANT=t1 ASKS_DESK_BOX=box-a
  LANE_BOX=box-a ASKS_HOLDER=c-901@box-a FLEET_STOPPED_LAND_CMD="$T/land" FLEET_STOPPED_CMD="$T/post-ok"
  FLEET_STOPPED_STATE="$T/st" DRY_RUN=0 T_DIR="$T")

# tick "<UTC time>" [VAR=VALUE ...]: one run at that clock.
tick() {
  local at; at="$(epoch "$1")"; shift
  echo "$at" >"$T/now"
  SNIPPET='do_spl_fleet_stopped_alarm' in_orc "${COMMON[@]}" FLEET_STOPPED_NOW="$at" "$@" 2>&1
}
# replay [VAR=VALUE ...]: every 5 min of 11-06 09:00..16:15Z in ONE shell, and
# the clock of each post in $T/fires. REPLAY_RM_STATE=1 removes the state each tick,
# REPLAY_TICKS=N stops after N. The queue rows do not age here (the alarm only
# counts them; the single ticks below keep the ageing on).
replay() {
  : >"$T/fires"
  SNIPPET='
    for ((t = '"$(epoch 2026-11-06T09:00:00Z)"'; t <= '"$(epoch 2026-11-06T16:15:00Z)"'; t += 300)); do
      (( ${REPLAY_TICKS:-1000} > (t - '"$(epoch 2026-11-06T09:00:00Z)"') / 300 )) || break
      echo "$t" >"$T_DIR/now"; mapfile -t before <"$T_DIR/posts"
      FLEET_STOPPED_NOW=$t do_spl_fleet_stopped_alarm >/dev/null 2>&1
      mapfile -t after <"$T_DIR/posts"; [[ ${#after[@]} == "${#before[@]}" ]] || date -u -d "@$t" +%H:%M >>"$T_DIR/fires"
      [[ "${REPLAY_RM_STATE:-0}" == 1 ]] && rm -f "$T_DIR/st"
    done' in_orc "${COMMON[@]}" SPAWN_QUEUE_AGE_STEP_H=0 "$@" 2>&1
}

# 1. the replay, on the cnf's own limits
reset_case; replay
first="$(head -1 "$T/fires")"
[ "$(n)" = 1 ] && [[ -n "$first" && ! "$first" > "12:00" ]] \
  && grep -q 'every box is under 40%' "$T/posts" && pass "1. replay of 11-06: exactly one post, by 12:00Z, on the load (at ${first}Z)" || fail "1. replay ($(n) posts at: $(tr '\n' ' ' <"$T/fires"))"
grep -qF "The hold: $HOLD_TEXT" "$T/posts" && grep -q '^\*\*FLEET STOPPED\*\* at 2026-11-06T[0-9:]*Z: 124 asks queued' "$T/posts" \
  && pass "1. the post names the hold and the queue" || fail "1. text: $(cat "$T/posts")"
[[ ! "$first" < "10:00" ]] && pass "1. no post before the gap's 30 min passed" || fail "1. early fire $first"
# 2. the consensus's 25%
reset_case; replay FLEET_STOPPED_LOAD_PCT=25 "$OFF"
[ "$(n)" = 0 ] && pass "2. the replay at 25% never posts: why the cnf is not 25" || fail "2. 25% posted $(n): $(tr '\n' ' ' <"$T/fires")"
reset_case; replay FLEET_STOPPED_LOAD_PCT=25
[ "$(n)" = 1 ] && grep -q 'fired on the 180 min ceiling, with a box still at or over 25%' "$T/posts" && pass "2. ...with the ceiling it fires once, whatever the load (at $(head -1 "$T/fires")Z)" || fail "2. ceiling ($(n))"

# RED CONTROL: the state is what keeps it to one post
reset_case; replay REPLAY_RM_STATE=1
[ "$(n)" -gt 1 ] && pass "RED CONTROL: state removed each tick -> $(n) posts" || fail "RED CONTROL ($(n))"

# 3. an empty queue
reset_case; queue 0; replay
[ "$(n)" = 0 ] && pass "3. an empty queue: no post through the replay" || fail "3. ($(n))"

# 4. a landing ends the episode
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] || fail "4. setup ($(n))"
printf 'bbbbbbbbbb %s\n' "$(epoch 2026-11-06T12:06:00Z)" >"$T/head"
tick 2026-11-06T12:10:00Z >/dev/null
[ "$(n)" = 1 ] && pass "4. a landing, under quiet_min: no post" || fail "4. inside quiet ($(n))"
printf '2026-11-06T12:40:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:45:00Z >/dev/null
[ "$(n)" = 2 ] && pass "4. the next stop after the landing: a second post" || fail "4. new episode ($(n))"

# 5. an emptied queue re-arms
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z >/dev/null
tick 2026-11-06T12:06:00Z >/dev/null
[ "$(n)" = 1 ] && pass "5. stays stopped: still one post" || fail "5. repeat ($(n))"
queue 0; tick 2026-11-06T12:07:00Z >/dev/null; queue 3; idle_at 12:35; tick 2026-11-06T12:36:00Z >/dev/null
[ "$(n)" = 1 ] && pass "5. refilled under quiet_min ago: no post yet" || fail "5. early re-arm ($(n))"
tick 2026-11-06T12:37:00Z >/dev/null
[ "$(n)" = 2 ] && pass "5. the queue emptied and refilled: a new episode" || fail "5. re-arm ($(n))"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z FLEET_STOPPED_CMD="$T/post-mem" >/dev/null
queue 0; tick 2026-11-06T12:07:00Z FLEET_STOPPED_CMD="$T/post-mem" >/dev/null; queue 3
idle_at 12:35; tick 2026-11-06T12:38:00Z FLEET_STOPPED_CMD="$T/post-mem" >/dev/null
tick 2026-11-06T12:39:00Z FLEET_STOPPED_CMD="$T/post-mem" >/dev/null
[ "$(n)" = 2 ] && pass "5. a channel that remembers: the refill posts again, once" || fail "5. remembers ($(n))"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
echo '{"topics":[{"task_id":"x","subject":"**FLEET STOPPED** at 2026-11-06T12:05:00Z: 9 asks","last_ts":"2026-11-06T12:05:00Z"}]}' >"$T/topics.json"
queue 0; tick 2026-11-06T12:07:00Z ASKS_HOLDER=c-901@box-b >/dev/null; queue 3
idle_at 12:35; tick 2026-11-06T12:38:00Z >/dev/null
[ "$(n)" = 1 ] && pass "5. emptied while the role was elsewhere: the new holder posts" || fail "5. moved ($(n))"

# 6. one busy box holds it; a stale box does not count
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n2026-11-06T12:00:00Z\tbox-b\t16\t6.4\n2026-11-06T12:35:00Z\tbox-a\t16\t1\n2026-11-06T12:35:00Z\tbox-b\t16\t6.4\n' >"$T/samples.tsv"
out="$(tick 2026-11-06T12:05:00Z)"
[ "$(n)" = 0 ] && grep -q 'at or over 40%' <<<"$out" && pass "6. a box at exactly 40% holds the alarm" || fail "6. busy ($(n): $out)"
tick 2026-11-06T12:40:00Z >/dev/null
tick 2026-11-07T01:00:00Z >/dev/null
[ "$(n)" = 1 ] && grep -q 'fired on the 180 min ceiling, with a box still at or over 40% of its cores (box-a 6%, box-b 40%)' "$T/posts" \
  && pass "6. past the ceiling the busy box no longer holds it: one post" || fail "6. ceiling ($(n): $(cat "$T/posts"))"
printf '2026-11-06T11:00:00Z\tbox-b\t16\t16\n2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "6. a box with a stale sample (away) does not hold it" || fail "6. stale ($(n))"

# 7. no fresh sample anywhere
reset_case; printf '2026-11-06T11:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
out="$(tick 2026-11-06T12:05:00Z)"
[ "$(n)" = 0 ] && grep -q 'no fresh box sample' <<<"$out" && pass "7. no fresh sample: no verdict, no post" || fail "7. ($(n): $out)"
: >"$T/samples.tsv"; out="$(tick 2026-11-06T12:05:00Z)"
[ "$(n)" = 0 ] && grep -q 'no fresh box sample' <<<"$out" && pass "7. no sample at all: no verdict, no post" || fail "7. empty ($(n): $out)"
tick 2026-11-06T12:35:00Z >/dev/null
[ "$(n)" = 1 ] && grep -q 'with no box reporting a fresh load sample' "$T/posts" && pass "7. no sample, past the ceiling: the post says so" || fail "7. ceiling ($(n))"

# 8. the hub or master down
reset_case; touch "$T/down"; out="$(tick 2026-11-06T12:05:00Z)"
[ "$(n)" = 0 ] && grep -q 'hub did not answer' <<<"$out" && pass "8. the hub down: no post" || fail "8. hub ($(n): $out)"
reset_case; touch "$T/land-down"; out="$(tick 2026-11-06T12:05:00Z)"
[ "$(n)" = 0 ] && grep -q 'master could not be read' <<<"$out" && pass "8. master unreadable: no post" || fail "8. land ($(n): $out)"

# 9. another machine's post
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
echo '{"topics":[{"task_id":"x","subject":"**FLEET STOPPED** at 2026-11-06T11:00:00Z: 9 asks","last_ts":"2026-11-06T11:00:00.123Z"}]}' >"$T/topics.json"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 0 ] && [ "$(cut -f3 "$T/st")" = 1 ] && pass "9. a post newer than the landing: none here, recorded" || fail "9. told ($(n): $(cat "$T/st"))"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
echo '{"topics":[{"task_id":"x","subject":"**FLEET STOPPED** at 2026-11-06T09:00:00Z: 9 asks","last_ts":"2026-11-06T09:00:00Z"}]}' >"$T/topics.json"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "9. a post older than the landing is another episode" || fail "9. older ($(n))"
# topic_case SUBJECT LAST_TS: a fresh case whose channel holds that one topic.
topic_case() {
  reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
  jq -n --arg s "$1" --arg t "$2" '{topics: [{task_id: "x", subject: $s, last_ts: $t}]}' >"$T/topics.json"
}
topic_case '**FLEET STOPPED** at 2026-11-06T09:00:00Z: 9 asks' 2026-11-06T12:00:00Z
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "9. a reply today in a topic older than the landing does not tell this episode" || fail "9. reply after a landing ($(n))"
topic_case '**FLEET STOPPED** at 2026-11-06T11:00:00Z: 9 asks' 2026-11-06T12:07:30Z
queue 0; tick 2026-11-06T12:07:00Z >/dev/null; queue 3; idle_at 12:35; tick 2026-11-06T12:38:00Z >/dev/null
[ "$(n)" = 1 ] && pass "9. same head, a reply after the empty queue does not tell the new episode" || fail "9. reply after an empty queue ($(n))"
topic_case 'Why did the FLEET STOPPED alarm fire yesterday?' 2026-11-06T12:00:00Z
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "9. a newer title that only holds the words does not count" || fail "9. loose title ($(n))"
topic_case 'Re: **FLEET STOPPED** at 2026-11-06T11:00:00Z: 9 asks' 2026-11-06T12:00:00Z
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "9. the prefix counts only at the start of the title" || fail "9. unanchored ($(n))"
topic_case '**FLEET STOPPED** at 2026-13-45T11:00:00Z: 9 asks' 2026-11-06T12:00:00Z
jq '.topics += [{task_id: "y", subject: "**FLEET STOPPED** at 2026-11-06T11:00:00Z: 9 asks", last_ts: "2026-11-06T11:00:00Z"}]' "$T/topics.json" >"$T/topics.tmp" && mv "$T/topics.tmp" "$T/topics.json"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 0 ] && pass "9. a title with a bad time does not hide the real one beside it" || fail "9. bad time ($(n))"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z FLEET_STOPPED_CMD="$T/post-mem" >/dev/null; rm -f "$T/st"
tick 2026-11-06T12:10:00Z FLEET_STOPPED_CMD="$T/post-mem" >/dev/null
[ "$(n)" = 1 ] && [ "$(jq -r '.topics[0].subject | length' "$T/topics.json")" = 140 ] && pass "9. the post's own title, cut at 140, tells a machine with no state" || fail "9. own title ($(n): $(jq -r '.topics[0].subject' "$T/topics.json"))"
reset_case; printf '2026-11-06T10:30:00Z\tbox-a\t16\t1\n2026-11-06T11:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"; touch "$T/topics-down"
tick 2026-11-06T10:35:00Z >/dev/null
[ "$(n)" = 0 ] && [ "$(cut -f3 "$T/st")" = 0 ] && pass "9. an unreadable channel: no post, retried" || fail "9. unreadable ($(n))"
tick 2026-11-06T11:04:00Z >/dev/null
[ "$(n)" = 0 ] && pass "9. ...29 min of failed reads: still held" || fail "9. held ($(n))"
tick 2026-11-06T11:05:00Z >/dev/null; tick 2026-11-06T11:10:00Z >/dev/null
[ "$(n)" = 1 ] && pass "9. ...30 min of failed reads: posted unread, once" || fail "9. bound ($(n))"

# 10. not the placing machine; nobody placing
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
out="$(tick 2026-11-06T12:05:00Z ASKS_HOLDER=c-901@box-b)"
[ "$(n)" = 0 ] && grep -q 'held on box-b' <<<"$out" && [ "$(cut -f1 "$T/st")" = "$HEAD_SHA" ] \
  && pass "10. another machine's role: no post, the head tracked" || fail "10. remote ($(n): $out)"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z ASKS_HOLDER=none@box-a FLEET_STOPPED_AGENT=c-901 >/dev/null
grep -q 'The hold: nobody holds the orch role' "$T/posts" && pass "10. nobody holds the role: the post says so" || fail "10. none: $(cat "$T/posts")"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
echo 'LEASE_ORCH=c-001' >"$T/spool/dispatch/lease.conf"
out="$(tick 2026-11-06T12:05:00Z ASKS_HOLDER=none@box-a)"
rm -f "$T/spool/dispatch/lease.conf"
[ "$(n)" = 1 ] && pass "10. nobody holds the role, no author given: the role seat of lease.conf posts" || fail "10. no author ($(n): $out)"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
out="$(tick 2026-11-06T12:05:00Z ASKS_HOLDER=none@box-a)"
[ "$(n)" = 0 ] && grep -q 'channel could not be read' <<<"$out" && pass "10. ...and with no lease.conf either: no author, no post, retried" || fail "10. no conf ($(n): $out)"
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
echo 'LEASE_ORCH=c-001' >"$T/spool/dispatch/lease.conf"
SNIPPET='spl_lane_issue_desk() { DESK_AGENT=c-777; }; do_spl_fleet_stopped_alarm' in_orc "${COMMON[@]}" ASKS_HOLDER=none@box-a \
  FLEET_STOPPED_NOW="$(epoch 2026-11-06T12:05:00Z)" >/dev/null 2>&1
rm -f "$T/spool/dispatch/lease.conf"
[ "$(n)" = 1 ] && grep -q '^topics --as c-777 ' "$T/hub.log" && pass "10. no holder: the desk's announced seat reads, not the role seat" || fail "10. seat ($(n): $(grep topics "$T/hub.log"))"

# 11. the dry run
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
out="$(tick 2026-11-06T12:05:00Z DRY_RUN=1)"
[ "$(n)" = 0 ] && [ ! -e "$T/st" ] && grep -q '^PLAN post: \*\*FLEET STOPPED' <<<"$out" \
  && pass "11. DRY_RUN=1: the post printed, nothing sent or written" || fail "11. ($(n): $out)"

# 12. a failed post
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T12:05:00Z FLEET_STOPPED_CMD="$T/post-fail" >/dev/null
[ "$(cut -f3 "$T/st")" = 0 ] || fail "12. recorded a failed post"
tick 2026-11-06T12:06:00Z >/dev/null
[ "$(n)" = 1 ] && pass "12. a failed post is retried on the next tick" || fail "12. ($(n))"

# 13. a commit that waited in the gate
reset_case; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
tick 2026-11-06T09:40:00Z >/dev/null
printf 'cccccccccc %s\n' "$(epoch 2026-11-06T11:00:00Z)" >"$T/head"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 0 ] && pass "13. a head first seen now, committed 65 min ago: it just landed" || fail "13. ($(n))"

# 14. no limits in the cnf
reset_case; echo 'env: {}' >"$T/empty.yaml"; printf '2026-11-06T12:00:00Z\tbox-a\t16\t1\n' >"$T/samples.tsv"
out="$(tick 2026-11-06T12:05:00Z OPS_ALARM_CNF="$T/empty.yaml")"; rc=$?
[ "$rc" != 0 ] && [ "$(n)" = 0 ] && grep -q 'FATAL env.ops_alarms.fleet_stopped' <<<"$out" \
  && pass "14. no limits in the cnf: FATAL, nothing posted" || fail "14. (rc=$rc $(n): $out)"

# 15. the wiring
grep -qE '^fleet-stopped-alarm +\| 4-59/5 \* \* \* \* +\| src/bash/scripts/fleet-stopped-alarm-cron.sh +\| fleet-stopped-alarm/cron.log +\| +\| desk$' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/fleet-stopped-alarm-cron.sh" ] && pass "15. the manifest row runs the cron script every 5 min" || fail "15. manifest"
[ "$(yq -r '.env.ops_alarms.channel' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml")" = alerts ] && pass "15. the real cnf posts in #alerts" || fail "15. channel"

# 16. the cost: processes, never seconds
[ ! -s "$MISSING" ] && pass "16. no run file is missing from IN_ORC_RUN" || fail "16. add the run file of: $(sort -u "$MISSING" | xargs)"
mkdir -p "$T/shim"
for c in yq dirname; do
  printf '#!/bin/sh\necho %s >>%q\nexec %q "$@"\n' "$c" "$T/starts" "$(command -v "$c")" >"$T/shim/$c"; chmod +x "$T/shim/$c"
done
# cost [VAR=VALUE ...]: 10 replay ticks; YQ and DIRNAME = how many each started.
cost() {
  reset_case; : >"$T/starts"; replay REPLAY_TICKS=10 PATH="$T/shim:$PATH" "$@"
  YQ=$(grep -cx yq "$T/starts") DIRNAME=$(grep -cx dirname "$T/starts")
}
cost
[ "$YQ" = 10 ] && pass "16. 10 ticks: one yq each" || fail "16. 10 ticks started $YQ yq, not 10"
[ "$DIRNAME" -le 35 ] && pass "16. 10 ticks and the sourcing: $DIRNAME dirname (<= 35)" || fail "16. $DIRNAME dirname, over 35: are all run files sourced again?"
cost IN_ORC_RUN= SPAWN_QUEUE_AGE_STEP_H=
[ "$YQ" -gt 10 ] && [ "$DIRNAME" -gt 35 ] && pass "16. CONTROL: ageing on, all run files -> $YQ yq, $DIRNAME dirname" || fail "16. CONTROL ($YQ yq, $DIRNAME dirname)"

# 17. rows held on purpose. held_case ROW...: a queue of just these rows, each a jq object.
held_case() {
  reset_case; idle_at 12:00
  printf '%s\n' "$@" | jq -s '{asks: [to_entries[] | {ask_id: "a\(.key)", state: "queued", position: (.key + 1), enqueued_at: "2026-11-06T08:00:00Z"} + .value]}' >"$T/queue.json"
}
mkdir -p "$T/spool/dispatch/briefs"
printf '# Lane brief: x\n\nAfter: c901-not-landed\n' >"$T/spool/dispatch/briefs/c901-waits.md"
LANES=(SPAWN_AFTER_LANES_CMD="echo {\"hub\":\"ok\",\"lanes\":[]}")
REFACTOR='{"class": "refactor", "placement": "claude:c901-tidy"}'
AFTER='{"class": "bug", "placement": "claude:c901-waits"}'
AFTER_FAR='{"class": "bug", "placement": "claude:c901-far", "hold_reason": "held: waiting on c901-not-landed: not landed"}'
QUOTA='{"class": "bug", "placement": "claude:c901-quota", "hold_reason": "waiting: claude weekly >= 90% on box-a"}'
held_case "$REFACTOR" "$AFTER" "$AFTER_FAR"
out="$(tick 2026-11-06T12:05:00Z WORK_WINDOW_FORCE=held "${LANES[@]}")"
[ "$(n)" = 0 ] && grep -q 'all 3 queued asks are held' <<<"$out" && pass "17. only held rows (window, After: here, After: on the hub): no post" || fail "17. held ($(n): $out)"
idle_at 15:00; tick 2026-11-06T15:05:00Z WORK_WINDOW_FORCE=held "${LANES[@]}" >/dev/null
[ "$(n)" = 0 ] && pass "17. ...nor past the 180 min ceiling" || fail "17. held, ceiling ($(n))"
idle_at 15:06; tick 2026-11-06T15:06:00Z WORK_WINDOW_FORCE=open "${LANES[@]}" >/dev/null
[ "$(n)" = 0 ] && pass "17. the minute after the window opens: no post" || fail "17. opened ($(n))"
idle_at 15:34; tick 2026-11-06T15:34:00Z WORK_WINDOW_FORCE=open "${LANES[@]}" >/dev/null; held="$(n)"
tick 2026-11-06T15:35:00Z WORK_WINDOW_FORCE=open "${LANES[@]}" >/dev/null
[ "$held" = 0 ] && [ "$(n)" = 1 ] && grep -q '3 asks queued.*nothing landed for 364 min' "$T/posts" \
  && pass "17. a startable row beside held ones, 30 min still: one post" || fail "17. stands ($held, $(n): $(cat "$T/posts"))"
held_case "$REFACTOR" "$QUOTA"; tick 2026-11-06T12:05:00Z WORK_WINDOW_FORCE=held >/dev/null
[ "$(n)" = 1 ] && pass "17. a quota hold is a real stop: posted" || fail "17. quota ($(n))"
held_case "${QUOTA/waiting: claude weekly/some new hold}"; tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "17. a hold the alarm does not know counts as startable" || fail "17. unknown ($(n))"
held_case "$AFTER";
SNIPPET='spl_spawn_place_brief_r() { REPLY=/nonexistent/x.md; }; do_spl_fleet_stopped_alarm' in_orc "${COMMON[@]}" "${LANES[@]}" \
  FLEET_STOPPED_NOW="$(epoch 2026-11-06T12:05:00Z | tee "$T/now")" >/dev/null 2>&1
[ "$(n)" = 1 ] && pass "17. a brief that cannot be read is a fault, no hold on purpose: posted" || fail "17. unreadable ($(n))"
held_case "$QUOTA"; printf '%s\t%s\t0\t%s\t0\n' "$HEAD_SHA" "$(epoch 2026-11-08T00:00:00Z)" "$(epoch 2026-11-08T00:00:00Z)" >"$T/st"
tick 2026-11-06T12:05:00Z >/dev/null
[ "$(n)" = 1 ] && pass "17. a state file from the future does not silence the alarm" || fail "17. future ($(n))"
held_case "$REFACTOR"; tick 2026-11-06T12:05:00Z WORK_WINDOW_FORCE=held ASKS_HOLDER=c-901@box-b >/dev/null
idle_at 12:10; tick 2026-11-06T12:10:00Z WORK_WINDOW_FORCE=open >/dev/null
[ "$(n)" = 0 ] && pass "17. held while the role was elsewhere: the new holder waits too" || fail "17. moved ($(n))"
[ ! -s "$MISSING" ] && pass "17. no run file is missing for the holds either" || fail "17. add the run file of: $(sort -u "$MISSING" | xargs)"

# 18. a hold on a failed read. G: a trunk SPL-901 never landed on, and a review branch not on it.
G="$T/git"; git init -q "$G"
g() { git -C "$G" -c user.name=x -c user.email=x@example.com "$@"; }
g commit -q --allow-empty -m base; g update-ref refs/remotes/origin/master HEAD
echo x >"$G/f"; g add f; g commit -q -m work; g update-ref refs/remotes/origin/review/c901-pushed HEAD
B="$T/spool/dispatch/briefs"; printf '# x\n\nAfter: SPL-901\n' >"$B/c901-key.md"; printf '# x\n\nAfter: c901-pushed\n' >"$B/c901-branch.md"
KEY='{"class": "bug", "placement": "claude:c901-key"}' BRANCH='{"class": "bug", "placement": "claude:c901-branch"}'
mkdir -p "$T/nolog"; printf '#!/bin/bash\n[[ " $* " != *" log "* ]] || exit 128\nexec %q "$@"\n' "$(command -v git)" >"$T/nolog/git"; chmod +x "$T/nolog/git"
DOWN="SPAWN_AFTER_LANES_CMD=exit 1" GD="SPAWN_AFTER_GIT_DIR=$G"
# unread WANT WHAT ROW [VAR=VALUE ...]: one tick, 155 min after the landing, on the rows of ROW.
unread() {
  local want="$1" what="$2" rows; mapfile -t rows <<<"$3"; shift 3
  held_case "${rows[@]}"; tick 2026-11-06T12:05:00Z "$GD" "$@" >/dev/null
  [ "$(n)" = "$want" ] && pass "18. $what: $want post(s)" || fail "18. $what ($(n), not $want)"
}
unread 1 "the lane map fails" "$AFTER" "$DOWN"
unread 1 "the lane map answers empty" "$AFTER" SPAWN_AFTER_LANES_CMD=true
unread 0 "the lane map answers, no such lane" "$AFTER" "${LANES[@]}"
unread 0 "a key read on trunk needs no lane map" "$KEY" "$DOWN"
unread 1 "one row really held, one on a failed read" "$KEY"$'\n'"$AFTER" "$DOWN"
unread 1 "a key, no git" "$KEY" SPAWN_AFTER_GIT_DIR=/nonexistent
unread 1 "a key, git log fails" "$KEY" PATH="$T/nolog:$PATH"
unread 0 "a review branch not on trunk" "$BRANCH" "${LANES[@]}"
unread 1 "a review branch, git log fails" "$BRANCH" PATH="$T/nolog:$PATH" "${LANES[@]}"
unread 1 "another box's hold on a failed lane map" "${AFTER_FAR/: not landed/: no key known, and the hub lane map did not answer}"
printf '# y\n' >"$B/c901-not-landed.md"; unread 0 "the prerequisite's brief names no issue" "$AFTER" "$DOWN"
chmod 000 "$B/c901-not-landed.md"
[ "$(id -u)" = 0 ] || unread 1 "the prerequisite's brief may not be read" "$AFTER" "$DOWN"
rm -f "$B/c901-not-landed.md"
held_case "$AFTER"; got=""
for t in 12:05 12:10- 12:15 12:40- 12:45-; do  # "-": the lane map fails on this tick
  idle_at "${t%-}"; if [[ "$t" == *- ]]; then lm="$DOWN"; else lm="${LANES[0]}"; fi
  tick "2026-11-06T${t%-}:00Z" "$GD" "$lm" >/dev/null; got+="$(n)"
done
[ "$got" = 00001 ] && pass "18. one failed tick does not post; failed reads for 30 min after the last real one do" || fail "18. ticks: $got, not 00001"
[ ! -s "$MISSING" ] && pass "18. no run file is missing" || fail "18. add the run file of: $(sort -u "$MISSING" | xargs)"

[ "$fails" -eq 0 ] && { echo "OK fleet-stopped-alarm"; exit 0; }
echo "FAILED: $fails"; exit 1
