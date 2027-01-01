#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_lane_end_post (spec 206 F7, row R16, SPL-8357): a lane that
#          ended gets ONE post with a Keep / Overrule poll, and an overrule
#          files ONE follow-up issue. A sandbox: its own SPOOL_ROOT (lease,
#          automation.log, lane lifetimes), desk state dir and git origin.
#          Stubs log what they were asked: do_spl_desk_reply (it runs the REAL
#          poll check and the REAL topic picker), the hub's topic read, the
#          issue create and list, the note sender, the deploy probe. No network, no hub, no live spool.
#   Row R16's red controls:
#     1. two posts for one lane: the next runs, an issue-end beside the
#        ACCEPTED, a second ACCEPTED line and a run at the same time add none
#     2. a post with no poll: every post holds one form the WUI's own parser
#        reads, with the options K and O
#   Also:
#     3. the landed post: **Live**, the sha that deploys, checked / not checked
#     4. an end with a reason posts it; a secret or a refused reason is left out
#     5. skips: shared issue, secret-class, review seat, workspace lane, no topic
#     6. first run quiet; old ends quiet; LANE_END_POST=0; dry run; lease away
#     7. a refusal is final, a failure is retried, then the holder is told once
#     8. overrule: one issue under the lane's epic and spec, one line, one note;
#        an agent's answer, another topic's answer and Keep file nothing
#     9. a failed filing is retried from its record, then the holder is told
#    10. do_spl_accepted_close calls it (the wiring), its exit code unchanged
#    11. a lane ACCEPTED by hand (LANE_END_LANE)
#   The R7 findings on c4e0fd9bfe, each red there:
#    W1. a reused lane id takes no ACCEPTED of the generation before it
#    W2. parked, then ACCEPTED: the landed post too; pushed, then parked: not
#        "without landing"
#    W3. a topic with no person in the desk's inbox: the person is named
#    W4. exit 9 waits, a final refusal tells the holder, a lost answer is found
#   SPL-8364 (N6 of that review):
#    12. the lease moves between the post and the answer: the Overrule in the
#        earlier holder's seat files ONE issue, as the new holder; a copy in
#        both seats files one; with no move it files one (control); a lane's
#        seat is not read
#   SPL-8435 (N1 of the SPL-8364 review):
#    13. a seat dir it cannot read: one WARN naming it, answers.since kept,
#        and the answer in it is read once the dir is readable again; a
#        readable seat moves answers.since on (control). Root reads every
#        dir, so these cases run only as another user.
#   SPL-8448 (out-of-scope notes 1 and 2 of the SPL-8435 review):
#    14. one unreadable answer file in a readable inbox: one WARN naming it,
#        answers.since kept, read once readable (one issue, also on the run
#        after); a desk spool root it cannot search: one WARN naming the
#        root, answers.since kept, the answer under it read once searchable.
#        As root, skipped like 13.
#   SPL-10288:
#    15. the cost, counted in processes, never seconds: a run sources only the
#        run files it needs (LE_RUN), and none it needs is missing.
#        RED CONTROL: every run file sourced
#   LANE_END_FUNC points the test at another copy of the action (red controls).
#------------------------------------------------------------------------------
# shellcheck disable=SC2319 # `[[ ... ]]; ok "label" $?`: the condition's rc is what is meant
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
fails=0
unset AGENT_ID
FUNC="${LANE_END_FUNC:-$PROJ_ROOT/src/bash/run/spl-lane-end-post.func.sh}"
: "${T:?the sandbox dir of test-lib.inc.sh}"
SP="$T/spool" LOG="$T/spool/dispatch/automation.log" REC="$T/spool/dispatch/lane-end-post"
INBOX="$T/state/desk/t1/boxa/spool/c-002/inbox"
TOPIC=11111111-2222-4333-8444-555555555555
SPEC=csi-spl-doc/specs/206-delivery-throughput
G=(-c user.name=lane -c user.email=lane@example.com -c init.defaultBranch=master)

# a clone with three commits: a hub change, then a docs change on top
git "${G[@]}" init -q --bare "$T/origin.git"
git "${G[@]}" clone -q "$T/origin.git" "$T/wt" 2>/dev/null
for f in base hub.go doc.md; do
  echo "$f" >"$T/wt/$f"; git -C "$T/wt" add "$f"; git -C "$T/wt" "${G[@]}" commit -qm "$f"
done
git -C "$T/wt" push -q origin HEAD:master
S0="$(git -C "$T/wt" rev-parse HEAD~2)" S1="$(git -C "$T/wt" rev-parse HEAD~1)" S2="$(git -C "$T/wt" rev-parse HEAD)"
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\necho "NOTE $*" >>"$NOTE_LOG"\n' >"$T/send.sh"

