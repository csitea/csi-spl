#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fleet-wide lane map (CLE-77920, specs/058 G4 / N2):
#          do_spl_lane_map + do_spl_lane_put across TWO simulated machines.
#          Each machine has its own clone with lanes at <repo>-wt/<ID> and its
#          own desk box (SPOOL_DESK_BOX); the hub is a stub with the real
#          contract of `spool lane` (one row per agent, upsert, list).
#   1. CONTROL: no fleet - each machine's map is its own worktrees only, so
#      pc cannot see sat's lane (the G4 defect) and a write is a no-op
#   2. both machines write their lanes; EACH map shows BOTH, <id>@<box>
#   3. the collision check: a path sat owns -> exit 3 naming c-101@sat;
#      a parent / child path collides too; a disjoint path and the caller's
#      own lane do not. The table form prints ONLY the verdict: `free`, or
#      `<path> owned by <ID>@<box> <branch>` per overlap, never the map
#   4. a lane spawned before the map existed (local worktree, no hub row)
#      shows, src local, by default too (tmux unreadable: unsure is not hidden)
#   4b. SPL-9838: the default map shows every live row, however old, and no
#      footer; LANE_ALL=1 prints every row
#   4c. role seats and plain lanes days old, one id on two boxes: all shown,
#      by lane-map.sh too
#   5. exit-clean: done keeps the row's fields; the default map hides it,
#      LANE_DONE=1 (lane-map.sh --done) and LANE_ALL=1 show it, and it no
#      longer collides
#   6. the hub down: WARN, the map falls back to this machine's worktrees,
#      a put is exit 2
#   7. json output carries fleet, hub state and the rows
#   8. one id with a row on TWO boxes (an old box-desk row next to the renamed
#      one): done writes ONE box id, this machine's (the "sat box-desk" defect)
#   9. lane-map.sh: done for a role seat (c-001..c-003, a lease.conf id) is a
#      no-op that never calls the action; 9b: that check is send_role_seat
#      of spool-caller.inc.sh, its one copy, not a copy in lane-map.sh
#      (r93-01); a two-word box is refused client
#      side; CONTROL: a normal lane id's done still calls it; --check runs
#      the action --quiet (framework lines off stdout), a plain map does not
#  10. the BOX-0 load row: a machine that reads its panes publishes
#      `mem_kb=<n> live=<ids>` as BOX-0@<box>; the other machine's header
#      shows that mem and busy count; BOX-0 is never a lane (table, --all,
#      json, the collision check); CONTROL without panes nothing is written
#  11. an input above MAX_ARG_STRLEN (128 KiB): the same bytes as one
#      --argjson are "Argument list too long", and spl_lane_merge still
#      returns the row. Both the hub answer and the local rows are planted
#      that large, because either argument used to be one argv string
#  12. unknown scope: a free path while another build lane with a live pane
#      has `files: []` is exit 4, one `unknown: <ID>@<box> <branch> ...` line
#      per such lane and no `free`; an owned path stays exit 3 with no
#      unknown line; the empty lane itself, a seat, a lane with no pane and
#      a lane with files never count. CONTROL: the same rows with that pane
#      dead are `free`, exit 0, as before the check
#  13. a row's `dir/*` or `dir/**` is that directory: a file under it is
#      owned (exit 3), as under a plain `dir/` entry; a sibling dir is free.
#      CONTROL: the plain entry matched before this fix
#  14. an empty row whose worktree is on this box: its changed paths (a
#      commit not on origin/master, an uncommitted edit) are owned, exit 3
#      `(changed in its worktree; no files recorded)`; a clean worktree is
#      not unknown, a lane with no worktree here still is. That box's BOX-0
#      row says `clean=<ids>`, so the other box skips the clean lane and
#      still calls the dirty one unknown
#  15. the hub read retries (SPL-2180): a hub that drops one read answers on
#      the second try, the fleet map, no alert; a hub down every try (3) is
#      the local map opening with `LOCAL-ONLY:`, ONE #alerts note per box per
#      outage (SPL-5685: open until the hub answers, then edited to Cleared),
#      and the check exit 5 with no `free`. CONTROLS: the same check with the
#      hub up is free and clears the alert; the next outage is a new alert; an
#      epoch-only stamp from before, 15 min old, is posted again. RED on the
#      action before it: one read, no marker, no alert
#  15b. a read of every row is two tries of 10 s (SPL-10312): an answer that
#      needs 7 s arrives on try 2 when try 1 was cut; the live read keeps 3
#      tries of 7 s. When only the every-row read fails, its alert says the
#      check of the live lanes works; both down, or a live answer that is empty,
#      is the hub's alert. RED before it: cuts 10 5 5, LOCAL-ONLY
#  15c. DRY_RUN=1 posts, reopens and clears nothing and leaves the record as it
#      is; unset or 0 sends as before (SPL-10312). RED before it: one post
#  16. the cordon in the BOX-0 row (SPL-4380 W3): do_spl_box_cordon writes
#      its marker on the orch holder's box only, so that box's BOX-0 row
#      says `cordon=<box>:<until>` before live=, rewritten at once when it
#      changes, and the other box's json load reads it as
#      {"<box>": until}; CONTROL an expired marker is no cordon= and {}
#  17. a hub done row over a lane running here (SPL-5003): with a live pane the
#      local row replaces it, src local, the default map shows it and --check
#      reads its worktree (exit 3 on a changed path). CONTROLS: hub live + local
#      live is one row hub+local; hub done + no local is the done row, src hub;
#      a worktree with no pane, and an unreadable tmux, leave the done row (a
#      closed lane's worktree stays 24 h: no pane is no lane); a done row of
#      another box stays beside the local row. The rows that count are this
#      box's: done here or no row here, with the same id live on another box, is
#      still the local row and exit 3 (R7 W1); CONTROL live here, done there
#      stays hub+local. Another box reads only the done row, but this box's
#      BOX-0 row names the live pane: unknown, exit 4, not free (SPL-7785,
#      the known limit pinned here before)
#  18. what failed (SPL-4626, SPL-4631): a hub stub that prints an error and
#      exits 124 every try: each try's rc and error are in the log, and the
#      alert names them ("no complete answer ... in N s", last try timed out,
#      the error), inside parentheses the alert fold strips; a hub that
#      answers without a lane list says so. A spool that ignores the
#      timeout's TERM is killed 1 s later (`timeout -k 1` in spl_lane_desk_spool),
#      not after its own 20 s. RED on the action before it: the errors went
#      to /dev/null, the alert said "the hub did not answer", the kill waited
#  18b. a box with no DNS (SPL-5685): the real home-box stderr of 2026-11-13
#      16:39Z (`lookup <host> on [::1]:53`) reads "<box> offline, not the
#      hub" in each try's line, the LOCAL-ONLY line and the alert, which sends
#      no one to check the hub; 4 failed maps with gap 0 are ONE alert. RED on
#      the action before it: "failed, rc 1", "check the hub", 4 alerts
#  18c. the alert is cleared by the read that raised it (SPL-9379): a failed
#      every-row read (LANE_ALL=1), a live-only read that works and a second
#      failed every-row read are ONE alert, not cleared in between; the
#      complete every-row read clears it. The other way round too, and a
#      record with no scope line (from before) is cleared by any read. A read
#      cut by the CLI's frame limit posts nothing (the hub answered), is
#      logged on each try and stays LOCAL-ONLY, exit 5. RED on the action
#      before it: 2 alerts for the one outage, 1 for the cut frame
#  19. the read asks the live rows only (SPL-4630): the map's hub call carries
#      `--state live`, LANE_ALL=1's does not; a closed lane's worktree with a
#      dead pane, whose done row the live read no longer returns, is not in
#      the map, the running one is (RED without the merge's pane rule: the
#      closed one comes back live); the running lane's changed path is exit 3;
#      with tmux unreadable the same worktree stays in the map (src local:
#      unsure, as a lane spawned while the hub was down), and LANE_ALL=1
#      reads its done row, which wins as before: free
#  20. known limit, pinned (SPL-4630 R7 W2): a worktree with NO hub row at all
#      and a dead pane (spawned while the hub was down, or crashed before its
#      put) is dropped from the live map like a closed one, which only a done
#      row could tell apart; LANE_ALL=1 shows it, src local. --check reads its
#      changed path free with either read, as before SPL-4630 (a dead pane is
#      not busy, spl_lane_check), so the live read costs a map row, no verdict
#  21. the local rows fork one jq for all lanes (perf p7-02): 40 lane
#      worktrees plus two that are no lane (not an agent id, not under
#      <repo>-wt) are 40 rows from ONE jq call (a PATH shim counts them),
#      byte-identical to the per-row jq form it replaced. RED on the function
#      before it: 41 calls (one per lane, one to join them)
#  22. the worktree scan reads the repo tops once (perf p8-04): 12 lane
#      worktrees (clean, a commit, a staged, an untracked and an edited file)
#      plus one git cannot read, one with no worktree here and one row of
#      another box are at most 2 `rev-parse --git-common-dir` calls per scan
#      (a PATH shim counts them), and the JSON is byte-identical to the
#      scan it replaced, also one job at a time (LANE_WT_JOBS=1). RED on the
#      functions before it: 28 calls (two per row of this box)
#  25. a flapping alarm re-opens its post (SPL-10267): raise, clear, raise
#      inside LANE_ALERT_GAP_S is one post and edits; outside it, a new post;
#      no usable id, a failed edit, a clock gone back: a new post; a 4-line
#      record from before clears as before; the reopen keeps the scope rule;
#      a raise and a clear at once leave record and post agreeing. RED on
#      origin/master 66fd2ca481: post,clear,post
#  26. the cost, counted, never timed (SPL-10288): the hub reads that really
#      hang may ask for 6 s of cuts in all (23 before), and an interrupted
#      scan leaves none of its hung git stand-ins running
# Cases 21 to 23 have their own machines and run beside 24 and 25.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
# wait_event, pid_gone: the one bounded poll of the orc tests (spec 016)
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
T=$(mktemp -d)
export SPL_WS_BASE="$T/no-ws" SPL_FLEET_WS_BASE="$T/no-ws" # ws=-, whatever this box hosts (SPL-10382)
# never the box's live Claude login mode (SPL-5695, spl-claude-login.func.sh)
export LOGIN_STATE_DIR="$T/login-state"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/hub"

# The hub stub: one JSON file per fleet, {"lanes":[...]}, one row per
# <agent>@<box> as the hub keys it; the writing box is the caller's
# SPOOL_DESK_BOX, as the hub records it from the session. A --box that is not
# one box id is refused, as the hub's CheckFleetLane does.
cat >"$T/bin/hub" <<'STUB'
#!/usr/bin/env bash
# a map read (`lane --fleet F`, no --agent) is counted in $HUB_DIR/reads;
# HUB_FAIL_FIRST=<n> drops the first n of them, as a hub that blinked would
case " $* " in *" --agent "*) ;; " lane "*)
  echo read >>"$HUB_DIR/reads"
  if [ -n "${HUB_FAIL_FIRST:-}" ] && [ "$(wc -l <"$HUB_DIR/reads")" -le "$HUB_FAIL_FIRST" ]; then
    echo "dial: i/o timeout" >&2; exit 1
  fi
  # HUB_HANG_FIRST=<n>: the first n reads hang (exec: the timeout kills the
  # sleep itself, so no orphan holds the caller's pipe open)
  if [ -n "${HUB_HANG_FIRST:-}" ] && [ "$(wc -l <"$HUB_DIR/reads")" -le "$HUB_HANG_FIRST" ]; then
    exec sleep 60
  fi ;;
esac
[ "${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
[ "$1" = box-stats ] && { echo "the lane map posts no box stats: $*" >>"$HUB_DIR/stats.calls"; exit 1; }
shift
echo "$*" >>"$HUB_DIR/calls"
fleet="" agent="" box="" repo="" branch="" scope="" files="" topic="" issue="" origin="" state=live liststate=""
[ "${HUB_NO_ORIGIN_FLAG:-0}" = 1 ] && [[ " $* " == *" --origin-issue "* ]] && { echo "flag provided but not defined: -origin-issue" >&2; exit 2; }
while [ $# -gt 0 ]; do case "$1" in
  --fleet) fleet="$2";; --agent) agent="$2";; --box) box="$2";; --repo) repo="$2";; --branch) branch="$2";;
  --scope) scope="$2";; --files) files="$2";; --topic) topic="$2";; --issue) issue="$2";; --origin-issue) origin="$2";; --state) state="$2" liststate="$2";; esac; shift 2; done
f="$HUB_DIR/$fleet.json"; [ -s "$f" ] || echo '{"lanes":[]}' >"$f"
if [ -n "$agent" ]; then
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { echo "box must be the agent's desk box id" >&2; exit 1; }
  [ "${HUB_REQUIRE_LINKS:-0}" = 1 ] && [ -z "$topic" ] && { echo "spool: lane: topic is required (rdb 0264)" >&2; exit 2; }
  row="$(jq -n -c --arg a "$agent" --arg b "$box" --arg r "$repo" --arg br "$branch" --arg s "$scope" --arg fl "$files" \
    --arg t "$topic" --arg i "$issue" --arg o "$origin" --arg st "$state" --arg w "$SPOOL_DESK_BOX" \
    '{agent_id:$a, agent_box:$b, repo:$r, branch:$br, scope:$s, files:($fl | split(",") | map(select(length > 0))),
      topic:$t, issue_key:$i, origin_issue:$o, state:$st, writer_box:$w, age_s:0}')"
  jq -c --argjson row "$row" '.lanes = ([.lanes[] | select(.agent_id != $row.agent_id or .agent_box != $row.agent_box)] + [$row])' "$f" >"$f.new" && mv "$f.new" "$f"
  jq -c --arg f "$fleet" --argjson row "$row" '{fleet:$f, lanes:[$row]}' <<<'{}'
else
  # a list with --state answers that state's rows only, as the hub (SPL-4630)
  jq -c --arg f "$fleet" --arg st "$liststate" '{fleet:$f, lanes:[.lanes[] | select($st == "" or .state == $st)]}' "$f"
fi
STUB
chmod +x "$T/bin/hub"
# the stub under the per-try timeout, as spl_lane_spool runs the real spool;
# each try's cut goes to $HUB_DIR/cuts, so the hang cases assert the cut
# itself, not the action's wall time (which the box load stretches)
cat >"$T/bin/hub-timed" <<STUB
#!/usr/bin/env bash
echo "\${LANE_TIMEOUT:-30}" >>"\$HUB_DIR/cuts"
exec timeout "\${LANE_TIMEOUT:-30}" "$T/bin/hub" "\$@"
STUB
chmod +x "$T/bin/hub-timed"

# machine <name> <box>: a clone with an origin, and its spool root
machine() {
  local m="$1"
  git init -q --bare "$T/origin.git" 2>/dev/null
  git init -q "$T/$m/csi-spl" && git -C "$T/$m/csi-spl" -c user.email=t@example.com -c user.name=t commit -q --allow-empty -m init
  mkdir -p "$T/$m/spool"
}
# lane <machine> <id> <slug>: a worktree at <repo>-wt/<id>, as spawn-core makes
lane() { git -C "$T/$1/csi-spl" worktree add -q -b "$2-$3" "$T/$1/csi-spl-wt/$2" >/dev/null 2>&1; }

machine pc; machine sat
lane pc c-920 lane-map
lane sat c-101 lease-gate

# on <machine> <action> [env...]: run one action as that machine
on() {
  local m="$1" a="$2"; shift 2
  local box=box-desk; [[ "$m" == sat ]] && box=sat
  env PROJ_PATH="$T/$m/csi-spl" SPOOL_ROOT="$T/$m/spool" SPOOL_BOX_ENV="$T/$m/spool/box.env" SPOOL_DESK_BOX="$box" \
    LANE_REPO_DIRS="$T/$m/csi-spl" LANE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" LANE_PANES_CMD=false LANE_CI_CMD="echo 0" SPOOL_VENDOR_CLIS_CMD=false LANE_HUB_BACKOFF=0 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-put.func.sh"
    '"$a"
}

# 1. CONTROL: no fleet
out="$(on pc do_spl_lane_map)"; rc=$?
if [[ $rc -eq 0 && "$out" == *"c-920@box-desk"* && "$out" != *c-101* ]]; then
  pass "control: without the fleet map, pc sees only its own lane (sat's c-101 is invisible - the G4 defect)"
else fail "control: local-only map (rc=$rc): $out"; fi
out="$(on pc do_spl_lane_put LANE_AGENT=c-920)"; rc=$?
[[ $rc -eq 0 && "$out" == *"nothing to write"* && ! -e "$T/hub/main.json" ]] && pass "no fleet: a put writes nothing, exit 0" || fail "no-fleet put (rc=$rc): $out"
out="$(on pc 'LANE_CHECK=csi-spl-orc/src/bash/run do_spl_lane_map' LANE_AGENT=c-920)"; rc=$?
[[ $rc -eq 0 ]] && pass "control: the local-only collision check cannot see sat's files (exit 0)" || fail "control check rc=$rc"

