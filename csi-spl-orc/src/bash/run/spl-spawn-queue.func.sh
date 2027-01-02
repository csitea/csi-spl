#!/bin/bash
#------------------------------------------------------------------------------
# @description The spawn queue, priority first (owner HUM-10, t1 c9beaa77 msg
# @description ca668844: "you are in line ... some kind scheduling structure in
# @description the db, where once resources are free they will be just taken").
# @description A spawn request is an ask to the orchestrator; the orchestrator
# @description puts it in line with do_spl_spawn_enqueue (rdb 0180: state
# @description queued, enqueued_at, an optional placement "<vendor>:<slug>"),
# @description the placer (do_spl_spawn_place, every minute on the orch box)
# @description takes position 1 when the box has room, and do_spl_spawn_placed
# @description closes it with the agent id. The asks tick raises and escalates
# @description only open and acked asks, so a queued one is never re-raised,
# @description never told to the owner and never dead-lettered, whatever its age.
# @description One row per waiting request: POS (1 = placed next; "placing" =
# @description the placer took it), PRIO (the priority 1..5 of the discussion
# @description it works for, 3 without one; spec 150 B9, "-" from a hub that
# @description sends none; "<p> blocks: <n>" on a land, rebase, takeover or review-seat row
# @description that n queued After: rows wait on, p their best priority it
# @description inherits, from the hub never 1, SPL-8996; a job a priority 1 row
# @description waits on counts as 1 here, SPL-9674, below), its CLASS (rdb 0195, SPL-1817; "+urgent" /
# @description "+bypass" when flagged, "+blocker" when its brief says
# @description `Blocker: <why>`, SPL-7709), the ask, the sender, its age, how long
# @description it has been in line, the placement and the summary; then one
# @description line with the live share per class against the bands
# @description (do_spl_spawn_share; the rule: fleet-rules-index.md). A queued
# @description ask the launcher held gets one WAIT line with its reason
# @description (do_spl_spawn_place's .place.wait, e.g. "waiting: claude weekly
# @description >= 90% on box-a, box-b", SPL-2035), the time it was read
# @description ("as of HH:MMZ") and its age; past SPAWN_QUEUE_WAIT_STALE_MIN
# @description it reads STALE, not a live reading (SPL-7096). A queued ask whose topic is
# @description archived gets one WARN line (SPL-5671, the placer's read,
# @description one `spool lane --archived --topics` call for every queued
# @description row's topic, SPL-7100; spl_spawn_topic_archived per topic from
# @description an older hub or binary): the placer would decline it at the
# @description head, so re-raise it on a live task now; reads that fail mark
# @description nothing and say so in one WARN line.
# @description A queued row whose topic is paused (spec 179 5.2 row 5, row
# @description B4) gets one WAIT line naming the pause: the placer's own
# @description (.place.wait), else the queue view's read of the topics
# @description (spl_spawn_q_paused, one `--paused --topics` call for all rows,
# @description SPL-7100; per topic from an older peer); the row stays queued at its
# @description place and is placed in its turn after the resume.
# @description A queued row whose brief waits on a prerequisite (spec 157 4.2,
# @description SPAWN_AFTER) gets one HELD line naming it and why, or one RELEASED
# @description line once it has landed (spl_spawn_q_afters, SPL-6701).
# @description Its first line says what is left of the priority-1 discussions
# @description (SPL-9515); it holds no row (SPL-9581: the owner withdrew that
# @description rule). A review seat, takeover, rewrite or LAND row of such an
# @description issue counts as priority 1: PRIO reads "1 (row: 3)".
# @description A ci row counts as 1 in every rule (spl_spawn_place_prio_jq), so
# @description its PRIO reads 1 too, "1 (row: 3)" when its own differs, "1
# @description (row: -)" when it has none (SPL-9094); the json keeps the own.
# @description A row a priority 1 row waits on (After:, directly or through a
# @description chain) counts as priority 1 while it waits (SPL-9674): PRIO reads
# @description "1 (row: 5)" and one COUNTS line says "<ask8> counts as 1: ask
# @description <ask8> waits on it". Its stored priority is never written.
# @description A row that waited 48 h in the queue counts one priority step
# @description higher, one more per further 48 h, never above 2 (SPL-9908,
# @description spl_spawn_q_age): PRIO reads "4>3", its own number first, and
# @description POS is its place by the new one, behind the rows filed at it.
# @description The order is the hub's (priority, then class, then time in
# @description line: spec 150 3.4, poll Q5 A); the placer
# @description may take a lower row to keep the bands (do_spl_spawn_place).
# @param SPAWN_QUEUE_FORMAT (optional) - table (default) or json
# @param SPAWN_QUEUE_SHARE (optional) - 0 skips the share line (it reads the lane map)
# @param SPAWN_QUEUE_ARCHIVED (optional) - 0 skips the archive read of the queued rows' topics (one hub read for all of them)
# @param SPAWN_QUEUE_PAUSED (optional) - 0 skips the pause read of the queued rows' topics (one hub read for all of them, spec 179)
# @param SPAWN_QUEUE_WAIT_STALE_MIN (optional) - a WAIT line older than this many minutes is marked STALE, default 15
# @param SPAWN_QUEUE_AGE_STEP_H (optional) - hours in the queue per priority step, default cnf env.box.spawn_priority.age_step_h (48); 0 = off
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_spawn_queue
# @example SPAWN_QUEUE_FORMAT=json ./run -a do_spl_spawn_queue
#------------------------------------------------------------------------------

