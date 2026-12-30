#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a live seat with no live lane row of its own keeps a live row in
#          do_spl_lane_map (SPL-7785). Hub rows are keyed <id>@<box> and ids
#          are reused, so a seat can run with no live row: its put never
#          reached the hub, or an older lane of that id on that box wrote done
#          over it. The map then had no row for it on any box (c-161@box-b on
#          box-a and box-b, 2026-12-12), and --check read its files as nobody's.
#          do_spl_lane_map against a stub hub, this box "box-a", the other "box-b":
#   1. box-b's fresh BOX-0 row lists c-161; the hub holds only an OLD done row
#      of c-161@box-b: the map on box-a shows c-161@box-b live, src window, also in
#      the default table
#   2. no hub row at all for c-161@box-b: the same
#   3. --check of any path: exit 4, `unknown: c-161@box-b`, no `free`
#   4. a live pane here (c-162@box-a) with no row and no worktree: live, src
#      window, pane_here
#   5. SPL-9245, the lane of 2026-12-23: a live hub row of c-162@box-b written
#      12.6 h ago is in the default table, named by box-b's fresh report or not
#      (the 2 h cut of that day hid it either way; SPL-9838 took the cut out)
#   6. a seat (c-001) in live= with no row of its own: live, src window, seat
#      true, SCOPE "seat, window only", in the table; here (its pane) too
#   7. the seat row changes no count: busy and busy_ids hold the build lane
#      only, seats counts it, --check on a seat alone still says free
#   8. each BOX-0 write leaves one line in lane-map.box-report.<box>.log: the
#      time, published or refused, and the ids it named; a live= cut at 500
#      chars says CUT and how many run; nothing new on stderr; four writers at
#      the 1 MiB limit rotate it once and lose no line
#   CONTROLS: a live hub row of c-161@box-b is one row, src hub (no window
#   duplicate); a stale BOX-0 row, a seat with a live hub row, a done written
#   after the BOX-0 report and an unreadable tmux here add no window row;
#   C6. every row read (LANE_ALL=1), a done of c-161@box-b younger than
#   LANE_DONE_GRACE_S (900 s) is the closing lane's window: no window row;
#   with LANE_DONE_GRACE_S=0 the same rows give one
#------------------------------------------------------------------------------
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
pass() { echo "ok - $*"; }
fail() { echo "NOT OK - $*"; fails=$((fails + 1)); }

mkdir -p "$T/spool/agents" "$T/repo"
git init -q "$T/repo"
cat >"$T/hub" <<'STUB'
#!/usr/bin/env bash
for a in "$@"; do [[ "$a" == --agent ]] && exit "${HUB_REFUSE:-0}"; done
cat "$HUB_FILE"
STUB
chmod +x "$T/hub"

row() {  # ID BOX AGE_S STATE
  jq -n -c --arg a "$1" --arg b "$2" --argjson s "$3" --arg st "$4" \
    '{agent_id:$a, agent_box:$b, repo:"csi-spl", branch:"\($a)-old", scope:"", files:[], topic:"", state:$st, age_s:$s}'
}
box0() {  # BOX AGE_S SCOPE
  jq -n -c --arg b "$1" --argjson s "$2" --arg sc "$3" \
    '{agent_id:"BOX-0", agent_box:$b, repo:"", branch:"", scope:$sc, files:[], topic:"", state:"live", age_s:$s}'
}
hub() { printf '%s\n' "$@" | jq -s -c '{lanes: .}' >"$T/hub.json"; }

printf '0 c-001@box-a\n' >"$T/panes"
printf '0 c-001@box-a\n0 c-162@box-a\n' >"$T/panes-162"
map() {  # PANES_CMD [env...]; its stderr goes to $T/err
  local panes="$1"; shift
  env PROJ_PATH="$T/repo" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_DESK_BOX=box-a LANE_BOX=box-a \
    LANE_FLEET=f LANE_REPO_DIRS="$T/repo" LANE_HUB_CMD="$T/hub" HUB_FILE="$T/hub.json" LANE_PANES_CMD="$panes" \
    LANE_CI_CMD="echo 0" SPOOL_VENDOR_CLIS_CMD=false LANE_HUB_BACKOFF=0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    do_spl_lane_map' 2>"$T/err"
}
# rowof <json map> <ID@BOX>: "<state> <src>" of its live rows, "absent" when none
rowof() { jq -r --arg k "$2" '[.lanes[] | select("\(.agent_id)@\(.agent_box)" == $k) | "\(.state) \(.src)"] | if length == 0 then "absent" else join(";") end' <<<"$1"; }
is() {  # WANT GOT WHAT
  [[ "$2" == "$1" ]] && pass "$3" || fail "$3: want $1, got $2"
}

# 1. an old done row of the same id@box, box-b's report lists the seat
hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')" "$(row c-161 box-b 400000 "done")"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is "live window" "$(rowof "$out" c-161@box-b)" "1. a live seat over an old done row of its id@box keeps a live row"
tab="$(map "cat $T/panes")"
grep -q '^c-161@box-b  *live ' <<<"$tab" && pass "1. the default table shows it" || fail "1. the default table shows it: $tab"

# 2. no hub row at all
hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is "live window" "$(rowof "$out" c-161@box-b)" "2. a live seat with no hub row keeps a live row"

# 3. the collision check does not read its files as free
chk="$(map "cat $T/panes" LANE_CHECK=csi-spl-orc/src/x.sh LANE_AGENT=c-200)"; rc=$?
is 4 "$rc" "3. --check exits 4"
grep -q '^unknown: c-161@box-b ' <<<"$chk" && pass "3. it names the seat unknown" || fail "3. it names the seat unknown: $chk"
grep -qx free <<<"$chk" && fail "3. no free line: $chk" || pass "3. no free line"

