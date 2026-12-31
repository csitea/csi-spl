#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the 5-minute sample of a box carries what each of its lanes used
# (spec 199 row B3 part 3, SPL-7152): do_post_box_stats with the REAL `spool
# box-stats sample` over a fixture /proc and panes, and a stub hub.
#   1. the first tick has no previous sample: no lane_usage, never 0 cores
#   2. the second tick has each lane's cores, memory and swap
#   3. a hub or binary that refuses lane_usage gets the same sample with
#      everything else in it; the next tick sends the field again
#   4. a hub that keeps the sample but not the field: one WARN names why
#   5. the dev line's state is its own: its tick leaves the default window
#   6. tmux unreadable: no field, one line; no lane at all: an empty list
#   7. a /proc that hides pid 1 (hidepid): no field
#   8. a binary from before the field ignores the variables: the sample goes
# RED CONTROL: on origin/master 2 fails (no lane_usage); with
# 'del(.lane_usage)' out of the strip list 3 fails (the vendor logins go too).
# No real hub or tmux is touched.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$T/spool" ./cmd/spool) || { echo "FAIL: spool build"; exit 1; }
PROJ_ROOT="$APP_ROOT/csi-spl-orc"
ST="$T/var/box-stats"
mkdir -p "$T/root" "$T/proc"

cat >"$T/hub" <<'STUB'
#!/usr/bin/env bash
[ "$1" = lane ] && { echo '{"lanes":[]}'; exit 0; }
s="$(cat)"; echo put >>"$HUB_DIR/puts"
[ "${REFUSE:-}" = hub ] && [[ "$s" == *'"lane_usage"'* ]] && { echo 'hub: 400 bad_frame: lane must be one box stat object' >&2; exit 1; }
[ "${REFUSE:-}" = bin ] && [[ "$s" == *'"lane_usage"'* ]] && { echo 'box-stats put: not one sample object: json: unknown field "lane_usage"' >&2; exit 1; }
printf '%s\n' "$s" >"$HUB_DIR/sent"
if [ "${REFUSE:-}" = part ]; then echo '{"ok":true,"lane_usage":{"stored":0,"refused":"not this box"}}'; else echo '{"ok":true}'; fi
STUB
# the binary of before the field: it never sees the variables
printf '#!/bin/sh\nunset SPL_BOX_LANE_PANES SPL_BOX_LANE_STATE\nexec "%s" "$@"\n' "$T/spool" >"$T/oldspool"
chmod +x "$T/hub" "$T/oldspool"

proc() {  # PID PPID OWN_TICKS RSS_PAGES SWAP_KB
  mkdir -p "$T/proc/$1"
  echo "$1 (x y) S $2 1 1 0 -1 0 0 0 0 0 $3 0 0 0 20 0 1 0 5 9999 $4 0 0" >"$T/proc/$1/stat"
  printf 'Name:\tx\nVmSwap:\t%8d kB\n' "$5" >"$T/proc/$1/status"
}
printf 'cpu  1 0 1 1 0 0 0 0 0 0\nbtime 1600000000\n' >"$T/proc/stat"
proc 1 0 0 1 0; proc 10 1 0 256 0; proc 11 10 1000 1024 8; proc 20 1 0 512 0; proc 30 1 0 512 0
printf '10 c-100@sat a title\n20 sat: a-200 other\n30 bash\n' >"$T/panes"
KB=$(($(getconf PAGESIZE) / 1024))

