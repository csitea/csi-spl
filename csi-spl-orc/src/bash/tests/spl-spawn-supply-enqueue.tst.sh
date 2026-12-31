#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the placer's refactor supply queues its own rows (SPL-8808; owner
#          HUM-10, t1 b3bde931, msg 84a07eb8). When the refactor 24 h share
#          is under its floor, no unheld refactor row is queued and the
#          refactor work window does not hold, spl_spawn_place_supply queues
#          up to SPAWN_SUPPLY_ENQUEUE_MAX (2) rows from the todo refactor
#          issues through do_spl_spawn_enqueue, instead of only a note.
#   The share: 10 live lanes with a class; the 24 h floors are 20%. The hub
#   is mocked: the issue list (SPAWN_SUPPLY_ISSUES_CMD), the asks
#   (spl_asks_hub), the topic (spl_spawn_fill_topic), the lane mix
#   (SPAWN_FILL_MIX_CMD) and do_spl_spawn_enqueue are stubs that log.
#   1. under floor + 2 eligible issues (+ a bug-labelled one, one with no
#      spec, one with no epic): 2 enqueues, class refactor, no note; each
#      brief carries Issue, Epic, Spec, Class: refactor, Kind, Topic
#      (RED on origin/master: 0 enqueues, 1 note)
#   2. under floor + 0 issues: today's note, naming that the backlog has no
#      refactor issue; 0 enqueues
#   3. an issue named by a queued row's brief or an ask summary: not queued
#      again; only the free one is
#   4. refactor at its floor (20%): nothing (no enqueue, no note)
#   5. the refactor work window holds: nothing
#   6. the cap: 5 eligible -> 2; SPAWN_SUPPLY_ENQUEUE_MAX=3 -> 3; =0 -> the
#      note only, naming that it is off
#   7. order: priority 1 before 3 before none, then the oldest
#   8. bug under its floor: the bug note only, as before; no enqueue
#   9. the stamp: after a successful enqueue the placer touches
#      .share.refactor.last; a second call inside SPAWN_SHARE_SUPPLY_MIN (stamp
#      kept, no queued row) writes no ENQ line; the stamp aged past the gap ->
#      2 enqueues again (R7 g-748 W1; red with the touch after
#      spl_spawn_supply_enqueue deleted)
#  10. the text comes from `issue get` (SPL-9355, spec 135 14.5): the list
#      carries none. A spec only in attr_anchor is found; an issue without one
#      does not use up the cap; a secret word only in attr_context asks the
#      mix sensitive; a failed get queues nothing
# Red control: SPAWN_PLACE_FUNC=<origin/master's spl-spawn-place.func.sh>.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
PLACE_FUNC="${SPAWN_PLACE_FUNC:-$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
mkdir -p "$T/asks" "$T/spool" "$T/briefs"

# share REFACTOR_PCT [BUG_PCT]: 10 known lanes; the 24 h floors are 20%.
share() {
  jq -n -c --argjson r "$1" --argjson b "${2:-30}" '{known: 10, unknown: 0, lanes: [], bypasses: [],
    h24: {by: {refactor: {lo: 20, hi: 30}, bug: {lo: 20, hi: 30}}},
    by: {refactor: {n: ($r / 10), pct: $r, lo: 10, hi: 20}, bug: {n: ($b / 10), pct: $b, lo: 15, hi: 20},
         feature: {n: (10 - $r / 10 - $b / 10), pct: (100 - $r - $b), lo: 60, hi: 100}}}' >"$T/share.json"
}
# rows JSON: the queue rows.
rows() { printf '%s' "${1:-[]}" >"$T/rows.json"; }
# iss KEY PRIO CREATED [LABELS] [EPIC] [SPEC]: one issue line for issues().
iss() {
  jq -n -c --arg k "$1" --argjson p "$2" --arg c "$3" --argjson l "${4:-[\"refactor\"]}" --arg e "${5-SPL-7966}" --arg s "${6-csi-spl-doc/specs/071-box-runtime}" \
    '{key: $k, kind: "issue", status: "todo", priority: $p, created_at: $c, labels: $l, epic: (if $e == "" then null else $e end),
      assignee: "a-083", title: "title of \($k)", discussions: [],
      description: (if $s == "" then "no spec named" else "Restart card\n- spec: \($s)\n- next: do it" end)}'
}
# issues LINE...: the issue list document.
# The hub's list carries no text, its get does (case 10).
issues() { printf '%s\n' "$@" | jq -s -c '{result: {issues: .}}' >"$T/full.json"
  jq -c '.result.issues |= map(del(.description, .attr_context, .attr_anchor))' "$T/full.json" >"$T/issues.json"; }
