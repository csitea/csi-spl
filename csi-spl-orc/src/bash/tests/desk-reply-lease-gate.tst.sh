#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-3520 (grade fix C) - do_spl_desk_reply refuses the FIRST agent
#          reply in a topic from a seat that does not hold the dispatch lease
#          right now, for every vendor (owner HUM-10, t1 99ffa592 msg
#          ce2045be; grok-dispatch-grade-2026-10-25.md section 5: g-001 wrote
#          14 first replies outside the lease). The desk spool is stubbed:
#          every call is logged, `hub-tail` prints $TAIL (or fails with
#          TAIL_FAIL=1), `topics` fails (no #lobby welcome topic), `send` ok.
#   1. a non-holder's first reply -> refused, exit 8, nothing sent, the
#      FATAL names the holder; an RSP-* responder post is not an agent reply
#   2. the holder (its box matched) and the orchestrator lease holder ->
#      sent; the holder's id on ANOTHER machine -> refused
#   3. not the first reply: an agent already answered in the topic -> sent
#   4. the human addressed the seat (@<id>, a DM to it) -> sent
#   5. a channel seat of the workspace (brief `Channel: t1 #<ch>`) and a
#      workspace seat on a box claimed by it -> sent; a channel seat of
#      another workspace -> refused
#   6. no lease file (a box without dispatchers) -> sent, no hub-tail read;
#      a hub-tail that fails -> refused
#   7. the picker path (no DESK_TASK) is gated too
#   8. SPL-3542: a channel seat passes only in the topic's own channel when
#      hub-tail --with-channel names it; a sole-seat channel (channel-rules
#      map column 6) takes a first reply from that seat only, the dispatch
#      and orch lease holders refused; a malformed column 6 refuses; not a
#      first reply, or another channel: the holder still posts; a spool
#      without --with-channel: the rule is not checked (WARN)
#  10. SPL-5932 (t1 topic 035cb09e, the 47 s race): another seat answered
#      the newest human post -> a non-holder's reply refused, exit 10,
#      nothing sent, the seat named; the dispatch holder still replies (a
#      standby seat answered first); the seat the post addressed (@id, DM)
#      replies; its own earlier answer, an RSP-* post or a newer human post
#      do not refuse; the orch lease holder is refused; no lease file: none
#  11. SPL-7544 (c-001 finding 5cb9010c): a seat placed on the topic
#      (brief Topic: <uuid> / **Discussion:** `<8 hex>`) answers the owner's
#      newest post after an orchestrator take line and relay, and so does a
#      second seat placed on it; a role seat's take line is no lane seat's
#      answer, its real answer is; an unrelated seat after the topic's seat
#      and a role seat after a role seat are still refused; a quoted, bulleted,
#      none, later-on-the-line or look-alike id places no seat (R7 a-722)
#  12. SPL-5029: a topic of a hub that is not LEASE_ENV's with a picked seat:
#      that seat replies first, the lease holders do not
#   9. SPL-4444 (topic 63674838): this box's tail holds no agent post
#      but the hub counts one from another box (hub-tail --agent-count) ->
#      sent, in a sole-seat channel too; a count of 0 -> refused; a count
#      that cannot be read (hub, old binary) -> refused, a WARN; a tail that
#      already shows an agent post asks no count
# With --agent-count the stub prints {"agents":$AGENT_COUNT} (default 0;
# "fail" = the hub cannot answer, "old" = a binary without the flag).
# The stub's hub-tail prints $TAIL; with --with-channel and NO_WITH_CH=1 it
# fails as an old binary does. Until cr_sole_seat is on the tree (c-834,
# SPL-3542) the snippet defines a stand-in with its contract (column 6).
# The red control: without the gate call in do_spl_desk_reply, 7 of 16 fail:
# 1 (both), 2 (other machine), 4 (the control), 5 (other workspace), 6 (tail
# fails) and 7 (the picker). Without rule 0 (the sole-seat block in
# spl_desk_lease_gate) 6 of 8 fail: holder, orch, other machine, malformed,
# unread topic, old binary. Matching the tenant only (the old rule 3): 1 of 8
# fails (another channel's topic). Without the hub count (SPL-4444, the
# _spl_desk_lease_first fallback, the old gate) 5 of 7 in section 9 fail:
# the cross-box reply and the sole-seat follow-up are refused, and the count
# of 0, the unread count and the old binary refuse without asking the count.
# Without the second-seat gate call (SPL-5932) 4 of 11 in section 10 fail:
# the race, the msg named in its FATAL, the longer-id control and the orch
# holder; the non-holder's reply goes through (rc 0, one send).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
TK=44444444-4444-4444-8444-444444444444
R="$T/root"
mkdir -p "$R/dispatch"
for a in c-002 c-003 g-001 c-001 c-423; do mkdir -p "$T/state/dev/desk/t1/box-desk/spool/$a"; done
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"
HUMPOST='{"v":1,"msg_id":"h-1","task_id":"'"$TK"'","ts":"2026-10-26T08:00:00Z","from":"HUM-10","to":"ALL-0","kind":"note","body":"the menu is gone","files":[]}'
python3 - "$T/inbox.json" "$TK" <<'EOF_PY'
import json, sys
json.dump([{"v": 1, "msg_id": "h-1", "task_id": sys.argv[2], "ts": "2026-10-26T08:00:00Z",
            "from": "HUM-10", "to": "ALL-0", "kind": "note", "body": "the menu is gone", "files": []}],
          open(sys.argv[1], "w"))
