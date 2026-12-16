#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_box_link_watch (SPL-4816) on a fake relay hub: a box dir
# (inbound/, outbound/), a hub log, a results dir, a process list, a lane map
# and a sender stub that records each send. The clock is GW_NOW.
#   1. a bundle sent 8 min ago with no receipt -> exactly ONE blocker to the
#      topic's live seat, naming the box, what, since when and the evidence
#   2. the same state on the next run -> no second message
#   3. the receipt appears -> ONE note "cleared after N min"; then nothing
#   4. a bundle sent 6 min ago -> nothing
#   5. a command: no receipt and no result after 8 min -> alert; its
#      results/<id>/result.json alone clears it
#   6. the box log silent with nothing in flight -> nothing; the link down (no
#      radiate) -> alert; several stuck conditions on one box are ONE message
#   7. a refused apply 8 min ago -> alert; a later APPLIED clears it
#  7b. SPL-5896: requests that expired in the queue ("expired ...; nothing
#      ran", on the box: exec: line or in the result's output) 11 min ago, the
#      link up, a restart action set -> no b, no blocker, no restart plan; a
#      non-expired box: exec: REFUSED -> still the blocker and the restart plan
#  7c. b19-01: a pack queued in outbound/launch/, no `sent` line, its file gone
#      (withdrawn), a later pack sent and delivered -> no message, none 3 h
#      later; the same pack still in launch/ -> pending, "queued, not sent"
#  7d. b19-01 (panel N4): a pack queued and sent, its file gone, no receipt ->
#      ONE blocker; 6 h later its `sent` line is older than GW_WINDOW_H, but
#      the open incident's read reaches back to it -> still pending, no CLEARED
#  7e. SPL-8123: a pack queued in launch/ 8 min, never sent -> ONE blocker;
#      the relay moves it to outbound/.archived-unsent/, no receipt, no new
#      box log -> no CLEARED, the INFO names it "archived unsent"; a box log
#      received after it was queued -> ONE CLEARED; its receipt clears it too
#   8. no live seat row on the topic -> the fallback receiver
#   9. DRY_RUN (default) prints the plan, sends nothing, writes no state
#  10. a send that fails is not recorded: the next run sends it
#  11. a log of another queue (a relay test run) is ignored; a signed URL in
#      the evidence is redacted; no box dir -> nothing to watch, exit 0
#  12. the manifest row box-link-watch runs the cron script every minute
#  13. the relay paths come from the box-local env file (never sourced); no
#      ROOT anywhere -> nothing to watch, exit 0; ROOT without HOME -> refused
#  14. a box with no topic row -> ONE blocker to the fallback, rc 1
#  15. an open incident older than GW_WINDOW_H with no receipt -> not cleared
#  16. UTC stamps read under TZ=Europe/Sofia: 6 min -> still no alert
#  17. the box log silent 4 h, nothing in flight -> no blocker; silent + a
#      bundle unreceipted 6 min -> nothing yet, at 8 min ONE blocker naming both
#  18. a command STARTed on the box, no exit line, the box log silent 8 min ->
#      ONE blocker; its `-> exit 0` -> CLEARED
#  19. SPL-4880, through the real spool-send.sh, box-link-watch-relay.sh and
#      spool-fleet-relay.sh to a stub hub binary: a csitea topic's alert to a
#      seat on another machine goes through the csitea desk, never t1 (the
#      lease.conf and box.env workspace); its fallback (no live seat) too
#  20. no workspace for the topic (none in the row, the old 2-column form, a
#      bad one) or no topic row: nothing reaches the hub, a WARN, rc 1
#  21. the topics file gives each box its topic and workspace; a bad
#      workspace is dropped
#  22. SPL-5522: stuck 9 min -> no restart; 11 min -> ONE run of the link's
#      restart action and ONE LINK RESTARTED note (before/after); stuck again
#      within 30 min -> no second restart; no action / DRY_RUN -> none; an
#      unwritable state dir -> no restart (it is recorded first), rc 1; an
#      uncreatable lock -> FATAL; after: uses the incident's own filter
#  23. SPL-6490: the box's own log form <x>-log.<action>.<host>.<ts>.rc<N>.log
#      (no .box.) counts for c: received 1 min ago, no *-log.box.*, a bundle
#      unreceipted 8 min -> the blocker names the bundle, not the box log;
#      that log 8 min old -> c fires with it as the evidence; no box log of
#      either kind -> c fires "no box log received"; the hub's `received`
#      line for an rc0 log counts as one
#   Case 7e before SPL-8123: the archived pack reads as withdrawn, so the
#   next run sends "LINK CLEARED" with nothing received (1 fails).
#   RED CONTROL: case 2 with the state file gone sends a second blocker, so
#   case 2's silence is the state's doing. Case 22 on the watcher before
#   SPL-5522: no restart at 11 min. On 03643ed75: 3 restarts in 3 min with
#   a read-only state dir, rc 0 on the lock, a quiet box log in after: (3 fail).
#   Case 7b before SPL-5896: a b:exec INFO per expired line, PLAN blocker
#   LINK STUCK and PLAN restart (2 fail).
#   Case 7c before b19-01 (rc01.sh on 0268cbab8 and 87d56eaae): one blocker
#   "bundle w.v1.zip sent, no receipt", still open 3 h later (2 fail).
#   Case 23 before SPL-6490 (box_log_seen globbed *-log.box.* only): the
#   blocker says "no box log received" beside a fresh rc0 log, a quiet rc0
#   log or its received line (3 fail).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export TZ=UTC
NOW=1793800000
R="$T/root"; L="$T/logs"; RES="$T/results"
printf '#!/bin/sh\nprintf "%%s|" "$@" | tr "\\n" " " >>%q\necho "@@relay=${SPOOL_FLEET_RELAY_CMD:-}@@off=${SPOOL_FLEET_RELAY:-}" >>%q\n' "$T/sent" "$T/sent" >"$T/send-ok"
printf '#!/bin/sh\nexit 1\n' >"$T/send-fail"
printf '{"lanes":[{"agent_id":"c-701","agent_box":"boxa","topic":"abcd1234-0000-4000-8000-000000000000","scope":"Seat brief: the box topic","state":"live","updated_at":"2026-11-04T10:00:00Z"},{"agent_id":"c-702","agent_box":"boxa","topic":"abcd1234-0000-4000-8000-000000000000","scope":"Lane brief: some lane","state":"live","updated_at":"2026-11-04T11:00:00Z"}]}\n' >"$T/lanes.json"
printf '{"lanes":[]}\n' >"$T/lanes-none.json"