# The get stub: the issue as $T/full.json has it (issues() writes it); GET_FAIL=1 refuses.
cat >"$T/get" <<'STUB'
#!/usr/bin/env bash
[[ -z "${GET_FAIL:-}" ]] || exit 1
jq -ec --arg k "$1" '.result.issues[] | select(.key == $k)' "$GET_JSON"
STUB
printf '#!/usr/bin/env bash\necho "$LANE_MIX_SENSITIVE" >>"%s/mix.log"\necho pick=claude\n' "$T" >"$T/mix"
chmod +x "$T/get" "$T/mix"
asks() { printf '%s' "${1:-[]}" | jq -c '{asks: .}' >"$T/asks.json"; }
# tick NOW [ENV...]: one supply check; notes -> send.log, enqueues ->
# enq.log, ask puts -> put.log, log lines -> out. KEEP_STAMP=1 keeps the
# .share.* stamps of the call before (case 9).
tick() {
  local now="$1"; shift
  : >"$T/send.log"; : >"$T/enq.log"; : >"$T/put.log"; : >"$T/mix.log"; rm -f "$T/briefs"/supply-*
  [[ -n "${KEEP_STAMP:-}" ]] || rm -f "$T/asks"/.share.*
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@sat \
    WORK_WINDOW_FORCE="${WW:-open}" RHYTHM_NOW="$now" SHARE="$T/share.json" SEND_LOG="$T/send.log" PLACE_FUNC="$PLACE_FUNC" \
    SPAWN_SUPPLY_ISSUES_CMD="cat $T/issues.json" SPAWN_FILL_MIX_CMD="$T/mix" SPAWN_FILL_GET_CMD="$T/get" GET_JSON="$T/full.json" SPAWN_PLACE_BRIEF_DIR="$T/briefs" \
    ASKS_JSON="$T/asks.json" ENQ_LOG="$T/enq.log" PUT_LOG="$T/put.log" LANE_FLEET=f1 ASKS_BOX=sat "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    spl_spawn_group_feed() { :; }
    source "$PLACE_FUNC"
    source "$1/src/bash/run/spl-spawn-supply-enqueue.func.sh"
    SPOOL_PARTICIPANT_RX="[a-z]-[0-9]{3}"
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_q_send() { printf "%s %s %s %s %s\n" "$@" >>"$SEND_LOG"; }
    spl_asks_holder() { printf c-001@sat; }
    spl_spawn_fill_topic() { printf 0b5c1a2e-0000-4000-8000-00000000000%s "${#1}" | cut -c1-36; }
    spl_asks_hub() {
      case "$1" in list) cat "$ASKS_JSON" ;; put) printf "%s\n" "$*" >>"$PUT_LOG" ;; esac
    }
    do_spl_spawn_enqueue() { printf "ENQ %s %s %s %s %s\n" "$ASK_ID" "$SPAWN_CLASS" "$SPAWN_PLACE" "$SPAWN_KIND" "$ASK_DISCUSSION" >>"$ENQ_LOG"; }
    spl_spawn_place_supply c-001@sat "$(cat "$2")"' _ "$PROJ_ROOT" "$T/rows.json" >"$T/out" 2>&1
}
nsend() { wc -l <"$T/send.log" | tr -d ' '; }
nenq() { wc -l <"$T/enq.log" | tr -d ' '; }
enqd() { grep -oE 'claude:supply-spl-[0-9]+' "$T/enq.log" | sed 's/claude:supply-//' | paste -sd' '; }
seen() { echo "enq: $(cat "$T/enq.log") | sends: $(cat "$T/send.log") | log: $(head -c 600 "$T/out")"; }
NOON=2026-01-15T12:00Z

# 1. under floor + 2 eligible ---------------------------------------------------------
share 10; rows; asks
issues "$(iss SPL-1 3 2026-12-01T00:00:00Z)" "$(iss SPL-2 3 2026-12-02T00:00:00Z)" \
  "$(iss SPL-3 1 2026-11-01T00:00:00Z '["bug"]')" "$(iss SPL-4 1 2026-11-01T00:00:00Z '["refactor"]' SPL-7966 '')" \
  "$(iss SPL-5 1 2026-11-01T00:00:00Z '["refactor"]' '')"
tick "$NOON"
if [[ "$(nenq)" == 2 && "$(nsend)" == 0 && "$(enqd)" == "spl-1 spl-2" ]] && [[ "$(grep -c ' refactor claude:supply-spl-[12] complex_coding ' "$T/enq.log")" == 2 ]] &&
   [[ "$(wc -l <"$T/put.log" | tr -d ' ')" == 2 ]] && grep -q "queued 2 refactor row(s) (SPL-1 SPL-2): no note" "$T/out"; then
  pass "1 under floor + 2 eligible issues: 2 enqueues of class refactor, no note"
