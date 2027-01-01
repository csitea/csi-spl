#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box-stats history gets one sample per box per 5 min (rdb 0117).
#   1. do_post_box_stats posts ONE sample (spec 071 8.4.1 step 3, SPL-6318
#      row T12b): `spool box-stats sample` (the v2 object: htop scalars,
#      fstype, snapshot), `spool box-stats put`, THEN the throttled du-cache
#      (--lock-nonblock --max-age 900s, nice 19, idle IO class). A young
#      top-dirs.json or a held du.lock walks nothing. A hub that refuses the
#      v2 fields gets the legacy v1 object, then without used_kb; a binary
#      without `sample` falls back to the bash collector. Hub down -> exit 1
#      naming it; an unreadable /proc/loadavg sends nothing; no fleet is
#      refused before any hub call.
#      RED CONTROL: run du-cache before the put -> the order check fails.
#   1b. the same tick keeps this box's BOX-0 lane-map row fresh (c-615): a box
#      that spawned nothing past LANE_BOX_ROW_MAX_S reads `(no live row)` on
#      the other box; one tick later it reads live. CONTROL: the same tick
#      without the refresh still reads `(no live row)`. At most one write per
#      LANE_BOX_ROW_S; a lane read that fails, or no panes, keeps the sample
#   1c. hw= (SPL-9075): a young BOX-0 row is rewritten at once when the
#      cached governor ACTION changes (SCALE_UP -> THROTTLE), not when it is
#      the same; with cnf env.box.hwload on, the tick takes a fresh hwload
#      reading into the cache first and the posted row carries its hw=.
#   1d. the snapshot carries the box's agent logins (SPL-9190,
#      snapshot.vendors from spl_box_vendor_facts); a binary that refuses
#      them gets the same sample without them, snapshot kept; rows that are
#      not a JSON array, or a v1 sample, go as they are.
#      RED CONTROL: drop spl_box_stats_vendors -> 1d's first case fails.
#   2. box-stats-cron.sh runs `./run -a do_post_box_stats` in its checkout,
#      exits 1 on a failed post, refuses an agent worktree, --check-tools
#   2b. it waits until second 30 of its minute before that run (SPL-9595), on
#      a fake clock and a fake sleep: at or past second 30, with --check-tools
#      or on a refusal it does not wait.
#      RED CONTROL: drop the wait_half_minute call -> the waits of 2b fail.
#   3. do_setup_box_stats_cron: a dry run writes nothing; install writes ONE
#      `*/5` line tagged `# csi-spl:box-stats`, keeps every other line byte for
#      byte and a re-install changes no byte; check says OK / FAIL; remove
#      takes only its line; a worktree source and bad settings are refused
#   3b. BOX_STATS_CRON_ENV=dev (SPL-9250): a second line tagged
#      `# csi-spl:box-stats-dev` beside the default one; neither run touches
#      the other's line; a bad value writes nothing; the installed dev line's
#      own command reaches the real do_post_box_stats with LANE_ENV=dev over
#      a lease.conf that says prd, on its own CPU state.
#      RED CONTROL: each case fails on a copy without its part of the change.
# No real crontab, hub or tmux is touched.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
export SPL_WS_BASE="$T/no-ws" SPL_FLEET_WS_BASE="$T/no-ws" # ws=-, whatever this box hosts (SPL-10382)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/hub" "$T/spool"

# 1. do_post_box_stats ---------------------------------------------------------
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
if [ "$1" = lane ]; then
  # the `spool lane` contract, one row per <agent>@<box>; its calls are kept
  # apart (lane.calls), so `calls` counts the box-stats puts only
  echo "$*" >>"$HUB_DIR/lane.calls"
  [ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
  [ "${LANE_DOWN:-0}" = 1 ] && { echo "dial: lane refused" >&2; exit 1; }
  # LANE_CUT=1 (SPL-9286): a list of every row is over the CLI's 1 MiB frame on prd
  [[ "${LANE_CUT:-0}" == 1 && " $* " != *" --agent "* && " $* " != *" --state live "* ]] &&
    { echo "spool: hub unreachable: socket closed" >&2; exit 1; }
  shift; agent="" box="" scope="" state=live fleet=""
  while [ $# -gt 0 ]; do case "$1" in --fleet) fleet="$2";; --agent) agent="$2";; --box) box="$2";;
    --scope) scope="$2";; --state) state="$2";; esac; shift 2; done
  f="$HUB_DIR/lanes.json"; [ -s "$f" ] || echo '{"lanes":[]}' >"$f"
  if [ -n "$agent" ]; then
    jq -c --arg a "$agent" --arg b "$box" --arg s "$scope" --arg st "$state" \
      '.lanes = ([.lanes[] | select(.agent_id != $a or .agent_box != $b)] + [{agent_id:$a, agent_box:$b, repo:"", branch:"", scope:$s, files:[], topic:"", state:$st, age_s:0}])' \
      "$f" >"$f.new" && mv "$f.new" "$f" && echo '{"ok":true}'
  else jq -c --arg f "$fleet" '{fleet:$f, lanes:.lanes}' "$f"; fi
  exit 0
fi
echo "$*" >>"$HUB_DIR/calls"
echo put >>"$HUB_DIR/order"
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
[ "$1 $2 $3 $4" = "box-stats put --json -" ] || { echo "unexpected: $*" >&2; exit 2; }
s="$(cat)"
# OLD_BIN=1: a spool binary from before used_kb refuses the field
[ "${OLD_BIN:-0}" = 1 ] && [[ "$s" == *'"used_kb"'* ]] && { echo 'box-stats put: not one sample object: json: unknown field "used_kb"' >&2; exit 1; }
# OLD_VENDORS=1: a spool binary from before SPL-9190 refuses the vendor logins
[ "${OLD_VENDORS:-0}" = 1 ] && [[ "$s" == *'"vendors"'* ]] && { echo 'box-stats put: not one sample object: json: unknown field "vendors"' >&2; exit 1; }
# OLD_HUB=1: a hub from before used_kb refuses the frame without naming it
[ "${OLD_HUB:-0}" = 1 ] && [[ "$s" == *'"used_kb"'* ]] && { echo 'hub: 400 bad_frame: lane must be one box stat object' >&2; exit 1; }
# V1_HUB=1: a hub from before the v2 fields (rows T10, T11, T13) refuses them the same way
[ "${V1_HUB:-0}" = 1 ] && [[ "$s" == *'"snapshot"'* || "$s" == *'"cpu_pct"'* || "$s" == *'"fstype"'* ]] &&
  { echo 'hub: 400 bad_frame: lane must be one box stat object' >&2; exit 1; }
jq -c . <<<"$s" >>"$HUB_DIR/stats.jsonl" && echo '{"ok":true}'
STUB
chmod +x "$T/bin/hub"
# the local spool binary of `sample` and `du-cache` (no hub): each call goes to
# order with the CPU nice and IO class it ran under. Its du-cache keeps the
# T12a contract on real files: fresh under --max-age, locked on a held
# --lock with --lock-nonblock, else it walks (a `walk` line) and writes --out.
cat >"$T/bin/boxspool" <<'STUB'
#!/usr/bin/env bash
echo "$2 nice=$(nice) io=$(ionice -p $$ 2>/dev/null | cut -d: -f1)" >>"$HUB_DIR/order"
case "$1 $2" in
"box-stats sample")
  [ "${SAMPLE_GONE:-0}" = 1 ] && { echo 'box-stats: unknown sub-verb "sample" (put | list)' >&2; exit 1; }
  read -r l1 _ <"${LANE_LOADAVG:-/proc/loadavg}" 2>/dev/null || { echo "open loadavg: no such file" >&2; exit 1; }
  shift 2; box="" n=0 top=""
  while [ $# -gt 0 ]; do case "$1" in --box) box="$2";; --agents-live) n="$2";; --top-dirs) top="$2";; esac; shift 2; done
  echo "$top" >"$HUB_DIR/sample.top-dirs"
  echo "${SPL_BOX_CPU_STATE-unset}" >"$HUB_DIR/sample.cpu-state"
  echo "box sample: cpu_pct 12.5 since the previous sample (5m0s), over all 8 cores" >&2
  jq -n -c --arg b "$box" --argjson n "$n" --argjson l "$l1" '{box: $b, at: "0001-01-01T00:00:00Z", load1: $l, load5: 1.75, load15: 0.47,
    cpus: 8, mem_total_kb: 16000000, mem_avail_kb: 6000000, swap_used_kb: 600, agents_live: $n,
    disks: [{mount: "/", total_kb: 100, avail_kb: 40, used_kb: 55, fstype: "ext4"}, {mount: "/mnt/my data", total_kb: 900, avail_kb: 500, fstype: "xfs"}],
    cpu_pct: 12.5, swap_total_kb: 1000, tasks_total: 300, uptime_s: 3600,
    snapshot: {cpu_cores_pct: [10, 15], top_dirs: [{mount: "/", path: "/var/x", kb: 9}]}}' ;;
