#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-8503 (fix 3 of its brief; fixes 1 and 2 landed as SPL-8520):
#          a queued spawn row's brief lives only on the box that queued it
#          (writer_box). A placer on another box reads no After: or Issue:
#          line for it, and on 2026-12-18 the PRIO-01 gate held the SPL-8241
#          R7 seats behind the priority-1 row that waited on them for about
#          1 h. The orchestrator now sees such rows before a stall:
#   1. do_spl_spawn_queue prints one BRIEF-MISSING line per queued row whose
#      brief is not in this box's briefs dir, naming its writer_box and
#      priority (CONTROL: a row whose brief is here, and a row with no
#      placement, print none)
#   2. do_spl_orch_inbox lists the same rows in its section 4
#   3. the placer's guard (spl_spawn_brief_missing_warn) logs one WARN per
#      such row the first tick, none the next tick (no log flood); a row
#      whose brief arrives leaves the list, and warns again if it goes again
#   4. the placer's tick calls the guard as the holder, never as a home
#      placer (its rows are the ones whose brief is here)
#   5. the guard runs after the hub brief fetch (SPL-8520): a row whose brief
#      the fetch brought warns nothing; only what it could not bring warns
#   RED CONTROL: on origin/master c5e3c97a0 (no guard) cases 1-3 fail:
#      PLACE_PROJ_ROOT=<an orc tree at that sha> runs this file against it
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT="${PLACE_PROJ_ROOT:-$(cd "$TEST_DIR/../../.." && pwd)}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1
mkdir -p "$T/bin" "$T/briefs" "$T/spool/c-001/inbox" "$T/spool/dispatch" "$T/spool/asks"
printf 'LEASE_ORCH=c-001\nLEASE_FLEET=main\n' >"$T/spool/dispatch/lease.conf"

# Four rows: p1-row (brief here), far-seat (brief only on sat, the SPL-8241
# R7 seat shape), no-place (no placement), done-row (closed, brief missing).
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
jq -n --arg now "$now" '{asks: [
  {ask_id: "11111111-0000-4000-8000-000000000001", kind: "task", state: "queued", role: "orch", from: "c-001@deb", topic: "t", summary: "p1 row", priority: 1, placement: "claude:p1-row", writer_box: "deb", enqueued_at: $now, position: 1, queue_len: 3, class: "bug", created_at: $now},
  {ask_id: "22222222-0000-4000-8000-000000000002", kind: "task", state: "queued", role: "orch", from: "c-001@sat", topic: "t", summary: "far seat", priority: 3, placement: "claude:far-seat", writer_box: "sat", enqueued_at: $now, position: 2, queue_len: 3, class: "feature", created_at: $now},
  {ask_id: "33333333-0000-4000-8000-000000000003", kind: "task", state: "queued", role: "orch", from: "c-001@sat", topic: "t", summary: "no place", priority: 3, writer_box: "sat", enqueued_at: $now, position: 3, queue_len: 3, class: "bug", created_at: $now},
  {ask_id: "44444444-0000-4000-8000-000000000004", kind: "task", state: "done", role: "orch", from: "c-001@sat", topic: "t", summary: "done row", priority: 3, placement: "claude:done-row", writer_box: "sat", created_at: $now}
]}' >"$T/asks.json"
printf 'Issue: SPL-1\nAfter: SPL-8241\n' >"$T/briefs/p1-row.md"
cat >"$T/bin/hub" <<STUB
#!/usr/bin/env bash
[[ "\$1" == ask && "\$2" == list ]] && { cat "$T/asks.json"; exit 0; }
echo '{"asks": []}'
STUB
chmod +x "$T/bin/hub"

on() {  # <action> [env...]
  local a="$1"; shift
  (cd "$PROJ_ROOT" && env SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_DESK_BOX=deb \
    ASKS_HUB_CMD="$T/bin/hub" SPOOL_ORCHESTRATOR_ID=c-001 SPOOL_FLEET_RELAY=0 ASKS_HOLDER=c-001@deb \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 \
    SPOOL_AGENT_ID= "$@" ./run -a "$a")
}

# 1. the queue view
out="$(on do_spl_spawn_queue 2>&1)"
if grep -q '^BRIEF-MISSING 22222222 far-seat (priority 3, queued on sat): no brief on deb' <<<"$out"; then
  pass "1. do_spl_spawn_queue names the row whose brief is only on sat"
else fail "1. queue view has no BRIEF-MISSING line for 22222222: $out"; fi
[[ "$(grep -c '^BRIEF-MISSING' <<<"$out")" == 1 ]] &&
  pass "1. CONTROL: the row whose brief is here, the row with no placement and the closed row print none" ||
  fail "1. control: $(grep '^BRIEF-MISSING' <<<"$out")"