EOF_PY

# lease <dispatch holder> [orch holder] - the lease files ("" = no file)
lease() {
  rm -f "$R/dispatch/lease" "$R/dispatch/lease.orch"
  [[ -n "$1" ]] && echo "$1 1793011942" >"$R/dispatch/lease"
  [[ -n "${2:-}" ]] && echo "$2 1793011942" >"$R/dispatch/lease.orch"
  return 0
}

# reply <agent> [VAR=value]... - DRY_RUN=0 against the stubbed spool, into
# topic $TK for HUM-10 unless DESK_TASK / DESK_TO say otherwise; the calls land
# in $T/calls, the output in $T/o, the exit code in $T/rc.
reply() {
  local agent="$1" rc=0; shift
  : >"$T/calls"
  rm -f "$T/state/dev/desk/t1/box-desk/answered"
  SNIPPET="$STANDIN"'
do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_spool() {
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  local IFS="|"; echo "$*" >>"$CALLS"
  case "$1" in
    recv) cat "$INBOX" ;;
    hub-tail) [[ "${TAIL_FAIL:-0}" == 1 ]] && { echo "spool: hub unreachable"; return 1; }
      if [[ "$*" == *--agent-count* ]]; then
        case "${AGENT_COUNT:-0}" in
          fail) echo "spool: the hub does not answer agent_count"; return 1 ;;
          old) echo "flag provided but not defined: -agent-count"; return 2 ;;
          *) echo "{\"agents\":${AGENT_COUNT:-0},\"task_id\":\"x\"}"; return 0 ;;
        esac
      fi
      [[ "${NO_WITH_CH:-0}" == 1 && "$*" == *--with-channel* ]] && { echo "flag provided but not defined: -with-channel"; return 1; }
      printf "%s\n" "$TAIL" ;;
    topics) echo "spool: no such channel"; return 1 ;;
    send) echo "{\"msg_id\":\"s-1\",\"delivery\":\"sent\"}" ;;
  esac
}
do_spl_desk_reply' in_orc SPOOL_ROOT="$R" SPL_DESK_LEASE_GATE_TEST=1 LEASE_MACHINE=box-a TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT="$agent" \
    DESK_TO=HUM-10 DESK_TASK="$TK" DESK_BODY="Here is how the menu works." DRY_RUN=0 \
    CALLS="$T/calls" INBOX="$T/inbox.json" TAIL="$HUMPOST" "$@" >"$T/o" 2>&1 || rc=$?
  echo "$rc" >"$T/rc"
}
STANDIN=""
grep -q '^cr_sole_seat()' "$PROJ_ROOT/src/bash/features/spawn-agents/lib/channel-rules.inc.sh" || STANDIN='
cr_sole_seat() {
  local seat
  [ -e "$(cr_map)" ] || return 1
  seat="$(awk -F"\t" -v t="$1" -v c="$2" '"'"'$1 !~ /^#/ && $1 == t && $2 == c { print $6; exit }'"'"' "$(cr_map)")"
  [ -n "$seat" ] && [ "$seat" != "-" ] || return 1
  [[ "$seat" =~ ^[a-z]-[0-9]{3}@[A-Za-z0-9._-]+$ ]] || { echo "FATAL channel rules: bad sole seat $seat" >&2; return 2; }
  printf "%s\n" "$seat"
}'
sent() { grep -c '^send|' "$T/calls"; }
ok_sent() { [[ "$(cat "$T/rc")" == 0 && "$(sent)" == 1 ]]; }
refused() { [[ "$(cat "$T/rc")" == 8 && "$(sent)" == 0 ]] && grep -q 'SPL-3520' "$T/o"; }
show() { echo "rc=$(cat "$T/rc") calls=$(tr '\n' ' ' <"$T/calls") out=$(tail -n 3 "$T/o")"; }

