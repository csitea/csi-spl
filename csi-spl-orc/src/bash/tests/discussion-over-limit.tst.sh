#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_discussion_over_limit (spec 034 FR-RI-005, SPL-9726) over
# fixture rows, a scratch spool root and a fake relay; never the live hub. The
# two-box part runs the real relay script over a stub hub.
# Every "starts nothing" case runs beside a discussion that does start, or is
# followed by the same rows starting once the reason is gone.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-dispatch-lease spl-unanswered-sweep spl-discussion-over-limit spl-discussion-over-limit-read"
S="$T/spool" D="$T/spool/dispatch"; mkdir -p "$D"
printf 'LEASE_MASTER=c-002\nLEASE_ORCH=c-001\n' >"$D/lease.conf"
lease() { echo "$1 $(($(date +%s) - ${2:-0}))" >"$D/lease"; }; lease c-002
ST="$D/discussion-over-limit-dev.state" LED="$D/discussion-over-limit-dev.started.tsv"
cat >"$T/send.sh" <<'SH'
while [ $# -gt 0 ]; do case "$1" in --to) to="$2" ;; --kind) k="$2" ;; --task) t="$2" ;; --body-file) b="$2" ;; esac; shift; done
{ echo "TO $to $k $t"; cat "$b"; } >>"$SEND_LOG"
if [ -n "${HOLD:-}" ]; then for _ in $(seq 600); do [ -e "$HOLD" ] && break; sleep 0.1; done; fi
exit "${SEND_RC:-0}"
SH
cat >"$T/relay.sh" <<'SH'
echo "$*" | head -1 >>"$SEND_LOG.hub"; echo '{"delivery":"recorded"}'; exit "${RELAY_RC:-0}"
SH
id() { printf '%08d-0000-4000-8000-000000000000' "$1"; }
cnf() { printf 'env:\n  box:\n    discussion_over_limit:\n      limit: %s\n      workspaces: { t1: %s, t2: %s }\n      excluded: [%s]\n' "${3:-9}" "$1" "$2" "$(id 7)" >"$T/cnf.yaml"; }
cnf true false
# d <topic no> <count> <open> [state] [ws] [first linked epoch]: issues 1..count
d() {
  local n nums=""
  for ((n = 1; n <= $2; n++)); do nums+="${nums:+,}$n:$((${6:-1000} + n))"; done
  printf 'D\t%s\t%s\t%s\t%s\t%s\t%s\n' "${5:-t1}" "$(id "$1")" "${4:-ok}" "$2" "$3" "$nums"
}
rows() { { printf 'W\tt1\t99\nW\tt2\t99\n'; cat; echo END; } >"$T/rows"; }
# evidence for topics 1..12 of both workspaces; $1 = topic no, $2 = why not
evidence() {
  local n w o
  for n in $(seq 12); do for w in t1 t2; do
    o="$(printf '{"task_id":"%s","msg_id":"m1","channel":"devel","from":"HUM-10","is_parent":1,"body":"## Topic %s 2026-01-02\\nmore"}' "$(id "$n")" "$n" | base64 -w0)"
    printf '%s\t%s\t%s\t%s\n' "$w" "$(id "$n")" "$([[ "$n" == "${1:-}" ]] && echo "$2")" "$o"
  done; done >"$T/ev"; echo END >>"$T/ev"
}
evidence
over() { SNIPPET=do_spl_discussion_over_limit in_orc SPOOL_ROOT="$S" OVER_LIMIT_CNF="$T/cnf.yaml" OVER_LIMIT_ROWS_FILE="$T/rows" OVER_LIMIT_EVIDENCE_FILE="$T/ev" LEASE_MACHINE=box-a SWEEP_SEND="$T/send.sh" SPOOL_FLEET_RELAY_CMD="bash $T/relay.sh" SEND_LOG="$T/sent" HOME="$T/home" "$@" 2>&1; }
live() { : >"$T/sent"; out="$(over DRY_RUN=0 "$@")"; rc=$?; }
sent() { grep -c '^TO ' "$T/sent"; }
kept() { find "$D" -name "*.send.*" | wc -l; }  # task files a run still has to finish
has() { grep -qF -- "$2" <<<"$out" && pass "$1" || fail "$1: no '$2' in: $out"; }
is() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1: got '$2', want '$3': ${out:-} $(cat "$T/sent" 2>/dev/null)"; }
none() { is "$1: nothing sent" "$(sent)" 0; }
base() { rm -f "$ST" "$LED"; rows; live; is "a first run records and starts nothing" "$rc $(sent) $([[ -s "$ST" ]] && echo state)" "0 0 state"; }

# --- 9 -> 10, 8 of them archived: one task, the web page's own instruction
{ d 1 9 1; d 2 40 0; d 3 10 0; } | base
{ d 1 10 2; d 2 40 0; d 3 10 0; } | rows
before="$(cat "$ST")"; : >"$T/sent"; out="$(over)"
none "the report (default)"; is "the report writes no state" "$(cat "$ST")" "$before"
has "the report names it and why" "| t1 | $(id 1) | 10 | 2 | reincarnate: new issue 10 |"
has "the report prints the task" "TASK (not sent):"
live; is "9 -> 10 gives exactly one task; 10 -> 10 and an old 40 none" "$rc $(sent)" "0 1"
out="$(cat "$T/sent")"
has "to the lease holder, as a task" "TO c-002 task dispatch-00000001"
has "reincarnatePost's instruction, its title rule" "**AI action: Re-incarnate discussion** (ai-action=reincarnate): place one seat that re-incarnates topic \`$(id 1)\` into a new topic titled **Topic 1 $(date -u +%F)**."
has "its move step" "spool issue move-open --as <you> --from $(id 1)"
has "the mark the other box looks for" "discussion-over-limit $(id 1)"
live; none "a second run"
{ d 1 11 3; d 2 40 0; d 3 10 0; } | rows; live; none "an 11th issue, started before (once per discussion)"
{ d 1 11 3; d 2 41 1; d 3 10 0; } | rows; live; is "40 -> 41 starts one" "$(sent) $(grep -c "$(id 2)" "$LED")" "1 1"

# --- never for these; each starts once the reason is gone
for why in paused archived private "direct message" "an issue's own discussion" "the lobby"; do
  { d 4 9 1; d 5 9 1; } | base >/dev/null
  { d 4 10 1 "$why"; d 5 10 1; } | rows; live
  is "$why: only the other one starts" "$(sent) $(grep -c "$(id 5)" "$LED")" "1 1"
done
{ d 7 9 1; d 5 9 1; } | base >/dev/null; { d 7 10 1; d 5 10 1; } | rows; live
is "excluded: only the other one starts" "$(sent) $(grep -c "$(id 5)" "$LED")" "1 1"
for why in "such a task is queued or running" "a re-incarnation was already asked there" "started on another box"; do
  { d 4 9 1; d 5 9 1; } | base >/dev/null; evidence 4 "$why"
  { d 4 10 1; d 5 10 1; } | rows; live
  is "$why: only the other one starts" "$(sent) $(grep -c "$(id 5)" "$LED")" "1 1"
done
evidence

# --- two that cross in one run: the older link now, the other the next run
{ d 1 9 1; d 6 9 1; } | base >/dev/null
{ d 1 10 1 ok t1 5000; d 6 10 1; } | rows
live; is "two cross: one now" "$(sent) $(cut -f2 "$LED")" "1 $(id 6)"
live; is "the other the next run" "$(sent) $(tail -1 "$LED" | cut -f2)" "1 $(id 1)"
live; none "then no more"

# --- more OPEN issues than the limit: the split rule, not a re-incarnation
d 1 9 9 | base >/dev/null; d 1 10 10 | rows; live; out="$(cat "$T/sent")"
has "10 open: the split rule is named" "specs/135-work-process/spec.md section 13"
grep -q 'ai-action=reincarnate' "$T/sent" && fail "10 open: a re-incarnation was asked" || pass "10 open: no re-incarnation"
d 1 9 8 | base >/dev/null; d 1 10 9 | rows; live; is "9 open of 10 re-incarnates" "$(grep -c 'ai-action=reincarnate' "$T/sent")" 1

# --- links that are no new issue, a new discussion, lost or damaged state
{ d 1 10 1; d 2 9 1; } | base >/dev/null; { d 1 9 1; d 2 9 1; } | rows; live; { d 1 10 1; d 2 9 1; } | rows; live; none "an issue taken out and put back"
{ d 1 10 1; d 2 9 1; d 8 5 5; } | rows; live; none "a new discussion that took 5 open ones"
{ d 1 10 1; d 2 9 1; d 9 10 1; } | rows; live; is "a new discussion that reaches 10" "$(sent)" 1
d 1 9 1 | base >/dev/null; rm "$ST"; d 1 10 1 | rows; live; is "a lost state: recorded, none sent" "$(sent) $([[ -s "$ST" ]] && echo state)" "0 state"
d 1 9 1 | base >/dev/null; sed -i '$d' "$ST"; d 1 10 1 | rows; live; none "a cut state file"; has "a cut state file is named" "WARN the state file is damaged"

# --- the hub does not answer whole, or the send fails: nothing lost
d 1 9 1 | base >/dev/null; d 1 10 1 | rows; keep="$(cat "$ST")"
sed -i '$d' "$T/rows"; live; is "a cut read: refused, state kept" "$((rc != 0)) $(sent) $([[ "$(cat "$ST")" == "$keep" ]] && echo kept)" "1 0 kept"
d 1 10 1 | rows; live OVER_LIMIT_ROWS_FILE="$T/none"; is "no read: refused, state kept" "$((rc != 0)) $(sent) $([[ "$(cat "$ST")" == "$keep" ]] && echo kept)" "1 0 kept"
echo END >"$T/ev"; live; is "no read of the candidate: refused" "$((rc != 0)) $(sent)" "1 0"; evidence
live RELAY_RC=3; is "the hub does not take it: refused, not sent, no ledger row" "$((rc != 0)) $(sent) $(wc -l <"$LED") $(kept)" "1 0 0 0"
: >"$T/sent.hub"; live SEND_RC=13; is "on the hub, not in the inbox: recorded, kept to send" "$rc $(wc -l <"$LED") $(kept)" "0 1 1"
out="$(over)"; is "the report leaves it" "$(kept)" 1
live SEND_RC=6; is "the next run sends it, a busy pane counts as sent" "$rc $(sent) $(wc -l <"$LED") $(kept)" "0 1 1 0"
is "under the same msg id, so the hub keeps one" "$(sed 's/.*--record-of \([^ ]*\).*/\1/' "$T/sent.hub" | uniq -c | awk '{print $1}')" 2
live; none "and never twice"

# --- on and off, the lease, two runs at once
rm -f "$ST" "$LED"; cnf false false; d 1 9 1 | rows; live
is "off everywhere: no state" "$(sent) $([[ -e "$ST" ]] && echo state)" "0 "; has "off is said" "off in the cnf"
out="$(over)"; has "the report still judges a workspace that is off" "WORKSPACE t1 (OFF)"
cnf true false; { d 1 9 1; d 1 9 1 ok t2; } | rows; live
{ d 1 9 1; d 1 10 1 ok t2; } | rows; live; none "a workspace that is off"
cnf true true; live; none "turned on: over before, recorded"
{ d 1 9 1; d 1 11 1 ok t2; } | rows; live; is "then its next new issue starts one" "$(sent) $(cut -f1 "$LED")" "1 t2"
cnf yes_please false; live; is "a bad cnf row is refused" "$((rc != 0)) $(sent)" "1 0"; cnf true false
d 1 9 1 | base >/dev/null; d 1 10 1 | rows; keep="$(cat "$ST")"
lease c-002@box-b; live; none "another machine holds the lease"
lease c-002 4000; live; none "a stopped lease loop"; is "and the state is untouched" "$(cat "$ST")" "$keep"
lease c-002; : >"$T/sent"; over DRY_RUN=0 HOLD="$T/go" >"$T/first" & first=$!
wait_event 60 test -s "$T/sent" || fail "the first run never sent"
out="$(over DRY_RUN=0)"; has "a second run at the same time is skipped" "another run holds the lock"
touch "$T/go"; wait "$first" || fail "the first run failed: $(cat "$T/first")"
is "two runs at once send one" "$(sent)" 1

# --- two boxes, the real spool-send.sh, forwarder and relay over one stub spool
# binary, which answers as the real one does: --record-of is stored on the hub
# and delivered to no box; any other send to an agent of its own box is an inbox
# file, "local", and the hub never sees it, --to-box <own box> too.
HUB="$T/hub"; mkdir -p "$HUB" "$T/proc"
cat >"$T/spool-bin" <<'SH'
while [ $# -gt 0 ]; do case "$1" in --to) to="$2" ;; --task) t="$2" ;; --body) b="$2" ;; --record-of) rec="$2" ;; esac; shift; done
if [ -n "${rec:-}" ]; then printf '%s %s\n' "$t" "$(tr '\n' ' ' <<<"$b")" >>"$HUB/rows"; d=recorded
else mkdir -p "$SPOOL_ROOT/$to/inbox"; mktemp "$SPOOL_ROOT/$to/inbox/XXXXXXXX.json" >/dev/null; d=local; fi
echo "{\"delivery\":\"$d\",\"msg_id\":\"${rec:-0e1f2a3b-4c5d-4e6f-8a7b-9c0d1e2f3a4b}\",\"task_id\":\"$t\",\"ts\":\"x\"}"
SH
sed -i "1i #!/usr/bin/env bash\nHUB='$HUB'" "$T/spool-bin"; chmod +x "$T/spool-bin"
side() { printf '/x/spool\0%s\0' "$2" >"$T/proc/$1/cmdline"; }  # pid verb: hub-run = the sidecar lives
box() {  # name pid
  local desk="$T/state/$1/dev/desk/t1/$1/spool"
  mkdir -p "$T/$1/dispatch" "$T/$1/c-002/inbox" "$desk/.hub" "$desk/c-001" "$T/proc/$2"
  cp "$D/lease.conf" "$T/$1/dispatch/"; echo "$2" >"$desk/.hub/hub-run.pid"; side "$2" hub-run
  printf 'SPOOL_DESK_BOX=%s\nSPOOL_FLEET_ENV=dev\nSPOOL_FLEET_TENANT=t1\n' "$1" >"$T/$1/box.env"
  printf 'SPOOL_ROOT=%s\0SPOOL_KEYS_DIR=/k\0SPOOL_BOX_ID=%s\0SPOOL_HUB_URL=http://hub\0SPOOL_TENANT=t1\0' "$desk" "$1" >"$T/proc/$2/environ"
}
sent_on="$(python3 -c 'import uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spool-task:dispatch-00000001"))')"
on_box() {  # name: one live run there, which holds the lease; out, rc
  evidence; grep -q "^$sent_on .*discussion-over-limit $(id 1)" "$HUB/rows" 2>/dev/null && evidence 1 "started on another box"
  echo "c-002@$1 $(date +%s)" >"$T/$1/dispatch/lease"
  out="$(over DRY_RUN=0 SPOOL_ROOT="$T/$1" LEASE_MACHINE="$1" SWEEP_SEND= SPOOL_BIN="$T/spool-bin" SPOOL_TMUX_SOCKET="$T/no.sock" \
    SPOOL_FLEET_RELAY_CMD="bash $PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-fleet-relay.sh" \
    SPOOL_FLEET_STATE_ROOT="$T/state/$1" SPOOL_FLEET_PROC_ROOT="$T/proc" SPOOL_FLEET_BIN="$T/spool-bin")"; rc=$?
}
got() { find "$T/box-$1/c-002/inbox" -name '*.json' | wc -l; }  # tasks in that box's inbox
two() { rm -rf "$T/box-a" "$T/box-b" "$HUB/rows"; box box-a 4242; box box-b 4243; d 1 9 1 | rows; on_box box-a; on_box box-b; d 1 10 1 | rows; }
led() { cat "$T/box-$1/dispatch/discussion-over-limit-dev.started.tsv" 2>/dev/null | wc -l; }
two; on_box box-a; is "two boxes: box A starts it, on the hub and in its own inbox" "$rc $(got a) $(grep -c "^$sent_on " "$HUB/rows")" "0 1 1"
on_box box-a; is "the same box: no second start" "$rc $(got a)" "0 1"
on_box box-b; is "the lease moved: box B starts no second one" "$rc $(got a) $(got b)" "0 1 0"; has "and says why" "SKIP t1 $(id 1): started on another box"
two; side 4242 gone; on_box box-a; is "the hub leg of box A fails: not sent, not recorded" "$((rc != 0)) $(got a) $(led a)" "1 0 0"; has "and is said" "the hub did not take the task"
on_box box-b; is "the lease moved after a failed send: one start in all, by box B" "$rc $(got a) $(got b)" "0 0 1"
two; side 4242 gone; on_box box-a; side 4242 hub-run; on_box box-a
is "the next run of box A sends the failed one" "$rc $(got a) $(led a)" "0 1 1"
on_box box-b; is "and box B then starts none" "$rc $(got b)" "0 0"

# --- the shipped cnf row and the cron row
out="$(yq -o=json '.env.box.discussion_over_limit' "$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" | jq -c '[.limit, (.workspaces | has("t1")), (.excluded | length)]')"
is "the shipped row: limit 9, t1, two excluded" "$out" "[9,true,2]"
grep -qE '^discussion-over-limit \| 2-59/5 \* \* \* \* \| src/bash/scripts/discussion-over-limit-cron.sh ' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" &&
  [[ -x "$PROJ_ROOT/src/bash/scripts/discussion-over-limit-cron.sh" ]] && pass "the cron row and its script" || fail "no cron row or script"
echo; if ((fails)); then echo "$fails FAILED"; exit 1; fi; echo "ALL PASS"