# 2. both machines write
F=(LANE_FLEET=main)
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-920 LANE_REPO=csi-spl LANE_BRANCH=c-920-lane-map \
  LANE_SCOPE=$'fleet lane map\nsecond line' LANE_FILES='csi-spl-orc/src/bash/run/spl-lane-map.func.sh, csi-spl-doc/specs/058-multi-machine-fleet/' LANE_TOPIC=t-77920 >/dev/null
on sat do_spl_lane_put "${F[@]}" LANE_AGENT=c-101 LANE_REPO=csi-spl LANE_BRANCH=c-101-lease-gate \
  LANE_SCOPE='lease gate' LANE_FILES=csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh,csi-spl-orc/src/bash/tests/fleet-lease.tst.sh >/dev/null
row="$(jq -c '.lanes[] | select(.agent_id == "c-920")' "$T/hub/main.json")"
[[ "$(jq -r .scope <<<"$row")" == "fleet lane map second line" && "$(jq -r '.files | length' <<<"$row")" == 2 && "$(jq -r .agent_box <<<"$row")" == box-desk ]] &&
  pass "a put writes one line of scope, trimmed files, the agent's box from SPOOL_DESK_BOX" || fail "pc row: $row"
[[ "$(jq -r '.lanes[] | select(.agent_id == "c-101") | .agent_box' "$T/hub/main.json")" == sat ]] && pass "sat's row carries box sat" || fail "sat row box"
for m in pc sat; do
  out="$(on "$m" do_spl_lane_map "${F[@]}")"
  if [[ "$out" == *"c-920@box-desk"* && "$out" == *"c-101@sat"* ]]; then pass "$m's map shows both machines' lanes"
  else fail "$m's map: $out"; fi
done
out="$(on pc do_spl_lane_map "${F[@]}")"
grep -E '^c-920@box-desk .* hub\+local' <<<"$out" >/dev/null && grep -E '^c-101@sat .* hub$' <<<"$out" >/dev/null &&
  pass "src: pc's own lane is hub+local, sat's is hub" || fail "src column: $out"

# 3. the collision check
out="$(on pc 'LANE_CHECK=csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh LANE_AGENT=c-921 do_spl_lane_map' "${F[@]}")"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh owned by c-101@sat c-101-lease-gate" ]] &&
  pass "a file another machine's lane owns: exit 3, one line '<path> owned by c-101@sat <branch>'" || fail "collision (rc=$rc): $out"
[[ "$out" != *AGENT@BOX* && "$out" != *c-920@box-desk* ]] && pass "...and the check prints no map" || fail "check printed the map: $out"
out="$(on pc 'LANE_CHECK=./csi-spl-orc/src/bash/run/ do_spl_lane_map' "${F[@]}" LANE_AGENT=c-921)"; rc=$?
[[ $rc -eq 3 && "$out" == *c-101@sat* && "$out" == *c-920@box-desk* ]] && pass "a parent dir collides with the files under it, on both machines" || fail "parent (rc=$rc): $out"
out="$(on pc 'LANE_CHECK=csi-spl-doc/specs/058-multi-machine-fleet/spec.md do_spl_lane_map' "${F[@]}" LANE_AGENT=c-921)"; rc=$?
[[ $rc -eq 3 && "$out" == *c-920@box-desk* ]] && pass "a file under a dir another lane owns collides" || fail "child (rc=$rc): $out"
out="$(on sat 'LANE_CHECK=csi-spl-wui/src,csi-spl-orc/src/bash/run/spl-dispatch-lease.func.shx do_spl_lane_map' "${F[@]}" LANE_AGENT=c-102)"; rc=$?
[[ $rc -eq 0 && "$(head -1 <<<"$out")" == free && "$out" != *"owned by"* && "$out" != *AGENT@BOX* ]] &&
  pass "disjoint paths (and a mere name prefix) do not collide: 'free', no map" || fail "disjoint (rc=$rc): $out"
out="$(on sat 'LANE_CHECK=csi-spl-orc/src/bash/run/spl-dispatch-lease.func.sh do_spl_lane_map' "${F[@]}" LANE_AGENT=c-101)"; rc=$?
[[ $rc -eq 0 ]] && pass "the caller's own lane never collides with itself" || fail "self (rc=$rc): $out"

# 4. a lane the hub has no row for
lane pc c-930 old-lane
out="$(on pc do_spl_lane_map "${F[@]}" LANE_ALL=1)"
grep -E '^c-930@box-desk .* local$' <<<"$out" >/dev/null && pass "a worktree with no hub row shows with LANE_ALL=1, src local" || fail "local-only lane: $out"
out="$(on pc do_spl_lane_map "${F[@]}")"
[[ "$out" == *c-930@box-desk* && "$out" == *c-101@sat* && "$out" != *hidden* ]] &&
  pass "the default map shows it too, no age and tmux unreadable" || fail "no-age row: $out"
out="$(on sat do_spl_lane_map "${F[@]}")"
[[ "$out" != *c-930* ]] && pass "...and only on its own machine until it is written" || fail "sat sees an unwritten lane"

# 4b. age: a live row is shown however old it is (SPL-9838), no window names it
cp "$T/hub/main.json" "$T/hub/main.json.keep"
jq -c '.lanes |= map(if .agent_id == "c-101" then .age_s = 7200 elif .agent_id == "c-920" then .age_s = 7199 else . end)' \
  "$T/hub/main.json.keep" >"$T/hub/main.json"
out="$(on sat do_spl_lane_map "${F[@]}")"
[[ "$out" == *c-920@box-desk* && "$out" == *c-101@sat* && "$out" != *hidden* ]] &&
  pass "the default map shows a 1h59m row and a 2h one, no footer" || fail "age hiding: $out"
all="$(on sat do_spl_lane_map "${F[@]}" LANE_ALL=1)"
[[ "$(grep -c '^BOX ' <<<"$all")" == 2 ]] && pass "the map opens with one BOX load line per box" || fail "BOX header: $all"
all="$(grep -v '^BOX ' <<<"$all")"
want="$(on sat 'spl_lane_init; spl_lane_table "$(spl_lane_merge "$(spl_lane_hub --fleet main)" "$(spl_lane_local_rows)")"' "${F[@]}")"
[[ "$all" == "$want" && "$all" == *c-101@sat* && "$all" != *"rows hidden"* ]] &&
  pass "LANE_ALL=1 prints every row, the whole table with no footer" || fail "LANE_ALL table: $all /// $want"
mv "$T/hub/main.json.keep" "$T/hub/main.json"

# 4c. old live rows, seats and a plain lane; the same id on two boxes is two
# rows. The hub file is restored afterwards.
cp "$T/hub/main.json" "$T/hub/main.json.keep"
jq -c '.lanes += [
    {agent_id:"c-002", agent_box:"sat", repo:"csi-spl", branch:"b", scope:"", files:[], topic:"", state:"live", age_s:21600},
    {agent_id:"c-003", agent_box:"sat", repo:"csi-spl", branch:"b", scope:"", files:[], topic:"", state:"live", age_s:21600},
    {agent_id:"c-900", agent_box:"sat", repo:"csi-spl", branch:"b", scope:"", files:[], topic:"", state:"live", age_s:21600},
    {agent_id:"c-002", agent_box:"box-desk", repo:"csi-spl", branch:"b", scope:"", files:[], topic:"", state:"live", age_s:21600}
  ]' "$T/hub/main.json.keep" >"$T/hub/main.json"
out="$(on sat do_spl_lane_map "${F[@]}")"
[[ "$out" == *c-002@sat* && "$out" == *c-003@sat* && "$out" == *c-900@sat* && "$out" != *hidden* ]] &&
  pass "old rows: the default view shows the seats c-002@sat, c-003@sat and the 6 h old lane c-900@sat" || fail "old live rows: $out"
[[ "$out" == *c-002@sat* && "$out" == *c-002@box-desk* ]] &&
  pass "role seats: c-002 on sat and c-002 on box-desk are both in the default view" ||
  fail "two-box role seat: default view dropped one box: $out"
mv "$T/hub/main.json.keep" "$T/hub/main.json"

# 5. exit-clean
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-920 LANE_STATE=done >/dev/null
row="$(jq -c '.lanes[] | select(.agent_id == "c-920")' "$T/hub/main.json")"
[[ "$(jq -r .state <<<"$row")" == 'done' && "$(jq -r .branch <<<"$row")" == c-920-lane-map && "$(jq -r '.files | length' <<<"$row")" == 2 && "$(jq -r .topic <<<"$row")" == t-77920 ]] &&
  pass "done keeps the row's branch, files and topic" || fail "done row: $row"
git -C "$T/pc/csi-spl" worktree remove --force "$T/pc/csi-spl-wt/c-920"
out="$(on sat do_spl_lane_map "${F[@]}")"
[[ "$out" != *c-920@* ]] && pass "the default map hides a done lane" || fail "done shown: $out"
out="$(on sat do_spl_lane_map "${F[@]}" LANE_ALL=1)"
grep -E '^c-920@box-desk +done' <<<"$out" >/dev/null && pass "LANE_ALL=1 shows it" || fail "LANE_ALL: $out"
# --done adds the done rows to the default ones: old live, new live, done
cp "$T/hub/main.json" "$T/hub/main.json.keep"
jq -c '.lanes += [{agent_id:"c-900", agent_box:"sat", repo:"csi-spl", branch:"b", scope:"", files:[], topic:"", state:"live", age_s:864000}]' \
  "$T/hub/main.json.keep" >"$T/hub/main.json"
lm_ids() { on sat "bash '$PROJ_ROOT/src/bash/features/spawn-agents/scripts/lane-map.sh' $1" "${F[@]}" LANE_MAP_ORC="$T/orc-ids" 2>/dev/null | awk '$2 ~ /^(live|done)$/ { print $1, $2 }' | sort | paste -sd,; }
mkdir -p "$T/orc-ids"
printf '#!/usr/bin/env bash\nset -uo pipefail\ndo_log() { :; }\nsource "%s/src/bash/run/spl-lane-map.func.sh"\n"$2"\n' "$PROJ_ROOT" >"$T/orc-ids/run"
chmod +x "$T/orc-ids/run"
dflt="$(lm_ids "")" dn="$(lm_ids --done)"
[[ "$dflt" == *"c-101@sat live"* && "$dflt" == *"c-900@sat live"* && "$dflt" != *" done"* ]] &&
  pass "lane-map.sh: the default shows the new and the 10 days old live row, no done one" || fail "default rows: $dflt"
[[ "$(tr ',' '\n' <<<"$dn" | grep ' live$' | paste -sd,)" == "$dflt" && "$dn" == *"c-920@box-desk done"* ]] &&
  pass "lane-map.sh --done: the same live rows and the done one" || fail "--done rows: $dn /// $dflt"
mv "$T/hub/main.json.keep" "$T/hub/main.json"
out="$(on sat 'LANE_CHECK=csi-spl-doc/specs/058-multi-machine-fleet/ do_spl_lane_map' "${F[@]}" LANE_AGENT=c-102)"; rc=$?
[[ $rc -eq 0 ]] && pass "a done lane no longer collides" || fail "done collides (rc=$rc): $out"

# 5b. spec 153 3.4: LANE_ISSUE is the row's issue_key, a done keeps it; no key
# sends no --issue (a box binary built before the flag still writes the row).
# Master sent no --issue, so the row had no issue_key.
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-940 LANE_ISSUE=SPL-9 >/dev/null
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-940 LANE_STATE="done" >/dev/null
row="$(jq -c '.lanes[] | select(.agent_id == "c-940")' "$T/hub/main.json")"
[[ "$(jq -r .issue_key <<<"$row")" == SPL-9 && "$(jq -r .state <<<"$row")" == "done" ]] &&
  pass "LANE_ISSUE=SPL-9 is the row's issue_key, and done keeps it" || fail "issue row: $row"
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-941 LANE_STATE="done" >/dev/null
calls="$(cat "$T/hub/calls")"
grep -E -- '--agent c-941 .*--issue' <<<"$calls" >/dev/null &&
  fail "a key-less put sent --issue: $(grep -- c-941 <<<"$calls")" || pass "a key-less put sends no --issue"
grep -E -- '--agent c-940 .*--issue SPL-9 --state done' <<<"$calls" >/dev/null &&
  pass "control: the done of c-940 sent --issue SPL-9 from the hub row" || fail "done args: $(grep -- c-940 <<<"$calls")"

# 5c. spec 153 3.12: LANE_ORIGIN_ISSUE is the row's origin_issue, a done keeps
# it; none sends no flag; a box binary without the flag still writes the row.
# RED on 06c1fa804: no such env, so a done or any later put lost the origin.
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-942 LANE_ISSUE=SPL-9 LANE_ORIGIN_ISSUE=SPL-8 >/dev/null
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-942 LANE_STATE="done" >/dev/null
row="$(jq -c '.lanes[] | select(.agent_id == "c-942")' "$T/hub/main.json")"
[[ "$(jq -r .origin_issue <<<"$row")" == SPL-8 && "$(jq -r .issue_key <<<"$row")" == SPL-9 && "$(jq -r .state <<<"$row")" == "done" ]] &&
  pass "LANE_ORIGIN_ISSUE=SPL-8 is the row's origin_issue next to its own SPL-9, and done keeps it" || fail "origin row: $row"
grep -E -- '--agent c-941 .*--origin-issue' "$T/hub/calls" >/dev/null &&
  fail "a put with no origin sent --origin-issue" || pass "a put with no origin sends no --origin-issue"
out="$(on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-943 LANE_ORIGIN_ISSUE=SPL-8 HUB_NO_ORIGIN_FLAG=1 2>&1)"; rc=$?
row="$(jq -c '.lanes[] | select(.agent_id == "c-943")' "$T/hub/main.json")"
[[ $rc -eq 0 && -n "$row" && "$(jq -r .origin_issue <<<"$row")" == "" ]] && grep -q 'takes no --origin-issue' <<<"$out" &&
  pass "a box binary without the flag still writes the row, and says so" || fail "stale binary (rc=$rc): $out / $row"
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-943 LANE_STATE="done" >/dev/null

# 6. the hub down
out="$(on pc do_spl_lane_map "${F[@]}" HUB_DOWN=1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"WARN no complete answer from the hub"* && "$out" == *c-930@box-desk* && "$out" != *c-101* ]] &&
  pass "hub down: WARN, the map falls back to this machine's worktrees" || fail "hub down map (rc=$rc): $out"
out="$(on pc do_spl_lane_put "${F[@]}" HUB_DOWN=1 LANE_AGENT=c-930)"; rc=$?
[[ $rc -eq 2 && "$out" == *"not written"* ]] && pass "hub down: a put is exit 2" || fail "hub down put (rc=$rc): $out"
out="$(on pc 'LANE_CHECK=csi-spl-orc do_spl_lane_map' "${F[@]}" HUB_DOWN=1)"
[[ "$out" == *"saw this machine only"* ]] && pass "hub down: the collision check says it is partial" || fail "partial check: $out"

# 7. json
out="$(on pc do_spl_lane_map "${F[@]}" LANE_FORMAT=json | tail -1)"
[[ "$(jq -r '.fleet + " " + .hub + " " + (.lanes | map(.agent_id) | sort | join(","))' <<<"$out" 2>/dev/null)" == "main ok c-101,c-930" ]] &&
  pass "json: fleet, hub state and the live rows" || fail "json: $out"

# 8. one id, a row on two boxes
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-109 LANE_BRANCH=old-row LANE_TOPIC=t-old >/dev/null
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-109 LANE_STATE=done >/dev/null
on sat do_spl_lane_put "${F[@]}" LANE_AGENT=c-109 LANE_BRANCH=new-row LANE_TOPIC=t-9 >/dev/null
[[ "$(jq '[.lanes[] | select(.agent_id == "c-109")] | length' "$T/hub/main.json")" == 2 ]] &&
  pass "setup: c-109 has a row on box-desk and one on sat" || fail "two-row setup: $(cat "$T/hub/main.json")"
out="$(on sat do_spl_lane_put "${F[@]}" LANE_AGENT=c-109 LANE_STATE=done)"; rc=$?
row="$(jq -c '.lanes[] | select(.agent_id == "c-109" and .agent_box == "sat")' "$T/hub/main.json")"
[[ $rc -eq 0 && "$out" == *"c-109@sat done"* && "$(jq -r .state <<<"$row")" == "done" && "$(jq -r .branch <<<"$row")" == new-row ]] &&
  pass "done on a two-row id writes ONE box (sat) and keeps sat's own row fields" || fail "two-row done (rc=$rc): $out / $row"