# fresh: an empty spool, the lease held here by c-002, the first run long past
fresh() {
  rm -rf "${T:?}/spool" "${T:?}/state" "${T:?}/posts"
  mkdir -p "$REC" "$INBOX" "$INBOX/../archive" "$T/posts"
  printf 'c-002@boxa %s\n' "$(date +%s)" >"$SP/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\nLEASE_TENANT=t1\nLEASE_DESK_BOX=boxa\n' >"$SP/dispatch/lease.conf"
  ago '10 hours' >"$REC/since"
  : >"$LOG"; : >"$T/notes.log"; : >"$T/issues.log"
  tailmsg HUM-10 "please build it" >"$T/tail"
  # the desk's inbox holds an agent's message of the topic, no person's
  printf '[{"from":"c-777","task_id":"%s","msg_id":"m1","ts":"2026-12-17T10:00:00Z","body":"hi"}]\n' "$TOPIC" >"$T/recv"
}
# tailmsg <from> <body>: one line of the topic as the hub has it
tailmsg() { python3 -c 'import json,sys; print(json.dumps({"from":sys.argv[1],"body":sys.argv[2],"ts":"2026-12-17T01:00:00Z","msg_id":"0b0b0b0b-0000-4000-8000-000000000001"}))' "$@"; }
ago() { date -u -d "-$1" +%FT%TZ; }
# lane <id> <key> [extra brief line]: a lane's lifetime with its brief and key
lane() {
  mkdir -p "$SP/$1/lifetime"
  printf '# Lane brief: build the %s thing\n\nTopic: %s\nEpic: SPL-2398\nSpec: %s\n%s\n' "$2" "$TOPIC" "$SPEC" "${3:-}" >"$SP/$1/lifetime/brief.md"
  echo "$2" >"$SP/$1/lifetime/issue"
}
# pushed <id> <range>: the lane's own record of a landed push
pushed() { mkdir -p "$SP/$1/lifetime/push-master"; printf '%s %s\n' "$(ago '2 hours')" "$2" >>"$SP/$1/lifetime/push-master/pushes.log"; }
# accepted <id> <ranges> [age]: the lane's push and Rule 2's automation.log line
accepted() {
  pushed "$1" "$2"
  printf '%s accepted-close 0a0a0a0a-0000-4000-8000-000000000001 action=accepted actor=c-002 task=dispatch-x author=%s reviewer=g-901 reviewed=%s landed=%s ranges=%s send_rc=0 reviewer_rc=0 audit_rc=0\n' \
    "$(ago "${3:-5 minutes}")" "$1" "$S2" "${2##*..}" "$2" >>"$LOG"
}
# ended <id> <status> <reason> [age]: lifetime/issue-end
ended() { printf '%s\t%s\t%s\n' "$2" "$3" "$(ago "${4:-5 minutes}")" >"$SP/$1/lifetime/issue-end"; }
# answer <poll> <topic> <from> <key and words> <msg8>: one message in the holder's desk inbox
answer() {
  python3 -c 'import json,sys; print(json.dumps({"v":1,"from":sys.argv[3],"task_id":sys.argv[2],"msg_id":sys.argv[5]+"-0000-4000-8000-000000000009",
    "ts":"2026-12-17T12:00:00Z","body":"Poll: "+sys.argv[1]+"\nAnswer: "+sys.argv[4]}))' "$@" >"$INBOX/20261217T120000Z--$3--$5.json"
}
# lease <id>: the dispatch lease moves to <id>, on this machine
lease() { printf '%s@boxa %s\n' "$1" "$(date +%s)" >"$SP/dispatch/lease"; }
# seat <id>: that desk seat's inbox, made
seat() { local d="${INBOX%/c-002/inbox}/$1/inbox"; mkdir -p "$d"; echo "$d"; }
# The run files the actions reach, in every run below; all of them cost 1 s per
# run (SPL-10288). LE_RUN="" = every run file. A function none of them has is
# written to $T/missing (case 15).
export LE_RUN="spl-accepted-close spl-desk-poll-ack spl-desk-poll-check spl-desk-reply spl-dispatch-lease spl-lane-instr-line spl-lane-issue"
# run [VAR=value]... : one action ($ACT, default the end post) in a fresh bash
run() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/wt" SPOOL_ROOT="$SP" SPL_STATE_DIR="$T/state" DRY_RUN=0 LANE_END_RETRY_MIN=0 TAIL="$T/tail" RECV="$T/recv" LANE_END_SEND="$T/send.sh" \
    NOTE_LOG="$T/notes.log" ISSUE_LOG="$T/issues.log" MISSING="$T/missing" POSTS="$T/posts" HUB_SHA="$S1" ACT="${ACT:-do_spl_lane_end_post}" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    command_not_found_handle() { [[ "$1" != @(_spl|spl|spool|do|li|wr)_* ]] || echo "$1" >>"$MISSING"; return 127; }
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$f"; done
    if [[ -z "$LE_RUN" ]]; then for f in "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    else for f in $LE_RUN; do source "$PROJ_PATH/src/bash/run/$f.func.sh" || exit 97; done; fi
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid SPL_WUI_URL=https://wui.invalid; }
    # like the real probe: a base that is no full sha is "cannot tell", all of it
    _spl_served_components() { [[ "$2" =~ ^[0-9a-f]{40}$ ]] || { echo "hub wui"; return 0; }; git -C "$1" rev-list "$2..$3" | grep "$HUB_SHA" >/dev/null && echo hub; return 0; }
    li_epic_spec() { printf "%s\t%s\n" "$1" "$2"; }
    spl_host_spool() { return 0; }
    spl_desk_spool() { [[ "${TAIL_RC:-0}" == 0 && "$*" == *" hub-tail --task "* ]] && cat "$TAIL"; }
    do_spl_issue_list() { python3 -c "import json,sys; print(json.dumps({\"result\":{\"issues\":[{\"key\":\"SPL-9001\",\"title\":l.split(\" title=\")[1].split(\" desc=\")[0]} for l in open(sys.argv[1])]}}))" "$ISSUE_LOG"; }
    do_spl_desk_reply() {
      local n; n=$(( $(find "$POSTS" -type f | wc -l) + 1 ))
      [[ "${REPLY_RC:-0}" == 0 ]] || { echo "FATAL nothing was sent: stub"; return "$REPLY_RC"; }
      spl_desk_pick_topic "$RECV" "${DESK_TO:-}" "$DESK_TASK" >/dev/null || { echo "FATAL the topic has no human message in this desk'"'"'s inbox"; return 1; }
      spl_desk_poll_check "$DESK_BODY" || return 1
      printf "%s %s %s\n%s\n" "$DESK_AGENT" "$DESK_TASK" "$DESK_KIND" "$DESK_BODY" >"$POSTS/$(printf %03d "$n")"
      [[ -z "${HOLD:-}" ]] || { : >"$HOLD.in"; read -r _ <"$HOLD"; }
      python3 -c "import datetime,json,sys; print(json.dumps({\"from\":sys.argv[1],\"body\":sys.argv[2],\"ts\":datetime.datetime.utcnow().strftime(\"%Y-%m-%dT%H:%M:%SZ\"),\"msg_id\":\"%08d-aaaa-4aaa-8aaa-aaaaaaaaaaaa\" % int(sys.argv[3])}))" "$DESK_AGENT" "$DESK_BODY" "$n" 2>/dev/null >>"$TAIL"
      [[ "${REPLY_LOST:-0}" == 0 ]] || { echo "FATAL the answer was lost"; return "$REPLY_LOST"; }
      printf "{\"task_id\":\"%s\",\"send\":{\"msg_id\":\"%08d-aaaa-4aaa-8aaa-aaaaaaaaaaaa\"}}\n" "$DESK_TASK" "$n"; }
    do_spl_issue_create() {
      [[ "${CREATE_RC:-0}" == 0 ]] || { echo "FATAL hub away"; return 1; }
      echo "CREATE as=$DESK_AGENT epic=$ISSUE_EPIC topic=$ISSUE_DISCUSSIONS title=$ISSUE_TITLE desc=$(tr "\n" "|" <<<"$ISSUE_DESCRIPTION")" >>"$ISSUE_LOG"
      spl_issue_field_args create | tr "\0" "\n" | grep -xE -- "--(parent|description-file|labels|assignee|priority)" >>"$ISSUE_LOG.flags"
      spl_issue_field_args create | tr "\0\n" "\n|" | sed "N;s/\n/=/" >"$ISSUE_LOG.args"
      [[ -z "${CREATE_LOST:-}" ]] || { echo "FATAL the answer was lost"; return 1; }
      echo "{\"op\":\"create\",\"result\":{\"issue\":{\"key\":\"SPL-9001\"}}}"; echo "OK filed"; }
    "$ACT"' "$FUNC" >"$T/out" 2>&1
}
posts() { find "$T/posts" -type f | wc -l; }
lines() { grep -c . "$1"; }
P1=00000001-aaaa-4aaa-8aaa-aaaaaaaaaaaa
# ok <label> <condition rc>
ok() {
  if [[ "$2" == 0 ]]; then pass "$1"
  else fail "$1: posts=$(posts) $(cat "$T/posts"/* 2>/dev/null) out=$(tail -5 "$T/out") log=$(cat "$LOG")"; fi
}
# form <file>: the WUI's own parser finds one form whose keys are K,O
form() {
  [[ -s "$1" ]] && sed 1d "$1" | node --input-type=module -e '
    const { splitPolls } = await import(process.argv[1])
    let s = ""; for await (const c of process.stdin) s += c
    const p = splitPolls(s).filter((x) => x.type === "poll")
    process.exit(p.length === 1 && !p[0].poll.multi && p[0].poll.questions.length === 1 &&
      p[0].poll.questions[0].options.map((o) => o.key).join() === "K,O" ? 0 : 1)' "$APP_ROOT/csi-spl-wui/src/utils/poll.mjs"
}

