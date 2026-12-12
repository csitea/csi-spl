#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 206 F7, row R15: one issue line per instruction to a lane.
# @description A message that changes a lane's state (its body's first word is
# @description GO, SEND-BACK, HOLD, ACCEPTED, DECLINE(D), QUEUED or LANDED) is
# @description written as ONE comment on the lane's issue (its
# @description lifetime/issue, else the fleet lane map's issue_key):
# @description `<from> -> <lane>: <WORD> <sha12> — <why, first line> (msg <id8>)`.
# @description Only the body's first line is read. The line is passed through
# @description the distribution-hygiene Sweep patterns (read out of the 10 ci
# @description workflow, never a copy) and a secret-shape scan; a match, or a
# @description scan that cannot run, writes "instruction withheld: see msg
# @description <id8>" instead (S3). spool-send.sh calls spl_lane_instr_line_bg
# @description after delivery: in the background, fail-open (a failed or hung
# @description comment never blocks or fails the send). SPOOL_SEND_ISSUE_LINE=0
# @description turns it off. Each run appends one TSV row to
# @description <spool root>/lane-instr-line.log (the R00 measure).
# @description Rule: csi-spl-doc/doc/md/lane-issue-and-docs.md section 6.
# @param LANE_INSTR_FROM (required) - the sender's spool id, e.g. c-003 (an @box suffix is dropped)
# @param LANE_INSTR_TO (required) - the lane's spool id, e.g. c-123 or c-123@box-b
# @param LANE_INSTR_MSG_ID (required) - the message's msg_id
# @param LANE_INSTR_BODY (required) - the message body; only its first line is read
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example LANE_INSTR_FROM=c-003 LANE_INSTR_TO=c-123 LANE_INSTR_MSG_ID=<uuid> LANE_INSTR_BODY='GO 1a2b3c4d5e6f: R7 PASS' DRY_RUN=0 ./run -a do_spl_lane_instr_line
#------------------------------------------------------------------------------
do_spl_lane_instr_line() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" from="${LANE_INSTR_FROM:-}" to="${LANE_INSTR_TO:-}"
  local id="${LANE_INSTR_MSG_ID:-}" line key dry=1 box="" hop_to v
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ "$to" == *@* ]] && box="${to##*@}"
  to="${to%%@*}"
  if ! line="$(spl_lane_instr_line "$from" "$to" "$id" "${LANE_INSTR_BODY:-}")"; then
    do_log "INFO not a state-changing instruction to a lane: no issue line"; return 0
  fi
  if ! key="$(spl_lane_instr_key "$root" "$to" "$box")"; then
    spl_lane_instr_log "$root" "$from" "$to" "$id" - nokey
    do_log "INFO $to has no issue key (lifetime/issue, lane map): no issue line"; return 0
  fi
  # shellcheck source=../features/spawn-agents/lib/lane-issue.inc.sh
  . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" || return 1
  # shellcheck disable=SC2034 # read by spl_lane_issue_ws (the lane's issue-tenant)
  SLI_LIFE="$(spl_lane_issue_life "$root" "$to")"
  spl_lane_issue_ws "$root" "$to" end || return 1
  spl_lane_issue_where "$root" || return 1
  local dbox="${DESK_BOX:-$(spl_desk_box_default)}"
  if hop_to="$(spl_desk_action_hop_to "$TENANT_ID" "$dbox")"; then
    local -a vars=(SPOOL_SEND_ISSUE_LINE)
    while read -r v; do vars+=("$v"); done < <(compgen -v LANE_INSTR_)
    spl_desk_action_hop do_spl_lane_instr_line "$hop_to" "$TENANT_ID" "$dbox" "${DESK_AGENT:-}" "${vars[@]}"; return $?
  fi
  spl_lane_issue_desk "$root" "$dry" || return 1
  if (( dry )); then
    do_log "INFO DRY_RUN would comment on $key as $DESK_AGENT: $line"; return 0
  fi
  if ISSUE_REF="$key" ISSUE_BODY="$line" do_spl_issue_comment >/dev/null; then
    spl_lane_instr_log "$root" "$from" "$to" "$id" "$key" ok
  else
    spl_lane_instr_log "$root" "$from" "$to" "$id" "$key" fail; return 1
  fi
}

# spl_lane_instr_first BODY -> its first non-blank line, CR and edge blanks dropped.
spl_lane_instr_first() {
  printf '%s\n' "$1" | tr -d '\r' | sed -n '/[^[:space:]]/{s/^[[:space:]]*//;s/[[:space:]]*$//;p;q;}'
}