# --- 1. a non-holder's first reply ---------------------------------------------------
lease c-002@box-a c-001@box-b
reply g-001
refused && grep -q 'c-002@box-a' "$T/o" &&
  pass "a non-holder's first reply in a topic is refused (exit 8, nothing sent, the holder named)" ||
  fail "non-holder first reply not refused: $(show)"
reply g-001 TAIL="$HUMPOST"$'\n''{"v":1,"msg_id":"r-1","task_id":"'"$TK"'","ts":"2026-10-26T08:00:05Z","from":"RSP-1","to":"HUM-10","kind":"note","body":"Seen","files":[]}'
refused && pass "an RSP-* responder's post is not an agent reply: still refused" || fail "RSP post counted as a reply: $(show)"

# --- 2. the lease holders ------------------------------------------------------------
reply c-002
ok_sent && pass "the dispatch lease holder (its box matched) posts the first reply" || fail "holder refused: $(show)"
lease c-002@box-a g-001@box-a
reply g-001
ok_sent && pass "the orchestrator lease holder (the 3-minute backstop) posts the first reply" || fail "orch holder refused: $(show)"
lease c-002@box-b c-001@box-b
reply c-002
refused && pass "the holder's id on ANOTHER machine (c-002@box-b, this box box-a) is refused" || fail "other-machine id not refused: $(show)"
lease c-002@box-a c-001@box-b

# --- 3. not the first reply ----------------------------------------------------------
reply g-001 TAIL="$HUMPOST"$'\n''{"v":1,"msg_id":"a-1","task_id":"'"$TK"'","ts":"2026-10-26T08:01:00Z","from":"g-001","to":"HUM-10","kind":"note","body":"Taken","files":[]}'
ok_sent && pass "the topic's owner answering again is not refused" || fail "owner follow-up refused: $(show)"

# --- 4. the human addressed the seat -------------------------------------------------
reply g-001 TAIL='{"v":1,"msg_id":"h-2","task_id":"'"$TK"'","ts":"2026-10-26T08:00:00Z","from":"HUM-10","to":"ALL-0","kind":"note","body":"@g-001 what broke?","files":[]}'
ok_sent && pass "a post naming @g-001 lets g-001 answer first" || fail "@mention refused: $(show)"
reply g-001 TAIL='{"v":1,"msg_id":"h-3","task_id":"'"$TK"'","ts":"2026-10-26T08:00:00Z","from":"HUM-10","to":"g-001","kind":"note","body":"what broke?","files":[]}'
ok_sent && pass "a DM to g-001 lets g-001 answer first" || fail "DM refused: $(show)"
reply g-001 TAIL='{"v":1,"msg_id":"h-4","task_id":"'"$TK"'","ts":"2026-10-26T08:00:00Z","from":"HUM-10","to":"ALL-0","kind":"note","body":"@g-0012 and mail@g-001x","files":[]}'
refused && pass "CONTROL: a longer id (@g-0012) is not a mention of g-001" || fail "mention matched a longer id: $(show)"