# --- 1. RED: two posts for one lane -------------------------------------------
fresh; lane c-901 SPL-11; accepted c-901 "$S0..$S2"
run; rc=$?
[[ "$rc" == 0 && "$(posts)" == 1 ]]; ok "1. an ACCEPTED lane gets one post" $?
cp "$T/posts/001" "$T/landed.post" 2>/dev/null
run; run
[[ "$(posts)" == 1 ]]; ok "1. RED two posts: the next two runs post nothing" $?
ended c-901 diss "nothing left"; accepted c-901 "$S0..$S2" "1 minute"; run
[[ "$(posts)" == 1 ]]; ok "1. RED two posts: an issue-end and a second ACCEPTED of the same lane and issue post nothing" $?
mkdir -p "$SP/.retired"; mv "$SP/c-901" "$SP/.retired/c-901.20261217T000000Z"; run
[[ "$(posts)" == 1 ]]; ok "1. RED two posts: the same lane after its dir is retired posts nothing" $?

# two runs at once: the first is held inside its send until the second is done
fresh; lane c-901 SPL-11; ended c-901 diss x; mkfifo "$T/hold"
run HOLD="$T/hold" & first=$!
wait_event 60 test -e "$T/hold.in" || fail "1. setup: the first run never reached its send"
run; timeout 60 tee "$T/hold" <<<go >/dev/null; wait "$first"
[[ "$(posts)" == 1 ]]; ok "1. RED two posts: a run beside one that is sending posts nothing" $?

