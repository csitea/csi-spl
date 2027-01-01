#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_alert_issue_tick (SPL-4828) on the 11-02 replay shape, every
# source and every write stubbed (ALERT_ISSUE_*_CMD, ALERT_ISSUE_RUN):
#   1. 8 alerts (3 lane-map #alerts posts, 1 deploy-lag post, the WARN and the
#      CRITICAL disk note of one mount, 2 GCP incidents of one policy) make 4
#      fingerprints; the WARN + CRITICAL pair is one of them (n=2)
#   1b. the bracketed detail of an alert is not its fingerprint, and a
#      recovery notice ("back after", "recovered") files nothing
#   2. the dry run (default) prints 4 PLAN lines and files, comments and
#      enqueues nothing; the live state file is not written
#   3. live, the cap of 3 lanes a day: 4 issues, and 3 asks + 3
#      enqueues with a read-only brief each; the 4th fingerprint issue only
#   5. a repeat of an open issue's alert: 1 comment, 0 issues, 0 enqueues;
#      the same alert read again (its ref seen): nothing
#   4. a dismissed (diss) issue mutes its fingerprint (SPL-8128, SPL-8092
#      re-filed prio 1 after the owner's diss): it fires again with no lane
#      cap in the way: ONE comment on that issue, no new issue, no lane.
#      RED CONTROL: the parent code files a new issue and a lane
#   5b. an empty state (a holder on another box): the hub's open issue with
#      the "[fp:<hash>]" title gets the comment, no second issue
#   5c. an empty state: the hub's DONE issue of the fingerprint and an alert
#      before its fix: held, never filed twice; the lanes recorded in the
#      hub's issues ("alert-lane-at:") count toward the 3 a day
#   6. a done issue: an alert before the fix commit landed is held (no
#      reopen, no lane); one after it reopens it (todo) with a lane
#   7. a create that fails leaves the fingerprint out of the state, so the
#      next tick files it
#   7b. a reopen with a lane whose update fails: the lane is taken back out
#      of the day count and the fingerprint's last_lane_at (N1)
#   3b. no action the tick runs, and no source read, inherits its lock
#       fd 6 (round-2 N2, round-3 N3)
#   10. the orch role moves during the reads: nothing filed, no state
#      written; it moves between two writes: the first stays, the rest are
#      rolled back (round-2 W1)
#   10c. it moves after a create and before a reopen: the reopen is held
#      (round-3 N2)
#   10d. it moves after a comment: the next comment is held (round-4 N2)
#   8. ALERT_ISSUE=0 does nothing; the orch role on another box does nothing;
#      a live run without ALERT_ISSUE_DISCUSSION is refused
#   9. do_spl_asks_tick starts the alert tick only on the holder's machine
#      and never under SPOOL_TEST=1 unless ALERT_ISSUE_IN_TESTS=1
#   11. the disk source finds an absolute spool with none on PATH (SPL-5164)
#   12. the GCP source drops the one-project pins the lease loop exports, and
#       still asks for every env of ALERT_ISSUE_GCP_ENVS (SPL-5164)
#   13. an archived ALERT_ISSUE_DISCUSSION refuses the enqueue (SPL-5671, its
#       FATAL line read from spl-spawn-enqueue.func.sh): each lane is re-raised
#       on a fresh #alerts topic (an #alerts alert's own live topic: no post),
#       then the refused ask is closed; ONE note to the holder, rc 3. The post
#       fails: no ask closed, "NOT re-raised" in the ERROR line and the note.
#       Another refusal, or a live discussion: rc 0, no note; the fold never
#       reads the fresh-topic post as an alert (SPL-6720)
#   14. only an agent's post in #alerts is an alert (SPL-7365, the b622b060
#       shape of 2026-12-05): a member's (HUM-10) post files no issue and no
#       lane, and is not read again; a topic whose opening post was not read
#       (only replies came back) files nothing and is read again; a real
#       alert of the same tick still files. RED CONTROL: the same subject
#       with an agent's opener files.
#   15. a reply in an old #alerts topic is no new alert (SPL-7699, the
#       e4cc37b8 shape of 2026-12-10): a topic seen, then forgotten, with a
#       9-day-old opener and a fresh agent reply files nothing; a relay whose
#       subject is its "from_agent: " header is skipped; a topic seen 10 days
#       ago is still seen (14 d, past the hub's 168 h #alerts retention);
#       an agent opener with no usable ts fails closed (unread, skipped),
#       an offset ts (+02:00) is parsed, and an undated copy never masks
#       the dated opener (R7 W1, N1, N2).
#       Control: a new alert opened in the window still files.
#   16. the issue starts at its alert's priority (SPL-10195, spec 175 3.5): an
#       #alerts alert at its discussion's (4 -> 4, 1 -> 1; two under one
#       fingerprint -> the higher; none set -> 3), a GCP policy at its own, a
#       disk note at 1; the lane's brief carries the same. An earlier issue of
#       any priority is found again, and a list cut or not read files nothing
#       until it is whole. RED CONTROL: the parent code files all at 1 and
#       does not find an issue at 4.
#   17. an alert that comes back worse raises its open issue (SPL-10195 part
#       6): a GCP alert at 2 and its open issue at 4 that no person set
#       (priority_by_member false): raised to 2, one line; the next tick
#       writes nothing. A person's 4 stays 4; an old hub (no field), a milder
#       alert, a dismissed issue and a cut list raise nothing; a refused write
#       is one line, the tick goes on, no later tick tries it again and the
#       next new alert raises; DRY_RUN=1 prints the raise. Priorities 0
#       (unknown) and 2 in one group give 2.
#       RED CONTROL: the parent code never raises; a plain min gives 0.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SP="$T/spool" S="$T/src"
mkdir -p "$SP/dispatch/briefs" "$S"
printf 'LEASE_ENV=dev\nLEASE_TENANT=t1\n' >"$SP/dispatch/lease.conf"
NOW=1793620800 # 2026-11-02T12:00:00Z
DISC=6c9aa54b-f876-4ff5-951a-a74f17166904

cat >"$S/alerts.json" <<'EOF'
{"topics":[
{"task_id":"0b9e4c1a-1111-4aaa-8bbb-000000000001","subject":"**ALERT** lane map on sat: the hub did not answer 3 tries in a row (fleet f1), so the lane map sees that machine only. At most one such alert per box per 15 min.","last_ts":"2026-11-02T09:01:02Z"},
{"task_id":"0b9e4c1a-1111-4aaa-8bbb-000000000002","subject":"**ALERT** lane map on sat: the hub did not answer 5 tries in a row (fleet f1), so the lane map sees that machine only. At most one such alert per box per 15 min.","last_ts":"2026-11-02T09:31:40Z"},
{"task_id":"0b9e4c1a-1111-4aaa-8bbb-000000000003","subject":"**ALERT** lane map on sat: the hub did not answer 4 tries in a row (fleet f1), so the lane map sees that machine only. At most one such alert per box per 15 min.","last_ts":"2026-11-02T10:12:09Z"},
{"task_id":"0b9e4c1a-1111-4aaa-8bbb-000000000004","subject":"**ALERT** deploy lag prd: v1.4.312 is 47 min behind master 3f2a9c1d","last_ts":"2026-11-02T10:40:00Z"}
]}
EOF
cat >"$S/disk.ndjson" <<'EOF'
{"body":"DISK HEADROOM sat (u): /mnt/data (ext4, /dev/sdb) blocks 88% >= 85%; top growers 7d: var-tmp +326.3MB/d","from":"c-001","kind":"note","msg_id":"47b6bfdc-ab92-43bf-b737-98bda0e0cb59","task_id":"disk-headroom","ts":"2026-11-02T04:37:03Z","v":1}
{"body":"DISK HEADROOM sat (u): CRITICAL /mnt/data (ext4, /dev/sdb) blocks 92% >= 92%: the disk is about to fill; top growers 7d: var-tmp +326.3MB/d","from":"c-001","kind":"note","msg_id":"9273a247-f956-49a3-b4b3-3fbe5df85337","task_id":"disk-headroom","ts":"2026-11-02T10:07:23Z","v":1}
EOF
cat >"$S/gcp.txt" <<'EOF'
== prd (csi-spl-prd)
== alert incidents 2026-11-01T12:00Z .. 2026-11-02T12:00Z (rebuilt from each policy's own condition)
TYPE                                       COUNT FIRST             LAST              SERIES RESOURCE
hub 5xx rate                                   2 2026-11-02T03:10Z 2026-11-02T08:20Z      1 spool-hub
== incidents (open .. last violating point, peak value)
2026-11-02T03:10Z .. 2026-11-02T03:25Z  hub 5xx rate                               peak=0.12  spool-hub
2026-11-02T08:05Z .. 2026-11-02T08:20Z  hub 5xx rate                               peak=0.3  spool-hub
EOF

# The run stub: every action logged with the vars a test asserts on.
cat >"$T/run" <<EOF
#!/bin/bash
a="\$2"
[ -e /proc/self/fd/6 ] && echo "\$a" >>"$T/fd6.log"
echo "\$a ref=\${ISSUE_REF:-} st=\${ISSUE_STATUS:-} prio=\${ISSUE_PRIORITY:-} epic=\${ISSUE_EPIC:-} disc=\${ISSUE_DISCUSSIONS:-} class=\${SPAWN_CLASS:-} place=\${SPAWN_PLACE:-} topic=\${ASK_TOPIC:-} by=\${ASK_BY:-}\${ASK_FROM:-} dry=\${DRY_RUN:-} origin=\${DESK_ORIGIN:-} adisc=\${ASK_DISCUSSION:-} chan=\${DESK_CHANNEL:-} aid=\${ASK_ID:-}" >>"$T/calls.log"
case "\$a" in
  do_spl_issue_status) printf 'issue-status\t%s\t%s\n' "\$ISSUE_REF" "\$(cat "$T/status.\$ISSUE_REF" 2>/dev/null || echo wip)" ;;
  do_spl_issue_list)
    # ISSUE_STATUS unset = the open statuses only, as do_spl_issue_list does
    f="\${ISSUE_STATUS-unset}"
    [ -f "$T/list.fail" ] && { echo "FATAL hub down"; exit 1; }
    { cat "$T/hub-open.json" 2>/dev/null || echo '{"result":{"issues":[]}}'; } |
      jq -c --arg p "\${ISSUE_PRIORITY:-}" '.result.issues |= map(select(\$p == "" or ((.priority // 1) | tostring) == \$p))' |
      if [ "\$f" = unset ]; then jq -c '.result.issues |= map(select(.status != "done" and .status != "diss"))'; else cat; fi ;;
  do_spl_issue_create)
    [ -f "$T/create.fail" ] && { echo "FATAL hub down"; exit 1; }
    cat "\$ISSUE_DESCRIPTION_FILE" >>"$T/desc.log" 2>/dev/null
    echo "ctx=\${ISSUE_CONTEXT:-}" >>"$T/ctx.log"
    echo "scope=\${ISSUE_SCOPE:-}" >>"$T/scope.log"
    echo "accept=\${ISSUE_ACCEPTANCE:-}" >>"$T/accept.log"
    echo "anchor=\${ISSUE_ANCHOR:-}" >>"$T/anchor.log"
    echo "type=\${ISSUE_TYPE_PRIO:-} prio=\${ISSUE_PRIORITY:-}" >>"$T/type.log"
    ( . "$PROJ_ROOT/lib/bash/funcs/spl-desk-issue.func.sh"; . "$PROJ_ROOT/src/bash/run/spl-issue-create.func.sh"
      do_log() { :; }; spl_issue_create_epic_spec() { :; }
      spl_desk_issue() { local p=; for x in "\$@"; do [ "\$p" = --description-file ] && cat "\$x" >>"$T/sent-desc.log"; p="\$x"; done
        printf '%s|' "\$@" >>"$T/sent.log"; echo >>"$T/sent.log"; }
      do_spl_issue_create )
    n=\$(cat "$T/n" 2>/dev/null || echo 100); n=\$((n + 1)); echo \$n >"$T/n"
    # the hub's rule: the named priority, else the highest set on a linked discussion, else 5
    p="\${ISSUE_PRIORITY:-}"
    [ -n "\$p" ] || p="\$(for d in \${ISSUE_DISCUSSIONS//,/ }; do cat "$T/tprio.\$d" 2>/dev/null; done | sort -n | sed -n 1p)"
    echo "SPL-\$n \${p:-5}" >>"$T/filed.log"
    echo "{\"result\":{\"issue\":{\"key\":\"SPL-\$n\",\"priority\":\${p:-5}}}}"
    [ -f "$T/move.after.create" ] && echo "c-001@box-b 1" >"$SP/dispatch/lease.orch"
    true ;;
  do_spl_issue_update) [ -f "$T/update.fail" ] && { echo "FATAL hub down"; exit 1; }; echo ok ;;
  do_spl_issue_comment) [ -f "$T/move.after.comment" ] && echo "c-001@box-b 1" >"$SP/dispatch/lease.orch"; echo ok ;;
  do_spl_spawn_enqueue)
    # the SPL-5671 refusal, rendered from do_spl_spawn_enqueue's own line (case 13)
    [ -f "$T/archived.\${ASK_DISCUSSION:-none}" ] && { cat "$T/archived.\$ASK_DISCUSSION"; exit 1; }
    [ -f "$T/refuse.other" ] && { echo "FATAL ask \${ASK_ID%%-*} not queued: the brief has no Epic: line"; exit 1; }
    echo ok ;;
  do_spl_desk_post)
    [ -f "$T/post.fail" ] && { echo "FATAL unknown_channel"; exit 1; }
    n=\$(cat "$T/posts" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n >"$T/posts"
    echo "{\"env\":\"dev\",\"channel\":\"\$DESK_CHANNEL\",\"send\":{\"delivery\":\"hub\",\"msg_id\":\"m\$n\",\"task_id\":\"1886f34f-96c8-49e4-ac70-96c850d9113\$n\"}}" ;;
  *) echo ok ;;