# --- 5. channel and workspace seats --------------------------------------------------
mkdir -p "$R/c-423/lifetime"
printf '# Lane brief\nChannel: t1 #ops\n' >"$R/c-423/lifetime/brief.md"
reply c-423
ok_sent && pass "a channel seat of the workspace (Channel: t1 #ops) posts the first reply" || fail "channel seat refused: $(show)"
printf '# Lane brief\nChannel: other #ops\n' >"$R/c-423/lifetime/brief.md"
reply c-423
refused && pass "a channel seat of ANOTHER workspace is refused" || fail "other-workspace channel seat not refused: $(show)"
mkdir -p "$T/ws/t1"; echo t1 >"$T/ws/claim"
mkdir -p "$T/ws/t1/state/dev/desk/t1/box-desk/spool/g-001"
echo pub >"$T/ws/t1/state/dev/desk/t1/box-desk/pinned"
reply g-001 SPL_WS_BASE="$T/ws" SPL_STATE_DIR="$T/ws/t1/state/dev"
ok_sent && pass "a workspace seat on a box claimed by the workspace posts the first reply" || fail "workspace seat refused: $(show)"

# --- 6. no lease file; an unreadable topic -------------------------------------------
lease ""
reply g-001
ok_sent && ! grep -q '^hub-tail|' "$T/calls" && pass "no lease file: no gate, no hub-tail read (today's behaviour)" || fail "no-lease box gated: $(show)"
lease c-002@box-a c-001@box-b
reply g-001 TAIL_FAIL=1
refused && grep -q 'cannot read topic' "$T/o" && pass "a hub-tail that fails refuses a non-holder" || fail "tail failure not refused: $(show)"

# --- 7. the picker path --------------------------------------------------------------
reply g-001 DESK_TO= DESK_TASK=
refused && grep -q '^recv|' "$T/calls" && pass "the picker path (no DESK_TASK) is gated too" || fail "picker path not gated: $(show)"
reply c-002 DESK_TO= DESK_TASK=
ok_sent && pass "CONTROL: the picker path lets the holder answer" || fail "picker path refused the holder: $(show)"

# --- 8. the topic's channel; a sole-seat channel (SPL-3542) -------------------------
chtail() { sed 's/^{/{"channel":"'"$1"'",/' <<<"${2:-$HUMPOST}"; }
printf '# Lane brief\nChannel: t1 #ops\n' >"$R/c-423/lifetime/brief.md"
reply c-423 TAIL="$(chtail ops)"
ok_sent && pass "a channel seat posts the first reply in a topic of its own channel" || fail "own-channel seat refused: $(show)"
reply c-423 TAIL="$(chtail sales)"
refused && pass "a channel seat of the workspace is refused in ANOTHER channel's topic" || fail "other-channel seat not refused: $(show)"
DOC=0f0e0d0c-0b0a-4908-8706-050403020100
MAP="$T/channel-rules.tsv"
printf 't1\tsolo\t%s\tprd\tc-423\tc-423@box-a\nt1\tops\t%s\tprd\tc-423\n' "$DOC" "$DOC" >"$MAP"
printf '# Lane brief\nChannel: t1 #solo\n' >"$R/c-423/lifetime/brief.md"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo)"
refused && grep -q 'sole seat, c-423@box-a' "$T/o" && grep -q 'SPL-3542' "$T/o" &&
  pass "a sole-seat channel: the dispatch lease holder's first reply is refused, the sole seat named" ||
  fail "holder passed in a sole-seat channel: $(show)"