[[ "$(jq -r '[.lanes[] | select(.agent_id == "c-109")] | map(.agent_box) | sort | join(",")' "$T/hub/main.json")" == box-desk,sat ]] &&
  pass "...and no row with a two-word box was made" || fail "rows: $(cat "$T/hub/main.json")"
# 8b. one id live on two boxes (SPL-5144): a row per box, and each box's done
# closes its own row from that row's fields. A box with no row of its own still
# has nothing to close: its done reads this box's rows without the id, exit 6
# and no write (SPL-5340). The reaper tries it, and alerts on the failure, only
# when it cannot tell (no answer, or a wrong box name). The stub refuses no
# topic, as the hub does.
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-111 LANE_BRANCH=on-pc LANE_TOPIC=t-pc LANE_ISSUE=SPL-11 >/dev/null
on sat do_spl_lane_put "${F[@]}" LANE_AGENT=c-111 LANE_BRANCH=on-sat LANE_TOPIC=t-sat LANE_ISSUE=SPL-12 >/dev/null
[[ "$(jq -r '[.lanes[] | select(.agent_id == "c-111" and .state == "live") | .agent_box + ":" + .topic] | sort | join(",")' "$T/hub/main.json")" == box-desk:t-pc,sat:t-sat ]] &&
  pass "one id live on two boxes keeps a row per box, each with its own topic" || fail "c-111 rows: $(cat "$T/hub/main.json")"
out="$(on sat do_spl_lane_put "${F[@]}" HUB_REQUIRE_LINKS=1 LANE_AGENT=c-111 LANE_STATE=done 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(jq -r '[.lanes[] | select(.agent_id == "c-111") | .agent_box + ":" + .state + ":" + .topic] | sort | join(",")' "$T/hub/main.json")" == box-desk:live:t-pc,sat:done:t-sat ]] &&
  pass "done on sat closes sat's row from its own topic, the other box's stays live" || fail "c-111 done (rc=$rc): $out / $(cat "$T/hub/main.json")"
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-111 LANE_STATE=done >/dev/null
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-112 LANE_BRANCH=on-pc LANE_TOPIC=t-pc LANE_ISSUE=SPL-13 >/dev/null
out="$(on sat do_spl_lane_put "${F[@]}" HUB_REQUIRE_LINKS=1 LANE_AGENT=c-112 LANE_STATE=done 2>&1)"; rc=$?
[[ $rc -eq 6 && "$out" == *"no hub lane row of c-112 on sat: nothing to close"* && "$(jq '[.lanes[] | select(.agent_id == "c-112" and .agent_box == "sat")] | length' "$T/hub/main.json")" == 0 ]] &&
  pass "pin: a done with no row on this box is exit 6, nothing to close, and mints no row" || fail "no-row done (rc=$rc): $out"
# SPL-5344: a review-only lane has no row (its spawn put named a lane task, no
# discussion); its done with --topic <its task> went past the guard and the hub
# refused it (bad_frame, rdb 0264). A done never mints a row, topic or not.
out="$(on sat do_spl_lane_put "${F[@]}" HUB_REQUIRE_LINKS=1 LANE_AGENT=c-112 LANE_TOPIC=t-lane-task LANE_ISSUE=SPL-14 LANE_STATE=done 2>&1)"; rc=$?
[[ $rc -eq 6 && "$out" == *"no hub lane row of c-112 on sat: nothing to close"* && "$(jq '[.lanes[] | select(.agent_id == "c-112" and .agent_box == "sat")] | length' "$T/hub/main.json")" == 0 ]] &&
  pass "a done --topic with no row on this box is exit 6 too, and mints no row (SPL-5344)" || fail "no-row done with topic (rc=$rc): $out"
on pc do_spl_lane_put "${F[@]}" LANE_AGENT=c-112 LANE_STATE=done >/dev/null
out="$(on sat do_spl_lane_put "${F[@]}" LANE_AGENT=c-110 'LANE_BOX=sat box-desk')"; rc=$?
[[ $rc -eq 1 && "$out" == *"LANE_BOX must be"* ]] && pass "the action refuses a two-word LANE_BOX" || fail "two-word LANE_BOX (rc=$rc): $out"

# 9. lane-map.sh: role seats, the box check, the control
LM="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/lane-map.sh"
mkdir -p "$T/orc" "$T/lm/dispatch"
printf '#!/usr/bin/env bash\necho "RUN $* state=${LANE_STATE:-} agent=${LANE_AGENT:-}" >>"%s/orc/calls"\n' "$T" >"$T/orc/run"
chmod +x "$T/orc/run"
printf 'LEASE_MASTER=c-412\nLEASE_FAILOVER=c-003\nLEASE_ORCH=c-001\n' >"$T/lm/dispatch/lease.conf"
lm() { env -u LANE_BOX -u LANE_DESK_BOX SPOOL_ROOT="$T/lm" SPOOL_BOX_ENV="$T/lm/box.env" SPOOL_DESK_BOX=box-desk LANE_MAP_ORC="$T/orc" "$@"; }
for id in c-001 c-002 c-003 c-412; do
  : >"$T/orc/calls"
  out="$(lm bash "$LM" "done" --agent "$id" 2>&1)"; rc=$?
  [[ $rc -eq 0 && "$out" == *"INFO"*"role seat"* && ! -s "$T/orc/calls" ]] &&
    pass "done --agent $id (a role seat) is a no-op: exit 0, one INFO line, the action is never called" || fail "role seat $id (rc=$rc): $out / $(cat "$T/orc/calls")"
done
: >"$T/orc/calls"
out="$(lm bash "$LM" "done" --agent c-077 2>&1)"; rc=$?
grep -qx "RUN -a do_spl_lane_put state=done agent=c-077" "$T/orc/calls" && [[ $rc -eq 0 ]] &&
  pass "control: done --agent c-077 (a lane) still calls do_spl_lane_put LANE_STATE=done" || fail "control done (rc=$rc): $out / $(cat "$T/orc/calls")"
# 9c. SPL-9721: an id its seat has LEFT (a vendor failover ended: g-001 stood in,
# c-001 has the seat again) and that runs nowhere is set done; one that still
# has a window or a process, or whose box cannot be read, keeps its row. RED on
# master: "is a role seat", the row stays live
mkdir -p "$T/lm9c/dispatch" "$T/lm9c/c-001/inbox" "$T/lm-proc/1" "$T/lm-proc/7"; cp "$T/lm/dispatch/lease.conf" "$T/lm9c/dispatch/"
: >"$T/lm-proc/1/cmdline"; : >"$T/lm-proc/7/cmdline"; printf 'X=1\0' >"$T/lm-proc/7/environ"
left() {  # ID WANT_CALLS WHAT ENV...
  local id="$1" want="$2" what="$3"; shift 3; : >"$T/orc/calls"
  out="$(lm env SPOOL_ROOT="$T/lm9c" LANE_PANES_CMD=true LANE_PROC_ROOT="$T/lm-proc" "$@" bash "$LM" "done" --agent "$id" 2>&1)"; rc=$?
  [[ $rc -eq 0 && "$(grep -c "state=done agent=$id" "$T/orc/calls")" == "$want" ]] && pass "9c. $what" || fail "9c. $what (rc=$rc): $out / $(cat "$T/orc/calls")"
}
left g-001 1 "g-001 left the seat to c-001 and runs nowhere: its row is set done"
left c-001 0 "c-001 has the seat (lease.conf and its own dir): kept"
left g-002 0 "g-002, no other letter's dir proves a switch: kept"
left g-001 0 "g-001 still has a window: kept" LANE_PANES_CMD="echo 0 g-001@box-desk"
left g-001 0 "tmux cannot be read: kept" LANE_PANES_CMD=false
printf '%s\0' grok --name g-001@box-desk >"$T/lm-proc/7/cmdline"
left g-001 0 "g-001 still has a process: kept"
own="$(grep -nE '_is_role_seat|LEASE_(MASTER|FAILOVER|ORCH)' "$LM")"
[[ -z "$own" ]] && grep -qF 'send_role_seat "$_lane_agent"' "$LM" && pass "9b. lane-map.sh calls send_role_seat of spool-caller.inc.sh, no copy of its own" ||
  fail "9b. lane-map.sh keeps its own role-seat check, or no call of send_role_seat: $(echo "$own" | paste -sd' ')"
: >"$T/orc/calls"
out="$(lm bash "$LM" put --agent c-003 --branch b 2>&1)"; rc=$?
grep -q "state=live agent=c-003" "$T/orc/calls" && pass "a role seat's put (the rotation spawn) still writes its lane" || fail "role put (rc=$rc): $out"
for k in SPOOL_DESK_BOX LANE_BOX LANE_DESK_BOX; do
  : >"$T/orc/calls"
  out="$(lm env "$k=sat box-desk" bash "$LM" "done" --agent c-077 2>&1)"; rc=$?
  [[ $rc -eq 64 && "$out" == *"$k must be ONE box id"*"sat box-desk"* && ! -s "$T/orc/calls" ]] &&
    pass "$k='sat box-desk' is refused client side (exit 64, names the value), the action is never called" || fail "two-word $k (rc=$rc): $out"
done

: >"$T/orc/calls"
lm bash "$LM" --check a/b --agent c-077 >/dev/null 2>&1
lm bash "$LM" >/dev/null 2>&1
[[ "$(cat "$T/orc/calls")" == $'RUN -a do_spl_lane_map --quiet state= agent=c-077\nRUN -a do_spl_lane_map state= agent=' ]] &&
  pass "--check runs the action --quiet (only the verdict on stdout); a plain map does not" || fail "quiet: $(cat "$T/orc/calls")"

# 10. the BOX-0 load row
printf '0 c-001@sat\n0 c-150@sat wip\n1 c-151@sat\n0 shell\n' >"$T/panes"
printf 'MemTotal: 1 kB\nMemAvailable: 8388608 kB\n' >"$T/meminfo"
on sat do_spl_lane_map "${F[@]}" >/dev/null
[[ "$(jq -c '[.lanes[] | select(.agent_id == "BOX-0")] | length' "$T/hub/main.json")" == 0 ]] &&
  pass "control: a machine whose panes cannot be read publishes no BOX-0 row" || fail "BOX-0 without panes: $(cat "$T/hub/main.json")"
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" >/dev/null
row="$(jq -c '.lanes[] | select(.agent_id == "BOX-0")' "$T/hub/main.json")"
[[ "$(jq -r '.agent_box + " " + .state + " " + .scope' <<<"$row")" == "sat live mem_kb=8388608 ws=- live=c-001,c-150" ]] &&
  pass "sat publishes BOX-0@sat: its free kB and its agents with a live pane (a dead pane, a shell: not)" || fail "BOX-0 row: $row"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_ALL=1)"
grep -qx 'BOX sat  busy 1  seats 1  mem 8.0G' <<<"$out" && pass "pc's header reads sat's load from it: busy 1, seats 1, mem 8.0G" || fail "pc header: $out"
[[ "$(grep -v '^BOX ' <<<"$out")" != *BOX-0* ]] && pass "BOX-0 is never a lane in the table, even with LANE_ALL=1" || fail "BOX-0 listed: $out"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_FORMAT=json LANE_ALL=1 | tail -1)"
[[ "$(jq -c '[.lanes[] | select(.agent_id == "BOX-0")] | length' <<<"$out")" == 0 && "$(jq -r '.load[] | select(.box == "sat") | .src' <<<"$out")" == box ]] &&
  pass "...nor in the json lanes; the load says src box" || fail "json BOX-0: $out"
out="$(on pc 'LANE_CHECK=mem_kb=8388608 do_spl_lane_map' "${F[@]}" LANE_AGENT=c-921)"; rc=$?
# c-150 has a live pane in sat's BOX-0 row and no lane row: unknown (SPL-7785)
[[ $rc -eq 4 && "$out" != *BOX-0* && "$(grep '^unknown: ' <<<"$out" | cut -d' ' -f2 | paste -sd,)" == c-150@sat ]] &&
  pass "the collision check never reads a BOX-0 row (only c-150@sat, a pane with no row, is unknown)" || fail "check BOX-0 (rc=$rc): $out"
[[ ! -e "$T/hub/stats.calls" ]] && pass "the BOX-0 tick posts no box stats sample (the box-stats cron does, every 5 min)" ||
  fail "the lane map posted a sample: $(cat "$T/hub/stats.calls")"

# 11. past MAX_ARG_STRLEN. The plant is ASCII, so bytes and jq's length agree.
#     140000 is over 131072 (32 * 4096) with room for the JSON wrapper.
{
  printf '%s' '{"lanes":[{"agent_id":"c-011","agent_box":"sat","repo":"csi-spl","branch":"big","scope":"'
  head -c 140000 /dev/zero | tr '\0' 'x'
  printf '%s' '","files":[],"topic":"t","state":"live","age_s":1},{"agent_id":"c-012","agent_box":"sat","repo":"csi-spl","branch":"small","scope":"s","files":[],"topic":"","state":"live","age_s":1}]}'
} >"$T/big-hub.json"
{
  printf '%s' '[{"agent_id":"c-014","agent_box":"box-desk","repo":"csi-spl","branch":"local-big","scope":"'
  head -c 140000 /dev/zero | tr '\0' 'y'
  printf '%s' '","files":[],"topic":"","state":"live","age_s":-1,"src":"local"}]'
} >"$T/big-loc.json"
cat >"$T/case11.sh" <<EOF
big=\$(cat "$T/big-hub.json")
plant=\$(wc -c <"$T/big-hub.json")
echo "PLANT:\${plant// /}"
if jq -n --argjson hub "\$big" . >/dev/null 2>"$T/arg.err"; then echo ARG:ok; else echo ARG:fail; fi
loc='[{"agent_id":"c-012","agent_box":"box-desk","repo":"csi-spl","branch":"small","scope":"","files":[],"topic":"","state":"live","age_s":-1,"src":"local"},{"agent_id":"c-013","agent_box":"box-desk","repo":"csi-spl","branch":"only-local","scope":"","files":[],"topic":"","state":"live","age_s":-1,"src":"local"}]'
if merged=\$(spl_lane_merge "\$big" "\$loc"); then echo MERGE:0; else echo "MERGE:\$?"; fi
printf '%s\n' "\$merged" >"$T/merged.json"
locbig=\$(cat "$T/big-loc.json")
if merged=\$(spl_lane_merge '{"lanes":[]}' "\$locbig"); then echo LOCMERGE:0; else echo "LOCMERGE:\$?"; fi
printf '%s\n' "\$merged" >"$T/merged-loc.json"
EOF
out="$(on pc ". $T/case11.sh")"
plant="$(sed -n 's/^PLANT://p' <<<"$out")"
arg_err="$(cat "$T/arg.err" 2>/dev/null || true)"
if [[ "$plant" -gt 131072 && "$out" == *ARG:fail* && "$arg_err" == *"Argument list too long"* ]]; then
  pass "control: the planted hub answer is ${plant} bytes, past 131072, and --argjson is Argument list too long"
else fail "control plant (plant=$plant): $out / $arg_err"; fi
if [[ "$out" == *MERGE:0* ]] && jq -e '
    length == 3
    and ([.[] | select(.agent_id == "c-011")] | .[0].src == "hub" and (.[0].scope | length) == 140000)
    and ([.[] | select(.agent_id == "c-012")] | .[0].src == "hub+local")
    and ([.[] | select(.agent_id == "c-013")] | .[0].src == "local")
  ' "$T/merged.json" >/dev/null; then
  pass "a hub answer above 128 KiB merges: the long scope survives, an overlap is hub+local, a local-only row is kept"
else fail "big hub merge: $out / $(jq -c 'map({agent_id, src, n: (.scope | length)})' "$T/merged.json" 2>/dev/null || echo 'no merged json')"; fi
if [[ "$out" == *LOCMERGE:0* ]] && jq -e '
    length == 1 and .[0].agent_id == "c-014" and .[0].src == "local" and (.[0].scope | length) == 140000
  ' "$T/merged-loc.json" >/dev/null; then
  pass "local rows above 128 KiB merge the same way"
else fail "big local merge: $out / $(jq -c 'map({agent_id, src, n: (.scope | length)})' "$T/merged-loc.json" 2>/dev/null || echo 'no merged json')"; fi