# --- 2. RED: a post with no poll ----------------------------------------------
form "$T/landed.post"; ok "2. RED no poll: the landed post holds one Keep / Overrule form" $?

# --- 3. the landed post -------------------------------------------------------
b="$(cat "$T/landed.post" 2>/dev/null)"
[[ "$b" == "c-002 $TOPIC result"$'\n'"**Live**: lane c-901 "* && "$b" == *"[SPL-11](https://wui.invalid/issues?issue=SPL-11)"* ]]
ok "3. the holder's desk posts it in the brief's topic: **Live**, the lane, the issue link" $?
[[ "$b" == *"\`${S1:0:12}\` is served on dev and prd"* && "$b" == *$'\nchecked: '* && "$b" == *$'\nnot checked: '* && "$b" == *"> build the SPL-11 thing"* ]]
ok "3. it names the commit that deploys (not the docs one on top), checked / not checked, the title" $?
fresh; lane c-902 SPL-12; accepted c-902 "$S1..$S2"; run
grep -q "\`${S2:0:12}\` is on master; no deploy" "$T/posts/001"; ok "3. a change with no build input says no deploy" $?
fresh; lane c-902 SPL-12; accepted c-902 "$(printf 'a%.0s' {1..40})..$(printf 'b%.0s' {1..40})"; run
[[ "$(posts)" == 0 ]] && grep -q 'no landed commit could be read' "$T/out"; ok "3. a range this checkout cannot read: nothing is claimed, no post" $?

# --- 4. an end with a reason --------------------------------------------------
fresh; lane c-903 SPL-13; ended c-903 diss "superseded by SPL-99"; run
b="$(cat "$T/posts/001" 2>/dev/null)"
[[ "$(posts)" == 1 && "$b" == *"**Ended without landing** (diss): lane c-903"* && "$b" == *"> Reason: superseded by SPL-99"* ]]
ok "4. an end with a reason is posted with the reason" $?
form "$T/posts/001"; ok "4. RED no poll: the ended post holds the form too" $?
fresh; lane c-903 SPL-13; ended c-903 blocked "the pass""word=$(printf 'x%.0s' {1..12})"; run
[[ "$(posts)" == 1 ]] && ! grep -q 'Reason\|xxxx' "$T/posts/001"; ok "4. a reason with a secret-shaped value is left out" $?
fresh; lane c-903 SPL-13; ended c-903 diss "a claim a gate refuses"; run REPLY_RC=1; run
[[ "$(posts)" == 1 ]] && ! grep -q '^>' "$T/posts/001"; ok "4. a text a desk gate refused is left out of the next try" $?

# --- 5. skips -----------------------------------------------------------------
skip() { run; run; [[ "$(posts)" == 0 && "$(grep -c 'action=skip' "$LOG")" == 1 ]]; ok "5. no post, one skip line: $1" $?; }
fresh; lane c-904 SPL-14 "Issue-Role: shared"; ended c-904 diss x; skip "a lane on another lane's issue"
fresh; lane c-904 SPL-14 "Kind: secret"; ended c-904 diss x; skip "secret-class work"
fresh; lane c-904 SPL-14; ended c-904 diss x; printf 'acme\tprd\n' >"$SP/c-904/lifetime/issue-tenant"; skip "a workspace repo's lane"
fresh; lane c-904 SPL-14; ended c-904 diss x; printf '# Brief: no place\nEpic: SPL-1\n' >"$SP/c-904/lifetime/brief.md"; skip "a brief with no topic"
fresh; lane c-904 SPL-14 "Author: c-905"; ended c-904 diss x; echo SPL-14 >"$SP/c-904/lifetime/origin-issue"
sed -i '1s/.*/# R7 review of SPL-14/' "$SP/c-904/lifetime/brief.md"; skip "a review seat"