else fail "1 two eligible: $(seen)"; fi
b="$T/briefs/supply-spl-1.md"
if [[ -s "$b" ]] && grep -qx 'Issue: SPL-1' "$b" && grep -qx 'Epic: SPL-7966' "$b" && grep -qx 'Spec: csi-spl-doc/specs/071-box-runtime' "$b" &&
   grep -qx 'Class: refactor' "$b" && grep -qx 'Kind: complex_coding' "$b" && grep -qE '^Topic: [0-9a-f]{8}-' "$b"; then
  pass "1 the brief carries Issue, Epic, Spec, Class: refactor, Kind and Topic"
else fail "1 brief: $(sed -n 1,12p "$b" 2>/dev/null)"; fi
if (cd "$PROJ_ROOT" && BRIEF_FILE="$b" BRIEF_HEADER_CNF="$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml" bash -c '
     do_log() { printf "%s\n" "$*"; }; source src/bash/run/spl-brief-header-check.func.sh; do_spl_brief_header_check') >"$T/hc" 2>&1; then
  pass "1 the brief passes do_spl_brief_header_check"
else fail "1 header check: $(sed -n 1,3p "$T/hc")"; fi

# 2. under floor + 0 issues -------------------------------------------------------------
issues
tick "$NOON"
if [[ "$(nenq)" == 0 && "$(nsend)" == 1 ]] && grep -q 'note spawn-share \*\*SPAWN SHARE: refactor share 10% < 20%' "$T/send.log" &&
   grep -q 'The refactor supply queued nothing: the backlog has no refactor issue to queue' "$T/send.log"; then
  pass "2 under floor + 0 issues: today's note, naming that the backlog has no refactor issue"
else fail "2 no issues: $(seen)"; fi

# 3. named by a queued row or an ask: not twice -------------------------------------------
printf '# x\nIssue: SPL-1\nClass: feature\n' >"$T/briefs/c001-feat-x.md"
rows '[{"ask_id": "f0", "state": "queued", "class": "feature", "position": 1, "placement": "claude:feat-x"}]'
asks '[{"ask_id": "a1", "summary": "SPAWN SUPPLY SPL-2 (refactor): title of SPL-2"}]'
issues "$(iss SPL-1 3 2026-12-01T00:00:00Z)" "$(iss SPL-2 3 2026-12-02T00:00:00Z)" "$(iss SPL-6 3 2026-12-03T00:00:00Z)"
tick "$NOON"
[[ "$(nenq)" == 1 && "$(enqd)" == "spl-6" && "$(nsend)" == 0 ]] &&
  pass "3 SPL-1 named by a queued row's brief, SPL-2 by an ask: only SPL-6 queued" || fail "3 named: $(seen)"
rm -f "$T/briefs/c001-feat-x.md"; rows; asks

# 4. at floor -----------------------------------------------------------------------------
share 20; tick "$NOON"
[[ "$(nenq)" == 0 && "$(nsend)" == 0 ]] && pass "4 refactor at its floor (20%): nothing" || fail "4 at floor: $(seen)"

# 5. the work window holds ------------------------------------------------------------------
share 10; WW=held tick "$NOON"
[[ "$(nenq)" == 0 && "$(nsend)" == 0 ]] && pass "5 the refactor work window holds: nothing" || fail "5 held: $(seen)"

# 6. the cap -----------------------------------------------------------------------------------
issues "$(iss SPL-11 3 2026-12-01T00:00:00Z)" "$(iss SPL-12 3 2026-12-02T00:00:00Z)" "$(iss SPL-13 3 2026-12-03T00:00:00Z)" \
  "$(iss SPL-14 3 2026-12-04T00:00:00Z)" "$(iss SPL-15 3 2026-12-05T00:00:00Z)"
tick "$NOON"
[[ "$(nenq)" == 2 ]] && pass "6 5 eligible, the default cap: 2 queued" || fail "6 cap 2: $(seen)"
tick "$NOON" SPAWN_SUPPLY_ENQUEUE_MAX=3
[[ "$(nenq)" == 3 ]] && pass "6 SPAWN_SUPPLY_ENQUEUE_MAX=3: 3 queued" || fail "6 cap 3: $(seen)"
tick "$NOON" SPAWN_SUPPLY_ENQUEUE_MAX=0
[[ "$(nenq)" == 0 && "$(nsend)" == 1 ]] && grep -q 'queued nothing: the supply enqueue is off' "$T/send.log" &&
  pass "6 SPAWN_SUPPLY_ENQUEUE_MAX=0: the note only, naming that it is off" || fail "6 cap 0: $(seen)"

# 7. order ---------------------------------------------------------------------------------------
issues "$(iss SPL-21 0 2026-10-01T00:00:00Z)" "$(iss SPL-22 3 2026-12-02T00:00:00Z)" "$(iss SPL-23 3 2026-11-02T00:00:00Z)" \
  "$(iss SPL-24 1 2026-12-09T00:00:00Z)"
tick "$NOON" SPAWN_SUPPLY_ENQUEUE_MAX=4
[[ "$(enqd)" == "spl-24 spl-23 spl-22 spl-21" ]] && pass "7 order: priority 1, then 3 oldest first, then none" ||
  fail "7 order: $(enqd) | $(seen)"

# 8. bug under its floor: the note only ------------------------------------------------------------
share 20 10; tick "$NOON"
[[ "$(nenq)" == 0 && "$(nsend)" == 1 ]] && grep -q 'note spawn-share \*\*SPAWN SHARE: bug share 10% < 20%' "$T/send.log" &&
  ! grep -q 'refactor supply' "$T/send.log" && pass "8 bug under its floor: the bug note only, no enqueue" || fail "8 bug: $(seen)"

# 9. the stamp holds the next check for SPAWN_SHARE_SUPPLY_MIN -------------------------------------
share 10; rows; asks
issues "$(iss SPL-31 3 2026-12-01T00:00:00Z)" "$(iss SPL-32 3 2026-12-02T00:00:00Z)"
tick "$NOON"
if [[ "$(nenq)" == 2 && -e "$T/asks/.share.refactor.last" ]]; then
  pass "9 a successful enqueue stamps .share.refactor.last"
else fail "9 first call: stamp $(ls -a "$T/asks" | paste -sd' ') | $(seen)"; fi
rows; KEEP_STAMP=1 tick "$NOON"
[[ "$(nenq)" == 0 && "$(nsend)" == 0 ]] &&
  pass "9 a second call inside SPAWN_SHARE_SUPPLY_MIN, stamp kept, no queued row: no ENQ line" || fail "9 second call: $(seen)"
touch -d '-2 hours' "$T/asks/.share.refactor.last"; rows; KEEP_STAMP=1 tick "$NOON"
[[ "$(nenq)" == 2 ]] && pass "9 the stamp aged past the gap: 2 queued again" || fail "9 aged stamp: $(seen)"

# 10. the text comes from issue get (SPL-9355) -------------------------------------------------------
rows
issues "$(iss SPL-41 1 2026-12-01T00:00:00Z '["refactor"]' SPL-7966 '')" \
  "$(iss SPL-42 2 2026-12-01T00:00:00Z '["refactor"]' SPL-7966 '' | jq -c '.attr_anchor = "epic SPL-7966, spec csi-spl-doc/specs/071-box-runtime"')" \
  "$(iss SPL-43 3 2026-12-01T00:00:00Z | jq -c '.attr_context = "the relay password"')"
tick "$NOON"
[[ "$(enqd)" == "spl-42 spl-43" ]] && grep -qx 'Spec: csi-spl-doc/specs/071-box-runtime' "$T/briefs/supply-spl-42.md" &&
  pass "10 a spec only in attr_anchor is found; SPL-41 without a spec does not use up the cap of 2" || fail "10 anchor: $(seen)"
[[ "$(paste -sd' ' "$T/mix.log")" == "0 1" ]] && grep -qx 'Context / Why: the relay password' "$T/briefs/supply-spl-43.md" &&
  pass "10 a secret word only in attr_context is sensitive, and its text is in the brief" || fail "10 secret: mix $(paste -sd' ' "$T/mix.log") | $(seen)"
tick "$NOON" GET_FAIL=1
[[ "$(nenq)" == 0 && "$(nsend)" == 1 ]] && grep -q 'WARN SPL-42: its issue get failed: not queued' "$T/out" &&
  pass "10 a failed get queues nothing" || fail "10 get fails: $(seen)"

# 11. a live lane holds its issue as <id>@<box> or as the bare id (SPL-7969) ---------------------------
rows
jq -c '.lanes = [{id: "c-200@sat"}]' "$T/share.json" >"$T/share.new" && mv "$T/share.new" "$T/share.json"
issues "$(iss SPL-51 1 2026-12-01T00:00:00Z | jq -c '.assignee = "c-200@sat"')" "$(iss SPL-52 1 2026-12-02T00:00:00Z | jq -c '.assignee = "c-200"')" \
  "$(iss SPL-53 2 2026-12-01T00:00:00Z | jq -c '.assignee = "c-201@sat"')"
tick "$NOON"
[[ "$(enqd)" == "spl-53" ]] && pass "11 the issue of live lane c-200@sat is not queued, named with its box or without" || fail "11 live lane: $(seen)"

echo
((fails == 0)) && { echo "spl-spawn-supply-enqueue: all passed"; exit 0; }
echo "spl-spawn-supply-enqueue: $fails failure(s)"; exit 1