stamp() { date -u -d "@$(( NOW - $1 * 60 ))" '+%Y-%m-%d %H:%M:%S'; }
logl() { printf ' INFO  %s UTC [rel][@box] [42] %s\n' "$(stamp "$1")" "$2" >>"$L/rel.sh.20261104_100000.out.log"; }
ps_up() { printf '/bin/bash %s/relay/run -a radiate\n' "$T" >"$T/ps"; }
# fresh: an empty hub with a radiating session and a box log received 1 min ago
fresh() {
  rm -rf "$R" "$L" "$RES" "$T/st.json" "$T/sent"; : >"$T/sent"
  mkdir -p "$R/box/inbound/archived" "$R/box/outbound/launch" "$L" "$RES"
  logl 60 "radiating session ses-1: every 60s until 2026-11-10 12:40:53; outbound $R/box/outbound, inbound $R/box/inbound"
  touch -d "@$(( NOW - 60 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"
  ps_up
}
run() {
  SNIPPET='do_spl_box_link_watch' in_orc BOX_LINK_WATCH_ENV="$T/no-env" BOX_LINK_WATCH_ROOT="$R" BOX_LINK_WATCH_LOG_DIR="$L" BOX_LINK_WATCH_RESULTS="$RES" \
    BOX_LINK_WATCH_HOME="$T/relay" BOX_LINK_WATCH_STATE="$T/st.json" BOX_LINK_WATCH_TOPICS="box=abcd1234/wsx" \
    BOX_LINK_WATCH_FROM=c-001 BOX_LINK_WATCH_FALLBACK=c-002@sat BOX_LINK_WATCH_SEND="$T/send-ok" BOX_LINK_WATCH_RELAY="$T/ws-relay" \
    BOX_LINK_WATCH_LANES_CMD="cat $T/lanes.json" BOX_LINK_WATCH_PS_CMD="cat $T/ps" GW_NOW="$NOW" DRY_RUN=0 "$@" 2>&1
}
n() { grep -c . "$T/sent" 2>/dev/null || true; }
last() { sed -n '$p' "$T/sent"; }
later() { NOW=$(( NOW + $1 * 60 )); touch -d "@$(( NOW - 60 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"; }

# 1. 8 min, no receipt -> one blocker
fresh; logl 8 "sent b1.zip hub -> box (10 B, sha256 aa) as b-1 in 1 s, waiting for the box's receipt"
out="$(run)"
[ "$(n)" = 1 ] && grep -q '^--from|c-001|--to|c-701@boxa|--kind|blocker|--task|box-link-watch-abcd1234|--body|LINK STUCK > 7 min on box `box` since ' "$T/sent" \
  && grep -q 'bundle b1.zip sent, no receipt, since .* (8 min). Evidence: `.*sent b1.zip hub -> box' "$T/sent" \
  && grep -q "@@relay=bash $T/ws-relay wsx@@off=$" "$T/sent" \
  && pass "1. 8 min with no receipt -> ONE blocker to the topic seat c-701@boxa (not the lane c-702), naming what, since and the evidence, relayed only in the topic's workspace" || fail "1. ($(n): $(cat "$T/sent"); $out)"
# 2. the same state again -> nothing
cp "$T/st.json" "$T/st.after1"
later 1; out="$(run)"
[ "$(n)" = 1 ] && grep -q 'incident open since' <<<"$out" && pass "2. the next run on the same state sends nothing" || fail "2. ($(n): $out)"
# RED CONTROL: without the state the same run sends again
cp "$T/sent" "$T/sent.keep"; out="$(run BOX_LINK_WATCH_STATE="$T/st-gone.json")"
[ "$(n)" = 2 ] && pass "RED CONTROL: with the state file gone the same run sends a second blocker" || fail "RED CONTROL ($(n): $out)"
cp "$T/sent.keep" "$T/sent"
# 3. the receipt -> one cleared note, then nothing
logl -1 "delivered b1.zip to box1: marked sent; relay blob deleted"
later 2; out="$(run)"
[ "$(n)" = 2 ] && grep -q '|--kind|note|--task|box-link-watch-abcd1234|--body|LINK CLEARED on box `box` after 11 min (stuck since .*: bundle b1.zip sent, no receipt)' <<<"$(last)" \
  && pass "3. the receipt -> ONE note 'cleared after 11 min'" || fail "3. ($(n): $(cat "$T/sent"); $out)"
later 1; run >/dev/null
[ "$(n)" = 2 ] && pass "3. ...and nothing after it" || fail "3. after ($(n))"

# 4. 6 min -> nothing
fresh; logl 6 "sent b2.zip hub -> box (10 B, sha256 aa) as b-2 in 1 s, waiting for the box's receipt"
out="$(run)"
[ "$(n)" = 0 ] && grep -q 'b2.zip sent, no receipt, 6 min' <<<"$out" && pass "4. 6 min -> no alert (tracked)" || fail "4. ($(n): $out)"

# 5. a command: no receipt, no result -> alert; result.json alone clears it
fresh; logl 9 "run-on-box: queued gr-cmd-0123456789ab.zip ('x', cwd /x, timeout 600s)"
logl 8 "sent gr-cmd-0123456789ab.zip hub -> box (10 B, sha256 aa) as b-3 in 1 s, waiting for the box's receipt"
run >/dev/null
grep -q 'command 0123456789ab sent, no receipt and no result, since .* (9 min)' "$T/sent" && pass "5. a command with no receipt and no result after 9 min -> alert" || fail "5. ($(cat "$T/sent"))"
mkdir -p "$RES/0123456789ab"; echo '{"exit":0}' >"$RES/0123456789ab/result.json"
later 1; run >/dev/null
[ "$(n)" = 2 ] && grep -q "LINK CLEARED" <<<"$(last)" && pass "5. ...results/<id>/result.json alone clears it" || fail "5. clear ($(cat "$T/sent"))"