esac
EOF
chmod +x "$T/run"

# The opener stub (the hub-tail of one #alerts topic): an agent's post whose
# first line is the topic's subject in $S/alerts.json; $T/hum.<id> makes it a
# member's (HUM-10) post, $T/reply.<id> a read with only an agent's reply.
cat >"$T/opener" <<EOF
#!/bin/bash
if [ -f "$T/reply.\$1" ]; then
  echo '{"from":"c-002","ts":"2026-11-02T11:00:00Z","kind":"blocker","body":"**Nothing is running for this topic** (a reply)"}'; exit 0
fi
who=c-001; [ -f "$T/hum.\$1" ] && who=HUM-10
jq -c --arg id "\$1" --arg who "\$who" '.topics[] | select(.task_id == \$id) |
  {from: \$who, ts: .last_ts, kind: "note", task_id: .task_id, body: (.subject + "\n\ndetail")}' "$S/alerts.json"
EOF
chmod +x "$T/opener"
# the opener files of a fold-only dir, as the tick writes them
openers() {  # DIR [WHO]
  mkdir -p "$1/opener"
  jq -c --arg who "${2:-c-001}" '.topics[] | {task_id, from: $who, ts: .last_ts, body: .subject}' "$1/alerts.json" |
    while IFS= read -r l; do printf '%s\n' "$l" >"$1/opener/$(jq -r .task_id <<<"$l").ndjson"; done
}

tick() {
  SNIPPET='do_spl_alert_issue_tick' in_orc SPOOL_ROOT="$SP" ALERT_ISSUE_NOW="${AT:-$NOW}" ALERT_ISSUE_BOX=sat \
    ALERT_ISSUE_HOLDER=c-001@sat ALERT_ISSUE_RUN="$T/run" DESK_AGENT=c-001 ALERT_ISSUE_FIRST_SINCE_S=43200 ALERT_ISSUE_GIT_DIR="${GITD:-$T/nogit}" \
    ALERT_ISSUE_ALERTS_CMD="cat $S/alerts.json" ALERT_ISSUE_DISK_CMD="cat $S/disk.ndjson" \
    ALERT_ISSUE_GCP_CMD="cat $S/gcp.txt" ALERT_ISSUE_OPENER_CMD="$T/opener" ALERT_ISSUE_DISCUSSION="$DISC" "$@" 2>&1
}
reset() { rm -rf "$SP/dispatch/alert-issue" "$T/calls.log" "$T/desc.log" "$T/ctx.log" "$T/n" "$T/create.fail" "$T/filed.log" "$T"/status.* "$SP/dispatch/briefs"/*; }
count() { grep -c "^$1 " "$T/calls.log" 2>/dev/null; }
ST="$SP/dispatch/alert-issue/state.json"

# 1 + 2: the dry run
reset; out="$(tick)"
plans="$(grep -c '^PLAN file ' <<<"$out")"
[[ "$plans" == 4 ]] && pass "1. 8 alerts -> 4 fingerprints (4 PLAN file lines)" || fail "1. want 4 PLAN file lines, got $plans: $out"
grep -q '^PLAN file .* n=2 .*/mnt/data' <<<"$out" && pass "1. the WARN and the CRITICAL of /mnt/data are one fingerprint (n=2)" ||
  fail "1. the disk pair is not one n=2 fingerprint: $(grep mnt <<<"$out")"
grep -q '^PLAN file .* n=3 .*lane map on sat' <<<"$out" && pass "1. the 3 lane-map alerts are one fingerprint" ||
  fail "1. lane-map alerts not folded: $(grep 'lane map' <<<"$out")"
w="$(grep -cE '^do_spl_(issue_(create|comment|update)|ask_put|spawn_enqueue) ' "$T/calls.log" 2>/dev/null)"
[[ "${w:-0}" == 0 && ! -e "$ST" && -s "$SP/dispatch/alert-issue/state.dry.json" ]] &&
  pass "2. dry run: no write, the live state untouched (dry state kept apart)" || fail "2. dry run wrote: $w writes, state $(ls "$SP/dispatch/alert-issue")"

# 1b: the fold alone on the 11-04 #alerts shapes: one alert's bracketed
# detail (other seats each time) is not its fingerprint; a recovery is no alert
F="$T/fold"; mkdir -p "$F"
cat >"$F/alerts.json" <<'EOJ'
{"topics":[
{"task_id":"0b9e4c1a-2222-4aaa-8bbb-000000000001","subject":"NO-LOCAL-AGENT dispatch on sat: it holds dispatch (c-002@sat) with no seat able to act (c-002: wd S2: HIT 5s ago; c-003: stalled pid=2761343","last_ts":"2026-11-04T07:00:00Z"},
{"task_id":"0b9e4c1a-2222-4aaa-8bbb-000000000002","subject":"NO-LOCAL-AGENT dispatch on sat: it holds dispatch (g-002@sat) with no seat able to act (g-002: stalled pid=3416351: You hit your weekly limi","last_ts":"2026-11-04T08:00:00Z"},
{"task_id":"0b9e4c1a-2222-4aaa-8bbb-000000000003","subject":"Box box-b back after 30 healthy min","last_ts":"2026-11-04T09:00:00Z"}
]}
EOJ
echo '{}' >"$F/issues.json"; openers "$F"
fo="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" 1793800000 "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$fo")" == 1 && "$(jq '.actions[0].n' <<<"$fo")" == 2 ]] &&
  pass "1b. two NO-LOCAL-AGENT alerts with other (detail): one fingerprint, n=2; the 'back after' notice files nothing" ||
  fail "1b. fold: $(jq -c '[.actions[] | {fp, n}]' <<<"$fo")"

# 3: live, the default cap of 3 lanes a day
reset; out="$(tick DRY_RUN=0)"
c="$(count do_spl_issue_create)" q="$(count do_spl_spawn_enqueue)" k="$(count do_spl_ask_put)"
[[ "$c" == 4 && "$q" == 3 && "$k" == 3 ]] && grep -q 'INFO alert issue tick: 4 fingerprint(s): 4 new, .* 3 lane(s)' <<<"$out" &&
  pass "3. live: 4 issues, 3 asks, 3 enqueues: the 4th fingerprint on a 3-lane day is issue only" ||
  fail "3. want 4 issues 3 asks 3 enqueues, got create $c ask $k enqueue $q: $out"
grep -q "^do_spl_issue_create .* prio= epic=SPL-2364 disc=0b9e4c1a-1111-4aaa-8bbb-000000000001,[^ ]*2,[^ ]*3 " "$T/calls.log" &&
  grep -q "^do_spl_issue_create .* prio=1 .* disc=$DISC " "$T/calls.log" && grep -q "^do_spl_issue_create .* prio=2 .* disc=$DISC " "$T/calls.log" &&
  pass "3. the epic, an #alerts issue links its topics and names no priority, the disk one is at 1, the 5xx one at 2" || fail "3. issue fields: $(grep create "$T/calls.log")"
grep -q '^do_spl_spawn_enqueue .* class=bug place=claude:alert-[0-9a-f]\{8\}-202611021200 topic= by=c-001@sat' "$T/calls.log" &&
  pass "3. enqueue: SPAWN_CLASS=bug, SPAWN_PLACE=claude:<slug>, ASK_BY the holder" || fail "3. enqueue: $(grep enqueue "$T/calls.log")"
b="$(find "$SP/dispatch/briefs" -name "*.md" -printf "%f\n" | sort | sed -n 1p)"
if [[ "$(ls "$SP/dispatch/briefs" | wc -l)" == 3 ]] && grep -q '^Origin-Issue: SPL-10[1-4]$' "$SP/dispatch/briefs/$b" &&
   ! grep -q '^Issue:' "$SP/dispatch/briefs/$b" && grep -qE '^Discussion: topic [0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' "$SP/dispatch/briefs/$b" &&
   grep -q '^Epic: SPL-2364$' "$SP/dispatch/briefs/$b" && grep -q '^Spec: csi-spl-doc/specs/146' "$SP/dispatch/briefs/$b" &&
   grep -q 'Edit any file, commit or push' "$SP/dispatch/briefs/$b" && grep -q 'fingerprint: `fp:' "$SP/dispatch/briefs/$b"; then
  pass "3. 3 briefs: Origin-Issue (never Issue:, so the lane files its own and the alert issue stays open), discussion, epic, spec, fingerprint, read-only"