"box-stats du-cache")
  echo "${*:3}" >"$HUB_DIR/du.args"
  [ "${DU_FAIL:-0}" = 1 ] && { echo "du-cache: walk: permission denied" >&2; exit 1; }
  shift 2; lock="" out="" age=0 nb=0
  while [ $# -gt 0 ]; do case "$1" in --lock) lock="$2"; shift;; --out) out="$2"; shift;; --max-age) age="${2%s}"; shift;;
    --lock-nonblock) nb=1;; --cursor|--timeout|--bucket-timeout) shift;; esac; shift; done
  if [ -f "$out" ] && [ $(( $(date +%s) - $(stat -c %Y "$out") )) -lt "$age" ]; then echo fresh; exit 0; fi
  exec 8>"$lock"
  if [ "$nb" = 1 ]; then flock -n 8 || { echo locked; exit 0; }; else flock 8; fi
  echo walk >>"$HUB_DIR/order"; echo '{"top_dirs":[]}' >"$out"; echo walked ;;
*) echo "unexpected: $*" >&2; exit 2 ;;
esac
STUB
chmod +x "$T/bin/boxspool"
printf '2.50 1.75 0.47 3/900 12345\n' >"$T/loadavg"
printf 'MemTotal: 16000000 kB\nMemAvailable: 6000000 kB\nSwapTotal: 1000 kB\nSwapFree: 400 kB\n' >"$T/meminfo"
printf '0 c-001@sat\n0 c-150@sat wip\n1 c-151@sat\n0 shell\n' >"$T/panes"
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/sda1 100 55 40 58%% /\n/dev/sdb1 900 400 500 45%% /mnt/my data\n/dev/sda1 100 55 40 58%% /\nsrv:/x - - - - /net\n' >"$T/df"
DU="$T/avar/box-stats"

# PROJ_PATH is unset (a case sets it): an inherited one would make the tick's
# hwload refresh read this checkout's cnf and run a real hwload
post() {
  env -u PROJ_PATH SPOOL_ROOT="$T/spool" SPOOL_DESK_BOX=sat LANE_FLEET=main LANE_CI_CMD="${CI_JOBS_CMD:-echo 0}" LANE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    LANE_BOX_SPOOL_CMD="$T/bin/boxspool" SPL_VAR_APP_DIR="$T/avar" \
    LANE_LOADAVG="$T/loadavg" LANE_MEMINFO="$T/meminfo" LANE_NPROC=8 LANE_PANES_CMD="cat $T/panes" LANE_DF_CMD="cat $T/df" SPOOL_VENDOR_CLIS_CMD=false \
    LANE_VENDOR_FACTS_CMD="echo []" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/post-box-stats.func.sh"
    eval "${POST_PRE:-}"
    do_post_box_stats'
}
# the v2 sample the stub's `sample` prints for sat with 2 live agents
V2='{"box":"sat","at":"0001-01-01T00:00:00Z","load1":2.5,"load5":1.75,"load15":0.47,"cpus":8,"mem_total_kb":16000000,"mem_avail_kb":6000000,"swap_used_kb":600,"agents_live":2,"disks":[{"mount":"/","total_kb":100,"avail_kb":40,"used_kb":55,"fstype":"ext4"},{"mount":"/mnt/my data","total_kb":900,"avail_kb":500,"fstype":"xfs"}],"cpu_pct":12.5,"swap_total_kb":1000,"tasks_total":300,"uptime_s":3600,"snapshot":{"cpu_cores_pct":[10,15],"top_dirs":[{"mount":"/","path":"/var/x","kb":9}]}}'
V1='{"box":"sat","load1":2.5,"load5":1.75,"load15":0.47,"cpus":8,"mem_total_kb":16000000,"mem_avail_kb":6000000,"swap_used_kb":600,"agents_live":2,"disks":[{"mount":"/","total_kb":100,"avail_kb":40,"used_kb":55},{"mount":"/mnt/my data","total_kb":900,"avail_kb":500}]}'
order() { sed 's/ nice=.*//' "$T/hub/order" | paste -sd' '; }

# 1.1 the order: sample, put, then du (spec 071 8.4.1 step 3, row T12b);
# stderr too, for the cpu_pct source line (SPL-8700)
out="$(post 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK box stats of sat recorded"* && "$out" == *"OK du cache of sat: walked"* ]] &&
  jq -s -e --argjson w "$V2" '. == [$w]' "$T/hub/stats.jsonl" >/dev/null &&
  pass "one v2 sample from spool box-stats sample: htop scalars, fstype, snapshot, 2 live agents (a dead pane, a shell: not)" || fail "post (rc=$rc): $out / $(cat "$T/hub/stats.jsonl" 2>&1)"
[[ "$(order)" == "sample put du-cache walk" ]] &&
  pass "order: sample, put, THEN du-cache (du never loads or delays the sample)" || fail "order: $(order)"
[[ "$(wc -l <"$T/hub/calls")" -eq 1 && "$(cat "$T/hub/sample.top-dirs")" == "$DU/top-dirs.json" ]] &&
  pass "...ONE box-stats put, and sample reads the cache \$SPL_VAR_APP_DIR/box-stats/top-dirs.json" || fail "calls: $(cat "$T/hub/calls") / top: $(cat "$T/hub/sample.top-dirs")"
[[ "$(cat "$T/hub/du.args")" == "--lock-nonblock --lock $DU/du.lock --out $DU/top-dirs.json --cursor $DU/du-cursor.json --max-age 900s --timeout 30s --bucket-timeout 5s" ]] &&
  pass "du-cache: --lock-nonblock, --max-age 900s (BOX_DU_EVERY_S), 30 s / 5 s caps, files in \$SPL_VAR_APP_DIR/box-stats" || fail "du args: $(cat "$T/hub/du.args")"
want_io=idle; ionice -c 3 true 2>/dev/null || want_io=none
# SPL-8700: the cpu delta's state file is the box-stats dir's, and the
# collector's source line reaches the log (stderr), never the sample (stdout)
[[ "$(cat "$T/hub/sample.cpu-state")" == "$DU/cpu-state.json" && "$out" == *"INFO box sample: cpu_pct 12.5 since the previous sample (5m0s), over all 8 cores"* ]] &&
  pass "sample gets SPL_BOX_CPU_STATE=\$SPL_VAR_APP_DIR/box-stats/cpu-state.json and its cpu_pct source line is logged" ||
  fail "cpu state: $(cat "$T/hub/sample.cpu-state") / $out"
# normal priority = the one this test was started with, itself often nice 19 (SPL-10075)
own_nice="$(nice)"; cmp="sample at nice $own_nice, as this test itself"
[[ "$own_nice" == 19 ]] && cmp+=" (already 19: a nicer sample could not be told apart here)"
[[ "$(grep '^du-cache' "$T/hub/order")" == "du-cache nice=19 io=$want_io" && "$(grep '^sample' "$T/hub/order")" == "sample nice=$own_nice io="* ]] &&
  pass "du-cache runs under nice 19 and the idle IO class ($want_io here); $cmp" || fail "priority: $(cat "$T/hub/order")"

# 1.2 the cache: a young top-dirs.json or a held du.lock walks nothing
: >"$T/hub/order"
out="$(post)"; rc=$?
[[ $rc -eq 0 && "$(order)" == "sample put du-cache" && "$out" == *"OK du cache of sat: fresh"* ]] &&
  pass "cache younger than BOX_DU_EVERY_S: no walk (fresh)" || fail "fresh (rc=$rc): $(order) / $out"
touch -d '-16 min' "$DU/top-dirs.json"; : >"$T/hub/order"
exec 9>"$DU/du.lock"; flock -n 9
out="$(post)"; rc=$?
exec 9>&-
[[ $rc -eq 0 && "$(order)" == "sample put du-cache" && "$out" == *"OK du cache of sat: locked"* ]] &&
  pass "cache 16 min old but du.lock held (a Refresh walk): no walk, no wait (locked)" || fail "locked (rc=$rc): $(order) / $out"
: >"$T/hub/order"
out="$(post)"; rc=$?
[[ $rc -eq 0 && "$(order)" == "sample put du-cache walk" ]] &&
  pass "control: the same 16 min old cache, lock free: it walks" || fail "walk (rc=$rc): $(order) / $out"