# 6. box log silent alone -> nothing; link down counts from the first run that
# saw it; both stuck -> ONE message naming both
fresh; touch -d "@$(( NOW - 480 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"
out="$(run)"
[ "$(n)" = 0 ] && grep -q 'the box log is not advancing (last received .*), nothing in flight: no incident' <<<"$out" \
  && pass "6. the box log silent 8 min with nothing in flight -> no alert" || fail "6. ($(n): $(cat "$T/sent"); $out)"
fresh; : >"$T/ps"; out="$(run)"
[ "$(n)" = 0 ] && grep -q 'd:link: the relay link/session is down, 0 min' <<<"$out" && pass "6. no radiate process: tracked from this run, no alert at once" || fail "6. down at once ($(n): $out)"
NOW=$(( NOW + 8 * 60 )); run >/dev/null
[ "$(n)" = 1 ] && grep -q 'link/session is down, since .* (8 min). Evidence: `no process matches' "$T/sent" && grep -q 'the box log is not advancing' "$T/sent" \
  && pass "6. ...8 min later ONE blocker names both the link down and the silent box log" || fail "6. down later ($(n): $(cat "$T/sent"))"
fresh; logl 9 "interrupted: closing the session"; run >/dev/null; later 8; run >/dev/null
grep -q 'link/session is down.*interrupted: closing the session' "$T/sent" && pass "6. a session the hub log closed counts as down" || fail "6. closed ($(cat "$T/sent"))"

# 7. a refused apply -> alert; a later APPLIED clears it
fresh; logl 8 "box: deploy: REFUSED alc.zip: the base commit is missing  (at 2026-11-04 10:00:00 EET on the box)"
run >/dev/null
grep -q 'box apply refused or timed out, since .* (8 min). Evidence: `.*REFUSED alc.zip' "$T/sent" && pass "7. a refused apply 8 min ago -> alert" || fail "7. ($(cat "$T/sent"))"
logl -1 "box: deploy: APPLIED alc branch b 1..2 (1 -> 2) at worktree /x from alc.zip"
later 2; run >/dev/null
[ "$(n)" = 2 ] && grep -q CLEARED <<<"$(last)" && pass "7. ...a later APPLIED clears it" || fail "7. clear ($(cat "$T/sent"))"

# 7b. SPL-5896: an expired request is no refusal; a non-expired one still is
fresh
for id in 3d1970ae84ae c03a833949d6; do
  logl 11 "box: exec: REFUSED request $id (gr-cmd-$id.zip): expired 14691s ago; nothing ran; result queued (exit 4)"
  mkdir -p "$RES/$id"; echo '{"exit":4}' >"$RES/$id/result.json"
done
logl 11 "exec: request 0a0b0c0d0e0f -> exit 4"
mkdir -p "$RES/0a0b0c0d0e0f"; echo 'box: exec: REFUSED request 0a0b0c0d0e0f: expired 399s ago; nothing ran' >"$RES/0a0b0c0d0e0f/stdout.txt"
out="$(run BOX_LINK_WATCH_RESTART_ACTION=kick-now DRY_RUN=1)"
! grep -q 'b:exec' <<<"$out" && ! grep -q '^PLAN blocker' <<<"$out" && ! grep -q '^PLAN restart' <<<"$out" \
  && pass "7b. requests that expired 11 min ago, nothing ran (exec line or result output), restart action set -> no b, no blocker, no restart plan" || fail "7b. expired ($out)"
logl 11 "box: exec: REFUSED request 5e5e5e5e5e5e (gr-cmd-5e5e5e5e5e5e.zip): the signature does not verify; result queued (exit 4)"
out="$(run BOX_LINK_WATCH_RESTART_ACTION=kick-now DRY_RUN=1)"
grep -q 'b:exec:[0-9a-f]*: box command refused or timed out, 11 min' <<<"$out" && grep -q '^PLAN blocker .*LINK STUCK > 7 min' <<<"$out" \
  && grep -q '^PLAN restart box box: .*box command refused or timed out)$' <<<"$out" && [ "$(grep -c 'b:exec' <<<"$out")" = 1 ] \
  && pass "7b. ...a non-expired box: exec: REFUSED still alerts and plans the restart (only it is a b)" || fail "7b. refused ($out)"

# 7c. b19-01: a withdrawn, never-sent pack is no incident
fresh
logl 30 "queued $R/box/outbound/launch/w.v1.zip (48271732 B, sha256 aa): a full git pack"
logl 6 "sent p2.zip hub -> box (10 B, sha256 bb) as b-9 in 1 s, waiting for the box's receipt"
logl 5 "delivered p2.zip to box1: marked sent; relay blob deleted"
out="$(run)"
[ "$(n)" = 0 ] && ! grep -q 'w.v1.zip' <<<"$out" && pass "7c. a pack queued 30 min ago, never sent, its file gone from launch/ -> no condition a, no message" \
  || fail "7c. withdrawn ($(n): $(cat "$T/sent"); $out)"
later 180; out="$(run)"
[ "$(n)" = 0 ] && ! grep -q 'incident open' <<<"$out" && pass "7c. ...3 h later still no message and no open incident" || fail "7c. 3 h ($(n): $out)"
fresh; logl 8 "queued $R/box/outbound/launch/w.v2.zip (10 B, sha256 aa): a full git pack"
touch "$R/box/outbound/launch/w.v2.zip"
run >/dev/null
[ "$(n)" = 1 ] && grep -q 'bundle w.v2.zip queued, not sent, since .* (8 min)' "$T/sent" \
  && pass "7c. ...the same pack still in launch/ 8 min, never sent -> ONE blocker \"queued, not sent\"" || fail "7c. in launch ($(n): $(cat "$T/sent"))"

