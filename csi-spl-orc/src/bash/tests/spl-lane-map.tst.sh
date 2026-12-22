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
#   CONTROLS: a live hub row of c-161@box-b is one row, src hub (no window
#   duplicate); a stale BOX-0 row, a seat (c-001) in live=, a done written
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
for a in "$@"; do [[ "$a" == --agent ]] && exit 0; done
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
map() {  # PANES_CMD [env...]
  local panes="$1"; shift
  env PROJ_PATH="$T/repo" SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_DESK_BOX=box-a LANE_BOX=box-a \
    LANE_FLEET=f LANE_REPO_DIRS="$T/repo" LANE_HUB_CMD="$T/hub" HUB_FILE="$T/hub.json" LANE_PANES_CMD="$panes" \
    LANE_CI_CMD="echo 0" SPOOL_VENDOR_CLIS_CMD=false LANE_HUB_BACKOFF=0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    do_spl_lane_map' 2>/dev/null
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

# CONTROLS
hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')" "$(row c-161 box-b 30 live)"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is "live hub" "$(rowof "$out" c-161@box-b)" "C1. a live hub row is one row, no window duplicate"

hub "$(box0 box-b 7200 'mem_kb=1 live=c-001,c-161')"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is absent "$(rowof "$out" c-161@box-b)" "C2. a stale BOX-0 row adds no window row"

hub "$(box0 box-b 60 'mem_kb=1 live=c-001,c-161')"
out="$(map "cat $T/panes" LANE_FORMAT=json)"
is absent "$(rowof "$out" c-001@box-b)" "C3. a seat in live= adds no window row"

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