# --- 6. quiet cases -----------------------------------------------------------
fresh; rm -f "${REC:?}/since"; lane c-906 SPL-16; accepted c-906 "$S0..$S2"; run; run
[[ "$(posts)" == 0 && -s "$REC/since" ]]; ok "6. the first live run posts nothing for lanes that ended before it" $?
fresh; ago '30 days' >"$REC/since"; lane c-906 SPL-16; ended c-906 diss x '80 hours'; run
[[ "$(posts)" == 0 ]]; ok "6. an end older than LANE_END_MAX_AGE_H is not posted" $?
run LANE_END_MAX_AGE_H=100; [[ "$(posts)" == 1 ]]; ok "6. ...and inside it, it is" $?
fresh; lane c-906 SPL-16; ended c-906 diss x; run LANE_END_POST=0
[[ "$(posts)" == 0 ]]; ok "6. LANE_END_POST=0 posts nothing" $?
run DRY_RUN=1; [[ "$(posts)" == 0 && -z "$(find "$REC" -name 'c-906*')" && ! -s "$LOG" ]] && grep -q '^PLAN c-002 posts c-906' "$T/out"
ok "6. the dry run prints the PLAN, sends and records nothing" $?
printf 'c-002@boxb %s\n' "$(date +%s)" >"$SP/dispatch/lease"; run
[[ "$(posts)" == 0 ]]; ok "6. the lease on another machine: no post" $?

# --- 7. refused and failed sends ----------------------------------------------
fresh; lane c-907 SPL-17; ended c-907 diss x; run REPLY_RC=10; run
[[ "$(posts)" == 0 ]] && grep -q 'c-907.SPL-17 action=refused .*rc=10' "$LOG"; ok "7. a refusal (a paused topic) is final" $?
[[ "$(lines "$T/notes.log")" == 1 ]] && grep -q 'no end post for c-907 (SPL-17), refused with rc 10' "$T/notes.log"; ok "W4. a final refusal tells the holder once" $?
fresh; lane c-907 SPL-17; ended c-907 diss x; for _ in 1 2 3 4; do run REPLY_RC=1 LANE_END_TRIES=3; done; run
[[ "$(posts)" == 0 && "$(lines "$T/notes.log")" == 1 ]] && grep -q 'action=gave-up .*tries=3' "$LOG"
ok "7. a failing send is tried LANE_END_TRIES times, then the holder is told once" $?

fresh; lane c-907 SPL-17; ended c-907 diss x; run REPLY_RC=1 LANE_END_RETRY_MIN=10; run LANE_END_RETRY_MIN=10
[[ "$(posts)" == 0 ]]; ok "7. the next try waits LANE_END_RETRY_MIN" $?

fresh; lane c-907 SPL-17; ended c-907 diss x; for _ in 1 2 3; do run REPLY_RC=12 LANE_END_TRIES=2; done; night="$(posts)"; run
[[ "$night" == 0 && "$(posts)" == 1 && "$(lines "$T/notes.log")" == 0 ]]; ok "7. the owner's quiet hours (exit 12) use up no try: the post goes after them" $?

# --- the R7 findings ------------------------------------------------------------
fresh; lane c-921 SPL-31; accepted c-921 "$S0..$S2"; run
mkdir -p "$SP/.retired"; mv "$SP/c-921" "$SP/.retired/c-921.20261217T000000Z"; lane c-921 SPL-32; run; run
[[ "$(posts)" == 1 ]]; ok "W1. a reused id gets no Live post from the ACCEPTED of the lane before it" $?
pushed c-921 "$S1..$S2"; printf '%s accepted-close x action=accepted author=c-921 ranges=%s\n' "$(ago '1 minute')" "$S1..$S2" >>"$LOG"; run
[[ "$(posts)" == 2 ]] && grep -q '^\*\*Live\*\*: lane c-921 .*SPL-32' "$T/posts/002"; ok "W1. ...and its own landing is still posted" $?
fresh; lane c-921 SPL-31; accepted c-921 "$S0..$S1"; run
mkdir -p "$SP/.retired"; mv "$SP/c-921" "$SP/.retired/c-921.20261217T000000Z"; lane c-921 SPL-31; accepted c-921 "$S1..$S2" '1 minute'; run; run
[[ "$(posts)" == 2 ]]; ok "W1. a reused id on the SAME issue gets its own post" $?
fresh; lane c-921 SPL-32; printf '%s accepted-close x action=accepted author=c-921 ranges=%s\n' "$(ago '1 minute')" "$S0..$S2" >>"$LOG"; run; run
[[ "$(posts)" == 0 && "$(grep -c 'c-921.unbound action=skip' "$LOG")" == 1 ]]; ok "W1. an ACCEPTED whose ranges no lane dir here pushed: no post, one skip line" $?

fresh; lane c-922 SPL-33; ended c-922 blocked "waits for SPL-1"; run; accepted c-922 "$S0..$S2" '1 minute'; run; run
[[ "$(posts)" == 2 ]] && grep -q '^\*\*Live\*\*: lane c-922' "$T/posts/002" && grep -q '^This replaces the earlier post' "$T/posts/002"
ok "W2. parked, then ACCEPTED: the landed post goes, once, and says it replaces the first" $?
fresh; lane c-922 SPL-33; pushed c-922 "$S0..$S2"; ended c-922 blocked "the rest waits"; run
[[ "$(posts)" == 1 ]] && grep -q '^\*\*Ended, part landed\*\* (blocked)' "$T/posts/001" && ! grep -qi 'without landing' "$T/posts/001"
ok "W2. a lane that pushed and parked the rest is not told as without landing" $?