# 7d. b19-01 panel N4: a sent pack whose file is gone stays pending while its
# incident is open, even once its sent line is older than the window
fresh
logl 10 "queued $R/box/outbound/launch/s.v1.zip (10 B, sha256 aa): a full git pack"
logl 9 "sent s.v1.zip hub -> box (10 B, sha256 aa) as b-5 in 1 s, waiting for the box's receipt"
run >/dev/null
[ "$(n)" = 1 ] && grep -q 'bundle s.v1.zip sent, no receipt, since .* (10 min)' "$T/sent" \
  && pass "7d. a pack queued and sent, its file gone, no receipt -> ONE blocker (sent, no receipt)" || fail "7d. ($(n): $(cat "$T/sent"))"
later 361; out="$(run)"
[ "$(n)" = 1 ] && grep -q 'a:s.v1.zip: bundle s.v1.zip sent, no receipt, 371 min' <<<"$out" && ! grep -q CLEARED "$T/sent" \
  && pass "7d. ...6 h later its sent line is older than GW_WINDOW_H, the open incident keeps it pending (no CLEARED)" || fail "7d. 6 h ($(n): $(cat "$T/sent"); $out)"

# 7e. SPL-8123: a pack the relay archived unsent is no clear
arch() {
  fresh; touch -d "@$(( NOW - 200 * 60 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"
  logl 8 "queued $R/box/outbound/launch/a.v1.zip (10 B, sha256 aa): a full git pack"
  touch "$R/box/outbound/launch/a.v1.zip"
  run >/dev/null
  mkdir -p "$R/box/outbound/.archived-unsent"; mv "$R/box/outbound/launch/a.v1.zip" "$R/box/outbound/.archived-unsent/"
  NOW=$(( NOW + 3 * 60 ))
}
arch; out="$(run)"
[ "$(n)" = 1 ] && grep -q 'bundle a.v1.zip queued, not sent' "$T/sent" && ! grep -q CLEARED "$T/sent" \
  && grep -q 'a:a.v1.zip: bundle a.v1.zip archived unsent (outbound/.archived-unsent/), no receipt, 11 min' <<<"$out" \
  && pass "7e. a pack stuck in launch/ (ONE blocker), then moved to outbound/.archived-unsent/ with no receipt and no new box log -> no CLEARED, open as \"archived unsent\"" \
  || fail "7e. archived ($(n): $(cat "$T/sent"); $out)"
touch -d "@$(( NOW - 30 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"; out="$(run)"
[ "$(n)" = 2 ] && grep -q 'LINK CLEARED on box `box` after 11 min' <<<"$(last)" \
  && pass "7e. ...a box log received after it was queued -> ONE CLEARED" || fail "7e. box log ($(n): $(cat "$T/sent"); $out)"
arch; logl 0 "delivered a.v1.zip to box1: marked sent; relay blob deleted"; out="$(run)"
[ "$(n)" = 2 ] && grep -q 'LINK CLEARED' <<<"$(last)" \
  && pass "7e. ...or its receipt -> ONE CLEARED" || fail "7e. receipt ($(n): $(cat "$T/sent"); $out)"

# 8. no live seat -> the fallback
fresh; logl 8 "sent b3.zip hub -> box (10 B, sha256 aa) as b-4 in 1 s, waiting for the box's receipt"
out="$(run BOX_LINK_WATCH_LANES_CMD="cat $T/lanes-none.json")"
grep -q '^--from|c-001|--to|c-002@sat|--kind|blocker' "$T/sent" && grep -q 'dispatch lease holder: no live seat row on topic abcd1234' <<<"$out" \
  && pass "8. no live seat row -> the fallback (the dispatch lease holder)" || fail "8. ($(cat "$T/sent"); $out)"

# 9. DRY_RUN default: plan only
fresh; logl 8 "sent b4.zip hub -> box (10 B, sha256 aa) as b-5 in 1 s, waiting for the box's receipt"
out="$(run DRY_RUN=1)"
[ "$(n)" = 0 ] && [ ! -e "$T/st.json" ] && grep -q '^PLAN blocker to c-701@boxa (seat of topic abcd1234; workspace wsx) on box-link-watch-abcd1234: LINK STUCK' <<<"$out" \
  && pass "9. DRY_RUN=1 prints the plan, sends nothing, writes no state" || fail "9. ($(n): $out)"

# 10. a failed send is not recorded
out="$(run BOX_LINK_WATCH_SEND="$T/send-fail")"; rc=$?
[ "$rc" -ne 0 ] && grep -q 'did not send; retried next run' <<<"$out" && pass "10. a failed send -> rc != 0, logged" || fail "10. (rc $rc: $out)"
later 1; run >/dev/null
[ "$(n)" = 1 ] && pass "10. ...and the next run sends it" || fail "10. retry ($(n))"

# 11. another queue's log is ignored, a URL is redacted, no box -> nothing
fresh
printf ' INFO  %s UTC [rel][@box] [7] sent t.zip hub -> box (1 B) as b-9 in 0 s, waiting for the box'"'"'s receipt; outbound /tmp/tmp.x/hub/outbound\n' "$(stamp 9)" >"$L/rel.sh.20261104_110000.out.log"
logl 8 "sent b5.zip hub -> box (10 B) via https://storage.example.com/b?X-Goog-Signature=abc, waiting for the box's receipt"
run >/dev/null
! grep -q 't.zip' "$T/sent" && grep -q 'b5.zip' "$T/sent" && ! grep -q 'Signature=abc\|storage.example.com' "$T/sent" && grep -q '<redacted>' "$T/sent" \
  && pass "11. a test run's log (other queues) is ignored; the URL in the evidence is redacted" || fail "11. ($(cat "$T/sent"))"
out="$(run BOX_LINK_WATCH_ROOT="$T/no-such")"; rc=$?
[ "$rc" = 0 ] && grep -q 'OK no relay box under' <<<"$out" && pass "11. no box dir -> nothing to watch, exit 0" || fail "11. none (rc $rc: $out)"

