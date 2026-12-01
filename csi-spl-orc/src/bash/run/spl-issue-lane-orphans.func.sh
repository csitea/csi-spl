#!/bin/bash
#------------------------------------------------------------------------------
# @description Close or end the wip issues every lane has left (SPL-6913;
# @description owner HUM-10, t1 642d6cc6 msgs 3168096d, 8c4808fe: "why those
# @description lanes are reported as ended, but the issues in there are marked
# @description as wip ... I would expect that also the issues will be done").
# @description A lane's window close (agent-id-retire.sh step 6) sets its hub
# @description lane row done and never looks at its issue, so the issue of the
# @description LAST lane stayed wip. This reads every wip and onhold level-2
# @description issue that a lane row names (issue_key or origin_issue, every
# @description row of the lane map, done ones too) and, only when no lane on
# @description it is live, its last lane has been done for
# @description ISSUE_ORPHAN_GRACE_MIN, no queued spawn ask names it (in its
# @description summary or its brief) or works on its topic with a brief that is
# @description not on this box, and no human changed it after that lane ended:
# @description a commit on ISSUE_GIT_REF that closes the key (the landing rule
# @description of issue-close-landed.py --keys) and that the closer's ledger
# @description has not acted on sets it done; none, or only one the ledger
# @description shows already closed it once (it was reopened since), and wip,
# @description ends it as ISSUE_ORPHAN_END_STATUS; an unreadable ledger keeps
# @description it. The status moves first, then a comment says why. Anything
# @description else is kept, with the guard that held it. A lane map whose hub
# @description did not answer (only this box's rows) stops the run.
# @description DRY_RUN=1 (the default) prints the plan, one TSV line per issue:
# @description key, status, done|end|keep, reason. The standing run is off by
# @description default: the closer's cron runs it only when the box config
# @description says ISSUE_LANE_ORPHANS=1 (issue-close-landed-cron.sh).
# @param ENV (required) - dev or prd, or self (a self-hosted hub: do_spl_desk_cnf)
# @param TENANT_ID (required) - the tenant the desk is seated in
# @param DESK_AGENT (required) - the agent the hub reads and writes as
# @param DESK_BOX (optional) - default box-desk
# @param ISSUE_ORPHAN_GRACE_MIN (optional) - minutes the last lane must be done, default 30
# @param ISSUE_ORPHAN_END_STATUS (optional) - onhold (default), diss or blocked
# @param ISSUE_ORPHAN_LANES (optional) - a lane map JSON file; default lane-map.sh list --all --json
# @param ISSUE_ORPHAN_QUEUE (optional) - a spawn queue JSON file; default do_spl_spawn_queue
# @param ISSUE_ORPHAN_BRIEFS (optional) - the queued briefs dir, default <SPOOL_ROOT>/dispatch/briefs
# @param ISSUE_GIT_DIR (optional) - default this repo; ISSUE_GIT_REF default origin/master
# @param ISSUE_ORPHAN_LEDGER (optional) - the closer's closed.tsv; default <ISSUE_CLOSE_STATE_DIR, else the closer cron's state dir>/closed.tsv
# @param ISSUE_NOW (optional) - unix seconds, default now (tests)
# @param ISSUE_PLAN (optional) - plan path; default $SPL_STATE_DIR/issue-lane-orphans/<tenant>-<utc>.plan.tsv
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=c-684 DESK_BOX=box-rsp ./run -a do_spl_issue_lane_orphans
#------------------------------------------------------------------------------
do_spl_issue_lane_orphans() {
  local dry=1 work plan rc=0
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  spl_issue_orphan_check || return 1
  # The desk first: do_spl_desk_cnf sets SPL_STATE_DIR, the plan's default dir.
  spl_desk_issue_once >&2 || return 1
  plan="$(spl_issue_orphan_plan_path)" || return 1
  work="$(mktemp -d)"
  if spl_issue_orphan_inputs "$work" && spl_issue_orphan_select "$work" >"$plan"; then
    spl_issue_orphan_finish "$plan" "$dry" || rc=1
  else
    rc=1
  fi
  rm -rf "$work"
  return $rc
}

