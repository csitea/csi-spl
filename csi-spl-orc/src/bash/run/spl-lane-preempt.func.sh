#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description PRIORITY-1 PREEMPTION, THE VICTIM PICKER (spec 150 section 3.4.1
# @description "Priority-1 preemption", row B16a, case C413; owner HUM-10 t1
# @description 45c362c9 msg 1eeb0f9a: "by even pausing prio-04 and prio-05
# @description already running lanes"; poll 5c77d515 A; poll 42eb27c6 Q8 = A,
# @description msg 9b05df65; t1 2bd9d9df msg 98ac9978 "even pauses prio
# @description 2,3,4,5 lanes", SPL-9584). A queued priority 1 ask that a capacity hold keeps
# @description out names the running lane that would make room for it:
# @description   eligible: a live worker lane of priority 5, 4, 3 or 2 (a lane
# @description     with no priority is 3), on BOX when one is named
# @description   protected, never picked: priority 1, a role seat, a
# @description     human hold (.human-hold, do_spl_wd_hold), a lane mid-push or
# @description     mid pre-push gate (ROTATE_LANE_GATE_RE), a lane whose work
# @description     was ACCEPTED, and a lane whose facts were not read (SPL-9735:
# @description     a lane of another box has the facts that box sends, asked for
# @description     through spawn-remote.sh --preempt; that box pauses it too);
# @description     a lane whose issue
# @description     or slug a priority 1 row waits on, directly or through a chain
# @description     of After: lines, counts as priority 1 while it waits (SPL-9674,
# @description     owner msg 5eeda7af). The queue not read: nothing is picked
# @description   order (SPL-9674; owner HUM-10, t1 6d00fb7f, msgs 0fdfadef and
# @description     a7adc444, replaces Q8 = A): the lowest priority first, 5 -> 4
# @description     -> 3 -> 2; within one priority a lane lowered to it first (its
# @description     brief's Priority: line is more urgent, SPL-9735, example 42),
# @description     then a worker before a review seat (a
# @description     -reviewer slug, or an R7 review row); with no BOX the box
# @description     with the higher load first; an idle pane before a busy one;
# @description     the youngest first
# @description   none eligible: INFO "prio-1 preemption: no eligible prio 2..5
# @description     victim" and ONE note per ask to the dispatch lease holder
# @description DRY_RUN=1 (the default, row B16a) prints the pick and pauses
# @description nothing. DRY_RUN=0 (row B16b, Q7 = A, case C414a) pauses it, with
# @description no work lost:
# @description   1. a spool note to the lane (task lane-preempt-<id>): finish the
# @description      command, no new edits, pausing in SPAWN_PREEMPT_GRACE_SEC
# @description   2. polls its heartbeat for idle up to that grace (60 s); a push
# @description      or gate that starts meanwhile calls the pause off
# @description   3. do_spl_lane_wip_push to refs/heads/wip/<branch>; a refused or
# @description      failed push (secret scan, hygiene) calls the pause off
# @description   4. writes <spool root>/<id>/lifetime/paused.json; the worktree,
# @description      branch and spool dir stay (workdir-sweep.sh: KEEP paused)
# @description   5. closes its window: tmux-close-window.sh --agent <id>
# @description   6. tells the dispatch holder (spawn-queue) and the lane's issue
# @description      (do_spl_issue_comment), and appends queue.lane_preempted to
# @description      <spool root>/dispatch/queue-events.jsonl
# @description   7. (row B16c, case C414b, Q7 = A) enqueues the resume ask: a
# @description      brief <briefs>/resume-lane-<id>-<ts>.md carrying
# @description      `Resume-Lane: <id>`, the lane's issue, discussion, class and
# @description      its paused lane's brief; do_spl_ask_put + do_spl_spawn_enqueue
# @description      (SPAWN_PLACE=<vendor>:<slug>), its priority set to the
# @description      lane's, then moved to the FRONT of that priority tier (PUT
# @description      /v1/operator/fleet-asks/<id>/position, standing owner msg
# @description      9b05df65) when other rows of that priority are queued; its
# @description      id is paused.json's resume_ask_id. Not queued: one note
# @description      to the dispatch holder, the pause stands. The placer places
# @description      it like any row (the priority barrier holds it) and
# @description      spawn-window.sh restores the lane (do_spl_lane_resume).
# @description A pause called off moves to the next victim (PREEMPT_TRIES, 3).
# @description One pause per ask on all boxes (SPL-9735): just before paused.json
# @description the box puts the ask's pause on the hub (role preempt, one id per
# @description ask); a second put answers "not created" and pauses nothing.
# @description rc 3 = another box is asked for facts or a pause: ask again later.
# @param PREEMPT_ASK (optional) - the priority 1 ask id (8+ hex) that waits; needed but with PREEMPT_FACTS
# @param PREEMPT_BOX (optional) - the box of a per-box hold; empty = global
# @param PREEMPT_LANE (optional) - the receiver's call: pause this lane of this box and no other, for a queued priority 1 ask
# @param PREEMPT_FACTS (optional) - the receiver's call: "<id> ...", prints preempt-facts<TAB><json> of these lanes of this box
# @param PREEMPT_REMOTE (optional, tests) - replaces spawn-remote.sh
# @param ENV (optional) - dev or prd (default the fleet's, LEASE_ENV), the hub whose GET /v1/operator/fleet-lanes is read
# @param PREEMPT_LANES_FILE (optional) - a fleet-lanes JSON to read instead of the hub (tests, replays)
# @param PREEMPT_LOADS (optional) - "<box>=<load> ..." for the global tie-break; default this box's load5
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param PREEMPT_TOPIC (optional) - the priority 1 ask's topic, named in the notes
# @param SPAWN_PREEMPT_GRACE_SEC (optional) - seconds the lane gets to finish its command, default 60
# @param PREEMPT_TRIES (optional) - victims tried at most when a pause is called off, default 3
# @param SPAWN_PREEMPT_COOLDOWN_MIN (optional) - minutes a resumed lane is immune (its <spool>/<id>/lifetime/resumed, written by the resume, row B16c, is younger), default 5
# @param PREEMPT_FROM (optional) - the resume ask's sender, <ID>@<box>; default the dispatch lease holder
# @param PREEMPT_RUN (optional, tests) - replaces ./run for do_spl_ask_put and do_spl_spawn_enqueue
# @param LANE_FLEET (optional) - the fleet of the resume ask's position, default main
# @param DRY_RUN (optional) - 1 (default) names the victim; 0 pauses it
# @example ENV=prd PREEMPT_ASK=1a2b3c4d ./run -a do_spl_lane_preempt
# @example ENV=prd PREEMPT_ASK=1a2b3c4d PREEMPT_BOX=sat DRY_RUN=0 ./run -a do_spl_lane_preempt
#------------------------------------------------------------------------------
do_spl_lane_preempt() {
  local ask="${PREEMPT_ASK:-}" box="${PREEMPT_BOX:-}" only="${PREEMPT_LANE:-}" lanes facts pick rc=0 here
  : "${SPOOL_ROOT:=/var/spool-hub}"
  # cron and a hand run have neither ASKS_BOX nor ENV; the queue's init reads both (SPL-9735)
  [[ -n "${LANE_FLEET:-}" ]] || ! declare -F spl_spawn_q_init >/dev/null || spl_spawn_q_init || [[ -n "${PREEMPT_FACTS:-}" ]] || return 1
  here="$(spl_lane_preempt_here)"
  local ASKS_BOX="$here" ENV="${ENV:-${LANE_ENV:-}}"
  if [[ -n "${PREEMPT_FACTS:-}" ]]; then
    lanes="$(jq -n -c --arg i "$PREEMPT_FACTS" --arg b "$ASKS_BOX" '$i | split(" ") | map({agent_id: ., agent_box: $b, state: "live"})')"
    printf 'preempt-facts\t%s\n' "$(spl_lane_preempt_facts "$lanes")"; return 0
  fi
  [[ "$ask" =~ ^[0-9a-f-]{8,36}$ ]] || { do_log "FATAL PREEMPT_ASK must be an ask id (8..36 hex), got: '$ask'"; return 1; }
  [[ -z "$box" || "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL PREEMPT_BOX must be a box name, got: '$box'"; return 1; }
  [[ "${DRY_RUN:-1}" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '${DRY_RUN}'"; return 1; }
  if [[ -z "$only" && "${DRY_RUN:-1}" == 0 ]]; then spl_lane_preempt_far_pending "$ask" || rc=$?; (( rc == 1 )) || return "$rc"; fi
  lanes="$(spl_lane_preempt_lanes)" || { do_log "WARN prio-1 preemption: the running lanes were not read: nothing is paused for ask ${ask:0:8}"; return 1; }
  if [[ -n "$only" ]]; then spl_lane_preempt_only "$lanes" "$ask" "$only" || return 1; box="$ASKS_BOX" lanes="$REPLY"; fi
  facts="$(spl_lane_preempt_far_facts "$lanes" "$(spl_lane_preempt_facts "$lanes")" "$ask" "$box")"
  lanes="$(spl_lane_preempt_ci "$lanes" "$facts")"
  facts="$(spl_lane_preempt_waited "$lanes" "$facts")" ||
    { do_log "WARN prio-1 preemption: the queue was not read, so a lane a priority 1 ask waits on cannot be told: nothing is paused for ask ${ask:0:8}"; return 1; }
  jq -r --argjson f "$facts" "$(spl_lane_preempt_jq)"' .[] | select(.state == "live") | $f[k].waited // empty | "INFO prio-1 preemption: " + .' <<<"$lanes" |
    while IFS= read -r pick; do do_log "$pick"; done
  spl_lane_preempt_take "$ask" "$box" "$lanes" "$facts"
}

# Picks and, with DRY_RUN=0, pauses the first lane that lets itself be paused:
# here, or on its own box. rc 0 named or paused, 2 none, 3 another box works.
spl_lane_preempt_take() {  # ASK BOX LANES FACTS
  local ask="$1" box="$2" lanes="$3" facts="$4" loads pick key id rc tries=0
  loads="$(spl_lane_preempt_loads)"
  while pick="$(spl_lane_preempt_pick "$lanes" "$facts" "$box" "$loads")"; [[ -n "$pick" ]]; do
    key="${pick%% *}" id="${pick%%@*}" rc=0
    if jq -e --arg k "$key" '.[$k].wait == true' >/dev/null <<<"$facts"; then
      do_log "INFO prio-1 preemption: ask ${ask:0:8} waits for the facts of ${key#*@} ($key may be the one to pause): nothing is paused yet"; return 3
    fi
    if [[ "${DRY_RUN:-1}" == 1 ]]; then
      do_log "INFO prio-1 preemption (DRY_RUN): ask ${ask:0:8} would pause $pick"
      printf 'preempt-victim\t%s\n' "$pick"; return 0
    fi
    if [[ "${key#*@}" == "$ASKS_BOX" ]]; then
      spl_lane_preempt_pause "$ask" "$id" "$(jq -c --arg k "$key" "$(spl_lane_preempt_jq)"' first(.[] | select(k == $k))' <<<"$lanes")" || rc=$?
      if (( rc == 0 )); then
        do_log "INFO prio-1 preemption: ask ${ask:0:8} paused $pick"
        printf 'preempt-paused\t%s\n' "$pick"; return 0
      fi
      (( rc != 2 )) || { do_log "INFO prio-1 preemption: $PREEMPT_WHY"; printf 'preempt-paused\tno second lane: %s\n' "$PREEMPT_WHY"; return 0; }
    else
      spl_lane_preempt_far_pause "$ask" "$key" || rc=$?
      (( rc == 1 )) || return "$rc"
    fi
    do_log "WARN prio-1 preemption: $key not paused: $PREEMPT_WHY"
    facts="$(jq -c --arg k "$key" --arg w "pause called off ($PREEMPT_WHY)" '.[$k].protect = $w' <<<"$facts")"
    tries=$((tries + 1)); (( tries < ${PREEMPT_TRIES:-3} )) || break
  done
  do_log "INFO prio-1 preemption: no eligible prio 2..5 victim for ask ${ask:0:8}${box:+ on $box} ($(spl_lane_preempt_why "$lanes" "$facts" "$box"))"
  spl_lane_preempt_none_note "$ask" "$box" "$(spl_lane_preempt_why "$lanes" "$facts" "$box")"
  [[ "${DRY_RUN:-1}" == 1 ]] || return 2
  return 0
}

# SPL-9735, the receiver's rule: REPLY = the live lane ID of this box, for an
# ASK this box itself reads as queued at priority 1; else 1.
spl_lane_preempt_only() {  # LANES ASK ID
  local rows
  REPLY="$(jq -c --arg i "$3" --arg b "$ASKS_BOX" '[.[] | select(.state == "live" and .agent_id == $i and .agent_box == $b)]' <<<"$1")"
  [[ "$REPLY" != "[]" ]] || { do_log "FATAL $3 is no live lane of $ASKS_BOX"; return 1; }
  rows="$(spl_lane_preempt_queue)" && jq -e --arg a "$2" 'any(.[]; .ask_id == $a and .state == "queued" and (if (.class // "") == "ci" then 1 else (.priority // 3) end) == 1)' >/dev/null <<<"$rows" ||
    { do_log "FATAL ${2:0:8} is no queued priority 1 ask in the queue $ASKS_BOX reads"; return 1; }
}

# SPL-9735. spawn-remote.sh, the every-minute receiver of every box: the one
# path to another box's lanes.
spl_lane_preempt_remote() {  # ARGS...
  bash "${PREEMPT_REMOTE:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spawn-remote.sh}" "$@" 8>&- 9>&-
}

# FACTS plus those of the lanes of every other box ("" or BOX), as each sent
# them (asked again after 4 min). wait = asked under 3 min ago, no answer yet;
# never answered: protected. A lane whose pause for ASK was called off stays so.
spl_lane_preempt_far_facts() {  # LANES FACTS ASK BOX
  local d="$SPOOL_ROOT/dispatch/.preempt" f="$2" b ids sent task got age
  mkdir -p "$d"; find "$d" -type f -mmin +10080 -delete 2>/dev/null
  while IFS=$'\t' read -r b ids; do
    sent=0 task="" got=""
    [[ ! -r "$d/facts.$b" ]] || read -r sent task <"$d/facts.$b"
    age=$(( $(date +%s) - sent ))
    [[ -z "$task" ]] || got="$(spl_lane_preempt_remote --preempt-reply --task "$task" 2>/dev/null)"
    if (( age >= 900 )) || [[ -n "$got" && $age -ge 240 ]]; then
      # shellcheck disable=SC2086 # one agent id per word
      task="$(spl_lane_preempt_remote --preempt --box "$b" --wait 0 facts $ids 2>/dev/null)"; task="${task#task }"
      printf '%s %s\n' "$(date +%s)" "$task" >"$d/facts.$b"; age=0
      got="$(spl_lane_preempt_remote --preempt-reply --task "${task:-none-sent}" 2>/dev/null)"
    fi
    got="$(sed -n 's/^facts: //p' <<<"$got" | jq -c --arg b "@$b" 'with_entries(select(.key | endswith($b)))' 2>/dev/null)"
    f="$(jq -c --arg b "$b" --arg ids "$ids" --argjson g "${got:-null}" --argjson w "$( (( age < 180 )) && echo true || echo false)" '
      . as $f | reduce ($ids | split(" ")[] + "@" + $b) as $k ($f; .[$k] = ($g[$k]? //
        if $w and $g == null then {protect: "", idle: true, wait: true} else {protect: "the facts of \($b) were not read"} end))' <<<"$f")"
  done < <(jq -r --arg h "$ASKS_BOX" --arg b "$4" "$(spl_lane_preempt_jq)"' [.[] | select(.state == "live" and (.role_seat | not) and lprio >= 2 and .agent_box != $h and ($b == "" or .agent_box == $b))]
    | group_by(.agent_box)[] | "\(.[0].agent_box)\t\(map(.agent_id) | join(" "))"' <<<"$1")
  while read -r b; do f="$(jq -c --arg k "$b" '.[$k].protect = "its box called the pause off"' <<<"$f")"; done < <(cat "$d/off.${3:0:8}" 2>/dev/null)
  printf '%s\n' "$f"
}

# Asks KEY's box to pause it for ASK. rc as spl_lane_preempt_far_pending.
spl_lane_preempt_far_pause() {  # ASK KEY
  local task
  task="$(spl_lane_preempt_remote --preempt --box "${2#*@}" --wait 0 pause "$1" "${2%@*}" ${PREEMPT_TOPIC:+"$PREEMPT_TOPIC"} 2>/dev/null)" ||
    { PREEMPT_WHY="the request to ${2#*@} did not leave"; return 1; }
  printf '%s %s %s\n' "$(date +%s)" "${task#task }" "$2" >"$SPOOL_ROOT/dispatch/.preempt/pause.${1:0:8}"
  spl_lane_preempt_far_pending "$1"
}

# The pause ASK asked of another box: 0 done (preempt-paused printed), 3 not
# answered yet, 1 none asked, refused, or no answer in 5 min: its lane then
# counts as running and is not asked again. Should it be paused after all, the
# hub's claim stops the second pause.
spl_lane_preempt_far_pending() {  # ASK
  local d="$SPOOL_ROOT/dispatch/.preempt" sent task key got
  read -r sent task key 2>/dev/null <"$d/pause.${1:0:8}" || return 1
  got="$(spl_lane_preempt_remote --preempt-reply --task "$task" 2>/dev/null)"
  if [[ -z "$got" ]] && (( $(date +%s) - sent < 300 )); then
    do_log "INFO prio-1 preemption: ask ${1:0:8} waits for ${key#*@} to pause ${key%@*}"; return 3
  fi
  rm -f "$d/pause.${1:0:8}"
  if grep -qx 'status: ok' <<<"$got"; then
    do_log "INFO prio-1 preemption: ask ${1:0:8}: ${key#*@} paused $key"
    sed -n 's/^paused: /preempt-paused\t/p' <<<"$got" | sed -n 1p; return 0
  fi
  printf '%s\n' "$key" >>"$d/off.${1:0:8}"
  PREEMPT_WHY="$(sed -n 's/^reason: //p' <<<"$got" | sed -n 1p)"; PREEMPT_WHY="${PREEMPT_WHY:-${key#*@} did not answer in 5 min}"
  return 1
}

# One pause per ask on every box: the hub creates the ask's pause row once.
# 0 this pause is the one, 2 the ask has had its pause, 1 the hub did not say.
spl_lane_preempt_claim() {  # ASK ID
  local cid out from
  from="${PREEMPT_FROM:-$(spl_spawn_place_dispatch 2>/dev/null)}"
  cid="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-lane-preempt:" + sys.argv[1]))' "${1:0:8}")" &&
    out="$(spl_asks_hub put --fleet "${LANE_FLEET:-main}" --role preempt --id "$cid" --kind task --from "$from" --topic "lane-preempt-$2" \
      --summary "the one pause for priority 1 ask ${1:0:8}: $2@$ASKS_BOX (spec 150 3.4.1)" 2>/dev/null)" && jq -e '.asks[0]' >/dev/null 2>&1 <<<"$out" ||
    { PREEMPT_WHY="the hub did not take the pause of ask ${1:0:8}: nothing paused"; return 1; }
  jq -e '.created == true' >/dev/null <<<"$out" || { PREEMPT_WHY="ask ${1:0:8} already paused a lane (one pause per ask, on every box)"; return 2; }
  spl_asks_hub "done" --fleet "${LANE_FLEET:-main}" --id "$cid" --by "$from" --reason "paused $2@$ASKS_BOX" >/dev/null 2>&1 || true
}

# B16b. Pauses the lane ID for ASK; ROW its fleet-lanes row. 0 paused; 1 (2:
# the ask has had its pause) called off, the reason in PREEMPT_WHY, nothing of the lane changed but the
# note (and a wip ref, which loses nothing).
spl_lane_preempt_pause() {  # ASK ID ROW
  local ask="$1" id="$2" row="$3" grace="${SPAWN_PREEMPT_GRACE_SEC:-60}" topic="${PREEMPT_TOPIC:-}" end g st
  local life="$SPOOL_ROOT/$2/lifetime" task="lane-preempt-$2" rc=0
  PREEMPT_WHY=""
  [[ "$grace" =~ ^[0-9]+$ ]] || grace=60
  [[ ! -e "$life/paused.json" ]] || { PREEMPT_WHY="already paused ($life/paused.json)"; return 1; }
  local -A w=([id]="$id" [root]="$SPOOL_ROOT")
  spl_lane_wip_checks w && spl_lane_wip_branch w || { PREEMPT_WHY="no worktree or lane branch to save"; return 1; }
  if g="$(spl_lane_wip_no_push_refused "${w[wt]}")"; then PREEMPT_WHY="its work cannot go to a wip ref: $g"; return 1; fi
  spl_lane_preempt_send "$id" "$task" "**PAUSED for priority-1 ask ${ask:0:8}${topic:+ (topic ${topic:0:8})}:** finish your current command, do not start new edits; pausing in ${grace}s (spec 150 3.4.1). Your work goes to refs/heads/wip/${w[branch]}, your worktree and branch stay, and you resume at the front of your priority."
  end=$(( $(date +%s) + grace ))
  while :; do
    g="$(spl_lane_preempt_gate "$id")"
    if [[ -n "$g" ]]; then
      PREEMPT_WHY="$g, started in the grace time"
      spl_lane_preempt_send "$id" "$task" "**Pause called off:** you started a push or gate ($g). Carry on."
      return 1
    fi
    st="$(jq -r '.state // ""' "$SPOOL_ROOT/$id/heartbeat.json" 2>/dev/null || true)"
    [[ "$st" == idle ]] && break
    (( $(date +%s) < end )) || break
    sleep "${PREEMPT_POLL_SEC:-2}"
  done
  if ! (ID="$id" WIP_WORKTREE="${w[wt]}" DRY_RUN=0 do_spl_lane_wip_push); then
    PREEMPT_WHY="the wip push was refused or failed (a secret scan or hygiene hit, or the remote): nothing paused"
    spl_lane_preempt_send "$id" "$task" "**Pause called off:** your work could not be saved to a wip ref, so you keep running. Carry on."
    spl_lane_preempt_holder note "**SPAWN QUEUE: priority 1 ask ${ask:0:8} could not pause $id** (spec 150 3.4.1, row B16b): $PREEMPT_WHY. The next victim is tried."
    return 1
  fi
  g="$(spl_lane_preempt_gate "$id")"
  if [[ -n "$g" ]]; then
    PREEMPT_WHY="$g, started during the wip push: nothing paused (the wip ref loses nothing)"
    spl_lane_preempt_send "$id" "$task" "**Pause called off:** you started a push or gate ($g). Carry on."
    return 1
  fi
  spl_lane_preempt_claim "$ask" "$id" || rc=$?
  (( rc == 0 )) || { spl_lane_preempt_send "$id" "$task" "**Pause called off:** $PREEMPT_WHY. Carry on."; return "$rc"; }
  spl_lane_preempt_paused_json "$ask" "$id" "$row" "${w[wt]}" "${w[branch]}" || { PREEMPT_WHY="paused.json could not be written: nothing paused"; return 1; }
  spl_lane_preempt_close "$id" || do_log "WARN prio-1 preemption: the window of $id did not close; paused.json stays, the slot frees when it exits"
  spl_lane_preempt_resume_ask "$ask" "$id" "$row" ||
    spl_lane_preempt_holder note "**SPAWN QUEUE: the resume ask of paused lane $id was NOT queued** (spec 150 3.4.1, row B16c): $PREEMPT_WHY. Its work is on refs/heads/wip/${w[branch]} and $SPOOL_ROOT/$id/lifetime/paused.json stays: queue a lane on its brief, or restore it by hand (\`cd csi-spl-orc && RESUME_LANE=$id DRY_RUN=0 ./run -a do_spl_lane_resume\`)."
  spl_lane_preempt_told "$ask" "$id" "$row" "${w[branch]}"
  return 0
}

# B16b. Writes <spool root>/<id>/lifetime/paused.json (spec 150 3.4.1 step 3.4).
spl_lane_preempt_paused_json() {  # ASK ID ROW WORKTREE BRANCH
  local life="$SPOOL_ROOT/$2/lifetime" sess
  mkdir -p "$life" || return 1
  sess="$(jq -r '.session // ""' "$SPOOL_ROOT/$2/heartbeat.json" 2>/dev/null || true)"
  jq -n --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg by "${AGENT_ID:-orchestrator}" --arg ask "$1" --arg topic "${PREEMPT_TOPIC:-}" \
    --argjson row "${3:-{\}}" --arg wt "$4" --arg br "$5" --arg sess "$sess" --arg box "$(spl_lane_preempt_here)" "$(spl_lane_preempt_jq)"'
    {paused_at: $at, paused_by: $by, preempted_by_ask: $ask, preempted_by_topic: $topic,
     original_priority: ($row | lprio), original_issue: ($row.origin_issue.key // $row.issues[0].key // ""),
     topic: ($row.topic_id // ""), worktree: $wt, branch: $br, wip_ref: "refs/heads/wip/\($br)",
     session_id: $sess, vendor: ($row.vendor // ""), box: $box, resume_ask_id: null}' >"$life/paused.json.$$" &&
    mv -f "$life/paused.json.$$" "$life/paused.json"
}

# B16b. Closes the lane's tmux window by its id (never a guessed window).
spl_lane_preempt_close() {  # ID
  local s="${PREEMPT_CLOSE:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/tmux-close-window.sh}"
  bash "$s" --agent "$1" >/dev/null 2>&1 8>&- 9>&-
}

# B16b. A spool message from the placer's seat to the lane ID on TASK.
spl_lane_preempt_send() {  # ID TASK BODY
  spl_spawn_q_send "${AGENT_ID:-orchestrator}" "$1" note "$2" "$3" || do_log "WARN prio-1 preemption: the note to $1 was not sent"
}

# B16b. KIND to the dispatch lease holder on spawn-queue: a note, never a
# blocker, which the hub files as an issue when nobody answers (SPL-10365).
spl_lane_preempt_holder() {  # KIND TEXT
  local to; to="$(spl_spawn_place_dispatch 2>/dev/null)"
  [[ -n "$to" ]] || { do_log "WARN prio-1 preemption: no dispatch holder to tell"; return 0; }
  spl_spawn_q_send "${AGENT_ID:-orchestrator}" "$to" "$1" spawn-queue "$2" || true
}

# B16b. Who is told of a pause: the holder, the lane's issue, the event log.
spl_lane_preempt_told() {  # ASK ID ROW BRANCH
  local issue p box text resume
  issue="$(jq -r '.origin_issue.key // .issues[0].key // ""' <<<"${3:-{\}}")"
  p="$(jq -r "$(spl_lane_preempt_jq)"' lprio' <<<"${3:-{\}}")"
  box="$(spl_lane_preempt_here)"
  resume="${PREEMPT_RESUME_ASK:+${PREEMPT_RESUME_ASK:0:8} (Resume-Lane: $2, at the front of priority $p; row B16c)}${PREEMPT_RESUME_ASK:-NOT queued (see the blocker)}"
  [[ -z "${PREEMPT_RESUME_PARKED:-}" ]] || resume="$PREEMPT_RESUME_ASK (Resume-Lane: $2; row B16c) is PARKED, not queued: $PREEMPT_RESUME_PARKED. $2 comes back only after that discussion is unarchived (the hub then queues the ask by itself), or by hand: \`cd csi-spl-orc && RESUME_LANE=$2 DRY_RUN=0 ./run -a do_spl_lane_resume\`"
  text="**Paused $2@$box (priority $p${issue:+, $issue}) for priority 1 ask ${1:0:8}${PREEMPT_TOPIC:+ (topic ${PREEMPT_TOPIC:0:8})}** (spec 150 3.4.1, row B16b): WIP on refs/heads/wip/$4, worktree and branch kept, $SPOOL_ROOT/$2/lifetime/paused.json. Resume ask: $resume."
  spl_lane_preempt_holder note "$text"
  if [[ -n "$issue" ]] && declare -F spl_lane_preempt_issue >/dev/null; then spl_lane_preempt_issue "$issue" "$text"; fi
  mkdir -p "$SPOOL_ROOT/dispatch" &&
    jq -n -c --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg ask "$1" --arg id "$2" --arg box "$box" --argjson p "$p" --arg issue "$issue" --arg br "$4" \
      --arg r "${PREEMPT_RESUME_ASK:-}" \
      '{kind: "queue.lane_preempted", ts: $ts, ask: $ask, lane: "\($id)@\($box)", priority: $p, issue: $issue, wip_ref: "refs/heads/wip/\($br)", resume_ask: $r}' \
      >>"$SPOOL_ROOT/dispatch/queue-events.jsonl"
}

# B16b. One comment on the paused lane's issue (do_spl_issue_comment on the
# fleet lease's desk, spl_lane_issue_desk as do_spl_lane_instr_line does),
# never a post in a topic; in a subshell, so its ENV / TENANT_ID stay there.
spl_lane_preempt_issue() {  # ISSUE TEXT
  declare -F do_spl_issue_comment spl_lane_issue_desk >/dev/null || return 0
  (spl_lane_issue_desk "$SPOOL_ROOT" 0 >/dev/null 2>&1 && ISSUE_REF="$1" ISSUE_BODY="$2" DRY_RUN=0 do_spl_issue_comment >/dev/null 2>&1) ||
    do_log "WARN prio-1 preemption: the comment on $1 was not posted"
}

# B16c. The resume ask of the paused lane ID (spec 150 3.4.1 step 4, Q7 = A):
# its brief (spl_lane_preempt_resume_brief), the ask (do_spl_ask_put) and its
# queue row (do_spl_spawn_enqueue, SPAWN_PLACE=<vendor>:<slug>) on the lane's
# discussion and class, at the lane's priority and the front of that tier
# (spl_lane_preempt_resume_front); its id goes to paused.json and
# PREEMPT_RESUME_ASK. 0 queued; 1 not, the reason in PREEMPT_WHY. A row the hub
# parked (SPL-9351) is 0 too, the hub's reason in PREEMPT_RESUME_PARKED: its id
# stays in paused.json, the unarchive queues it; it has no place to move yet.
spl_lane_preempt_resume_ask() {  # ASK ID ROW
  local id="$2" row="${3:-{\}}" life="$SPOOL_ROOT/$2/lifetime" p topic vendor class slug brief rask from out at
  PREEMPT_RESUME_ASK="" PREEMPT_RESUME_PARKED=""
  p="$(jq -r "$(spl_lane_preempt_jq)"' lprio' <<<"$row")"
  topic="$(jq -r '.topic_id // ""' <<<"$row")"
  [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || topic=""
  vendor="$(jq -r '.vendor // ""' "$life/paused.json" 2>/dev/null)"
  [[ "$vendor" =~ ^[a-z]{2,16}$ ]] || vendor="$(spl_lane_preempt_vendor "$id")"
  [[ -n "$vendor" ]] || { PREEMPT_WHY="no vendor for $id (fleet-lanes row, or its id letter)"; return 1; }
  from="${PREEMPT_FROM:-$(spl_spawn_place_dispatch 2>/dev/null)}"
  [[ -n "$from" ]] || { PREEMPT_WHY="no sender for the resume ask (PREEMPT_FROM, or the dispatch lease holder)"; return 1; }
  at="$(jq -r '.paused_at // ""' "$life/paused.json" 2>/dev/null)"
  slug="resume-lane-$id-$(date -u +%Y%m%d%H%M%S)"
  brief="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}/$slug.md"
  class="$(spl_lane_preempt_class "$id")"
  { mkdir -p "${brief%/*}" && spl_lane_preempt_resume_brief "$1" "$id" "$class" >"$brief"; } ||
    { PREEMPT_WHY="the resume brief $brief was not written"; return 1; }
  rask="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-lane-resume:" + sys.argv[1]))' "$id/$at")" ||
    { PREEMPT_WHY="no ask id minted"; return 1; }
  out="$(spl_lane_preempt_run ASK_ID="$rask" ASK_KIND=task ASK_FROM="$from" ASK_TOPIC="${topic:-lane-preempt-$id}" ${topic:+ASK_DISCUSSION="$topic"} \
    ASK_SUMMARY="resume of paused lane $id (priority $p, paused for priority 1 ask ${1:0:8}; spec 150 3.4.1)" -- do_spl_ask_put)" ||
    { PREEMPT_WHY="do_spl_ask_put refused: $(grep -m1 FATAL <<<"$out" | cut -c1-200)"; return 1; }
  out="$(spl_lane_preempt_run ASK_ID="$rask" SPAWN_CLASS="$class" SPAWN_PLACE="$vendor:$slug" ASK_BY="$from" ${topic:+ASK_DISCUSSION="$topic"} \
    -- do_spl_spawn_enqueue)" ||
    { PREEMPT_WHY="do_spl_spawn_enqueue refused: $(grep -m1 FATAL <<<"$out" | cut -c1-200)"; return 1; }
  PREEMPT_RESUME_ASK="$rask" PREEMPT_RESUME_PARKED="$(spl_lane_preempt_parked "$out" "$rask")"
  jq --arg r "$rask" --arg s "$vendor:$slug" '.resume_ask_id = $r | .resume_place = $s' "$life/paused.json" >"$life/paused.json.$$" &&
    mv -f "$life/paused.json.$$" "$life/paused.json"
  if [[ -n "$PREEMPT_RESUME_PARKED" ]]; then
    do_log "WARN prio-1 preemption: resume ask ${rask:0:8} of $id ($vendor:$slug) is PARKED, not queued: $PREEMPT_RESUME_PARKED"
    return 0
  fi
  spl_lane_preempt_resume_front "$rask" "$p"
  do_log "INFO prio-1 preemption: resume ask ${rask:0:8} queued for $id ($vendor:$slug, $class, priority $p)"
  return 0
}

# B16c. Why the hub parked the row RASK, from the PARKED line of the enqueue's
# output OUT (spl_spawn_q_enqueue_said, compact or full log mode: the enqueue
# ran in its own ./run, its variables are gone); nothing for a queued row.
spl_lane_preempt_parked() {  # OUT RASK
  local why
  why="$(sed -nE "s/^ ?\\[?PARKED\\]? (.* )?ask ${2:0:8} \\([^)]*\\), not in the queue: (.*)/\\2/p" <<<"$1" | sed -n 1p)"
  printf '%s' "${why%, placement *}"
}

# B16c. The resume brief of the lane ID paused for ASK: the Resume-Lane: line
# spawn-window.sh reads, then how a fresh lane takes the work over when the
# lane cannot be restored in its worktree (handover Mode B, from its wip ref),
# then the paused lane's own brief without its Issue:, Ask-Topic:, Agent-Id:,
# After:, Class: and Resume-Lane: lines.
spl_lane_preempt_resume_brief() {  # ASK ID CLASS
  local pj="$SPOOL_ROOT/$2/lifetime/paused.json" key topic wip wt br src
  key="$(jq -r '.original_issue // ""' "$pj")"; topic="$(jq -r '.topic // ""' "$pj")"
  wip="$(jq -r '.wip_ref // ""' "$pj")"; wt="$(jq -r '.worktree // ""' "$pj")"; br="$(jq -r '.branch // ""' "$pj")"
  printf '# Lane brief: resume lane %s (paused for priority 1 ask %s)\n\n' "$2" "${1:0:8}"
  printf 'Resume-Lane: %s\n' "$2"
  [[ -z "$key" ]] || printf 'Issue: %s\n' "$key"
  [[ -z "$topic" ]] || printf 'Ask-Topic: %s\n' "$topic"
  printf 'Class: %s\nWIP: %s\n\n' "$3" "$wip"
  printf '## Resume (spec 150 3.4.1 step 4, row B16c)\n\n'
  printf 'The placer restores %s in its worktree %s, branch %s (do_spl_lane_resume). This brief starts a fresh lane only when that cannot be done (handover Mode B):\n\n' "$2" "$wt" "$br"
  # shellcheck disable=SC2016 # the backticks are markdown
  printf '1. `git fetch origin %s` and take its work onto your branch: %s'"'"'s unfinished work at the pause.\n' "$wip" "$2"
  [[ -z "$key" ]] || printf '2. Read the Restart card of %s: done, doing, next.\n' "$key"
  printf '3. The paused lane'"'"'s brief follows; its scope is yours.\n\n---\n\n'
  src="$SPOOL_ROOT/$2/brief.md"; [[ -r "$src" ]] || src="$SPOOL_ROOT/$2/lifetime/brief.md"
  [[ -r "$src" ]] && grep -vE '^[*]*(Issue|Ask-Topic|Agent-Id|After|After-Delay|Class|Resume-Lane)[*]*:' "$src"
  return 0
}

# B16c. The resume ask RASK at priority P (the paused lane's), then at the
# FRONT of tier P: directly above the first other queued row of priority P
# (owner msg 9b05df65, the standing authorisation of spec 150 3.4.1 step 4),
# through the operator door (PUT /v1/operator/fleet-asks/<id>/{priority,
# position}). No other row of priority P: no move (a move under a P+1 row
# would take its priority). A failed read or move logs one WARN: the ask stays
# queued where the enqueue put it.
spl_lane_preempt_resume_front() {  # RASK P
  local rows mv path="/v1/operator/fleet-asks/$1" q="?fleet=${LANE_FLEET:-main}"
  rows="$(spl_lane_preempt_queue)" || { do_log "WARN prio-1 preemption: the queue was not read: resume ask ${1:0:8} stays where it was queued"; return 0; }
  if [[ "$(jq -r --arg a "$1" 'first(.[] | select(.ask_id == $a) | .priority // 3) // ""' <<<"$rows")" != "$2" ]]; then
    spl_lane_preempt_op PUT "$path/priority$q" "{\"priority\":$2}" || { do_log "WARN prio-1 preemption: resume ask ${1:0:8} keeps its priority: $PREEMPT_OP_WHY"; return 0; }
    rows="$(spl_lane_preempt_queue)" || return 0
  fi
  mv="$(jq -c --arg a "$1" --argjson p "$2" 'def eprio: if (.class // "") == "ci" then 1 else (.priority // 3) end;
    [.[] | select(.state == "queued")] | sort_by(.position) as $q
    | ($q | map(.ask_id != $a and eprio == $p) | index(true)) as $i
    | if $i == null then empty
      elif $i > 0 and $q[$i - 1].ask_id == $a then empty
      else {before: (if $i == 0 then null else $q[$i - 1].ask_id end), after: $q[$i].ask_id} end' <<<"$rows")"
  if [[ -z "$mv" ]]; then
    do_log "INFO prio-1 preemption: resume ask ${1:0:8} is already first of priority $2"; return 0
  fi
  spl_lane_preempt_op PUT "$path/position$q" "$mv" ||
    { do_log "WARN prio-1 preemption: resume ask ${1:0:8} was not moved to the front of priority $2: $PREEMPT_OP_WHY"; return 0; }
  do_log "INFO prio-1 preemption: resume ask ${1:0:8} moved to the front of priority $2 ($mv; standing owner msg 9b05df65-2777-4d4e-843a-0dc6af103a36, spec 150 3.4.1)"
}

# B16c. One operator call; 0 on a 2xx, else 1 with PREEMPT_OP_WHY.
spl_lane_preempt_op() {  # METHOD PATH BODY
  PREEMPT_OP_WHY=""
  # the lanes read pinned the account in its own subshell (SPL-9735)
  [[ -n "${GCP_ACCOUNT:-}" || -z "${SPL_CNF:-}" ]] || do_gcp_pin_account "$SPL_CNF" >&2 || { PREEMPT_OP_WHY="no account for $1 $2"; return 1; }
  spl_hub_operator_call "$1" "$2" "$3" || { PREEMPT_OP_WHY="the hub did not answer $1 $2"; return 1; }
  [[ "${SPL_HUB_OP_STATUS:-}" =~ ^2 ]] || { PREEMPT_OP_WHY="$1 $2 answered HTTP ${SPL_HUB_OP_STATUS:-?}: $(cut -c1-160 <<<"${SPL_HUB_OP_BODY:-}")"; return 1; }
}

# B16c. The queue rows (spl_spawn_q_rows, the placer's read), else 1; by their
# own priority and hub position (no age step, SPL-9908): a move names neighbours.
spl_lane_preempt_queue() {
  declare -F spl_spawn_q_rows >/dev/null || return 1
  [[ -n "${LANE_FLEET:-}" ]] || ! declare -F spl_spawn_q_init >/dev/null || spl_spawn_q_init >&2 || return 1
  SPAWN_QUEUE_AGE_STEP_H=0 spl_spawn_q_rows
}

# B16c. One ./run action, its output and rc (PREEMPT_RUN replaces ./run in tests).
spl_lane_preempt_run() {  # VAR=VALUE... -- ACTION
  local -a vars=()
  while [[ $# -gt 0 && "$1" != -- ]]; do vars+=("$1"); shift; done
  shift
  env "${vars[@]}" SPOOL_ROOT="$SPOOL_ROOT" timeout 300 "${PREEMPT_RUN:-$PROJ_PATH/run}" -a "$1" </dev/null 2>&1 6>&- 7>&- 8>&- 9>&-
}

# B16c. The vendor of an agent id by its letter (spec 061), nothing when unknown.
spl_lane_preempt_vendor() {  # ID
  case "${1%%-*}" in
    c) echo claude ;; g) echo grok ;; a) echo agy ;; m) echo mistral ;; q) echo qwen ;; o) echo codex ;;
  esac
}

# B16c. The work class of the lane ID: the lifetime/class note of its launch
# (a ci row, SPL-9736), else its brief's Class: line, else feature.
spl_lane_preempt_class() {  # ID
  local f="$SPOOL_ROOT/$1/brief.md" c
  [[ -r "$f" ]] || f="$SPOOL_ROOT/$1/lifetime/brief.md"
  c="$(head -c 16 "$SPOOL_ROOT/$1/lifetime/class" 2>/dev/null | tr -cd 'a-z')"
  [[ "$c" =~ ^(ci|refactor|bug|feature)$ ]] || c="$(sed -nE 's/^[*]*Class[*]*: *[*]*([a-z]+).*/\1/p' "$f" 2>/dev/null | sed -n 1p)"
  [[ "$c" =~ ^(ci|refactor|bug|feature)$ ]] || c=feature
  printf '%s' "$c"
}

# The fleet-lanes view: PREEMPT_LANES_FILE, else the env's hub.
spl_lane_preempt_lanes() {
  if [[ -n "${PREEMPT_LANES_FILE:-}" ]]; then jq -c '.lanes // []' "$PREEMPT_LANES_FILE"; return; fi
  do_require_bin jq yq curl gcloud || return 1
  spl_require_cloud_env || return 1
  do_spl_cloud_cnf || return 1
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  spl_hub_operator_call GET /v1/operator/fleet-lanes || return 1
  [[ "$SPL_HUB_OP_STATUS" == 200 ]] || { do_log "FATAL GET /v1/operator/fleet-lanes answered HTTP $SPL_HUB_OP_STATUS"; return 1; }
  jq -c '.lanes // []' <<<"$SPL_HUB_OP_BODY"
}

# This box's name, as the fleet-lanes rows carry it.
spl_lane_preempt_here() { printf '%s' "${ASKS_BOX:-${SPOOL_DESK_BOX:-${SPOOL_BOX_TAG:-}}}"; }

# "<box>=<load> ..." as a JSON object; default this box's load5.
spl_lane_preempt_loads() {
  local l="${PREEMPT_LOADS:-}"
  [[ -n "$l" ]] || l="$(spl_lane_preempt_here)=$(cut -d' ' -f2 /proc/loadavg 2>/dev/null || echo 0)"
  tr ' ' '\n' <<<"$l" | jq -R -s -c 'split("\n") | map(select(test("^[^=]+=[0-9.]+$")) | split("=") | {key: .[0], value: (.[1] | tonumber)}) | from_entries'
}

# The facts of each live lane of this box, a JSON object keyed <id>@<box> (an
# id can be on two boxes): {protect: "<why>" | "", idle: bool, was: the
# Priority: of its brief or null, slug: its slug, ci: its class is ci
# (SPL-9736)}.
spl_lane_preempt_facts() {  # LANES
  local id why st here was
  here="$(spl_lane_preempt_here)"
  while IFS= read -r id; do
    why="$(spl_rotate_human_hold "$id" 2>/dev/null || true)"
    [[ -n "$why" ]] || why="$(spl_lane_preempt_gate "$id")"
    [[ -n "$why" ]] || why="$(spl_lane_preempt_immune "$id")"
    grep -lsqE '"body": ?"ACCEPTED' "$SPOOL_ROOT/$id"/inbox/*.json "$SPOOL_ROOT/$id"/archive/*.json 2>/dev/null && why="${why:-ACCEPTED}"
    st="$(jq -r '.state // ""' "$SPOOL_ROOT/$id/heartbeat.json" 2>/dev/null || true)"
    was="$(cat "$SPOOL_ROOT/$id/brief.md" "$SPOOL_ROOT/$id/lifetime/brief.md" 2>/dev/null | sed -nE 's/^[*]*Priority[*]*: *([1-5])([^0-9].*)?$/\1/p' | sed -n 1p)"
    jq -n -c --arg i "$id@$here" --arg w "$why" --arg s "$st" --argjson p "${was:-null}" --arg g "$(spl_lane_preempt_slug "$id")" \
      --argjson ci "$([[ "$(spl_lane_preempt_class "$id")" == ci ]] && echo true || echo false)" \
      '{($i): {protect: $w, idle: ($s == "idle"), was: $p, slug: $g, ci: $ci}}'
  done < <(jq -r --arg b "$here" '.[] | select(.state == "live" and .agent_box == $b) | .agent_id' <<<"$1") | jq -s -c 'add // {}'
}

# FACTS with each unprotected lane below priority 1 that a priority 1 row waits
# on protected (SPL-9674; owner HUM-10, t1 6d00fb7f, msg 5eeda7af): one of its
# issues, or its slug, is an After: target of such a row or of its chain, or it
# is a review, takeover, rewrite or LAND lane of a target slug's issue
# (spl_spawn_q_p1_links). waited = the log line. 1 = the queue was not read.
spl_lane_preempt_waited() {  # LANES FACTS
  local rows links
  rows="$(spl_lane_preempt_queue)" || return 1
  declare -F spl_spawn_q_p1_links >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-queue.func.sh"
  links="$(spl_spawn_q_p1_links "$rows" lanes | jq -R -s -c '[split("\n")[] | split("\t") | select(length == 3)]')"
  [[ "$links" != "[]" ]] || { printf '%s\n' "$2"; return 0; }
  spl_spawn_q_place_load
  jq -c --argjson f "$2" --argjson l "$links" "$(spl_lane_preempt_jq) $(spl_spawn_place_review_row_jq)"'
    reduce (.[] | select(.state == "live" and lprio >= 2)) as $n ($f;
      ($n | k) as $i | ($f[$i].slug // "") as $s
      | ([$n.origin_issue.key, ($n.issues // [])[].key] | map(select(. != null and . != ""))) as $k
      | (($n | review) or (($n.scope // "") | test("^LAND ")) or ({placement: $s} | revrow or rewriterow)) as $r
      | (first($l[] | select((.[0] == "key" and (.[1] as $t | $k | index($t) != null)) or (.[0] == "slug" and .[1] == $s and $s != "")
          or (.[0] == "rev" and $r and (.[1] as $t | $k | index($t) != null)))) // null) as $m
      | if $m == null or .[$i] == null or (.[$i].protect // "") != "" then . else
          .[$i].protect = "priority 1 ask \($m[2][0:8]) waits on it"
          | .[$i].waited = "\($i) (priority \($n | lprio)) is protected, it counts as 1: priority 1 ask \($m[2][0:8]) waits on \($m[1])" end)' <<<"$1"
}

# The slug of lane ID of this box, the hand pin left out: its worktree
# (registry.tsv) is on branch <id>-<slug>; a rotated lane (<id>-rotate[-N]) has
# the slug it was placed on (.place.slugs). The hub's lane view has no branch,
# and its scope is free text.
spl_lane_preempt_slug() {  # ID
  local id="$1" wt s
  wt="$(awk -F'\t' -v i="$id" '$1 == i { w = $4 } END { print w }' "$SPOOL_ROOT/registry.tsv" 2>/dev/null)"
  s="$([[ -d "$wt" ]] && git -c safe.directory='*' -C "$wt" symbolic-ref -q --short HEAD 2>/dev/null)"
  s="${s#"$id"-}"
  [[ ! "$s" =~ ^rotate(-[0-9]+)?$ ]] || s="$(awk -F'\t' -v i="$id" -v b="$(spl_lane_preempt_here)" '$2 == i || $2 == i "@" b { s = $1 } END { print s }' "$(spool_asks_dir 2>/dev/null)/.place.slugs" 2>/dev/null)"
  declare -F spl_spawn_q_place_load >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-queue.func.sh"
  spl_spawn_q_place_load; spl_spawn_place_pin_r "$s"
  printf '%s' "$PIN_SLUG"
}

# "resumed N min ago" while the lane's <spool root>/<id>/lifetime/resumed
# (the resume, row B16c, touches it) is younger than SPAWN_PREEMPT_COOLDOWN_MIN
# (5): a resumed lane is immune that long (spec 150 3.4.1 Trigger), nothing
# otherwise.
spl_lane_preempt_immune() {  # ID
  local f="$SPOOL_ROOT/$1/lifetime/resumed" m age
  m="$(stat -c %Y "$f" 2>/dev/null)" || return 0
  age=$(( $(date +%s) - m ))
  (( age < ${SPAWN_PREEMPT_COOLDOWN_MIN:-5} * 60 )) && printf 'resumed %s min ago (immune for %s min)' "$(( age / 60 ))" "${SPAWN_PREEMPT_COOLDOWN_MIN:-5}"
  return 0
}

# "mid-push or gate: <cmd>" when a descendant of the lane's CLI runs a gate
# (ROTATE_LANE_GATE_RE, else spl_gate_re plus the land push, terraform and
# do_provision), nothing otherwise. The gate pattern lives only in
# spl-gate-re.func.sh (wd-gate-hold.tst.sh case 4).
spl_lane_preempt_gate() {  # ID
  declare -F spl_gate_re >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-gate-re.func.sh"
  local p m re="${ROTATE_LANE_GATE_RE:-$(spl_gate_re)|do_spl_push_master|terraform (apply|plan)|do_provision}"
  declare -F spl_lane_rotate_child_match >/dev/null || return 0
  for p in $(spl_rotate_pids "$1" 2>/dev/null); do
    m="$(spl_lane_rotate_child_match "$p" "$re" 2>/dev/null)"
    [[ -z "$m" ]] || { printf 'mid-push or gate: %s' "$(cut -d' ' -f2- <<<"$m" | cut -c1-60)"; return 0; }
  done
}

# SPL-9736: a running ci lane (a repair of a red master, placed first as a 1)
# counts as priority 1 (lprio), so no priority 1 ask pauses it, on any box.
# The hub's fleet-lanes row has no class (its priority there is its issue's,
# its topic's or 3). The class is read on the lane's own box, in its facts
# (spl_lane_preempt_facts: ci = true from spl_lane_preempt_class, i.e. the
# lifetime/class the placer wrote at the launch of a ci row, else the brief's
# Class: line), so a lane of another box is a ci lane by the facts that box
# sent (spawn-remote.sh --preempt facts). Facts not read: the lane is
# protected anyway ("the facts of <box> were not read"), never paused; and
# the box that pauses its own lane reads its facts again first. Prints LANES
# with .class = "ci" on each lane whose FACTS say ci.
spl_lane_preempt_ci() {  # LANES FACTS
  jq -c --argjson f "$2" "$(spl_lane_preempt_jq)"' [.[] | if ($f[k].ci // false) == true then .class = "ci" else . end]' <<<"$1"
}

# The jq of the effective priority of a lane (none: 3; a ci lane: 1, SPL-9736)
# and its review flag (a -reviewer slug, or an R7 row naming the issue it reviews).
spl_lane_preempt_jq() {
  printf '%s' 'def k: "\(.agent_id)@\(.agent_box)"; def lprio: if (.class // "") == "ci" then 1 else (.priority // 3) | if . < 1 or . > 5 then 3 else . end end;
  def review: (.agent_id | test("-reviewer$")) or ((.scope // "") | test("-reviewer$")) or any((.issues // [])[]; .review == true);'
}

# The victim: "<agent_id>@<box> (priority P[ lowered from Q], review|worker, idle|busy, age Ns)",
# nothing when none is eligible. LANES the fleet-lanes rows, FACTS
# spl_lane_preempt_facts, BOX the hold's box ("" = any), LOADS {box: load}.
spl_lane_preempt_pick() {  # LANES FACTS BOX LOADS
  local loads="${4:-}"
  [[ -n "$loads" ]] || loads='{}'
  jq -r --argjson f "$2" --arg b "$3" --argjson l "$loads" "$(spl_lane_preempt_jq)"'
    [.[] | select(.state == "live" and (.role_seat | not) and lprio >= 2)
     | select($b == "" or .agent_box == $b)
     | $f[k] as $x | select($x != null and ($x.protect // "") == "")
     | . + {_r: (if review then 1 else 0 end), _p: lprio, _l: ($l[.agent_box] // 0), _i: (if $x.idle then 0 else 1 end), _w: (if ($x.was // 5) < lprio then $x.was else null end)}]
    | sort_by(-._p, ._w == null, ._r, (if $b == "" then -._l else 0 end), ._i, (.age_s // 0)) | .[0] // empty
    | "\(.agent_id)@\(.agent_box) (priority \(._p)\(if ._w then " lowered from \(._w)" else "" end), \(if ._r == 1 then "review seat" else "worker" end), \(if ._i == 0 then "idle" else "busy" end), age \(.age_s // 0)s)"' <<<"$1"
}

# Why nothing is eligible, for the INFO line and the note: the count of live
# lanes per reason.
spl_lane_preempt_why() {  # LANES FACTS BOX
  jq -r --argjson f "$2" --arg b "$3" "$(spl_lane_preempt_jq)"'
    [.[] | select(.state == "live") | select($b == "" or .agent_box == $b)
     | if .role_seat then "role seat" elif lprio < 2 then "priority \(lprio)"
       else $f[k].protect // "facts not read" end]
    | group_by(.) | map("\(length) \(.[0])") | if length == 0 then "no live lane" else join(", ") end' <<<"$1"
}

# ONE note per ask to the dispatch lease holder (<spool root>/dispatch/
# .preempt.none holds the asks already told).
spl_lane_preempt_none_note() {  # ASK BOX WHY
  local f="$SPOOL_ROOT/dispatch/.preempt.none" to
  grep -qxF "$1" "$f" 2>/dev/null && return 0
  to="$(spl_spawn_place_dispatch 2>/dev/null)"
  [[ -n "$to" ]] || { do_log "WARN prio-1 preemption: no dispatch holder to tell about ask ${1:0:8}"; return 0; }
  spl_spawn_q_send "${AGENT_ID:-orchestrator}" "$to" note spawn-queue "**SPAWN QUEUE: priority 1 ask ${1:0:8} waits on a capacity hold${2:+ on $2} and no running lane can make room** (spec 150 3.4.1, row B16a): no eligible priority 2..5 lane ($3). Free a slot, or lift the hold. The queue: \`./run -a do_spl_spawn_queue\`." || return 0
  printf '%s\n' "$1" >>"$f"
}