# 12. the manifest row
grep -qE '^box-link-watch +\| \* \* \* \* \* +\| src/bash/scripts/box-link-watch-cron.sh +\| box-link-watch/cron.log \| \| desk$' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/box-link-watch-cron.sh" ] \
  && pass "12. the manifest row box-link-watch runs the cron script every minute" || fail "12. manifest row"

# 13. the box-local env file
fresh; logl 8 "sent b6.zip hub -> box (10 B, sha256 aa) as b-6 in 1 s, waiting for the box's receipt"
printf 'BOX_LINK_WATCH_ROOT=%s\nBOX_LINK_WATCH_LOG_DIR=%s\nBOX_LINK_WATCH_HOME=%s/relay\nBOX_LINK_WATCH_RESULTS=$(touch %s/pwned)\n' "$R" "$L" "$T" "$T" >"$T/box.env"
out="$(run BOX_LINK_WATCH_ENV="$T/box.env" BOX_LINK_WATCH_ROOT= BOX_LINK_WATCH_LOG_DIR= BOX_LINK_WATCH_HOME= BOX_LINK_WATCH_RESULTS=)"
[ "$(n)" = 1 ] && grep -q 'b6.zip' "$T/sent" && [ ! -e "$T/pwned" ] \
  && pass "13. the relay paths come from the box-local env file; a \$(...) line in it is not run" || fail "13. env file ($(n): $out)"
out="$(run BOX_LINK_WATCH_ROOT= BOX_LINK_WATCH_LOG_DIR= BOX_LINK_WATCH_HOME=)"; rc=$?
[ "$rc" = 0 ] && grep -q 'OK no relay configured on this box' <<<"$out" && pass "13. no ROOT and no env file -> nothing to watch, exit 0" || fail "13. none (rc $rc: $out)"
out="$(run BOX_LINK_WATCH_HOME=)"; rc=$?
[ "$rc" != 0 ] && grep -q 'FATAL BOX_LINK_WATCH_LOG_DIR and BOX_LINK_WATCH_HOME must be set' <<<"$out" && pass "13. ROOT without HOME -> refused" || fail "13. no home (rc $rc: $out)"

# 14. a box with no topic row -> the fallback
fresh; logl 8 "sent b7.zip hub -> box (10 B, sha256 aa) as b-7 in 1 s, waiting for the box's receipt"
out="$(run BOX_LINK_WATCH_TOPICS="other=abcd1234/wsx")"; rc=$?
[ "$(n)" = 1 ] && [ "$rc" = 1 ] && grep -q '^--from|c-001|--to|c-002@sat|--kind|blocker|--task|box-link-watch-box|--body|LINK STUCK' "$T/sent" \
  && grep -q 'WARN box box has no topic' <<<"$out" && grep -q '@@relay=@@off=0$' "$T/sent" \
  && pass "14. a box with no topic row -> ONE blocker to the fallback, rc 1, the relay off (no workspace)" || fail "14. (rc $rc, $(n): $(cat "$T/sent"); $out)"

# 15. an open incident older than the window, still no receipt -> not cleared
fresh; logl 8 "sent b8.zip hub -> box (10 B, sha256 aa) as b-8 in 1 s, waiting for the box's receipt"
run >/dev/null
later 361; out="$(run)"
[ "$(n)" = 1 ] && grep -q 'b8.zip sent, no receipt, 369 min' <<<"$out" && ! grep -q CLEARED "$T/sent" \
  && pass "15. an incident older than the 6 h window with no receipt stays open (no CLEARED)" || fail "15. ($(n): $(cat "$T/sent"); $out)"

# 16. UTC stamps under another TZ
fresh; logl 6 "sent b9.zip hub -> box (10 B, sha256 aa) as b-9 in 1 s, waiting for the box's receipt"
out="$(TZ=Europe/Sofia run)"
[ "$(n)" = 0 ] && grep -q 'b9.zip sent, no receipt, 6 min' <<<"$out" && pass "16. UTC stamps read under TZ=Europe/Sofia: 6 min -> no alert" || fail "16. ($(n): $out)"

# 17. a box quiet at night: silent 4 h, nothing in flight -> nothing; then a
# bundle goes out and gets no receipt -> ONE blocker at 7 min, naming both
fresh; touch -d "@$(( NOW - 240 * 60 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"
out="$(run)"
[ "$(n)" = 0 ] && grep -q 'nothing in flight: no incident' <<<"$out" && pass "17. the box log silent 4 h, nothing in flight -> no blocker" || fail "17. ($(n): $(cat "$T/sent"); $out)"
logl 6 "sent b10.zip hub -> box (10 B, sha256 aa) as b-10 in 1 s, waiting for the box's receipt"
out="$(run)"
[ "$(n)" = 0 ] && grep -q 'c:box-log: the box log is not advancing .*, 6 min' <<<"$out" && pass "17. ...a bundle unreceipted 6 min: the silent log counts from it, no blocker yet" || fail "17. 6 min ($(n): $(cat "$T/sent"); $out)"
NOW=$(( NOW + 2 * 60 )); run >/dev/null
[ "$(n)" = 1 ] && grep -q 'bundle b10.zip sent, no receipt, since .* (8 min)' "$T/sent" && grep -q 'the box log is not advancing (last received .*), since .* (8 min)' "$T/sent" \
  && pass "17. ...at 8 min ONE blocker naming the bundle and the silent box log" || fail "17. 8 min ($(n): $(cat "$T/sent"))"

# 18. a command the box STARTed is in flight: the box log silent 8 min while
# it runs -> ONE blocker; its exit line clears it
fresh; touch -d "@$(( NOW - 8 * 60 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"
logl 70 "run-on-box: queued gr-cmd-0123456789ab.zip ('x', cwd /x, timeout 3600s)"
logl 70 "sent gr-cmd-0123456789ab.zip hub -> box (10 B, sha256 aa) as b-18 in 1 s, waiting for the box's receipt"
logl 69 "delivered gr-cmd-0123456789ab.zip to box1: marked sent; relay blob deleted"
logl 69 "box: exec: request 0123456789ab START 'x' (cwd /x, timeout 3600s)"
out="$(run)"
[ "$(n)" = 1 ] && grep -q 'the box log is not advancing (last received .*), since .* (8 min)' "$T/sent" && ! grep -q 'running on the box, since' "$T/sent" \
  && pass "18. a command running on the box, the box log silent 8 min -> ONE blocker naming the silent box log" || fail "18. ($(n): $(cat "$T/sent"); $out)"