# spl_issue_orphan_check: the shape of every knob, before any hub call.
spl_issue_orphan_check() {
  [[ "${ISSUE_ORPHAN_GRACE_MIN:-30}" =~ ^[0-9]+$ ]] ||
    { do_log "FATAL ISSUE_ORPHAN_GRACE_MIN must be a whole number, got: '${ISSUE_ORPHAN_GRACE_MIN:-}'"; return 1; }
  [[ "${ISSUE_ORPHAN_END_STATUS:-onhold}" =~ ^(onhold|diss|blocked)$ ]] ||
    { do_log "FATAL ISSUE_ORPHAN_END_STATUS must be onhold, diss or blocked, got: '${ISSUE_ORPHAN_END_STATUS:-}'"; return 1; }
  [[ -z "${ISSUE_NOW:-}" || "$ISSUE_NOW" =~ ^[0-9]+$ ]] ||
    { do_log "FATAL ISSUE_NOW must be unix seconds, got: '$ISSUE_NOW'"; return 1; }
  local f
  for f in ISSUE_ORPHAN_LANES ISSUE_ORPHAN_QUEUE; do
    [[ -z "${!f:-}" || -r "${!f}" ]] || { do_log "FATAL $f is not a readable file: '${!f}'"; return 1; }
  done
}

# spl_issue_orphan_plan_path -> ISSUE_PLAN, or a fresh name in a 0700 state dir (0600).
spl_issue_orphan_plan_path() {
  local p="${ISSUE_PLAN:-${SPL_STATE_DIR}/issue-lane-orphans/${TENANT_ID:-tenant}-$(date -u +%Y%m%dT%H%M%SZ).plan.tsv}"
  mkdir -p "$(dirname "$p")" || return 1
  [[ -n "${ISSUE_PLAN:-}" ]] || chmod 700 "$(dirname "$p")"
  (umask 077; : >"$p") || return 1
  chmod 600 "$p"
  printf '%s\n' "$p"
}

# spl_issue_orphan_inputs WORK: issues.json, lanes.json, queue.json in WORK.
# A read that fails stops the run: an unread lane map or queue proves nothing.
spl_issue_orphan_inputs() {
  local work="$1" lm="$PROJ_PATH/src/bash/features/spawn-agents/scripts/lane-map.sh"
  spl_issue_list_fetch --status wip,onhold --limit 500 >"$work/issues.json" ||
    { do_log "FATAL the hub did not list the wip and onhold issues"; return 1; }
  if [[ -n "${ISSUE_ORPHAN_LANES:-}" ]]; then cp "$ISSUE_ORPHAN_LANES" "$work/lanes.json"
  else
    # Its JSON starts at the first line that opens with "{": a log line may come first.
    bash "$lm" list --all --json 2>/dev/null | sed -n '/^{/,$p' >"$work/lanes.json"
  fi
  if [[ -n "${ISSUE_ORPHAN_QUEUE:-}" ]]; then cp "$ISSUE_ORPHAN_QUEUE" "$work/queue.json"
  else
    SPAWN_QUEUE_FORMAT=json SPAWN_QUEUE_SHARE=0 SPAWN_QUEUE_ARCHIVED=0 SPAWN_QUEUE_PAUSED=0 do_spl_spawn_queue 2>/dev/null |
      grep '^{' | tail -n 1 >"$work/queue.json"
  fi
  jq -e '.lanes | type == "array"' "$work/lanes.json" >/dev/null 2>&1 ||
    { do_log "FATAL the fleet lane map did not answer: nothing is closed without it"; return 1; }
  # R7 W1: a hub that did not answer still gives rc 0 and THIS box's rows only;
  # a live lane on another machine would be missed. Only the whole map counts:
  # hub "ok", or "off" (one machine, no hub).
  local hub
  hub="$(jq -r '.hub // "missing"' "$work/lanes.json")"
  [[ "$hub" == ok || "$hub" == off ]] ||
    { do_log "FATAL the fleet lane map is partial (hub: $hub): other machines' lanes are unread, nothing is closed"; return 1; }
  jq -e '.queue | type == "array"' "$work/queue.json" >/dev/null 2>&1 ||
    { do_log "FATAL the spawn queue did not answer: nothing is closed without it"; return 1; }
}