lease c-002@box-a g-001@box-a
reply g-001 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo)"
refused && pass "a sole-seat channel: the orchestrator lease holder is refused too" || fail "orch passed in a sole-seat channel: $(show)"
lease c-002@box-a c-001@box-b
reply c-423 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo)"
ok_sent && pass "a sole-seat channel: the sole seat (its box matched) posts the first reply" || fail "sole seat refused: $(show)"
reply c-423 SPOOL_CHANNEL_RULES_MAP="$MAP" LEASE_MACHINE=box-z TAIL="$(chtail solo)"
refused && pass "the sole seat's id on ANOTHER machine is refused" || fail "sole seat on another box passed: $(show)"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo "$HUMPOST"$'\n''{"v":1,"msg_id":"a-2","task_id":"'"$TK"'","ts":"2026-10-26T08:01:00Z","from":"c-423","to":"HUM-10","kind":"note","body":"Taken","files":[]}')"
ok_sent && pass "a sole-seat channel: a reply that is not the first is not refused" || fail "follow-up refused in a sole-seat channel: $(show)"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail ops)"
ok_sent && pass "CONTROL: a mapped channel without a sole seat lets the holder post" || fail "holder refused in a channel without a sole seat: $(show)"
printf 't1\tsolo\t%s\tprd\tc-423\tc-423\n' "$DOC" >"$MAP"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo)"
refused && grep -q 'cannot tell the sole seat' "$T/o" && pass "a malformed sole seat (no @<box>) refuses: fail closed" || fail "malformed sole seat passed: $(show)"
printf 't1\tsolo\t%s\tprd\tc-423\tc-423@box-a\n' "$DOC" >"$MAP"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo)" TAIL_FAIL=1
refused && grep -q 'cannot read topic' "$T/o" && pass "a map and a topic that cannot be read: the holder is refused (fail closed)" || fail "unread topic passed the holder: $(show)"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$HUMPOST" NO_WITH_CH=1
ok_sent && grep -q 'sole-seat rule is not checked' "$T/o" && grep -q 'hub-tail|--task|'"$TK"'|--json' "$T/calls" &&
  pass "a spool without --with-channel: plain --json, the rule not checked, a WARN" || fail "old binary path: $(show)"

# --- 9. a first reply made from another box (SPL-4444) ------------------------------
lease c-002@box-a c-001@box-b
reply g-001 AGENT_COUNT=1
ok_sent && grep -q '^hub-tail|--task|'"$TK"'|--agent-count$' "$T/calls" &&
  pass "this box's tail holds no agent post, the hub counts one from another box: not a first reply, sent" ||
  fail "cross-box first reply not seen: $(show)"
reply g-001 AGENT_COUNT=0
refused && grep -q '^hub-tail|--task|'"$TK"'|--agent-count$' "$T/calls" &&
  pass "CONTROL: the hub counts no agent post either: still refused" || fail "a count of 0 passed: $(show)"
reply g-001 AGENT_COUNT=fail
refused && grep -q 'cannot be read' "$T/o" && grep -q 'SPL-4444' "$T/o" &&
  pass "a hub count that cannot be read refuses (fail closed), a WARN" || fail "unread count passed: $(show)"
reply g-001 AGENT_COUNT=old
refused && grep -q 'cannot be read' "$T/o" && pass "a spool without --agent-count refuses (fail closed)" || fail "old binary passed: $(show)"
reply g-001 AGENT_COUNT=-1
refused && pass "a malformed count (negative) refuses" || fail "a negative count passed: $(show)"
reply g-001 AGENT_COUNT=0 TAIL="$HUMPOST"$'\n''{"v":1,"msg_id":"a-3","task_id":"'"$TK"'","ts":"2026-10-26T08:01:00Z","from":"g-001","to":"HUM-10","kind":"note","body":"Taken","files":[]}'
ok_sent && ! grep -q -- '--agent-count' "$T/calls" &&
  pass "a tail that shows an agent post asks the hub no count" || fail "count asked though the tail answered: $(show)"
