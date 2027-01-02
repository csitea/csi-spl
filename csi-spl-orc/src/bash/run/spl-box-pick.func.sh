#!/bin/bash
#------------------------------------------------------------------------------
# @description READ-ONLY: the box a new agent lane should start on, by the
# @description fleet load target (owner HUM-10, t1 c13e8023 + t1 29b19f85).
# @description Each box has a band (low / high, % of cores = load5 / cpus * 100):
# @description its own per-box band when the hub names it (rdb 0134, `boxes`),
# @description else the fleet band. A per-box band may carry an AIM, low <=
# @description aim <= high (owner HUM-10, t1 f456ecd5 msg 61cd77e7): the level
# @description the pick aims to keep that box at; no aim = its high. The pick,
# @description in the fill order: the first box below its LOW mark; else the
# @description first below its AIM; else (every box at or above its aim) the
# @description first below its HIGH mark; else
# @description (every box at or above its HIGH) the box least far past its band,
# @description load% / high, while that box is below its OVERFLOW mark (high *
# @description BOX_PICK_OVERFLOW / 100): a weight, so an overloaded box hands its
# @description lanes to the one with room (spec 101 R1); every box at or above
# @description its OVERFLOW -> "hold" (queue the lane, spawn
# @description nothing). So every box reaches its own min before any box goes
# @description past its min, and the lanes split in the proportion of the bands
# @description the admin set. The bands and the order are the hub's instance
# @description setting (`spool fleet-load get`; only the operator workspace's
# @description admin changes them). With time slots (rdb 0362, spec 074 14) the
# @description hub answers the band of the slot in force on its UTC clock
# @description (day 08:00-20:00, night 20:00-08:00) and names it in `slot`; the
# @description pick takes that band as it is and prints the slot. A hub that does not answer -> the defaults
# @description 50 / 75 and the cnf seed order env.box.fleet_load.box_order, with a
# @description WARN. A hub order that is empty -> the cnf seed. A box seen in the
# @description samples but in neither order comes after them, by name. The load
# @description is each box's latest box_stats row (rdb 0117) in the window; a box
# @description without one is skipped with a WARN. Prints the fleet band, one
# @description line per box with its band, then `pick=<box> reason=...` or
# @description `pick=hold reason=...`.
# @description A DEGRADED box is never picked (t1 3cfc236e, the 2026-10-11
# @description lesson): its hub beats in the last window_min are under
# @description min_beat_pct % of the expected 1 per beat_s, or its last beat is
# @description over max_gap_s old (cnf env.box.health, the rule and its numbers
# @description in lib/bash/funcs/spl-box-health.func.sh). A RECOVERING box, good
# @description now but bad within the last hold_min, is benched the same way
# @description (SPL-5138, ruling c1e9bd5f): no new lanes until its hold ends,
# @description or until good_beats good beats came in after the last bad moment
# @description (SPL-9730: readings end the hold, not the clock). Its
# @description line says "RECOVERING (healthy for Ns < hold Ms)". Every box with
# @description a load sample benched -> a recovering box before a degraded one,
# @description with a WARN. No beats answer -> no box is judged, with a WARN.
# @description A box running CI takes FEWER lanes (owner HUM-10, t1 f67e3656 msg
# @description 565d9bbb): with a runner job active (its BOX-0 row's ci=<N>, this
# @description box's own Runner.Worker count) its band is the lower cnf
# @description env.box.ci_busy band and, at or over max_agents live agents, it
# @description is not picked at all: the lane goes to another box or holds. Its
# @description line says "ci busy: N jobs, cap M". The rule and its numbers:
# @description lib/bash/funcs/spl-box-ci.func.sh. A spawn with its own id (the
# @description rotation, a restore) never asks this pick.
# @description With BOX_PICK_KIND (spawn-window.sh sets it, SPL-1649) a box
# @description measured without that vendor's CLI is not picked: this box by
# @description spool_vendor_clis, another by the cli= of its BOX-0 row; a box
# @description nobody measured stays in. Its line says "no <kind> CLI". No box
# @description left -> `pick=nokind reason=...` (spawn nothing, exit 13 there).
# @description With BOX_PICK_KIND a box whose weekly usage of that vendor is at
# @description or over cnf env.box.quota.weekly_max_pct (90) is not picked
# @description (SPL-2035): this box by its agent panes' banner or, for claude,
# @description the CLI's limit entry in the agent user's transcripts (SPL-2196:
# @description 100 until its reset, a pane shows the banner only on the failed
# @description turn), another by the wk= of its BOX-0 row
# @description (lib/bash/funcs/spl-box-quota.func.sh). The last measured % counts
# @description until its reset passes (SPL-4608), a banner gone or not, or until
# @description it lapses with no re-read (SPL-4965); the hold line names each
# @description box's %, source and age. Its
# @description line says "<kind> weekly N% >= M%: not picked". Every box with
# @description room over it -> `pick=hold reason=waiting: <kind> weekly >= M%
# @description on <boxes>` (queued, never a silent fallback). Never measured, a
# @description reset that passed, or a row an hour old with no reset ahead is
# @description unknown, not 0: the box stays in and an INFO line names the picked
# @description box's unknown usage.
# @description BOX_PICK_REVIEW_SEAT=1 (the placer, for a logged review seat,
# @description SPL-4966): the weekly mark is cnf env.box.quota.review_seat_max_pct
# @description (95, at most 99, spl_box_quota_seat_max), so at 100% it holds too.
# @description No other rule of the pick changes.
# @description A vendor with its own mark, cnf env.box.quota.vendor_weekly_max_pct
# @description (grok 95, SPL-5432), is held at that mark in place of
# @description weekly_max_pct, and a box with no reading for it is not picked
# @description either ("<kind> weekly unknown, its own mark N%: not picked"):
# @description every box like that -> `pick=hold reason=waiting: <kind> weekly
# @description >= N% or unknown on <boxes>`.
# @description A vendor with no weekly limit, cnf env.box.quota.vendor_no_weekly_limit
# @description (grok, SPL-7137, owner msg cbe8d766), is never held on its weekly
# @description reading below 100%, nor on none: its line says "<kind> weekly N%, no weekly limit".
# @description At 100% it is held all the same, review seats too (SPL-7780: g-165,
# @description g-050 and g-191 placed on "grok weekly 100%, no weekly limit" each
# @description hit "You hit your weekly limit"): "<kind> weekly 100% >= 100%: not
# @description picked (no weekly limit set, but 100% is its limit hit)", and every
# @description box like that -> `pick=hold reason=waiting: <kind> weekly >= 100%`.
# @description With no reading for THIS box the pick reads once more first
# @description (SPL-7097): claude's usage endpoint is asked past its 900 s
# @description throttle, at most every LANE_QUOTA_REREAD_S (60), never before
# @description its Retry-After; still none -> unknown as above. Still none for
# @description claude while the endpoint refuses THIS box (SPL-7104: another box
# @description on the same login used up its rate, 429 + Retry-After): the
# @description reading of a box whose BOX-0 row names the same login
# @description (wka=claude:<account key>), read under LANE_QUOTA_CACHE_MAX_S
# @description (21600) ago, source "peer"; none -> "claude weekly unknown: usage
# @description endpoint throttled until <UTC>" on its line and the hold.
# @description With BOX_PICK_KIND=agy a box whose agy is at its quota limit is not
# @description picked until the reset (SPL-7782), by the queue's own reader
# @description (spl_spawn_place_agy_state): its line says "agy on <box> is at its
# @description quota limit until <UTC> (...): not picked", every box like that ->
# @description `pick=hold reason=waiting: agy is at its quota limit on <boxes>, the
# @description earliest reset <UTC>`. One that only MAY be at it comes after the
# @description others. The placer's own picks (BOX_PICK_READS_DIR set) leave it
# @description out: it judges agy for each row itself. No other vendor has such a reader.
# @description A CORDONED box is never picked (sat alone panel row 01, SPL-2629):
# @description do_spl_box_cordon's live marker <spool root>/dispatch/cordon/<box>
# @description (spl-box-cordon.func.sh) on this box, or a live cordon= another
# @description box publishes in its BOX-0 row (spl_box_cordon_fleet, SPL-8136:
# @description a box's cpu-guard cordons it on that box only). Its line says "CORDONED (until <UTC>)";
# @description the every-box-degraded fallback does not take it either; every
# @description box with a sample cordoned -> pick=hold.
# @description A box whose agent data mount (the first of BOX_PICK_DISK_MOUNTS,
# @description "/mnt/data /", its latest box_stats sample lists) is at or over
# @description the disk headroom guard's HIGH mark (DISK_HEADROOM_BLOCK_PCT, 85,
# @description lib/bash/funcs/spl-box-disk.func.sh, SPL-3179) is never picked,
# @description not by the every-box-degraded fallback either. Its line says
# @description "DISK <mount> N% >= M%: not picked"; every box with a sample over
# @description it -> pick=hold. A sample without that mount is unknown: the box
# @description is judged as before.
# @param BOX_PICK_SINCE (optional) - the sample window, default 15m (3 lane-map ticks)
# @description A box whose live task lanes in the hub registry (excluding
# @description BOX-0, role seats 001..003 and standing Seat brief / role / seat
# @description rows) reach floor(env.box.lanes_per_core * cpus) (cnf, default
# @description 1.0; 0 = off; SPL-7641) is not picked for a NEW lane: its line
# @description says "lanes N/M (cap <lpc>/core), AT LANE CAP: not picked", and
# @description every box at cap -> pick=hold naming each box's count (plus any
# @description box also past CPU overflow). Review seats
# @description (BOX_PICK_REVIEW_SEAT=1) keep their bypass.
# @description A box may have its OWN limits (SPL-7875, spl-box-limits.func.sh:
# @description cnf env.box.pick.per_box.<box>, or the private overlay's box_pick
# @description section for a box id this repo may not name); a box with none is
# @description judged as above. max_lanes: its lane cap when tighter than the
# @description per-core one ("lanes 4/4 (cap 4/box), AT LANE CAP"). Both caps
# @description are judged by the lanes the box runs, however old they are: the
# @description live ids of its BOX-0 row (SPL-8040, SPL-8101); a hold names the
# @description cap that binds. min_free_gb:
# @description under it, or with no memory reading, nothing is placed there,
# @description review seats and the degraded fallback included ("MEM 5.9 GB free
# @description < 6 GB: not picked"). disk_mounts: each listed mount is judged by
# @description the disk mark. review_seat_overflow_pct: its overflow mark for
# @description review seats, 0 = none. A bad value holds the box ("LIMITS ...").
# @description FREE CAPACITY (SPL-8333, cnf env.box.pick.room, the rule in
# @description lib/bash/funcs/spl-box-room.func.sh): with the switch on, a box
# @description takes one more lane only while its latest sample's CPU idle
# @description (100 - cpu_pct) and MemAvailable are at or over their floors
# @description (and its PSI, when the sample carries it, under its marks): its
# @description line says "idle N% mem G GB" and, under a floor, "NO ROOM (...):
# @description not picked". Of the boxes with room the most idle one is picked
# @description ("has the most free CPU"); for a box with a cpu_pct reading the
# @description per-core lane cap is off and room max_lanes (else max_lanes)
# @description is its hard cap; a box with no cpu_pct keeps the old caps.
# @description NEVER A WORKSPACE (SPL-8884, owner rule c-001 ruling f90ad39b):
# @description a box's own never_workspaces (the per-box limits above) lists
# @description the workspaces whose lanes never run on it. With
# @description BOX_PICK_WORKSPACES naming one, that box is held like one under
# @description its memory floor, review seats and the degraded fallback
# @description included: "WORKSPACE <slug> never runs here: not picked"; every
# @description box held -> pick=hold. Without BOX_PICK_WORKSPACES: as before.
# @description Every box without room -> pick=hold naming each. Review seats keep their bypass. Off: today's pick.
# @description HARDWARE LOAD (SPL-9075, spec 122 section 15.6, cnf env.box.hwload,
# @description the rule in lib/bash/funcs/spl-box-hwload.func.sh): with the switch
# @description on, the governor's action of each box (this box: `hwload -n N
# @description -every Ss`, cached max_age_s; another box: the hw= of its BOX-0
# @description row) holds it like its own limits do: THROTTLE "HW THROTTLE
# @description (...): not picked", review seats and pinned rows too, until two
# @description good readings in a row 60 s apart (SPL-9529); HOLD "HW HOLD (...)" for a
# @description new lane, a logged review seat passes; SCALE_UP the other rules
# @description decide. No reading: one WARN line naming why, that box by today's
# @description rule. Off: today's pick.
# @description GATE LINE (SPL-9951, cnf env.box.gate_line_max, 0 = off, the rule in
# @description lib/bash/funcs/spl-box-gate-line.func.sh): a box where that many gate runs
# @description or more wait for a slot (the gw= of its BOX-0 row, this box's own live
# @description count) comes after the boxes with fewer. An order, never a hold; its
# @description line says "gate line N >= M: after the boxes with fewer".
# @param BOX_PICK_GATE_LINE_MAX (optional) - overrides cnf env.box.gate_line_max (no key = 0, off)
# @param HWLOAD_ENABLED (optional) - 1|0: overrides cnf env.box.hwload.enabled (no key = 0)
# @param HWLOAD_BIN (optional) - the hwload binary to run, default $SPL_STATE_DIR/bin/hwload built from this checkout
# @param HWLOAD_SETTLE_S (optional) - s between the two good readings that end a THROTTLE, default 60
# @param HWLOAD_CACHE (optional) - this box's reading, default <SPOOL_ROOT>/.hwload/hwload.json
# @param BOX_PICK_OVERFLOW (optional) - the overflow mark as % of each box's high mark, default 200 (100 = hold at high); since SPL-9353 it judges only a box with no fresh CPU figure, or a review seat on a box under its idle floor
# @param BOX_PICK_HIGH (optional) - 1: only a box under the high mark of its band, else pick=hold (the placer: an author row with no pin, SPL-10222); default: the rules above
# @param BOX_PICK_LANES_PER_CORE (optional) - overrides cnf env.box.lanes_per_core (default 1.0; 0 disables the per-core lane cap)
# @param BOX_PICK_ROOM (optional) - 1|0: overrides cnf env.box.pick.room.enabled (the free-capacity rule; no key = 0)
# @param BOX_PICK_KIND (optional) - claude|grok|agy|qwen|mistral: leave out the boxes measured without its CLI or at its weekly limit
# @param BOX_QUOTA_WEEKLY_MAX_PCT (optional) - overrides cnf env.box.quota.weekly_max_pct, default 90
# @param BOX_QUOTA_WEEKLY_MAX_PCT_<KIND> (optional) - overrides cnf env.box.quota.vendor_weekly_max_pct.<kind> (e.g. _GROK); set = no placement on an unknown reading
# @param BOX_PICK_REVIEW_SEAT (optional) - 1: a logged review seat, the weekly mark is the review seats', default 0
# @param BOX_QUOTA_REVIEW_SEAT_MAX_PCT (optional) - overrides cnf env.box.quota.review_seat_max_pct; unset everywhere = weekly_max_pct, no pass
# @param LANE_QUOTA_LAPSE_S (optional) - s a kept reading with a reset stands with no re-read, default 36000 (0 = until its reset)
# @param LANE_QUOTA_REREAD_S (optional) - no reading for this box: its one re-read asks claude's usage endpoint if not asked this many s, default 60
# @param BOX_PICK_WORKSPACES (optional) - the workspace slugs the lane works for, comma or space separated (spawn-window reads them from the brief, spl_brief_workspaces); "?" = unknown, refused by every box with such a list (SPL-9384); a box whose own never_workspaces lists one is not picked
# @param BOX_PICK_READS_DIR (optional) - a directory that keeps the hub reads and the vendors' weekly shares for the next pick (the placer: one per run); BOX_PICK_READS_FRESH=1 reads the hub again (SPL-9730)
# @param BOX_PICK_CNF (optional) - default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @param BOX_PICK_DISK_MOUNTS (optional) - the agent data mount candidates, first listed wins, default "/mnt/data /"
# @param DISK_HEADROOM_BLOCK_PCT (optional) - the disk mark, as the headroom guard reads it, default 85
# @param SPOOL_ROOT (optional) - the cordon markers' root, default /var/spool-hub
# @param ENV (optional) - dev or prd: the hub to read, default LANE_ENV / lease.conf LEASE_ENV
# @param BOX_HEALTH_<KEY> (optional) - overrides cnf env.box.health.<key> (WINDOW_MIN, MIN_BEAT_PCT, BEAT_S, MAX_GAP_S, HOLD_MIN, GOOD_BEATS)
# @param BOX_CI_<KEY> (optional) - overrides cnf env.box.ci_busy.<key> (MAX_AGENTS, LOW_PCT, HIGH_PCT, MAX_AGE_S)
# @param LANE_CI_CMD (optional, tests) - prints this box's active runner jobs instead of counting Runner.Worker
# @param LANE_HUB_CMD (optional, tests) - replaces the hub call: gets `fleet-load get`, `box-stats list ...`, `box-beat list ...` or `lane --fleet ...`
# @example ./run -a do_spl_box_pick
# @example BOX_PICK_SINCE=30m ./run -a do_spl_box_pick
#------------------------------------------------------------------------------