do_spl_spawn_queue() {
  local fmt="${SPAWN_QUEUE_FORMAT:-table}" raw rows share
  [[ "$fmt" =~ ^(table|json)$ ]] || { do_log "FATAL SPAWN_QUEUE_FORMAT must be table or json"; return 1; }
  spl_spawn_q_init || return 1
  raw="$(spl_spawn_q_raw)" && rows="$(spl_spawn_q_rows_of "$raw")" || { do_log "FATAL the hub did not answer: the spawn queue lives there (rdb 0180)"; return 1; }
  if [[ "$fmt" == json ]]; then
    jq -c --arg f "$LANE_FLEET" --argjson o "$(spl_spawn_q_p1_open_of "$raw")" '{fleet: $f, p1_open: $o, queue: .}' <<<"$rows"
    return 0
  fi
  spl_spawn_q_p1_open_text "$(spl_spawn_q_p1_open_of "$raw")"
  echo "PRIO-01: ${REPLY:-no priority-1 discussion has an unfinished issue}"
  # -c 1000: util-linux 2.39 column (ubuntu-latest) drops every column past
  # 80 characters when stdout is no tty, so a pipe or a CI log lost SUMMARY.
  spl_spawn_q_place_load
  jq -r --argjson k "$(spl_spawn_q_blockers "$rows")" "$(spl_spawn_q_eprio_jq)"'
    def ranked: if eprio == 1 and .priority != 1 then . + {row_priority: .priority, priority: 1} else . end; # a ci row, SPL-9094
    def cut($n): if length > $n then .[0:$n-1] + "~" else . end;
    def dur: if . == null then "-" elif . < 3600 then "\(. / 60 | floor)m" elif . < 172800 then "\(. / 3600 | floor)h" else "\(. / 86400 | floor)d" end;
    def filed: if .filed_priority then "\(.filed_priority)>" else "" end;
    (["POS", "PRIO", "CLASS", "ASK", "FROM", "AGE", "IN LINE", "PLACEMENT", "TOPIC", "SUMMARY"] | @tsv),
    (.[] | ranked | [ (if .state == "acked" then "placing" else "\(.position)/\(.queue_len)" end),
             ((if has("row_priority") then "" else filed end) + (.priority // null | if type == "number" and . >= 1 and . <= 5 then tostring else "-" end)
              + (if has("row_priority") then " (row: \(filed)\(.row_priority // "-"))" else "" end)
              + (if (.blocks // 0) > 0 then " blocks: \(.blocks)" else "" end)),
             ((.class // "" | if . == "" then "?" else . end) + (if (.flag // "") != "" then "+" + .flag else "" end)
              + (.ask_id as $i | if $k | index($i) then "+blocker" else "" end)), .ask_id[0:8], .from,
             (.age_s | dur), (.wait_s | dur), (.placement // "" | if . == "" then "-" else . end),
             (.topic | cut(12)), (.summary | cut(70)) ] | @tsv)' <<<"$rows" | column -t -s $'\t' -c 1000
  jq -r '.[] | select(.counts_by) | "COUNTS \(.ask_id[0:8]) counts as 1: ask \(.counts_by[0:8]) waits on it (its own priority: \(.row_priority // "none"), SPL-9674)"' <<<"$rows"
  jq -r --arg h "$(spl_spawn_q_age_step_h)" 'map(select(.filed_priority)) | if length > 0 then "AGED \(length) row(s) moved up, one priority step per \($h) h in the queue, never above 2 (PRIO filed>now; SPL-9908)" else empty end' <<<"$rows"
  spl_spawn_q_waits "$rows"
  [[ "${SPAWN_QUEUE_PAUSED:-1}" == 0 ]] || spl_spawn_q_paused "$rows"
  declare -F spl_spawn_q_afters >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  spl_spawn_q_afters "$rows"
  declare -F spl_spawn_brief_missing_lines >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-brief-missing.func.sh"
  spl_spawn_brief_missing_lines "$rows"  # SPL-8503
  [[ "${SPAWN_QUEUE_ARCHIVED:-1}" == 0 ]] || spl_spawn_q_archived "$rows"
  do_log "INFO $(jq '[.[] | select(.state == "queued")] | length' <<<"$rows") queued, $(jq '[.[] | select(.state == "acked")] | length' <<<"$rows") placing (fleet $LANE_FLEET)"
  if [[ "${SPAWN_QUEUE_SHARE:-1}" != 0 ]]; then
    if share="$(spl_spawn_share)"; then do_log "INFO $(spl_spawn_share_line "$share")"
    else do_log "WARN the live share could not be read (hub or lane map)"
    fi
  fi
}

# The ask ids of ROWS whose placement brief says `Blocker: <why>`
# (spl_ww_blocker, SPL-7709), a JSON array; [] when none can be read.
spl_spawn_q_blockers() {  # ROWS
  local id slug ids=()
  declare -F spl_spawn_place_brief_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  while IFS=$'\t' read -r id slug; do
    spl_spawn_place_brief_r "$slug"
    [[ -n "$REPLY" ]] && spl_ww_blocker "$REPLY" && ids+=("$id")
  done < <(jq -r '.[] | select((.placement // "") != "") | "\(.ask_id)\t\(.placement | sub("^[^:]*:"; ""))"' <<<"$1")
  (( ${#ids[@]} )) || { printf '[]'; return 0; }
  printf '%s\n' "${ids[@]}" | jq -R -s -c 'split("\n") | map(select(. != ""))'
}

# One "WAIT <ask8> <why> (as of HH:MMZ, held Nm ago)" line per queued ask in
# ROWS with a reason in <asks dir>/.place.wait (spl_spawn_place_wait). The
# reason was read when the line was written, so an age inside it ("usage read
# 4m ago") counts from then. A line older than SPAWN_QUEUE_WAIT_STALE_MIN
# (default 15: the placer retries a held head within its 10 min gap) reads
# "WAIT <ask8> STALE ...", with the file's age: an old reading, never a live
# one (SPL-7096: a 4 h old quota hold read as live after the fix).
spl_spawn_q_waits() {  # ROWS
  local id at why now f fage stale
  now="$(date +%s)"; f="$(spool_asks_dir)/.place.wait"
  stale="${SPAWN_QUEUE_WAIT_STALE_MIN:-15}"; [[ "$stale" =~ ^[0-9]+$ ]] || stale=15
  fage="$(( (now - $(stat -c %Y "$f" 2>/dev/null || echo "$now")) / 60 ))"
  while IFS=$'\t' read -r id at why; do
    [[ "$at" =~ ^[0-9]+$ ]] && jq -e --arg id "$id" 'any(.[]; .ask_id == $id and .state == "queued")' >/dev/null <<<"$1" || continue
    if (( now - at > stale * 60 )); then
      echo "WAIT ${id:0:8} STALE $why (as of $(date -u -d "@$at" +%H:%MZ), $(( (now - at) / 60 ))m ago, past the ${stale}m mark: not a live reading; .place.wait written ${fage}m ago)"
    else
      echo "WAIT ${id:0:8} $why (as of $(date -u -d "@$at" +%H:%MZ), held $(( (now - at) / 60 ))m ago)"
    fi
  done <"$f" 2>/dev/null
  return 0
}

# Spec 179 5.2 row 5 (row B4): one "WAIT <ask8> topic <t8> paused by <by>
# since <at> ..." line per queued ask in ROWS whose topic is paused and whose
# .place.wait line does not say so yet (spl_spawn_q_waits printed that one):
# the placer's read, spl_spawn_paused_why, after ONE batch read of every
# row's topics (spl_spawn_paused_fill, SPL-7100).
spl_spawn_q_paused() {  # ROWS
  local row id why i f ts=() ids=() tsl=() all=()
  declare -F spl_spawn_paused_why >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  f="$(spool_asks_dir)/.place.wait"
  spl_spawn_paused_reset
  while IFS= read -r row; do
    id="$(jq -r '.ask_id' <<<"$row")"
    awk -F'\t' -v i="$id" '$1 == i && $3 ~ /(^|; )topic [0-9a-f]+ paused by / { f = 1 } END { exit !f }' "$f" 2>/dev/null && continue
    mapfile -t ts < <(spl_spawn_place_row_topics "$row")
    (( ${#ts[@]} > 0 )) || continue
    ids+=("$id") tsl+=("${ts[*]}") all+=("${ts[@]}")
  done < <(jq -c '.[] | select(.state == "queued")' <<<"$1")
  spl_spawn_paused_fill "${all[@]}"
  for i in "${!ids[@]}"; do
    read -r -a ts <<<"${tsl[i]}"
    spl_spawn_paused_why listed "${ts[@]}" || continue
    why="$SPL_SPAWN_PAUSED_WHY"
    echo "WAIT ${ids[i]:0:8} $why: held at its place, placed in its turn once the discussion is resumed (spec 179)"
  done
  return 0
}

# SPL-5671: one WARN line per queued ask in ROWS whose topic is archived (the
# placer's read: ONE batch read of every row's topic, spl_spawn_topics_state,
# SPL-7100; spl_spawn_topic_archived once per topic from an older peer), so
# the holder re-raises it before it reaches the head, where the placer
# declines it. A read that fails marks nothing: one WARN line says how many.
spl_spawn_q_archived() {  # ROWS
  local row topic at rc i failed=0 why=""
  local -a rows=() topics=()
  local -A seen=()
  declare -F spl_spawn_topic_archived >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  while IFS= read -r row; do
    topic="$(spl_spawn_place_row_topic "$row")"
    [[ -z "$topic" ]] || { rows+=("$row"); topics+=("$topic"); }
  done < <(jq -c '.[] | select(.state == "queued")' <<<"$1")
  spl_spawn_topics_state archived "${topics[@]}"
  for topic in "${topics[@]}"; do  # a failed batch counts as each topic's failed read
    seen[$topic]="${SPL_SPAWN_TOPICS_MEMO[$topic]-${SPL_SPAWN_TOPICS_MEMO[@down]-}}"
    [[ -n "${seen[$topic]}" ]] || unset 'seen[$topic]'
  done
  for i in "${!rows[@]}"; do
    row="${rows[i]}" topic="${topics[i]}"
    if [[ -z "${seen[$topic]+x}" ]]; then
      rc=0; at="$(spl_spawn_topic_archived "$topic")" || rc=$?
      seen[$topic]="$rc"$'\t'"$at"
    fi
    rc="${seen[$topic]%%$'\t'*}"; at="${seen[$topic]#*$'\t'}"
    case "$rc" in
      0) do_log "WARN ask $(jq -r '.ask_id[0:8] + " (position \(.position // 0)/\(.queue_len // 0))"' <<<"$row"): its topic $topic was archived at $at, the placer will decline it: re-raise it on a live task (SPL-5671)" ;;
      2) failed=$((failed + 1)); why="$at" ;;
      3) failed=$((failed + 1)); why="the spool binary or hub is too old" ;;
    esac
  done
  (( failed == 0 )) || do_log "WARN the archive state of $failed queued ask(s) could not be read, so none of them is marked: $why"
  return 0
}

# The asks settings (spl_asks_init) and a hub: the queue has no journal-only
# mode, a queued ask must be the same row on every machine.
spl_spawn_q_init() {
  spl_asks_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL no fleet hub on this machine: the spawn queue lives on the hub (rdb 0180)"; return 1; }
  ! declare -F spl_spawn_after_run_copy >/dev/null || spl_spawn_after_run_copy  # SPL-10312
  return 0
}

# The hub's list of the orch role, its raw answer: the asks and, beside them,
# p1_open, what is left of the priority-1 discussions (SPL-9515).
spl_spawn_q_raw() {
  spl_asks_hub list --fleet "$LANE_FLEET" --role orch 2>"${ASKS_ERR:-/dev/null}"
}

# The waiting spawn requests of the orch role as a JSON array: the placing
# ones (acked, with enqueued_at) first, then the queue by position. wait_s is
# the time in line, on this machine's clock against the hub's enqueued_at.
spl_spawn_q_rows() {
  local out
  out="$(spl_spawn_q_raw)" || return 1
  spl_spawn_q_rows_of "$out"
}

# spl_spawn_q_rows of the hub answer RAW; ANY = every ask of it, whatever its
# state (the claim judges an ask that is not queued too). SPL-9515: each row
# carries p1_open ({discussions, issues}, null = not read), so every reader of
# the rows judges on the same answer; and a row that counts as priority 1
# (spl_spawn_q_p1_promote, then spl_spawn_q_p1_count: a job a priority 1 row
# waits on) reads priority 1, its own in row_priority.
spl_spawn_q_rows_of() {  # RAW [any]
  local now open rows
  now="$(date -u +%s)"
  open="$(spl_spawn_q_p1_open_of "$1")"
  rows="$(TZ=UTC jq -e -c --argjson now "$now" --argjson o "$open" --arg any "${2:-}" '
    def secs: if . == null or . == "" then null else (sub("\\.[0-9]+"; "") | fromdateiso8601) end; # TZ=UTC jq
    [.asks[] | select($any == "any" or .state == "queued" or (.state == "acked" and (.enqueued_at // "") != ""))
     | . + {wait_s: ((.enqueued_at | secs) as $e | if $e == null then null else $now - $e end),
            p1_open: ($o | if . == null then null else {discussions, issues} end)}]
    | sort_by((if .state == "acked" then 0 else 1 end), (.position // 0))' <<<"$1" 2>/dev/null)" || return 1
  rows="$(spl_spawn_q_age "$rows")"
  if jq -e '.issues > 0' >/dev/null 2>&1 <<<"$open"; then rows="$(spl_spawn_q_p1_promote "$rows" "$open")"; fi
  spl_spawn_q_p1_count "$rows"
}

# The hours a row waits per priority step (SPL-9908): SPAWN_QUEUE_AGE_STEP_H,
# else cnf env.box.spawn_priority.age_step_h, else 48; 0 = off.
spl_spawn_q_age_step_h() {
  local v="${SPAWN_QUEUE_AGE_STEP_H-}" cnf="${SPAWN_PLACE_CNF:-${APP_PATH:-}/csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ -n "$v" || ! -r "$cnf" ]] || v="$(yq -r '.env.box.spawn_priority.age_step_h // ""' "$cnf" 2>/dev/null)"
  [[ "${v:=48}" =~ ^[0-9]{1,5}$ ]] ||
    { do_log "WARN the queue age step '$v' (SPAWN_QUEUE_AGE_STEP_H / env.box.spawn_priority.age_step_h) is not a whole number of hours: 48" >&2; v=48; }
  printf '%s' "$((10#$v))"
}

# A ROW THAT WAITS MOVES UP (SPL-9908; owner HUM-10, 2026-12-28, msg 8e8916d1):
# ROWS with each row one priority step higher per age step (48 h) waited in the
# queue, never above 2: only a human makes a row priority 1. A ci row is 1
# already. Computed at every read, never written to the hub: the row's own
# number is in filed_priority, its place on the hub in hub_position. Every
# rule reads these rows; the priority barrier counts an aged one at its filed
# number (spl_spawn_place_filed): it goes first in the order, holds nobody back.
#   - The clock starts at enqueued_at. A row held on its After: line has not
#     aged; once that landed (and its After-Delay: ran) the clock starts there
#     (spl_spawn_q_age_after). A row whose topic is paused ages up to the
#     pause; the hub sets enqueued_at anew when a paused ask resumes. A row
#     whose issue is on hold keeps its own number until the hold ends.
#   - The rows are in line again by the new number, the rows filed at a number
#     before the rows that aged to it, each in the hub's order.
#   - A hand position (queue_rank: a dragged row and the rows a drag ranked)
#     is kept: such a row takes the best number of the rows behind it, so none
#     passes it by age; not while it is held itself.
spl_spawn_q_age() {  # ROWS
  local h from onhold
  h="$(spl_spawn_q_age_step_h)"
  (( h > 0 )) && from="$(spl_spawn_q_age_after "$1" "$(( h * 3600 ))")" || { printf '%s\n' "$1"; return 0; }
  onhold="$(spl_spawn_q_age_onhold "$1" "$(( h * 3600 ))")"
  TZ=UTC jq -c --argjson step "$(( h * 3600 ))" --argjson from "$from" --argjson onhold "$onhold" '
    def heldnow: $from[.ask_id] == "held" or (.issue_key // "" | IN($onhold[]));
    def secs: sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null; # TZ=UTC jq
    def pausedat: (.hold_reason // "") | (capture("(^|; )topic [0-9a-f]+ paused by .* since (?<at>[0-9TZ:.-]+)") | .at | secs) // null;
    def aged: (.priority // 3) as $p
      | if (.state != "queued" and .state != "acked") or .wait_s == null or .class == "ci" or $p <= 2 or heldnow then $p
        else (.enqueued_at | secs) as $q | ([$q, $from[.ask_id] // 0] | max) as $s
        | ((pausedat // ($q + .wait_s)) - $s) as $w
        | [$p - ([$w, 0] | max / $step | floor), 2] | max end;
    . as $rows | map(. + {_p: (.priority // 3), _e: aged, _h: (heldnow or pausedat != null)})
    | . as $r | map(if .state == "queued" and (.queue_rank // 0) > 0 and (._h | not) and ._p > 2 and .class != "ci"
        then .position as $n | ._e = ([._e, ($r[] | select(.state == "queued" and .position > $n) | ._e)] | min | [., 2] | max) else . end)
    | if all(.[]; ._e == ._p) then $rows else
        ([.[] | select(.state != "queued")]
         + ([.[] | select(.state == "queued")] | sort_by(._e, ._e != ._p, .position // 0) | to_entries | map(.value + {hub_position: .value.position, position: (.key + 1)})))
        | map((if ._e != ._p then . + {filed_priority: ._p, priority: ._e} else . end) | del(._p, ._e, ._h)) end' <<<"$1" 2>/dev/null ||
    { do_log "WARN the waiting time of the queue rows could not be read: each keeps its own priority (SPL-9908)" >&2; printf '%s\n' "$1"; }
}

# {ask id: "held" | the epoch its After: target freed it} of the rows of ROWS
# in line for STEP seconds or more (a younger one has no step to lose) or with
# a hand position. The brief here says it (spl_spawn_after_state), else the hub's hold reason.
spl_spawn_q_age_after() {  # ROWS STEP
  local id slug hold st at delay
  while IFS=$'\x1f' read -r id slug hold; do
    spl_spawn_q_place_load
    declare -F spl_spawn_after_of_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
    spl_spawn_place_brief_r "$slug"; at="$REPLY"
    spl_spawn_after_of_r "$at"; delay="${REPLY#*$'\t'}"
    if [[ -z "$REPLY" ]]; then
      [[ "$hold" != *"held: waiting on "* ]] || printf '%s\theld\n' "$id"
      continue
    fi
    # in a placer run as every other reader of the tick (one fetch, one answer), else read only
    st="$(SPAWN_AFTER_READONLY="$([[ -d "${SPAWN_PLACE_RUN_DIR:-}" ]] && echo "${SPAWN_AFTER_READONLY:-0}" || echo 1)" spl_spawn_after_state "$at" 2>/dev/null)"
    if [[ "$st" =~ ^free$'\t'.*\ landed\ ([0-9T:-]+Z)$ ]] && at="$(date -u -d "${BASH_REMATCH[1]}" +%s 2>/dev/null)"; then
      printf '%s\t%s\n' "$id" "$(( at + delay * 60 ))"
    else printf '%s\theld\n' "$id"; fi
  done < <(jq -r --argjson s "$2" '.[] | select((.state == "queued" or .state == "acked") and .class != "ci" and (.priority // 3) > 2 and ((.wait_s // 0) >= $s or (.queue_rank // 0) > 0))
    | [.ask_id, (.placement // "" | sub("^[^:]*:"; "")), (.hold_reason // "" | gsub("[\u001f\n]"; " "))] | join("\u001f")' <<<"$1" 2>/dev/null) |
    jq -R -s -c '[split("\n")[] | select(. != "") | split("\t") | {key: .[0], value: (.[1] | tonumber? // "held")}] | from_entries'
}

# The keys of the issues on hold, a JSON array, when a row of ROWS that could
# age has an issue. One hub read per 5 min a box (.queue.onhold in the asks
# dir). A read that fails: one WARN, no key, so the rows age.
spl_spawn_q_age_onhold() {  # ROWS STEP
  local f keys
  f="$(spool_asks_dir)/.queue.onhold"
  if ! jq -e --argjson s "$2" 'any(.[]; (.issue_key // "") != "" and .class != "ci" and (.priority // 3) > 2 and ((.wait_s // 0) >= $s or (.queue_rank // 0) > 0))' >/dev/null 2>&1 <<<"$1" ||
    [[ "${SPOOL_TEST:-}" == 1 && -z "${SPAWN_FILL_ISSUES_CMD:-}" ]]; then echo '[]'; return 0; fi
  if [[ -n "$(find "$f" -mmin -5 2>/dev/null)" ]] && jq -e -c 'arrays' "$f" 2>/dev/null; then return 0; fi
  declare -F spl_spawn_fill_issues >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-fill.func.sh"
  if ! keys="$(SPAWN_FILL_STATUS=onhold spl_spawn_fill_issues 2>/dev/null | jq -e -c '[.result.issues[] | select(.status == "onhold") | .key]' 2>/dev/null)"; then
    do_log "WARN the issues on hold could not be read: a row whose issue is on hold ages like the others (SPL-9908)" >&2; echo '[]'; return 0
  fi
  { printf '%s\n' "$keys" >"$f.$BASHPID" && chmod 0664 "$f.$BASHPID" && mv -f "$f.$BASHPID" "$f"; } 2>/dev/null || rm -f "$f.$BASHPID" 2>/dev/null
  printf '%s\n' "$keys"
}

# The hub answer RAW's p1_open object, "null" when it has none or one that
# does not read (an older hub, a failed read there): never "none left".
# SPAWN_PLACE_P1_OPEN replaces it in tests only (SPOOL_TEST=1): the gate has
# no switch (owner order).
spl_spawn_q_p1_open_of() {  # RAW
  local raw="$1"
  [[ "${SPOOL_TEST:-}" != 1 || -z "${SPAWN_PLACE_P1_OPEN:-}" ]] || raw="{\"p1_open\": $SPAWN_PLACE_P1_OPEN}"
  jq -c '.p1_open | if type == "object" and ([.discussions, .issues] | all(type == "number" and . >= 0)) and ([.topics, .keys] | all(type == "array")) then . else null end' <<<"$raw" 2>/dev/null | grep . || printf 'null'
}

# REPLY = what OPEN (spl_spawn_q_p1_open_of, or a row's p1_open) leaves to
# finish, "" when nothing.
spl_spawn_q_p1_open_text() {  # OPEN
  REPLY="$(jq -r 'if type != "object" then "the open issues of the priority-1 discussions could not be read (SPL-9515)"
    elif .issues == 0 then "" else "\(.discussions) priority-1 discussion(s) with \(.issues) unfinished issue(s) left (SPL-9515)" end' <<<"$1" 2>/dev/null)" ||
    REPLY="the open issues of the priority-1 discussions could not be read (SPL-9515)"
}

# ROWS with each review seat, takeover, rewrite or LAND row of an issue of
# OPEN at priority 1, whatever its row says (SPL-9515): it is the work that
# finishes a priority-1 discussion. The row is of such an issue by its
# issue_key, the spl<N> in its slug, or its discussion. A LAND row is one by
# its slug or its brief's heading (spl_spawn_place_land_brief, read only for
# a row of such an issue).
spl_spawn_q_p1_promote() {  # ROWS OPEN
  local id slug ids=()
  spl_spawn_q_place_load
  while IFS=$'\x1f' read -r id slug; do
    if [[ -n "$slug" ]]; then
      spl_spawn_place_brief_r "$slug"
      [[ -n "$REPLY" ]] && spl_spawn_place_land_brief "$REPLY" || continue
    fi
    ids+=("$id")
  done < <(jq -r --argjson o "$2" "$(spl_spawn_place_prio_jq) $(spl_spawn_place_review_row_jq)"'
    ($o.keys | map({key: ., value: true}) | from_entries) as $k | ($o.topics | map({key: ., value: true}) | from_entries) as $t
    | .[] | select(eprio != 1)
    | select($k[.issue_key // ""] or $t[.discussion // "" | ascii_downcase]
        or any(rslug | scan("(?:^|-)(spl)-?([0-9]+)(?=-|$)"); $k[(.[0] | ascii_upcase) + "-" + .[1]]))
    | [.ask_id, (if (revrow and (rslug | test("-panel-seat-no-") | not)) or rewriterow then "" else rslug end)] | join("\u001f")' <<<"$1")
  (( ${#ids[@]} > 0 )) || { printf '%s\n' "$1"; return 0; }
  jq -c --argjson p "$(spl_spawn_place_json_ids "${ids[@]}")" \
    'map(if (.ask_id as $i | $p | index($i)) != null then . + {row_priority: .priority, priority: 1} else . end)' <<<"$1"
}

# A JOB THAT BLOCKS A PRIORITY 1 JOB COUNTS AS PRIORITY 1 (SPL-9674; owner
# HUM-10, t1 6d00fb7f, 2026-12-26, msg 5eeda7af: "if there is a 5 which is
# blocking the execution of 1, this 5 should be turned into 1"; msg 02000699).
# ROWS with each row of spl_spawn_q_p1_links at priority 1, its own in
# row_priority, the priority 1 ask that waits in counts_by. Computed at every
# read, never written to the hub: when no priority 1 row waits on it any more,
# its own number counts. Every rule reads these rows (the pick, PRIO-01, the
# barrier, the hand claim), so all of them agree. A job that blocks a
# priority 2 row keeps its own number: the owner ordered this for 1 only.
spl_spawn_q_p1_count() {  # ROWS
  local by
  by="$(spl_spawn_q_p1_links "$1" | jq -R -s -c '[split("\n")[] | split("\t") | select(.[0] == "row") | {key: .[1], value: .[2]}] | from_entries' 2>/dev/null)"
  [[ -n "$by" && "$by" != "{}" ]] || { printf '%s\n' "$1"; return 0; }
  jq -c --argjson by "$by" 'map($by[.ask_id] as $b | if $b then . + {row_priority: .priority, priority: 1, counts_by: $b} else . end)' <<<"$1"
}

# What the priority 1 rows of ROWS (a ci row too) wait on, one line each, the
# last field the ask id of the priority 1 row at the start of the chain:
#   row <ask id> <ask>  a queued or placing row below priority 1
#   key <KEY> <ask>     an issue key an After: line names
#   slug <slug> <ask>   a row slug an After: line names, without its hand pin
#   rev <KEY> <ask>     that slug's issue: only its review, takeover, rewrite
#                       and LAND rows count, not another author row of it
# A row's After: target is read as spl_spawn_q_p1_pre reads it. A row is
# followed only while it waits (spl_spawn_q_p1_waits). Each row is taken once,
# so a loop of After: lines ends. MODE lanes also names the targets no queued
# row matches (a running lane, spl_lane_preempt_waited). Call it in $(...).
spl_spawn_q_p1_links() {  # ROWS [lanes]
  local id prio rev own slug key hold t w i j n=0 kind tk ts rk hit
  local -a ids=() revs=() owns=() slugs=() keys=() holds=() briefs=() afters=() root=() todo=()
  jq -e 'any(.[]; .priority == 1 or .class == "ci")' >/dev/null 2>&1 <<<"$1" || return 0
  spl_spawn_q_place_load
  declare -F spl_spawn_after_of_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  spl_spawn_after_li
  while IFS=$'\x1f' read -r id prio rev own w slug key hold; do  # not a tab: IFS whitespace folds the empty fields
    [[ "$prio" == 1 ]] || (( ${#todo[@]} > 0 )) || return 0  # the priority 1 rows come first: none waits
    i=${#ids[@]}
    spl_spawn_place_brief_r "$slug"; briefs[i]="$REPLY"
    [[ -n "$key" || -z "$REPLY" ]] || key="$(li_key_from_brief "$REPLY" 2>/dev/null)"
    spl_spawn_after_of_r "$REPLY"; t="${REPLY%%$'\t'*}"
    [[ -n "$t" || ! "$hold" =~ held:\ waiting\ on\ ([^:[:space:]]+)(\ \(([A-Z][A-Z0-9]{0,9}-[1-9][0-9]*)\))?: ]] ||
      t="${BASH_REMATCH[1]}${BASH_REMATCH[3]:+ ${BASH_REMATCH[3]}}"
    spl_spawn_place_pin_r "$slug"
    ids[i]="$id" revs[i]="$rev" owns[i]="$own" slugs[i]="$PIN_SLUG" keys[i]="$key" holds[i]="$hold" afters[i]="$t" root[i]=""
    [[ "$prio" != 1 ]] || { root[i]="$w"; [[ -z "$t" ]] || todo+=("$i"); }
  done < <(TZ=UTC jq -r --argjson lock "$(spl_spawn_q_p1_lock)" "$(spl_spawn_q_eprio_jq) $(spl_spawn_q_p1_jq) $(spl_spawn_place_review_row_jq)"'
    [.[] | select(.state == "queued" or (.state == "acked" and (.enqueued_at // "") != "" and spl_p1_placing($lock)))]
    | sort_by((if eprio == 1 then 0 else 1 end), .position // 0) | .[]
    | (if (revrow and (rslug | test("-panel-seat-no-") | not)) or rewriterow then 1 else 0 end) as $r
    | [.ask_id, (eprio | tostring), ($r | tostring), ([rslug | scan("(?:^|-)(spl)-?([0-9]+)(?=-|$)") | "SPL-" + .[1]] | .[0] // ""), .counts_by // .ask_id, rslug, (.issue_key // ""),
       (.hold_reason // "" | gsub("[\u001f\n]"; " "))] | join("\u001f")' <<<"$1" 2>/dev/null)
  while (( n < ${#todo[@]} )); do
    i="${todo[n]}"; n=$((n + 1))
    spl_spawn_q_p1_target_r "${afters[i]}"; IFS=$'\x1f' read -r tk ts rk <<<"$REPLY"
    hit=""
    for j in "${!ids[@]}"; do
      [[ -z "${root[j]}" ]] && spl_spawn_q_p1_hit "$tk" "$ts" "$rk" "${slugs[j]}" "${keys[j]}" "${revs[j]}" "${owns[j]}" "${briefs[j]}" && hit+=" $j"
    done
    [[ -n "$hit" || "${2:-}" == lanes ]] || continue
    spl_spawn_q_p1_waits "$(jq -c --arg a "${ids[i]}" 'first(.[] | select(.ask_id == $a))' <<<"$1")" "${briefs[i]}" "${holds[i]}" || continue
    for kind in "key:$tk" "slug:$ts" "rev:$rk"; do [[ -z "${kind#*:}" ]] || printf '%s\t%s\t%s\n' "${kind%%:*}" "${kind#*:}" "${root[i]}"; done
    for j in $hit; do
      root[j]="${root[i]}"; printf 'row\t%s\t%s\n' "${ids[j]}" "${root[j]}"
      [[ -z "${afters[j]}" ]] || todo+=("$j")
    done
  done
  return 0
}

# REPLY = "<KEY>\x1f<slug>\x1f<the slug's KEY>" of an After: target TARGET ("<KEY>",
# "<slug>", or "<slug> <KEY>" from a hold reason).
spl_spawn_q_p1_target_r() {  # TARGET
  local w tk="" ts="" rk=""
  if spl_spawn_after_is_key "$1"; then tk="$1"
  else
    spl_spawn_place_pin_r "${1%% *}"; ts="$PIN_SLUG"
    w="${1#* }"
    if [[ "$w" != "$1" ]]; then rk="$w"
    else rk="$(SPAWN_AFTER_READONLY=1 spl_spawn_after_key "$1" 2>/dev/null)"; fi
  fi
  REPLY="$tk"$'\x1f'"$ts"$'\x1f'"$rk"
}

# 0 = the row (its slug without a pin, issue key, 1 = a review, takeover,
# rewrite or LAND slug, the SPL-<N> in its slug, brief) is what the target (KEY,
# or SLUG and its issue RKEY) names, or a review, takeover, rewrite or LAND
# row of that issue.
spl_spawn_q_p1_hit() {  # KEY SLUG RKEY ROW_SLUG ROW_KEY REV OWN BRIEF
  local k="${1:-$3}"
  [[ -n "$1" && "$5" == "$1" || -n "$2" && "$4" == "$2" ]] && return 0
  [[ -n "$k" && ( "$5" == "$k" || "$7" == "$k" ) ]] || return 1
  [[ "$6" == 1 ]] || { [[ -n "$8" ]] && spl_spawn_place_land_brief "$8"; }
}

# 0 = ROW waits on the target of its After: line now. 1 = that target landed
# (its After-Delay: runs, or it is free), or the row's discussion is paused:
# then the resume is what it waits for (a read that fails counts as live).
# BRIEF its brief here, else HOLD, the reason the box with the brief gave.
spl_spawn_q_p1_waits() {  # ROW BRIEF HOLD
  local st="$3"
  spl_spawn_after_of_r "$2"
  [[ -z "$REPLY" ]] || st="$(SPAWN_AFTER_READONLY=1 spl_spawn_after_state "$2" 2>/dev/null)"
  [[ "$st" != free$'\t'* && ! "$st" =~ waiting\ on\ [^:]*:\ landed\  ]] || return 1
  spl_spawn_place_topics_r pause "$1"
  (( ${#SPL_ROW_TOPICS[@]} > 0 )) && spl_spawn_paused_why "the queue counts it as live" "${SPL_ROW_TOPICS[@]}" 2>/dev/null && return 1
  return 0
}

# PRIO-01 FIRST, AND ALONE (owner HUM-10, 2026-12-17, SPL-8310): "DO NOT
# ENTER INTO THE QUEUE live anything which is not 1 IF THERE ARE PRIO-01 Not
# started". Reads ROWS (asks: the fleet's, never one box's) and returns 0
# while a priority-1 row is not started: queued (any class, any box, held or
# not), or acked off the queue (enqueued_at set) and not yet placed, a
# handed one included (R7 c-221 W5), for SPAWN_PLACE_LOCK_MIN (30) after its
# last write (spl_spawn_q_p1_jq; R7 c-239 W3): by then an ordinary acked row
# is back in line (spl_spawn_place_stalled) and counts as queued, and one
# whose launch exited 0 with no id read (.place.unread, never put back) is
# taken as started, on every box alike. REPLY = those rows, oldest first
# ("<ask8> (<placement>)", comma separated); SPL_SPAWN_P1_EXEMPT = the ask
# ids of their prerequisites, one per line (spl_spawn_q_p1_pre): a
# prerequisite starts before its priority-1 row, so it is not held behind
# it. 1 = none. Every placement asks it: the placer's line
# (spl_spawn_place_p1_hold) and every claim (do_spl_spawn_claim: a hand
# placement, a far box's serve). Rows jq cannot read hold everything, with
# one WARN line (a gate that fails closed). In the caller's shell.
# SPL-8402: a queued priority-1 row that cannot start (spl_spawn_q_p1_stuck:
# held on its After: line, by its work window, or its discussion paused)
# holds no row: it is not in REPLY, but in SPL_SPAWN_P1_STUCK
# ("<ask8> (<placement>): <why>", one per line; its full ask id in SPL_SPAWN_P1_STUCK_IDS), and its prerequisites
# keep their exemption, also when every priority-1 row is stuck and the
# return is 1 (R7 c-839 W1: the caller reads SPL_SPAWN_P1_EXEMPT whatever
# the return). Before, 2 priority-1
# rows held on unlanded After: keys froze 50 of 53 rows of the fleet for
# 1 h 40 min (2026-12-18).
# SPL-9581 (owner HUM-10, t1 2bd9d9df, 2026-12-26, msg 1b1fa6c9: "Remove the
# rule. Start taking next wave of priorities"): an unfinished issue of a
# priority-1 discussion holds no row; SPL-9515 (msg 682cfe6f) held every
# lower row on it from 2026-12-25 to 2026-12-26. The hub's p1_open is still
# read for the queue's first line and spl_spawn_q_p1_promote, never here.
# SPL-9956: a priority-1 row hand-pinned to one box that can start is not in
# REPLY either: it holds the lower rows on that box only, as a row of any other
# priority (SPL_SPAWN_P1_PINS, spl_spawn_place_pin_mark).
# SPL_SPAWN_P1_WHY = the whole reason a lower row waits.
spl_spawn_q_p1_r() {  # ROWS
  local lines id slug row ahead="" stuck="" sids=""
  REPLY="" SPL_SPAWN_P1_EXEMPT="" SPL_SPAWN_P1_STUCK="" SPL_SPAWN_P1_STUCK_IDS=""
  SPL_SPAWN_P1_WHY="a queue row could not be read (SPL-8310)"
  SPL_SPAWN_P1_AHEAD="" SPL_SPAWN_P1_PINS="" SPL_SPAWN_P1_ROOM=""  # the rows of REPLY, one JSON a line, for spl_spawn_q_p1_room (SPL-9429)
  spl_spawn_q_place_load
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$1" ||
    { do_log "WARN PRIO-01 first (SPL-8310): the queue rows could not be read: every row below priority 1 holds" >&2; REPLY="the queue rows could not be read"; return 0; }
  lines="$(TZ=UTC jq -r --argjson lock "$(spl_spawn_q_p1_lock)" "$(spl_spawn_q_eprio_jq) $(spl_spawn_q_p1_jq)"'[.[] | select(eprio == 1 and (.state == "queued" or (.state == "acked" and (.enqueued_at // "") != "" and spl_p1_placing($lock))))]
    | sort_by(.enqueued_at // "", .position // 0) | .[] | [.ask_id, (.placement // ""), tojson] | join("\u001f")' <<<"$1" 2>/dev/null)" ||
    { do_log "WARN PRIO-01 first (SPL-8310): a queue row could not be read: every row below priority 1 holds" >&2; REPLY="a queue row could not be read"; return 0; }
  while IFS=$'\x1f' read -r id slug row; do  # not a tab: IFS whitespace folds an empty placement
    [[ -n "$id" ]] || continue
    if spl_spawn_q_p1_stuck "$row"; then
      stuck+="${stuck:+$'\n'}${id:0:8} (${slug:-no placement}): $REPLY"; sids+="${sids:+$'\n'}$id"
    elif spl_spawn_place_pin_line_r "$row"; then SPL_SPAWN_P1_PINS+="$REPLY"$'\n'; sids+="${sids:+$'\n'}$id"
    else ahead+="${ahead:+, }${id:0:8} (${slug:-no placement})"; SPL_SPAWN_P1_AHEAD+="$row"$'\n'; fi
  done <<<"$lines"
  # shellcheck disable=SC2034 # read by spl_spawn_place_p1_hold, spl_spawn_place_p1_stuck_ids
  SPL_SPAWN_P1_STUCK="$stuck" SPL_SPAWN_P1_STUCK_IDS="$sids"
  [[ -z "$lines" ]] || spl_spawn_q_p1_pre "$1"  # every priority-1 row's prerequisites, a stuck one's too (R7 c-839 W1); its helpers write REPLY
  # shellcheck disable=SC2034 # read by spl_spawn_place_p1_hold and spl_spawn_claim_p1
  SPL_SPAWN_P1_WHY="${ahead:+priority-1 row(s) not started: $ahead (SPL-8310)}"
  REPLY="$ahead"
  [[ -n "$REPLY" ]]
}

# 0 = ROW, a queued priority-1 ask, cannot start, so it holds no other row
# (SPL-8402); REPLY = why ("held on <KEY|slug>", "work window <class> (...):
# placed from ...", "topic <t8> paused by ...").
# The same tests the placer holds the row itself on: its brief here, the
# After: state on the last fetched trunk (spl_spawn_after_state, the delay
# included); its class held by its work window now (SPL-9271; the placer's
# own verdict, spl_ww_ask_held_r: from the window, not from last tick's WAIT
# line, so it is right on the first tick, and it holds again the tick the
# window opens; a `Blocker:` brief is not held); its brief not here, the
# "held: waiting on <slug>[ (<KEY>)]:"
# reason its own box sent the hub (spl_spawn_place_home_p1_send); its
# discussion or a topic its brief names paused (spl_spawn_paused_why; a read
# that fails counts as live); SPL-8402 gap 3 (owner HUM-10, poll cc00cd61 =
# A, msg 7e64bbe7: "Counts as not startable: rows below P1 may start"): its
# last hold an agy, vendor-quota, cordon or silent-box one
# (spl_spawn_q_p1_hold_class). A row that counts as 1 only because a priority
# 1 row waits on it (counts_by) and that nobody can launch
# (spl_spawn_place_unlaunchable) cannot start either: it goes to the holder
# (spl_spawn_place_head_hand, SPL-9674). An acked row, a row on any other hold (a far
# box, a room hold, a box's health or disk) and a row with no placement can
# start: 1, it holds.
spl_spawn_q_p1_stuck() {  # ROW
  local out st slug cb hr rx='held: waiting on ([^:[:space:]]+)( \(([A-Z][A-Z0-9]{0,9}-[1-9][0-9]*)\))?:'
  REPLY=""
  out="$(jq -r '[.state // "", ((.placement // "") | sub("^[^:]*:"; "")), .counts_by // "", (.hold_reason // "" | gsub("[\u001f\n]"; " "))] | join("\u001f")' <<<"$1" 2>/dev/null)" || return 1
  IFS=$'\x1f' read -r st slug cb hr <<<"$out"
  [[ "$st" == queued && -n "$slug$cb" ]] || return 1
  declare -F spl_spawn_place_brief_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  if [[ -n "$cb" ]] && spl_spawn_place_unlaunchable "$1"; then REPLY="nobody can launch it (no placement, or its brief is missing): it goes to the holder"; return 0; fi
  declare -F spl_spawn_after_state >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  spl_spawn_place_brief_r "$slug"
  if [[ -n "$REPLY" ]]; then
    out="$REPLY"
    # here but not readable: its own row is held, so it holds no other (SPL-9342)
    [[ -r "$out" ]] || { REPLY="its brief ${out##*/} cannot be read on this box"; return 0; }
    spl_spawn_after_of_r "$out"; hr=""
    if [[ -n "$REPLY" ]]; then
      spl_spawn_after_li
      hr="$(spl_spawn_after_state "$out" 2>/dev/null)"
      [[ "$hr" == held$'\t'* ]] && hr="held: ${hr#held$'\t'}" || hr=""
    fi
  fi
  if [[ "$hr" =~ $rx ]]; then REPLY="held on ${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}"; return 0; fi
  declare -F spl_ww_ask_held_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-work-windows.func.sh"
  spl_ww_ask_held_r "$1" && return 0
  spl_spawn_q_p1_hold_r "$1"
  [[ -z "$REPLY" ]] || return 0
  spl_spawn_place_topics_r pause "$1"
  (( ${#SPL_ROW_TOPICS[@]} > 0 )) && spl_spawn_paused_why "PRIO-01 first counts it as live" "${SPL_ROW_TOPICS[@]}" || return 1
  REPLY="$SPL_SPAWN_PAUSED_WHY"
  return 0
}

# The jq def eprio, the one priority every priority rule reads (SPL-8402
# gap 1): a ci row is 1 (trunk red never waits), a row with no priority 3
# (spec 150 section 3.4.1). The barrier, the preempt and the PRIO-01 rule
# (spl_spawn_q_p1_r, spl_spawn_q_p1_pre, spl_spawn_q_p1_holds,
# spl_spawn_place_p1_hold, spl_spawn_place_home_p1_send) all read it, so a
# ci row counts as priority 1 for the PRIO-01 rule too: it holds the rows
# below priority 1 and no priority-1 row holds it. Before, PRIO-01 read
# .priority and held a ci row behind a priority-1 row the barrier ranked
# its equal. Which of them starts first stays the band's: a ci row, then
# the priority-1 rows, reviews first (spl_spawn_place_band, SPL-9532).
# Its home is spl_spawn_place_prio_jq; spl_spawn_q_place_load first, in the
# caller's shell (a $(...) would source the place file on every call).
spl_spawn_q_eprio_jq() { spl_spawn_place_prio_jq; }
spl_spawn_q_place_load() {
  declare -F spl_spawn_place_prio_jq >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
}

# SPL-8402 gap 3: REPLY = "<class>: <why>" when ROW's last placer hold is one
# that makes a priority-1 row not startable (spl_spawn_q_p1_hold_class), else
# "". The why is this box's .place.wait line of the row (the placer that
# holds it wrote it on its last tick), else the hub's hold_reason (the
# holder's map; the far box's own reason). The tick's PRIO-01 read comes
# before its holds, so it reads the last tick's: a hold that just ended
# counts one tick more, then the row holds again.
# SPL-9887: the hub's line is another box's word. A cordon counts on the box it
# names and for a row pinned to that box; where this box may start the row
# (spl_spawn_q_p1_here) it holds the line. On 2026-12-28 one box's cordon let a
# priority 2 job start on another box, past a priority 1 job that box could start. A
# cordon that names no one box (every box cordoned) counts everywhere, as before.
# "lane map unread" is a retry: the row can start, but for a home placer that
# may never start it.
spl_spawn_q_p1_hold_r() {  # ROW
  local why cls box
  spl_spawn_q_p1_why_r "$1"; why="$REPLY" REPLY=""
  cls="$(spl_spawn_q_p1_hold_class "$why")"
  case "$cls" in
    "box cordoned")
      declare -F spl_box_hold_box_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-box-cordon.func.sh"
      spl_box_hold_box_r "$why"; box="$REPLY"
      [[ -z "$box" || -z "${ASKS_BOX:-}" || "$box" == "$ASKS_BOX" ]] || ! spl_spawn_q_p1_here "$1" "$box" || cls="" ;;
    "lane map unread")
      [[ -n "${SPAWN_PLACE_ONLY_BOX:-}" ]] && ! spl_spawn_q_p1_here "$1" || cls="" ;;
  esac
  REPLY="${cls:+$cls: ${why:0:120}}"
}

# 0 = this box's placer may start ROW: its brief is here and it is not pinned to
# the box NOT; a home placer (SPAWN_PLACE_ONLY_BOX) starts only rows queued from
# this box (spl_spawn_place_home_rows) with no pin to another one
# (spl_spawn_place_home_hold), so it never waits for the orch holder's rows;
# with SPAWN_PLACE_ANY_ROW (SPL-9989) it starts the rows of any box.
spl_spawn_q_p1_here() {  # ROW [NOT]
  local slug wb pin REPLY
  IFS=$'\x1f' read -r slug wb < <(jq -r '[((.placement // "") | sub("^[^:]*:"; "")), (.writer_box // "")] | join("\u001f")' <<<"$1" 2>/dev/null)
  [[ -n "$slug" ]] || return 1
  SPAWN_PLACE_ONLY_BOX="" spl_spawn_place_pin_r "$slug"; pin="$REPLY"
  [[ -z "$pin" || "$pin" != "${2:-}" ]] || return 1
  [[ -z "${SPAWN_PLACE_ONLY_BOX:-}" ]] || [[ ( -n "${SPAWN_PLACE_ANY_ROW:-}" || "$wb" == "$SPAWN_PLACE_ONLY_BOX" ) && "${pin:-$SPAWN_PLACE_ONLY_BOX}" == "$SPAWN_PLACE_ONLY_BOX" ]] || return 1
  spl_spawn_place_brief_r "$slug"
  [[ -n "$REPLY" ]]
}

# REPLY = ROW's last hold line (this box's, else the hub's), "" when none.
spl_spawn_q_p1_why_r() {  # ROW
  local id why="" d
  REPLY=""
  id="$(jq -r '.ask_id // ""' <<<"$1" 2>/dev/null)"
  d="$(spool_asks_dir 2>/dev/null)"
  [[ -z "$id" || -z "$d" || ! -r "$d/.place.wait" ]] ||
    why="$(awk -F'\t' -v a="$id" '$1 == a { sub(/^[^\t]*\t[^\t]*\t/, ""); print; exit }' "$d/.place.wait" 2>/dev/null)"
  [[ -n "$why" ]] || why="$(jq -r '.hold_reason // ""' <<<"$1" 2>/dev/null)"
  REPLY="$why"
}

# SPL-9429: 0 = every priority-1 row that holds the line (the last
# spl_spawn_q_p1_r's) is queued on a room hold ("no room: ..."). One that is
# acked, has no hold line or is on any other hold: 1. Read once per
# spl_spawn_q_p1_r; rows it could not read: 1.
spl_spawn_q_p1_room() {
  local row REPLY
  if [[ -z "$SPL_SPAWN_P1_ROOM" ]]; then
    [[ -n "$SPL_SPAWN_P1_AHEAD" ]] && SPL_SPAWN_P1_ROOM=1 || SPL_SPAWN_P1_ROOM=0
    while IFS= read -r row; do
      [[ -n "$row" ]] || continue
      spl_spawn_q_p1_why_r "$row"
      [[ "$REPLY" == "no room: "* ]] && jq -e '.state == "queued"' >/dev/null 2>&1 <<<"$row" || { SPL_SPAWN_P1_ROOM=0; break; }
    done <<<"$SPL_SPAWN_P1_AHEAD"
  fi
  [[ "$SPL_SPAWN_P1_ROOM" == 1 ]]
}

# SPL-9429 (owner HUM-10, t1 66e16d99, form 25b9c79a, answer b6af3cf9: "A -
# Yes, reviews only"): 0 = ROW, which PRIO-01 holds, is a review seat and may
# pass, as every priority-1 row waits for a box with room. Never a takeover,
# a LAND row or new work. The one rule of the placer (spl_spawn_place_p1_hold)
# and the claim (spl_spawn_claim_p1). The hold lines are one tick old, so each
# caller also asks for room NOW: when there is some, the priority-1 row has
# the first claim. After spl_spawn_q_p1_r; keeps its REPLY.
# Only a row the placer's seat pass would take (spl_spawn_place_seat_take):
# a logged seat (spl_spawn_place_seats: a -reviewer, standing or panel seat on
# the review-seat GO, by its hub flag or bypass.tsv) whose brief, when it is
# on this box, says review (spl_spawn_place_seat_pass) and not LAND. So a
# coding lane named -reviewer, an unflagged seat and a -r7 row stay held in
# both. A brief not on this box: the claim passes the logged seat, the placer
# still starts it only with its brief (spl_spawn_place_seat_past).
# A review of an issue of a priority-1 discussion is itself a priority-1 row
# (spl_spawn_q_p1_promote, SPL-9515); an open such issue refuses no pass
# (SPL-9581).
spl_spawn_q_p1_review_pass() {  # ROW
  local REPLY
  spl_spawn_q_p1_room || return 1
  jq -e "$(spl_spawn_place_review_row_jq)"' seatrow and ((landrow or takerow) | not)' >/dev/null 2>&1 <<<"$1" || return 1
  jq -e 'length > 0' >/dev/null 2>&1 <<<"$(spl_spawn_place_seats "[$1]")" || return 1
  spl_spawn_place_brief_r "$(jq -r '.placement // "" | sub("^[^:]*:"; "")' <<<"$1")"
  [[ -z "$REPLY" ]] || { ! spl_spawn_place_land_brief "$REPLY" && spl_spawn_place_seat_pass "$REPLY"; }
}

# SPL-8402 gap 3: the class of the hold line WHY that makes a priority-1 row
# not startable, nothing for every other: "agy" (agy out of quota, its
# program or login missing, on any box or the target box), "vendor quota"
# (a pinned box past its vendor's weekly mark), "box cordoned", "silent
# box", "failed start" (no box takes it for some minutes), "lane map unread" (a
# cordoned box's retry); spl_spawn_q_p1_hold_r says where the cordon and map ones count. A room hold ("no room: ", gap 4) is everyone's, never the row's.
spl_spawn_q_p1_hold_class() {  # WHY
  case "$1" in
    "no room: "*) ;;
    *CORDONED*) echo "box cordoned" ;;
    *" could not read the lane map,"*) echo "lane map unread" ;;  # SPL-9887
    *"no reply from "*) echo "silent box" ;;
    "its start failed on "*) echo "failed start" ;;  # SPL-9542
    "workspace agy: "*) echo "workspace box rule" ;;  # SPL-10382: only the box that hosts it may start it
    "placed as agy, and "*|*"stays cross-vendor (SPL-2942), and "*|*"agy on "*" quota limit"*|*"agy is out of quota"*|*"agy program or its login is missing"*) echo "agy" ;;
    *" weekly "*"not picked"*) echo "vendor quota" ;;
  esac
  return 0
}

# SPAWN_PLACE_LOCK_MIN in seconds, for spl_spawn_q_p1_jq.
spl_spawn_q_p1_lock() {
  local m="${SPAWN_PLACE_LOCK_MIN:-30}"
  [[ "$m" =~ ^[0-9]+$ ]] || m=30
  printf '%s' "$(( m * 60 ))"
}

# The jq def spl_p1_placing(LOCK): an acked row is still placing while its
# last write (updated_at, else raised_at) is under LOCK seconds old; a row
# with neither time is still placing (the gate fails closed).
spl_spawn_q_p1_jq() {
  printf '%s' 'def spl_p1_placing($l): ([.updated_at, .raised_at] | map(select(. != null and . != "") | sub("\\.[0-9]+"; "") | fromdateiso8601) | max) as $u | ($u == null or (now - $u) < $l); ' # TZ=UTC jq
}

# SPL_SPAWN_P1_EXEMPT = the ask ids of ROWS below priority 1 that a
# priority-1 row of ROWS waits on, through any number of After: links (a
# prerequisite's own prerequisite too, R7 c-221 W2). A row's After: target
# comes from its brief here (spl_spawn_place_brief_r: hand pins resolved,
# W4a), else from the hold reason the box holding its brief gave the hub
# ("held: waiting on <after>[ (<KEY>)]: ...", spl_spawn_place_after_hold,
# sent by that box's home placer, spl_spawn_place_home_p1_send; R7 c-239
# W1, W2), the slug and the key both. A
# target matches a row by issue key (the row's issue_key or its brief's
# Issue: line, W1) or by slug, both sides without a hand pin
# (spl_spawn_place_pin_r, W4b). Read only when a priority-1 row waits.
spl_spawn_q_p1_pre() {  # ROWS
  local id prio slug key hold t i n
  local -a ids=() slugs=() keys=() afters=() todo=() tt=()
  local -A ex=()
  declare -F spl_spawn_place_brief_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  declare -F spl_spawn_after_of_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  spl_spawn_after_li
  while IFS=$'\x1f' read -r id prio slug key hold; do  # not a tab: IFS whitespace folds the empty fields
    spl_spawn_place_brief_r "$slug"
    [[ -z "$key" && -n "$REPLY" ]] && key="$(li_key_from_brief "$REPLY" 2>/dev/null)"
    spl_spawn_after_of_r "$REPLY"; t="${REPLY%%$'\t'*}"
    [[ -n "$t" || ! "$hold" =~ held:\ waiting\ on\ ([^:[:space:]]+)(\ \(([A-Z][A-Z0-9]{0,9}-[1-9][0-9]*)\))?: ]] ||
      t="${BASH_REMATCH[1]}${BASH_REMATCH[3]:+ ${BASH_REMATCH[3]}}"
    spl_spawn_place_pin_r "$slug"
    if [[ "$prio" == 1 ]]; then read -r -a tt <<<"$t"; todo+=("${tt[@]}"); continue; fi
    ids+=("$id") slugs+=("${PIN_SLUG}") keys+=("$key") afters+=("$t")
  done < <(TZ=UTC jq -r --argjson lock "$(spl_spawn_q_p1_lock)" "$(spl_spawn_q_eprio_jq) $(spl_spawn_q_p1_jq)"'.[] | select(.state == "queued" or (.state == "acked" and (.enqueued_at // "") != "" and spl_p1_placing($lock)))
    | [.ask_id, (eprio | tostring), ((.placement // "") | sub("^[^:]*:"; "")), (.issue_key // ""), (.hold_reason // "" | gsub("[\u001f\n]"; " "))] | join("\u001f")' <<<"$1" 2>/dev/null)
  for (( n = 0; n < ${#todo[@]} && n < 64; n++ )); do
    t="${todo[n]}"
    if ! spl_spawn_after_is_key "$t"; then spl_spawn_place_pin_r "$t"; t="$PIN_SLUG"; fi
    for i in "${!ids[@]}"; do
      [[ -z "${ex[${ids[i]}]-}" ]] || continue
      [[ "$t" == "${keys[i]}" || "$t" == "${slugs[i]}" ]] && [[ -n "$t" ]] || continue
      ex[${ids[i]}]=1
      read -r -a tt <<<"${afters[i]}"; todo+=("${tt[@]}")
    done
  done
  (( ${#ex[@]} == 0 )) || SPL_SPAWN_P1_EXEMPT="$(printf '%s\n' "${!ex[@]}")"
}

# 0 = ROW (an ask) is held by the PRIO-01 gate: it is below priority 1 and
# not an exempt prerequisite. spl_spawn_q_p1_r must have run just before
# (REPLY, SPL_SPAWN_P1_EXEMPT).
spl_spawn_q_p1_holds() {  # ROW
  [[ -n "$REPLY" ]] || return 1
  spl_spawn_q_place_load
  jq -e --arg ex "$SPL_SPAWN_P1_EXEMPT" "$(spl_spawn_q_eprio_jq)"' ($ex | split("\n")) as $x | eprio != 1 and (.ask_id as $i | $x | index($i) == null)' >/dev/null 2>&1 <<<"$1"
}

# The task a reply rides: an owner topic uuid never (a lane relay in it is
# read by the owner as addressed to him) -> dispatch-<topic8>; none -> spawn-queue.
spl_spawn_q_task() {
  local t="$1"
  if [[ "$t" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then printf 'dispatch-%s' "${t:0:8}"
  elif [[ -n "$t" ]]; then printf '%s' "$t"
  else printf 'spawn-queue'
  fi
}

# One spool message FROM (<ID>@<box>) TO (<ID>@<box>), kind KIND, on TASK.
# A peer on this box is addressed by its bare id, another box's as <ID>@<box>.
# SPAWN_QUEUE_SEND replaces spool-send.sh (tests). 0 = delivered.
spl_spawn_q_send() {  # FROM TO KIND TASK BODY
  local from="${1%@*}" to="$2" rc=0
  [[ "${to##*@}" == "$ASKS_BOX" ]] && to="${to%@*}"
  local send="${SPAWN_QUEUE_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 SPOOL_BIN="${SPL_SPOOL:-${SPOOL_BIN:-}}" bash "$send" --from "$from" --to "$to" \
    --kind "$3" --task "$4" --no-ask --body "$5" >/dev/null 2>&1 6>&- 7>&- || rc=$?
  # spool-send.sh: 1-9 = delivered, only the poke did not ring
  (( rc >= 10 || rc == 2 )) && { do_log "WARN the $3 to $2 on $4 was NOT delivered (spool-send exit $rc)"; return 1; }
  return 0
}

# Tell the sender of ROW (an ask row) TEXT, on its task, from BY. A human
# sender (HUM-<n>[@box]) has no spool inbox (spool-send.sh exit 13, SPL-2429):
# the note goes to the dispatch lease holder instead, naming the human, the
# full topic and TEXT, so the holder posts In progress in that topic.
spl_spawn_q_reply() {  # ROW BY TEXT
  local from topic to
  from="$(jq -r '.from // ""' <<<"$1")"
  topic="$(jq -r '.topic // ""' <<<"$1")"
  [[ "$from" == *@* ]] || from="$from@$ASKS_BOX"
  if [[ "${from%@*}" =~ ^HUM-[0-9]+$ ]]; then
    declare -F spl_spawn_place_dispatch >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
    to="$(spl_spawn_place_dispatch)"
    [[ -n "$to" ]] || { do_log "WARN the note to human sender $from (topic ${topic:-none}) was NOT delivered: nobody holds the dispatch lease"; return 1; }
    spl_spawn_q_send "$2" "$to" note "$(spl_spawn_q_task "$topic")" \
      "**SPAWN QUEUE, for a human sender:** the request of $from in topic ${topic:-none} is $3. A human has no spool inbox: post it as $([[ "$3" == PARKED* ]] && echo 'on hold, not as ')In progress in that topic."
    return
  fi
  spl_spawn_q_send "$2" "$from" note "$(spl_spawn_q_task "$topic")" "$3"
}

# One op on the hub, the answer's row on stdout (and mirrored into the
# journal). 3 = the ask is already closed (the hub's 409, printed).
# ISSUE and BRIEF (queue only, SPL-8520): the row's issue key and its brief
# file, put as a hub blob any box's placer reads (spl_spawn_brief_fetch).
spl_spawn_q_op() {  # OP ID BY [REASON] [PLACEMENT] [CLASS] [FLAG] [FLAG_MSG] [ISSUE] [BRIEF]
  local out row
  if ! out="$(spl_asks_hub "$1" --fleet "$LANE_FLEET" --id "$2" --by "$3" --reason "${4:-}" ${5:+--placement "$5"} \
    ${6:+--class "$6"} ${7:+--flag "$7"} ${8:+--flag-msg "$8"} ${9:+--issue "$9"} ${10:+--brief "${10}"} 2>&1)"; then
    if grep -q 'ask_closed' <<<"$out"; then do_log "WARN ask ${2:0:8}: $(tail -1 <<<"$out")" >&2; return 3; fi
    if grep -q 'ask_unlinked' <<<"$out"; then do_log "WARN ask ${2:0:8}: $(tail -1 <<<"$out" | cut -c1-300)" >&2; return 4; fi
    do_log "WARN the hub did not take the $1 of ask ${2:0:8}: $(tail -1 <<<"$out" | cut -c1-200)" >&2
    return 1
  fi
  row="$(jq -c '.asks[0] // empty' <<<"$out" 2>/dev/null)"
  [[ -n "$row" ]] || { do_log "WARN the hub's $1 answer of ask ${2:0:8} has no row" >&2; return 1; }
  spl_asks_mirror "[$row]" >&2
  printf '%s\n' "$row"
}

# A placer tick puts ask ID back in line. A row the hub refuses for its missing
# discussion or issue (rc 4, spec 153 3.44) is declined with that reason: the
# same call each tick would be refused for ever.
spl_spawn_q_requeue() {  # ID BY
  local rc=0
  spl_spawn_q_op queue "$1" "$2" >/dev/null || rc=$?
  (( rc == 4 )) || return "$rc"
  spl_spawn_q_op decline "$1" "$2" "not put back in line: the hub refuses a queue row without a live discussion and an issue (ask_unlinked); still wanted: queue it again with both" >/dev/null || return 1
  do_log "WARN ask ${1:0:8} names no live discussion or no issue: declined, not put back in line" >&2
  return 4
}

# ASK_ID (full or a unique prefix) against the hub's book.
spl_spawn_q_resolve() {
  spl_asks_load || return 1
  spl_asks_resolve "${ASK_ID:-}" "$ASKS_ROWS"
}