# 12. unknown scope: the rows a spawn writes with no --files
U=(LANE_FLEET=unk LANE_MEMINFO="$T/meminfo")
on sat do_spl_lane_put "${U[@]}" LANE_AGENT=c-701 LANE_BRANCH=c-701-has-files LANE_FILES=csi-web/pages/login.vue >/dev/null
on sat do_spl_lane_put "${U[@]}" LANE_AGENT=c-702 LANE_BRANCH=c-702-no-files >/dev/null
on sat do_spl_lane_put "${U[@]}" LANE_AGENT=c-704 LANE_BRANCH=c-704-no-pane >/dev/null
on sat do_spl_lane_put "${U[@]}" LANE_AGENT=c-001 LANE_BRANCH=c-001-seat >/dev/null
printf '0 c-701@sat\n0 c-702@sat\n0 c-703@sat\n0 c-001@sat\n' >"$T/panes-u"
sed 's/^0 c-702@sat$/1 c-702@sat/' "$T/panes-u" >"$T/panes-u-dead"
chk() { on sat "LANE_CHECK=$1 LANE_AGENT=$2 do_spl_lane_map" "${U[@]}" LANE_PANES_CMD="cat $T/panes-u${3:-}" 2>&1; }
unk='unknown: c-702@sat c-702-no-files has no files recorded; ask it or read its brief'
out="$(chk csi-web/specs/005/spec.md c-703)"; rc=$?
[[ $rc -eq 4 && "$(grep -c '^unknown: ' <<<"$out")" == 1 && "$(head -1 <<<"$out")" == "$unk" && "$(grep -cx free <<<"$out")" == 0 ]] &&
  pass "a free path while c-702 (live pane, files: []) runs: exit 4, one '$unk' line, no 'free'" || fail "unknown (rc=$rc): $out"
[[ "$out" != *c-704@* && "$out" != *c-001@* && "$out" != *c-701@* ]] &&
  pass "...a lane with no pane, a seat (c-001) and a lane with files are never unknown" || fail "unknown lists too much: $out"
[[ "$out" == *"WARN"*"scope is unknown, not free"* ]] && pass "...and a WARN says it is not free" || fail "unknown WARN: $out"
out="$(chk csi-web/pages/login.vue c-703)"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "csi-web/pages/login.vue owned by c-701@sat c-701-has-files" && "$out" != *unknown:* ]] &&
  pass "an owned path is still exit 3, '<path> owned by c-701@sat', no unknown line" || fail "owned with unknown (rc=$rc): $out"
out="$(chk csi-web/specs/005/spec.md c-702)"; rc=$?
# c-703 has a live pane and no lane row: unknown (SPL-7785); c-702 is not
[[ $rc -eq 4 && "$out" != *c-702@* && "$(grep '^unknown: ' <<<"$out" | cut -d' ' -f2 | paste -sd,)" == c-703@sat ]] &&
  pass "the empty lane checking for itself is not unknown to itself" || fail "self unknown (rc=$rc): $out"
out="$(chk csi-web/specs/005/spec.md c-703 -dead)"; rc=$?
[[ $rc -eq 0 && "$(head -1 <<<"$out")" == free && "$out" != *unknown:* ]] &&
  pass "control: the same rows with c-702's pane dead read free, exit 0 (the verdict before this check)" || fail "control dead pane (rc=$rc): $out"
on sat do_spl_lane_put "${U[@]}" LANE_AGENT=c-702 LANE_BRANCH=c-702-no-files LANE_FILES=csi-web/specs/006/ >/dev/null
out="$(chk csi-web/specs/005/spec.md c-703)"; rc=$?
[[ $rc -eq 0 && "$(head -1 <<<"$out")" == free ]] && pass "once c-702 records its files, the same path is free, exit 0" || fail "after files (rc=$rc): $out"
out="$(on pc 'LANE_FORMAT=json do_spl_lane_map' "${U[@]}" | tail -1)"
[[ "$(jq -c '.load[] | select(.box == "sat") | .busy_ids' <<<"$out")" == '["c-701","c-702","c-703"]' ]] &&
  pass "json: the load carries busy_ids per box (sat's BOX-0 row, seats left out)" || fail "busy_ids: $out"

# 13. a glob row is its directory
G=(LANE_FLEET=glob LANE_PANES_CMD=false)
on sat do_spl_lane_put "${G[@]}" LANE_AGENT=c-711 LANE_BRANCH=c-711-star LANE_FILES='csi-spl-api/src/go/internal/store/*' >/dev/null
on sat do_spl_lane_put "${G[@]}" LANE_AGENT=c-712 LANE_BRANCH=c-712-dstar LANE_FILES='csi-spl-orc/tests/test-108.ux-gates/**' >/dev/null
on sat do_spl_lane_put "${G[@]}" LANE_AGENT=c-713 LANE_BRANCH=c-713-plain LANE_FILES=csi-spl-wui/src/pages/ >/dev/null
gchk() { on sat "LANE_CHECK=$1 LANE_AGENT=c-714 do_spl_lane_map" "${G[@]}" 2>&1; }
out="$(gchk csi-spl-wui/src/pages/login.vue)"; rc=$?
[[ $rc -eq 3 && "$out" == *"owned by c-713@sat"* ]] && pass "control: a file under a plain dir/ entry is owned, exit 3" || fail "plain dir (rc=$rc): $out"
out="$(gchk csi-spl-api/src/go/internal/store/messages.go)"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "csi-spl-api/src/go/internal/store/messages.go owned by c-711@sat c-711-star" ]] &&
  pass "a file under a 'dir/*' row is owned, exit 3" || fail "dir/* (rc=$rc): $out"
out="$(gchk csi-spl-orc/tests/test-108.ux-gates/a/b.spec.ts)"; rc=$?
[[ $rc -eq 3 && "$out" == *"owned by c-712@sat"* ]] && pass "a file deep under a 'dir/**' row is owned, exit 3" || fail "dir/** (rc=$rc): $out"
out="$(gchk csi-spl-api/src/go/internal/store)"; rc=$?
[[ $rc -eq 3 && "$out" == *"owned by c-711@sat"* ]] && pass "the glob's directory itself is owned" || fail "glob dir itself (rc=$rc): $out"
out="$(gchk csi-spl-api/src/go/internal/storex/a.go,csi-spl-api/src/go/internal/hub/a.go)"; rc=$?
[[ $rc -ne 3 && "$out" != *"owned by"* ]] && pass "a sibling dir and a name prefix of the glob's dir are not owned" || fail "glob sibling (rc=$rc): $out"

# 14. empty rows read from their worktrees
W=(LANE_FLEET=wt)
git -C "$T/pc/csi-spl" update-ref refs/remotes/origin/master HEAD
lane pc c-721 clean; lane pc c-722 dirty
mkdir -p "$T/pc/csi-spl-wt/c-722/b" "$T/pc/csi-spl-wt/c-722/a"
echo y >"$T/pc/csi-spl-wt/c-722/b/y.txt"
git -C "$T/pc/csi-spl-wt/c-722" add b/y.txt && git -C "$T/pc/csi-spl-wt/c-722" -c user.email=t@example.com -c user.name=t commit -q -m y
echo x >"$T/pc/csi-spl-wt/c-722/a/x.txt"
for id in c-721 c-722 c-723; do on pc do_spl_lane_put "${W[@]}" LANE_AGENT=$id LANE_REPO=csi-spl LANE_BRANCH=$id-b >/dev/null; done
printf '0 c-721@box-desk\n0 c-722@box-desk\n0 c-723@box-desk\n' >"$T/panes-w"
wchk() { on "$1" "LANE_CHECK=$2 LANE_AGENT=c-724 do_spl_lane_map" "${W[@]}" LANE_MEMINFO="$T/meminfo" ${3:+LANE_PANES_CMD="cat $3"} 2>&1; }
out="$(wchk pc b/y.txt "$T/panes-w")"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "b/y.txt owned by c-722@box-desk c-722-b (changed in its worktree; no files recorded)" ]] &&
  pass "a path an empty lane committed in its worktree here is owned, exit 3" || fail "wt commit (rc=$rc): $out"
out="$(wchk pc a "$T/panes-w")"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "a owned by c-722@box-desk c-722-b (changed in its worktree; no files recorded)" ]] &&
  pass "...and a dir holding its uncommitted (untracked) edit is owned too" || fail "wt edit (rc=$rc): $out"
out="$(wchk pc z/free.md "$T/panes-w")"; rc=$?
[[ $rc -eq 4 && "$(grep -c '^unknown: ' <<<"$out")" == 1 && "$out" == *"unknown: c-723@box-desk c-723-b"* ]] &&
  pass "a free path: the clean worktree (c-721) and the dirty one with no overlap (c-722) do not count; c-723, no worktree here, is unknown" ||
  fail "wt free (rc=$rc): $out"
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "box-desk") | .scope' "$T/hub/wt.json")"
[[ "$row" == *" clean=c-721" ]] && pass "pc's BOX-0 row names its clean lane: '$row'" || fail "BOX-0 clean: $row"
out="$(wchk sat z/free.md)"; rc=$?
[[ $rc -eq 4 && "$out" == *"unknown: c-722@box-desk"* && "$out" == *"unknown: c-723@box-desk"* && "$out" != *c-721* ]] &&
  pass "sat skips c-721 (clean per pc's BOX-0 row) and still calls c-722 and c-723 unknown" || fail "sat reads clean (rc=$rc): $out"

# CLOCK: the read's clock is the test's: an unset SECONDS is a plain variable,
# moved only by the read's own waits, which then take no time.
CLOCK='unset SECONDS; SECONDS=0; sleep() { SECONDS=$(( SECONDS + $1 )); }; '

# 15. the hub read retries; a fallback is marked and raises ONE alert
reads() { cat "$T/hub/reads" 2>/dev/null | wc -l; }
A=(LANE_ALERT_CMD="tee -a $T/alerts" LANE_ALERT_DIR="$T/alert-dir")
rm -f "$T/hub/reads" "$T/alerts"
out="$(on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_FAIL_FIRST=1)"; rc=$?
[[ $rc -eq 0 && "$out" == *c-101@sat* && "$out" != *LOCAL-ONLY* && "$out" == *"answered on try 2"* && "$(reads)" -eq 2 && ! -e "$T/alerts" ]] &&
  pass "a hub that drops one read: the second try answers, the FLEET map (c-101@sat), no alert" ||
  fail "retry (rc=$rc, reads=$(reads), alerts=$(cat "$T/alerts" 2>/dev/null)): $out"
rm -f "$T/hub/reads"
out="$(on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_DOWN=1)"; rc=$?
[[ $rc -eq 0 && "$(head -1 <<<"$(grep -v '^WARN\|^ALERT\|^INFO' <<<"$out")")" == "LOCAL-ONLY: the hub did not answer after 3 tries"* &&
  "$out" == *c-930@box-desk* && "$out" != *c-101* && "$(reads)" -eq 3 && "$(grep -c '^\*\*ALERT\*\* lane map on box-desk' "$T/alerts")" -eq 1 ]] &&
  pass "a hub down 3 tries: the local map opens with LOCAL-ONLY, ONE #alerts note" ||
  fail "fallback (rc=$rc, reads=$(reads), alerts=$(cat "$T/alerts" 2>/dev/null)): $out"
out="$(on pc 'LANE_CHECK=z/nobody-owns-this do_spl_lane_map' "${F[@]}" "${A[@]}" HUB_DOWN=1 LANE_AGENT=c-921)"; rc=$?
[[ $rc -eq 5 && "$out" == *"LOCAL-ONLY:"* && "$(grep -cx free <<<"$out")" -eq 0 && "$(grep -c '^\*\*ALERT' "$T/alerts")" -eq 1 &&
  "$out" == *"no second one until it clears"* ]] &&
  pass "the check inside 15 min: LOCAL-ONLY, exit 5, never 'free'; no second alert" || fail "local check (rc=$rc, alerts=$(grep -c '^\*\*ALERT' "$T/alerts")): $out"
out="$(on pc 'LANE_CHECK=z/nobody-owns-this do_spl_lane_map' "${F[@]}" "${A[@]}" LANE_AGENT=c-921)"; rc=$?
# c-150@sat: a live pane in sat's BOX-0 row, no lane row: unknown (SPL-7785)
[[ $rc -eq 4 && "$(grep '^unknown: ' <<<"$out" | cut -d' ' -f2 | paste -sd,)" == c-150@sat && "$(grep -c '^LOCAL-ONLY' <<<"$out")" -eq 0 && "$(grep -c '^Cleared' "$T/alerts")" -eq 1 ]] &&
  pass "control: the same check with the hub up reads the fleet (no LOCAL-ONLY, c-150@sat unknown) and clears the open alert" || fail "control check hub up (rc=$rc): $out"
# one open alert per outage (SPL-5685): 15 min later the same outage raises
# no second note; the hub's next answer edits that post to Cleared; the next
# outage inside the gap edits that post back to open (SPL-10267, case 25). RED on the action before it: 2 notes after 15 min
# (one per LANE_ALERT_GAP_S, 12 for one night of the home box without a link).
age_alert() { local f="$T/alert-dir/lane-map.hub-down.box-desk"; { echo "$(( $(date +%s) - 901 ))"; tail -n +2 "$f"; } >"$f.new" && mv "$f.new" "$f"; }
on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_DOWN=1 >/dev/null
age_alert
on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_DOWN=1 >/dev/null
[[ "$(grep -c '^\*\*ALERT' "$T/alerts")" -eq 2 && ! -e "$T/alert-dir/lane-map.hub-down.sat" ]] &&
  pass "a new outage, 15 min later: still ONE alert for it (2 in all, open until it clears); the record is per box" || fail "alerts per outage: $(grep -c '^\*\*ALERT' "$T/alerts") ($(cat "$T/alerts"))"
on pc do_spl_lane_map "${F[@]}" "${A[@]}" >/dev/null
[[ "$(grep -c '^Cleared .* min open, nothing to do\..*Was: \*\*ALERT\*\* lane map on box-desk' "$T/alerts")" -eq 2 && ! -e "$T/alert-dir/lane-map.hub-down.box-desk" ]] &&
  pass "the hub answers: the open alert is edited to Cleared, its record goes" || fail "clear: $(cat "$T/alerts")"
on pc do_spl_lane_map "${F[@]}" "${A[@]}" >/dev/null
on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_DOWN=1 >/dev/null
[[ "$(grep -c '^\*\*ALERT' "$T/alerts")" -eq 3 && "$(grep -c '^Cleared' "$T/alerts")" -eq 2 ]] &&
  pass "control: a second hub read clears nothing more; the next outage inside 15 min edits the same post back (case 25), the stub's 3rd body" || fail "next outage: $(cat "$T/alerts")"
echo "$(( $(date +%s) - 901 ))" >"$T/alert-dir/lane-map.hub-down.box-desk"
on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_DOWN=1 >/dev/null
[[ "$(grep -c '^\*\*ALERT' "$T/alerts")" -eq 4 ]] &&
  pass "an epoch-only stamp from before (no post id) 15 min old is posted again" || fail "old stamp: $(cat "$T/alerts")"
rm -rf "$T/alert-dir"
rm -f "$T/hub/reads"
out="$(on pc "$CLOCK"'do_spl_lane_map; echo "clock $SECONDS"' "${F[@]}" "${A[@]}" HUB_DOWN=1 LANE_HUB_TRIES=9 LANE_HUB_BACKOFF=1 LANE_HUB_BUDGET=3)"
[[ "$(reads)" -eq 3 && "$(tail -1 <<<"$out")" == "clock 2" ]] && pass "the budget bounds the tries: 3 reads, the last at 2 s, for 9 tries asked, 3 s budget" ||
  fail "budget: $(reads) reads, $(tail -1 <<<"$out")"
out="$(on pc do_spl_lane_map "${F[@]}" "${A[@]}" HUB_DOWN=1 LANE_FORMAT=json | tail -1)"
[[ "$(jq -r '"\(.hub) \(.hub_tries)"' <<<"$out" 2>/dev/null)" == "unreachable 3" ]] && pass "json: hub unreachable, hub_tries 3" || fail "json fallback: $out"
# a HUNG try is cut at its share of the budget (SPL-3503): before, try 1 ran
# under the whole budget, so one hung call was the fallback after "1 tries".
# The bound is the tries and each try's cut, read from the stub: the action's
# wall time also holds git, the alert and the check, which a loaded box
# stretches (17 s on sat at load ~85 against a 16 s wall bound, c-436, n=1).
# The wall clock only guards against an uncut try (the hang is a 60 s sleep).
# The hang on every try is cut at LANE_TIMEOUT=1, its 3 tries took 24 s with the
# default cuts; those (7 s each) are asserted on CLOCK in 15b (SPL-10288).
cuts() { paste -sd' ' "$T/hub/cuts" 2>/dev/null; }
# beside the two hang cases, for its own 2 s wait; read in case 18
printf '#!/usr/bin/env bash\ntrap "" TERM\nexec sleep 20\n' >"$T/bin/spool-deaf"; chmod +x "$T/bin/spool-deaf"
{ s0=$SECONDS
  on pc 'spl_lane_spool lane --fleet main' LANE_HUB_CMD= SPL_SPOOL="$T/bin/spool-deaf" LANE_TIMEOUT=1 LANE_DESK_DIR="$T" \
    LANE_DESK_BOX=box-desk SPL_HUB_URL=http://127.0.0.1:9 LANE_TENANT=t1 >/dev/null 2>&1
  echo "$? $(( SECONDS - s0 ))" >"$T/deaf.out"; } &