# 2. the orch inbox, section 4
out="$(on do_spl_orch_inbox ORCH_ID=c-001 ASKS_FLEET=main ORCH_INBOX_KEEP_MIN=0 2>&1)"
sec4="$(sed -n '/^== 4\. QUEUED ROWS WHOSE BRIEF IS NOT ON THIS BOX/,$p' <<<"$out")"
[[ "$sec4" == *"BRIEF-MISSING 22222222 far-seat"* && "$sec4" != *11111111* && "$sec4" != *44444444* ]] &&
  pass "2. do_spl_orch_inbox section 4 lists the row whose brief is not here, only that one" ||
  fail "2. orch inbox section 4: $out"

# 3. the placer's guard: one WARN per row, not per tick
g() {  # run the guard in a subshell as the placer sources it
  (export SPOOL_ROOT="$T/spool" SPAWN_PLACE_BRIEF_DIR="$T/briefs" ASKS_BOX=deb PROJ_PATH="$PROJ_ROOT"
   do_log() { printf '%s\n' "$*"; }
   source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-asks.inc.sh" 2>/dev/null
   source "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" 2>/dev/null
   spl_spawn_brief_missing_warn "$(jq -c '.asks' "$T/asks.json")") 2>&1
}
w1="$(g)"; w2="$(g)"
[[ "$(grep -c '^WARN ask 22222222 (far-seat, priority 3, queued on sat): its brief is not on deb' <<<"$w1")" == 1 &&
   "$(grep -c '^WARN' <<<"$w1")" == 1 ]] &&
  pass "3. the placer's guard logs one WARN for the row whose brief is only on sat" || fail "3. first tick: $w1"
[[ -z "$(grep '^WARN' <<<"$w2")" ]] && pass "3. the next tick logs no second WARN for the same row" || fail "3. second tick: $w2"
printf 'Issue: SPL-8241\n' >"$T/briefs/far-seat.md"
w3="$(g)"
[[ -z "$(grep '^WARN' <<<"$w3")" && ! -e "$T/spool/asks/.place.brief-missing" ]] &&
  pass "3. its brief arrives: no WARN, the list is empty" || fail "3. brief arrived: $w3"
rm -f "$T/briefs/far-seat.md"
w4="$(g)"
[[ "$(grep -c '^WARN ask 22222222' <<<"$w4")" == 1 ]] && pass "3. its brief goes again: it warns again" || fail "3. brief gone again: $w4"

# 4. the tick's call site: the holder only
line="$(grep -n 'spl_spawn_brief_missing_warn "\$all"' "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh")"
[[ "$line" == *'[[ -n "$home" ]] || spl_spawn_brief_missing_warn "$all"'* ]] &&
  pass "4. spl_spawn_place_tick calls the guard on every fleet row, as the holder only" || fail "4. call site: ${line:-none}"

# 5. after the SPL-8520 fetch: a row whose brief the hub blob brought warns
#    nothing, and the tick runs the guard only after the fetch
body=$'Issue: SPL-8241\nAfter: SPL-1\n'
sha="$(printf '%s' "$body" | sha256sum | cut -d' ' -f1)"
printf '#!/usr/bin/env bash\n[[ "$1" == %s ]] && printf %%s %q\n' "$sha" "$body" >"$T/bin/blob"
chmod +x "$T/bin/blob"
rm -f "$T/briefs/far-seat.md" "$T/spool/asks/.place.brief-missing"
rows5="$(jq -c --arg s "$sha" '.asks | map(if .ask_id | startswith("22222222") then . + {brief_sha: $s} else . end)' "$T/asks.json")"
w5="$(export SPOOL_ROOT="$T/spool" SPAWN_PLACE_BRIEF_DIR="$T/briefs" ASKS_BOX=deb PROJ_PATH="$PROJ_ROOT" SPAWN_BRIEF_FETCH_CMD="$T/bin/blob"
   do_log() { printf '%s\n' "$*"; }
   source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/spool-asks.inc.sh" 2>/dev/null
   source "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" 2>/dev/null
   source "$PROJ_ROOT/src/bash/run/spl-spawn-brief-fetch.func.sh" 2>/dev/null
   spl_spawn_brief_fetch "$rows5"; spl_spawn_brief_missing_warn "$rows5" 2>&1)"
[[ -s "$T/briefs/far-seat.md" && -z "$(grep '^WARN ask 22222222' <<<"$w5")" ]] &&
  pass "5. a brief the hub fetch brought: no WARN for its row" || fail "5. after the fetch: $w5"
fl="$(grep -n 'spl_spawn_brief_fetch "\$all"' "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" | sed -n 1p | cut -d: -f1)"
wl="$(grep -n 'spl_spawn_brief_missing_warn "\$all"' "$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh" | sed -n 1p | cut -d: -f1)"
[[ -n "$fl" && -n "$wl" ]] && (( wl > fl )) &&
  pass "5. spl_spawn_place_tick runs the guard after the brief fetch (line $wl > $fl)" ||
  fail "5. the guard must follow the fetch: fetch line ${fl:-none}, guard line ${wl:-none}"

echo "---"
(( fails == 0 )) && { echo "ALL PASS"; exit 0; }
echo "$fails FAILED"; exit 1