declare -F spl_lane_init >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"
declare -F spl_box_health_verdicts >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-health.func.sh"
declare -F spl_box_ci_jobs >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-ci.func.sh"
declare -F spl_box_quota_from_rows >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-quota.func.sh"
declare -F spl_box_cordon_active >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-box-cordon.func.sh"
declare -F spl_box_disk_from_stats >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-disk.func.sh"
declare -F spl_box_limits >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-limits.func.sh"
declare -F spl_box_room >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-room.func.sh"
declare -F spl_box_hwload_pick_held >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-hwload.func.sh"
declare -F spl_box_gate_line >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-gate-line.func.sh"

do_spl_box_pick() {
  do_require_bin yq || return 1
  local reads="${BOX_PICK_READS_DIR:-}" rc=0
  if [[ -d "$reads" ]]; then spl_box_pick_run "$reads"; return; fi
  reads="$(mktemp -d)" || return 1
  spl_box_pick_run "$reads" || rc=$?
  rm -rf "${reads:?}"
  return "$rc"
}

# The four hub reads of a pick into DIR/{target,stats,beats,rows}, side by side
# (SPL-9730: one after the other they took 2 to 7 s, and a run of the placer
# picks 3 to 5 times, per vendor and seat). DIR/ok = all four answered: the
# next pick of the same DIR takes them as they are, unless BOX_PICK_READS_FRESH
# is 1. Live rows only (SPL-9286): every row of a fleet (2005 done on prd) is
# over the CLI's 1 MiB frame, and the read failed whole. Every reader
# selects state live; the lane cap's now count then cannot subtract a lane
# that closed since its box's last BOX-0 row (<= 5 min): it counts it.
spl_box_pick_reads() {  # DIR SINCE
  local f p=()
  [[ ! -e "$1/ok" || "${BOX_PICK_READS_FRESH:-0}" == 1 ]] || return 0
  rm -f "$1/ok"
  spl_lane_spool fleet-load get >"$1/target" 2>&1 & p+=($!)
  spl_lane_spool box-stats list --since "$2" >"$1/stats" 2>&1 & p+=($!)
  spl_lane_spool box-beat list --since "$(spl_box_health_since)" >"$1/beats" 2>&1 & p+=($!)
  spl_lane_hub --fleet "$LANE_FLEET" --state live >"$1/rows" 2>/dev/null & p+=($!)
  wait "${p[@]}" || :
  for f in target stats beats rows; do [[ -s "$1/$f" ]] || return 0; done  # an empty answer: no jq needed
  for f in target stats beats rows; do jq -e 'type == "object"' "$1/$f" >/dev/null 2>&1 || return 0; done
  : >"$1/ok"
}