deaf_pid=$!
H=(LANE_HUB_CMD="$T/bin/hub-timed" LANE_ALERT_CMD="tee -a $T/alerts-hang" LANE_ALERT_DIR="$T/alert-dir-hang")
rm -rf "$T/hub/reads" "$T/hub/cuts" "$T/alerts-hang" "$T/alert-dir-hang"
s0=$SECONDS hung=0
out="$(on pc do_spl_lane_map "${F[@]}" "${H[@]}" HUB_HANG_FIRST=1 LANE_HUB_BUDGET=6 LANE_FORMAT=json | tail -1)"; rc=$?
el=$(( SECONDS - s0 ))
[[ $rc -eq 0 && "$(jq -r '"\(.hub) \(.hub_tries)"' <<<"$out" 2>/dev/null)" == "ok 2" && "$out" == *c-101* && "$(reads)" -eq 2 &&
  ! -e "$T/alerts-hang" && "$(cuts)" == "2 "* && $el -lt 45 ]] &&
  pass "a hub that hangs on try 1, bound by the cut not the wall clock: try 1 cut at 2 s (6 s budget / 3 tries), try 2 answers, hub_tries 2, no alert (cuts $(cuts), ${el} s)" ||
  fail "hang once (rc=$rc, reads=$(reads), cuts=$(cuts), ${el} s, alerts=$(cat "$T/alerts-hang" 2>/dev/null)): $out"
hung="$(head -1 "$T/hub/cuts")"
rm -rf "$T/hub/reads" "$T/hub/cuts" "$T/alerts-hang" "$T/alert-dir-hang"
s0=$SECONDS
out="$(on pc 'LANE_CHECK=z/nobody-owns-this do_spl_lane_map' "${F[@]}" "${H[@]}" HUB_HANG_FIRST=99 LANE_TIMEOUT=1 LANE_AGENT=c-921)"; rc=$?
el=$(( SECONDS - s0 ))
[[ $rc -eq 5 && "$out" == *"LOCAL-ONLY: the hub did not answer after 3 tries"* && "$(grep -cx free <<<"$out")" -eq 0 && "$(reads)" -eq 3 &&
  "$(grep -c ', 3 tries (last try timed out after ' "$T/alerts-hang")" -eq 1 && "$(cuts)" == "1 1 1" && $el -lt 45 ]] &&
  pass "a hub that hangs every try, bound by tries and cuts not the wall clock: 3 tries each killed at its cut, LOCAL-ONLY, exit 5 (cuts $(cuts), ${el} s)" ||
  fail "hang always (rc=$rc, reads=$(reads), cuts=$(cuts), ${el} s, alerts=$(cat "$T/alerts-hang" 2>/dev/null)): $out"
hung=$(( hung + $(paste -sd+ "$T/hub/cuts") )) # the seconds really hung, for case 26

# 15b. the read of every row: two tries of 10 s (SPL-10312). The stub spends no
# time: a try whose cut is not above the seconds its answer needs fails as cut.
# The live read beside the last try is not counted; HUB_LIVE is what it does.
cat >"$T/bin/hub-needs" <<STUB
#!/usr/bin/env bash
case " \$* " in *" --agent "*) exec "$T/bin/hub" "\$@" ;; esac
case "\${HUB_LIVE:-}:\$*" in down:*"--state live"*) exit 1 ;; empty:*"--state live"*) exit 0 ;; ok:*"--state live"*) exec "$T/bin/hub" "\$@" ;; esac
echo "\$LANE_TIMEOUT" >>"\$HUB_DIR/cuts"
read -r -a need <<<"\$HUB_NEEDS"
n=\$(wc -l <"\$HUB_DIR/cuts")
(( LANE_TIMEOUT > \${need[n - 1]:-\${need[-1]}} )) || exit 124
exec "$T/bin/hub" "\$@"
STUB
chmod +x "$T/bin/hub-needs"
# needs <seconds per try> <env...>: "<hub state> <hub_tries> <cuts>" of one map.
# On CLOCK, so a slow runner spends none of the budget.
needs() {
  local s="$1"; shift
  rm -f "$T/hub/cuts"
  on pc "${CLOCK}do_spl_lane_map" "${F[@]}" LANE_HUB_CMD="$T/bin/hub-needs" LANE_ALERT_CMD=true LANE_ALERT_DIR="$T/alert-dir-needs" \
    LANE_HUB_BACKOFF="1 2" LANE_FORMAT=json HUB_NEEDS="$s" "$@" | tail -1 | jq -r '"\(.hub) \(.hub_tries)"' | tr '\n' ' '
  cuts
}
out="$(needs 8 LANE_ALL=1)"
[[ "$out" == "ok 1 10" ]] && pass "every row, an answer that needs 8 s: try 1 (10 s) gets it" || fail "slow full read: $out"
out="$(needs "60 7" LANE_ALL=1 HUB_LIVE=ok)"
[[ "$out" == "ok 2 10 10" ]] && pass "every row, try 1 cut: try 2 (10 s) gets an answer that needs 7 s" || fail "second full try: $out"
out="$(needs "60 6")"
[[ "$out" == "ok 2 7 7" ]] && pass "control: the live rows keep equal shares of 3 tries ($out)" || fail "live shares: $out"
out="$(needs 60)"
[[ "$out" == "unreachable 3 7 7 7" ]] && pass "no try answers: 3 tries cut at 7 s each ((24 s budget - backoff 1 2) / 3, SPL-5685)" || fail "default cuts: $out"
out="$(needs 60 LANE_ALL=1 HUB_LIVE=ok LANE_TIMEOUT=6) $(needs 60 LANE_ALL=1 HUB_LIVE=ok LANE_HUB_BUDGET=2)"
[[ "$out" == "unreachable 2 6 6 unreachable 2 1 1" ]] && pass "a try is at most LANE_TIMEOUT, at least 1 s" || fail "share bounds: $out"
# only the every-row read fails: what the live read beside it did is in the alert
nalert() {
  rm -rf "$T/alert-dir-needs" "$T/alerts-n"
  needs 60 LANE_ALL=1 LANE_ALERT_CMD="tee -a $T/alerts-n" HUB_LIVE="$1" >/dev/null; cat "$T/alerts-n"
}
out="$(nalert ok)"
[[ "$out" == *"the list of every lane row did not arrive"*"the check of the live lanes works"* && "$out" != *LOCAL-ONLY* && "$out" != *do_check_hub_deploy* ]] &&
  pass "every row fails, the live read works: the alert says so, no LOCAL-ONLY for --check" || fail "live-works alert: $out"
for c in down empty; do
  out="$(nalert "$c")"
  [[ "$out" == *"no complete answer from the hub"*LOCAL-ONLY*do_check_hub_deploy* && "$out" != *"live lanes works"* ]] &&
    pass "control: the live read is $c too: the hub's alert as before" || fail "live $c alert: $out"
done
printf '#!/bin/sh\nexit 0\n' >"$T/bin/hub-empty"; chmod +x "$T/bin/hub-empty"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_HUB_CMD="$T/bin/hub-empty" LANE_ALERT_CMD=true LANE_ALERT_DIR="$T/alert-dir-needs" LANE_FORMAT=json | tail -1 | jq -r .hub)"
[[ "$out" == unreachable ]] && pass "an empty answer (rc 0) is no answer, never 'no lanes'" || fail "empty answer: $out"

# 15c. a dry run sends no alert (SPL-10312)
dn_log="$T/dry.log"; dn_rec="$T/alert-dir-dry/lane-map.hub-down.box-desk"
printf '#!/bin/sh\necho "$LANE_ALERT_OP" >>"%s"; echo m-1\n' "$dn_log" >"$T/bin/alert-op"; chmod +x "$T/bin/alert-op"
dmap() { on pc do_spl_lane_map "${F[@]}" LANE_ALERT_CMD="$T/bin/alert-op" LANE_ALERT_DIR="$T/alert-dir-dry" "$@"; }
dops() { paste -sd, "$dn_log" 2>/dev/null; }
out="$(dmap HUB_DOWN=1 DRY_RUN=1)"
[[ -z "$(dops)" && ! -e "$dn_rec" && "$out" == *"DRY_RUN the lane-map alert of box-desk is not sent: **ALERT**"* ]] &&
  pass "DRY_RUN=1, the hub down: the alert is printed, not posted, no record" || fail "dry post: $(dops) / $out"
dmap HUB_DOWN=1 >/dev/null; s1="$(dops)"; dmap DRY_RUN=1 >/dev/null
[[ "$s1" == post && "$(dops)" == post && -s "$dn_rec" ]] && pass "DRY_RUN unset posts as before; a dry read that works clears nothing, the record stays" || fail "dry clear: $s1 / $(dops)"
dmap DRY_RUN=0 >/dev/null; dmap HUB_DOWN=1 DRY_RUN=1 >/dev/null; s1="$(dops)"; dmap HUB_DOWN=1 DRY_RUN=0 >/dev/null
[[ "$s1" == post,clear && "$(dops)" == post,clear,reopen ]] && pass "a dry return re-opens nothing; DRY_RUN=0 clears and re-opens" || fail "dry reopen: $s1 / $(dops)"

# 16. the cordon in the BOX-0 row
FUT=$(( $(date +%s) + 3600 ))
mkdir -p "$T/sat/spool/dispatch/cordon"
printf 'until=%s at=t by=test min=60\n' "$FUT" >"$T/sat/spool/dispatch/cordon/box-desk"
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" >/dev/null
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | .scope' "$T/hub/main.json")"
[[ "$row" == "mem_kb=8388608 cordon=box-desk:$FUT ws=- live="* ]] &&
  pass "sat's BOX-0 row publishes the cordon it wrote, before live=, at once (the row is 0 s old): '$row'" || fail "BOX-0 cordon: $row"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_FORMAT=json LANE_ALL=1 | tail -1)"
[[ "$(jq -c '.load[] | select(.box == "sat") | .cordon' <<<"$out")" == "{\"box-desk\":$FUT}" ]] &&
  pass "pc's json load reads sat's published cordon as {\"box-desk\": until}" || fail "load cordon: $(jq -c '.load' <<<"$out")"
printf 'until=%s at=t by=test min=60\n' "$(( $(date +%s) - 60 ))" >"$T/sat/spool/dispatch/cordon/box-desk"
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" >/dev/null
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | .scope' "$T/hub/main.json")"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_FORMAT=json LANE_ALL=1 | tail -1)"
[[ "$row" != *cordon=* && "$(jq -c '.load[] | select(.box == "sat") | .cordon' <<<"$out")" == "{}" ]] &&
  pass "control: an expired marker is no cordon= ('$row') and {} in the load" || fail "expired cordon: $row / $(jq -c '.load' <<<"$out")"
rm -rf "$T/sat/spool/dispatch/cordon"

# 17. the Claude login mode in the BOX-0 row (SPL-5695): a fresh backup line ->
# acct=<own label> lm=backup before live=, wk=claude:<the backup's %>, and the
# row rewritten at once (it is 0 s old); back to own -> acct= only, at once
mkdir -p "$LOGIN_STATE_DIR"
printf '%s backup acct-11111111 acct-22222222 91 1893486400 40 /x/.claude-2 own at 91%%\n' "$(date +%s)" >"$LOGIN_STATE_DIR/login-mode"
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" >/dev/null
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | .scope' "$T/hub/main.json")"
[[ "$row" == *" wk=claude:40"* && "$row" == *" acct=acct-11111111 lm=backup ws=- live="* ]] &&
  pass "17. a backup login: wk=claude:<backup %>, acct= and lm=backup before live=, at once: '$row'" || fail "17. backup row: $row"
printf '%s own acct-11111111 acct-22222222 50 1893486400 40 /x/.claude-2 own at 50%%\n' "$(date +%s)" >"$LOGIN_STATE_DIR/login-mode"
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" >/dev/null
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | .scope' "$T/hub/main.json")"
[[ "$row" != *lm=* && "$row" != *wk=claude:40* && "$row" == *" acct=acct-11111111 ws=- live="* ]] &&
  pass "17. back to own: acct= only, no lm=, rewritten at once: '$row'" || fail "17. own row: $row"
rm -f "$LOGIN_STATE_DIR/login-mode"

# 18. SPL-7104: sat's claude usage ask throttled (429 + Retry-After, kept in
# <kept>.usage), no reading of its own; pc's row on the SAME login (wka=) read
# 14 % 300 s ago -> sat publishes that reading (source peer, pc's read time),
# so a pick on any box reads it, and names its own login (wka=). Another
# login's row -> nothing borrowed, no wk=.
NOW=$(date +%s); RST=$(( NOW + 86400 )); mkdir -p "$T/q18"
printf '%s 3600 0 a000000000000 -\n' "$(( NOW - 100 ))" >"$T/q18/kept.usage"
printf 'a000000000000 kfb930cf7d3d5\n' >"$T/q18/kept.account"
pc18() {
  jq -c --arg s "mem_kb=1 wk=claude:14@$RST wkr=claude:usage:$(( NOW - 300 )) wka=claude:$1 live=" \
    '.lanes = ([.lanes[] | select(.agent_id != "BOX-0")] + [{agent_id: "BOX-0", agent_box: "box-desk", scope: $s, state: "live", age_s: 30}])' \
    "$T/hub/main.json" >"$T/hub/main.json.new" && mv "$T/hub/main.json.new" "$T/hub/main.json"; }
pc18 kfb930cf7d3d5
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" LANE_QUOTA_STATE="$T/q18/kept" LANE_QUOTA_CMD=echo >/dev/null
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | .scope' "$T/hub/main.json")"
[[ "$row" == *" wk=claude:14@$RST wkr=claude:peer:$(( NOW - 300 )) wka=claude:kfb930cf7d3d5 ws=- live="* ]] &&
  pass "18. RED CONTROL (FAILs on ebf66c279: no wk=) sat throttled, pc on the same login read 14 %: sat's row carries it, source peer, and wka=: '$row'" ||
  fail "18. borrow row: $row"
pc18 k000000000000
on sat do_spl_lane_map "${F[@]}" LANE_PANES_CMD="cat $T/panes" LANE_MEMINFO="$T/meminfo" LANE_QUOTA_STATE="$T/q18/kept" LANE_QUOTA_CMD=echo >/dev/null
row="$(jq -r '.lanes[] | select(.agent_id == "BOX-0" and .agent_box == "sat") | .scope' "$T/hub/main.json")"
[[ "$row" != *wk=* && "$row" != *wka=* ]] &&
  pass "18. CONTROL pc on another login: nothing borrowed, no wk=, no wka=: '$row'" || fail "18. other login row: $row"
rm -rf "$T/q18"

# refusals
out="$(on pc do_spl_lane_put "${F[@]}" LANE_AGENT=cle-1)"; rc=$?
[[ $rc -eq 1 ]] && pass "a bad agent id is refused" || fail "bad id rc=$rc"
out="$(on pc do_spl_lane_put LANE_FLEET=Main LANE_AGENT=c-901)"; rc=$?
[[ $rc -eq 1 && "$out" == *"LANE_FLEET must be"* ]] && pass "a bad fleet name is refused" || fail "bad fleet rc=$rc: $out"
# a legacy id (specs/061 §0) is refused on a write past its cutoff, with the
# new-form hint; CONTROL: the same put before the cutoff is accepted
out="$(on pc do_spl_lane_put "${F[@]}" SPOOL_NOW=2026-10-04T00:00:00Z LANE_AGENT=CLE-77920)"; rc=$?
[[ $rc -eq 1 && "$out" == *"LANE_AGENT must be an agent id like c-042, got 'CLE-77920'"* ]] &&
  pass "a legacy id past the cutoff is refused, the hint names the new form" || fail "legacy past cutoff (rc=$rc): $out"
out="$(on pc do_spl_lane_put "${F[@]}" SPOOL_NOW=2026-10-03T12:00:00Z LANE_AGENT=CLE-77920)"; rc=$?
[[ $rc -eq 0 ]] && pass "control: the same legacy id before the cutoff is accepted" || fail "legacy before cutoff (rc=$rc): $out"

# SPL-4962: a retired id takes one write past its cutoff, closing the row it
# left. Rows seeded before the cutoff; the same id on two boxes closes one.
PAST=SPOOL_NOW=2026-10-04T00:00:00Z; BEFORE=SPOOL_NOW=2026-10-03T12:00:00Z
row_state() { jq -r --arg a "$1" --arg b "$2" '[.lanes[] | select(.agent_id == $a and .agent_box == $b)][0] | "\(.state // "none") \(.scope // "")"' "$T/hub/main.json"; }
on pc do_spl_lane_put "${F[@]}" "$BEFORE" LANE_AGENT=CLE-77921 LANE_BOX=box-desk LANE_SCOPE='old lane' LANE_TOPIC=unknown LANE_ISSUE=unknown >/dev/null
on pc do_spl_lane_put "${F[@]}" "$BEFORE" LANE_AGENT=CLE-77921 LANE_BOX=sat LANE_SCOPE='old lane' LANE_TOPIC=unknown LANE_ISSUE=unknown >/dev/null
out="$(on pc do_spl_lane_put "${F[@]}" "$PAST" LANE_AGENT=CLE-77921 LANE_BOX=sat LANE_STATE=live)"; rc=$?
[[ $rc -eq 1 && "$out" == *"got 'CLE-77921'"* && "$(row_state CLE-77921 sat)" == "live old lane" ]] &&
  pass "control: a retired id stays refused on a live write, its row untouched" || fail "retired live (rc=$rc): $out / $(row_state CLE-77921 sat)"