logl 0 "box: exec: request 0123456789ab DONE 'x' -> exit 0 in 4200s; result queued"
NOW=$(( NOW + 60 )); run >/dev/null
[ "$(n)" = 2 ] && grep -q "LINK CLEARED" <<<"$(last)" && pass "18. ...its exit line -> CLEARED" || fail "18. clear ($(cat "$T/sent"))"

# 19. SPL-4880: the real chain spool-send.sh -> box-link-watch-relay.sh ->
# spool-fleet-relay.sh -> a stub hub binary that records the workspace. This
# machine is boxh; its lease.conf and box.env name t1, and both a t1 and a
# csitea desk are live here. The seat c-701 is on boxa. The outer
# SPOOL_FLEET_RELAY_CMD is the plain relay, the path that defaults to t1: the
# watcher must replace it (a workspace) or turn it off (none).
SA="$PROJ_ROOT/src/bash/features/spawn-agents/scripts"
SP="$T/sp" ST="$T/fst" FP="$T/fproc"
mkdir -p "$SP/c-001/inbox" "$SP/c-001/outbox" "$SP/c-001/archive" "$SP/dispatch"
printf 'LEASE_ENV=dev\nLEASE_TENANT=t1\nLEASE_DESK_BOX=boxh\nLEASE_ORCH=c-001\n' >"$SP/dispatch/lease.conf"
printf 'SPOOL_DESK_BOX=boxh\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' >"$SP/box.env"
pid=5000
for ws in t1 csitea; do
  pid=$(( pid + 1 )); d="$ST/dev/desk/$ws/boxh"
  mkdir -p "$d/spool/.hub" "$d/spool/c-001" "$FP/$pid"; echo "$pid" >"$d/spool/.hub/hub-run.pid"
  printf '/x/spool\0hub-run\0' >"$FP/$pid/cmdline"
  printf 'SPOOL_ROOT=%s\0SPOOL_KEYS_DIR=/k\0SPOOL_BOX_ID=boxh\0SPOOL_HUB_URL=http://hub\0SPOOL_TENANT=%s\0' "$d/spool" "$ws" >"$FP/$pid/environ"
done
printf '#!/usr/bin/env bash\nprintf "%%s %%s" "$SPOOL_TENANT" "$*" | tr "\\n" " " >>%q; echo >>%q\necho %q\n' \
  "$T/hub.log" "$T/hub.log" '{"delivery":"sent","msg_id":"0e1f2a3b-4c5d-4e6f-8a7b-9c0d1e2f3a4b"}' >"$T/fhub"
chmod +x "$T/fhub"
chain() {
  : >"$T/hub.log"
  run BOX_LINK_WATCH_SEND="$SA/spool-send.sh" BOX_LINK_WATCH_RELAY="$PROJ_ROOT/src/bash/scripts/box-link-watch-relay.sh" \
    BOX_LINK_WATCH_RELAY_CMD="bash $SA/spool-fleet-relay.sh" SPOOL_FLEET_RELAY_CMD="bash $SA/spool-fleet-relay.sh" SPOOL_ROOT="$SP" SPOOL_BOX_ENV="$SP/box.env" \
    SPOOL_FLEET_STATE_ROOT="$ST" SPOOL_FLEET_PROC_ROOT="$FP" SPOOL_FLEET_BIN="$T/fhub" SPOOL_NOTIFY_CMD=off "$@"
}
hub() { grep -c . "$T/hub.log" 2>/dev/null || true; }
fresh; logl 8 "sent c1.zip hub -> box (10 B, sha256 aa) as b-19 in 1 s, waiting for the box's receipt"
out="$(chain BOX_LINK_WATCH_TOPICS="box=abcd1234/csitea")"; rc=$?
[ "$rc" = 0 ] && [ "$(hub)" = 1 ] && grep -q '^csitea send --from c-001 --to c-701 --kind blocker --body from_agent: c-001@boxh LINK STUCK > 7 min on box `box`' "$T/hub.log" \
  && grep -q -- '--to-box boxa' "$T/hub.log" && ! grep -q '^t1 ' "$T/hub.log" && grep -q 'SENT blocker to c-701@boxa (seat of topic abcd1234; workspace csitea)' <<<"$out" \
  && pass "19. a csitea topic's alert to a seat on another machine goes through the csitea desk, never t1" || fail "19. (rc $rc, hub: $(cat "$T/hub.log"); $out)"
want="$(python3 -c 'import uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:box-link-watch-abcd1234"))')"
grep -q -- "--task $want" "$T/hub.log" && pass "19. ...on task box-link-watch-<topic8>, not the dispatch-<topic8> topic of the t1 desk" || fail "19. task ($(cat "$T/hub.log"))"
fresh; logl 8 "sent c2.zip hub -> box (10 B, sha256 aa) as b-20 in 1 s, waiting for the box's receipt"
out="$(chain BOX_LINK_WATCH_TOPICS="box=abcd1234/csitea" BOX_LINK_WATCH_LANES_CMD="cat $T/lanes-none.json")"; rc=$?
[ "$rc" = 0 ] && [ "$(hub)" = 1 ] && grep -q '^csitea send --from c-001 --to c-002 --kind blocker' "$T/hub.log" && grep -q -- '--to-box sat' "$T/hub.log" \
  && pass "19. no live seat: the fallback c-002@sat is reached through the csitea desk too, never t1" || fail "19. fallback (rc $rc, hub: $(cat "$T/hub.log"); $out)"