# 4. a live pane on this box with no row and no worktree
hub "$(box0 box-b 60 'mem_kb=1 live=c-001')"
out="$(map "cat $T/panes-162" LANE_FORMAT=json)"
is "live window" "$(rowof "$out" c-162@box-a)" "4. a live pane here with no row keeps a live row"
is true "$(jq -r '[.lanes[] | select(.agent_id == "c-162")][0].pane_here' <<<"$out")" "4. pane_here"

# 5. a live hub row older than any cut, with and without a fresh report naming it
for named in 1 0; do
  if (( named )); then hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-162')" "$(row c-162 box-b 45370 live)"
  else hub "$(row c-162 box-b 45370 live)"; fi
  tab="$(map "cat $T/panes")"
  grep -qE '^c-162@box-b +live +12h ' <<<"$tab" && pass "5. a live row 12.6 h old is in the table (named by a report: $named)" ||
    fail "5. a live row 12.6 h old is in the table (named by a report: $named): $tab"
done

# 6. a seat alive in a window, with no row of its own
hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is "live window" "$(rowof "$out" c-001@box-b)" "6. a seat in another box's report has a live row"
is "live window" "$(rowof "$out" c-001@box-a)" "6. a seat with a pane here has a live row"
is "c-001@box-a true,c-001@box-b true,c-161@box-b null" \
  "$(jq -r '[.lanes[] | "\(.agent_id)@\(.agent_box) \(.seat)"] | sort | join(",")' <<<"$out")" "6. only the seats are marked seat"
tab="$(map "cat $T/panes")"
grep -qE '^c-001@box-b +live .*seat, window only' <<<"$tab" && pass "6. the table shows it as a seat" || fail "6. the table shows it as a seat: $tab"

# 7. the counts stay what they were
is "box-a 0 [] 1,box-b 1 [\"c-161\"] 1" "$(jq -r '[.load[] | "\(.box) \(.busy) \(.busy_ids) \(.seats)"] | join(",")' <<<"$out")" \
  "7. busy counts the build lane only, seats the seat"
hub "$(box0 box-b 60 'mem_kb=1 live=c-001')"
chk="$(map "cat $T/panes" LANE_CHECK=csi-spl-orc/src/x.sh LANE_AGENT=c-200)"; rc=$?
is "0 free" "$rc $chk" "7. --check: a seat is no unknown lane"

# 8. the report's trace: a file, never the action's own output
trace="$T/spool/dispatch/lane-map.box-report.box-a.log"
stamp='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z'
hub
rm -f "$trace"
map "cat $T/panes-162" >/dev/null
grep -qxE "$stamp published live=c-001,c-162" "$trace" && pass "8. a published report leaves its time and ids" ||
  fail "8. a published report leaves its time and ids: $(cat "$trace" 2>&1)"
is "" "$(grep -E 'BOX-0|published' "$T/err")" "8. the action's stderr stays as it was"
for i in {100..220}; do printf '0 c-%s@box-a\n' "$i"; done >"$T/panes-many"
map "cat $T/panes-many" >/dev/null
grep -qE "^$stamp published live=c-100,.* CUT at 500 chars, 121 run here$" <<<"$(tail -n 1 "$trace" 2>/dev/null)" &&
  pass "8. a report cut at 500 chars says so" || fail "8. a report cut at 500 chars says so: $(tail -n 1 "$trace" 2>&1)"
map "cat $T/panes-162" HUB_REFUSE=1 >/dev/null
grep -qxE "$stamp refused live=c-001,c-162" <<<"$(tail -n 1 "$trace" 2>/dev/null)" && pass "8. a refused report says refused" ||
  fail "8. a refused report says refused: $(tail -n 1 "$trace" 2>&1)"
truncate -s 1048576 "$trace" 2>/dev/null
for i in 1 2 3 4; do map "cat $T/panes-162" >/dev/null & done; wait
is "4 1048576" "$(grep -c published "$trace" 2>/dev/null) $(stat -c %s "$trace.1" 2>/dev/null)" "8. four writers at 1 MiB: one rotation, no line lost"

# CONTROLS
hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')" "$(row c-161 box-b 30 live)"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is "live hub" "$(rowof "$out" c-161@box-b)" "C1. a live hub row is one row, no window duplicate"

hub "$(box0 box-b 7200 'mem_kb=1 live=c-001,c-161')"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is absent "$(rowof "$out" c-161@box-b)" "C2. a stale BOX-0 row adds no window row"

hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')" "$(row c-001 box-b 90000 live)"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is "live hub" "$(rowof "$out" c-001@box-b)" "C3. a seat with a live hub row is one row, no window duplicate"

hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')" "$(row c-161 box-b 30 "done")"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is absent "$(rowof "$out" c-161@box-b)" "C4. a done written after the BOX-0 report adds no window row"

hub "$(box0 box-b 60 'mem_kb=1 live=c-001')"
out="$(map false LANE_FORMAT=json)"
is absent "$(rowof "$out" c-162@box-a)" "C5. an unreadable tmux here adds no window row"

hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')" "$(row c-161 box-b 300 "done")"
out="$(map "cat $T/panes" LANE_FORMAT=json LANE_ALL=1)"
is "done hub" "$(rowof "$out" c-161@box-b)" "C6. a done younger than the grace holds the window row off"
out="$(map "cat $T/panes" LANE_FORMAT=json LANE_ALL=1 LANE_DONE_GRACE_S=0)"
is "done hub;live window" "$(rowof "$out" c-161@box-b)" "C6. control: with no grace the same rows keep the live seat"

if (( fails > 0 )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASS"