out="$(on pc do_spl_lane_put "${F[@]}" "$PAST" LANE_AGENT=CLE-77921 LANE_BOX=sat LANE_STATE=done)"; rc=$?
[[ $rc -eq 0 && "$(row_state CLE-77921 sat)" == "done old lane" && "$(row_state CLE-77921 box-desk)" == "live old lane" ]] &&
  pass "a retired id's row closes past the cutoff, keeps its fields, its other box's row stays live" ||
  fail "retired done (rc=$rc): $out / sat $(row_state CLE-77921 sat) / box-desk $(row_state CLE-77921 box-desk)"
out="$(on pc do_spl_lane_put "${F[@]}" "$PAST" LANE_AGENT=CLE-77999 LANE_BOX=sat LANE_STATE=done)"; rc=$?
[[ $rc -eq 1 && "$out" == *"no row of CLE-77999@sat"* && "$(row_state CLE-77999 sat)" == "none " ]] &&
  pass "a retired id with no row is refused, a done write mints none" || fail "retired no row (rc=$rc): $out / $(row_state CLE-77999 sat)"
out="$(on pc do_spl_lane_put "${F[@]}" "$PAST" LANE_AGENT=ORC-1 LANE_BOX=sat LANE_STATE=done)"; rc=$?
[[ $rc -eq 1 && "$out" == *"got 'ORC-1'"* ]] &&
  pass "control: only a legacy agent id gets the close, ORC-1 is still refused" || fail "ORC-1 done (rc=$rc): $out"

# 17. a hub done row over a lane running here (SPL-5003)
D=(LANE_FLEET=dn LANE_MEMINFO="$T/meminfo")
for id in c-741 c-742 c-743 c-744 c-746 c-748 c-749 c-750; do lane pc "$id" dn; done
mkdir -p "$T/pc/csi-spl-wt/c-742/d" "$T/pc/csi-spl-wt/c-748/w" "$T/pc/csi-spl-wt/c-749/w"
echo z >"$T/pc/csi-spl-wt/c-742/d/z.txt"
echo z >"$T/pc/csi-spl-wt/c-748/w/done-here.txt"
echo z >"$T/pc/csi-spl-wt/c-749/w/no-row-here.txt"
jq -n -c '{agent_box: "box-desk", repo: "csi-spl", branch: "from-hub", scope: "s", files: ["e/landed.txt"], topic: "t", state: "done", age_s: 60} as $r
  | {lanes: [($r + {agent_id: "c-741"}), ($r + {agent_id: "c-742"}), ($r + {agent_id: "c-743"}),
             ($r + {agent_id: "c-744", state: "live", files: ["q/own.txt"]}), ($r + {agent_id: "c-745"}),
             ($r + {agent_id: "c-746", agent_box: "sat"}),
             ($r + {agent_id: "c-748"}), ($r + {agent_id: "c-748", agent_box: "sat", state: "live", files: ["q/sat.txt"]}),
             ($r + {agent_id: "c-749", agent_box: "sat", state: "live", files: ["q/sat.txt"]}),
             ($r + {agent_id: "c-750", state: "live", files: ["q/own.txt"]}), ($r + {agent_id: "c-750", agent_box: "sat"})]}' >"$T/hub/dn.json"
printf '0 c-741@box-desk\n0 c-742@box-desk\n1 c-743@box-desk\n0 c-744@box-desk\n0 c-745@box-desk\n0 c-746@box-desk\n0 c-748@box-desk\n0 c-749@box-desk\n0 c-750@box-desk\n' >"$T/panes-d"
# the map of the same settings is made once and kept: the rows of eight ids are read from it
dn_row() {
  local a="$1" k; shift; k="$T/dn.$(cksum <<<"$*" | tr ' ' .)"
  [[ -s "$k" ]] ||
    on pc 'LANE_FORMAT=json LANE_ALL=1 do_spl_lane_map' "${D[@]}" "$@" | tail -1 >"$k"
  jq -c --arg a "$a" '[.lanes[] | select(.agent_id == $a) | "\(.agent_box) \(.state) \(.src)"]' "$k"
}
out="$(dn_row c-741 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["box-desk live local"]' ]] && pass "hub done + a live pane here: the one row is the local one, live, src local" || fail "done over live: $out"
out="$(dn_row c-744 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["box-desk live hub+local"]' ]] && pass "control: hub live + local live stays one row, hub+local" || fail "live + live: $out"
out="$(dn_row c-745 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["box-desk done hub"]' ]] && pass "control: hub done + no local stays the done row, src hub" || fail "done, no local: $out"
out="$(dn_row c-743 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["box-desk done hub+local"]' ]] && pass "a closed lane's idle worktree (dead pane) does not come back: the done row wins" || fail "dead pane: $out"
out="$(dn_row c-741 LANE_PANES_CMD=false)"
[[ "$out" == '["box-desk done hub+local"]' ]] && pass "tmux unreadable: no pane measured, the done row wins" || fail "no tmux: $out"
out="$(dn_row c-746 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["sat done hub+local","box-desk live local"]' ]] && pass "a done row of another box stays, beside the local row of this one" || fail "other box: $out"
out="$(dn_row c-748 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["sat live hub+local","box-desk live local"]' ]] && pass "done here, live on another box: this box's row is the local one, the other box's stays" || fail "done here, live there: $out"
out="$(dn_row c-749 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["sat live hub+local","box-desk live local"]' ]] && pass "no row here, live on another box: the local row shows too" || fail "no row here: $out"
out="$(dn_row c-750 LANE_PANES_CMD="cat $T/panes-d")"
[[ "$out" == '["box-desk live hub+local","sat done hub+local"]' ]] && pass "control: live here, done on another box: both hub rows stay, no local row" || fail "live here, done there: $out"
out="$(on pc do_spl_lane_map "${D[@]}" LANE_PANES_CMD="cat $T/panes-d")"
grep -E '^c-741@box-desk +live .* local$' <<<"$out" >/dev/null && [[ "$out" != *c-743@* ]] &&
  pass "the default map shows the running lane, though it has no age, and not the idle one" || fail "default map: $out"
dchk() { on "$1" "LANE_CHECK=$2 LANE_AGENT=c-747 do_spl_lane_map" "${D[@]}" LANE_PANES_CMD="${3:-false}" "${@:4}" 2>&1; }
out="$(dchk pc d/z.txt "cat $T/panes-d")"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "d/z.txt owned by c-742@box-desk c-742-dn (changed in its worktree; no files recorded)" ]] &&
  pass "--check on a path the running lane changed: exit 3, not free" || fail "check changed path (rc=$rc): $out"
out="$(dchk pc w/done-here.txt "cat $T/panes-d")"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "w/done-here.txt owned by c-748@box-desk c-748-dn (changed in its worktree; no files recorded)" ]] &&
  pass "--check with the same id live on another box, done here: exit 3, not free" || fail "check done here (rc=$rc): $out"
out="$(dchk pc w/no-row-here.txt "cat $T/panes-d")"; rc=$?
[[ $rc -eq 3 && "$(head -1 <<<"$out")" == "w/no-row-here.txt owned by c-749@box-desk c-749-dn (changed in its worktree; no files recorded)" ]] &&
  pass "--check with no row here, live on another box: exit 3, not free" || fail "check no row here (rc=$rc): $out"
out="$(dchk pc e/landed.txt "cat $T/panes-d")"; rc=$?
# the live read has no done row: c-745's live pane with no live row is unknown (SPL-7785)
[[ $rc -eq 4 && "$out" != *"owned by"* && "$(grep '^unknown: ' <<<"$out" | cut -d' ' -f2 | paste -sd,)" == c-745@box-desk ]] &&
  pass "--check on a file only the done row names: not owned, the worktree is what is measured (c-745, a pane with no live row, unknown)" || fail "check done files (rc=$rc): $out"
out="$(dchk pc d/z.txt false LANE_ALL=1)"; rc=$?
[[ $rc -eq 0 && "$(head -1 <<<"$out")" == free ]] && pass "control: no pane read, every row read, the same path reads free" || fail "check no panes (rc=$rc): $out"
out="$(dchk sat d/z.txt)"; rc=$?
# SPL-7785 lifts the known limit: box-desk's BOX-0 row names c-742's pane
[[ $rc -eq 4 && "$(grep -cx free <<<"$out")" -eq 0 && "$out" == *"unknown: c-742@box-desk "* ]] &&
  pass "another box with only the done row no longer says free: c-742's pane is in box-desk's report, unknown" || fail "check other box (rc=$rc): $out"

# 18. what failed: each try's rc and error reach the log and the alert. The
# harness runs with LANE_HUB_BACKOFF=0, so a try's cut is 24 s / 3 = 8 s
cat >"$T/bin/hub-124" <<'STUB'
#!/usr/bin/env bash
case " $* " in *" --agent "*) exit 0 ;; esac
echo "read lanes: websocket: failed to read frame (stalled after 102400 bytes)" >&2
exit 124
STUB
printf '#!/usr/bin/env bash\necho "{\\"fleet\\":\\"main\\"}"\n' >"$T/bin/hub-nolist"
chmod +x "$T/bin/hub-124" "$T/bin/hub-nolist"
E=(LANE_ALERT_CMD="tee -a $T/alerts-err" LANE_ALERT_DIR="$T/alert-dir-err")
rm -rf "$T/alerts-err" "$T/alert-dir-err"
out="$(on pc do_spl_lane_map "${F[@]}" "${E[@]}" LANE_HUB_CMD="$T/bin/hub-124" 2>&1)"; rc=$?
err='read lanes: websocket: failed to read frame [stalled after 102400 bytes]'
tries="$(grep '^WARN the hub read try [123]/3: ' <<<"$out")"
[[ $rc -eq 0 && "$(wc -l <<<"$tries")" -eq 3 && "$(grep -cF "/3: timed out after 8 s, rc 124: $err" <<<"$tries")" -eq 3 &&
  "$out" == *"WARN no complete answer from the hub in "*" s (3 tries, last: timed out after 8 s, rc 124: $err)"* ]] &&
  pass "each try's rc and error are in the log (3 WARN lines), the fallback line names the last one" ||
  fail "try log (rc=$rc): $out"
a="$(cat "$T/alerts-err" 2>/dev/null)"
[[ "$(grep -c '^\*\*ALERT' <<<"$a")" -eq 1 && "$a" == *"no complete answer from the hub in "*" s, 3 tries (last try timed out after 8 s, rc 124: $err; fleet main), so"* &&
  "$a" != *"did not answer"* ]] &&
  pass "the alert says what failed: no complete answer in N s, the last try timed out, its error" || fail "alert text: $a"
fp="$(python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import importlib.util as u
s = u.spec_from_file_location("f", sys.argv[1] + "/alert-issue-fold.py"); m = u.module_from_spec(s); s.loader.exec_module(m)
print(m.norm(sys.stdin.read()))' "$PROJ_ROOT/src/bash/scripts" <<<"$a" 2>&1)"
[[ "$fp" != *stalled* && "$fp" != *websocket* && "$fp" == "lane map on box-desk: no complete answer from the hub in s tries so the lane map"* ]] &&
  pass "the error sits in the parentheses the alert fold strips: one fingerprint whatever the error ('$fp')" || fail "fingerprint: $fp"
rm -rf "$T/alert-dir-err"
# 18b. a box with no DNS is "<box> offline, not the hub" (SPL-5685). The stub
# prints the real home-box line of 2026-11-13 16:39:03Z (orchestrator relay aef29ded,
# csi-spl-orc log, pid 478330), the host replaced by example.com; the log
# line ended after `[::1]:53: `. RED on the action before it: "failed, rc 1"
# and an alert that says "check the hub".
cat >"$T/bin/hub-dns" <<'STUB'
#!/usr/bin/env bash
case " $* " in *" --agent "*) exit 0 ;; esac
echo 'spool: hub unreachable: failed to WebSocket dial: failed to send handshake request: Get "https://api.example.com/v1/ws": dial tcp: lookup api.example.com on [::1]:53: read udp [::1]:53050->[::1]:53: ' >&2
exit 1
STUB
chmod +x "$T/bin/hub-dns"
rm -rf "$T/alerts-dns"
DNS_A=(LANE_ALERT_CMD="tee -a $T/alerts-dns" LANE_ALERT_DIR="$T/alert-dir-dns" LANE_HUB_CMD="$T/bin/hub-dns")
out="$(on pc do_spl_lane_map "${F[@]}" "${DNS_A[@]}" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$(grep -c '^WARN the hub read try [123]/3: box-desk offline, not the hub: no DNS or no route, rc 1: spool: hub unreachable: ' <<<"$out")" -eq 3 &&
  "$out" == *"LOCAL-ONLY: box-desk is offline (no DNS or no route), not the hub, after 3 tries"* ]] &&
  pass "the real home-box DNS stderr: each try reads 'box-desk offline, not the hub', the map opens LOCAL-ONLY: box-desk is offline" || fail "dns tries (rc=$rc): $out"
a="$(cat "$T/alerts-dns" 2>/dev/null)"
[[ "$(grep -c '^\*\*ALERT\*\* lane map on box-desk: box-desk offline, not the hub: no DNS or no route for ' <<<"$a")" -eq 1 && "$a" == *"check the network of box-desk"* && "$a" != *do_check_hub_deploy* ]] &&
  pass "the DNS alert names the box offline, not the hub, and sends no one to check the hub" || fail "dns alert: $a"
for i in 1 2 3; do on pc do_spl_lane_map "${F[@]}" "${DNS_A[@]}" LANE_ALERT_GAP_S=0 >/dev/null 2>&1; done
[[ "$(grep -c '^\*\*ALERT' "$T/alerts-dns")" -eq 1 ]] &&
  pass "proof count: 4 failed maps of one outage, gap 0, ONE alert" || fail "dns alerts per outage: $(grep -c '^\*\*ALERT' "$T/alerts-dns")"
out="$(on pc do_spl_lane_map "${F[@]}" "${E[@]}" LANE_HUB_CMD="$T/bin/hub-124" 2>&1)"
[[ "$out" != *"offline, not the hub"* ]] && pass "control: a timeout stderr is not called offline" || fail "timeout called offline: $out"
rm -rf "$T/alert-dir-err" "$T/alert-dir-dns"
# 18b2. the tries time out while the hub answers plain https: "slow network of
# <box>" and the step, never "check the hub" (SPL-10013). Controls: https fails
# too, a refusal, and a try that waited for the hub's own answer (both with
# https up) are the hub's alert as before.
cat >"$T/bin/hub-step" <<'STUB'
#!/usr/bin/env bash
case " $* " in *" --agent "*) exit 0 ;; esac
echo 'spool: hub unreachable: no answer in the '"${STEP//_/ }"': failed to WebSocket dial: terminated signal received' >&2
exit "${STEP_RC:-124}"
STUB
chmod +x "$T/bin/hub-step"
slow() { rm -rf "$T/alerts-slow" "$T/alert-dir-slow"
  on pc do_spl_lane_map "${F[@]}" LANE_ALERT_CMD="tee -a $T/alerts-slow" LANE_ALERT_DIR="$T/alert-dir-slow" LANE_HUB_CMD="$T/bin/hub-step" "$@" 2>&1; }
out="$(slow LANE_HTTPS_CMD=true STEP=name_lookup)"; a="$(cat "$T/alerts-slow")"
[[ "$out" == *"LOCAL-ONLY: slow network of box-desk, not the hub, after 3 tries"* && "$a" == "**ALERT** lane map on box-desk: slow network of box-desk, not the hub:"* &&
  "$a" == *"no answer in the name lookup"* && "$a" != *do_check_hub_deploy* ]] &&
  pass "https answers, the tries time out: slow network of box-desk, the step named, no one sent to the hub" || fail "slow network: $out / $a"
for c in "LANE_HTTPS_CMD=false STEP=name_lookup" "LANE_HTTPS_CMD=true STEP=name_lookup STEP_RC=1" "LANE_HTTPS_CMD=true STEP=upgrade_answer"; do
  # shellcheck disable=SC2086 # settings, split on purpose
  out="$(slow $c)"; a="$(cat "$T/alerts-slow")"
  [[ "$out" == *"LOCAL-ONLY: the hub did not answer after 3 tries"* && "$a" == *do_check_hub_deploy* && "$a" != *"slow network"* ]] &&
    pass "control ($c): the hub's alert as before" || fail "slow control ($c): $out / $a"