# spl_lane_instr_word BODY -> the state word its first line opens with
# (markdown emphasis and a trailing : , . dropped; DECLINED reads DECLINE);
# rc 1 for any other first word. The words: spec 206 section 2.7, target 1.
spl_lane_instr_word() {
  local w rx='^(GO|SEND-BACK|HOLD|ACCEPTED|DECLINE|DECLINED|QUEUED|LANDED)$'
  w="$(spl_lane_instr_first "$1")"
  w="${w%%[[:space:]]*}"; w="${w#"${w%%[!*_]*}"}"; w="${w%"${w##*[!*_:,.]}"}"
  [[ "$w" =~ $rx ]] || return 1
  [[ "$w" == DECLINED ]] && w=DECLINE
  printf '%s\n' "$w"
}

# spl_lane_instr_is_lane ID: 0 for a lane's id; 1 for a role seat (001-003),
# a human, the orchestrator / peers alias or anything that is no agent id.
spl_lane_instr_is_lane() {
  local id="${1%%@*}"
  [[ "$id" =~ ^[A-Za-z]{1,3}-[0-9]{2,5}$ ]] || return 1
  [[ "$id" =~ ^HUM- ]] && return 1
  # the ONE role seat list is spool-env.inc.sh's (spl_is_role_seat); unread
  # there = fail closed, no line (rc 3 from the subshell = not loaded)
  local rc
  if declare -F spl_is_role_seat >/dev/null; then
    spl_is_role_seat "$id"; rc=$?
  else
    # shellcheck source=../features/spawn-agents/lib/spool-env.inc.sh
    ( . "${BASH_SOURCE[0]%/*}/../features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1
      declare -F spl_is_role_seat >/dev/null || exit 3
      spl_is_role_seat "$id" ); rc=$?
  fi
  [[ "$rc" -eq 1 ]]
}

# spl_lane_instr_sha LINE -> the first 10..40-hex token (not part of a uuid or
# an id), cut to 12; nothing when there is none.
spl_lane_instr_sha() {
  local t
  t="$(grep -oE '(^|[^-0-9A-Za-z])[0-9a-f]{10,40}([^-0-9A-Za-z]|$)' <<<"$1" | sed -n 1p)"
  t="${t//[!0-9a-f]/}"
  [[ ${#t} -ge 10 ]] && printf '%s\n' "${t:0:12}"
  return 0
}

# spl_lane_instr_line FROM TO MSG_ID BODY -> the issue line, already scrubbed;
# rc 1 when it is no state-changing instruction to a lane.
spl_lane_instr_line() {
  local from="${1%%@*}" to="${2%%@*}" id="${3:0:8}" first word sha why line
  [[ -n "$from" && -n "$id" && "$from" != "$to" ]] || return 1
  spl_lane_instr_is_lane "$to" || return 1
  word="$(spl_lane_instr_word "$4")" || return 1
  first="$(spl_lane_instr_first "$4")"
  sha="$(spl_lane_instr_sha "$first")"
  why="${first#*[[:space:]]}"; [[ "$why" == "$first" ]] && why=""
  # a why that opens with the sha does not repeat it
  [[ "$why" =~ ^[0-9a-f]{10,40}[:,.]?([[:space:]]+|$) ]] && why="${why:${#BASH_REMATCH[0]}}"
  # a box suffix of an agent id is the fleet's, not the issue's
  why="$(sed -E 's/(^|[^A-Za-z0-9])([A-Za-z]{1,3}-[0-9]{2,5})@[a-z0-9][a-z0-9-]*/\1\2/g; s/^[[:space:]:,.-]+//' <<<"$why")"
  (( ${#why} > 200 )) && why="${why:0:199}…"
  line="${from} -> ${to}: ${word}${sha:+ $sha}${why:+ — $why} (msg ${id})"
  if spl_lane_instr_secret "$line" || ! spl_lane_instr_hygiene "$line"; then
    line="${from} -> ${to}: ${word} — instruction withheld: see msg ${id}"
  fi
  printf '%s\n' "$line"
}

# spl_lane_instr_secret LINE: 0 when LINE holds a secret-shaped token (a
# private key block, a cloud / chat / git token prefix, a JWT, a keyword =
# value, a long mixed-case token, a hex run longer than a sha).
spl_lane_instr_secret() {
  local l="$1" t nc=0
  [[ "$l" =~ -----BEGIN|PRIVATE\ KEY|private_key ]] && return 0
  [[ "$l" =~ (AKIA|ASIA)[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_|xox[abprs]-|AIza[0-9A-Za-z_-]{30,}|sk-[A-Za-z0-9_-]{16,}|glpat-|ya29\.|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,} ]] && return 0
  shopt -q nocasematch || { nc=1; shopt -s nocasematch; }
  [[ "$l" =~ (password|passwd|secret|token|api[_-]?key|bearer)[\"\']?[[:space:]]*[:=][[:space:]]*[^[:space:]]{6,}|bearer[[:space:]]+[A-Za-z0-9._~+/-]{16,} ]]; t=$?
  (( nc )) && shopt -u nocasematch
  [[ "$t" == 0 ]] && return 0
  while IFS= read -r t; do
    [[ "$t" =~ [A-Z] && "$t" =~ [a-z] && "$t" =~ [0-9] ]] && return 0
  done < <(grep -oE '[A-Za-z0-9_+=-]{32,}' <<<"$l")
  grep -qE '(^|[^0-9a-f])[0-9a-f]{41,}' <<<"$l"
}

# spl_lane_instr_hygiene LINE: 0 when the 10 ci distribution-hygiene Sweep
# step passes on LINE; 1 on a hit and when the sweep cannot run (fail closed).
spl_lane_instr_hygiene() {
  local repo wf d rc
  repo="$(cd "${BASH_SOURCE[0]%/*}/../../../.." 2>/dev/null && pwd)" || return 1
  wf="${SPL_LANE_INSTR_WORKFLOW:-$repo/.github/workflows/10_ci-quality.yml}"
  command -v yq >/dev/null 2>&1 && [[ -f "$wf" ]] || return 1
  d="$(mktemp -d)" || return 1
  if ! yq -r '.jobs."distribution-hygiene".steps[] | select(.name == "Sweep") | .run' "$wf" >"$d/sweep.sh" 2>/dev/null ||
     ! grep -q 'allow_line=' "$d/sweep.sh"; then
    rm -rf "$d"; return 1
  fi
  mkdir -p "$d/t" && ln -s "$repo/csi-spl-iac" "$d/t/csi-spl-iac" && ln -s "$repo/csi-spl-cnf" "$d/t/csi-spl-cnf"
  printf '%s\n' "$1" >"$d/t/line.msg"
  (cd "$d/t" && bash "$d/sweep.sh" >/dev/null 2>&1 </dev/null); rc=$?
  rm -rf "$d"
  return $(( rc != 0 ))
}

# spl_lane_instr_key ROOT ID [BOX] -> the lane's issue key: its
# lifetime/issue (the place step writes it, the lane map is fed from it), else
# the fleet lane map's issue_key of its live row (on BOX when given).
spl_lane_instr_key() {
  local root="$1" id="$2" box="${3:-}" k="" rx='^[A-Z][A-Z0-9]{1,9}-[0-9]{1,7}$'
  [[ -r "$root/$id/lifetime/issue" ]] && k="$(grep -m1 -xE "${rx:1:-1}" "$root/$id/lifetime/issue")"
  if [[ ! "$k" =~ $rx ]]; then
    local -a lm=(bash "${BASH_SOURCE[0]%/*}/../features/spawn-agents/scripts/lane-map.sh" --json)
    # shellcheck disable=SC2206 # a command line, split on purpose
    [[ -n "${SPL_LANE_INSTR_MAP_CMD:-}" ]] && lm=($SPL_LANE_INSTR_MAP_CMD)
    k="$(timeout 60 "${lm[@]}" 2>/dev/null </dev/null | jq -r --arg id "$id" --arg b "$box" \
      '.lanes[]? | select(.agent_id == $id and .state == "live" and ($b == "" or .agent_box == $b)) | .issue_key' 2>/dev/null |
      grep -E "$rx" | sed -n 1p)"
  fi
  [[ "$k" =~ $rx ]] && printf '%s\n' "$k"
}

# spl_lane_instr_log ROOT FROM TO MSG_ID KEY OUTCOME: one TSV row, best effort.
spl_lane_instr_log() {
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$3" "${4:0:8}" "$5" "$6" \
    >>"$1/lane-instr-line.log" 2>/dev/null || true
}

# spl_lane_instr_line_bg FROM TO MSG_ID BODY: spool-send.sh's one call. Picks
# a state-changing instruction to a lane and runs do_spl_lane_instr_line on it
# DETACHED, under a timeout; returns 0 at once whatever happens. Under
# SPOOL_TEST=1 only SPL_LANE_INSTR_CMD runs (no hub).
spl_lane_instr_line_bg() {
  local orc first
  [[ "${SPOOL_SEND_ISSUE_LINE:-1}" != 0 && -n "${3:-}" && "${1%%@*}" != "${2%%@*}" ]] || return 0
  spl_lane_instr_is_lane "$2" || return 0
  spl_lane_instr_word "${4:-}" >/dev/null || return 0
  first="$(spl_lane_instr_first "$4")"
  orc="$(cd "${BASH_SOURCE[0]%/*}/../../.." 2>/dev/null && pwd)" || return 0
  # shellcheck disable=SC2016 # $0 is the inner shell's, on purpose
  local -a cmd=(bash -c 'cd "$0" && exec ./run -a do_spl_lane_instr_line' "$orc")
  # shellcheck disable=SC2206 # a command line, split on purpose
  if [[ -n "${SPL_LANE_INSTR_CMD:-}" ]]; then cmd=($SPL_LANE_INSTR_CMD)
  elif [[ "${SPOOL_TEST:-0}" == 1 ]]; then return 0; fi
  ( LANE_INSTR_FROM="$1" LANE_INSTR_TO="$2" LANE_INSTR_MSG_ID="$3" LANE_INSTR_BODY="$first" DRY_RUN=0 \
      timeout -k 5 "${SPL_LANE_INSTR_TIMEOUT:-180}" "${cmd[@]}" </dev/null >/dev/null 2>&1 & ) 2>/dev/null
  return 0
}