fresh; lane c-923 SPL-34; ended c-923 diss x; run
[[ "$(posts)" == 1 ]]; ok "W3. no person in the desk's inbox (the real picker): the topic's person is named" $?
fresh; tailmsg c-777 hi >"$T/tail"; lane c-923 SPL-34 "Owner HUM-10: do it"; ended c-923 diss x; run
[[ "$(posts)" == 1 ]]; ok "W3. no person in the topic: the one the brief names" $?
fresh; tailmsg c-777 hi >"$T/tail"; lane c-923 SPL-34; ended c-923 diss x; run; run
[[ "$(posts)" == 0 && "$(lines "$T/notes.log")" == 1 ]] && grep -q 'no person wrote' "$T/notes.log"; ok "W3. no person anywhere: the holder is told once" $?
fresh; lane c-923 SPL-34; ended c-923 diss x; run TAIL_RC=1; [[ "$(posts)" == 0 ]] && run && [[ "$(posts)" == 1 ]]; ok "W3. an unreadable topic is tried again" $?

fresh; lane c-924 SPL-35; ended c-924 diss x; for _ in 1 2 3; do run REPLY_RC=9 LANE_END_TRIES=2; done; run
[[ "$(posts)" == 1 && ! -s "$T/notes.log" ]]; ok "W4. exit 9 (people talk to each other) passes by itself: the post goes later" $?
fresh; lane c-924 SPL-35; ended c-924 diss x; run REPLY_RC=9 LANE_END_WAIT_H=0; run
[[ "$(posts)" == 0 && "$(lines "$T/notes.log")" == 1 ]]; ok "W4. ...but not past LANE_END_WAIT_H: then the holder is told" $?
for r in 1 7; do
  fresh; lane c-924 SPL-35; accepted c-924 "$S0..$S2"; run REPLY_LOST="$r"; run
  answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 07070707; run
  [[ "$(find "$T/posts" -type f -exec grep -l '^```poll' {} + | wc -l)" == 1 && "$(lines "$T/issues.log")" == 1 ]]
  ok "W4. a sent post whose answer was lost (exit $r) is found, not repeated, and its Overrule files the issue" $?
done

# --- 8. overrule --------------------------------------------------------------
fresh; lane c-908 SPL-18; accepted c-908 "$S0..$S2"; run
answer "$P1" "$TOPIC" c-168 "O — Overrule" 01010101; run
[[ "$(posts)" == 1 && ! -s "$T/issues.log" ]]; ok "8. an agent's answer files nothing" $?
answer "$P1" 99999999-2222-4333-8444-555555555555 HUM-10 "O — Overrule" 02020202; run
[[ "$(posts)" == 1 && ! -s "$T/issues.log" ]]; ok "8. an answer in another topic files nothing" $?
answer "$P1" "$TOPIC" HUM-10 "K — Keep" 03030303; run
[[ ! -s "$T/issues.log" && "$(posts)" == 1 ]] && grep -q 'action=keep .*from=HUM-10' "$LOG"; ok "8. Keep is recorded, files and posts nothing" $?
answer "$P1" "$TOPIC" HUM-10 "O — Overrule: file a follow-up issue" 04040404
run ISSUE_CONTEXT=stale ISSUE_SCOPE=stale ISSUE_ACCEPTANCE=stale ISSUE_ANCHOR=stale ISSUE_TYPE_PRIO=Bug ISSUE_PRIORITY=1; run
[[ "$(lines "$T/issues.log")" == 1 ]] && grep -q "^CREATE as=c-002 epic=SPL-2398 topic=$TOPIC title=Overruled: .*SPL-18.*Spec: $SPEC" "$T/issues.log"
ok "8. an overrule files ONE issue under the lane's epic and spec, linked to the topic" $?
# SPL-9355 (spec 135 P2-05g): the five attributes go out as flags, one each,
# and a caller's own values (stale, Bug, prio 1 above) do not get in. RED while
# _spl_lane_end_file writes them as lines of the description.
while IFS= read -r want; do
  grep -qxF -- "$want" "$T/issues.log.args" && [[ "$(grep -c -- "^${want%%=*}=" "$T/issues.log.args")" == 1 ]]
  ok "8. SPL-9355: the follow-up sends ${want%%=*} as its own field" $?
done <<EOF_ATTRS
--context=HUM-10 overruled the end of lane c-908 (SPL-18) in discussion $TOPIC, so the work SPL-18 tracked is not finished; this issue holds what must change.
--scope=in scope: what HUM-10 says must change in the work of SPL-18; out of scope: SPL-18's other work, already landed or ended.
--acceptance=what HUM-10 says must change in the work of SPL-18 is on master, and HUM-10 accepts it in discussion $TOPIC.
--anchor=epic SPL-2398, spec $SPEC, discussion /t/$TOPIC, follows SPL-18.
--type=Chore
EOF_ATTRS
grep -q "desc=Spec: $SPEC||HUM-10 overruled the end of lane c-908 on SPL-18\.||- The end post: " "$T/issues.log" &&
  ! grep -qE '(Context / Why|Scope & Non-Goals|Acceptance Criteria|Traceability anchor|Type & Priority):' "$T/issues.log"