: >"$T/hub/order"
out="$(post BOX_DU_EVERY_S=x)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/hub/du.args")" == *"--max-age 900s"* ]] && pass "a bad BOX_DU_EVERY_S falls back to 900 s" || fail "bad every: $(cat "$T/hub/du.args")"
out="$(post DU_FAIL=1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"WARN du cache of sat failed (rc=1): du-cache: walk: permission denied"* && "$out" == *"OK box stats of sat recorded"* ]] &&
  pass "a failed du-cache is a WARN: the sample is posted, exit 0" || fail "du fail (rc=$rc): $out"
: >"$T/hub/order"
out="$(post HUB_DOWN=1 POST_PRE='touch -d "-16 min" "'"$DU"'/top-dirs.json"')"; rc=$?
[[ $rc -eq 1 && "$(order)" == "sample put du-cache walk" && "$out" == *"did not record the sample of sat"*"connection refused"* ]] &&
  pass "hub down: exit 1 naming the error, and du still refreshes the cache for the next tick" || fail "hub down (rc=$rc): $(order) / $out"
rm -rf "$T/avar"; : >"$T/hub/order"
out="$(post SPL_VAR_APP_DIR= POST_PRE='spl_run_paths() { return 1; }')"; rc=$?
[[ $rc -eq 0 && "$(order)" == "sample put" && "$(cat "$T/hub/sample.top-dirs")" == "" && ! -e "$T/avar" ]] &&
  pass "no \$SPL_VAR_APP_DIR: the sample goes without --top-dirs, no du-cache" || fail "no var (rc=$rc): $(order) / $out"
[[ "$(cat "$T/hub/sample.cpu-state")" == "" ]] &&
  pass "no \$SPL_VAR_APP_DIR: SPL_BOX_CPU_STATE is empty (the 250 ms window)" || fail "no var cpu state: $(cat "$T/hub/sample.cpu-state")"

# 1.3b the agent logins (SPL-9190)
VROWS='[{"kind":"claude","os_user":"agent-a","expires_at":"2027-01-15T08:00:00Z","weekly_pct":96,"limited":false,"read_at":"2027-01-15T05:13:20Z"}]'
printf '%s\n' "$VROWS" >"$T/vrows.json"
: >"$T/hub/calls"
out="$(post LANE_VENDOR_FACTS_CMD="cat $T/vrows.json")"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 1 ]] &&
  jq -e --argjson w "$V2" --argjson v "$VROWS" '. == ($w | .snapshot.vendors = $v)' <<<"$(tail -1 "$T/hub/stats.jsonl")" >/dev/null &&
  pass "the snapshot carries the agent logins (snapshot.vendors), one put" || fail "vendors (rc=$rc): $out / $(tail -1 "$T/hub/stats.jsonl")"
: >"$T/hub/calls"
out="$(post LANE_VENDOR_FACTS_CMD="cat $T/vrows.json" OLD_VENDORS=1)"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 2 ]] && jq -e --argjson w "$V2" '. == $w' <<<"$(tail -1 "$T/hub/stats.jsonl")" >/dev/null &&
  pass "a binary that refuses vendors: the same v2 sample again without them, snapshot kept (2 calls)" || fail "old vendors (rc=$rc): $out / $(tail -1 "$T/hub/stats.jsonl")"
echo 'not json' >"$T/vrows.bad"
out="$(post LANE_VENDOR_FACTS_CMD="cat $T/vrows.bad")"; rc=$?
[[ $rc -eq 0 ]] && jq -e --argjson w "$V2" '. == $w' <<<"$(tail -1 "$T/hub/stats.jsonl")" >/dev/null &&
  pass "rows that are not JSON: the sample goes as it is" || fail "bad rows (rc=$rc): $out / $(tail -1 "$T/hub/stats.jsonl")"

# 1.3 the legacy fallbacks
: >"$T/hub/calls"
out="$(post V1_HUB=1)"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 2 ]] && jq -e --argjson w "$V1" '. == $w' <<<"$(tail -1 "$T/hub/stats.jsonl")" >/dev/null &&
  pass "a hub from before v2 (one box stat object): the legacy v1 object goes (no snapshot, scalars, fstype, at), used_kb kept" || fail "v1 hub (rc=$rc): $out / $(tail -1 "$T/hub/stats.jsonl")"
: >"$T/hub/calls"
out="$(post V1_HUB=1 OLD_HUB=1)"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 3 && "$(tail -1 "$T/hub/stats.jsonl" | jq -c .disks)" == '[{"mount":"/","total_kb":100,"avail_kb":40},{"mount":"/mnt/my data","total_kb":900,"avail_kb":500}]' ]] &&
  pass "a hub from before used_kb too: v1, then v1 without used_kb (3 calls)" || fail "old hub v2 (rc=$rc): $out / $(cat "$T/hub/calls")"
: >"$T/hub/calls"
out="$(post V1_HUB=1 HUB_DOWN=1)"; rc=$?
[[ $rc -eq 1 && "$(wc -l <"$T/hub/calls")" -eq 1 && "$out" == *"connection refused"* ]] && pass "control: a failure that is not a refused field is not retried away" || fail "control (rc=$rc): $out"
# a spool binary from before row T12a (no `sample`): the bash collector's v1 sample
: >"$T/hub/calls"; : >"$T/hub/order"
out="$(post SAMPLE_GONE=1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"bash collector"* && "$(order)" == "sample put du-cache" ]] &&
  jq -e --argjson w "$V1" '. == ($w | .disks[1].used_kb = 400)' <<<"$(tail -1 "$T/hub/stats.jsonl")" >/dev/null &&
  pass "no \`sample\` in the binary: the bash collector's v1 sample goes (disks per mount with df's Used, a space kept, a repeat and a dash row dropped)" || fail "no sample (rc=$rc): $out / $(tail -1 "$T/hub/stats.jsonl")"
: >"$T/hub/calls"
out="$(post SAMPLE_GONE=1 OLD_BIN=1)"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 2 && "$(tail -1 "$T/hub/stats.jsonl" | jq -c .disks)" == '[{"mount":"/","total_kb":100,"avail_kb":40},{"mount":"/mnt/my data","total_kb":900,"avail_kb":500}]' ]] &&
  pass "a binary or hub that refuses used_kb: the sample goes again without it (2 calls)" || fail "old bin (rc=$rc): $out / $(cat "$T/hub/calls")"
: >"$T/hub/calls"
out="$(post SAMPLE_GONE=1 OLD_HUB=1)"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 2 && "$(tail -1 "$T/hub/stats.jsonl" | jq '[.disks[] | has("used_kb")] | any')" == false ]] &&
  pass "a hub from before used_kb (one box stat object): the sample goes again without it" || fail "old hub (rc=$rc): $out"
: >"$T/hub/calls"
out="$(post LANE_LOADAVG="$T/nosuch")"; rc=$?
[[ $rc -eq 1 && ! -s "$T/hub/calls" ]] && pass "an unreadable /proc/loadavg (Go and bash collector) sends nothing half-read" || fail "no loadavg (rc=$rc): $out"
out="$(post LANE_FLEET= LEASE_FLEET=)"; rc=$?
[[ $rc -eq 1 && "$out" == *"live on the hub"* && ! -s "$T/hub/calls" ]] && pass "no fleet: refused before any hub call" || fail "no fleet (rc=$rc): $out"
out="$(post LANE_PANES_CMD=false)"; rc=$?
[[ $rc -eq 0 && "$(tail -1 "$T/hub/stats.jsonl" | jq .agents_live)" == 0 ]] && pass "tmux unreadable: the sample still goes, 0 live agents" || fail "no panes (rc=$rc): $out"
out="$(post SAMPLE_GONE=1 LANE_DF_CMD=false)"; rc=$?
[[ $rc -eq 0 && "$(tail -1 "$T/hub/stats.jsonl" | jq -c .disks)" == "[]" ]] && pass "bash collector, df fails: the sample still goes, with disks []" || fail "no df (rc=$rc): $(tail -1 "$T/hub/stats.jsonl")"
seq 1 20 | awk '{print "/dev/x" $1, 10, 1, 9, "10%", "/m" $1}' | sed '1i head' >"$T/df20"
post SAMPLE_GONE=1 LANE_DF_CMD="cat $T/df20" >/dev/null
[[ "$(tail -1 "$T/hub/stats.jsonl" | jq '.disks | length')" == 16 ]] && pass "bash collector, 20 mounts: the first 16 go (the hub's cap)" || fail "cap: $(tail -1 "$T/hub/stats.jsonl")"