else fail "3. briefs: $(ls "$SP/dispatch/briefs"); $(head -12 "$SP/dispatch/briefs/$b" 2>/dev/null)"; fi
u='[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}'
[[ "$(grep -c '^do_spl_ask_put ' "$T/calls.log")" == 3 && "$(grep -cE "^do_spl_ask_put .* topic=$u " "$T/calls.log")" == 3 ]] &&
  grep -qE "^do_spl_ask_put .* topic=0b9e4c1a-1111-4aaa-8bbb-000000000001 " "$T/calls.log" &&
  pass "3. every ask topic is a full uuid (the lane row's discussion): an #alerts lane its topic" || fail "3. ask topics: $(grep ask_put "$T/calls.log")"
# SPL-8203: each filed alert issue carries its Context / Why value
# (ISSUE_CONTEXT, a flag of do_spl_issue_create). RED without it in spl_ai_file.
[[ "$(grep -c '^ctx=alert fp:[0-9a-f]* from .* fired [0-9]* time(s); an alert is a fault someone must fix: ' "$T/ctx.log")" -ge 1 ]] &&
  ! grep -qx 'ctx=' "$T/ctx.log" && pass "3. SPL-8203: every filed alert issue passes ISSUE_CONTEXT" || fail "3. ctx: $(cat "$T/ctx.log" 2>&1)"
# SPL-8204: and its Scope & Non-Goals value, a bug's reproduction and
# expected vs actual (ISSUE_SCOPE). RED without it in spl_ai_file.
[[ "$(grep -c '^scope=a bug: reproduction: .* raises alert fp:[0-9a-f]*; expected: no alert, actual: it fired [0-9]* time(s); ' "$T/scope.log")" -ge 1 ]] &&
  ! grep -qx 'scope=' "$T/scope.log" && pass "3. SPL-8204: every filed alert issue passes ISSUE_SCOPE" || fail "3. scope: $(cat "$T/scope.log" 2>&1)"
# SPL-8205: and its Acceptance Criteria value, the alert stops firing
# (ISSUE_ACCEPTANCE). RED without it in spl_ai_file.
[[ "$(grep -c '^accept=alert fp:[0-9a-f]* no longer fires from .* after the fix, and a test that reproduces the fault is green$' "$T/accept.log")" -ge 1 ]] &&
  ! grep -qx 'accept=' "$T/accept.log" && pass "3. SPL-8205: every filed alert issue passes ISSUE_ACCEPTANCE" || fail "3. accept: $(cat "$T/accept.log" 2>&1)"
# SPL-8206: and its Traceability anchor value, epic, spec and discussion
# (ISSUE_ANCHOR). RED without it in spl_ai_file.
[[ "$(grep -cE "^anchor=epic SPL-2364, spec csi-spl-doc/specs/146-reliability-round, discussion /t/$u\$" "$T/anchor.log")" -ge 1 ]] &&
  ! grep -qx 'anchor=' "$T/anchor.log" && pass "3. SPL-8206: every filed alert issue passes ISSUE_ANCHOR" || fail "3. anchor: $(cat "$T/anchor.log" 2>&1)"
# SPL-8207: and its Type & Priority value, the priority it is filed with
# (ISSUE_TYPE_PRIO). RED without it in spl_ai_file.
[[ "$(sort -u "$T/type.log")" == $'type=Bug prio=\ntype=Bug, prio 1 prio=1\ntype=Bug, prio 2 prio=2' ]] &&
  pass "3. SPL-8207: every filed alert issue passes ISSUE_TYPE_PRIO, its own priority" || fail "3. type: $(cat "$T/type.log" 2>&1)"
# SPL-9355: through the real do_spl_issue_create the five are flags and the
# description has no line of them. RED on the code before it: it has.
[[ "$(grep -cE '\|--context\|alert fp:.*\|--scope\|a bug: .*\|--acceptance\|alert fp:.*\|--anchor\|epic SPL-2364, .*\|--type\|Bug\|$' "$T/sent.log")" == 4 ]] &&
  [[ -s "$T/sent-desc.log" ]] && ! grep -qE '^(Context / Why|Scope & Non-Goals|Acceptance Criteria|Traceability anchor|Type & Priority):' "$T/sent-desc.log" &&
  pass "3. SPL-9355: the 4 issues send the attributes as flags, no line in the description" || fail "3. flags: $(cat "$T/sent.log" "$T/sent-desc.log" 2>&1)"
[[ "$(grep -c "^alert-lane-at: $NOW\$" "$T/desc.log")" == 3 ]] && pass "3. the 3 lane issues record alert-lane-at in their description, the 4th none" ||
  fail "3. lane markers: $(grep -c alert-lane-at "$T/desc.log")"
[[ "$(jq '[.fps[] | select(.key | test("^SPL-"))] | length' "$ST")" == 4 ]] && pass "3. the state maps 4 fingerprints to their keys" ||
  fail "3. state: $(jq -c .fps "$ST")"

[[ ! -e "$T/fd6.log" ]] && pass "3b. no issue, ask or enqueue action inherits the tick's lock fd 6" || fail "3b. fd 6 leaked into: $(sort -u "$T/fd6.log" | tr '\n' ' ')"
# ... nor a source read (spl_ai_src's 6>&-, round-3 N3): a dry tick, a disk source that logs fd 6
printf '#!/bin/sh\n[ -e /proc/self/fd/6 ] && echo disk >>"%s"\ncat "%s"\n' "$T/fd6src.log" "$S/disk.ndjson" >"$T/fd6-src"; chmod +x "$T/fd6-src"
rm -f "$SP/dispatch/alert-issue/state.dry.json"; out="$(tick ALERT_ISSUE_DISK_CMD="$T/fd6-src")"
[[ ! -e "$T/fd6src.log" ]] && grep -q 'PLAN ' <<<"$out" && pass "3b. no source read inherits the tick's lock fd 6" ||
  fail "3b. fd 6 leaked into a source read: $(cat "$T/fd6src.log" 2>/dev/null) $out"

# 5: a repeat folds into the open issue
cp "$S/alerts.json" "$T/alerts.keep"
jq '.topics = [{task_id: "0b9e4c1a-1111-4aaa-8bbb-000000000009", subject: "**ALERT** lane map on sat: the hub did not answer 7 tries in a row (fleet f1), so the lane map sees that machine only. At most one such alert per box per 15 min.", last_ts: "2026-11-02T12:05:00Z"}]' \
  "$T/alerts.keep" >"$S/alerts.json"
: >"$T/calls.log"; out="$(AT=$((NOW + 600)) tick DRY_RUN=0)"
c="$(count do_spl_issue_create)" m="$(count do_spl_issue_comment)" q="$(count do_spl_spawn_enqueue)"
[[ "$c" == 0 && "$m" == 1 && "$q" == 0 ]] && pass "5. a repeat: 1 comment, 0 issues, 0 enqueues" || fail "5. repeat: create $c comment $m enqueue $q: $out"
: >"$T/calls.log"; out="$(AT=$((NOW + 1200)) tick DRY_RUN=0)"
[[ "$(count do_spl_issue_comment)" == 0 ]] && grep -q '0 fingerprint(s)' <<<"$out" && pass "5. the same alert read again: nothing" ||
  fail "5. re-read acted: $out"
: >"$T/calls.log"; out="$(AT=$((NOW + 1300)) tick DRY_RUN=0)"
[[ ! -s "$T/calls.log" ]] && pass "5. a tick before ALERT_ISSUE_EVERY_S does nothing" || fail "5. early tick acted: $(cat "$T/calls.log")"
cp "$T/alerts.keep" "$S/alerts.json"

# 4 (SPL-8128): a dismissed issue mutes its fingerprint. The lane-map issue
# is diss; the same alert fires again on a day with lanes to spare and no
# per-fingerprint gap (ALERT_ISSUE_LANE_GAP_S=0), so only the mute stops a lane
lmk="$(jq -r '[.fps[] | select(.fp | contains("lane map"))][0].key' "$ST")"
echo diss >"$T/status.$lmk"
jq '.topics = [{task_id: "0b9e4c1a-1111-4aaa-8bbb-00000000000a", subject: "**ALERT** lane map on sat: the hub did not answer 9 tries in a row (fleet f1), so the lane map sees that machine only. At most one such alert per box per 15 min.", last_ts: "2026-11-02T12:30:00Z"}]' \
  "$T/alerts.keep" >"$S/alerts.json"
mv "$S/disk.ndjson" "$T/disk.hold"; : >"$S/disk.ndjson"; mv "$S/gcp.txt" "$T/gcp.hold"; : >"$S/gcp.txt"
: >"$T/calls.log"; out="$(AT=$((NOW + 2400)) tick DRY_RUN=0 ALERT_ISSUE_LANES_PER_DAY=9 ALERT_ISSUE_LANE_GAP_S=0)"
[[ "$(count do_spl_issue_create)" == 0 && "$(count do_spl_spawn_enqueue)" == 0 && "$(count do_spl_ask_put)" == 0 ]] &&
  grep -q "^do_spl_issue_comment ref=$lmk " "$T/calls.log" && [[ "$(count do_spl_issue_comment)" == 1 ]] &&
  pass "4. a diss issue's fingerprint fires again: ONE comment on $lmk, no new issue, no lane (muted)" ||
  fail "4. diss mute: create $(count do_spl_issue_create) comment $(count do_spl_issue_comment) enqueue $(count do_spl_spawn_enqueue): $out"
[[ "$(jq -r --arg k "$lmk" '[.fps[] | select(.key == $k)] | length' "$ST")" == 1 ]] &&
  pass "4. the state keeps the diss key on the fingerprint, so the next repeat is muted too" || fail "4. state: $(jq -c .fps "$ST")"
mv "$T/disk.hold" "$S/disk.ndjson"; mv "$T/gcp.hold" "$S/gcp.txt"; cp "$T/alerts.keep" "$S/alerts.json"; rm -f "$T/status.$lmk"

# 5b: a holder on another box (an empty state) finds the open issue by its fp title
reset; cp "$T/alerts.keep" "$S/alerts.json"; cp "$S/disk.ndjson" "$T/disk.keep"; : >"$S/alerts.json"; : >"$S/gcp.txt"
h="$(python3 -c 'import hashlib; print(hashlib.sha1(b"disk|sat|/mnt/data|blocks").hexdigest()[:8])')"
printf '{"result":{"issues":[{"key":"SPL-77","title":"Alert: disk [fp:%s]"}]}}\n' "$h" >"$T/hub-open.json"
out="$(tick DRY_RUN=0)"
[[ "$(count do_spl_issue_create)" == 0 ]] && grep -q '^do_spl_issue_comment ref=SPL-77 ' "$T/calls.log" &&
  pass "5b. an empty state: the hub's open [fp:$h] issue gets the comment, no second issue" || fail "5b. backstop: $out $(cat "$T/calls.log")"
grep -q '^do_spl_issue_list ' "$T/calls.log" && pass "5b. the hub list reads every status (ISSUE_STATUS empty)" || fail "5b. no hub list"

# 5c (W4): a lease move. An empty state; the hub holds the disk fingerprint's
# DONE issue (its fix landed after the alerts) and a dismissed older one: the
# alerts are held, nothing filed. Three lanes recorded in other issues'
# descriptions in the last 24 h: the deploy-lag alert files with no lane
GW="$T/repo5c"; git -c init.defaultBranch=master init -q "$GW"
GIT_COMMITTER_DATE="@$NOW" GIT_AUTHOR_DATE="@$NOW" git -C "$GW" -c user.name=t -c user.email=t@example.com \
  commit -q --allow-empty -m "fix(orc, SPL-88): the disk" && git -C "$GW" update-ref refs/remotes/origin/master HEAD