done
# 18c. only a complete read of the same scope clears the alert (SPL-9379).
# The stub fails the every-row read (no --state) while $HUB_DIR/all-bad is
# there and the live read while live-bad is, with the stderr in that file.
cat >"$T/bin/hub-scope" <<'STUB'
#!/usr/bin/env bash
case " $* " in *" --agent "*) ;; *" --state live "*) bad="$HUB_DIR/live-bad" ;; *) bad="$HUB_DIR/all-bad" ;; esac
[[ -n "${bad:-}" && -e "$bad" ]] && { cat "$bad" >&2; exit 1; }
exec "$(dirname "$0")/hub" "$@"
STUB
chmod +x "$T/bin/hub-scope"
SC=(LANE_ALERT_CMD="tee -a $T/alerts-sc" LANE_ALERT_DIR="$T/alert-dir-sc" LANE_HUB_CMD="$T/bin/hub-scope")
sc_rec="$T/alert-dir-sc/lane-map.hub-down.box-desk"
sc_map() { on pc do_spl_lane_map "${F[@]}" "${SC[@]}" "$@" 2>&1; }
sc_n() { echo "$(grep -c '^\*\*ALERT' "$T/alerts-sc" 2>/dev/null) $(grep -c '^Cleared' "$T/alerts-sc" 2>/dev/null)"; }
closed='spool: hub unreachable: socket closed'
: >"$T/alerts-sc"
echo "$closed" >"$T/hub/all-bad"
sc_map LANE_ALL=1 >/dev/null; out="$(sc_map)"; sc_map LANE_ALL=1 >/dev/null
[[ "$(sc_n)" == "1 0" && -s "$sc_rec" && "$out" == *c-101@sat* && "$out" != *LOCAL-ONLY* && "$out" == *"stays open"* ]] &&
  pass "every-row read fails, live read works, every-row read fails: ONE alert, not cleared in between" || fail "scope all (alerts, clears: $(sc_n)): $out"
rm -f "$T/hub/all-bad"
sc_map LANE_ALL=1 >/dev/null
[[ "$(sc_n)" == "1 1" && ! -e "$sc_rec" ]] && pass "the complete every-row read clears it, its record goes" || fail "scope all clear: $(sc_n)"
: >"$T/alerts-sc"
echo "$closed" >"$T/hub/live-bad"
sc_map >/dev/null; sc_map LANE_ALL=1 >/dev/null; s1="$(sc_n)"
rm -f "$T/hub/live-bad"
sc_map >/dev/null
[[ "$s1" == "1 0" && "$(sc_n)" == "1 1" ]] && pass "the other way round: a live read's alert stays through an every-row read, the live read clears it" || fail "scope live: $s1, then $(sc_n)"
: >"$T/alerts-sc"
printf '%s\n%s\n%s\n%s\n' "$(date +%s)" 010be633-26c9-418b-b1bd-dd25f69b15e6 c-001 "**ALERT** x" >"$sc_rec"
sc_map >/dev/null
[[ "$(sc_n)" == "0 1" && ! -e "$sc_rec" ]] && pass "control: a record with no scope line (from before) is cleared by any complete read" || fail "scope old record: $(sc_n)"
: >"$T/alerts-sc"
echo 'spool: lane: hub answer over the frame limit (1048576 bytes): ask for less, or in pages' | tee "$T/hub/all-bad" >"$T/hub/live-bad"
out="$(on pc 'LANE_CHECK=z/nobody-owns-this do_spl_lane_map' "${F[@]}" "${SC[@]}" LANE_AGENT=c-921 2>&1)"; rc=$?
[[ $rc -eq 5 && "$(sc_n)" == "0 0" && ! -e "$sc_rec" && "$(grep -cx free <<<"$out")" -eq 0 &&
  "$(grep -c '^WARN the hub read try [123]/3: failed, rc 1: spool: lane: hub answer over the frame limit \[1048576 bytes\]' <<<"$out")" -eq 3 &&
  "$out" == *"LOCAL-ONLY: the hub's answer was over the frame limit"* ]] &&
  pass "a read cut by the frame limit: no alert, 3 tries logged, LOCAL-ONLY, exit 5" || fail "frame limit (rc=$rc, alerts, clears: $(sc_n)): $out"
rm -rf "$T/hub/all-bad" "$T/hub/live-bad" "$T/alert-dir-sc" "$T/alerts-sc"
out="$(on pc do_spl_lane_map "${F[@]}" "${E[@]}" LANE_HUB_CMD="$T/bin/hub-nolist" 2>&1)"
[[ "$(grep -c '^WARN the hub read try [123]/3: rc 0 but no lane list in the answer$' <<<"$out")" -eq 3 ]] &&
  pass "a hub answer with no lane list: rc 0 but no lane list, each try" || fail "no lane list: $out"
wait "$deaf_pid"; read -r rc el <"$T/deaf.out"
[[ $rc -eq 137 && $el -le 5 ]] && pass "a spool that ignores TERM is killed 1 s after its cut: rc 137 in ${el} s, not 20" ||
  fail "timeout -k (rc=$rc, ${el} s)"

# 19. the read asks the live rows only (SPL-4630)
: >"$T/hub/calls"
on pc do_spl_lane_map "${D[@]}" >/dev/null
grep -qx -- '--fleet dn --state live' "$T/hub/calls" && pass "the map's hub read asks --state live" || fail "live read: $(cat "$T/hub/calls")"
: >"$T/hub/calls"
on pc do_spl_lane_map "${D[@]}" LANE_ALL=1 >/dev/null
grep -qx -- '--fleet dn' "$T/hub/calls" && ! grep -q -- '--state' "$T/hub/calls" &&
  pass "LANE_ALL=1 reads every row: no --state" || fail "all read: $(cat "$T/hub/calls")"
: >"$T/hub/calls"
on pc do_spl_lane_map "${D[@]}" LANE_DONE=1 >/dev/null
grep -qx -- '--fleet dn' "$T/hub/calls" && pass "LANE_DONE=1 reads every row: no --state" || fail "done read: $(cat "$T/hub/calls")"
out="$(on pc 'LANE_FORMAT=json do_spl_lane_map' "${D[@]}" LANE_PANES_CMD="cat $T/panes-d" | tail -1 |
  jq -c '[.lanes[] | select(.agent_id == "c-741" or .agent_id == "c-743") | "\(.agent_id) \(.state) \(.src)"]')"
[[ "$out" == '["c-741 live local"]' ]] &&
  pass "a live read: the running lane's worktree is live, the closed one (pane dead, no done row read) is gone" || fail "worktrees on a live read: $out"
out="$(dchk pc d/z.txt "cat $T/panes-d")"; rc=$?
[[ $rc -eq 3 ]] && pass "control: the running lane's changed path, no done row read: exit 3" || fail "running lane on a live read (rc=$rc): $out"
out="$(on pc 'LANE_FORMAT=json do_spl_lane_map' "${D[@]}" | tail -1 | jq -c '[.lanes[] | select(.agent_id == "c-743") | "\(.agent_box) \(.state) \(.src)"]')"
[[ "$out" == '["box-desk live local"]' ]] && pass "tmux unreadable on a live read: the worktree with no live row stays, src local" || fail "no panes, live read: $out"

# 20. known limit, pinned: a worktree with no hub row at all and a dead pane (SPL-4630 R7 W2)
lane pc c-751 dn
mkdir -p "$T/pc/csi-spl-wt/c-751/n" && echo z >"$T/pc/csi-spl-wt/c-751/n/no-row.txt"
cp "$T/panes-d" "$T/panes-n" && echo '1 c-751@box-desk' >>"$T/panes-n"
out="$(on pc 'LANE_FORMAT=json do_spl_lane_map' "${D[@]}" LANE_PANES_CMD="cat $T/panes-n" | tail -1 |
  jq -c '[.lanes[] | select(.agent_id == "c-751") | "\(.state) \(.src)"]')"
[[ "$out" == '[]' ]] && pass "known limit: the live map drops a no-row worktree whose pane is dead" || fail "no row, dead pane, live read: $out"
out="$(dn_row c-751 LANE_PANES_CMD="cat $T/panes-n")"
[[ "$out" == '["box-desk live local"]' ]] && pass "control: LANE_ALL=1 shows it, src local" || fail "no row, dead pane, every row: $out"
out="$(on pc 'LANE_FORMAT=json LANE_DONE=1 do_spl_lane_map' "${D[@]}" LANE_PANES_CMD="cat $T/panes-n" | tail -1 | jq -c '[any(.lanes[]; .agent_id == "c-751"), any(.lanes[]; .state == "done")]')"
[[ "$out" == '[false,true]' ]] && pass "LANE_DONE=1 leaves it out as the default does, and lists done rows" || fail "no row, dead pane, LANE_DONE: $out"
out="$(dchk pc n/no-row.txt "cat $T/panes-n")"; rc=$?
out2="$(dchk pc n/no-row.txt "cat $T/panes-n" LANE_ALL=1)"; rc2=$?
# the live read also names c-745 (live pane, its done row not read: SPL-7785);
# every row read sees that done row, younger than LANE_DONE_GRACE_S: free
[[ $rc -eq 4 && "$out" != *c-751* && "$(grep '^unknown: ' <<<"$out" | cut -d' ' -f2 | paste -sd,)" == c-745@box-desk &&
   $rc2 -eq 0 && "$(head -1 <<<"$out2")" == free ]] &&
  pass "--check on its changed path: c-751 owns nothing with the live read and with every row, as before SPL-4630" || fail "check parity (rc=$rc/$rc2): $out / $out2"

# 21 to 23 run beside 24 and 25; their lines and their FAILs are read after 25
{
# 21. one jq for the local rows (perf p7-02)
machine many
for i in $(seq 801 840); do lane many "c-$i" "slug-$i"; done
git -C "$T/many/csi-spl" worktree add -q -b not-an-id "$T/many/csi-spl-wt/notes" >/dev/null 2>&1
git -C "$T/many/csi-spl" worktree add -q -b elsewhere "$T/many/other/c-899" >/dev/null 2>&1
mkdir -p "$T/jqshim"
printf '#!/usr/bin/env bash\necho jq >>"%s/jq.calls"\nexec %q "$@"\n' "$T" "$(command -v jq)" >"$T/jqshim/jq"
chmod +x "$T/jqshim/jq"
# the per-row form it replaced, as the reference: one jq per lane, one to join
ref_rows() {
  local top="$1" wt br
  while IFS= read -r line; do
    case "$line" in
      "worktree "*) wt="${line#worktree }" br="" ;;
      "branch "*) br="${line#branch refs/heads/}" ;;
      "") [[ -n "$wt" && "$(dirname "$wt")" == "${top}-wt" && "$(basename "$wt")" =~ ^c-[0-9]{3}$ ]] &&
            jq -n -c --arg a "$(basename "$wt")" --arg b box-desk --arg r "$(basename "$top")" --arg br "$br" \
              '{agent_id: $a, agent_box: $b, repo: $r, branch: $br, scope: "", files: [], topic: "", state: "live", age_s: -1, src: "local"}'
          wt="" ;;
    esac
  done < <(git -C "$top" worktree list --porcelain; echo) | jq -s -c '.'
}
want="$(ref_rows "$T/many/csi-spl")"
: >"$T/jq.calls"
got="$(on many 'source "'"$PROJ_ROOT"'/src/bash/features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1; : >"'"$T"'/jq.calls"; spl_lane_local_rows' \
  LANE_BOX=box-desk PATH="$T/jqshim:$PATH")"
calls="$(wc -l <"$T/jq.calls")"
[[ "$(jq length <<<"$got")" == 40 && "$calls" -le 1 ]] &&
  pass "40 lane worktrees are 40 local rows from $calls jq call (not one per lane)" || fail "local rows: $calls jq calls, $(jq length <<<"$got") rows"
[[ "$got" == "$want" ]] && pass "the rows are byte-identical to the per-row jq form" || fail "local rows differ: $(diff <(jq -c '.[]' <<<"$want") <(jq -c '.[]' <<<"$got") | sed -n 1,4p)"

# 22. the worktree scan reads the repo tops once (perf p8-04)
machine scan
git -C "$T/scan/csi-spl" update-ref refs/remotes/origin/master HEAD
for i in $(seq 861 872); do lane scan "c-$i" "slug-$i"; done
w="$T/scan/csi-spl-wt"
echo u >"$w/c-861/untracked.txt"
echo c >"$w/c-862/committed.txt" && git -C "$w/c-862" add committed.txt &&
  git -C "$w/c-862" -c user.email=t@example.com -c user.name=t commit -q -m c
echo s >"$w/c-863/staged.txt" && git -C "$w/c-863" add staged.txt
mkdir -p "$w/c-864/d" && echo n >"$w/c-864/d/new.txt" && echo m >"$w/c-864/a.txt"
mkdir -p "$w/c-873" && echo 'gitdir: /nonexistent' >"$w/c-873/.git"
jq -n -c '[range(861; 874) | {agent_id: "c-\(.)", agent_box: "box-desk", repo: "csi-spl"}]
  + [{agent_id: "c-899", agent_box: "box-desk", repo: "csi-spl"}, {agent_id: "c-862", agent_box: "sat", repo: "csi-spl"}]' >"$T/scan-rows.json"
mkdir -p "$T/gitshim"
printf '#!/usr/bin/env bash\n[[ " $* " == *" rev-parse "* && " $* " == *" --git-common-dir "* ]] && echo tops >>"%s/git.calls"\nexec %q "$@"\n' \
  "$T" "$(command -v git)" >"$T/gitshim/git"
chmod +x "$T/gitshim/git"
# the scan it replaced, as the reference: repo_tops per worktree, the git reads in turn
cat >"$T/ref-scan.sh" <<'REF'
ref_wt_dir() {
  local top d
  for top in $(spl_lane_repo_tops); do
    for d in "${top}-wt/$1" ${2:+"$(dirname "$top")/$2-wt/$1"}; do
      [[ -e "$d/.git" ]] && { printf '%s\n' "$d"; return 0; }
    done
  done
  return 1
}
ref_wt_scan() {
  local id repo wt paths
  while IFS=$'\t' read -r id repo; do
    wt="$(ref_wt_dir "$id" "$repo")" || continue
    paths="$(spl_lane_wt_changes "$wt")" || continue
    jq -R -s -c --arg id "$id" '{($id): (split("\n") | map(select(length > 0)) | .[0:200])}' <<<"$paths"
  done < <(jq -r --arg b "$LANE_BOX" '.[] | select(.agent_box == $b) | [.agent_id, .repo] | @tsv' <<<"$1") | jq -s -c 'add // {}'
}
REF
scan() { on scan ': >"'"$T"'/git.calls"; '"$1"' "$(cat "'"$T"'/scan-rows.json")"' LANE_REPO_DIRS= LANE_BOX=box-desk PATH="$T/gitshim:$PATH" "${@:2}"; }
want="$(scan 'source "'"$T"'/ref-scan.sh"; ref_wt_scan')"
refcalls="$(wc -l <"$T/git.calls")"
got="$(scan spl_lane_wt_scan)"
calls="$(wc -l <"$T/git.calls")"
[[ "$calls" -le 2 && "$(jq length <<<"$got")" == 12 ]] &&
  pass "12 lane worktrees: $calls repo-tops git reads per scan (the old shape: $refcalls)" ||
  fail "worktree scan: $calls rev-parse --git-common-dir calls (at most 2), $(jq length <<<"$got") lanes"
[[ -n "$got" && "$got" == "$want" ]] && pass "the scan's JSON is byte-identical to the old scan's" ||
  fail "scan differs: want $want got $got"
# 8 jobs over 12 worktrees: without the prune, 9 of 10 scans said it (n=10)
err="$(for _ in 1 2 3 4 5; do scan spl_lane_wt_scan 2>&1 >/dev/null; done)"
[[ -z "$err" ]] && pass "5 scans write nothing to stderr (no \"wait: no such job\" for a worker it reaped)" ||
  fail "the scan wrote to stderr: $(head -3 <<<"$err")"
got1="$(scan spl_lane_wt_scan LANE_WT_JOBS=1)"
[[ "$got1" == "$want" && "$(jq -c '."c-862", ."c-864", ."c-873"' <<<"$got")" == $'["committed.txt"]\n["a.txt","d/new.txt"]\nnull' ]] &&
  pass "one job at a time is the same JSON; a commit, the untracked files are there, an unreadable worktree is left out" ||
  fail "jobs=1 or content: $got1 / $(jq -c '."c-862", ."c-864", ."c-873"' <<<"$got")"