post() {
  : >"$T/puts"
  env -u PROJ_PATH -u BOX_STATS_CPU_STATE SPOOL_ROOT="$T/root" SPOOL_DESK_BOX=sat LANE_FLEET=main LANE_CI_CMD="echo 0" \
    LANE_HUB_CMD="$T/hub" HUB_DIR="$T" LANE_BOX_SPOOL_CMD="$T/spool" SPL_VAR_APP_DIR="$T/var" LANE_PANES_CMD="echo 0 c-100@sat" \
    LANE_PANE_PIDS_CMD="cat $T/panes" LANE_PROC_ROOT="$T/proc" SPOOL_OWNER_HOP=0 SPOOL_VENDOR_CLIS_CMD=false \
    LANE_VENDOR_FACTS_CMD='echo [{"kind":"claude","os_user":"agent-a","weekly_pct":9}]' "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/post-box-stats.func.sh"
    spl_lane_compare_tick() { :; }
    spl_box_du_cache() { :; }
    do_post_box_stats' >"$T/out" 2>&1
}
lanes() { jq -c 'if has("lane_usage") then [.lane_usage[] | [.agent_id, (.cpu_cores * 100 | round), .rss_kb, .swap_kb]] else "none" end' "$T/sent"; }
back() { jq -c '.at_unix_ms -= 300000' "$1" >"$1.n" && mv "$1.n" "$1"; }  # the previous sample, 300 s older
ok() { local n="$1"; shift; if "$@"; then echo "PASS: $n"; else echo "FAIL: $n: $(lanes) / $(cat "$T/out")"; fails=$((fails + 1)); fi; }
is() { [[ "$(lanes)" == "$1" && "$(wc -l <"$T/puts")" == "${2:-1}" ]]; }
rest() { jq -e '(has("lane_usage") | not) and .snapshot.vendors[0].kind == "claude" and has("cpu_pct")' "$T/sent" >/dev/null; }

post; ok "1. first tick: no lane_usage, and the log says why" eval 'is "\"none\"" && grep -q "no previous sample" "$T/out"'

proc 11 10 16000 1024 8; proc 20 1 3000 512 0  # 150 s and 30 s of CPU in 300 s
back "$ST/cpu-state.lanes.json"; post
WANT="[[\"a-200\",10,$((512 * KB)),0],[\"c-100\",50,$((1280 * KB)),8]]"
ok "2. second tick: each lane's cores, memory and swap; a window with no agent is left out" is "$WANT"

for r in hub bin; do
  back "$ST/cpu-state.lanes.json"; post REFUSE=$r
  ok "3. a $r that refuses lane_usage: the same sample without it, logins and snapshot kept, 2 puts" eval 'rest && [[ "$(wc -l <"$T/puts")" == 2 ]]'
done
back "$ST/cpu-state.lanes.json"; post
ok "3. the next tick sends the field again" is "[[\"a-200\",0,$((512 * KB)),0],[\"c-100\",0,$((1280 * KB)),8]]"

back "$ST/cpu-state.lanes.json"; post REFUSE=part
ok "4. a hub that drops only the field: a WARN names why, one put" eval 'grep -q "WARN .*lane_usage: not this box" "$T/out" && [[ "$(wc -l <"$T/puts")" == 1 ]]'

cp "$ST/cpu-state.lanes.json" "$T/before"
post BOX_STATS_CPU_STATE="$ST/dev/cpu-state.json"
ok "5. the dev line has its own lane state" eval 'is "\"none\"" && cmp -s "$T/before" "$ST/cpu-state.lanes.json" && [[ -s "$ST/dev/cpu-state.lanes.json" ]]'

post LANE_PANE_PIDS_CMD=false
ok "6. tmux unreadable: the sample goes without the field, one line says so" eval 'is "\"none\"" && [[ "$(grep -c "tmux cannot be read" "$T/out")" == 1 ]]'
back "$ST/cpu-state.lanes.json"; post LANE_PANE_PIDS_CMD=true
ok "6. no lane at all: an empty list" is '[]'

back "$ST/cpu-state.lanes.json"; mv "$T/proc/1" "$T/p1"; post; mv "$T/p1" "$T/proc/1"
ok "7. a /proc that hides other users' processes: no field, and why" eval 'is "\"none\"" && grep -q "1/stat" "$T/out"'

post LANE_BOX_SPOOL_CMD="$T/oldspool"
ok "8. a binary from before the field: the rest of the sample goes" eval 'rest && [[ "$(wc -l <"$T/puts")" == 1 ]]'

((fails == 0)) && echo "PASS: all $(basename "$0") cases"
exit $((fails > 0))