# What FUNC ROWS KIND prints, kept in DIR for the next pick of the same vendor:
# a vendor's weekly share does not move within one run of the placer, and
# measuring this box's own took 7 s a pick (SPL-9730).
spl_box_pick_kept() {  # DIR FUNC ROWS KIND
  local f="$1/$2:$4" out
  if [[ -s "$f" ]]; then printf '%s\n' "$(<"$f")"; return 0; fi
  out="$("$2" "$3" "$4" "$1")"
  [[ ! -e "$1/ok" ]] || printf '%s\n' "$out" >"$f"
  printf '%s\n' "$out"
}

# spl_box_quota_known, every vendor's share on this box, kept in DIR likewise.
spl_box_pick_known() {  # [DIR]
  local out
  if [[ -n "$1" && -e "$1/known" ]]; then printf '%s\n' "$(<"$1/known")"; return 0; fi
  out="$(spl_box_quota_known)"
  [[ -z "$1" || ! -e "$1/ok" ]] || printf '%s\n' "$out" >"$1/known"
  printf '%s\n' "$out"
}

# do_spl_box_pick, its hub reads in DIR.
spl_box_pick_run() {  # DIR
  local since="${BOX_PICK_SINCE:-15m}" overflow="${BOX_PICK_OVERFLOW:-200}" org_app cnf target stats seed health cicnf ciage ci rows lcap own room gate
  [[ "$since" =~ ^[0-9]+[smhd]$ ]] || { do_log "FATAL BOX_PICK_SINCE must be a duration (15m, 1h), got '$since'"; return 1; }
  [[ "$overflow" =~ ^[0-9]+$ ]] && ((overflow >= 100)) ||
    { do_log "FATAL BOX_PICK_OVERFLOW must be a whole % of the high mark, at least 100, got '$overflow'"; return 1; }
  [[ "$(basename "${PROJ_PATH:?PROJ_PATH unset}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || {
    do_log "FATAL cannot read <org>-<app> from $PROJ_PATH"; return 1; }
  org_app="${BASH_REMATCH[1]}"
  cnf="${BOX_PICK_CNF:-$APP_PATH/$org_app-cnf/$org_app/all.env.yaml}"
  [[ -r "$cnf" ]] || { do_log "FATAL no cnf $cnf"; return 1; }
  seed="$(yq -o=json -I=0 '.env.box.fleet_load.box_order // []' "$cnf")" || { do_log "FATAL cnf env.box.fleet_load.box_order does not read"; return 1; }
  jq -e 'type == "array" and all(.[]; type == "string" and test("^[a-z0-9][a-z0-9-]{0,31}$"))' >/dev/null 2>&1 <<<"$seed" ||
    { do_log "FATAL cnf env.box.fleet_load.box_order must be a list of box ids, got $seed"; return 1; }
  [[ -n "${ENV:-}" ]] && export LANE_ENV="$ENV"  # spl_lane_init reads it
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL the box loads live on the hub: set LANE_FLEET (or LEASE_FLEET in lease.conf)"; return 1; }

  spl_box_health_cnf "$cnf"
  spl_box_pick_reads "$1" "$since"
  target="$(<"$1/target")"
  if ! jq -e '(.low | type == "number") and (.high | type == "number") and (.box_order | type == "array")' >/dev/null 2>&1 <<<"$target"; then
    do_log "WARN the hub did not answer the fleet load target ($(tail -1 <<<"$target" | head -c 200)): the defaults 50 / 75 and the cnf order" >&2
    target='{"low":50,"high":75,"box_order":[],"source":"built-in default"}'
  fi
  stats="$(<"$1/stats")"
  jq -e '.rows | type == "array"' >/dev/null 2>&1 <<<"$stats" ||
    { do_log "FATAL the hub did not answer the box stats read: $(tail -1 <<<"$stats" | head -c 200)"; return 1; }
  health="$(spl_box_health_verdicts "$(<"$1/beats")" "" "$BH_GOOD_BEATS")" || {
    do_log "WARN the hub did not answer the box beats read: no box is judged unhealthy" >&2; health='{}'; }
  cicnf="$(spl_box_ci_cnf "$cnf")"
  ciage="$(jq -r .max_age_s <<<"$cicnf")"
  rows="$(<"$1/rows")"
  ci="$(spl_box_ci_from_rows "$rows" "$LANE_BOX_ROW_ID" \
    "$ciage" "$LANE_BOX" "$(spl_box_ci_jobs)")"
  own="$(spl_box_limits "$cnf")" || return 1
  room="$(spl_box_room "$cnf")" || return 1
  gate="$(spl_box_gate_line_from_rows "$cnf" "$rows" "$LANE_BOX_ROW_ID" "$ciage" "$LANE_BOX")" || return 1
  lcap="$(spl_box_pick_lane_cap "$cnf" "$rows" "$stats")" && lcap="$(jq -c --argjson o "$own" --argjson h "$(spl_box_pick_own "$stats" "$(spl_box_hwload_pick_held "$cnf" "$stats" "$rows" "$(spl_box_pick_full "$stats" "$(spl_box_pick_held "$stats" "$own")")")")" --argjson u "$(spl_box_pick_agents_unk "$stats")" --argjson g "$gate" --argjson lim "$(spl_box_pick_limit "$rows" "${BOX_PICK_KIND:-}" "$1")" --arg hi "${BOX_PICK_HIGH:-}" '. + {limit: $lim, own: $o, held: $h, agents_unk: $u, gate: $g, high: ($hi == "1")}' <<<"$lcap")" || return 1
  spl_box_pick_decide "$target" "$stats" "$seed" "$since" "$overflow" "$health" "$ci" "$cicnf" \
    "$(spl_box_pick_kept "$1" spl_box_pick_nokind "$rows" "${BOX_PICK_KIND:-}")" "${BOX_PICK_KIND:-}" \
    "$(spl_box_pick_kept "$1" spl_box_pick_quota "$rows" "${BOX_PICK_KIND:-}")" \
    "$(if spl_box_quota_unlimited "$cnf" "${BOX_PICK_KIND:-}"; then echo null; else spl_box_pick_wkmax "$cnf" "${BOX_PICK_KIND:-}"; fi)" "$(spl_box_cordon_fleet "$rows" "$LANE_BOX_ROW_ID" "$LANE_BOX")" \
    "$(spl_box_disk_from_stats "$stats" "" "$own")" "$(spl_box_disk_marks | cut -d' ' -f1)" \
    "$(spl_box_pick_kept "$1" spl_box_pick_quota_why "$rows" "${BOX_PICK_KIND:-}")" \
    "$(spl_box_quota_strict "$cnf" "${BOX_PICK_KIND:-}")" "$lcap" "$room"
}

# spl_box_pick_lane_cap CNF ROWS [STATS] -> {"lpc": N, "lpc_str": "...", "seat": bool,
# "counts": {"<box>": live_lanes}} for the per-core lane cap (SPL-7641).
# BOX_PICK_LANES_PER_CORE overrides cnf env.box.lanes_per_core (default 1.0;
# 0 = off). Live task lanes come from the hub registry ROWS, excluding BOX-0,
# role seats (SPL_ROLE_SEAT_RX / legacy 001..003), standing seat/role scopes
# ("role ", "seat ", "Seat brief:"), done rows and rows aged >= LANE_RECENT_S.
# BOX_PICK_REVIEW_SEAT=1 bypasses the cap. Only the lanes that build count
# (spec 206 F4, row R14a): a row whose phase (rdb 0374) is wait-review,
# wait-go or wait-land waits and gives its place back; no phase reads build.
# wait-gate (rdb 0452, SPL-8958: its gate waits for a box gate slot) counts as
# build, as it did before the phase was written: no placement number moves.
# landed (rdb 0400, SPL-8319: its pushed sha is on master, it waits for its
# ACCEPTED) gives it back too; so does any phase but build, in "now" as well.
# BOX_PICK_COUNT_PHASE (build | all) overrides cnf env.box.lane_cap_counts
# (default build); all is the undo, every live lane counts again. The object
# also carries "count": the mode used. The phase filter applies to "counts".
# "now" is the count both caps are judged by (SPL-8040 max_lanes, SPL-8101 the
# per-core one; "counts" only for a box with no entry in it): a lane's row
# is written when it starts, not while it works, so "counts" loses a lane after
# 2 h (2026-12-15: 1 counted on a box with 20 running). It reads the box's fresh
# BOX-0 row as spl_lane_load does: its live= ids, plus the rows written live
# after it, minus those written done, and in build mode minus the ids whose
# open row on that box has a phase other than build (SPL-8319: max_lanes, the
# cap a box hits first, counted landed and waiting lanes). No fresh BOX-0 row:
# no entry, "counts" is used.
# A BOX-0 scope is cut at 500 characters (spl_lane_box_report), so a long live=
# loses ids (SPL-8101 N2). For a cut one (500 long, no clean= after live=) the
# last id, which may be a part of one, is dropped, and the box's other live task
# rows of any age are added, at most as many as its latest STATS sample's
# agents_live (a plain number, never cut) has over the ids read: a stale row
# never lifts the count past what runs. No agents_live: only rows under 2 h.
spl_box_pick_lane_cap() {
  local lpc="${BOX_PICK_LANES_PER_CORE-}" seat=false counts now run role_rx cnt="${BOX_PICK_COUNT_PHASE-}"
  [[ -n "${SPL_ROLE_SEAT_RX:-}" ]] ||
    source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  role_rx="^(${SPL_ROLE_SEAT_RX}|(CLE|GRK|AGY|QWN)-00[1-3])$"
  [[ -n "$lpc" ]] || lpc="$(yq -r '.env.box.lanes_per_core // ""' "$1" 2>/dev/null)"
  [[ -n "$lpc" ]] || lpc="1.0"
  [[ "$lpc" =~ ^[0-9]+(\.[0-9]+)?$ ]] || { do_log "FATAL BOX_PICK_LANES_PER_CORE / env.box.lanes_per_core must be a non-negative number, got '$lpc'" >&2; return 1; }
  [[ "${BOX_PICK_REVIEW_SEAT:-0}" == 1 ]] && seat=true
  [[ -n "$cnt" ]] || cnt="$(yq -r '.env.box.lane_cap_counts // ""' "$1" 2>/dev/null)"
  [[ -n "$cnt" ]] || cnt=build
  [[ "$cnt" =~ ^(build|all)$ ]] || { do_log "FATAL BOX_PICK_COUNT_PHASE / env.box.lane_cap_counts must be build or all, got '$cnt'" >&2; return 1; }
  counts="$(jq -c --arg id "$LANE_BOX_ROW_ID" --arg role "$role_rx" --argjson max "${LANE_RECENT_S:-7200}" --arg cnt "$cnt" '
    [(.lanes // [])[]
      | select($cnt == "all" or ((.phase // "build") | . == "build" or . == "wait-gate"))
      | select(.agent_id != $id and .state == "live" and (.agent_id // "") != "" and (.agent_box // "") != ""
        and ((.agent_id | test($role)) | not)
        and (((.scope // "") | test("^(role |seat |seat brief:)"; "i")) | not)
        and ((.age_s == null) or (.age_s >= 0 and .age_s < $max)))]
    | group_by(.agent_box)
    | map({key: .[0].agent_box, value: ([.[].agent_id] | unique | length)})
    | from_entries' <<<"${2:-{\}}" 2>/dev/null || echo '{}')"
  run="$(jq -c '[(.rows // [])[] | select((.box // "") != "")] | group_by(.box) | map(max_by(.at) | {key: .box, value: .agents_live}) | from_entries' <<<"${3:-{\}}" 2>/dev/null)"
  now="$(jq -c --arg id "$LANE_BOX_ROW_ID" --arg role "$role_rx" --argjson max "${LANE_BOX_ROW_MAX_S:-3600}" --arg cnt "$cnt" \
    --argjson run "${run:-{\}}" --argjson recent "${LANE_RECENT_S:-7200}" '
    [(.lanes // [])[] | select((.agent_id // "") != "" and (.agent_box // "") != "" and .age_s != null and .age_s >= 0)] as $l
    | [$l[] | select(.agent_id == $id and .state == "live" and .age_s < $max)] | group_by(.agent_box) | map(min_by(.age_s)
      | . as $rep | [$l[] | select(.agent_box == $rep.agent_box and .agent_id != $id)] as $rows
      | [$rows[] | select(.age_s < $rep.age_s)] as $since
      | [$rows[] | select((.scope // "") | test("^(role |seat |seat brief:)"; "i")) | .agent_id] as $standing
      | [$rows[] | select($cnt == "build" and .state == "live" and ((.phase // "build") | . != "build" and . != "wait-gate")) | .agent_id] as $waits
      | ($rep.scope // "") as $sc | (($sc | length) >= 500 and ($sc | test(" clean=") | not)) as $cut
      | ([$sc | capture("(^| )live=(?<v>[^ ]*)")][0].v // (if $cut then "" else null end)) as $live | select($live != null)
      | ($live | split(",") | if $cut then .[:-1] else . end | map(select(length > 0)) | unique) as $ids
      | $run[$rep.agent_box] as $up
      | ([$rows[] | select($cut and .state == "live" and .age_s >= $rep.age_s and ($up != null or .age_s < $recent)) | .agent_id]
          - $ids - $standing - $waits | unique | map(select(test($role) | not)) | length) as $lost
      | {key: .agent_box, value: (($ids + [$since[] | select(.state == "live") | .agent_id] - [$since[] | select(.state == "done") | .agent_id] - $standing - $waits
          | unique | map(select(test($role) | not)) | length)
          + (if $up == null then $lost else [$lost, ([$up - ($ids | length), 0] | max)] | min end))})
    | from_entries' <<<"${2:-{\}}" 2>/dev/null || echo '{}')"
  jq -nc --argjson lpc "$lpc" --arg lpc_str "$lpc" --argjson seat "$seat" --arg cnt "$cnt" --argjson counts "$counts" --argjson now "$now" \
    '{lpc: $lpc, lpc_str: $lpc_str, seat: $seat, count: $cnt, counts: $counts, now: $now}'
}

# spl_box_pick_held STATS OWN -> {"<box>": why} for the boxes their own limits
# (spl_box_limits) keep out: a limit that does not read, the latest sample's
# mem_avail_kb under min_free_gb or missing (SPL-7875), or a never_workspaces
# entry the lane's BOX_PICK_WORKSPACES names (SPL-8884); "?" there, a workspace
# nobody can name, is refused by every box with a list (SPL-9384).
spl_box_pick_held() {
  jq -c --argjson own "$2" --arg ws "${BOX_PICK_WORKSPACES:-}" '
    [$ws | splits("[ ,]+") | select(length > 0)] as $lw
    | [.rows | group_by(.box)[] | max_by(.at) | .box as $b | .mem_avail_kb as $m | ($own[$b] // {}) as $o
      | (first(($o.never_workspaces // [])[] | select(. as $n | $lw | index([$n]))) // (if (($o.never_workspaces // []) | length) > 0 and ($lw | index(["?"])) then "unknown" else null end)) as $nw
      | {key: $b, value: (if $o.bad != null then "LIMITS \($o.bad)" elif $nw != null then "WORKSPACE \($nw) never runs here"
          elif ($o.min_free_gb // 0) == 0 then null
          elif $m == null then "MEM unknown, floor \($o.min_free_gb) GB"
          elif $m < $o.min_free_gb * 1048576 then "MEM \($m / 104857.6 | floor / 10) GB free < \($o.min_free_gb) GB" else null end)}]
    | from_entries' <<<"$1"
}

# spl_box_pick_full STATS HELD -> HELD plus the boxes at the agent window
# ceiling, SPOOL_AGENT_CEILING (40), each held only by its own count (SPL-9352):
# the boxes BOX_PICK_FULL names (the placer's live window count of its own box)
# and, for every box but this one (LANE_BOX), its latest sample's agents_live.
# Held like a full disk: review seats and the degraded fallback included. A
# reason already in HELD stays.
spl_box_pick_full() {
  jq -c --argjson h "${2:-{\}}" --arg full "${BOX_PICK_FULL:-}" --arg here "${LANE_BOX:-}" --argjson ceil "${SPOOL_AGENT_CEILING:-40}" '
    [$full | splits("[ ,]+") | select(length > 0)] as $f
    | [.rows | group_by(.box)[] | max_by(.at)
      | .box as $b | if ($f | index([$b])) then {key: $b, value: "WINDOWS at the ceiling \($ceil) on this box"}
        elif .box != $here and (.agents_live // 0) >= $ceil then {key: .box, value: "AGENTS \(.agents_live) >= the ceiling \($ceil)"}
        else empty end]
    | from_entries + ($h | with_entries(select(.value != null)))' <<<"$1"
}

# spl_box_pick_own STATS HELD -> HELD plus the boxes BOX_PICK_OWN_RUNS names:
# each starts its rows itself (SPL-9989), so the holder's pick leaves it out.
# Last of all: a reason that keeps the box's own run from starting a lane stays
# to be read (SPL-10080; before, the ceiling and the throttle were hidden).
spl_box_pick_own() {
  jq -c --argjson h "$2" --arg own "${BOX_PICK_OWN_RUNS:-}" '
    [$own | splits("[ ,]+") | select(length > 0)] as $o
    | [.rows[].box | select(. as $b | $o | index([$b])) | {key: ., value: "OWN RUN takes its rows itself"}]
    | from_entries + ($h | with_entries(select(.value != null)))' <<<"$1"
}

# spl_box_pick_agents_unk STATS -> the boxes, but this one (LANE_BOX) and those
# BOX_PICK_FULL names, whose latest sample has no agents_live (SPL-9352 N1):
# not proven full, so not held, but their BOX line says the window ceiling was
# not judged there.
spl_box_pick_agents_unk() {
  jq -c --arg full "${BOX_PICK_FULL:-}" --arg here "${LANE_BOX:-}" '
    [$full | splits("[ ,]+") | select(length > 0)] as $f
    | [.rows | group_by(.box)[] | max_by(.at) | .box as $b | select($b != $here and ($f | index([$b]) | not) and .agents_live == null) | $b]' <<<"$1"
}

# spl_box_pick_wkmax CNF [KIND] -> this pick's weekly mark: the review seats' for a
# logged review seat (BOX_PICK_REVIEW_SEAT=1), else KIND's own mark when it has
# one (vendor_weekly_max_pct, SPL-5432), else weekly_max_pct.
spl_box_pick_wkmax() {
  if [[ "${BOX_PICK_REVIEW_SEAT:-0}" == 1 ]]; then spl_box_quota_seat_max "$1" "${2:-}"; else spl_box_quota_max "$1" "${2:-}"; fi
}

# spl_box_pick_quota ROWS KIND -> KIND's weekly usage per box, {"<box>": pct}
# (spl_box_quota_from_rows; this box read live, its kept reading included;
# claude's the ACTIVE login's on a backup login, spl_claude_login_wk, SPL-5695). KIND "" -> {}.
# No KIND reading for this box: one more read before the pick holds (SPL-7097),
# claude's usage endpoint asked past its LANE_QUOTA_USAGE_S throttle but at most
# every LANE_QUOTA_REREAD_S (60) and never before its Retry-After. 2026-12-02:
# the weekly reset at 17:00Z dropped the main box's reading and its claude lanes
# held until a seat re-read it by hand (1 %).
# Still none for claude while the endpoint refuses this box (its Retry-After):
# a peer box's reading of the same login (spl_box_quota_borrow, SPL-7104).
spl_box_pick_quota() {
  [[ -n "${2:-}" ]] || { echo '{}'; return 0; }
  local q b
  declare -F spl_claude_login_wk >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-claude-login.func.sh"
  q="$(spl_box_quota_from_rows "$1" "$LANE_BOX_ROW_ID" "${LANE_BOX_ROW_MAX_S:-3600}" "$2" "$LANE_BOX" "$(spl_claude_login_wk "$(spl_box_pick_known "${3:-}")")")"
  if [[ -n "${LANE_BOX:-}" ]] && ! jq -e --arg h "$LANE_BOX" 'has($h)' >/dev/null 2>&1 <<<"$q"; then
    q="$(spl_box_quota_from_rows "$1" "$LANE_BOX_ROW_ID" "${LANE_BOX_ROW_MAX_S:-3600}" "$2" "$LANE_BOX" \
      "$(spl_claude_login_wk "$(LANE_QUOTA_USAGE_S="${LANE_QUOTA_REREAD_S:-60}" spl_box_quota_known)")")"
  fi
  if [[ "$2" == claude && -n "${LANE_BOX:-}" ]] && ! jq -e --arg h "$LANE_BOX" 'has($h)' >/dev/null 2>&1 <<<"$q" &&
    b="$(spl_box_quota_borrow "$1" "$LANE_BOX_ROW_ID" "$LANE_BOX")" && [[ "$b" =~ ^claude:([0-9]+)@ ]]; then
    q="$(jq -c --arg h "$LANE_BOX" --argjson p "${BASH_REMATCH[1]}" '.[$h] = $p' <<<"$q")"
  fi
  echo "$q"
}

# spl_box_pick_quota_why ROWS KIND -> where each box's reading came from and when
# (spl_box_quota_why_from_rows; this box from its kept file). KIND "" -> {}.
# claude on this box with no reading of its own: a borrowed one is
# {"src": "peer", "at"}; none while the endpoint refuses it is
# {"src": "throttled", "until": <Retry-After end>} (SPL-7104).
spl_box_pick_quota_why() {
  [[ -n "${2:-}" ]] || { echo '{}'; return 0; }
  local w b u=""
  w="$(spl_box_quota_wkr)"
  if [[ "$2" == claude && -n "${LANE_BOX:-}" && ",$w" != *",claude:"* ]]; then
    b="$(spl_box_quota_borrow "$1" "$LANE_BOX_ROW_ID" "$LANE_BOX")"
    if [[ -n "$b" ]]; then w="claude:peer:${b##*~}${w:+,$w}"; else u="$(spl_box_quota_throttled)"; fi
  fi
  spl_box_quota_why_from_rows "$1" "$LANE_BOX_ROW_ID" "$2" "$LANE_BOX" "$w" |
    jq -c --arg h "${LANE_BOX:-}" --arg u "$u" 'if $u != "" then .[$h] = {src: "throttled", until: ($u | tonumber)} else . end'
}

# spl_box_pick_limit ROWS KIND DIR -> {"<box>": {"out": bool, "until", "why"}} for
# the boxes whose agy is at its quota limit (out) or may be (SPL-7782). The judge
# is the queue's, spl_spawn_place_agy_state_read, on a lane load made of ROWS in
# place of a lane map run; a missing CLI is spl_box_pick_nokind's. {} for any other
# KIND and for the placer's own picks, which would turn its per-row hold
# (spl_spawn_place_agy_target) into a failed launch.
spl_box_pick_limit() {
  [[ "${2:-}" == agy && -z "${BOX_PICK_READS_DIR+x}" ]] || { echo '{}'; return 0; }
  # shellcheck disable=SC2034 # read by the queue's reader, in this scope
  local st SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" ASKS_BOX="$LANE_BOX" SPAWN_PLACE_RUN_DIR="$3" LANE_HUB_STATE="${LANE_HUB_STATE:-ok}"
  declare -F spl_spawn_place_agy_state_read >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-place.func.sh"
  spl_lane_load "$(jq -c '.lanes // []' <<<"$1" 2>/dev/null || echo '[]')" 2>/dev/null | jq -c '{load: .}' >"$3/agy-load"
  [[ -s "$3/agy-load" ]] || echo '{}' >"$3/agy-load"  # an empty file would start a lane map run
  st="$(spl_spawn_place_agy_state_read)"
  [[ -n "$st" ]] || do_log "WARN the queue's agy reader gave no answer: no box is judged by its agy limit" >&2
  jq -Rnc '[inputs | split("\t") | select(.[1] != "in" and ((.[2] // "") | test("quota")))
    | {key: .[0], value: {out: (.[1] == "out"), why: .[2], until: (.[2] | capture("until (?<t>[0-9TZ:-]+)").t)}}] | from_entries' <<<"$st"
}

# spl_box_pick_limit_jq -> the jq defs decide uses on .lim (spl_box_pick_limit):
# sure_first(f) = f on the boxes with none, else on all; limit_seg = the BOX
# line's part; limit_hold($k; $kind) = the hold line of the boxes $k.
spl_box_pick_limit_jq() {
  printf '%s' '
    def sure_first(f): (map(select(.lim == null)) | f) // f;
    def limit_seg: if .nokind or .lim == null then "" else "  \(.lim.why): \(if .lim.out then "not picked" else "after the others" end)" end;
    def limit_hold($k; $kind): [$k[] | select(.lim.out)] as $at
      | "pick=hold reason=waiting: \($kind) is at its quota limit on \([$at[].box] | join(", ")), the earliest reset \([$at[].lim.until] | min) [\([$k[] | .lim.why // "\(.box) \($kind) weekly \(.wk)%"] | join("; "))]: queue the lane, spawn nothing";'
}

# spl_box_pick_nokind ROWS KIND -> the boxes measured without KIND's CLI, as
# a JSON array: another box by the cli= of its latest BOX-0 row younger than
# LANE_BOX_ROW_MAX_S (no cli= = unknown, left out), this box by
# spool_vendor_clis (unknown = left out). KIND "" -> [].
spl_box_pick_nokind() {
  [[ -n "${2:-}" ]] || { echo '[]'; return 0; }
  local here_clis="?"
  declare -F spool_vendor_clis >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  here_clis="$(spool_vendor_clis 2>/dev/null)" || here_clis="?"
  jq -c --arg id "$LANE_BOX_ROW_ID" --argjson max "${LANE_BOX_ROW_MAX_S:-3600}" --arg here "$LANE_BOX" \
    --arg hc "$here_clis" --arg k "$2" '
    def lacks: (split(",") | index($k)) == null;
    [(.lanes // [])[] | select(.agent_id == $id and .state == "live" and (.age_s // -1) >= 0 and .age_s < $max)]
    | group_by(.agent_box) | map(min_by(.age_s))
    | [.[] | select(.agent_box != $here) | {b: .agent_box, c: ([(.scope // "") | capture("(^| )cli=(?<v>[^ ]*)")][0].v)}
       | select(.c != null and (.c | lacks)) | .b]
    + (if $hc != "?" and ($hc | lacks) then [$here] else [] end)' <<<"${1:-{\}}" 2>/dev/null || echo '[]'
}

# spl_box_pick_lane_cap_jq -> the jq def lane_cap($lc; box; cpus; max_lanes) ->
# {n, cap, src}: of the per-core cap and the box's own max_lanes (both by "now",
# else "counts"), the one with the least room left. cap null: no cap. And
# lane_cap_say(tail): the capped boxes of its input in words, by the cap
# that binds each (SPL-8101 N3): "per-core lane cap (a 4/4TAIL)" when it is the
# per-core one on all, else "lane cap (a 4/4 (cap 4/box), ...)".
spl_box_pick_lane_cap_jq() {
  printf '%s' 'def lane_cap($lc; $b; $cpus; $max):
    (($lc.now // {})[$b] // $lc.counts[$b] // 0) as $n
    | (if $lc.lpc > 0 then (($lc.lpc * $cpus) | floor | if . < 1 then 1 else . end) else null end) as $core
    | [{n: $n, cap: $core, src: "\($lc.lpc_str)/core"}, {n: $n, cap: $max, src: "\($max)/box"}
        | select(.cap != null)] | min_by(.cap - .n) // {n: $n, cap: null, src: ""};
  def lane_cap_say($tail): map(select(.lcapped)) | if all(.[]; .capsrc | endswith("/core"))
    then "per-core lane cap (\(map("\(.box) \(.lanes)/\(.lcap)") | join(", "))\($tail))"
    else "lane cap (\(map("\(.box) \(.lanes)/\(.lcap) (cap \(.capsrc))") | join(", ")))" end;'
}

# spl_box_pick_decide TARGET STATS SEED SINCE [OVERFLOW] [HEALTH] [CI] [CICNF] [NOKIND] [KIND] [QUOTA] [WKMAX] [CORDON] [DISK] [DISKMAX] [WKWHY] [WKSTRICT]
# -> the band line, one line per box in fill order, a WARN per box with no
# sample, then the pick line. HEALTH is spl_box_health_verdicts' object: a
# "degraded" or "recovering" box is left out of the pick unless every box with
# a sample is; then the recovering ones go first (a box that is bad now is the
# last choice, SPL-5138). CI
# is {"<box>": jobs} (spl_box_ci_from_rows), CICNF spl_box_ci_cnf's settings:
# a box with jobs > 0 gets the lower band, and at or over max_agents live
# agents (its sample's agents_live) it is left out of the pick. NOKIND
# (spl_box_pick_nokind) lists the boxes without KIND's CLI: never picked.
# QUOTA ({"<box>": pct}, spl_box_pick_quota) at or over WKMAX: never picked.
# CORDON ({"<box>": until_epoch}, spl_box_cordon_fleet): never picked, before
# the every-box-degraded fallback, so the fallback cannot take it either.
# DISK ({"<box>": {mount, pct}}, spl_box_disk_from_stats) at or over DISKMAX
# (the guard's high mark, 85): never picked, like a cordon; a box absent
# from DISK has no disk sample and is judged as before. WKWHY
# (spl_box_pick_quota_why): each reading's source and read time, named on the
# weekly hold line (SPL-4965). WKSTRICT (true when KIND has its own weekly
# mark, SPL-5432): a box with no KIND reading is not picked either, so an
# unknown never places a lane past the stop the owner set. WKMAX null (KIND
# has no weekly limit, spl_box_quota_unlimited, SPL-7137): no weekly hold below
# 100%; a reading of 100% (its limit hit) holds that box all the same (SPL-7780).
# LC, the last, is spl_box_pick_lane_cap's object with "own": spl_box_limits'
# per-box limits, and "held": spl_box_pick_held's reasons (SPL-7875): such a box
# is left out like one with a full disk. Per box ovr is the overflow mark that
# counts for this pick: its review_seat_overflow_pct for a review seat.
# ROOM, the 19th (spl_box_room, SPL-8333): null = off, the pick as before; else
# a box under a free-capacity floor is NO ROOM (not for a review seat) and the
# pick is the box with room with the most CPU idle; no idle reading -> as before.
# Free CPU does not take an author lane to a box at or over its high mark while
# another one that may take it is under its band (SPL-9730).
# LC "high" (BOX_PICK_HIGH, SPL-10222): such a box is never taken.
# LC "gate" (spl_box_gate_line_from_rows, SPL-9951): the boxes with a long gate
# line are asked only when the rule above finds no box among the others.
# LC "limit" (spl_box_pick_limit, SPL-7782): an "out" box is never picked, one
# that only may be at its limit is asked only when no other is found.
spl_box_pick_decide() {
  local lc="${18:-}" rm="${19:-null}"; [[ -n "$lc" ]] || lc='{"lpc":0,"lpc_str":"0","seat":false,"counts":{}}'
  TZ=UTC jq -r --argjson seed "$3" --arg since "$4" --argjson over "${5:-200}" --argjson hl "${6:-{\}}" --argjson ci "${7:-{\}}" \
    --argjson cc "${8:-{\"max_agents\":12,\"low\":25,\"high\":50\}}" --argjson nk "${9:-[]}" --arg kind "${10:-}" \
    --argjson wq "${11:-{\}}" --argjson wmax "${12:-90}" --argjson cd "${13:-{\}}" --argjson dk "${14:-{\}}" \
    --argjson dmax "${15:-$SPL_BOX_DISK_HIGH_PCT}" --argjson wy "${16:-{\}}" --argjson ws "${17:-false}" \
    --argjson lc "$lc" --argjson rm "$rm" --slurpfile st <(printf '%s' "$2") "$(spl_box_quota_held_jq)$(spl_box_pick_lane_cap_jq)$(spl_box_room_jq)$(spl_box_gate_line_jq)$(spl_box_pick_limit_jq)"'
    def unk($b): if $wy[$b].until != null then "unknown: usage endpoint throttled until \($wy[$b].until | todate)" else "unknown" end;
    def ago: (now - .) | floor | if . < 0 then 0 else . end | if . >= 3600 then "\(. / 3600 | floor)h\(. % 3600 / 60 | floor)m" else "\(. / 60 | floor)m" end;
    . as $t
    | (if ($t.box_order | length) > 0 then {o: $t.box_order, src: "hub"} else {o: $seed, src: "cnf seed"} end) as $ord
    | ($st[0].rows | group_by(.box) | map(max_by(.at)) | map({key: .box, value: .}) | from_entries) as $last
    | ($ord.o + (($last | keys) - $ord.o | sort)) as $boxes
    | [$boxes[] as $b | ($last[$b]) as $r | (($t.boxes // {})[$b]) as $own
        | (if $own != null then {low: $own.low, high: $own.high, aim: (if ($own.aim // 0) > 0 then $own.aim else $own.high end), src: "box"}
           else {low: $t.low, high: $t.high, aim: $t.high, src: "fleet"} end) as $b0
        | ($ci[$b] // 0) as $jobs
        | (if $jobs > 0 then ({low: ([$b0.low, $cc.low] | min), high: ([$b0.high, $cc.high] | min), src: "\($b0.src), ci busy"} | . + {aim: ([([$b0.aim, .high] | min), .low] | max)}) else $b0 end) as $band
        | (($lc.own // {})[$b] // {}) as $o | (if $lc.seat then $o.review_seat_overflow_pct // $over else $over end) as $ovr
        | if $r == null or ($r.cpus // 0) < 1 then {box: $b, miss: true}
          else ($r.load5 * 100 / $r.cpus) as $p
          | room_cap($rm; $lc; $b; $r; $o.max_lanes) as $lcap
          | {box: $b, load5: $r.load5, cpus: $r.cpus, pct: $p, at: $r.at, band: $band,
             state: (if $p >= $band.high then "full" elif $p >= $band.low then "in band" else "under" end),
             cord: ($cd[$b] != null), until: $cd[$b], disk: $dk[$b], dfull: ($dk[$b] != null and $dk[$b].pct >= $dmax),
             down: ($hl[$b].state == "degraded"), sick: ($hl[$b].state == "degraded" or $hl[$b].state == "recovering"), why: ($hl[$b].why // ""),
             jobs: $jobs, agents: $r.agents_live, capped: ($jobs > 0 and ($r.agents_live // 0) >= $cc.max_agents),
             lanes: $lcap.n, lcap: $lcap.cap, lcapped: ($lcap.cap != null and ($lc.seat | not) and $lcap.n >= $lcap.cap),
             capsrc: $lcap.src,
             ovr: $ovr, cpuover: ($p >= $band.high * $ovr / 100),
             held: ($lc.held // {})[$b],
             nokind: ($nk | index($b) != null), wk: $wq[$b], lim: ($lc.limit // {})[$b],
             wkover: ($kind != "" and weekly_held($wq[$b]; $wmax; $ws))}
          end | room_mark($rm; $lc.seat; $b; $r; $o)] as $rows
    | ([$rows[] | select(.miss | not)]) as $all | [$all[] | select(.cord | not)] as $uncord | [$uncord[] | select((.dfull | not) and .held == null)] as $open
    | ([$open[] | select(.sick | not)] | if length == 0 then [$open[] | select(.down | not)] else . end | if length == 0 then $open else . end | map(select(.capped | not))) as $seen0
    | [$seen0[] | select(.nokind | not)] as $kinded | [$kinded[] | select((.wkover | not) and .lim.out != true)] as $seen | [$seen[] | select((.lcapped | not) and (.noroom | not) and (.ovr >= 100 or (.cpuover | not)))] as $pickable
    | ($pickable | if $lc.high or (($lc.seat | not) and any(.[]; .pct < .band.low)) then map(select(.pct < .band.high)) else . end) as $cand
    | ($cand | sure_first(gate_first($lc.gate; room_pick($rm) // (first(.[] | select(.pct < .band.low)) | . + {why: "low"})
       // (first(.[] | select(.pct < .band.aim)) | . + {why: (if .band.aim < .band.high then "aim" else "high" end)}) // (first(.[] | select(.pct < .band.high)) | . + {why: "high"})
       // ([.[] | select(.cpuover | not)] | min_by(.pct / .band.high) | if . == null then null else . + {why: "over"} end) // null))) as $pick
    | [$open[] | select(.sick and (.down | not) and (.capped | not) and (.nokind | not) and (.wkover | not) and .lim.out != true and (.lcapped | not) and (.noroom | not) and (.cpuover | not))] as $benched
    | "fleet load target: \($t.low)..\($t.high) % of cores (source \($t.source // "hub")), \(($t.boxes // {}) | length) per-box band(s), order \($boxes | join(" ")) (\($ord.src)), samples \($since)\(if ($t.slot // "") != "" then ", time slot \($t.slot) (UTC, the hub clock)" else "" end)",
      ($rows[] | if .miss then "WARN box \(.box): no load sample in the last \($since), skipped"
        else "BOX \(.box)  load5 \(.load5)  cpus \(.cpus)  \(.pct | floor)%  \(.state)  band \(.band.low)..\(.band.high)\(if .band.aim < .band.high then " aim \(.band.aim)" else "" end) (\(.band.src))\(if .cord then "  CORDONED (until \(.until | todate))" else "" end)\(if .dfull then "  DISK \(.disk.mount) \(.disk.pct)% >= \($dmax)%: not picked" else "" end)\(if (.disk.missing // []) != [] then "  DISK \(.disk.missing | join(",")): not in the sample" else "" end)\(if .held != null then "  \(.held): not picked" elif (.box as $bx | ($lc.agents_unk // []) | index([$bx])) then "  AGENTS unknown (no agents_live in its sample): the window ceiling is not judged" else "" end)\(if $lc.seat and .ovr != $over then "  review-seat overflow \(.ovr)%" else "" end)\(if .down then "  DEGRADED (\(.why))" elif .sick then "  RECOVERING (\(.why))" else "" end)\(if .jobs > 0 then "  ci busy: \(.jobs) jobs, cap \($cc.max_agents) (agents \(.agents // "?"))\(if .capped then ", AT CAP: not picked" else "" end)" else "" end)\(if .lcapped then "  lanes \(.lanes)/\(.lcap) (cap \(.capsrc)), AT LANE CAP: not picked" else "" end)\(room_seg($rm))\(gate_seg($lc.gate))\(if .nokind then "  no \($kind) CLI: not picked" else "" end)\(
          if $kind == "" or .nokind then "" elif $wmax == null and .wkover then "  \($kind) weekly \(.wk)% >= 100%: not picked (no weekly limit set, but 100% is its limit hit)" elif $wmax == null then "  \($kind) weekly \(if .wk == null then "unknown" else "\(.wk)%" end), no weekly limit" elif .wk == null and $ws then "  \($kind) weekly \(unk(.box)), its own mark \($wmax)%: not picked" elif .wk == null then "  \($kind) weekly \(unk(.box))" elif .wkover then "  \($kind) weekly \(.wk)% >= \($wmax)%: not picked" else "  \($kind) weekly \(.wk)%" end)\(limit_seg)\(if $pick != null and .box == $pick.box then "  <- pick" else "" end)" end),
      (if ($open | length) > 0 and all($open[]; .sick) then "WARN every box with a load sample is degraded or recovering: the pick ignores the bench" else empty end),
      (if $pick != null and $kind != "" and $wmax != null and $pick.wk == null then "INFO \($pick.box): \($kind) weekly usage unknown (never measured, its reset passed, it lapsed with no re-read, or its BOX-0 row is an hour old): placed anyway" else empty end),
      ((if $pick == null and $lc.high and ($pickable | length) > 0 then "pick=hold reason=each box that may take this lane is at or over its high mark (\([$pickable[] | "\(.box) \(.pct | floor)% >= \(.band.high)%"] | join(", "))): queue the lane, spawn nothing" elif $pick == null and ($all | length) > 0 and ($uncord | length) == 0 then
         "pick=hold reason=every box with a sample is CORDONED (\([$all[].box] | join(" "))): queue the lane, spawn nothing"
       elif $pick == null and ($open | length) == 0 and any($uncord[]; .held != null) then
         "pick=hold reason=every box with a sample is held by its disk or its own per-box limits (\([$uncord[] | "\(.box) \(.held // "DISK \(.disk.mount) \(.disk.pct)% >= \($dmax)%")"] | join(", "))): queue the lane, spawn nothing"
       elif $pick == null and ($uncord | length) > 0 and ($open | length) == 0 then
         "pick=hold reason=every box with a sample is at or over the disk headroom mark \($dmax)% (\([$uncord[] | "\(.box) \(.disk.mount) \(.disk.pct)%"] | join(", "))): queue the lane, spawn nothing"
       elif $pick == null and ($benched | length) > 0 then
         "pick=hold reason=every box that could take this lane is in its recovering hold (\([$benched[] | "\(.box) \(.why)"] | join(", "))): queue the lane, spawn nothing"
       elif $pick == null and ($seen0 | length) > 0 and ($kinded | length) == 0 then
         "pick=nokind reason=no box with room has a \($kind) CLI for the agent user (measured without it: \($nk | join(" "))): spawn nothing"
       elif $pick == null and ($seen | length) == 0 and any($kinded[]; .lim.out) then limit_hold($kinded; $kind) elif $pick == null and ($kinded | length) > 0 and ($seen | length) == 0 then
         "pick=hold reason=waiting: \($kind) weekly >= \($wmax // 100)%\(if $ws and any($kinded[]; .wk == null) then " or unknown" else "" end) on \([$kinded[].box] | join(", ")) [\([$kinded[] | "\(.box) \(if .wk == null and $wy[.box].until != null then "\($kind) weekly \(unk(.box))" elif .wk == null then "unknown (no reading)" else "\(.wk)% \(if $wy[.box] != null then "\($wy[.box].src) read \($wy[.box].at | ago) ago" else "source not stated" end)" end)"] | join("; "))]: queue the lane, spawn nothing"
       elif $pick == null and $rm != null and ($seen | length) > 0 and any($seen[]; .noroom) and all($seen[]; .noroom or .lcapped or (.ovr < 100 and .cpuover)) then room_hold($seen)
       elif $pick == null and ($seen | length) > 0 and all($seen[]; .lcapped) then
         "pick=hold reason=every box with a sample is at its \($seen | lane_cap_say("; lanes_per_core \($lc.lpc_str)"))\(if any($seen[]; .cpuover) then "; also past overflow mark (\($over)% of high): \([$seen[] | select(.cpuover) | "\(.box) \(.pct | floor)% >= \(.band.high * .ovr / 100 | floor)%"] | join(", "))" else "" end): queue the lane, spawn nothing"
       elif $pick == null then
         "pick=hold reason=no box with a sample is below its overflow mark (\($over)% of its high\([$all[] | select(.ovr != $over) | ", \(.box) at its own \(.ovr)%"] | add // ""))\(if any($all[]; .capped) then " or under its CI-busy agent cap" else "" end)\(if any($seen[]; .lcapped) then " or under its \($seen | lane_cap_say(""))" else "" end): queue the lane, spawn nothing"
       elif $pick.why == "over" then
         "pick=\($pick.box) reason=every box is at or above its high mark; \($pick.box) is the least past its band (\($pick.pct | floor)% on high \($pick.band.high)%, overflow \($pick.band.high * $pick.ovr / 100 | floor)%)"
       elif $pick.why == "room" then ($pick | room_why) elif $pick.why == "aim" then
         "pick=\($pick.box) reason=\($pick.box) is the first box in order below its aim (\($pick.pct | floor)% < \($pick.band.aim)%), every box is at or above its low mark"
       elif $pick.why == "low" then
         "pick=\($pick.box) reason=\($pick.box) is the first box in order below its low mark (\($pick.pct | floor)% < \($pick.band.low)%)"
       else
         "pick=\($pick.box) reason=\($pick.box) is the first box in order below its high mark (\($pick.pct | floor)% < \($pick.band.high)%), every box is at or above its low mark"
       end) + ($pick | gate_after($lc.gate; $cand)))' <<<"$1"
}