# spl_issue_orphan_select WORK -> the plan TSV (key, status, done|end|keep, reason).
spl_issue_orphan_select() {
  local dir="${ISSUE_GIT_DIR:-$PROJ_PATH}" ref="${ISSUE_GIT_REF:-origin/master}"
  git -C "$dir" rev-parse --verify -q "$ref^{commit}" >/dev/null ||
    { do_log "FATAL $ref is not a commit in $dir: fetch first or set ISSUE_GIT_REF"; return 1; }
  python3 "$PROJ_PATH/src/bash/scripts/issue-lane-orphans.py" "$1/issues.json" "$1/lanes.json" "$1/queue.json" \
    "${ISSUE_ORPHAN_BRIEFS:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/briefs}" "$dir" "$ref" \
    "${ISSUE_NOW:-$(date -u +%s)}" "${ISSUE_ORPHAN_GRACE_MIN:-30}" "$PROJ_PATH/src/bash/scripts/issue-close-landed.py" \
    "$(spl_issue_orphan_ledger)"
}

# spl_issue_orphan_ledger -> the closer's ledger (closed.tsv) of this env and
# tenant: ISSUE_ORPHAN_LEDGER, else the closer cron's state dir (R7 W2).
spl_issue_orphan_ledger() {
  local oa
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  printf '%s\n' "${ISSUE_ORPHAN_LEDGER:-${ISSUE_CLOSE_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$oa/issue-close-landed/${ENV}-${TENANT_ID}}/closed.tsv}"
}

# spl_issue_orphan_finish PLAN DRY: the counts; the plan, or the moves.
spl_issue_orphan_finish() {
  local plan="$1" dry="$2" counts
  counts="$(awk -F'\t' 'NF { c[$3]++ } END { printf "done=%d end=%d keep=%d", c["done"], c["end"], c["keep"] }' "$plan")"
  if (( dry )); then
    cat "$plan"
    do_log "OK DRY_RUN $counts, nothing was changed. PLAN $plan"
    return 0
  fi
  spl_issue_orphan_apply "$plan" "$counts"
}

# spl_issue_orphan_apply PLAN COUNTS: the status, then the reason comment, per
# done / end row. Status first (R7 N1): a failed move posts no comment, so a
# move that keeps failing never repeats the comment every tick; a failed
# comment after the move is one WARN (the issue leaves the plan once moved).
spl_issue_orphan_apply() {
  local plan="$1" key act why to out n=0 fail=0
  while IFS=$'\t' read -r key _ act why; do
    case "$act" in
      "done") to="done" ;;
      end) to="${ISSUE_ORPHAN_END_STATUS:-onhold}" ;;
      *) continue ;;
    esac
    if out="$(spl_desk_issue_run update --ref "$key" --status "$to" 2>&1)"; then
      out="$(spl_desk_issue_run comment --ref "$key" \
        --body "Set $to by do_spl_issue_lane_orphans (SPL-6913): $why." 2>&1)" ||
        do_log "WARN $key is $to, but its reason comment failed: $out"
      do_log "OK $key -> $to: $why"
      n=$((n + 1))
    else
      do_log "FATAL $key -> $to: $out"
      fail=$((fail + 1))
    fi
  done <"$plan"
  (( fail == 0 )) || { do_log "FATAL moved $n, $fail failed (above). PLAN $plan"; return 1; }
  do_log "OK moved $n ($2). PLAN $plan"
}
