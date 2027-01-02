#!/bin/bash
#------------------------------------------------------------------------------
# @description The weekly limit alert (SPL-2403, SPL-3849; owner HUM-10, t1
# @description 6e02f297 msgs a86644f7 + 3c2d94f0): a non-intelligence check,
# @description run from cron on every box (box-crons manifest row
# @description weekly-limit-alert), no agent session. It reads THIS box's weekly
# @description used % per agent kind with the box pick's own reader
# @description (spl_box_quota_here: the claude banner and transcripts, the grok
# @description footer and limit screen; no new probe) and, when a kind's % crosses
# @description 90, 95 or 99, posts ONE line in the #alerts channel (the one the
# @description asks timer posts in): box, kind, %, the reset time when the banner
# @description names one. Each threshold once per kind per box per reset week:
# @description the state file keeps the highest threshold posted and the reset,
# @description so a tick at the same % posts nothing. A jump over two thresholds
# @description posts one line, for the higher. It re-arms when the reset time has
# @description passed, or when a reading falls below the lowest threshold (the
# @description week reset; grok names no reset time). A kind with no reading
# @description (no banner, a reset passed) is "no reading", never 0: it neither
# @description posts nor re-arms. Every tick ends with one summary line naming
# @description every kind. Dry run unless DRY_RUN=0 (prints the line, writes no
# @description state). A post that fails is not recorded: retried next tick.
# @description Readings that disagree (SPL-4965): a kept reading at or over the
# @description hold's weekly_max_pct that a NEWER reading under it contradicts
# @description (spl_box_quota_disagree) posts ONE line naming both, their sources
# @description and ages, until they agree again (state <WEEKLY_ALERT_STATE>.disagree).
# @description A hold whose reading lapsed posts ONE line that says whether the box
# @description pick holds the kind now (spl_box_quota_held) or takes new lanes again.
# @param WEEKLY_ALERT_PCTS (optional) - the thresholds, ascending, space-separated, default "90 95 99"
# @param WEEKLY_ALERT_KINDS (optional) - the kinds named in the summary, default "claude grok mistral agy qwen"
# @param WEEKLY_ALERT_STATE (optional) - the state file, default $XDG_STATE_HOME/csi-spl/weekly-limit-alert.tsv
# @param WEEKLY_ALERT_AGENT (optional) - the post's author, default LEASE_ORCH of the dispatch lease.conf
# @param WEEKLY_ALERT_CMD (optional, tests) - replaces the #alerts post: the line on stdin, exit 0 = posted
# @param LANE_QUOTA_CMD (optional, tests) - the reading, as spl_box_quota_here prints it ("claude:96@<epoch>,grok:91")
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_weekly_limit_alert
# @example DRY_RUN=0 ./run -a do_spl_weekly_limit_alert
#------------------------------------------------------------------------------
do_spl_weekly_limit_alert() {
  local dry="${DRY_RUN:-1}" pcts="${WEEKLY_ALERT_PCTS:-90 95 99}" kinds="${WEEKLY_ALERT_KINDS:-claude grok mistral agy qwen}"
  local st="${WEEKLY_ALERT_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/weekly-limit-alert.tsv}"
  local wk now k v pct reset sum="" posted=0
  local -A read_pct=() read_at=() fired=() rst=()
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$pcts" =~ ^[0-9]{1,3}( [0-9]{1,3})*$ ]] || { do_log "FATAL WEEKLY_ALERT_PCTS must be whole % separated by one space, got: '$pcts'"; return 1; }
  spl_lane_init || return 1
  declare -F spl_box_quota_here >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-quota.func.sh"
  now="$(date +%s)"
  wk="$(BOX_QUOTA_RESET=1 spl_box_quota_here)"
  for v in ${wk//,/ }; do
    [[ "$v" =~ ^([a-z]+):([0-9]{1,3})(@([0-9]+))?$ ]] || continue
    read_pct[${BASH_REMATCH[1]}]="${BASH_REMATCH[2]}" read_at[${BASH_REMATCH[1]}]="${BASH_REMATCH[4]}"
  done
  if [[ -r "$st" ]]; then
    while IFS=$'\t' read -r k v reset; do
      [[ "$k" =~ ^[a-z]+$ && "$v" =~ ^[0-9]+$ ]] || continue
      fired[$k]="$v" rst[$k]="$reset"
    done <"$st"
  fi
  for k in $kinds "${!read_pct[@]}"; do
    [[ " $sum " == *" $k "* ]] && continue
    sum+="${sum:+ }$k"
  done
  local line="weekly limit on $LANE_BOX:" out
  for k in $sum; do
    spl_weekly_alert_rearm "$k" "$now" "${pcts%% *}"
    pct="${read_pct[$k]:-}"
    if [[ -z "$pct" ]]; then line+=" $k no reading;"; continue; fi
    [[ -n "${read_at[$k]}" ]] && rst[$k]="${read_at[$k]}"
    line+=" $k ${pct}%${fired[$k]:+ (posted ${fired[$k]}%)};"
    v="$(spl_weekly_alert_due "$pct" "${fired[$k]:-0}" "$pcts")"
    [[ -n "$v" ]] || continue
    out="$(spl_weekly_alert_text "$k" "$pct" "$v" "${rst[$k]:-}")"
    if [[ "$dry" == 1 ]]; then
      echo "PLAN post in #alerts: $out"; continue
    fi
    if spl_weekly_alert_post "$out" "$(spl_weekly_alert_kind "$k" "$v")"; then
      fired[$k]="$v" posted=$(( posted + 1 ))
      do_log "ALERT posted in #alerts: $out"
    else
      do_log "WARN the $k ${v}% alert did not post; retried next tick"
    fi
  done
  spl_weekly_alert_disagree "$st.disagree" "$dry" "$now"
  spl_weekly_alert_lapsed "$dry" "$now"
  do_log "INFO ${line%;} ($posted posted)"
  [[ "$dry" == 1 ]] && { do_log "OK DRY_RUN no post, no state written. Re-run with DRY_RUN=0."; return 0; }
  spl_weekly_alert_save "$st"
}

# Re-arm KIND (fired back to none) when its stored reset time has passed, or
# when its reading is below the lowest threshold LOW (the week reset). No
# reading re-arms only by the reset time: absent is never 0.
spl_weekly_alert_rearm() {  # KIND NOW LOW
  local k="$1"
  [[ -n "${fired[$k]:-}" ]] || return 0
  if [[ "${rst[$k]:-}" =~ ^[0-9]+$ ]] && (( $2 >= rst[$k] )); then
    unset "fired[$k]" "rst[$k]"; do_log "INFO $k: the weekly reset passed, the thresholds re-arm"; return 0
  fi
  if [[ -n "${read_pct[$k]:-}" ]] && (( read_pct[$k] < $3 )); then
    unset "fired[$k]" "rst[$k]"; do_log "INFO $k: ${read_pct[$k]}% is below $3%, a new week, the thresholds re-arm"
  fi
  return 0
}

# The threshold to post for PCT, or nothing: the highest of PCTS at or under
# PCT and above FIRED (the highest already posted this week).
spl_weekly_alert_due() {  # PCT FIRED PCTS
  local t due=""
  for t in $3; do (( $1 >= t && t > $2 )) && due="$t"; done
  printf '%s' "$due"
}

# The alert's kind (spec 175 3.5): weekly-limit-full from 99 % on, but never for
# a vendor with no weekly limit: its lanes go on.
spl_weekly_alert_kind() {  # VENDOR THRESHOLD
  if (( $2 >= 99 )) && ! spl_box_quota_unlimited "$(spl_box_quota_cnf)" "$1"; then echo weekly-limit-full; else echo weekly-limit; fi
}

# The one #alerts line. A kind with no weekly limit (spl_box_quota_unlimited,
# SPL-7137: grok) still names its %, but the box pick holds it at 100 % only
# (spl_box_quota_held, SPL-7780), so the line ends "no weekly hold" below that
# and "held" from there (SPL-7783), never the skip mark (SPL-7587). Only exit 1
# of that check means "not held": any other code (an unreadable PCT, no jq) says
# that it is not known. With no SPL_CNF
# (a box in local lane mode) it reads the cnf the box pick reads, for the hold
# line and for the skip mark and its key alike (spl_box_quota_cnf).
spl_weekly_alert_text() {  # KIND PCT THRESHOLD RESET_EPOCH
  local when="reset time unknown" cnf tail held=0
  [[ "$4" =~ ^[0-9]+$ ]] && when="resets $(date -u -d "@$4" +%Y-%m-%dT%H:%MZ)"
  cnf="$(spl_box_quota_cnf)"
  if spl_box_quota_unlimited "$cnf" "$1"; then
    spl_box_quota_held "$cnf" "$1" "$2" 2>/dev/null || held=$?
    case "$held" in
      0) tail="New $1 lanes are held on this box at 100%: its limit is hit (env.box.quota.vendor_no_weekly_limit lifts the hold below 100% only)." ;;
      1) tail="No weekly hold on new $1 lanes (env.box.quota.vendor_no_weekly_limit)." ;;
      *) tail="It is not known whether new $1 lanes are held on this box: the check of the hold failed." ;;
    esac
    printf '**WEEKLY LIMIT** %s on %s: %s%% of its weekly limit used (crossed %s%%), %s. %s' \
      "$1" "$LANE_BOX" "$2" "$3" "$when" "$tail"
    return 0
  fi
  local key=weekly_max_pct
  [[ -n "$(spl_box_quota_vendor_max "$cnf" "$1")" ]] && key="vendor_weekly_max_pct.$1"
  printf '**WEEKLY LIMIT** %s on %s: %s%% of its weekly limit used (crossed %s%%), %s. New %s lanes skip a box at %s%%+ (env.box.quota.%s).' \
    "$1" "$LANE_BOX" "$2" "$3" "$when" "$1" "$(spl_box_quota_max "$cnf" "$1")" "$key"
}