# 1b. the BOX-0 row ---------------------------------------------------------
row() { jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | "\(.state) \(.age_s) \(.scope)"' "$T/hub/lanes.json"; }
[[ "$(row)" == "live 0 mem_kb=6000000 ws=- live=c-001,c-150" && "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 1 ]] &&
  pass "the tick writes BOX-0@sat: free kB and the agents with a live pane, as the lane map writes it" || fail "BOX-0 row: $(row) / $(cat "$T/hub/lane.calls")"
: >"$T/hub/lane.calls"; post >/dev/null
[[ "$(cat "$T/hub/lane.calls")" == "lane --fleet main --state live" ]] &&
  pass "a row younger than LANE_BOX_ROW_S (300 s): one read, no write" || fail "rate limit: $(cat "$T/hub/lane.calls")"
# CI busy (owner HUM-10, t1 f67e3656): a runner job starting or ending
# rewrites the young row at once; the same count waits for the rate limit
: >"$T/hub/lane.calls"; CI_JOBS_CMD="echo 2" post >/dev/null
[[ "$(row)" == "live 0 mem_kb=6000000 ci=2 ws=- live=c-001,c-150" && "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 1 ]] &&
  pass "2 runner jobs start: the young row is rewritten at once with ci=2" || fail "ci start: $(row) / $(cat "$T/hub/lane.calls")"
: >"$T/hub/lane.calls"; CI_JOBS_CMD="echo 2" post >/dev/null
[[ "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 0 ]] &&
  pass "control: the same 2 jobs on the next tick: no write" || fail "ci same: $(cat "$T/hub/lane.calls")"
: >"$T/hub/lane.calls"; post >/dev/null
[[ "$(row)" == "live 0 mem_kb=6000000 ws=- live=c-001,c-150" && "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 1 ]] &&
  pass "the jobs end: rewritten at once, no ci= on an idle box" || fail "ci end: $(row) / $(cat "$T/hub/lane.calls")"
# the same tick compares the box's windows, processes and lanes (SPL-9721), on
# the rows it has just read; RED on master: no reading is written
mkdir -p "$T/noproc/1"; : >"$T/noproc/1/cmdline"
post LANE_PROC_ROOT="$T/noproc" LANE_PANE_PIDS_CMD=true LANE_ALERT_DIR="$T/cmp" >/dev/null 2>&1
jq -e '.windows == 2 and .procs == 0' "$T/cmp/lane-compare.sat.json" >/dev/null 2>&1 &&
  pass "the tick compares windows, processes and lanes" || fail "compare: $(cat "$T/cmp"/* 2>&1)"
post >/dev/null
# 1c. hw= (SPL-9075) ----------------------------------------------------------
# the cache the row's hw= comes from: <spool root>/.hwload/hwload.json
HWC="$T/spool/.hwload/hwload.json"; mkdir -p "${HWC%/*}"; HWNOW=$(date +%s)
hwline() { printf '{"hw_load_pct":%s,"cpu_pct":%s,"ram_pct":10,"psi_cpu_avg10":0.5,"psi_mem_avg10":0,"action":"%s","at":%s}\n' "$2" "$2" "$1" "$HWNOW"; }
hwline SCALE_UP 40 >"$HWC"; post >/dev/null
[[ "$(row)" == "live 0 mem_kb=6000000 ws=- hw=SCALE_UP:40@$HWNOW live=c-001,c-150" ]] &&
  pass "hw=: the row carries the cached SCALE_UP reading before live=" || fail "hw= SCALE_UP: $(row)"
hwline THROTTLE 90 >"$HWC"; : >"$T/hub/lane.calls"; post >/dev/null
[[ "$(row)" == "live 0 mem_kb=6000000 ws=- hw=THROTTLE:90@$HWNOW live=c-001,c-150" && "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 1 ]] &&
  pass "hw=: the action changes to THROTTLE: the young row (age 0 < LANE_BOX_ROW_S) is rewritten at once" ||
  fail "hw= republish: $(row) / $(cat "$T/hub/lane.calls")"
: >"$T/hub/lane.calls"; post >/dev/null
[[ "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 0 ]] &&
  pass "control: the same THROTTLE on the next tick: no write" || fail "hw= same: $(cat "$T/hub/lane.calls")"
# do_post_box_stats with cnf env.box.hwload on: a fresh reading first
cat >"$T/bin/hwload" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$HUB_DIR/hwload.calls"
echo '{"hw_load_pct":81,"cpu_pct":81,"ram_pct":10,"psi_cpu_avg10":2.5,"psi_mem_avg10":0,"action":"HOLD"}'
STUB
chmod +x "$T/bin/hwload"
printf 'env:\n  box:\n    hwload: {enabled: true, n: 1, every_s: 1}\n' >"$T/hwcnf.yaml"
rm -f "$HWC" "$T/hub/hwload.calls"; : >"$T/hub/lane.calls"
post PROJ_PATH=/x/csi-spl-orc APP_PATH=/x BOX_PICK_CNF="$T/hwcnf.yaml" HWLOAD_BIN="$T/bin/hwload" >/dev/null
[[ "$(cat "$T/hub/hwload.calls" 2>/dev/null)" == "-n 1 -every 1s -psi-mem-max 5 -psi-cpu-max 15" ]] &&
  jq -e '.action == "HOLD" and .hw_load_pct == 81 and (.at | type == "number")' "$HWC" >/dev/null 2>&1 &&
  pass "hwload on: the tick runs hwload with the cnf's marks and writes the cache" ||
  fail "hwload refresh: calls '$(cat "$T/hub/hwload.calls" 2>&1)' cache '$(cat "$HWC" 2>&1)'"
[[ "$(row)" =~ ^live\ 0\ mem_kb=6000000\ ws=-\ hw=HOLD:81@[0-9]+\ live=c-001,c-150$ && "$(grep -c -- '--agent BOX-0' "$T/hub/lane.calls")" == 1 ]] &&
  pass "hwload on: the posted BOX-0 row carries the fresh hw=HOLD:81 (THROTTLE before: rewritten at once)" || fail "hwload row: $(row) / $(cat "$T/hub/lane.calls")"
# SPL-9377: a THROTTLE by the cpu PSI mark alone is read again 30 s later and
# the second reading is published. The stub prints line N of $HUB_DIR/hwload.seq
# (";" = the lines of one run) on run N; the sleep is a stub that logs.
cat >"$T/bin/hwseq" <<'STUB'
#!/usr/bin/env bash
echo run >>"$HUB_DIR/hwload.calls"
l="$(sed -n "$(wc -l <"$HUB_DIR/hwload.calls")p" "$HUB_DIR/hwload.seq")"
[[ -n "$l" ]] || { echo "hwload: no reading" >&2; exit 1; }
tr ';' '\n' <<<"$l"
STUB
cat >"$T/bin/nap" <<'STUB'
#!/usr/bin/env bash
echo "nap $1 cache=$([[ -e "$HWC" ]] && echo yes || echo no)" >>"$HUB_DIR/hwload.naps"
STUB
chmod +x "$T/bin/hwseq" "$T/bin/nap"
psi() { printf '{"hw_load_pct":%s,"cpu_pct":%s,"ram_pct":18.5,"psi_cpu_avg10":%s,"psi_mem_avg10":%s,"action":"%s"}' "$2" "$3" "$4" "$5" "$1"; }
SPIKE="$(psi THROTTLE 86 9.9 15.4 0)"; CALM="$(psi SCALE_UP 18.5 9.9 0.4 0)"
recheck() {  # NAME WANT_HW_SCOPE WANT_RUNS WANT_NAPS READING...
  local name="$1" want="$2" runs="$3" naps="$4" got; shift 4
  rm -f "$HWC" "$T/hub/hwload.calls" "$T/hub/hwload.naps"; printf '%s\n' "$@" >"$T/hub/hwload.seq"
  post LANE_BOX_ROW_S=0 HWC="$HWC" PROJ_PATH=/x/csi-spl-orc APP_PATH=/x BOX_PICK_CNF="$T/hwcnf.yaml" HWLOAD_BIN="$T/bin/hwseq" HWLOAD_SLEEP_CMD="$T/bin/nap" >/dev/null 2>&1
  got="$(row | sed -E 's/^.*mem_kb=6000000 ws=- ?//; s/@[0-9]+//; s/ ?live=.*//') runs=$(wc -l <"$T/hub/hwload.calls") naps=$(paste -sd, "$T/hub/hwload.naps" 2>/dev/null)"
  [[ "$got" == "$want runs=$runs naps=$naps" ]] && pass "recheck: $name" || fail "recheck: $name: got '$got'"
}
NAP="nap 30 cache=no"
recheck "one cpu spike, then calm: the calm reading is published, the spike never cached" "hw=SCALE_UP:18.5" 2 "$NAP" "$SPIKE" "$CALM"
recheck "two readings over the cpu mark: THROTTLE, naming the mark" "hw=THROTTLE:86 hwby=cpu:16.2>15" 2 "$NAP" "$SPIKE" "$(psi THROTTLE 86 9.9 16.2 0)"
recheck "a memory stall is published at once" "hw=THROTTLE:86 hwby=mem:9.1>5" 1 "" "$(psi THROTTLE 86 9.9 0.4 9.1)" "$CALM"
recheck "memory and cpu over their marks: at once" "hw=THROTTLE:86 hwby=mem:9.1>5,cpu:15.4>15" 1 "" "$(psi THROTTLE 86 9.9 15.4 9.1)" "$CALM"
recheck "a load over 85: at once" "hw=THROTTLE:92" 1 "" "$(psi THROTTLE 92 92 0.4 0)" "$CALM"
recheck "a cpu stall over a smoothed load of 72 (80, 80, 53.3), hidden by the 86: at once" "hw=THROTTLE:86 hwby=cpu:15.4>15" 1 "" \
  "$(psi HOLD 80 80 1 0);$(psi HOLD 80 80 1 0);$(psi THROTTLE 86 53.3 15.4 0)" "$CALM"
recheck "a smoothed load of 59 (50, 80, 60) with one reading over 70: read again" "hw=SCALE_UP:18.5" 2 "$NAP" \
  "$(psi SCALE_UP 50 50 1 0);$(psi SCALE_UP 59 80 1 0);$(psi THROTTLE 86 60 15.4 0)" "$CALM"
recheck "the second reading fails: the first is published" "hw=THROTTLE:86 hwby=cpu:15.4>15" 2 "$NAP" "$SPIKE"
# back to no reading: hw= leaves the row at once (the cases below read it)
rm -f "$HWC"; post >/dev/null
[[ "$(row)" == "live 0 mem_kb=6000000 ws=- live=c-001,c-150" ]] && pass "no reading: hw= leaves the row" || fail "hw= gone: $(row)"
# the other box: pc, whose lease.conf ranks sat, so sat has a header line
mkdir -p "$T/pc/dispatch"; printf 'LEASE_PRIORITY=pc,sat\n' >"$T/pc/dispatch/lease.conf"
pcmap() {
  env SPOOL_ROOT="$T/pc" SPOOL_DESK_BOX=pc LANE_FLEET=main LANE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" \
    LANE_PANES_CMD=false LANE_REPO_DIRS="$T/none" bash -c '
    set -uo pipefail
    do_log() { :; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    do_spl_lane_map' | grep '^BOX sat'
}
age_row() { jq -c --argjson a "$1" '.lanes |= map(if .agent_id == "BOX-0" then .age_s = $a else . end)' "$T/hub/lanes.json" >"$T/l.new" && mv "$T/l.new" "$T/hub/lanes.json"; }
age_row 4000
out="$(pcmap)"
[[ "$out" == "BOX sat  busy 0  seats 0  mem ?  (no live row)" ]] &&
  pass "measure: sat spawned nothing for 4000 s (> LANE_BOX_ROW_MAX_S 3600), pc reads it '(no live row)'" || fail "aged row on pc: $out"
post POST_PRE='spl_lane_box_refresh() { :; }' >/dev/null
out="$(pcmap)"
[[ "$out" == *"(no live row)" ]] && pass "control: a tick without the refresh leaves sat '(no live row)' on pc" || fail "control: $out"
post >/dev/null
out="$(pcmap)"
[[ "$out" == "BOX sat  busy 1  seats 1  mem 5.7G" && "$(row)" == "live 0 "* ]] &&
  pass "one tick later, no spawn: pc reads sat live (busy 1, seats 1, mem 5.7G)" || fail "after tick: $out / $(row)"
# SPL-9286: every row of prd fleet main is over the CLI's 1 MiB frame, so a
# list without --state live is cut (LANE_CUT=1); the refresh reads live rows.
# RED CONTROL (origin/master 4d3a36dc38, the read with no filter): the read
# fails and the row stays 4000 s old.
age_row 4000
post LANE_CUT=1 >/dev/null
[[ "$(row)" == "live 0 "* ]] &&
  pass "an unfiltered list is cut (over 1 MiB): the refresh reads --state live and rewrites the aged row" || fail "cut read: $(row)"
age_row 4000; : >"$T/hub/calls"
out="$(post LANE_DOWN=1)"; rc=$?
[[ $rc -eq 0 && "$(wc -l <"$T/hub/calls")" -eq 1 && "$(row)" == "live 4000 "* ]] &&
  pass "the lane read fails: the sample still goes, exit 0, the row is left as it was" || fail "lane down (rc=$rc): $out / $(row)"
: >"$T/hub/lane.calls"
post LANE_PANES_CMD=false >/dev/null
[[ ! -s "$T/hub/lane.calls" ]] && pass "tmux unreadable: no lane call, no BOX-0 row made of nothing" || fail "no panes: $(cat "$T/hub/lane.calls")"

# 2. box-stats-cron.sh ---------------------------------------------------------
SH="$T/shared"
mkdir -p "$SH/csi-spl-orc/src/bash/scripts"
cp "$PROJ_ROOT/src/bash/scripts/box-stats-cron.sh" "$SH/csi-spl-orc/src/bash/scripts/"
printf '#!/usr/bin/env bash\necho "RUN $* in $PWD" >>"%s/run.calls"\nexit "${RUN_RC:-0}"\n' "$T" >"$SH/csi-spl-orc/run"
chmod +x "$SH/csi-spl-orc/run" "$SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh"
# the script's clock and sleep, first on its PATH: second $FAKE_SEC of the
# minute, and a sleep that only logs, so no case below waits for real
mkdir -p "$T/clock"
printf '#!/bin/bash\n[ "$*" = +%%S ] && { echo "${FAKE_SEC-30}"; exit 0; }\nPATH=/usr/bin:/bin exec date "$@"\n' >"$T/clock/date"
printf '#!/bin/bash\necho "sleep $*" >>"%s/run.calls"\n' "$T" >"$T/clock/sleep"
chmod +x "$T/clock/date" "$T/clock/sleep"
export BOX_STATS_CRON_PATH_EXTRA="$T/clock"
out="$(bash "$SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(cat "$T/run.calls")" == "RUN -a do_post_box_stats in $SH/csi-spl-orc" ]] &&
  pass "the cron script runs do_post_box_stats in its own checkout" || fail "cron run (rc=$rc): $out / $(cat "$T/run.calls" 2>&1)"
out="$(RUN_RC=1 bash "$SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL box stats sample rc=1"* ]] && pass "a failed post: exit 1, one FAIL line in the log" || fail "cron fail (rc=$rc): $out"
out="$(bash "$SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" --check-tools 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK every tool"* ]] && pass "--check-tools: every tool resolves" || fail "check-tools (rc=$rc): $out"
out="$(BOX_STATS_CRON_TOOLS="jq no-such-tool-x" bash "$SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 3 && "$out" == *"no-such-tool-x"* ]] && pass "a missing tool: exit 3 naming it" || fail "missing tool (rc=$rc): $out"
WT="$T/csi-spl-wt/c-999"; mkdir -p "$WT"; cp -r "$SH/csi-spl-orc" "$WT/"
out="$(bash "$WT/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 2 && "$out" == *"agent worktree"* ]] && pass "an agent worktree is refused (it is deleted when its agent ends)" || fail "worktree (rc=$rc): $out"

# 2b. the wait until second 30 (SPL-9595) --------------------------------------
at() {  # SECOND [ARGS...]: one run at that second -> its sleeps and runs, in order
  : >"$T/run.calls"
  FAKE_SEC="$1" bash "$SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" "${@:2}" >"$T/at.out" 2>&1; rc=$?
  cut -d' ' -f1,2 "$T/run.calls" | paste -sd, -
}
for c in 00:30 03:27 08:22 09:21 29:1; do
  out="$(at "${c%:*}")"
  [[ "$out" == "sleep ${c#*:},RUN -a" ]] && pass "second ${c%:*}: waits ${c#*:} s, then takes the sample" || fail "second ${c%:*}: $out / $(cat "$T/at.out")"
done
for c in 30 45 59 "" x; do
  out="$(at "$c")"
  [[ "$out" == "RUN -a" ]] && pass "second '$c': no wait, one sample" || fail "second '$c': $out / $(cat "$T/at.out")"
done
out="$(at 03 --check-tools)"
[[ -z "$out" && "$(cat "$T/at.out")" == *"OK every tool"* ]] && pass "--check-tools at second 3: no wait, no sample" || fail "check-tools at 3: $out / $(cat "$T/at.out")"
: >"$T/run.calls"
FAKE_SEC=03 bash "$WT/csi-spl-orc/src/bash/scripts/box-stats-cron.sh" >/dev/null 2>&1; rc=$?
[[ $rc -eq 2 && ! -s "$T/run.calls" ]] && pass "a refused worktree at second 3: refused at once" || fail "worktree at 3 (rc=$rc): $(cat "$T/run.calls")"
unset BOX_STATS_CRON_PATH_EXTRA

# 3. do_setup_box_stats_cron ---------------------------------------------------
printf '#!/usr/bin/env bash\nif [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi\ncp "$1" "$FAKE_CRONTAB"\n' >"$T/bin/crontab"
chmod +x "$T/bin/crontab"
printf '%s\n' '# keep me' '*/3 * * * * /x/desk-reconcile-cron.sh >> /l/cron.out 2>&1 # csi-spl:desk-reconcile' >"$T/crontab"
cp "$T/crontab" "$T/crontab.orig"
setup() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" SPL_ORG_APP=csi-spl \
    DESK_CRON_SRC="$SH" BOX_STATS_CRON_LOG_DIR="$T/log" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "'"$PROJ_ROOT"'/src/bash/run/setup-box-stats-cron.func.sh"
    do_setup_box_stats_cron'
}
want="*/5 * * * * $SH/csi-spl-orc/src/bash/scripts/cron-no-stack.sh $T/log/cron.lock $SH/csi-spl-orc/src/bash/scripts/box-stats-cron.sh >> $T/log/cron.out 2>&1 # csi-spl:box-stats"
out="$(setup)"; rc=$?
[[ $rc -eq 0 && "$out" == *"DRY_RUN nothing was touched"* && "$out" == *"+$want"* ]] && cmp -s "$T/crontab" "$T/crontab.orig" &&
  pass "dry run: prints the diff with the */5 line, writes nothing" || fail "dry run (rc=$rc): $out"
# no BOX_STATS_CRON_LOG_DIR: the default dir is spl_var_app_subdir's $SPL_VAR_APP_DIR/box-stats;
# the trailing `env -u` drops the override setup() sets. A dry run creates nothing there.
wantv="${want//"$T/log"/$T/var/box-stats}"
out="$(setup SPL_VAR_APP_DIR="$T/var" env -u BOX_STATS_CRON_LOG_DIR)"; rc=$?
[[ $rc -eq 0 && "$out" == *"+$wantv"* && ! -e "$T/var" ]] && cmp -s "$T/crontab" "$T/crontab.orig" &&
  pass "no BOX_STATS_CRON_LOG_DIR: its lock and cron.out under \$SPL_VAR_APP_DIR/box-stats, nothing created" || fail "default log dir (rc=$rc): $out"
out="$(setup BOX_STATS_CRON_ACTION=check)"; rc=$?
[[ $rc -eq 1 && "$out" == *"NOT installed"* ]] && pass "check before install: FAIL, exit 1" || fail "check none (rc=$rc): $out"
out="$(setup DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$(grep -c 'csi-spl:box-stats$' "$T/crontab")" -eq 1 && "$(grep -F -x -c "$want" "$T/crontab")" -eq 1 && -d "$T/log" ]] &&
  pass "install: ONE line, */5, the self-updating source's script, tagged csi-spl:box-stats" || fail "install (rc=$rc): $out / $(cat "$T/crontab")"
[[ "$(head -2 "$T/crontab")" == "$(cat "$T/crontab.orig")" ]] && pass "every other line is kept byte for byte" || fail "kept: $(cat "$T/crontab")"
cp "$T/crontab" "$T/crontab.1"
setup DRY_RUN=0 >/dev/null
cmp -s "$T/crontab" "$T/crontab.1" && pass "a re-install changes no byte (idempotent)" || fail "reinstall: $(diff "$T/crontab.1" "$T/crontab")"
out="$(setup BOX_STATS_CRON_ACTION=check)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK the box-stats cron is installed"* ]] && pass "check after install: OK" || fail "check (rc=$rc): $out"
out="$(setup DRY_RUN=0 BOX_STATS_CRON_ACTION=remove)"; rc=$?
cmp -s "$T/crontab" "$T/crontab.orig" && [[ $rc -eq 0 ]] && pass "remove takes only its own line" || fail "remove (rc=$rc): $(cat "$T/crontab")"
out="$(setup DESK_CRON_SRC="$WT" DRY_RUN=0)"; rc=$?
[[ $rc -eq 1 && "$out" == *"agent worktree"* ]] && cmp -s "$T/crontab" "$T/crontab.orig" && pass "a worktree source is refused, nothing written" || fail "wt src (rc=$rc): $out"
for bad in BOX_STATS_CRON_EVERY=0 BOX_STATS_CRON_EVERY=60 BOX_STATS_CRON_OFFSET=5 BOX_STATS_CRON_ACTION=nuke DRY_RUN=2; do
  out="$(setup "$bad")"; rc=$?
  [[ $rc -eq 1 && "$out" == FATAL* ]] || fail "$bad accepted (rc=$rc): $out"
done
cmp -s "$T/crontab" "$T/crontab.orig" && pass "bad EVERY / OFFSET / ACTION / DRY_RUN are refused, nothing written" || fail "bad settings wrote"

# 3b. the dev line (SPL-9250) --------------------------------------------------
B="$SH/csi-spl-orc/src/bash/scripts"
wantd="*/5 * * * * LANE_ENV=dev BOX_STATS_CPU_STATE=$T/log/dev/cpu-state.json $B/cron-no-stack.sh $T/log/dev/cron.lock $B/box-stats-cron.sh >> $T/log/dev/cron.out 2>&1 # csi-spl:box-stats-dev"
setup DRY_RUN=0 >/dev/null
setup DRY_RUN=0 BOX_STATS_CRON_ENV=prd >/dev/null
[[ "$(tail -n +3 "$T/crontab")" == "$want" ]] && pass "BOX_STATS_CRON_ENV unset or prd: the default line, byte for byte" || fail "default line: $(cat "$T/crontab")"
cp "$T/crontab" "$T/crontab.prd"
out="$(setup BOX_STATS_CRON_ENV=dev BOX_STATS_CRON_ACTION=check)"; rc=$?
[[ $rc -eq 1 && "$out" == *"no line tagged csi-spl:box-stats-dev"* ]] && pass "check dev: the default line does not count as the dev one" || fail "check dev none (rc=$rc): $out"
out="$(setup DRY_RUN=0 BOX_STATS_CRON_ENV=dev)"; rc=$?
setup DRY_RUN=0 BOX_STATS_CRON_ENV=dev >/dev/null
[[ $rc -eq 0 && "$(cat "$T/crontab")" == "$(cat "$T/crontab.prd"; echo "$wantd")" && -d "$T/log/dev" ]] &&
  pass "dev installed twice: one box-stats-dev line, every other line kept" || fail "dev install (rc=$rc): $out / $(cat "$T/crontab")"
cp "$T/crontab" "$T/crontab.both"
setup DRY_RUN=0 BOX_STATS_CRON_ACTION=remove >/dev/null
[[ "$(cat "$T/crontab")" == "$(cat "$T/crontab.orig"; echo "$wantd")" ]] && pass "remove of the default line keeps the dev line" || fail "remove default: $(cat "$T/crontab")"
cp "$T/crontab.both" "$T/crontab"
setup DRY_RUN=0 BOX_STATS_CRON_ENV=dev BOX_STATS_CRON_ACTION=remove >/dev/null
cmp -s "$T/crontab" "$T/crontab.prd" && pass "remove dev keeps the default line" || fail "remove dev: $(cat "$T/crontab")"
bad=0
for v in self DEV 'dev x' 'dev|prd'; do
  out="$(setup DRY_RUN=0 BOX_STATS_CRON_ENV="$v")"; rc=$?
  [[ $rc -eq 1 && "$out" == "FATAL BOX_STATS_CRON_ENV"* ]] || { bad=1; fail "BOX_STATS_CRON_ENV='$v' accepted (rc=$rc): $out"; }
done
cmp -s "$T/crontab" "$T/crontab.prd" && [[ $bad -eq 0 ]] && pass "a bad BOX_STATS_CRON_ENV: FATAL, no crontab write" || fail "bad env wrote: $(cat "$T/crontab")"
: >"$T/run.calls"
out="$(LANE_ENV=self bash "$B/box-stats-cron.sh" 2>&1)"; rc=$?
[[ $rc -eq 2 && "$out" == *"FATAL LANE_ENV"* && ! -s "$T/run.calls" ]] && pass "the cron script refuses a LANE_ENV other than dev or prd" || fail "script LANE_ENV (rc=$rc): $out"
# the installed line's own command, through the real wrapper and script, into
# the real do_post_box_stats: ./run sources it, the hub stub records LANE_ENV
E2E="$T/e2e"; mkdir -p "$E2E/spool/dispatch"
cp "$PROJ_ROOT/src/bash/scripts/cron-no-stack.sh" "$B/"
printf 'LEASE_FLEET=main\nLEASE_ENV=prd\n' >"$E2E/spool/dispatch/lease.conf"
printf '#!/usr/bin/env bash\n[ "$1" = box-stats ] && echo "$LANE_ENV" >>"%s/env"\nexec "%s/bin/hub" "$@"\n' "$E2E" "$T" >"$E2E/hub"
cat >"$E2E/run" <<STUB
#!/usr/bin/env bash
[ "\$*" = "-a do_post_box_stats" ] || exit 9
set -uo pipefail
do_log() { echo "\$*"; }
source "$PROJ_ROOT/src/bash/run/post-box-stats.func.sh"
do_post_box_stats; rc=\$?
echo "\$LANE_ENV" >>"$E2E/lane_env"
exit \$rc
STUB
chmod +x "$E2E/hub" "$E2E/run"
cp "$SH/csi-spl-orc/run" "$E2E/run.orig"; cp "$E2E/run" "$SH/csi-spl-orc/run"
tick() {  # TAG: run that line's command as cron would
  local cmd; cmd="$(grep "# csi-spl:$1\$" "$T/crontab" | cut -d' ' -f6-)"
  [[ -n "$cmd" ]] || return 9
  rm -f "$E2E/env" "$E2E/lane_env" "$T/hub/sample.cpu-state"
  env -u PROJ_PATH -u LANE_ENV -u BOX_STATS_CPU_STATE SPOOL_ROOT="$E2E/spool" SPOOL_DESK_BOX=sat LANE_CI_CMD="echo 0" LANE_HUB_CMD="$E2E/hub" HUB_DIR="$T/hub" \
    LANE_BOX_SPOOL_CMD="$T/bin/boxspool" SPL_VAR_APP_DIR="$T/avar" CRON_NO_STACK_ALERT_SEND_BIN=none \
    LANE_LOADAVG="$T/loadavg" LANE_MEMINFO="$T/meminfo" LANE_NPROC=8 LANE_PANES_CMD="cat $T/panes" LANE_DF_CMD="cat $T/df" \
    SPOOL_VENDOR_CLIS_CMD=false LANE_VENDOR_FACTS_CMD="echo []" /bin/sh -c "$cmd"
}
mkdir -p "$T/log"
setup DRY_RUN=0 BOX_STATS_CRON_ENV=dev >/dev/null
tick box-stats-dev; rc=$?
[[ $rc -eq 0 && "$(cat "$E2E/env" 2>&1)" == dev && "$(cat "$E2E/lane_env" 2>&1)" == dev && "$(cat "$T/hub/sample.cpu-state")" == "$T/log/dev/cpu-state.json" ]] &&
  pass "the dev line's run posts with LANE_ENV=dev over a prd lease.conf, on its own CPU state" || fail "dev tick (rc=$rc): $(cat "$E2E/env" "$E2E/lane_env" "$T/hub/sample.cpu-state" "$T/log/dev/cron.out" 2>&1)"
tick box-stats; rc=$?
[[ $rc -eq 0 && "$(cat "$E2E/lane_env" 2>&1)" == prd && "$(cat "$T/hub/sample.cpu-state")" == "$T/avar/box-stats/cpu-state.json" ]] &&
  pass "the default line's run still takes lease.conf's env and the usual CPU state" || fail "default tick (rc=$rc): $(cat "$E2E/lane_env" "$T/hub/sample.cpu-state" "$T/log/cron.out" 2>&1)"
cp "$E2E/run.orig" "$SH/csi-spl-orc/run"; rm "$B/cron-no-stack.sh"
cp "$T/crontab.orig" "$T/crontab"

# 4. _spl_simple_cron_apply (r02-02 one copy) ----------------------------------
out="$(setup BOX_STATS_CRON_ACTION=check)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL the box-stats cron is NOT installed (no line tagged csi-spl:box-stats): the hub gets no regular samples of this box"* ]] &&
  pass "4. box-stats check-missing keeps exact label and suffix" || fail "4. box miss (rc=$rc): $out"
out="$(setup DRY_RUN=0)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK the box-stats cron posts a sample every 5m as the box user:"* ]] &&
  pass "4. box-stats install keeps exact ok_msg" || fail "4. box ok (rc=$rc): $out"