ok "8. SPL-9355: the description keeps the rest and has none of the five lines" $?
[[ -e "$T/issues.log.flags" && ! -s "$T/issues.log.flags" ]]; ok "8. no empty --parent or --description-file and no caller's --priority goes to the hub" $?
[[ "$(posts)" == 2 ]] && grep -q '^\*\*Planned, not built yet.\*\* .*\[SPL-9001\](https://wui.invalid/issues?issue=SPL-9001)\. ' "$T/posts/002"
ok "8. one line in the topic names the follow-up" $?
[[ "$(lines "$T/notes.log")" == 1 ]] && grep -q -- "--to c-002 --kind note --task dispatch-${TOPIC:0:8} .*HUM-10 overruled" "$T/notes.log"
ok "8. one note to the holder" $?

# --- 9. a failed filing -------------------------------------------------------
fresh; lane c-909 SPL-19; accepted c-909 "$S0..$S2"; run
answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 05050505; run CREATE_RC=1
rm -f "${INBOX:?}/20261217T120000Z--HUM-10--05050505.json"; run
[[ "$(lines "$T/issues.log")" == 1 ]]; ok "9. a failed filing is tried again from its record, not from the inbox" $?
fresh; lane c-909 SPL-19; accepted c-909 "$S0..$S2"; run
answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 06060606; for _ in 1 2 3; do run CREATE_RC=1 LANE_END_TRIES=2; done
[[ "$(lines "$T/notes.log")" == 1 ]] && grep -q 'could not be filed after 2 tries' "$T/notes.log"; ok "9. after the last try the holder is told once" $?

fresh; lane c-909 SPL-19; accepted c-909 "$S0..$S2"; run
answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 08080808; run CREATE_LOST=1; run
[[ "$(lines "$T/issues.log")" == 1 ]] && grep -q 'action=overruled .*followup=SPL-9001' "$LOG"; ok "9. a filing whose answer was lost is found, not filed twice" $?

# --- 10. the wiring -----------------------------------------------------------
fresh; lane c-910 SPL-20; ended c-910 diss x
ACT=do_spl_accepted_close run LANE_END_TEST=1; rc=$?
[[ "$rc" == 0 && "$(posts)" == 1 ]]; ok "10. do_spl_accepted_close posts the end of an ended lane" $?
fresh; lane c-910 SPL-20; ended c-910 diss x
ACT=do_spl_accepted_close run LANE_END_TEST=1 LANE_END_TRIES=0; rc=$?
[[ "$rc" == 0 ]] && grep -q 'WARN the lane end posts failed' "$T/out"; ok "10. a failing end post never changes its exit code" $?
fresh; lane c-910 SPL-20; ended c-910 diss x; ACT=do_spl_accepted_close run
[[ "$(posts)" == 0 ]] && grep -q 'OK accepted close' "$T/out"; ok "10. under SPOOL_TEST=1 it stays off unless a test asks" $?

# --- 11. ACCEPTED by hand -----------------------------------------------------
fresh; lane c-911 SPL-21; mkdir -p "$SP/c-911/lifetime/push-master"
printf '%s %s..%s\n' "$(ago '2 hours')" "$S0" "$S2" >"$SP/c-911/lifetime/push-master/pushes.log"
run LANE_END_LANE=c-911; run LANE_END_LANE=c-911
[[ "$(posts)" == 1 ]] && grep -q "\`${S1:0:12}\` is served" "$T/posts/001" && ! grep -q 'rule 2' "$T/posts/001"
ok "11. LANE_END_LANE posts one end for a lane ACCEPTED by hand, and does not claim rule 2 ran" $?
lane c-912 SPL-22; run LANE_END_LANE=c-912; rc=$?
[[ "$rc" == 1 && "$(posts)" == 1 ]]; ok "11. a lane with no push is refused" $?