# The disagree alarm: one post per kind and kept %, again only after the two
# readings agreed. A post that fails is not recorded: retried next tick. A kind
# with no weekly limit (spl_box_quota_unlimited, SPL-7666: grok) is held by no
# reading, so it never posts.
spl_weekly_alert_disagree() {  # STATE_FILE DRY NOW
  local k p src at lp lsrc lat keep="" was="" out cnf ends
  was="$(cat "$1" 2>/dev/null)"
  cnf="$(spl_box_quota_cnf)"
  while IFS=$'\t' read -r k p src at lp lsrc lat; do
    [[ -n "$k" ]] || continue
    spl_box_quota_unlimited "$cnf" "$k" && continue
    if grep -qxF "$k"$'\t'"$p" <<<"$was"; then keep+="$k"$'\t'"$p"$'\n'; continue; fi
    ends="it lapses at $(date -u -d "@$(( at + $(spl_box_quota_lapse_s) ))" +%Y-%m-%dT%H:%MZ)"
    [[ "$k" != grok ]] || ends="its week ends"
    out="$(printf '**WEEKLY READINGS DISAGREE** %s on %s: the hold reads %s%% (%s read %s ago), a newer reading says %s%% (%s read %s ago). New %s lanes stay held on the %s%% until it is re-read or %s; if the limit moved, check the login.' \
      "$k" "$LANE_BOX" "$p" "$src" "$(spl_box_quota_ago "$at" "$3")" "$lp" "$lsrc" "$(spl_box_quota_ago "$lat" "$3")" "$k" "$p" \
      "$ends")"
    if [[ "$2" == 1 ]]; then echo "PLAN post in #alerts: $out"; continue; fi
    if spl_weekly_alert_post "$out" weekly-readings-disagree; then
      keep+="$k"$'\t'"$p"$'\n'; posted=$(( posted + 1 ))
      do_log "ALERT posted in #alerts: $out"
    else
      do_log "WARN the $k disagree alarm did not post; retried next tick"
    fi
  done < <(spl_box_quota_disagree "$(spl_box_quota_max "${SPL_CNF:-}")" "${SPL_CNF:-}")
  [[ "$2" == 1 ]] && return 0
  printf '%s' "$keep" >"$1.tmp.$$" 2>/dev/null && mv -f "$1.tmp.$$" "$1" 2>/dev/null || rm -f "$1.tmp.$$"
  return 0
}

