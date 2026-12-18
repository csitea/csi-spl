#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8367 step 5 (spec 206 F12; c-576 msgs da552566, 5fab0d21):
#          the lease holder's placer hands a review to a standing seat of ANY
#          box. A sandbox: its own SPOOL_ROOT per box, a stub lane map (the
#          hub's live lanes), a stub sender that delivers each message as a
#          spool JSON into the recipient's inbox (the stubbed spool). The hub
#          calls of a placement are stubs. No network, no hub, no live spool.
#   1. a holder on boxa, its conf empty, hands the review to the standing
#      seat c-901@boxb that only the hub lane map lists; the hand-off carries
#      the brief inline with its bytes and sha256 and asks for an ACK
#   2. the lease moves to boxc (another spool, empty conf, no rows): the
#      same lane map still gives it c-901@boxb
#   3. the seat's `brief` saves the inline brief byte-equal; a cut copy is
#      refused (rc 1, no file) and the holder gets one REFUSED note
#   4. no ACK and no verdict after the hand-off minutes: the sweep re-queues
#      the round as a fresh seat of the seat's vendor and marks it lost; the
#      seat is not picked again (a free seat of another box is) until it
#      speaks; the dropped round's own row launches fresh (rc 1)
#   5. an ACK keeps the round; a verdict line in the holder's spool sets
#      busy -> verdict and frees the seat
#   REVIEW_STANDING_FUNC points the test at another copy of the library: the
#   red controls run it against the box-local code before step 5.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID REVIEW_STANDING REVIEW_PAIR
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
FUNC="${REVIEW_STANDING_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-standing.func.sh}"
RUN="$PROJ_ROOT/src/bash/run"
export PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/nocnf" REVIEW_STANDING_CNF="$T/none.yaml" REVIEW_STANDING_REPO="$T/norepo"
export SPAWN_QUEUE_SEND="$T/send.sh" SEND_LOG="$T/sends.log" REVIEW_STANDING=on REVIEW_PAIR=off
export REVIEW_STANDING_LANES_CMD="cat $T/lanes.json" REVIEW_PAIR_ENQUEUE_CMD="$T/enq.sh" ENQ_LOG="$T/enq.log"
do_log() { echo "$*" >&2; }
# shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
# shellcheck source=../run/spl-spawn-place.func.sh
source "$RUN/spl-spawn-place.func.sh"
# shellcheck source=../run/spl-review-standing.func.sh
source "$FUNC"
spl_spawn_placed_close() { echo "CLOSE $1 $2 $3" >>"$T/hub.log"; }
spl_review_notify_placed() { :; }
# The stubbed spool: each send lands as one v:1 JSON in the recipient's
# inbox under BOXES/<box> (its box's root), and is logged.
cat >"$T/send.sh" <<'STUB'
#!/usr/bin/env bash
while (( $# )); do case "$1" in --from) f="$2";; --to) to="$2";; --kind) k="$2";; --task) t="$2";; --body) b="$2";; esac; shift 2; done
echo "SEND --from $f --to $to --kind $k --task $t" >>"$SEND_LOG"
box="${to#*@}"; [[ "$to" == *@* ]] || box="$FROM_BOX"
d="$BOXES/$box/${to%@*}/inbox"; mkdir -p "$d"
jq -n --arg f "$f@$FROM_BOX" --arg to "$to" --arg k "$k" --arg t "$t" --arg b "$b" --arg ts "$(date -u +%FT%TZ)" \
  '{v: 1, msg_id: (now | tostring), from: $f, to: $to, kind: $k, task_id: $t, body: $b, ts: $ts}' >"$d/$RANDOM$RANDOM.json"
STUB
printf '#!/bin/sh\necho "ENQ $ASK_ID $SPAWN_CLASS $SPAWN_PLACE $ASK_BY" >>"$ENQ_LOG"\n' >"$T/enq.sh"
chmod +x "$T/send.sh" "$T/enq.sh"
export BOXES="$T/boxes"
ROW='{"ask_id":"11111111-2222-5333-a444-555555555555","class":"feature","topic":"dispatch-feb11733"}'
TOPIC=feb11733-ec39-490e-a4eb-5ad415c24658
lanes() {  # <id>@<box>... : their standing lanes, live
  local s out="" sep=""
  for s in "$@"; do
    out+="$sep{\"agent_id\":\"${s%@*}\",\"agent_box\":\"${s#*@}\",\"branch\":\"${s%@*}-hand-${s#*@}-review-standing\",\"state\":\"live\"}"; sep=,
  done
  printf '{"hub":"ok","lanes":[%s,{"agent_id":"c-777","agent_box":"boxb","branch":"c-777-some-lane","state":"live"}]}\n' "$out" >"$T/lanes.json"
}
at() {  # BOX: this shell is the placer of BOX
  export ASKS_BOX="$1" FROM_BOX="$1" SPOOL_ROOT="$BOXES/$1"
  mkdir -p "$SPOOL_ROOT/dispatch/briefs" "$SPOOL_ROOT/c-002/inbox"
  unset REVIEW_STANDING_HUB_SEATS
}
brief() {  # SLUG AUTHOR: an R7 brief on this box
  printf '# R7 review of %s\n\nAuthor: %s@boxa\nTopic: %s\n\nhead %s\n' "$1" "$2" "$TOPIC" "$(printf 'ab%.0s' {1..20})" >"$SPOOL_ROOT/dispatch/briefs/$1.md"
  echo "$SPOOL_ROOT/dispatch/briefs/$1.md"
}
take() { spl_review_standing_take c-002@"$ASKS_BOX" "$ROW" claude "$1" "$2"; }
inbox_of() { ls "$BOXES/$1/${2}/inbox/"*.json 2>/dev/null; }

# --- 1. a seat of another box, from the hub lane map -------------------------
rm -rf "$BOXES"; : >"$SEND_LOG"; : >"$ENQ_LOG"; lanes c-901@boxb; at boxa
f="$(brief c003-x-reviewer a-300)"
take c003-x-reviewer "$f"; rc=$?
m="$(inbox_of boxb c-901 | sed -n 1p)"
if (( rc == 0 )) && [[ -n "$m" ]] && jq -e '.task_id == "review-c003-x-reviewer"' "$m" >/dev/null &&
   b="$(jq -r .body "$m")" && grep -q "^----- brief bytes=$(wc -c <"$f" | tr -d ' ') sha256=$(sha256sum "$f" | cut -c1-64) -----$" <<<"$b" &&
   grep -q 'ACK REVIEW c003-x-reviewer' <<<"$b"; then
  pass "1 holder on boxa, empty conf: the review goes to c-901@boxb (hub lane map), brief inline with bytes + sha256, ACK asked"
else fail "1 cross-box hand: rc=$rc sends=$(cat "$SEND_LOG")"; fi

# --- 2. the lease moves to boxc ------------------------------------------------
at boxc
f2="$(brief c003-y-reviewer a-301)"
take c003-y-reviewer "$f2"; rc=$?
if (( rc == 0 )) && grep -q '^SEND --from c-002 --to c-901@boxb --kind task --task review-c003-y-reviewer' "$SEND_LOG" && [[ ! -e "$SPOOL_ROOT/dispatch/review-standing.conf" ]]; then
  pass "2 a holder on boxc (no conf, no rows) still hands to c-901@boxb"
else fail "2 lease move: rc=$rc sends=$(cat "$SEND_LOG")"; fi

# --- 3. the seat saves the brief; a cut one is refused ---------------------------
at boxb
out="$(AGENT_ID=c-901 REVIEW_STANDING_CMD=brief REVIEW_STANDING_SLUG=c003-x-reviewer do_spl_review_standing 2>&1)"; rc=$?
(( rc == 0 )) && cmp -s "$f" "$SPOOL_ROOT/dispatch/briefs/c003-x-reviewer.md" &&
  pass "3 the seat's brief command writes the inline brief byte-equal" || fail "3 brief save: rc=$rc $out"
jq '.body |= sub("\nAuthor: "; "\nAu")' "$m" >"$m.cut" && mv "$m.cut" "$(dirname "$m")/zz-cut.json"
jq '.task_id = "review-c003-z-reviewer"' "$(dirname "$m")/zz-cut.json" >"$(dirname "$m")/zz-cut2.json" && rm -f "$(dirname "$m")/zz-cut.json"
: >"$SEND_LOG"
out="$(AGENT_ID=c-901 REVIEW_STANDING_CMD=brief REVIEW_STANDING_SLUG=c003-z-reviewer do_spl_review_standing 2>&1)"; rc=$?
r="$(inbox_of boxa c-002 | xargs -r jq -r 'select(.task_id == "review-c003-z-reviewer") | .body')"
(( rc == 1 )) && [[ ! -e "$SPOOL_ROOT/dispatch/briefs/c003-z-reviewer.md" ]] && grep -q '^REFUSED REVIEW c003-z-reviewer: the inline brief arrived cut' <<<"$r" &&
  grep -q 'arrived cut' <<<"$out" &&
  pass "3 a cut inline brief: refused (rc 1), nothing written, the holder told" || fail "3 cut brief: rc=$rc out=$out holder=$r"

# --- 4. no ACK, no verdict: re-queued, the seat lost -----------------------------
at boxa
tsv="$SPOOL_ROOT/dispatch/review-standing.tsv"
old=$(( $(date +%s) - 21 * 60 ))
awk -F'\t' -v OFS='\t' -v t="$old" '{ $1 = t } 1' "$tsv" >"$tsv.x" && mv "$tsv.x" "$tsv"
rm -f "$SPOOL_ROOT"/c-002/inbox/*.json
lanes c-901@boxb c-905@boxd; at boxa
f3="$(brief c003-w-reviewer a-302)"
take c003-w-reviewer "$f3"; rc=$?
if (( rc == 0 )) && grep -q '^ENQ .* feature claude:c003-x-reviewer c-002@boxa$' "$ENQ_LOG" && awk -F'\t' '$5 == "c003-x-reviewer" && $7 == "lost" { f = 1 } END { exit !f }' "$tsv" &&
   grep -q '^SEND --from c-002 --to c-905@boxd --kind task --task review-c003-w-reviewer' "$SEND_LOG"; then
  pass "4 no ACK in 20 min: re-queued as a fresh claude seat, row lost, the next review goes to c-905@boxd, not c-901"
else fail "4 timeout: rc=$rc enq=$(cat "$ENQ_LOG") sends=$(cat "$SEND_LOG") tsv=$(cat "$tsv")"; fi
take c003-x-reviewer "$f"; rc=$?
(( rc == 1 )) && pass "4 the dropped round's own row launches fresh (rc 1)" || fail "4 requeued row: rc=$rc"
out="$(REVIEW_STANDING_CMD=list do_spl_review_standing 2>/dev/null)"; grep -q '^c-901@boxb claude lost$' <<<"$out" &&
  pass "4 list shows c-901@boxb lost" || fail "4 list: $out"

# --- 5. ACK keeps the round; a verdict frees the seat -----------------------------
FROM_BOX=boxb bash "$T/send.sh" --from c-901 --to c-002@boxa --kind note --task misc --body "back"
lanes c-901@boxb; at boxa
out="$(REVIEW_STANDING_CMD=list do_spl_review_standing 2>/dev/null)"; grep -q '^c-901@boxb claude free$' <<<"$out" &&
  pass "5 a message from c-901 after the mark: free again" || fail "5 unlost: $out"
: >"$ENQ_LOG"
f4="$(brief c003-v-reviewer a-303)"; take c003-v-reviewer "$f4" >/dev/null 2>&1
awk -F'\t' -v OFS='\t' -v t="$old" '$5 == "c003-v-reviewer" { $1 = t } 1' "$tsv" >"$tsv.x" && mv "$tsv.x" "$tsv"
# the hand-off is "old": the ACK must be at or after it
FROM_BOX=boxb bash "$T/send.sh" --from c-901 --to c-002@boxa --kind note --task review-c003-v-reviewer --body "ACK REVIEW c003-v-reviewer"
REVIEW_STANDING_HOLDER=c-002@boxa spl_review_standing_sweep c-002@boxa 2>/dev/null
[[ ! -s "$ENQ_LOG" ]] && awk -F'\t' '$5 == "c003-v-reviewer" && $7 == "busy" { f = 1 } END { exit !f }' "$tsv" &&
  pass "5 an ACK keeps the round busy past the minutes, nothing re-queued" || fail "5 ack: enq=$(cat "$ENQ_LOG") tsv=$(cat "$tsv")"
sha="$(awk -F'\t' '$5 == "c003-v-reviewer" { print $4 }' "$tsv")"
FROM_BOX=boxb bash "$T/send.sh" --from c-901 --to c-002@boxa --kind result --task review-c003-v-reviewer --body "review: c-901@boxb claude PASS ${sha}abcdef ran: x"
REVIEW_STANDING_HOLDER=c-002@boxa spl_review_standing_sweep c-002@boxa 2>/dev/null
awk -F'\t' '$5 == "c003-v-reviewer" && $7 == "verdict" { f = 1 } END { exit !f }' "$tsv" && ! spl_review_standing_busy c-901@boxb &&
  pass "5 the seat's verdict line in the holder's spool: busy -> verdict, the seat free" || fail "5 verdict: tsv=$(cat "$tsv")"

(( fails == 0 )) || { echo "FAILED: $fails"; exit 1; }
echo "OK: all passed"