# 20. no workspace -> nothing reaches the hub
for tp in "box=abcd1234/" "box=abcd1234" "box=abcd1234/Bad_WS"; do
  fresh; logl 8 "sent c3.zip hub -> box (10 B, sha256 aa) as b-21 in 1 s, waiting for the box's receipt"
  out="$(chain BOX_LINK_WATCH_TOPICS="$tp")"; rc=$?
  [ "$rc" = 1 ] && [ "$(hub)" = 0 ] && grep -q "WARN box box: no workspace for topic 'abcd1234'" <<<"$out" && grep -q 'did not send; retried next run' <<<"$out" \
    && pass "20. topics '$tp' (no workspace): nothing reaches the hub, a WARN, rc 1" || fail "20. $tp (rc $rc, hub: $(cat "$T/hub.log"); $out)"
done
fresh; logl 8 "sent c4.zip hub -> box (10 B, sha256 aa) as b-22 in 1 s, waiting for the box's receipt"
out="$(chain BOX_LINK_WATCH_TOPICS="other=abcd1234/csitea")"; rc=$?
[ "$rc" = 1 ] && [ "$(hub)" = 0 ] && pass "20. a box with no topic row: its fallback on another machine gets nothing through any hub, rc 1" || fail "20. no row (rc $rc, hub: $(cat "$T/hub.log"); $out)"

# 21. the topics file
printf '# c\nbox\t0956269e\tcsitea\nb2\tabcd1234ffff\tBad_WS\nb3\t12345678\n' >"$T/topics.tsv"
got="$(SNIPPET="spl_box_link_watch_topics $T/topics.tsv" in_orc)"
[ "$got" = "box=0956269e/csitea,b2=abcd1234/,b3=12345678/" ] && pass "21. the topics file -> box=topic8/workspace; a bad or missing workspace is empty" || fail "21. ($got)"
[ "$(SNIPPET="spl_box_link_watch_topics $PROJ_ROOT/cnf/box-link-watch/topics.tsv" in_orc)" = "box=0956269e/csitea" ] \
  && pass "21. the shipped row: box -> topic 0956269e in workspace csitea" || fail "21. shipped"

# 22. SPL-5522: the link's restart action. A stub `<home>/run` records each
# call and appends the effect line (a receipt) to the hub log. The clock is
# GW_NOW, never a sleep.
#   stuck 9 min -> the blocker, no restart; 11 min -> ONE restart and ONE
#   LINK RESTARTED note (before: the bundle; after: nothing left); stuck again
#   11 min later, within 30 min of the restart -> no second restart; 32 min
#   after the restart -> the next one; no action configured -> never; DRY_RUN
#   -> only the plan.
mkdir -p "$T/relay"
printf '#!/bin/sh\necho "$*" >>%q\n[ -f %q ] && cat %q >>%q\necho "OK now: the loop ran the cycle"\n' \
  "$T/restarts" "$T/effect" "$T/effect" "$L/rel.sh.20261104_100000.out.log" >"$T/relay/run"
chmod +x "$T/relay/run"
rs() { cat "$T/restarts" 2>/dev/null | grep -c . || true; }
effect() { printf ' INFO  %s UTC [rel][@box] [42] %s\n' "$(stamp 0)" "$1" >"$T/effect"; }
rrun() { run BOX_LINK_WATCH_RESTART_ACTION=kick-now "$@"; }
fresh; rm -f "$T/restarts" "$T/effect"
logl 9 "sent r1.zip hub -> box (10 B, sha256 aa) as b-31 in 1 s, waiting for the box's receipt"
out="$(rrun)"
[ "$(n)" = 1 ] && [ "$(rs)" = 0 ] && grep -q 'LINK STUCK' "$T/sent" && pass "22. stuck 9 min -> the blocker, no restart" || fail "22. 9 min ($(rs) restarts, $(n): $out)"
later 2; effect "delivered r1.zip to box1: marked sent; relay blob deleted"
out="$(rrun)"
[ "$(rs)" = 1 ] && grep -qx -- '-a kick-now' "$T/restarts" && [ "$(n)" = 2 ] \
  && grep -q '|--kind|note|--task|box-link-watch-abcd1234|--body|LINK RESTARTED on box `box`: stuck 11 min (since .*), ran `run -a kick-now` in the link checkout -> exit 0: `OK now: the loop ran the cycle`' "$T/sent" \
  && grep -q -- '- before: bundle r1.zip sent, no receipt' "$T/sent" && grep -q -- '- after: no condition left' "$T/sent" \
  && pass "22. stuck 11 min -> ONE restart of the link, ONE LINK RESTARTED note with the state before and after" || fail "22. 11 min ($(rs) restarts, $(n): $(cat "$T/sent"); $out)"
rm -f "$T/effect"; later 1; out="$(rrun)"
[ "$(rs)" = 1 ] && grep -q 'LINK CLEARED' <<<"$(last)" && pass "22. ...the next run: CLEARED, no second restart" || fail "22. clear ($(rs) restarts: $(cat "$T/sent"); $out)"
logl 0 "sent r2.zip hub -> box (10 B, sha256 aa) as b-32 in 1 s, waiting for the box's receipt"
later 11; out="$(rrun)"
[ "$(rs)" = 1 ] && grep -q 'no restart' <<<"$out" && grep -q 'bundle r2.zip sent, no receipt, since' "$T/sent" \
  && pass "22. stuck again 11 min, 12 min after the restart -> the blocker, no second restart" || fail "22. within 30 ($(rs) restarts: $out)"
later 20; out="$(rrun)"
[ "$(rs)" = 2 ] && grep -q -- '- before: bundle r2.zip sent, no receipt' <<<"$(last)" && grep -q -- '- after: bundle r2.zip sent, no receipt' <<<"$(last)" \
  && pass "22. 32 min after the restart, still stuck -> the next restart; after names what is left" || fail "22. after 30 ($(rs) restarts: $(last); $out)"
fresh; rm -f "$T/restarts"; logl 11 "sent r3.zip hub -> box (10 B, sha256 aa) as b-33 in 1 s, waiting for the box's receipt"
out="$(run)"
[ "$(rs)" = 0 ] && [ "$(n)" = 1 ] && ! grep -q RESTARTED "$T/sent" && pass "22. no restart action configured -> no restart (alert only)" || fail "22. none ($(rs): $out)"
fresh; logl 11 "sent r3.zip hub -> box (10 B, sha256 aa) as b-33 in 1 s, waiting for the box's receipt"; out="$(rrun DRY_RUN=1)"
[ "$(rs)" = 0 ] && grep -q '^PLAN restart box box: `run -a kick-now` in the link checkout (stuck since .*: bundle r3.zip sent, no receipt)' <<<"$out" \
  && pass "22. DRY_RUN -> the restart is only planned" || fail "22. dry ($(rs): $out)"