# The lapse alarm: one post per hold that lapsed (spl_box_quota_note_lapsed).
# A post that fails stays in the file: retried next tick.
# One lapse noted with different current %: the highest stands, an empty one last.
# A kind with no weekly limit (spl_box_quota_unlimited, SPL-7666: grok) held
# nothing: a row of it (noted before SPL-7666) is dropped, never posted.
spl_weekly_alert_lapsed() {  # DRY NOW
  local f claim k p src at cur out left="" cnf
  cnf="$(spl_box_quota_cnf)"
  f="$(spl_box_quota_keep_file)"
  [[ -n "$f" && -s "$f.lapsed" ]] || return 0
  claim="$f.lapsed"
  if [[ "$1" != 1 ]]; then claim="$f.lapsed.$$"; mv -f "$f.lapsed" "$claim" 2>/dev/null || return 0; fi
  while IFS=$'\t' read -r k p src at cur; do
    [[ -n "$k" ]] || continue
    spl_box_quota_unlimited "$cnf" "$k" && continue
    out="$(spl_weekly_alert_lapse_text "$cnf" "$k" "$p" "$src" "$(spl_box_quota_ago "$at" "$2")" "$cur")"
    if [[ "$1" == 1 ]]; then echo "PLAN post in #alerts: $out"; continue; fi
    if spl_weekly_alert_post "$out" weekly-hold-lapsed; then
      posted=$(( posted + 1 )); do_log "ALERT posted in #alerts: $out"
    else
      left+="$k"$'\t'"$p"$'\t'"$src"$'\t'"$at"$'\t'"$cur"$'\n'; do_log "WARN the $k lapse alarm did not post; retried next tick"
    fi
  done < <(sort -t $'\t' -k1,4 -k5,5nr -k5,5r "$claim" | sort -u -t $'\t' -k1,4)
  [[ "$1" == 1 ]] && return 0
  rm -f "$claim"
  [[ -z "$left" ]] || printf '%s' "$left" 2>/dev/null >>"$f.lapsed"
  return 0
}