setup DRY_RUN=0 BOX_STATS_CRON_ACTION=remove >/dev/null
printf '#!/bin/sh\n' >"$T/demo.sh"; chmod +x "$T/demo.sh"
out="$(env PROJ_ROOT="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" T="$T" DRY_RUN=0 bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }
  source "$PROJ_ROOT/src/bash/run/setup-box-stats-cron.func.sh"
  _spl_simple_cron_apply check "csi-spl:demo" "$T" master "$T/demo.sh" "$T/dlog" "* * * * * $T/demo.sh # csi-spl:demo" "demo" "ticks every 1m" ": no demo"
  echo "rc1=$?"
  _spl_simple_cron_apply install "csi-spl:demo" "$T" master "$T/demo.sh" "$T/dlog" "* * * * * $T/demo.sh # csi-spl:demo" "demo" "ticks every 1m" ": no demo"
  echo "rc2=$?"
  _spl_simple_cron_apply check "csi-spl:demo" "$T" master "$T/demo.sh" "$T/dlog" "* * * * * $T/demo.sh # csi-spl:demo" "demo" "ticks every 1m" ": no demo"
  echo "rc3=$?"
  _spl_simple_cron_apply remove "csi-spl:demo" "$T" master "$T/demo.sh" "$T/dlog" "* * * * * $T/demo.sh # csi-spl:demo" "demo" "ticks every 1m" ": no demo"
  echo "rc4=$?"' 2>&1)"