jq -n --arg h "$h" --argjson t1 $((NOW - 3600)) --argjson t2 $((NOW - 7200)) --argjson t3 $((NOW - 90000)) '{result: {issues: [
  {key: "SPL-88", title: "Alert: disk [fp:\($h)]", status: "done", created_at: "2026-11-02T05:00:00Z", description: "x"},
  {key: "SPL-80", title: "Alert: disk [fp:\($h)]", status: "diss", created_at: "2026-11-01T05:00:00Z", description: "x"},
  {key: "SPL-91", title: "Alert: a [fp:aaaaaaa1]", status: "wip", created_at: "2026-11-02T09:00:00Z", description: "y\nalert-lane-at: \($t1)\n"},
  {key: "SPL-92", title: "Alert: b [fp:aaaaaaa2]", status: "wip", created_at: "2026-11-02T09:00:00Z", description: "y\nalert-lane-at: \($t2)\n"},
  {key: "SPL-93", title: "Alert: c [fp:aaaaaaa3]", status: "done", created_at: "2026-11-02T09:00:00Z", description: "y\nalert-lane-at: \($t2)\n"},
  {key: "SPL-94", title: "Alert: d [fp:aaaaaaa4]", status: "wip", created_at: "2026-11-01T09:00:00Z", description: "y\nalert-lane-at: \($t3)\n"}]}}' >"$T/hub-open.json"
printf 'done\n' >"$T/status.SPL-88"
jq '.topics = [.topics[3]]' "$T/alerts.keep" >"$S/alerts.json"; : >"$S/gcp.txt"
reset; printf 'done\n' >"$T/status.SPL-88"; out="$(GITD="$GW" tick DRY_RUN=0)"
[[ "$(count do_spl_issue_create)" == 1 && "$(count do_spl_spawn_enqueue)" == 0 ]] && ! grep -q '^do_spl_issue_comment ref=SPL-88' "$T/calls.log" &&
  grep -q "INFO held fp:$h SPL-88" <<<"$out" && ! grep -q '^alert-lane-at:' "$T/desc.log" &&
  pass "5c. a lease move: the hub's done SPL-88 holds the pre-fix disk alerts (no second issue); 3 hub lanes in 24 h: deploy lag files issue only" ||
  fail "5c. lease move: $out $(cat "$T/calls.log")"
[[ "$(jq '.lanes | length' "$ST")" == 3 ]] && pass "5c. the state's day count holds the 3 hub lanes (two of one tick at the same time both count; the 25 h old one not)" || fail "5c. lanes: $(jq -c .lanes "$ST")"
rm -f "$T/hub-open.json"; cp "$T/alerts.keep" "$S/alerts.json"; cp "$T/disk.keep" "$S/disk.ndjson"
cp "$S/gcp.txt" "$T/gcp.none"; cat >"$S/gcp.txt" <<'EOG'
== prd (csi-spl-prd)
2026-11-02T03:10Z .. 2026-11-02T03:25Z  hub 5xx rate                               peak=0.12  spool-hub
2026-11-02T08:05Z .. 2026-11-02T08:20Z  hub 5xx rate                               peak=0.3  spool-hub
EOG
reset; out="$(tick DRY_RUN=0)"

# 6: a done issue reopens only after its fix
GITD="$T/repo"
git -c init.defaultBranch=master init -q "$GITD"
key="$(jq -r '[.fps[] | select(.fp | startswith("gcp|"))][0].key' "$ST")"
fixed=$((NOW + 3000))
GIT_COMMITTER_DATE="@$fixed" GIT_AUTHOR_DATE="@$fixed" git -C "$GITD" -c user.name=t -c user.email=t@example.com \
  commit -q --allow-empty -m "fix(orc, $key): the 5xx" && git -C "$GITD" update-ref refs/remotes/origin/master HEAD
echo 'done' >"$T/status.$key"
gcp_at() { printf '== prd (csi-spl-prd)\n%s .. %s  hub 5xx rate  peak=0.5  spool-hub\n' "$1" "$1" >"$S/gcp.txt"; }
: >"$S/alerts.json"; : >"$S/disk.ndjson"
gcp_at 2026-11-02T12:40Z; : >"$T/calls.log"
out="$(AT=$((NOW + 3600)) GITD="$GITD" tick DRY_RUN=0)"
[[ "$(count do_spl_issue_update)" == 0 && "$(count do_spl_spawn_enqueue)" == 0 ]] && grep -q "INFO held fp:.* $key" <<<"$out" &&
  pass "6. a done issue, the alert before the fix landed: held, no reopen" || fail "6. before-fix: $out $(cat "$T/calls.log")"
gcp_at 2026-11-02T13:10Z; : >"$T/calls.log"
out="$(AT=$((NOW + 4200)) GITD="$GITD" tick DRY_RUN=0 ALERT_ISSUE_LANE_GAP_S=600 ALERT_ISSUE_LANES_PER_DAY=9)"
grep -q "^do_spl_issue_update ref=$key st=todo" "$T/calls.log" && [[ "$(count do_spl_spawn_enqueue)" == 1 ]] &&
  pass "6. the alert after the fix landed: $key reopened (todo) with a lane" || fail "6. after-fix: $out $(cat "$T/calls.log")"

# 7b (N1): a reopen with a lane whose update fails rolls the lane back
GIT_COMMITTER_DATE="@$((NOW + 4500))" GIT_AUTHOR_DATE="@$((NOW + 4500))" git -C "$GITD" -c user.name=t -c user.email=t@example.com \
  commit -q --allow-empty -m "fix(orc, $key): the 5xx again" && git -C "$GITD" update-ref refs/remotes/origin/master HEAD
kh="$(jq -r --arg k "$key" '[.fps | to_entries[] | select(.value.key == $k)][0].key' "$ST")"
lanes0="$(jq '.lanes | length' "$ST")"
gcp_at 2026-11-02T13:40Z; : >"$T/calls.log"; touch "$T/update.fail"
out="$(AT=$((NOW + 6600)) GITD="$GITD" tick DRY_RUN=0 ALERT_ISSUE_LANE_GAP_S=600 ALERT_ISSUE_LANES_PER_DAY=9)"
rm -f "$T/update.fail"
[[ "$(count do_spl_issue_update)" == 1 && "$(count do_spl_spawn_enqueue)" == 0 && "$(jq '.lanes | length' "$ST")" == "$lanes0" ]] &&
  [[ "$(jq --arg h "$kh" '.fps[$h] | has("last_lane_at")' "$ST")" == false ]] &&
  pass "7b. a failed reopen with a lane: no enqueue, the day count keeps its $lanes0 lane(s), the fingerprint's last_lane_at is taken back" ||
  fail "7b. rollback: lanes $lanes0 -> $(jq '.lanes | length' "$ST"), fp $(jq -c --arg h "$kh" '.fps[$h]' "$ST"); $out"

# 10c (round-3 N2): the role moves after a create and before a reopen: the
# reopen's own re-check holds it (a new alert at 14:00 files first, the
# done issue's post-fix alert at 14:10 would reopen it)
cat >"$S/alerts.json" <<'EOF'
{"topics":[{"task_id":"0b9e4c1a-1111-4aaa-8bbb-000000000005","subject":"**ALERT** spool queue on sat: 40 asks wait longer than 30 min","last_ts":"2026-11-02T14:00:00Z"}]}
EOF
gcp_at 2026-11-02T14:10Z; : >"$T/calls.log"; echo "c-001@sat 1" >"$SP/dispatch/lease.orch"; touch "$T/move.after.create"
out="$(AT=$((NOW + 8400)) GITD="$GITD" tick DRY_RUN=0 ALERT_ISSUE_LANE_GAP_S=600 ALERT_ISSUE_LANES_PER_DAY=9)"
rm -f "$SP/dispatch/lease.orch" "$T/move.after.create"; : >"$S/alerts.json"
[[ "$(count do_spl_issue_create)" == 1 ]] && ! grep -q '^do_spl_issue_update .* st=todo ' "$T/calls.log" && grep -q 'held on box-b' <<<"$out" &&
  pass "10c. the role moves after a create: the reopen that follows re-reads lease.orch and is held (no status update)" ||
  fail "10c. move before reopen: create $(count do_spl_issue_create) update $(count do_spl_issue_update) $out"

# 10d (round-4 N2): the role moves after a comment: the next repeat's
# comment re-reads lease.orch and is held. Tick 1 files the lane-map and
# deploy-lag issues; tick 2 repeats both
reset; cp "$T/alerts.keep" "$S/alerts.json"; : >"$S/gcp.txt"; mv "$S/disk.ndjson" "$T/disk.hold"; : >"$S/disk.ndjson"
out="$(tick DRY_RUN=0 ALERT_ISSUE_LANES_PER_DAY=9)"
jq '.topics = [.topics[0] + {task_id: "0b9e4c1a-1111-4aaa-8bbb-00000000000d", last_ts: "2026-11-02T12:10:00Z"},
  .topics[3] + {task_id: "0b9e4c1a-1111-4aaa-8bbb-00000000000e", last_ts: "2026-11-02T12:11:00Z"}]' "$T/alerts.keep" >"$S/alerts.json"
: >"$T/calls.log"; echo "c-001@sat 1" >"$SP/dispatch/lease.orch"; touch "$T/move.after.comment"
out="$(AT=$((NOW + 600)) tick DRY_RUN=0 ALERT_ISSUE_LANES_PER_DAY=9)"
rm -f "$SP/dispatch/lease.orch" "$T/move.after.comment"; mv "$T/disk.hold" "$S/disk.ndjson"
[[ "$(count do_spl_issue_comment)" == 1 && "$(count do_spl_issue_create)" == 0 ]] && grep -q 'held on box-b' <<<"$out" &&
  pass "10d. the role moves after a comment: the next comment re-reads lease.orch and is held (1 comment, not 2)" ||
  fail "10d. move after comment: comment $(count do_spl_issue_comment) create $(count do_spl_issue_create) $out"

# 7: a failed create is filed on the next tick
reset; cp "$T/alerts.keep" "$S/alerts.json"; : >"$S/gcp.txt"; : >"$S/disk.ndjson"
touch "$T/create.fail"; out="$(tick DRY_RUN=0)"
[[ "$(jq '.fps | length' "$ST")" == 0 ]] && pass "7. a failed create leaves no fingerprint in the state" || fail "7. state after fail: $(jq -c . "$ST")"
rm -f "$T/create.fail"; : >"$T/calls.log"; out="$(AT=$((NOW + 600)) tick DRY_RUN=0)"
[[ "$(count do_spl_issue_create)" == 2 ]] && pass "7. the next tick files them" || fail "7. retry: $out"

# 10 (round-2 W1): the orch role moves to box-b during the reads
reset; cp "$T/alerts.keep" "$S/alerts.json"; : >"$S/gcp.txt"; : >"$S/disk.ndjson"
printf '#!/bin/sh\necho "c-001@box-b 1" >"%s"\ncat "%s"\n' "$SP/dispatch/lease.orch" "$S/alerts.json" >"$T/move-alerts"; chmod +x "$T/move-alerts"
out="$(tick DRY_RUN=0 ALERT_ISSUE_ALERTS_CMD="$T/move-alerts")"
[[ "$(count do_spl_issue_create)" == 0 && "$(count do_spl_spawn_enqueue)" == 0 && ! -e "$ST" ]] &&
  grep -q 'the orch role moved during this tick' <<<"$out" &&
  pass "10. the orch role moves during the reads: 0 issues, 0 lanes, the state not written (its alerts stay for the new holder)" ||
  fail "10. move during reads: state $(cat "$ST" 2>/dev/null) $out $(cat "$T/calls.log" 2>/dev/null)"