# The lapse line. A kind with its own weekly mark is held on no reading too
# (SPL-9500: the line said grok lanes start again while the pick held them), so
# for it the line asks the pick: its reading of this box now and its rule
# (spl_box_quota_held). Held -> what holds it and what ends that. A kind with
# no own mark takes lanes on no reading.
spl_weekly_alert_lapse_text() {  # CNF KIND PCT SOURCE AGE CUR
  local cur="$6" mark said why ends
  mark="$(spl_box_quota_vendor_max "$1" "$2")"
  [[ -z "$mark" ]] || cur="$(spl_weekly_alert_pick_reads "$2")"
  if [[ -n "$mark" ]] && spl_box_quota_held "$1" "$2" "$cur"; then
    mark="$mark%, env.box.quota.vendor_weekly_max_pct.$2"
    said="this box has no weekly reading now" why="as unknown: a kind with its own mark ($mark) waits for a reading"
    ends="a fresh reading under the mark; if none comes, check the login"
    [[ -z "$cur" ]] || said="this box now reads $cur%" why="by its own mark ($mark)" ends="a reading under the mark"
    printf '**WEEKLY READING LAPSED** %s on %s: the hold read %s%% (%s read %s ago) and %s. New %s lanes stay held here %s. What ends it: %s.' \
      "$2" "$LANE_BOX" "$3" "$4" "$5" "$said" "$2" "$why" "$ends"
    return 0
  fi
  said="nothing re-read it, so this box takes"; [[ -z "$cur" ]] || said="this box now reads $cur%, so it takes"
  printf '**WEEKLY HOLD LAPSED** %s on %s: the hold read %s%% (%s read %s ago) and %s new %s lanes again. If the limit is real they burn what is left of the week; check the login.' \
    "$2" "$LANE_BOX" "$3" "$4" "$5" "$said" "$2"
}

# The weekly % of KIND the box pick reads for this box now (spl_box_pick_quota:
# the active login's, one more read, a peer's on the same login), or nothing.
spl_weekly_alert_pick_reads() {  # KIND
  local rows='{}'
  [[ "${LANE_MODE:-}" != hub ]] || rows="$(spl_lane_hub --fleet "$LANE_FLEET" --state live 2>/dev/null)" || rows='{}'
  spl_box_pick_quota "$rows" "$1" | jq -r --arg b "$LANE_BOX" '.[$b] // empty'
}

# The #alerts post (do_spl_desk_post, kind note, as the asks timer posts):
# WEEKLY_ALERT_CMD replaces it; no hub on this machine -> logged, not posted,
# and not recorded, so a box that gets its desk later still posts.
spl_weekly_alert_post() {  # TEXT ALERT_KIND
  local who="${WEEKLY_ALERT_AGENT:-${LEASE_ORCH:-}}"
  if [[ -n "${WEEKLY_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $WEEKLY_ALERT_CMD <<<"$1" >/dev/null
    return
  fi
  if [[ "${LANE_MODE:-}" != hub || -n "${LANE_HUB_CMD:-}" || -z "$who" ]]; then
    do_log "ALERT (not posted: ${who:-no LEASE_ORCH}, mode ${LANE_MODE:-none}): $1"
    return 1
  fi
  ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$who" DESK_CHANNEL=alerts \
    DESK_ALERT_KIND="${2:-}" DESK_KIND=note DESK_BODY="$1" DRY_RUN=0 do_spl_desk_post >/dev/null 2>&1
}

# The state file: one row per kind with a posted threshold, kind TAB
# threshold TAB reset epoch (empty when unknown). Written whole, atomically.
spl_weekly_alert_save() {  # FILE
  local k
  mkdir -p "$(dirname "$1")" || { do_log "FATAL cannot create the dir of $1"; return 1; }
  for k in "${!fired[@]}"; do printf '%s\t%s\t%s\n' "$k" "${fired[$k]}" "${rst[$k]:-}"; done | sort >"$1.tmp.$$" &&
    mv -f "$1.tmp.$$" "$1" || { rm -f "$1.tmp.$$"; do_log "FATAL cannot write $1"; return 1; }
}