[[ "$out" == *"FAIL the demo cron is NOT installed (no line tagged csi-spl:demo): no demo"* && "$out" == *"rc1=1"* \
  && "$out" == *"OK the demo cron ticks every 1m:"* && "$out" == *"rc2=0"* \
  && "$out" == *"OK the demo cron is installed and its script is executable"* && "$out" == *"rc3=0"* \
  && "$out" == *"OK the demo cron is out of the crontab"* && "$out" == *"rc4=0"* ]] &&
  cmp -s "$T/crontab" "$T/crontab.orig" &&
  pass "4. _spl_simple_cron_apply handles check-missing, install, check-ok and remove directly" || fail "4. apply direct: $out"
bs_f="$PROJ_ROOT/src/bash/run/setup-box-stats-cron.func.sh"
dh_f="$PROJ_ROOT/src/bash/run/check-disk-headroom-install-cron.func.sh"
gc_f="$PROJ_ROOT/src/bash/run/setup-go-cache-prune-cron.func.sh"
[[ "$(grep -c "the crontab does not read back what was written" "$bs_f")" -eq 1 && "$(grep -c "_spl_simple_cron_apply " "$bs_f")" -ge 1 ]] &&
  pass "4. one copy: setup-box-stats-cron.func.sh defines and calls _spl_simple_cron_apply once" || fail "4. box one copy"