# ... and between two writes: the first issue stays, the second is rolled back
reset; echo "c-001@sat 1" >"$SP/dispatch/lease.orch"; touch "$T/move.after.create"
out="$(tick DRY_RUN=0)"
[[ "$(count do_spl_issue_create)" == 1 && "$(jq '.fps | length' "$ST")" == 1 && "$(jq '.window_from // 0' "$ST")" -gt 0 ]] &&
  grep -q 'held on box-b' <<<"$out" &&
  pass "10. the role moves after the first create: 1 issue, the second fingerprint rolled back (unseen), the window held" ||
  fail "10. move between writes: create $(count do_spl_issue_create) fps $(jq -c .fps "$ST") $out"
rm -f "$SP/dispatch/lease.orch" "$T/move.after.create"

# 8: off, other box, no discussion
reset; out="$(tick DRY_RUN=0 ALERT_ISSUE=0)"
[[ ! -e "$T/calls.log" ]] && grep -q 'off (ALERT_ISSUE=0)' <<<"$out" && pass "8. ALERT_ISSUE=0: nothing" || fail "8. off: $out"
out="$(tick DRY_RUN=0 ALERT_ISSUE_HOLDER=c-001@box-b)"
[[ ! -e "$T/calls.log" ]] && grep -q 'held on box-b' <<<"$out" && pass "8. the orch role on another box: nothing" || fail "8. other box: $out"
printf 'LEASE_ENV=dev\nLEASE_TENANT=t1\nALERT_ISSUE=0\n' >"$SP/dispatch/lease.conf"
out="$(tick DRY_RUN=0)"
[[ ! -e "$T/calls.log" ]] && pass "8. ALERT_ISSUE=0 in lease.conf: nothing" || fail "8. lease.conf off: $out"
printf 'LEASE_ENV=dev\nLEASE_TENANT=t1\n' >"$SP/dispatch/lease.conf"
out="$(tick DRY_RUN=0 ALERT_ISSUE_DISCUSSION=)"; rc=$?
[[ $rc != 0 && ! -e "$T/calls.log" ]] && grep -q 'FATAL ALERT_ISSUE_DISCUSSION' <<<"$out" && pass "8. live without ALERT_ISSUE_DISCUSSION: refused" ||
  fail "8. no discussion: rc $rc $out"

# 13 (SPL-6720): the alert discussion is archived. A disk and a GCP alert
# (both link ALERT_ISSUE_DISCUSSION) each get a lane; each enqueue is refused,
# each ask is re-raised on its own fresh #alerts topic; ONE note, rc 3
reset; rm -f "$T/posts" "$T/send.log"; : >"$S/alerts.json"; cp "$T/disk.keep" "$S/disk.ndjson"; gcp_at 2026-11-02T11:00Z
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$T/send.log" >"$T/send"; chmod +x "$T/send"
# the refusal text is do_spl_spawn_enqueue's own FATAL line, its variables
# filled in: a rewording there turns this case red, never a silent WARN
fatal="$(grep -o 'FATAL ask .*was archived at .*(SPL-5671)' "$PROJ_ROOT/src/bash/run/spl-spawn-enqueue.func.sh")"
[[ "$(grep -c . <<<"$fatal")" == 1 ]] && pass "13. the stub refusal is rendered from spl-spawn-enqueue.func.sh's one archived FATAL line" ||
  fail "13. archived FATAL lines in spl-spawn-enqueue.func.sh: $fatal"
archive() { local m="${fatal//'${1:0:8}'/0a1b2c3d}"; m="${m//'$topic'/$1}"; printf '%s\n' "${m//'$at'/2026-11-27T13:19:00Z}" >"$T/archived.$1"; }
archive "$DISC"
out="$(tick DRY_RUN=0 ALERT_ISSUE_SEND="$T/send")"; rc=$?
F1=1886f34f-96c8-49e4-ac70-96c850d91131 F2=1886f34f-96c8-49e4-ac70-96c850d91132
[[ $rc == 3 ]] && grep -q "ERROR ALERT_ISSUE_DISCUSSION $DISC is archived" <<<"$out" &&
  pass "13. an archived discussion: the tick says so (ERROR) and returns 3" || fail "13. rc $rc (want 3): $out"
[[ "$(wc -l <"$T/send.log" 2>/dev/null)" == 1 ]] && grep -q -- "--to c-001 --kind note --task alert-issue .*$DISC is archived.*SPL-10[12] SPL-10[12]" "$T/send.log" &&
  pass "13. ONE spool note to the orch holder for the tick, naming both issues" || fail "13. notes: $(cat "$T/send.log" 2>/dev/null)"
[[ "$(grep -c "^do_spl_spawn_enqueue .* adisc=$DISC " "$T/calls.log")" == 2 && "$(count do_spl_ask_close)" == 2 &&
   "$(grep -c '^do_spl_desk_post .* chan=alerts ' "$T/calls.log")" == 2 ]] &&
  grep -q "^do_spl_ask_put .* topic=$F1 .* adisc=$F1 " "$T/calls.log" && grep -q "^do_spl_spawn_enqueue .* adisc=$F1 " "$T/calls.log" &&
  grep -q "^do_spl_ask_put .* topic=$F2 .* adisc=$F2 " "$T/calls.log" && grep -q "^do_spl_spawn_enqueue .* adisc=$F2 " "$T/calls.log" &&
  pass "13. each refused ask is closed and re-raised (ask + enqueue) on its own fresh #alerts topic" || fail "13. re-raise: $(cat "$T/calls.log")"
grep -q '^do_spl_desk_post .* origin=SPL-101 ' "$T/calls.log" && grep -q '^do_spl_desk_post .* origin=SPL-102 ' "$T/calls.log" &&
  pass "13. each fresh topic names its issue as its origin (SPL-9433)" || fail "13. origin: $(grep '^do_spl_desk_post' "$T/calls.log")"
c1="$(grep "^do_spl_ask_close " "$T/calls.log" | sed -n 1p | sed 's/.* aid=//')"
grep -q "^do_spl_ask_put .* aid=$c1\$" "$T/calls.log" && grep -q "^do_spl_spawn_enqueue .* adisc=$DISC aid=$c1\$" <<<"$(sed 's/ chan=//' "$T/calls.log")" &&
  pass "13. the closed ask is the refused one" || fail "13. closed ${c1:-none}: $(grep -E 'ask_close|enqueue' "$T/calls.log")"