printf 't1\tsolo\t%s\tprd\tc-423\tc-423@box-a\n' "$DOC" >"$MAP"
reply c-002 SPOOL_CHANNEL_RULES_MAP="$MAP" TAIL="$(chtail solo)" AGENT_COUNT=2
ok_sent && pass "a sole-seat channel: the sole seat answered from another box, the holder's follow-up is not refused" ||
  fail "sole-seat follow-up across boxes refused: $(show)"

# --- 10. a second seat answers a post another seat answered (SPL-5932) -----------------
# The topic of the 47 s race: both seats had answered in it before, so the
# first-reply gate above lets either through; then the owner posts h-9 and
# the holder c-002 answers it 8 s later.
lease c-002@box-a c-001@box-b
hp() { echo '{"v":1,"msg_id":"'"$1"'","task_id":"'"$TK"'","ts":"'"$2"'","from":"HUM-10","to":"'"${4:-ALL-0}"'","kind":"note","body":"'"$3"'","files":[]}'; }
ap() { echo '{"v":1,"msg_id":"'"$1"'","task_id":"'"$TK"'","ts":"'"$2"'","from":"'"$3"'","to":"HUM-10","kind":"note","body":"answer","files":[]}'; }
OLD="$(hp h-0 2026-11-18T11:00:00Z 'is it built?')"$'\n'"$(ap a-10 2026-11-18T11:01:00Z c-002)"$'\n'"$(ap a-11 2026-11-18T11:02:00Z c-003)"
RACE="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z 'go')"$'\n'"$(ap a-12 2026-11-18T12:16:08Z c-002)"
reply c-003 TAIL="$RACE"
[[ "$(cat "$T/rc")" == 10 && "$(sent)" == 0 ]] && grep -q 'SPL-5932' "$T/o" && grep -q 'c-002 already answered human post h-9' "$T/o" &&
  pass "the 47 s race: a non-holder's answer to a post the holder answered is refused (exit 10, nothing sent)" ||
  fail "second seat not refused: $(show)"
grep -q 'msg a-12' "$T/o" && pass "the FATAL names the other seat's answer (a-12)" || fail "FATAL lacks the answer id: $(show)"
STANDBY="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z 'go')"$'\n'"$(ap a-13 2026-11-18T12:16:08Z c-003)"
reply c-002 TAIL="$STANDBY"
ok_sent && pass "a standby seat answered first: the dispatch holder still replies" || fail "holder refused after a standby answer: $(show)"
reply c-003 TAIL="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z '@c-003 can it start?')"$'\n'"$(ap a-12 2026-11-18T12:16:08Z c-002)"
ok_sent && pass "the seat the post names (@c-003) replies after the holder" || fail "@-addressed seat refused: $(show)"
reply c-003 TAIL="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z 'can it start?' c-003@box-a)"$'\n'"$(ap a-12 2026-11-18T12:16:08Z c-002)"
ok_sent && pass "the seat the post is a DM to replies after the holder" || fail "DM-addressed seat refused: $(show)"
reply c-003 TAIL="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z '@c-0031 go')"$'\n'"$(ap a-12 2026-11-18T12:16:08Z c-002)"
[[ "$(cat "$T/rc")" == 10 ]] && pass "CONTROL: a longer id (@c-0031) does not address c-003" || fail "longer id addressed c-003: $(show)"
reply c-003 TAIL="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z 'go')"$'\n'"$(ap a-13 2026-11-18T12:16:08Z c-003)"
ok_sent && pass "its own earlier answer to the post does not refuse a seat" || fail "own follow-up refused: $(show)"
reply c-003 TAIL="$OLD"$'\n'"$(hp h-9 2026-11-18T12:16:00Z 'go')"$'\n'"$(ap r-9 2026-11-18T12:16:02Z RSP-1)"
ok_sent && pass "a responder's (RSP-*) post is no other seat's answer" || fail "RSP post refused the seat: $(show)"
reply c-003 TAIL="$RACE"$'\n'"$(hp h-10 2026-11-18T12:20:00Z 'and the docs?')"
ok_sent && pass "a newer human post after the other seat's answer opens the topic again" || fail "newer human post still refused: $(show)"
lease c-002@box-a c-003@box-a
reply c-003 TAIL="$RACE"
[[ "$(cat "$T/rc")" == 10 && "$(sent)" == 0 ]] && pass "the orchestrator lease holder is refused too: only the dispatch lease passes" || fail "orch holder passed: $(show)"
lease ""
reply c-003 TAIL="$RACE"
ok_sent && pass "no lease file: no second-seat gate" || fail "no-lease box gated: $(show)"
lease c-002@box-a c-001@box-b