for sib in "$dh_f" "$gc_f"; do
  own="$(grep -nE "the crontab does not read back what was written|is installed and its script is executable|OK DRY_RUN nothing was touched" "$sib" || true)"
  [[ -z "$own" ]] && grep -q "_spl_simple_cron_apply " "$sib" &&
    pass "4. one copy: $(basename "$sib") delegates apply to _spl_simple_cron_apply" || fail "4. one copy $(basename "$sib"): own=[$own]"
done
printf '#!/bin/sh\n' >"$SH/csi-spl-orc/src/bash/scripts/check-disk-headroom.sh"
printf '#!/bin/sh\n' >"$SH/csi-spl-orc/src/bash/scripts/prune-go-build-cache-cron.sh"
chmod +x "$SH/csi-spl-orc/src/bash/scripts/check-disk-headroom.sh" "$SH/csi-spl-orc/src/bash/scripts/prune-go-build-cache-cron.sh"
out="$(env PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" DISK_HEADROOM_CRON_LOG_DIR="$T/log-dh" DISK_HEADROOM_CRON_ACTION=check bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/check-disk-headroom-install-cron.func.sh"
  do_check_disk_headroom_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL the disk headroom cron is NOT installed (no line tagged csi-spl:disk-headroom): a filling disk warns nobody"* && "$out" != *"command not found"* ]] &&
  pass "4. lazy load: check-disk-headroom-install-cron.func.sh loads _spl_simple_cron_apply standalone" || fail "4. lazy dh (rc=$rc): $out"