out="$(rrun BOX_LINK_WATCH_RESTART_ACTION='x; rm -rf /')"; rc=$?
[ "$rc" != 0 ] && [ "$(rs)" = 0 ] && grep -q 'FATAL BOX_LINK_WATCH_RESTART_ACTION must be an action name' <<<"$out" \
  && pass "22. a restart action that is not an action name -> refused" || fail "22. bad action (rc $rc: $out)"

# W1 (R7 a-668): a state dir that cannot be written, with st.json and its
# lock left from earlier runs -> the restart is not recorded, so it never
# runs: 0 restarts in 3 one-minute ticks (was 3), a WARN, rc 1.
fresh; rm -f "$T/restarts"; rm -rf "$T/ro"; mkdir -p "$T/ro"; echo '{}' >"$T/ro/st.json"; : >"$T/ro/st.json.lock"; chmod 0555 "$T/ro"
logl 11 "sent r4.zip hub -> box (10 B, sha256 aa) as b-34 in 1 s, waiting for the box's receipt"
rcs=""; for _ in 1 2 3; do out="$(rrun BOX_LINK_WATCH_STATE="$T/ro/st.json")"; rcs="$rcs$?"; later 1; done
chmod 0755 "$T/ro"
[ "$(rs)" = 0 ] && [ "$rcs" = 111 ] && grep -q 'the restart could not be recorded in .*: no restart' <<<"$out" && ! grep -q RESTARTED "$T/sent" \
  && pass "22. state dir not writable -> no restart in 3 runs (never one per run), a WARN, rc 1" || fail "22. ro state ($(rs) restarts, rcs $rcs: $out)"
rm -rf "$T/ro"; mkdir -p "$T/ro"; chmod 0555 "$T/ro"; out="$(rrun BOX_LINK_WATCH_STATE="$T/ro/st.json")"; rc=$?; chmod 0755 "$T/ro"
[ "$rc" = 1 ] && [ "$(rs)" = 0 ] && grep -q "FATAL cannot open $T/ro/st.json.lock" <<<"$out" && ! grep -q 'another box link watch run holds' <<<"$out" \
  && pass "22. the lock file cannot be created -> FATAL rc 1, not 'another run holds it'" || fail "22. ro lock (rc $rc: $out)"
# W2 (R7 a-668): after a restart that delivers the bundle, a box log quiet
# for 5 min (> GW_QUIET_S, nothing left in flight) is no condition: after
# says "no condition left", as the next run's CLEARED does.
fresh; rm -f "$T/restarts" "$T/effect"
logl 11 "sent r5.zip hub -> box (10 B, sha256 aa) as b-35 in 1 s, waiting for the box's receipt"
touch -d "@$(( NOW - 300 ))" "$R/box/inbound/archived/<x>-log.box.h1.20261104.log"
effect "delivered r5.zip to box1: marked sent; relay blob deleted"; out="$(rrun)"
[ "$(rs)" = 1 ] && grep -q -- '- after: no condition left' <<<"$(last)" && ! grep -q -- '- after: the box log' <<<"$(last)" \
  && pass "22. after the restart a quiet box log with nothing in flight is no condition -> after: no condition left" || fail "22. after filter ($(rs): $(last); $out)"

# 23. SPL-6490: the box's own logs are named <x>-log.<action>.<host>.<ts>.rc<N>.log
# (no .box.); they count for condition c, and a box log of neither form fires it.
# A bundle stays unreceipted; the watch runs now and 8 min later (c with no box
# log at all counts from the first run that saw it, as in case 6).
DH="$R/box/inbound/archived/<x>-log.<action>.<host>.20261104T100000Z.rc0.log"
c23() {
  fresh; rm -f "$R/box/inbound/archived/"*-log.box.*
  [ "$1" = none ] || touch -d "@$(( NOW - $1 ))" "$DH"
  logl 2 "sent b23.zip hub -> box (10 B, sha256 aa) as b-23 in 1 s, waiting for the box's receipt"
  run >/dev/null; NOW=$(( NOW + 8 * 60 ))
  [ "$1" = 60 ] && touch -d "@$(( NOW - 60 ))" "$DH"
  [ "$1" = none ] && [ "${2:-}" = line ] && logl 1 "received ${DH##*/} (10 B)"
  out="$(run)"
}
c23 60
[ "$(n)" = 1 ] && grep -q 'bundle b23.zip sent, no receipt' "$T/sent" && ! grep -q 'box log' "$T/sent" \
  && pass "23. an rc0 box log received 1 min ago, no *-log.box.* -> the blocker names the bundle, not the box log" || fail "23. rc0 fresh ($(n): $(cat "$T/sent"); $out)"
c23 0
[ "$(n)" = 1 ] && grep -q 'the box log is not advancing (last received .*), since .* (8 min). Evidence: `newest box log file inbound/archived/<x>-log.<action>.<host>.20261104T100000Z.rc0.log`' "$T/sent" \
  && pass "23. ...that log 8 min old -> c fires, its evidence names the file" || fail "23. rc0 quiet ($(n): $(cat "$T/sent"); $out)"
c23 none
[ "$(n)" = 1 ] && grep -q 'no box log received in the last 6 h, since .* (8 min)' "$T/sent" \
  && pass "23. no box log of either form -> c fires: no box log received" || fail "23. none ($(n): $(cat "$T/sent"); $out)"
c23 none line
[ "$(n)" = 1 ] && ! grep -q 'box log' "$T/sent" \
  && pass "23. no file, but the hub's received line for an rc0 box log 1 min ago -> no c" || fail "23. line ($(n): $(cat "$T/sent"); $out)"

[ "$fails" -eq 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
