#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: Free up resources and Close lane in do_spl_paused_seats_free
# (SPL-7064, spec 186 addendum; owner HUM-10, t1 9eef3919 msg 2f513dab:
# "there should be also an explicit - free-up resources , which basiclly
# means that wheterver there is an opened agent it will be prompted to stop
# and save the discussino , but exit immediately and if he is not within a
# reasonable time - killed").
# Hermetic, as spl-paused-seats-free.tst.sh: the hub read, the tmux read, the
# close+retire, ./run and the sender are stubs that log. The hub answers rows
# with topic_free_at / topic_free_by / topic_free_scope and NO
# topic_paused_at, a free-up request made 1 hour ago by HUM-10.
#   c-821 lane, Ask-Topic: F, clean, an issue  -> freed, issue onhold with
#                                                "resources freed by ...",
#                                                NO paused-lanes.tsv row
#   c-822 single-topic standing seat on F      -> scope lanes: skipped;
#                                                scope all: freed
#   c-823 lane, dirty                          -> wip push + ONE FREED note,
#                                                no row; closed after the drain
#   c-824 row with neither a pause nor a free  -> skipped
# Then the gates: /exit-clean's FREED and tmux-close-window's outcome.
# RED CONTROL (1e, 2c): spl_paused_row_free answering "a pause row" writes the
# Resume row and the PAUSED note; scope lanes read as all closes the seat.
# RED CONTROL (2a, R7 W2): drop the [[ -f ]] guard of spl_paused_row_wip_set
# and the FREED guard of its drain call -> 2a (awk on a missing tsv, .tmp).
# RED CONTROL (1c, 2d, R7 W3): the send stub without its msg_id line -> 1c
# "FREED NOT sent" and 2d "2 sends before, 3 after".
# RED CONTROL (2e): the FREED note's default back to 15 -> 2e.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

SP="$T/spool"
LOG="$T/calls.log"
F="bbbbbbbb-0000-4000-8000-000000000002"
AT="$(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ)"
TSV="$SP/dispatch/paused-lanes.tsv"
mkdir -p "$SP" "$T/bin"
: >"$LOG"
echo all >"$T/scope"

brief() {  # ID TEXT: the lane's brief, written a day before the request
  mkdir -p "$SP/$1/lifetime"
  printf '%s\n' "$2" >"$SP/$1/lifetime/brief.md"
  touch -d '-1 day' "$SP/$1/lifetime/brief.md"
}
git init -q --bare -b master "$T/origin.git"
git clone -q "$T/origin.git" "$T/repo" 2>/dev/null
gr() { git -C "$1" -c user.name=t -c user.email=t@example.com "${@:2}"; }
gr "$T/repo" commit -q --allow-empty -m base && gr "$T/repo" push -q origin HEAD:master
wt() { gr "$T/repo" worktree add -q -b "$1-br" "$T/wt/$1" master && gr "$T/wt/$1" push -q origin "$1-br"; }

brief c-821 $'# Lane brief: row a\n\nClass: feature\nAsk-Topic: '"$F"
wt c-821; echo SPL-9201 >"$SP/c-821/lifetime/issue"
brief c-822 "# Seat brief: topic $F - answer it (standing seat, runs here)"
echo SPL-9202 >"$SP/c-822/lifetime/issue"
brief c-823 $'# Lane\n\nAsk-Topic: '"$F"
wt c-823 && echo wip >"$T/wt/c-823/wip.txt"
brief c-824 $'# Lane\n\nAsk-Topic: '"$F"
{
  for id in c-822 c-824; do printf '%s\tclaude\t%%1\t/opt\t20261130T000000Z\n' "$id"; done
  for id in c-821 c-823; do printf '%s\tclaude\t%%1\t%s\t20261130T000000Z\n' "$id" "$T/wt/$id"; done
} >"$SP/registry.tsv"
printf '%s\n' c-821 c-822 c-823 c-824 >"$T/lanes"
cp "$T/lanes" "$T/windows"

cat >"$T/bin/hub" <<EOF_HUB
#!/usr/bin/env bash
echo "hub \$*" >>"$LOG"
for a in "\$@"; do [ "\$a" = --topic ] && { jq -nc '{fleet: "main", lanes: []}'; exit 0; }; done
jq -R -s -c --arg t "$F" --arg at "$AT" --arg sc "\$(cat "$T/scope")" '{fleet: "main", lanes: [split("\n")[] | select(length > 0)
  | {agent_id: ., agent_box: "box-a", topic: \$t, state: "live", branch: "", issue_key: ""}
  | if .agent_id == "c-824" then . else . + {topic_free_at: \$at, topic_free_by: "HUM-10", topic_free_scope: \$sc} end]}' "$T/lanes"