# --- 11. the topic's own seats; a role seat's take line (SPL-7544) -------------------
# c-001 finding 5cb9010c: in a customer channel topic with two seats placed on it the
# orchestrator's take line (and every relay after it) counted as THE answer,
# so both seats were refused, even for owner posts newer than the take line.
# R7 a-722 (msg 334c26ad): only a top-level Topic:/Discussion: line whose
# value starts with the topic places a seat, and for a seat not placed there
# only a role seat's take line is skipped, never its real answer.
for a in c-640 c-641 c-642 c-643 c-644; do mkdir -p "$R/$a/lifetime" "$T/state/dev/desk/t1/box-desk/spool/$a"; done
printf '# Lane brief\nTopic: %s\n' "$TK" >"$R/c-640/lifetime/brief.md"
printf '# Lane brief\n**Discussion:** `%s` (t1; context only)\n' "${TK:0:8}" >"$R/c-641/lifetime/brief.md"
printf '# Lane brief\nTopic: 55555555-5555-4555-8555-555555555555\n' >"$R/c-642/lifetime/brief.md"
tp() { echo '{"v":1,"msg_id":"'"$1"'","task_id":"'"$TK"'","ts":"'"$2"'","from":"'"$3"'","to":"HUM-10","kind":"note","body":"Taken by '"$3"': the export. I post the result here.","files":[]}'; }
SEATS="$(hp h-20 2026-12-08T08:12:00Z 'two of you, go')"$'\n'"$(tp t-20 2026-12-08T08:13:06Z c-001)"
SEATS="$SEATS"$'\n'"$(hp h-21 2026-12-08T08:15:00Z 'and the export?')"$'\n'"$(tp t-21 2026-12-08T08:15:10Z c-001@box-a)"
RELAY="$SEATS"$'\n'"$(ap r-21 2026-12-08T08:15:20Z c-001@box-a)"
reply c-640 TAIL="$RELAY"
ok_sent && pass "a take line, a newer owner post and a relay by the orchestrator: the topic's own seat (Topic:) replies" ||
  fail "own seat refused after a role seat's take/relay: $(show)"
reply c-641 TAIL="$RELAY"$'\n'"$(ap a-21 2026-12-08T08:15:30Z c-640)"
ok_sent && pass "two seats placed on one topic: the second (**Discussion:** \`<8 hex>\`) answers the owner's newest post too" ||
  fail "second own seat refused: $(show)"
reply c-640 TAIL="$RELAY"$'\n'"$(ap a-22 2026-12-08T08:15:30Z c-641)"
ok_sent && pass "two seats placed on one topic: the first answers after the second" || fail "first own seat refused: $(show)"
printf '# Lane brief\nTopic:\t%s\n' "$TK" >"$R/c-644/lifetime/brief.md"
reply c-644 TAIL="$RELAY"
ok_sent && pass "a tab after Topic: places the seat too (R7 N1, as the sibling brief readers)" ||
  fail "Topic:<tab><id> did not place c-644: $(show)"
reply c-642 TAIL="$SEATS"
ok_sent && pass "a role seat's take line is no seat's answer for a lane seat of another topic" ||
  fail "role-seat take line refused a lane seat: $(show)"