out="$(env PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" GO_CACHE_CRON_LOG_DIR="$T/log-gc" GO_CACHE_CRON_ACTION=check bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/setup-go-cache-prune-cron.func.sh"
  do_setup_go_cache_prune_cron' 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL the go-cache prune cron is NOT installed (no line tagged csi-spl:go-cache-prune)"* && "$out" != *"command not found"* ]] &&
  pass "4. lazy load: setup-go-cache-prune-cron.func.sh loads _spl_simple_cron_apply standalone" || fail "4. lazy gc (rc=$rc): $out"

# 5. _spl_simple_cron_apply empty noun and wave-3 delegation (r04-02 one copy) --
out="$(env PROJ_ROOT="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" T="$T" DRY_RUN=0 bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }
  source "$PROJ_ROOT/src/bash/run/setup-box-stats-cron.func.sh"
  _spl_simple_cron_apply check "csi-spl:widget" "$T" master "$T/demo.sh" "$T/wlog" "* * * * * $T/demo.sh # csi-spl:widget" "widget" "runs every 1m" ": no widget" ""
  echo "rc1=$?"
  _spl_simple_cron_apply install "csi-spl:widget" "$T" master "$T/demo.sh" "$T/wlog" "* * * * * $T/demo.sh # csi-spl:widget" "widget" "runs every 1m" ": no widget" ""
  echo "rc2=$?"
  _spl_simple_cron_apply check "csi-spl:widget" "$T" master "$T/demo.sh" "$T/wlog" "* * * * * $T/demo.sh # csi-spl:widget" "widget" "runs every 1m" ": no widget" ""
  echo "rc3=$?"
  _spl_simple_cron_apply remove "csi-spl:widget" "$T" master "$T/demo.sh" "$T/wlog" "* * * * * $T/demo.sh # csi-spl:widget" "widget" "runs every 1m" ": no widget" ""
  echo "rc4=$?"' 2>&1)"
[[ "$out" == *"FAIL the widget is NOT installed (no line tagged csi-spl:widget): no widget"* && "$out" == *"rc1=1"* \
  && "$out" == *"OK the widget runs every 1m:"* && "$out" == *"rc2=0"* \
  && "$out" == *"OK the widget is installed and its script is executable"* && "$out" == *"rc3=0"* \
  && "$out" == *"OK the widget is out of the crontab"* && "$out" == *"rc4=0"* \
  && "$out" != *"widget cron"* ]] &&
  cmp -s "$T/crontab" "$T/crontab.orig" &&
  pass "5. _spl_simple_cron_apply empty noun omits ' cron' across check, install and remove" || fail "5. empty noun: $out"

sr_f="$PROJ_ROOT/src/bash/run/spl-spawn-remote-install-cron.func.sh"
us_f="$PROJ_ROOT/src/bash/run/spl-unanswered-sweep-install-cron.func.sh"
dp_f="$PROJ_ROOT/src/bash/run/spl-workspace-delivery-probe-install-cron.func.sh"
for sib in "$sr_f" "$us_f" "$dp_f"; do
  own="$(grep -nE "the crontab does not read back what was written|is installed and its script is executable|OK DRY_RUN nothing was touched" "$sib" || true)"
  [[ -z "$own" ]] && grep -q "_spl_simple_cron_apply " "$sib" &&
    pass "5. one copy: $(basename "$sib") delegates apply to _spl_simple_cron_apply" || fail "5. one copy $(basename "$sib"): own=[$own]"
done

mkdir -p "$SH/csi-spl-orc/src/bash/features/spawn-agents/scripts"
printf '#!/bin/sh\n' >"$SH/csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-remote.sh"
printf '#!/bin/sh\n' >"$SH/csi-spl-orc/src/bash/scripts/unanswered-sweep-cron.sh"
printf '#!/bin/sh\n' >"$SH/csi-spl-orc/src/bash/scripts/workspace-delivery-probe-cron.sh"
chmod +x "$SH/csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-remote.sh" \
  "$SH/csi-spl-orc/src/bash/scripts/unanswered-sweep-cron.sh" \
  "$SH/csi-spl-orc/src/bash/scripts/workspace-delivery-probe-cron.sh"
printf '%s\n' '# keep me' >"$T/crontab.s5"

out="$(env -u CRON_REMOVE -u SPAWN_REMOTE_CRON_ACTION PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab.s5" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" SPAWN_REMOTE_CRON_LOG_DIR="$T/log-sr" SPAWN_REMOTE_CRON_ACTION=check bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-spawn-remote-install-cron.func.sh"
  do_spl_spawn_remote_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL the spawn receiver is NOT installed (no line tagged csi-spl:spawn-remote): spawn requests to this box wait for ever"* && "$out" != *"command not found"* ]] &&
  pass "5. lazy load: spl-spawn-remote-install-cron.func.sh loads _spl_simple_cron_apply standalone" || fail "5. lazy sr (rc=$rc): $out"

out="$(env -u CRON_REMOVE -u SPAWN_REMOTE_CRON_ACTION PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab.s5" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" SPAWN_REMOTE_CRON_LOG_DIR="$T/log-sr" DRY_RUN=0 bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-spawn-remote-install-cron.func.sh"
  do_spl_spawn_remote_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK the spawn receiver runs every minute as the box user:"* ]] &&
  pass "5. spawn receiver install keeps exact ok_msg" || fail "5. sr ok (rc=$rc): $out"

out="$(env -u ENV -u SWEEP_CRON_ACTION -u SWEEP_CRON_EVERY -u SWEEP_CRON_OFFSET -u SWEEP_CRON_MIN_AGE -u SWEEP_CRON_ESCALATE_AGE PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab.s5" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" SWEEP_CRON_LOG_DIR="$T/log-us" SWEEP_CRON_ACTION=check bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep-install-cron.func.sh"
  do_spl_unanswered_sweep_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL the unanswered sweep is NOT installed (no line tagged csi-spl:unanswered-sweep): a missed human post is never looked at again"* && "$out" != *"command not found"* ]] &&
  pass "5. lazy load: spl-unanswered-sweep-install-cron.func.sh loads _spl_simple_cron_apply standalone" || fail "5. lazy us (rc=$rc): $out"

out="$(env -u ENV -u SWEEP_CRON_ACTION -u SWEEP_CRON_EVERY -u SWEEP_CRON_OFFSET -u SWEEP_CRON_MIN_AGE -u SWEEP_CRON_ESCALATE_AGE PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab.s5" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" SWEEP_CRON_LOG_DIR="$T/log-us" DRY_RUN=0 bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-unanswered-sweep-install-cron.func.sh"
  do_spl_unanswered_sweep_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK the unanswered sweep runs every 1m as the box user:"* ]] &&
  pass "5. unanswered sweep install keeps exact ok_msg" || fail "5. us ok (rc=$rc): $out"

out="$(env -u ENV -u PROBE_CRON_ACTION -u PROBE_CRON_EVERY -u PROBE_CRON_OFFSET -u PROBE_PRD_GO PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab.s5" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" PROBE_CRON_LOG_DIR="$T/log-dp" PROBE_CRON_ACTION=check bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-workspace-delivery-probe-install-cron.func.sh"
  do_spl_workspace_delivery_probe_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL the delivery probe is NOT installed (no line tagged csi-spl:delivery-probe-dev)"* && "$out" != *"command not found"* ]] &&
  pass "5. lazy load: spl-workspace-delivery-probe-install-cron.func.sh loads _spl_simple_cron_apply standalone" || fail "5. lazy dp (rc=$rc): $out"

out="$(env -u ENV -u PROBE_CRON_ACTION -u PROBE_CRON_EVERY -u PROBE_CRON_OFFSET -u PROBE_PRD_GO PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT" PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab.s5" SPL_ORG_APP=csi-spl \
  DESK_CRON_SRC="$SH" PROBE_CRON_LOG_DIR="$T/log-dp" DRY_RUN=0 bash -c '
  set -uo pipefail; do_log(){ printf "%s\n" "$*"; }; do_require_bin(){ return 0; }
  source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
  source "$PROJ_PATH/src/bash/run/spl-workspace-delivery-probe-install-cron.func.sh"
  do_spl_workspace_delivery_probe_install_cron' 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"OK the delivery probe runs every 10m as the box user:"* ]] &&
  pass "5. delivery probe install keeps exact ok_msg" || fail "5. dp ok (rc=$rc): $out"

echo
if [ "$fails" -eq 0 ]; then echo "box-stats-cron: all passed"; exit 0; fi
echo "box-stats-cron: $fails FAILED"; exit 1