EOF_HUB
cat >"$T/bin/panes" <<EOF_PANES
#!/usr/bin/env bash
sed 's/^/0 /' "$T/windows"
EOF_PANES
cat >"$T/bin/close" <<EOF_CLOSE
#!/usr/bin/env bash
echo "close \$*" >>"$LOG"
grep -vx "\$2" "$T/windows" >"$T/w.tmp"; mv "$T/w.tmp" "$T/windows"
grep -vx "\$2" "$T/lanes" >"$T/l.tmp"; mv "$T/l.tmp" "$T/lanes"
awk -F'\t' -v i="\$2" '\$1 != i' "$SP/registry.tsv" >"$T/r.tmp"; mv "$T/r.tmp" "$SP/registry.tsv"
EOF_CLOSE
cat >"$T/bin/desks" <<'EOF_DESKS'
#!/usr/bin/env bash
:
EOF_DESKS
cat >"$T/bin/busy" <<'EOF_BUSY'
#!/usr/bin/env bash
:
EOF_BUSY
cat >"$T/bin/run" <<EOF_RUN
#!/usr/bin/env bash
case "\$2" in
  do_spl_lane_issue) echo "run lane_issue \$AGENT_ID \$LANE_ISSUE_OP \$LANE_ISSUE_STATUS \$LANE_ISSUE_REASON" >>"$LOG" ;;
  do_spl_lane_wip_push) echo "run wip_push \$ID" >>"$LOG" ;;
  *) echo "run ?? \$*" >>"$LOG" ;;