reply c-642 TAIL="$RELAY"
[[ "$(cat "$T/rc")" == 10 && "$(sent)" == 0 ]] && grep -q 'c-001@box-a already answered human post h-21 .*msg r-21' "$T/o" &&
  pass "CONTROL (R7 W2): a role seat's real answer still refuses a seat not placed on the topic" ||
  fail "unrelated seat passed after a role seat's answer: $(show)"
reply c-642 TAIL="$SEATS"$'\n'"$(ap a-21 2026-12-08T08:15:30Z c-640)"
[[ "$(cat "$T/rc")" == 10 && "$(sent)" == 0 ]] && grep -q 'c-640 already answered human post h-21' "$T/o" &&
  pass "CONTROL (SPL-5932 kept): an unrelated seat answering a post the topic's seat answered is refused" ||
  fail "unrelated second seat not refused: $(show)"
reply c-003 TAIL="$SEATS"
[[ "$(cat "$T/rc")" == 10 ]] && grep -q 'c-001@box-a already answered human post h-21' "$T/o" &&
  pass "CONTROL: between role seats a take line still counts (c-003 after c-001)" || fail "role seat passed after a role seat: $(show)"
# R7 W1: brief lines that name the topic but do not place the seat on it.
ANSWERED="$SEATS"$'\n'"$(ap a-21 2026-12-08T08:15:30Z c-640)"
while IFS='|' read -r what line; do
  printf '# Lane brief\nTopic: 55555555-5555-4555-8555-555555555555\n%s\n' "${line//@TK@/$TK}" >"$R/c-643/lifetime/brief.md"
  reply c-643 TAIL="$ANSWERED"
  [[ "$(cat "$T/rc")" == 10 && "$(sent)" == 0 ]] && pass "CONTROL (R7 W1): $what places no seat" || fail "$what placed c-643: $(show)"
done <<'EOF_LINES'
a quoted line in ## Topic text|> Topic: @TK@
a bullet of prose|- Discussion: do not post in @TK@
a none value (SPL-5266)|Topic: none live (was @TK@)
an id further on the line|Discussion: 66666666 (see also @TK@)
another uuid with the topic's 8 hex|Topic: 44444444-9999-4999-8999-999999999999
the 8 hex glued to a word|Topic: 44444444_other
EOF_LINES

# --- 12. SPL-5029: a topic of a hub the lease files are not for (LEASE_ENV) ----------
lease c-002@box-a c-001@box-a
echo LEASE_ENV=prd >"$R/dispatch/lease.conf"
mkdir -p "$R/dispatch/nolease-seat"; echo "c-003 h-1" >"$R/dispatch/nolease-seat/$TK"
reply c-003
ok_sent && pass "the picked seat (c-003, on standby) posts the first reply" || fail "picked seat refused: $(show)"
for a in c-002 c-001; do
  reply "$a"
  refused && pass "$a, a prd lease holder, does not answer beside the picked seat" || fail "$a answered too: $(show)"
done
reply c-002 TAIL="$HUMPOST"$'\n''{"v":1,"msg_id":"a-9","task_id":"'"$TK"'","ts":"2026-10-26T08:01:00Z","from":"c-003","to":"HUM-10","kind":"note","body":"Here","files":[]}'
[[ "$(cat "$T/rc")" == 10 && "$(sent)" == 0 ]] && pass "...nor after its answer (exit 10)" || fail "holder answered second: $(show)"
echo "role-seat@unproven h-1" >"$R/dispatch/nolease-seat/$TK"
reply c-002
refused && pass "no seat proven: the prd holder does not answer either" || fail "unproven, yet answered: $(show)"
echo "c-003 h-1" >"$R/dispatch/nolease-seat/$TK"; echo LEASE_ENV=dev >"$R/dispatch/lease.conf"
reply c-003
refused && pass "CONTROL: the lease files are this hub's: the pick is not read" || fail "pick read on the lease's hub: $(show)"
reply c-002
ok_sent && pass "CONTROL: ...and the holder posts as before" || fail "holder refused on its hub: $(show)"

echo
if (( fails > 0 )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASSED"