[[ "$(grep -lE "^Discussion: topic ($F1|$F2)\$" "$SP/dispatch/briefs"/*.md 2>/dev/null | wc -l)" == 2 ]] && ! grep -q "$DISC" "$SP/dispatch/briefs"/*.md &&
  [[ "$(grep -c "^do_spl_issue_comment .*ref=SPL-10" "$T/calls.log")" == 2 ]] &&
  pass "13. both briefs name their fresh topic, never the archived one; each issue gets a comment with its new topic" ||
  fail "13. briefs: $(grep -h '^Discussion' "$SP/dispatch/briefs"/*.md 2>/dev/null) comments $(count do_spl_issue_comment)"
# W2: no fresh topic (the post fails): the refused asks stay open, the ERROR
# line and the note say NOT re-raised, never re-raised
reset; rm -f "$T/posts" "$T/send.log"; touch "$T/post.fail"
out="$(tick DRY_RUN=0 ALERT_ISSUE_SEND="$T/send")"; rc=$?
rm -f "$T/post.fail" "$T/archived.$DISC"
[[ $rc == 3 && "$(count do_spl_ask_close)" == 0 && "$(count do_spl_ask_put)" == 2 && "$(count do_spl_spawn_enqueue)" == 2 ]] &&
  grep -q "ERROR the lane for SPL-101 was NOT re-raised" <<<"$out" && grep -q "is archived, the enqueue refused lanes: NOT re-raised, no lane (raise them by hand): SPL-10[12] SPL-10[12]$" <<<"$out" &&
  ! grep -q "re-raised on a live topic" <<<"$out$(cat "$T/send.log" 2>/dev/null)" && grep -q "NOT re-raised, no lane .*SPL-10[12] SPL-10[12]" "$T/send.log" &&
  pass "13. the post fails: rc 3, no ask closed, the ERROR line and the ONE note say NOT re-raised" ||
  fail "13. post fails: rc $rc close $(count do_spl_ask_close) note $(cat "$T/send.log" 2>/dev/null) $out"
# N3, SPL-10077: the lane of an #alerts alert is asked for and queued on the
# alert's own topic, so an archived ALERT_ISSUE_DISCUSSION does not touch it
# (RED on c9b464b3b6: refused there, then re-raised); its own one archived: a fresh topic
reset; rm -f "$T/posts" "$T/send.log"; : >"$S/disk.ndjson"; : >"$S/gcp.txt"; jq '.topics = [.topics[3]]' "$T/alerts.keep" >"$S/alerts.json"
archive "$DISC"; out="$(tick DRY_RUN=0 ALERT_ISSUE_SEND="$T/send")"; rc=$?; rm -f "$T/archived.$DISC"
O=0b9e4c1a-1111-4aaa-8bbb-000000000004
[[ $rc == 0 && "$(count do_spl_desk_post)" == 0 && "$(count do_spl_ask_close)" == 0 && "$(count do_spl_spawn_enqueue)" == 1 ]] &&
  grep -q "^do_spl_spawn_enqueue .* adisc=$O " "$T/calls.log" && grep -q "^do_spl_ask_put .* topic=$O .* adisc=$O " "$T/calls.log" &&
  pass "13. an #alerts alert with a live own topic: queued there at once, no re-raise" || fail "13. own topic: rc $rc $(cat "$T/calls.log")"
reset; rm -f "$T/posts" "$T/send.log"
archive "$O"; out="$(tick DRY_RUN=0 ALERT_ISSUE_SEND="$T/send")"; rc=$?; rm -f "$T/archived.$O"
[[ $rc == 3 && "$(count do_spl_desk_post)" == 1 && "$(count do_spl_ask_close)" == 1 ]] && grep -q "^do_spl_spawn_enqueue .* adisc=$F1 " "$T/calls.log" &&
  pass "13. its own topic archived: re-raised on a fresh one" || fail "13. own topic archived: rc $rc $(cat "$T/calls.log")"
# W1: any other enqueue refusal stays the WARN: no close, no post, no note, rc 0
reset; rm -f "$T/posts" "$T/send.log"; : >"$S/alerts.json"; cp "$T/disk.keep" "$S/disk.ndjson"; gcp_at 2026-11-02T11:00Z; touch "$T/refuse.other"
out="$(tick DRY_RUN=0 ALERT_ISSUE_SEND="$T/send")"; rc=$?; rm -f "$T/refuse.other"
[[ $rc == 0 && ! -e "$T/send.log" && "$(count do_spl_ask_close)" == 0 && "$(count do_spl_desk_post)" == 0 ]] &&
  grep -q "WARN the lane for SPL-10[12] was not enqueued" <<<"$out" &&
  pass "13. another enqueue refusal (no Epic:): the WARN, rc 0, no ask closed, no post, no note" || fail "13. other refusal: rc $rc $out"
# the control: the same alerts on a live discussion
reset; rm -f "$T/posts" "$T/send.log"
out="$(tick DRY_RUN=0 ALERT_ISSUE_SEND="$T/send")"; rc=$?
[[ $rc == 0 && ! -e "$T/send.log" && "$(count do_spl_spawn_enqueue)" == 2 && "$(count do_spl_desk_post)" == 0 ]] &&
  pass "13. a live discussion: rc 0, no note, no fresh topic, 2 enqueues" || fail "13. live: rc $rc $(cat "$T/send.log" 2>/dev/null) $out"
# the fold never reads the tick's own fresh-topic post as an alert
F="$T/fold13"; mkdir -p "$F"; echo '{}' >"$F/issues.json"
jq -n '{topics: [{task_id: "1886f34f-96c8-49e4-ac70-96c850d91131", last_ts: "2026-11-02T11:59:00Z",
  subject: "Alert investigation SPL-101: the lane of this alert runs on this topic, the alert discussion is archived (SPL-6720). Alert: DISK HEADROOM sat (u): CRITICAL /mnt/data"}]}' >"$F/alerts.json"
openers "$F"
plan13="$(ALERT_ISSUE_IGNORE_RX='^never$' python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$plan13")" == 0 ]] && pass "13. the fold skips the tick's own 'Alert investigation <KEY>:' post, ALERT_ISSUE_IGNORE_RX set or not" ||
  fail "13. fold: $(jq -c '.actions' <<<"$plan13")"
# a post whose subject opens with an issue key (a dispatcher's relink, SPL-7218) files nothing; a real alert still files
jq -n '{topics: [{task_id: "a6e8bf7d-0000-4aaa-8bbb-000000000001", last_ts: "2026-11-02T11:59:00Z", subject: "SPL-6707: prd hub 5xx alert (11-28), triage"},
  {task_id: "a6e8bf7d-0000-4aaa-8bbb-000000000002", last_ts: "2026-11-02T11:59:00Z", subject: "**SPL-6707: prd hub 5xx alert, triage**"},
  {task_id: "a6e8bf7d-0000-4aaa-8bbb-000000000004", last_ts: "2026-11-02T11:59:00Z", subject: "**SPL-6707**: prd hub 5xx alert, triage"},
  {task_id: "a6e8bf7d-0000-4aaa-8bbb-000000000005", last_ts: "2026-11-02T11:59:00Z", subject: "**SPL-6707:** prd hub 5xx alert, triage"}]}' >"$F/alerts.json"
openers "$F"
plan13="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$plan13")" == 0 ]] && pass "13. the fold skips an #alerts post whose subject opens with an issue key (SPL-7218)" ||
  fail "13. issue-key subject: $(jq -c '.actions' <<<"$plan13")"
jq -n '{topics: [{task_id: "a6e8bf7d-0000-4aaa-8bbb-000000000003", last_ts: "2026-11-02T11:59:00Z", subject: "**ALERT** spool queue on sat: 40 asks wait longer than 30 min"}]}' >"$F/alerts.json"
openers "$F"
plan13="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '[.actions[] | select(.op == "file")] | length' <<<"$plan13")" == 1 ]] && pass "13. the control: a real alert subject still files" ||
  fail "13. real alert: $(jq -c '.actions' <<<"$plan13")"
# the key mid-subject is no relink: "**ALERT** SPL-n: ..." still files
jq -n '{topics: [{task_id: "a6e8bf7d-0000-4aaa-8bbb-000000000006", last_ts: "2026-11-02T11:59:00Z", subject: "**ALERT** SPL-6707: prd hub 5xx rate over 5% for 10 min"}]}' >"$F/alerts.json"
openers "$F"
plan13="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '[.actions[] | select(.op == "file")] | length' <<<"$plan13")" == 1 ]] && pass "13. a key mid-subject ('**ALERT** SPL-n: ...') is no relink: it still files" ||
  fail "13. mid-subject key: $(jq -c '.actions' <<<"$plan13")"

# 9: the asks tick hook
hook() {
  SNIPPET='spl_asks_alert_issue c-001@sat; wait' in_orc SPOOL_ROOT="$SP" ASKS_BOX=sat \
    ALERT_ISSUE_TICK_RUN="$T/hookrun" "$@" 2>&1
}
printf '#!/bin/sh\necho "hook $* holder=$ALERT_ISSUE_HOLDER dry=$DRY_RUN" >>"%s"\n' "$T/hook.log" >"$T/hookrun"; chmod +x "$T/hookrun"
hook >/dev/null; sleep 0.3
[[ ! -e "$T/hook.log" ]] && pass "9. under SPOOL_TEST=1 the asks tick starts no alert tick" || fail "9. started in a test: $(cat "$T/hook.log")"
hook ALERT_ISSUE_IN_TESTS=1 DRY_RUN=0 >/dev/null; for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -s "$T/hook.log" ]] && break; sleep 0.2; done
grep -q 'hook -a do_spl_alert_issue_tick holder=c-001@sat dry=1' "$T/hook.log" 2>/dev/null &&
  pass "9. the asks tick starts it with the holder, as a dry run unless ALERT_ISSUE_DRY_RUN=0 (never the caller's DRY_RUN)" ||
  fail "9. hook: $(cat "$T/hook.log" 2>/dev/null)"

# 11: the disk source with no spool on PATH: the cron's and sudo's secure_path
mkdir -p "$T/nospool" "$T/dhome/.local/bin"
for b in timeout jq dirname basename readlink stat id cat git python3 mkdir date sed grep awk tr cut head tail ls uname hostname; do
  p="$(command -v "$b")" && ln -sf "$p" "$T/nospool/$b"
done
printf '#!/bin/sh\necho "fake-spool $SPOOL_ROOT $*"\n' >"$T/fakespool"; chmod +x "$T/fakespool"
cp "$T/fakespool" "$T/dhome/.local/bin/spool"
disk() {
  SNIPPET='root="$SP_ROOT"; PATH="$NOSPOOL"; PROJ_PATH="${RESOLVE_ORC:-$PROJ_PATH}"; spl_ai_read_disk' in_orc SP_ROOT="$SP" NOSPOOL="$T/nospool" "$@"
}
out="$(disk SPOOL_BIN="$T/fakespool" 2>&1)"
[[ "$out" == "fake-spool $SP tail --task disk-headroom --json" ]] && pass "11. no spool on PATH: SPOOL_BIN answers the disk read" ||
  fail "11. SPOOL_BIN: $out"
out="$(disk SPL_SPOOL="$T/fakespool" SPOOL_BIN="$T/nowhere" 2>&1)"
[[ "$out" == "fake-spool $SP tail --task disk-headroom --json" ]] && pass "11. an executable SPL_SPOOL wins" || fail "11. SPL_SPOOL: $out"
# spool-env alone in a tree with no build: a build of this tree would answer first
mkdir -p "$T/nobuild/csi-spl-orc/src/bash/features/spawn-agents"
cp -r "$PROJ_ROOT/src/bash/features/spawn-agents/lib" "$T/nobuild/csi-spl-orc/src/bash/features/spawn-agents/"
out="$(disk RESOLVE_ORC="$T/nobuild/csi-spl-orc" HOME="$T/dhome" SPOOL_BIN= 2>&1)"
[[ "$out" == "fake-spool $SP tail --task disk-headroom --json" ]] &&
  pass "11. the running user's own HOME spool answers (the desk user after a hop)" || fail "11. HOME: $out"
out="$(disk RESOLVE_ORC="$T/nobuild/csi-spl-orc" HOME="$T/nohome" SPOOL_BIN= 2>&1)"; rc=$?
[[ $rc != 0 && "$out" == *"no absolute spool binary (got 'spool')"* ]] &&
  pass "11. no spool anywhere: refused, never a bare name" || fail "11. no binary: rc $rc $out"

# 12: the GCP source under the pins the lease loop's do_spl_cloud_cnf exports
mkdir -p "$T/gapp/csi-spl-iac"
cat >"$T/gapp/csi-spl-iac/run" <<'EOF'
#!/bin/bash
pin="${GCP_SA_KEY_FILE:-}${PROJ_ID:-}${SPL_PROJECT:-}${GCP_PROJECT:-}"
[[ -z "$pin" ]] || { echo "FATAL name one project: $pin" >&2; exit 1; }
echo "$2 env=[${ENV:-}] envs=[${GCP_LIST_ENVS:-}] since=[${SINCE:-}]"
EOF
chmod +x "$T/gapp/csi-spl-iac/run"
gcp() {
  SNIPPET='AI_SINCE=90m; spl_ai_read_gcp' in_orc APP_PATH="$T/gapp" SPL_PROJECT=csi-spl-dev PROJ_ID=csi-spl-dev \
    GCP_PROJECT=csi-spl-dev GCP_SA_KEY_FILE=/nonexistent/key.json "$@"
}
out="$(gcp 2>&1)"
[[ "$out" == "do_gcp_list_alert_incidents env=[] envs=[dev prd] since=[90m]" ]] &&
  pass "12. the inherited pins are dropped: every env, each by its own key" || fail "12. pins: $out"
out="$(gcp ALERT_ISSUE_GCP_ENVS=prd 2>&1)"
[[ "$out" == *"envs=[prd]"* ]] && pass "12. ALERT_ISSUE_GCP_ENVS still names the envs" || fail "12. envs: $out"

# 14: a member's post in #alerts is no alert (SPL-7365). The b622b060 subject
# of 2026-12-05 (fp:8533a6d7), a real alert beside it in the same tick.
HUMT=b622b060-9589-4625-87ea-ee7234d3c466 REPT=b622b060-9589-4625-87ea-ee7234d3c467
reset; rm -f "$T"/hum.* "$T"/reply.*; : >"$S/disk.ndjson"; : >"$S/gcp.txt"
jq --arg h "$HUMT" --arg r "$REPT" '.topics = [.topics[3],
  {task_id: $h, subject: "close any lane associated with discussion , close this topic and archive it", last_ts: "2026-11-02T11:50:00Z"},
  {task_id: $r, subject: "close any lane associated with discussion , close this topic and archive it", last_ts: "2026-11-02T11:51:00Z"}]' \
  "$T/alerts.keep" >"$S/alerts.json"
touch "$T/hum.$HUMT" "$T/reply.$REPT"
out="$(tick DRY_RUN=0)"
[[ "$(count do_spl_issue_create)" == 1 && "$(count do_spl_spawn_enqueue)" == 1 && "$(count do_spl_ask_put)" == 1 ]] &&
  grep -q "^do_spl_issue_create .* disc=0b9e4c1a-1111-4aaa-8bbb-000000000004 " "$T/calls.log" &&
  ! grep -q "$HUMT\|$REPT" "$T/calls.log" &&
  pass "14. a HUM-10 post in #alerts: no issue, no ask, no lane; the real alert of the same tick still files (1 issue, 1 lane)" ||
  fail "14. member post: $(cat "$T/calls.log" 2>/dev/null) $out"
grep -q "INFO #alerts topic $HUMT skipped: a member HUM-10 post, not an alert" <<<"$out" &&
  grep -q "INFO #alerts topic $REPT skipped: its opening post was not read" <<<"$out" &&
  pass "14. the log names each skipped topic and why (a member's post; an opener not read)" || fail "14. skip lines: $out"
[[ "$(jq --arg h "alerts:$HUMT" '.seen | has($h)' "$ST")" == true && "$(jq --arg r "alerts:$REPT" '.seen | has($r)' "$ST")" == false ]] &&
  pass "14. the member's topic is seen (never read again), the unread one is not (read again next tick)" ||
  fail "14. seen: $(jq -c .seen "$ST")"
rm -f "$SP/dispatch/alert-issue/state.json" "$T/calls.log"; : >"$T/opener.log"
printf '#!/bin/bash\necho "$1" >>"%s"\nexec "%s" "$1"\n' "$T/opener.log" "$T/opener" >"$T/opener-log"; chmod +x "$T/opener-log"
out="$(tick DRY_RUN=0 ALERT_ISSUE_OPENER_CMD="$T/opener-log" ALERT_ISSUE_OPENER_MAX=2)"
[[ "$(wc -l <"$T/opener.log")" == 2 ]] && pass "14. ALERT_ISSUE_OPENER_MAX caps the topic reads a tick (2 of 3)" ||
  fail "14. opener reads: $(cat "$T/opener.log")"
# RED CONTROL: the very same subject, opened by an agent, IS an alert
reset; rm -f "$T"/hum.* "$T"/reply.*
out="$(tick DRY_RUN=0)"
[[ "$(count do_spl_issue_create)" == 2 ]] && grep -q "^do_spl_issue_create .* disc=${HUMT}[ ,]" "$T/calls.log" &&
  pass "14. RED CONTROL: the same subject with an agent's opener files (the skip is the sender, not the text)" ||
  fail "14. RED CONTROL: $(cat "$T/calls.log" 2>/dev/null) $out"
F="$T/fold14"; mkdir -p "$F"; echo '{}' >"$F/issues.json"; jq '.topics = [.topics[1]]' "$S/alerts.json" >"$F/alerts.json"
openers "$F" HUM-10
p14="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$p14")" == 0 && "$(jq -r '.skipped[0].topic' <<<"$p14")" == "$HUMT" ]] &&
  pass "14. the fold alone: a HUM-10 opener, 0 actions, the topic in skipped" || fail "14. fold: $p14"
rm -f "$T"/hum.* "$T"/reply.*; cp "$T/alerts.keep" "$S/alerts.json"; cp "$T/disk.keep" "$S/disk.ndjson"

# 15: a reply in an old #alerts topic is no new alert (SPL-7699, the e4cc37b8
# shape of 2026-12-10): the opener's post dates the alert, not the topic's
# last_ts; a relay whose subject is its "from_agent: " header is skipped; a
# seen topic is kept past the hub's 168 h #alerts retention.
OLDT=e4cc37b8-c04a-4d6f-a48a-027fc61b4e6f RELT=e4cc37b8-c04a-4d6f-a48a-027fc61b4e70 NEWT=e4cc37b8-c04a-4d6f-a48a-027fc61b4e71
F="$T/fold15"; mkdir -p "$F/opener"; echo '{}' >"$F/issues.json"; echo $((NOW - 300)) >"$F/since"
jq -n --arg o "$OLDT" --arg r "$RELT" '{topics: [
  {task_id: $o, subject: "**ALERT** fleet token surge: a-475 used 9M tokens in 1 h", last_ts: "2026-11-02T11:58:00Z"},
  {task_id: $r, subject: "from_agent: c-705@box-a", last_ts: "2026-11-02T11:58:30Z"}]}' >"$F/alerts.json"
# the old topic: its opener 9 days back, a fresh agent reply (a status note)
printf '%s\n' '{"from":"c-001","ts":"2026-10-24T14:11:00Z","body":"**ALERT** fleet token surge: a-475 used 9M tokens in 1 h\n\ndetail"}' \
  '{"from":"c-003","ts":"2026-11-02T11:58:00Z","body":"status: the lane of this alert is done"}' >"$F/opener/$OLDT.ndjson"
printf '%s\n' '{"from":"c-001","ts":"2026-11-02T11:58:30Z","body":"from_agent: c-705@box-a\nRESULT SPL-7229 done"}' >"$F/opener/$RELT.ndjson"
p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$p15")" == 0 ]] &&
  pass "15. an expired-seen topic whose opener is 9 days old and a fresh agent reply: 0 actions (dated by its opener)" ||
  fail "15. old opener + reply: $(jq -c '[.actions[] | {op, topic, text}]' <<<"$p15")"
[[ "$(jq --arg r "$RELT" '[.actions[] | select(.topic == $r)] | length' <<<"$p15")" == 0 &&
   "$(jq --arg r "alerts:$RELT" '.state.seen | has($r)' <<<"$p15")" == false && "$(jq '.skipped | length' <<<"$p15")" == 0 ]] &&
  pass "15. a 'from_agent: ' relay subject is no alert: skipped before any read, never filed" || fail "15. relay: $p15"
o15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" topics "$F" "$F/none.json")"
[[ "$o15" == "$OLDT" ]] && pass "15. the old topic's posts are still read (its last_ts is in the window), the relay's are not" ||
  fail "15. topics: $o15"
# an agent opener with no usable ts (missing, junk, no zone) fails closed:
# unread and skipped, never dated by the reply's last_ts (R7 W1)
cp "$F/opener/$OLDT.ndjson" "$F/old.keep"
for bad in '' 'not-a-ts' '2026-10-24T14:11:00'; do
  printf '%s\n' "{\"from\":\"c-001\",\"ts\":\"$bad\",\"body\":\"**ALERT** fleet token surge: a-475 used 9M tokens in 1 h\"}" \
    '{"from":"c-003","ts":"2026-11-02T11:58:00Z","body":"status: the lane of this alert is done"}' >"$F/opener/$OLDT.ndjson"
  p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
  [[ "$(jq '.actions | length' <<<"$p15")" == 0 && "$(jq -r '.skipped[0].topic' <<<"$p15")" == "$OLDT" ]] &&
    pass "15. an agent opener with ts '$bad': 0 actions, skipped as not read (fails closed)" || fail "15. ts '$bad': $p15"
done
grep -q "no sender or ts, read again next tick" <<<"$p15" && pass "15. the skip names it: no sender or ts" || fail "15. skip why: $p15"
# a valid offset ts is parsed: the 9-day-old opener at +02:00 dates it (0 actions, 0 skipped)
sed 's/"ts":"2026-10-24T14:11:00Z"/"ts":"2026-10-24T16:11:00+02:00"/' "$F/old.keep" >"$F/opener/$OLDT.ndjson"
p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$p15")" == 0 && "$(jq '.skipped | length' <<<"$p15")" == 0 ]] &&
  pass "15. an opener ts with a +02:00 offset is parsed: dated 9 days back, 0 actions, 0 skipped" || fail "15. offset ts: $p15"
F2="$T/fold15b"; mkdir -p "$F2/opener"; echo '{}' >"$F2/issues.json"; echo $((NOW - 300)) >"$F2/since"
jq --arg o "$OLDT" '.topics |= map(select(.task_id == $o))' "$F/alerts.json" >"$F2/alerts.json"
printf '%s
' '{"from":"c-001","ts":"2026-11-02T13:57:00+02:00","body":"**ALERT** fleet token surge: a-475 used 9M tokens in 1 h"}' >"$F2/opener/$OLDT.ndjson"
p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F2" "$F2/none.json" "$NOW" "$F2/issues.json")"
[[ "$(jq -c '[.actions[] | .op]' <<<"$p15")" == '["file"]' && "$(jq --arg o "alerts:$OLDT" '.state.seen[$o]' <<<"$p15")" == $((NOW - 180)) ]] &&
  pass "15. a fresh opener at +02:00 (11:57Z) files, dated NOW-180" || fail "15. fresh offset: $p15"
# an undated copy of the opener never masks the dated one (R7 N1)
{ printf '%s\n' '{"from":"c-001","body":"**ALERT** fleet token surge: a-475 used 9M tokens in 1 h"}'; cat "$F/old.keep"; } >"$F/opener/$OLDT.ndjson"
p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq '.actions | length' <<<"$p15")" == 0 && "$(jq '.skipped | length' <<<"$p15")" == 0 ]] &&
  pass "15. an undated copy of the opener sorts last: the 9-day-old dated opener still dates it (0 actions, 0 skipped)" ||
  fail "15. undated copy: $p15"
mv "$F/old.keep" "$F/opener/$OLDT.ndjson"
# the control: a genuinely new alert, opened in the window, still files
jq --arg n "$NEWT" '.topics += [{task_id: $n, subject: "**ALERT** deploy lag prd: v1.4.312 is 47 min behind master", last_ts: "2026-11-02T11:59:00Z"}]' \
  "$F/alerts.json" >"$F/a.json" && mv "$F/a.json" "$F/alerts.json"
printf '%s\n' '{"from":"c-001","ts":"2026-11-02T11:57:00Z","body":"**ALERT** deploy lag prd: v1.4.312 is 47 min behind master"}' >"$F/opener/$NEWT.ndjson"
p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/none.json" "$NOW" "$F/issues.json")"
[[ "$(jq -c '[.actions[] | {op, topic}]' <<<"$p15")" == "[{\"op\":\"file\",\"topic\":\"$NEWT\"}]" ]] &&
  pass "15. the control: a new alert opened in the window files (1 file, its own topic)" || fail "15. control: $(jq -c .actions <<<"$p15")"
# a topic seen 10 days ago is still seen: kept past the 168 h retention
jq -n --arg o "alerts:$OLDT" --argjson t $((NOW - 10 * 86400)) '{v: 1, seen: {($o): $t}, fps: {}, lanes: []}' >"$F/state.json"
p15="$(python3 "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" plan "$F" "$F/state.json" "$NOW" "$F/issues.json")"
[[ "$(jq --arg o "alerts:$OLDT" '.state.seen | has($o)' <<<"$p15")" == true ]] &&
  pass "15. a topic seen 10 days ago is still seen (kept 14 d, past the hub's 168 h)" || fail "15. seen: $(jq -c .state.seen <<<"$p15")"

# 16 (SPL-10195): the issue starts at its alert's priority
t16() { echo "0b9e4c1a-1616-4aaa-8bbb-00000000000$1"; }
a16() {  # N SUBJECT [PRIO]: one #alerts topic, PRIO set on it
  jq -c --arg id "$(t16 "$1")" --arg s "$2" '.topics += [{task_id: $id, subject: $s, last_ts: "2026-11-02T11:00:00Z"}]' "$S/alerts.json" >"$T/a16" && mv "$T/a16" "$S/alerts.json"
  [[ -z "${3:-}" ]] || echo "$3" >"$T/tprio.$(t16 "$1")"
}
new16() { reset; rm -f "$T"/tprio.* "$T/hub-open.json" "$T/list.fail"; echo '{"topics":[]}' >"$S/alerts.json"; : >"$S/disk.ndjson"; : >"$S/gcp.txt"; }
lane16() { cat "$SP/dispatch/briefs"/*.md 2>/dev/null | grep -E '^(Origin-Issue|Priority): ' | paste -sd' '; }
for p in 4 1; do
  new16; a16 1 "**ALERT** a thing stands still" "$p"; out="$(tick DRY_RUN=0)"
  [[ "$(cat "$T/filed.log")" == "SPL-101 $p" && "$(lane16)" == "Origin-Issue: SPL-101 Priority: $p" ]] && grep -q "OK filed SPL-101 prio $p " <<<"$out" &&
    pass "16. an alert of priority $p files its issue and its lane at $p" || fail "16. priority $p: $(cat "$T/filed.log") lane: $(lane16) $out"
done
new16; a16 1 "**ALERT** seat 1 is late" 4; a16 2 "**ALERT** seat 2 is late" 2; out="$(tick DRY_RUN=0)"
[[ "$(cat "$T/filed.log")" == "SPL-101 2" ]] && pass "16. two alerts of one fingerprint at 4 and 2: one issue at 2" || fail "16. mixed: $(cat "$T/filed.log") $out"
new16; a16 1 "**ALERT** nobody set a priority"; out="$(tick DRY_RUN=0)"
grep -q '^do_spl_issue_update ref=SPL-101 st= prio=3 ' "$T/calls.log" && [[ "$(lane16)" == *"Priority: 3" ]] &&
  pass "16. a discussion with no priority: the issue and its lane are at 3" || fail "16. none set: $(cat "$T/calls.log") $(lane16)"
new16; a16 1 "**ALERT** a dry one" 4; out="$(tick)"
grep -q '^PLAN file .* prio of its discussion' <<<"$out" && ! grep -qE '^do_spl_(issue_(create|update)|ask_put) ' "$T/calls.log" 2>/dev/null &&
  pass "16. DRY_RUN=1 says where the priority comes from and writes nothing" || fail "16. dry run: $out"

# every Cloud Monitoring policy of step 070 has its own row in the fold
pol="$(sed -nE 's/^  display_name +=.*local\.name\} (.*)"$/\1/p' "$PROJ_ROOT/../csi-spl-iac/src/terraform/070-gcp-monitoring/05-policies.tf" |
  python3 -c 'import importlib.util as u, sys
s = u.spec_from_file_location("f", sys.argv[1]); f = u.module_from_spec(s); s.loader.exec_module(f)
for l in sys.stdin: print(f.gcp_prio(l) if any(n in l.lower() for n, _ in f.GCP_PRIO) else "none", l.strip())
print(f.gcp_prio("a new policy"), "unnamed")' "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py")"
want='1 hub health check failing
3 hub 429 streak
2 hub 5xx rate
3 hub error log rate
1 Cloud SQL down
2 hub at max instances
3 hub memory high
1 hub sign-in 5xx
2 hub views slow
1 every box of a fleet silent
1 unnamed'
[[ "$pol" == "$want" ]] && pass "16. the 10 policies of step 070 have the priorities of spec 175 3.5, an unnamed one 1" || fail "16. policies: $pol"

# the read of earlier issues: an empty state, the fingerprint's issue on the hub
fp16="$(python3 -c 'import hashlib; print(hashlib.sha1(b"alerts|late again").hexdigest()[:8])')"
hub16() { jq -n -c --arg h "$fp16" --argjson p "$1" --argjson x "${2:-{\}}" '{result: ({issues: [{key: "SPL-77", title: "Alert: late [fp:\($h)]", status: "todo", priority: $p}]} + $x)}' >"$T/hub-open.json"; }
for p in 4 1; do
  new16; a16 1 "**ALERT** late again" 2; hub16 "$p"; out="$(tick DRY_RUN=0)"
  [[ "$(count do_spl_issue_create)" == 0 && "$(count do_spl_issue_update)" == 0 ]] && grep -q '^do_spl_issue_comment ref=SPL-77 ' "$T/calls.log" &&
    pass "16. an earlier issue at $p is found: a comment, no second issue, its priority untouched" || fail "16. earlier at $p: $(cat "$T/calls.log") $out"
done
cut16() {  # WHAT: the list of this moment is cut; then it is whole
  out="$(tick DRY_RUN=0)"; rc=$?
  [[ "$(count do_spl_issue_create)" == 0 && "$(grep -c 'issue list was cut or not read' <<<"$out")" == 1 && "$rc" == 1 ]] &&
    pass "16. $1: nothing filed, one line, rc 1" || fail "16. $1: rc $rc $(cat "$T/calls.log") $out"
  rm -f "$T/list.fail" "$T/hub-open.json"; out="$(AT=$((NOW + 600)) tick DRY_RUN=0)"
  [[ "$(cat "$T/filed.log" 2>/dev/null)" == "SPL-101 4" ]] && pass "16. $1: the next whole list files it" || fail "16. $1, next tick: $out"
}
for x in '{"next_cursor":"c"}' '{"total":2}'; do
  new16; a16 1 "**ALERT** another one" 4; hub16 4 "$x"; cut16 "a cut list ($x)"
done
new16; a16 1 "**ALERT** another one" 4; : >"$T/list.fail"; cut16 "a list that was not read"

# 17 (SPL-10195 part 6): an alert that comes back worse raises its open issue
fp17="$(python3 -c 'import hashlib; print(hashlib.sha1(b"gcp|prd|hub 5xx rate").hexdigest()[:8])')"
gcp17() {  # START: one "hub 5xx rate" incident (priority 2) at START
  printf '== prd (csi-spl-prd)\n%s .. %s  hub 5xx rate   peak=0.3  spool-hub\n' "$1" "$1" >"$S/gcp.txt"
}
hub17() {  # PRIO [EXTRA FIELDS] [PAGE FIELDS]
  jq -n -c --arg h "$fp17" --argjson p "$1" --argjson x "${2:-{\}}" --argjson g "${3:-{\}}" \
    '{result: ({issues: [{key: "SPL-77", title: "Alert: 5xx [fp:\($h)]", status: "todo", priority: $p} + $x]} + $g)}' >"$T/hub-open.json"
}
raised17() { grep -c '^do_spl_issue_update ref=SPL-77 ' "$T/calls.log" 2>/dev/null; }
new16; gcp17 2026-11-02T11:00Z; hub17 4 '{"priority_by_member":false}'; out="$(tick DRY_RUN=0)"; rc=$?
[[ "$rc" == 0 && "$(raised17)" == 1 ]] && grep -q '^do_spl_issue_update ref=SPL-77 st= prio=2 ' "$T/calls.log" &&
  grep -q '^do_spl_issue_comment ref=SPL-77 ' "$T/calls.log" && [[ "$(grep -c 'OK raised SPL-77 from priority 4 to 2' <<<"$out")" == 1 ]] &&
  pass "17. an open issue at 4 whose alert now has 2 is raised to 2, one line" || fail "17. raise: rc $rc $(cat "$T/calls.log") $out"
: >"$T/calls.log"; gcp17 2026-11-02T12:05Z; hub17 2 '{"priority_by_member":false}'; out="$(AT=$((NOW + 600)) tick DRY_RUN=0)"
[[ "$(raised17)" == 0 ]] && grep -q '^do_spl_issue_comment ref=SPL-77 ' "$T/calls.log" &&
  pass "17. the next tick writes no priority" || fail "17. second tick: $(cat "$T/calls.log") $out"
for c in 'a person set it:4:{"priority_by_member":true}' 'an old hub:4:{}' 'a milder alert:1:{"priority_by_member":false}' \
  'a dismissed issue:4:{"priority_by_member":false,"status":"diss"}'; do
  IFS=: read -r what p x <<<"$c"
  new16; gcp17 2026-11-02T11:00Z; hub17 "$p" "$x"; out="$(tick DRY_RUN=0)"
  [[ "$(raised17)" == 0 ]] && grep -q '^do_spl_issue_comment ref=SPL-77 ' "$T/calls.log" &&
    pass "17. $what: a comment, no raise" || fail "17. $what: $(cat "$T/calls.log") $out"
done
# the key is in the state: a cut list raises nothing, the next whole one does
new16; gcp17 2026-11-02T11:00Z; hub17 4 '{"priority_by_member":true}'; tick DRY_RUN=0 >/dev/null
: >"$T/calls.log"; gcp17 2026-11-02T12:05Z; hub17 4 '{"priority_by_member":false}' '{"next_cursor":"c"}'; out="$(AT=$((NOW + 600)) tick DRY_RUN=0)"
[[ "$(raised17)" == 0 ]] && grep -q '^do_spl_issue_comment ref=SPL-77 ' "$T/calls.log" &&
  pass "17. a cut list raises nothing" || fail "17. cut: $(cat "$T/calls.log") $out"
: >"$T/calls.log"; gcp17 2026-11-02T12:15Z; hub17 4 '{"priority_by_member":false}'; out="$(AT=$((NOW + 1200)) tick DRY_RUN=0)"
[[ "$(raised17)" == 1 ]] && pass "17. the key known from the state: the whole list is read and raises" || fail "17. known key: $(cat "$T/calls.log") $out"
new16; gcp17 2026-11-02T11:00Z; hub17 4 '{"priority_by_member":false}'; : >"$T/update.fail"; out="$(tick DRY_RUN=0)"; rc=$?; rm -f "$T/update.fail"
[[ "$rc" == 0 && "$(grep -c 'WARN SPL-77 was not raised from priority 4 to 2' <<<"$out")" == 1 ]] &&
  pass "17. a refused raise is one line and the tick goes on (rc 0)" || fail "17. refused: rc $rc $out"
: >"$T/calls.log"; AT=$((NOW + 600)) tick DRY_RUN=0 >/dev/null; n="$(raised17)"
gcp17 2026-11-02T12:15Z; AT=$((NOW + 1200)) tick DRY_RUN=0 >/dev/null
[[ "$n" == 0 && "$(raised17)" == 1 ]] &&
  pass "17. a refused raise is not tried again by itself, the next new alert raises" || fail "17. after a refusal: $n then $(cat "$T/calls.log")"
new16; gcp17 2026-11-02T11:00Z; hub17 4 '{"priority_by_member":false}'; out="$(tick)"
grep -q "^PLAN comment fp:$fp17 SPL-77 .* raise 4 -> 2" <<<"$out" && [[ "$(raised17)" == 0 ]] &&
  pass "17. DRY_RUN=1 prints the raise and writes nothing" || fail "17. dry run: $out"
# an unknown priority (0) never wins over a known one: the plan and the keys
echo '{"v":1,"seen":{},"fps":{"h":{"fp":"x","key":"SPL-77","count":1}},"lanes":[]}' >"$T/st17.json"
out="$(python3 - "$PROJ_ROOT/src/bash/scripts/alert-issue-fold.py" "$T/st17.json" 2>&1 <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("fold", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
g = [{"prio": p, "fp": "x", "src": "gcp", "at": 1, "text": "t", "topic": "", "ref": str(p)} for p in (0, 2)]
issues = {"SPL-77": {"status": "todo"}, "prio": {"SPL-77": {"p": 4, "m": False}}}
act = m.decide("h", g, m.load_state(sys.argv[2]), issues, 1)
print(act["prio"], act["raise"])
m.collect, m.since, m.fresh = (lambda *a: None), (lambda *a: 0), (lambda *a: {"h": g})
m.keys("", sys.argv[2])
PY
)"
[[ "$out" == "2 {'from': 4, 'to': 2}"$'\n'"key SPL-77"$'\n'"hub 1" ]] &&
  pass "17. priorities 0 and 2 in one group give 2, in the plan and the keys" || fail "17. 0 and 2: $out"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "FAILURES: $fails"; exit 1; }