esac
EOF_RUN
cat >"$T/bin/send" <<EOF_SEND
#!/usr/bin/env bash
a=(); while [ \$# -gt 0 ]; do case "\$1" in --body) printf '%s\\n' "\$2" >>"$T/bodies"; shift 2 ;; *) a+=("\$1"); shift ;; esac; done
echo "send \${a[*]}" >>"$LOG"
echo '{"delivery":"local","msg_id":"11111111-2222-4333-8444-555555555555","task_id":"dispatch-bbbbbbbb","ts":"2026-12-01T10:00:00Z"}'
EOF_SEND
chmod +x "$T/bin/"*

run() {
  SNIPPET="${SNIPPET:-do_spl_paused_seats_free}" in_orc SPOOL_ROOT="$SP" LANE_FLEET=main LANE_BOX=box-a LANE_TENANT=t1 \
    LANE_HUB_CMD="$T/bin/hub" LANE_PANES_CMD="$T/bin/panes" ARCHIVED_SEATS_DESKS_CMD="$T/bin/desks" \
    PAUSED_SEATS_CLOSE_CMD="$T/bin/close" PAUSED_SEATS_RUN="$T/bin/run" PAUSED_SEATS_SEND="$T/bin/send" \
    PAUSED_SEATS_BUSY_CMD="$T/bin/busy" PAUSED_SEATS_FROM=c-001 PAUSED_SEATS_STATE_DIR="$T/state" "$@" 2>&1
}
n() { grep -c -- "$1" "$LOG"; }
closed() { n "^close --agent $1 --retire$"; }

# 1. scope lanes (Close lane), before the drain limit
echo lanes >"$T/scope"
out="$(run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=120)"; rc=$?
[[ $rc -eq 0 ]] && pass "1 rc 0" || fail "1 rc $rc: $out"
[[ "$(closed c-821)" == 1 ]] && grep -q "^run lane_issue c-821 end onhold resources freed by HUM-10 at $AT$" "$LOG" &&
  pass "1a a clean lane: issue onhold 'resources freed by', window closed, id retired" || fail "1a c-821: $(grep c-821 "$LOG") // $out"
[[ "$(closed c-822)" == 0 ]] && grep -q '^INFO c-822: a standing seat: Close lane frees the task lanes only' <<<"$out" &&
  pass "1b Close lane skips the topic's standing seat" || fail "1b c-822: $(grep c-822 <<<"$out") // $(grep c-822 "$LOG")"
[[ "$(closed c-823)" == 0 && "$(n '^run wip_push c-823$')" == 1 && "$(n '^send --from c-001 --to c-823 --kind note --task dispatch-bbbbbbbb$')" == 1 ]] &&
  grep -q "^FREED: HUM-10 freed the resources of discussion $F at $AT (lanes)\. .*LANE_ISSUE_REASON='resources freed by HUM-10 at $AT'.*/exit-clean.*Still running 120 min after the request.*Nothing resumes you" "$T/bodies" &&
  grep -q "^DRAIN c-823 (topic $F, freed up $AT): .*; FREED sent (msg_id 11111111)" <<<"$out" && ! grep -q 'FREED NOT sent' <<<"$out" &&
  pass "1c a dirty lane: wip snapshot + ONE FREED note, not closed yet" || fail "1c c-823: $(grep c-823 "$LOG") // $(cat "$T/bodies" 2>&1)"
[[ "$(closed c-824)" == 0 ]] && grep -q '^INFO c-824: the row carries neither a pause nor a free-up request' <<<"$out" &&
  pass "1d a row with no pause and no free-up: skipped" || fail "1d c-824: $(grep c-824 <<<"$out")"
[[ ! -s "$TSV" ]] && ! grep -qE '^run (\?\?|ask_put|enqueue)' "$LOG" && pass "1f no paused-lanes.tsv row: nothing resumes a free-up" ||
  fail "1f tsv: $(cat "$TSV" 2>&1) // $(grep '^run' "$LOG")"
# RED CONTROL: the free-up read as a pause row writes the Resume row and a PAUSED note
mkdir -p "$T/red" && cp "$SP/registry.tsv" "$T/red/registry.tsv"
out="$(SNIPPET='spl_paused_row_free() { :; }; spl_paused_seat_drain "$SPOOL_ROOT" "$(jq -nc --arg at "'"$AT"'" --arg t "'"$F"'" "{agent_id: \"c-823\", topic: \$t, branch: \"c-823-br\", topic_free_at: \$at, topic_free_by: \"HUM-10\"}")" 0 dirty' \
  run PAUSED_DRAIN_MAX_MIN=120 PAUSED_SEATS_STATE_DIR="$T/red/state")"
grep -qP "\tc-823\t" "$TSV" && grep -q '^PAUSED: ' "$T/bodies" &&
  pass "1e RED CONTROL: without spl_paused_row_free the free-up writes a Resume row and a PAUSED note" || fail "1e: $out // $(cat "$TSV" 2>&1)"
rm -f "$TSV"

# 2. past the drain limit: the dirty lane is snapshotted again and closed,
# with no second FREED note (1c recorded it sent) and no paused-lanes.tsv
# touched (R7 W2, W3 of SPL-7064); then scope all frees the standing seat too
sends="$(n '^send --from c-001 --to c-823 ')"
out="$(run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=15)"
[[ "$(closed c-823)" == 1 && "$(n '^run wip_push c-823$')" -ge 2 && ! -e "$TSV" && ! -e "$TSV.tmp" ]] && ! grep -q 'cannot open' <<<"$out" &&
  pass "2a a dirty lane still there after the drain: last snapshot, closed, no row, no .tmp" || fail "2a c-823: $(grep c-823 "$LOG") // $(ls "$SP/dispatch" 2>&1) // $out"
[[ "$(n '^send --from c-001 --to c-823 ')" == "$sends" ]] &&
  pass "2d the drain sends no second FREED note" || fail "2d: $sends sends before, $(n '^send --from c-001 --to c-823 ') after"
# RED CONTROL: scope lanes read as no scope closes the standing seat
out="$(SNIPPET='spl_paused_row_free() { echo all; }; spl_paused_seat_verdict "$SPOOL_ROOT" "$(jq -nc --arg at "'"$AT"'" --arg t "'"$F"'" "{agent_id: \"c-822\", topic: \$t, topic_free_at: \$at, topic_free_scope: \"lanes\"}")" "[\"c-822\"]"' run)"
[[ "$out" == free ]] && pass "2c RED CONTROL: without the lanes scope the standing seat would be freed" || fail "2c: $out"
echo all >"$T/scope"
out="$(run DRY_RUN=0 PAUSED_DRAIN_MAX_MIN=15)"
[[ "$(closed c-822)" == 1 && "$(n '^run lane_issue c-822 end onhold resources freed by HUM-10')" == 1 ]] &&
  pass "2b Free up resources (scope all) frees the single-topic standing seat" || fail "2b c-822: $(grep c-822 "$LOG") // $out"
# the FREED note names the stop spl_paused_stop_min makes for a free-up row
# (no pause_stop_after_min): PAUSED_DRAIN_MAX_MIN, else 17 (holder c-002@sat
# msg 08815591; it said 15)
out="$(SNIPPET='spl_paused_note c-825 "'"$F"'" "'"$AT"'" HUM-10 all' run PAUSED_DRAIN_MAX_MIN=)"
grep -q '^FREED: .*Still running 17 min after the request' <<<"$(tail -n 1 "$T/bodies")" &&
  pass "2e the FREED note's stop defaults to 17 min, as spl_paused_stop_min" || fail "2e: $out // $(tail -n 1 "$T/bodies")"

# 3. the exit gates: a FREED note passes /exit-clean as PAUSED does, and the
# close records "paused", never fail:F3
S="$PROJ_ROOT/src/bash/features/spawn-agents/scripts"
grep -q '"$body" == PAUSED\* || "$body" == FREED\*' "$S/kill-your-self-report.sh" &&
  pass "3a kill-your-self-report.sh counts a FREED note as a way out" || fail "3a"
mkdir -p "$SP/c-830/lifetime" && printf 'onhold\tresources freed by HUM-10 at %s\tx\n' "$AT" >"$SP/c-830/lifetime/issue-end"
out="$(SPOOL_ROOT="$SP" AGENT_ID=c-830 bash -c 'eval "$(sed -n "/^tcw_f3_outcome() {/,/^}/p" "$1")"; tcw_f3_outcome' _ "$S/tmux-close-window.sh" 2>&1)"
[[ "$out" == "paused resources freed by HUM-10 at $AT" ]] && pass "3b tmux-close-window: a freed lane exits 'paused', not fail:F3" || fail "3b: $out"

[[ $fails -eq 0 ]] && echo "spl-paused-seats-free-up: all passed" || { echo "spl-paused-seats-free-up: $fails failure(s)"; exit 1; }