# 23. an interrupted scan leaves no temp dir (SPL-5624): a git diff that hangs
# holds the scan mid-way, its process group then gets INT (a Ctrl-C) or TERM;
# the scan's mktemp dir under TMPDIR must be gone once the scan has stopped.
# Each wait is on its event, not the clock (SPL-6234: a 10 s cap on reaching
# diff lost to a loaded box, read "0 there during the scan" as a leak): the
# scan reaching diff (its temp dir is made before any worker starts), then
# the dir emptying or the scan subshell being gone, whichever comes first.
# The budgets are caps; a scan that never reaches diff fails on its own line.
# Each pass has its own marker (SLOW_MARK): the scan runs `timeout 20 git diff`
# and GNU timeout makes its own process group, so the group KILL of the INT
# pass misses a shim that has not written yet; under load it wrote the shared
# marker after the TERM pass removed it, and TERM measured before its scan's
# mktemp (mid=0, c-806 and SPL-6234 run 7, TERM both times).
mkdir -p "$T/slowshim"
printf '#!/usr/bin/env bash\nif [[ " $* " == *" diff "* ]]; then echo "$$" >>"${SLOW_MARK:?}"; exec sleep 300; fi\nexec %q "$@"\n' \
  "$(command -v git)" >"$T/slowshim/git"
chmod +x "$T/slowshim/git"
td_settled() { [[ -z "$(ls -A "$1")" ]] || pid_gone "$2"; }
reach=300 stale=""
for sig in INT TERM; do
  td="$T/tmp-$sig"; mk="$T/slow-$sig.started"; mkdir -p "$td"; rm -f "$mk" "$T/scan-parent.pid"
  set -m
  on scan 'echo "$$" >"'"$T"'/scan-parent.pid"; spl_lane_wt_scan "$(cat "'"$T"'/scan-rows.json")" >/dev/null' \
    LANE_REPO_DIRS= LANE_BOX=box-desk TMPDIR="$td" SLOW_MARK="$mk" PATH="$T/slowshim:$PATH" &
  pg=$!
  set +m
  if ! wait_event "$reach" test -e "$mk"; then
    kill -KILL -- -"$pg" 2>/dev/null; wait "$pg" 2>/dev/null
    fail "the $sig scan never reached diff in $reach s: no $sig sent, nothing measured"
    continue
  fi
  # the scan subshell is the one child of its bash -c, which TERM kills first
  sp="$(ps -o pid= --ppid "$(cat "$T/scan-parent.pid")" | tr -d ' ')"
  mid="$(find "$td" -mindepth 1 -maxdepth 1 | wc -l)"
  kill -"$sig" -- -"$pg" 2>/dev/null
  wait "$pg" 2>/dev/null
  wait_event 120 td_settled "$td" "${sp:-0}"
  left="$(find "$td" -mindepth 1 -maxdepth 1 | wc -l)"
  kill -KILL -- -"$pg" 2>/dev/null
  # the hung git stand-ins are in timeout's own groups: end them, or they hold
  # a piped run of this file open for the 20 s of that timeout (SPL-10288)
  while read -r p; do kill "$p" 2>/dev/null; wait_event 30 pid_gone "$p" || stale+=" $p"; done <"$mk"
  [[ "$sp" =~ ^[0-9]+$ && "$mid" -ge 1 && "$left" -eq 0 ]] &&
    pass "a scan stopped by $sig mid-way removes its temp dir ($mid there during the scan, $left left)" ||
    fail "a scan stopped by $sig left $left temp entr(ies) under TMPDIR ($mid there during the scan, scan pid '${sp}'): $(ls -A "$td" | tr '\n' ' ')"
done
[[ -z "$stale" ]] && pass "23. no hung git stand-in is left running (SPL-10288)" || fail "23. left running:$stale"
echo "end of 21 to 23"
} >"$T/par.out" 2>&1 &
par=$!

# 24. LANE_ARCHIVED_TOPICS (SPL-8774): the archive state of each discussion,
#     `<id> TAB <rc> TAB <at>`, the placer's read; no map. The spawn's
#     lane-row topic fallback takes only rc 1 (live). A hub that does not
#     answer is rc 2 for each id, never live.
AT_A=feb11733-ec39-490e-a4eb-5ad415c24658 AT_L=db3b180a-1584-4145-973a-a7c416fc9900
cat >"$T/bin/hub-arch" <<STUB
#!/usr/bin/env bash
echo "\$*" >>"$T/hub/arch.calls"
[ "\${HUB_DOWN:-0}" = 1 ] && { echo "dial: connection refused" >&2; exit 1; }
printf '{"fleet":"main","lanes":[],"topics":[{"topic":"%s","full":"%s","topic_archived_at":"2026-12-20T22:00:00Z"},{"topic":"%s","full":"%s"}]}\n' $AT_A $AT_A $AT_L $AT_L
STUB
chmod +x "$T/bin/hub-arch"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_HUB_CMD="$T/bin/hub-arch" LANE_ARCHIVED_TOPICS="$AT_A,$AT_L,not-an-id" 2>/dev/null)"; rc=$?
want="$(printf '%s\t0\t2026-12-20T22:00:00Z\n%s\t1\t' "$AT_A" "$AT_L")"
[[ $rc -eq 0 && "$out" == "$want" ]] && pass "archived read: one line per discussion id, archived rc 0 with its stamp, live rc 1, no map" ||
  fail "archived read (rc=$rc): $(cat -A <<<"$out")"
[[ "$(cat "$T/hub/arch.calls")" == "lane --fleet main --archived --topics $AT_A,$AT_L,not-an-id" ]] &&
  pass "...one batch hub call (--archived --topics)" || fail "archived read calls: $(cat "$T/hub/arch.calls")"
out="$(on pc do_spl_lane_map "${F[@]}" LANE_HUB_CMD="$T/bin/hub-arch" HUB_DOWN=1 LANE_ARCHIVED_TOPICS="$AT_L" 2>/dev/null)"
[[ "$out" == "$AT_L"$'\t'2$'\t'* ]] && pass "...a hub that does not answer is rc 2 (unread), never live" ||
  fail "archived read, hub down: $(cat -A <<<"$out")"
out="$(on pc do_spl_lane_map LANE_ARCHIVED_TOPICS="$AT_L" 2>&1)"; rc=$?
[[ $rc -eq 1 && "$out" == *"no fleet hub"* ]] && pass "...no fleet: refused, exit 1" || fail "archived read, no fleet (rc=$rc): $out"

# 25. a flapping alarm re-opens its post (SPL-10267). The stub logs
# "<op> <post id>"; a post prints m-<n>; $AL/edit-fails fails a reopen.
cat >"$T/bin/alert-log" <<'STUB'
#!/usr/bin/env bash
body="$(cat)"; echo "$LANE_ALERT_OP ${LANE_ALERT_MSG:-}" >>"$AL/log"
[[ "$LANE_ALERT_OP" == post ]] && { id="m-$(grep -c '^post' "$AL/log")"; echo "$body" >"$AL/body.$id"; echo "$id"; exit 0; }
[[ "$LANE_ALERT_OP" == reopen && -e "$AL/edit-fails" ]] && exit 1
echo "$body" >"$AL/body.$LANE_ALERT_MSG"
STUB
chmod +x "$T/bin/alert-log"
AL="$T/al"; rec="$AL/dir/lane-compare.box-desk"
al() { on pc "LANE_BOX=box-desk; $1" LANE_ALERT_CMD="$T/bin/alert-log" LANE_ALERT_DIR="$AL/dir" AL="$AL" "${@:2}" >>"$AL/out" 2>&1; }
ops() { paste -sd, "$AL/log" 2>/dev/null; }
al_reset() { rm -rf "$AL"; mkdir -p "$AL"; }
R='spl_lane_alert_raise lane-compare "**ALERT** x" "" k'; C='spl_lane_alert_clear lane-compare'
al_reset; al "$R; $C; $R"
[[ "$(ops)" == "post ,clear m-1,reopen m-1" && "$(sed -n 2p "$rec")" == m-1 && "$(head -1 "$AL/body.m-1")" == "**ALERT** x" &&
  "$(tail -1 "$AL/body.m-1")" == "Came back "*"Z, 0 min after it cleared: back 1 time(s) since it was posted." ]] &&
  pass "raise, clear, raise inside the gap: one post, edited back to open, the record open on it" || fail "reopen: $(ops) / $(cat "$AL/body.m-1" 2>/dev/null)"
al "$C; $R; $C"
[[ "$(ops)" == "post ,clear m-1,reopen m-1,clear m-1,reopen m-1,clear m-1" && ! -e "$rec" && "$(sed -n 4p "$rec.cleared")" == 2 &&
  "$(cat "$AL/body.m-1")" == "Cleared "*"It came back 2 time(s) after a clear. Was: **ALERT** x" ]] &&
  pass "...flapping on: the same post each time, the count in it (back 2 times), cleared last" || fail "flap: $(ops) / $(cat "$AL/body.m-1")"
al_reset; al "$R; $C"; sed -i "1s/.*/$(( $(date +%s) - 901 ))/" "$rec.cleared"; al "$R"
[[ "$(ops)" == "post ,clear m-1,post " ]] && pass "control: back after the gap is a new post, as before" || fail "outside gap: $(ops)"
al_reset; al "$R; $C"; sed -i "1s/.*/$(( $(date +%s) + 600 ))/" "$rec.cleared"; al "$R"
[[ "$(ops)" == "post ,clear m-1,post " ]] && pass "a clock gone back (the clear in the future): a new post" || fail "clock back: $(ops)"
al_reset; al "$R; $C"; touch "$AL/edit-fails"; al "$R"
[[ "$(ops)" == "post ,clear m-1,reopen m-1,post " && "$(sed -n 2p "$rec")" == m-2 && ! -e "$rec.cleared" && "$(cat "$AL/out")" == *"could not be edited: a new post"* ]] &&
  pass "the edit fails: logged, a new post, no record left on the cleared one" || fail "edit fails: $(ops) / $(cat "$AL/out")"
al_reset; al "$R" LANE_ALERT_CMD=false; al "$C; $R"
[[ "$(ops)" == "post " && ! -e "$rec.cleared" ]] && pass "a post that got no id (unposted): its clear leaves nothing, the next raise is a new post" || fail "unposted: $(ops)"
al_reset; mkdir -p "$AL/dir"; printf '%s\n\n%s\n%s\n' "$(date +%s)" c-001 "**ALERT** x" >"$rec"; al "$C; $R"
[[ "$(ops)" == "" && -s "$rec" && ! -e "$rec.cleared" ]] && pass "a clear while the post is still pending keeps the record, no leftover, no second post" || fail "pending: $(ops)"
al_reset; mkdir -p "$AL/dir"; printf '%s\n%s\n%s\n%s\n' "$(date +%s)" m-7 c-001 "**ALERT** x" >"$rec"; al "$C; $R"
[[ "$(ops)" == "clear m-7,reopen m-7" ]] && pass "a 4-line record from before clears as before, and a return re-opens it" || fail "old record: $(ops)"
HR="$AL/dir/lane-map.hub-down.box-desk"
al_reset; al 'spl_lane_alert_raise lane-map.hub-down "**ALERT** y" all k; spl_lane_hub_up_clear; spl_lane_alert_raise lane-map.hub-down "**ALERT** y" live k'
al 'spl_lane_alert_same_scope && spl_lane_hub_up_clear' LANE_ALL=1
[[ "$(ops)" == "post ,clear m-1,reopen m-1" && "$(sed -n 5p "$HR")" == live ]] &&
  pass "the scope rule holds (SPL-9379): re-opened by a live read, an every-row read does not clear it" || fail "scope: $(ops) / $(cat "$HR")"
al_reset; al "$R; $C; $R"
for _ in $(seq 20); do al "$C" & c=$!; al "$R" & wait "$c" "$!"; done # not a bare wait: 21 to 23 still run
last="$(tail -1 "$AL/log")"
if [[ -e "$rec" ]]; then [[ "$last" == "reopen m-1" || "$last" == "post "* ]]; else [[ "$last" == "clear m-1" ]]; fi &&
  [[ "$(grep -c '^post' "$AL/log")" -eq 1 ]] && pass "a raise and a clear at once, 20 rounds (one flock per alarm): one post, the record agrees with its last edit ($last)" ||
  fail "parallel: $(ops), record $(cat "$rec" 2>/dev/null)"
al_reset; al "$R"; s0=$SECONDS
{ flock 9; al "$C" LANE_ALERT_LOCK_S=2; } 9>>"$rec.lock"
[[ "$(cat "$AL/out")" == *"no lock on $rec.lock in 2 s"* && $(( SECONDS - s0 )) -ge 2 && "$(ops)" == "post ,clear m-1" ]] &&
  pass "a clear waits on the alarm's lock while another read holds it (2 s, then goes on, logged)" || fail "lock: $(ops) / $(cat "$AL/out")"

wait "$par"; sed '$d' "$T/par.out"
[[ "$(tail -1 "$T/par.out")" == "end of 21 to 23" ]] || fail "cases 21 to 23 did not reach their end"
fails=$(( fails + $(grep -c '^FAIL' "$T/par.out") ))

# 26. the cost (SPL-10288)
(( hung <= 6 )) && pass "26. the hub reads that really hang ask for $hung s of cuts in all (<= 6)" || fail "26. the hung reads ask for $hung s of cuts, over 6"

# 27. SPL-10312: LANE_ALL=1 skips vendor-CLI probing, moved desk skips spl_host_spool, <= 4 large jq passes
jq -n -c '[range(1; 81) | {agent_id:"c-\(200+.)", agent_box:"sat", repo:"csi-spl", branch:"b", scope:"x 12345678901234567890123456789012345678901234567890123456789012345678901234567890", files:[], topic:"", state:"done", age_s:10000}] + [{agent_id:"BOX-0", agent_box:"box-desk", repo:"", branch:"", scope:"mem_kb=1000 ws=- live=c-299", files:[], topic:"", state:"live", age_s:10}, {agent_id:"c-299", agent_box:"box-desk", repo:"csi-spl", branch:"b", scope:"live", files:[], topic:"", state:"live", age_s:10}] | {lanes: .}' >"$T/big60.json"
mkdir -p "$T/jqbig"
printf '#!/usr/bin/env bash\nfor a in "$@"; do [[ "$a" == -n ]] && exec %q "$@"; done\nin="$(cat)"; (( ${#in} > 10000 )) && echo big >>"%s/jqbig.calls"; exec %q "$@" <<<"$in"\n' "$(command -v jq)" "$T" "$(command -v jq)" >"$T/jqbig/jq"
printf '#!/usr/bin/env bash\ncat "%s/big60.json"\n' "$T" >"$T/bin/hub-big60"
printf '#!/usr/bin/env bash\nprintf "0 c-299@box-desk\\n"\n' >"$T/bin/panes-299"
printf '#!/usr/bin/env bash\necho cli >>"%s/clis.calls"; echo claude\n' "$T" >"$T/bin/clis-count"
chmod +x "$T/jqbig/jq" "$T/bin/hub-big60" "$T/bin/panes-299" "$T/bin/clis-count"
: >"$T/jqbig.calls"; : >"$T/clis.calls"
out27="$(on pc do_spl_lane_map "${F[@]}" LANE_ALL=1 LANE_HUB_CMD="$T/bin/hub-big60" LANE_PANES_CMD="$T/bin/panes-299" SPOOL_VENDOR_CLIS_CMD="$T/bin/clis-count" PATH="$T/jqbig:$PATH")"
jb="$(wc -l <"$T/jqbig.calls")"; cc="$(wc -l <"$T/clis.calls")"
[[ "$out27" == *c-280@sat* && "$cc" -eq 0 && "$jb" -ge 1 && "$jb" -le 4 ]] && pass "27. LANE_ALL=1 table: $cc vendor-cli probe, $jb large jq passes (1..4)" || fail "27. clis=$cc jq=$jb"
: >"$T/clis.calls"; on pc do_spl_lane_map "${F[@]}" LANE_ALL=1 LANE_FORMAT=json LANE_HUB_CMD="$T/bin/hub-big60" LANE_PANES_CMD="$T/bin/panes-299" SPOOL_VENDOR_CLIS_CMD="$T/bin/clis-count" >/dev/null
[[ "$(wc -l <"$T/clis.calls")" -eq 1 ]] && pass "27. json output still probes vendor CLIs once" || fail "27. json clis: $(wc -l <"$T/clis.calls")"
: >"$T/hostspool.calls"; on pc 'do_spl_desk_cnf() { SPL_HUB_URL=https://h; }; spl_host_spool() { echo hs >>"'"$T"'/hostspool.calls"; }; spl_lane_desk_at() { LANE_DESK_DIR=/d; LANE_SPOOL=/s; return 0; }; spl_lane_init' "${F[@]}" LANE_HUB_CMD= LANE_TENANT=t1 LANE_ENV=prd
[[ "$(wc -l <"$T/hostspool.calls")" -eq 0 ]] && pass "27. moved desk skips spl_host_spool in spl_lane_init" || fail "27. spl_host_spool called"

echo
if [ "$fails" -eq 0 ]; then echo "lane-map: all passed"; exit 0; fi
echo "lane-map: $fails FAILED"; exit 1