# --- 12. the lease moves between the post and the answer (SPL-8364) -----------
one_issue() { [[ "$(lines "$T/issues.log")" == 1 ]] && grep -q "^CREATE as=$1 .*SPL-41" "$T/issues.log"; }
# moved: c-002 posts the end of c-931; then the lease moves to c-003
moved() { fresh; seat c-003 >/dev/null; lane c-931 SPL-41; accepted c-931 "$S0..$S2"; run; lease c-003; run; }
moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 12120001; run; run
one_issue c-003 && [[ "$(posts)" == 2 ]] && grep -q -- '--to c-003 ' "$T/notes.log"
ok "12. RED lease move: the Overrule in the earlier holder's inbox files one issue, as the new holder, who gets the note" $?
moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 12120002; mv "$INBOX"/*12120002.json "$INBOX/../archive/"; run
one_issue c-003; ok "12. RED lease move: ...and from its archive" $?
moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 12120003; cp "$INBOX"/*12120003.json "$(seat c-003)/"; run; lease c-002; run; run
one_issue c-003 && [[ "$(posts)" == 2 && "$(lines "$T/notes.log")" == 1 ]]
ok "12. the same answer in both seats, and the lease moved back: one issue, one line, one note" $?
moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 12120004; mv "$INBOX"/*12120004.json "$(seat g-002)/"; run
one_issue c-003; ok "12. RED lease move: the earlier holder's seat under another vendor letter (g-002) is read too" $?
fresh; seat c-003 >/dev/null; lane c-931 SPL-41; accepted c-931 "$S0..$S2"; run; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 12120005; run; run
one_issue c-002; ok "12. control, no move: one issue, as the holder" $?
moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 12120006; mv "$INBOX"/*12120006.json "$(seat c-777)/"; run
[[ ! -s "$T/issues.log" ]]; ok "12. a copy in a lane's own seat only is not read" $?

# --- 13. a seat dir it cannot read (SPL-8435) ---------------------------------
if [[ "$(id -u)" != 0 ]]; then
  # since10: the last look 10 minutes ago, the answer in c-003 5 minutes old
  since10() { echo "$(( $(date +%s) - 600 ))" | tee "$REC/answers.since"; }
  C3="${INBOX%/c-002/inbox}/c-003"
  moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 13130001; mv "$INBOX"/*13130001.json "$C3/inbox/"
  touch -d '-5 minutes' "$C3/inbox"/*13130001.json; s0="$(since10)"; chmod 000 "$C3"; run; chmod 700 "$C3"
  [[ "$(grep -c "WARN cannot read the seat dir $C3:" "$T/out")" == 1 && "$(cat "$REC/answers.since")" == "$s0" && ! -s "$T/issues.log" ]]
  ok "13. RED an unreadable seat dir: one WARN naming it, answers.since kept, nothing filed" $?
  run; one_issue c-003; ok "13. RED ...and once readable, the next run reads the answer in it: one issue" $?
  moved; s0="$(since10)"; chmod 000 "$C3/inbox"; run; chmod 700 "$C3/inbox"
  grep -q "WARN cannot read the seat dir $C3/inbox:" "$T/out" && [[ "$(cat "$REC/answers.since")" == "$s0" ]]
  ok "13. an unreadable inbox of a seat: WARN, answers.since kept" $?
  moved; s0="$(since10)"; run
  ! grep -q 'WARN cannot read the seat dir' "$T/out" && (( $(cat "$REC/answers.since") > s0 ))
  ok "13. control, every seat readable: no WARN, answers.since moves on" $?
fi

# --- 14. one unreadable file; an unsearchable spool root (SPL-8448) -----------
if [[ "$(id -u)" != 0 ]]; then
  ROOT="${INBOX%/c-002/inbox}"
  moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 14140001; F="$(echo "$INBOX"/*14140001.json)"
  touch -d '-5 minutes' "$F"; s0="$(since10)"; chmod 000 "$F"; run; chmod 600 "$F"
  [[ "$(grep -c "WARN cannot read the answer file $F:" "$T/out")" == 1 && "$(cat "$REC/answers.since")" == "$s0" && ! -s "$T/issues.log" ]]
  ok "14. RED one unreadable file in a readable inbox: one WARN naming it, answers.since kept, nothing filed" $?
  run; run; one_issue c-003; ok "14. RED ...and once readable, the next run reads it: one issue, and the run after files none again" $?
  moved; answer "$P1" "$TOPIC" HUM-10 "O — Overrule" 14140002; mv "$INBOX"/*14140002.json "$C3/inbox/"
  touch -d '-5 minutes' "$C3/inbox"/*14140002.json; s0="$(since10)"; chmod 600 "$ROOT"; run; chmod 700 "$ROOT"
  [[ "$(grep -c "WARN cannot search the desk spool root $ROOT:" "$T/out")" == 1 && "$(cat "$REC/answers.since")" == "$s0" && ! -s "$T/issues.log" ]]
  ok "14. RED an unsearchable desk spool root: one WARN naming it, answers.since kept, nothing filed" $?
  run; run; one_issue c-003; ok "14. RED ...and once searchable, the next run reads the answer under it: one issue, and the run after files none again" $?
fi

# --- 15. the cost (SPL-10288) -------------------------------------------------
[[ ! -s "$T/missing" ]] && pass "15. no run file is missing from LE_RUN" || fail "15. add to LE_RUN the run file of: $(sort -u "$T/missing" | xargs)"
mkdir -p "$T/shim"
printf '#!/bin/sh\necho dirname >>%q\nexec %q "$@"\n' "$T/starts" "$(command -v dirname)" >"$T/shim/dirname"; chmod +x "$T/shim/dirname"
# cost [VAR=value]...: one run that posts one end; DN = its dirname starts
cost() {
  fresh; lane c-941 SPL-51; ended c-941 diss x; : >"$T/starts"
  run PATH="$T/shim:$PATH" "$@"; DN="$(grep -cx dirname "$T/starts")"
}
cost; [[ "$(posts)" == 1 && "$DN" -le 15 ]]; ok "15. one run starts $DN dirname (<= 15; over: are all run files sourced again?)" $?
cost LE_RUN=; [[ "$(posts)" == 1 && "$DN" -gt 15 ]]; ok "15. RED CONTROL: every run file sourced -> $DN dirname" $?

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
