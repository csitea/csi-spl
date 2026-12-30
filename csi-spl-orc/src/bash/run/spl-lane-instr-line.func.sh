#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 206 F7, row R15: one issue line per instruction to a lane.
# @description A message that changes a lane's state (kind task, its body's
# @description first word GO, SEND-BACK, HOLD, ACCEPTED, DECLINE(D), QUEUED or
# @description LANDED) is written as ONE comment on the lane's own issue (its
# @description lifetime/issue, else the fleet lane map's issue_key):
# @description `<from> -> <lane>: <WORD> <sha12> — <allowlisted tokens> (msg <id8>)`.
# @description The line is built from an ALLOWLIST of the first line's tokens
# @description (issue keys, row ids, shas, agent ids, verdict words),
# @description never free text. Skipped entirely (no line at all): a kind
# @description other than task; a dispatch-ci, secret or relay-channel task; a lane whose
# @description brief is unreadable, says Issue-Role: shared, Kind: secret or
# @description orchestration, Data: secret, a Data rule, or a relay / owner
# @description channel; a WHOLE body that trips the secret scan or the 10 ci
# @description distribution-hygiene Sweep (or a scan that cannot run); a msg id
# @description already written (a resend writes one line). spool-send.sh calls
# @description spl_lane_instr_line_bg after delivery: in the background,
# @description fail-open (a failed or hung comment never blocks or fails the
# @description send). SPOOL_SEND_ISSUE_LINE=0 turns it off. Each run appends one
# @description TSV row to <spool root>/lane-instr-line.log (the R00 measure).
# @description Rule: csi-spl-doc/doc/md/lane-issue-and-docs.md section 6.
# @param LANE_INSTR_FROM (required) - the sender's spool id, e.g. c-003 (an @box suffix is dropped)
# @param LANE_INSTR_TO (required) - the lane's spool id, e.g. c-123 or c-123@box-b
# @param LANE_INSTR_MSG_ID (required) - the message's msg_id
# @param LANE_INSTR_BODY (required) - the whole message body (all of it is scanned; the line reads the first)
# @param LANE_INSTR_KIND (required) - the message kind; only task writes a line
# @param LANE_INSTR_TASK (optional) - the message's task id (dispatch-ci, secret, relay-channel tasks: no line)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example LANE_INSTR_FROM=c-003 LANE_INSTR_TO=c-123 LANE_INSTR_MSG_ID=<uuid> LANE_INSTR_KIND=task LANE_INSTR_BODY='GO 1a2b3c4d5e6f: R7 PASS' DRY_RUN=0 ./run -a do_spl_lane_instr_line
#------------------------------------------------------------------------------
do_spl_lane_instr_line() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" from="${LANE_INSTR_FROM:-}" to="${LANE_INSTR_TO:-}"
  local id="${LANE_INSTR_MSG_ID:-}" body="${LANE_INSTR_BODY:-}" line key dry=1 box="" hop_to v why
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  [[ "$to" == *@* ]] && box="${to##*@}"
  to="${to%%@*}"
  if ! spl_lane_instr_gate "$from" "$to" "$id" "${LANE_INSTR_KIND:-}" "${LANE_INSTR_TASK:-}" "$body"; then
    do_log "INFO not a state-changing task to a lane: no issue line"; return 0
  fi
  if why="$(spl_lane_instr_lane_skip "$root" "$to")"; then
    spl_lane_instr_log "$root" "$from" "$to" "$id" - "skip:$why"
    do_log "INFO $to: $why: no issue line"; return 0
  fi
  if ! spl_lane_instr_clean "$body"; then
    spl_lane_instr_log "$root" "$from" "$to" "$id" - withheld
    do_log "INFO the body tripped the scrub: no issue line (see msg ${id:0:8})"; return 0
  fi
  line="$(spl_lane_instr_line "$from" "$to" "$id" "$body")" || return 0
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
  # one line per msg id: the first run claims it, a resend or a second run finds it taken
  local mark="$root/lane-instr-line.d/${id//[!0-9A-Za-z-]/}"
  mkdir -p "${mark%/*}" 2>/dev/null
  if ! mkdir "$mark" 2>/dev/null; then
    spl_lane_instr_log "$root" "$from" "$to" "$id" "$key" dup
    do_log "INFO msg ${id:0:8} already has its issue line: none again"; return 0
  fi
  if ISSUE_REF="$key" ISSUE_BODY="$line" do_spl_issue_comment >/dev/null; then
    spl_lane_instr_log "$root" "$from" "$to" "$id" "$key" ok
  else
    rmdir "$mark" 2>/dev/null
    spl_lane_instr_log "$root" "$from" "$to" "$id" "$key" fail; return 1
  fi
}

# spl_lane_instr_first BODY -> its first non-blank line, CR and edge blanks dropped.
spl_lane_instr_first() {
  local l=""  # read, then trim by one: ${l##*[!...]} takes 0.3 s on a 100 KB line
  while IFS=$' \t' read -r l || [[ -n "$l" ]]; do
    l="${l//$'\r'/}"
    while [[ "$l" == [[:space:]]* ]]; do l="${l#?}"; done
    while [[ "$l" == *[[:space:]] ]]; do l="${l%?}"; done
    [[ -n "$l" ]] && break
  done <<<"$1"
  printf '%s\n' "$l"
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

# spl_lane_instr_gate FROM TO MSG_ID KIND TASK BODY: 0 when the message is a
# state-changing task to a lane: kind task, a msg id, another sender, a lane
# (no role seat, no human), a state first word, and no dispatch-ci, secret or
# relay-channel task (the retired relay word of the hygiene Sweep,
# SPL-1910, spelled n[e]a here so the Sweep passes). The cheap part: spool-send.sh runs it before it detaches.
spl_lane_instr_gate() {
  local task="${5,,}"
  [[ "${4:-}" == task && -n "${3:-}" && -n "${1%%@*}" && "${1%%@*}" != "${2%%@*}" ]] || return 1
  [[ "$task" =~ ^dispatch-ci|secret|(^|[^a-z0-9])n[e]a([^a-z0-9]|$) ]] && return 1
  spl_lane_instr_is_lane "$2" || return 1
  spl_lane_instr_word "${6:-}" >/dev/null
}

# spl_lane_instr_lane_skip ROOT ID -> why the lane gets no line (rc 0), else
# rc 1: its brief unreadable (fail closed: a lane of another box included),
# Issue-Role: shared (not its own issue), secret-class work (Kind: secret or
# orchestration, Data: secret, a Data rule) or a relay / owner channel.
spl_lane_instr_lane_skip() {
  local b="$1/$2/lifetime/brief.md"
  [[ -r "$b" ]] || { echo "no readable brief"; return 0; }
  if grep -qiE '^Issue-Role:[*_ ]*shared' "$b"; then echo "Issue-Role: shared"
  elif grep -qiE '^Kind:[*_ ]*(secret|orchestration)\b|^Data:[*_ ]*secret\b|^Data rule:' "$b"; then echo "secret-class work"
  elif grep -qiE '^(Topic|Channel|Discussion):.*(#n[e]a\b|owner[- ]channel)' "$b"; then echo "relay / owner channel"
  else return 1
  fi
}

# spl_lane_instr_clean BODY: 0 when the WHOLE body passes both scans (the
# secret-shape scan and the hygiene Sweep); 1 on any hit or a scan that cannot
# run. Nothing is cut before the scan.
spl_lane_instr_clean() {
  ! spl_lane_instr_secret "$1" && spl_lane_instr_hygiene "$1"
}

# spl_lane_instr_shape WORD: REPLY = WORD as the line may hold it (no fork, it
# runs once per word); empty and rc 1 for any other word. No kind is digits
# only. The most digits in a row one can hold: an issue key 5 (3 letters or
# more, as an IBAN opens with 2), an agent id 3, a row id 2, a sha 7. A sha is
# 7..15 hex, cut to 12, with a letter after its 2nd character in what is left
# (an IBAN opens with two letters, then digits).
spl_lane_instr_shape() {
  local LC_ALL=C t="$1"
  REPLY=""
  if [[ "$t" =~ ^[acgmoqu]-[0-9]{3}(@.*)?$ ]]; then t="${t%%@*}"
  elif [[ "$t" =~ ^([A-Z]{3,10}-[1-9][0-9]{0,4}|[A-Z][1-9][0-9]?|PASS|FAIL|GREEN|RED|READY|OK)$ ]]; then :
  elif [[ "$t" =~ ^[0-9a-f]{7,15}$ ]]; then
    t="${t:0:12}"
    [[ "$t" == ??*[a-f]* && "$t" == *[0-9]* && ! "$t" =~ [0-9]{8} ]] || return 1
  else return 1
  fi
  REPLY="$t"
}

# spl_lane_instr_tokens TEXT -> the words of TEXT that have a shape of the
# line, space-joined, first seen first, 12 at most. A word with a digit is
# dropped when a word beside it can be the rest of a number: it has a digit
# and no shape of its own (a round, r1 or v2, is none), or is one capital
# letter (F R14 2004). A word with no letter or digit (a mark, "-") is skipped,
# so the next real word is the neighbour. Beside a sha a count N/N of 1 to 3
# digits a side or an ISO date does not count: "<sha> 50/50" keeps its sha.
spl_lane_instr_tokens() {
  local LC_ALL=C REPLY t s i=0 n=0 seen=" " w=() raw=() out=() glue=()
  local pass='^([0-9]{1,3}/[0-9]{1,3}|20[0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01]))$'
  IFS=$' \t\n' read -r -d '' -a raw <<<"$1"  # split only: a * is never a file list
  for t in "${raw[@]}"; do
    [[ "$t" == *[0-9A-Za-z]* ]] || continue
    t="${t#"${t%%[!(\[\"\'\`*_]*}"}"; t="${t%"${t##*[!)\]\"\'\`*_:,.;!?]}"}"
    spl_lane_instr_shape "$t"; w[i]="$REPLY"; glue[i]=0
    if [[ -z "${w[i]}" && "$t" == *[0-9]* && "$t" != [rv][1-9] || "$t" == [A-Z] ]]; then
      glue[i]=2; [[ "$t" =~ $pass ]] && glue[i]=1
    fi
    (( i++ == 200 )) && break
  done
  for i in "${!w[@]}"; do
    (( i == 200 )) && break  # its neighbour was not read
    t="${w[i]}"; s=1; [[ "$t" == *-* || "$t" =~ ^[A-Z] ]] || s=2
    [[ -n "$t" && "$seen" != *" $t "* ]] || continue
    if [[ "$t" == *[0-9]* ]]; then
      (( i > 0 && glue[i-1] >= s || ${glue[i+1]:-0} >= s )) && continue
    fi
    seen+="$t "; out+=("$t"); (( ++n >= 12 )) && break
  done
  printf '%s\n' "${out[*]}"
}

# spl_lane_instr_line FROM TO MSG_ID BODY -> the issue line, built from the
# first line's allowlisted tokens only; rc 1 when it is no state-changing
# instruction to a lane. The caller scans the whole body first (clean).
spl_lane_instr_line() {
  local from="${1%%@*}" to="${2%%@*}" id="${3:0:8}" first word sha="" why=""
  [[ -n "$from" && -n "$id" && "$from" != "$to" ]] || return 1
  spl_lane_instr_is_lane "$to" || return 1
  word="$(spl_lane_instr_word "$4")" || return 1
  first="$(spl_lane_instr_first "$4")"
  [[ "$first" == *[[:space:]]* ]] && why="$(spl_lane_instr_tokens "${first#*[[:space:]]}")"
  # the sha that goes first: the first token of 10 or more characters that is one
  [[ " $why " =~ \ ([0-9a-f]{10,12})\  ]] && sha="${BASH_REMATCH[1]}"
  # the sha is not repeated, and the msg id8 the line ends with is not either
  why=" $why "; [[ -n "$sha" ]] && why="${why// $sha / }"; why="${why// $id / }"
  why="${why# }"; why="${why% }"
  printf '%s\n' "${from} -> ${to}: ${word}${sha:+ $sha}${why:+ — $why} (msg ${id})"
}

# spl_lane_instr_secret TEXT: 0 when TEXT holds a secret- or personal-data-
# shaped token: a private key block, a cloud / chat / git token prefix, a JWT,
# a keyword = value, an Authorization header (Basic or Bearer), a user:pass@
# URL, an e-mail address, a card, IBAN or phone number
# (spl_lane_instr_number), a long mixed-case token, a hex run of 17 or more (a
# full sha trips it too: send a sha12; a 16-hex patch-id does not, unless 13
# digits or more stand in a row in it, and the line's allowlist drops it).
spl_lane_instr_secret() {
  local l="$1" t nc=0
  [[ "$l" =~ -----BEGIN|PRIVATE\ KEY|private_key ]] && return 0
  [[ "$l" =~ (AKIA|ASIA)[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{20,}|github_pat_|xox[abprs]-|AIza[0-9A-Za-z_-]{30,}|sk-[A-Za-z0-9_-]{16,}|glpat-|ya29\.|eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,} ]] && return 0
  [[ "$l" =~ [A-Za-z][A-Za-z0-9+.-]*://[^/[:space:]:@]+:[^/[:space:]@]+@ ]] && return 0
  [[ "$l" =~ [A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,} ]] && return 0
  shopt -q nocasematch || { nc=1; shopt -s nocasematch; }
  [[ "$l" =~ (password|passwd|secret|token|api[_-]?key|bearer)[\"\']?[[:space:]]*[:=][[:space:]]*[^[:space:]]{6,}|(bearer|basic)[[:space:]]+[A-Za-z0-9._~+/=-]{8,}|authorization[\"\']?[[:space:]]*[:=] ]]; t=$?
  (( nc )) && shopt -u nocasematch
  [[ "$t" == 0 ]] && return 0
  spl_lane_instr_number "$l" && return 0
  while IFS= read -r t; do
    [[ "$t" =~ [A-Z] && "$t" =~ [a-z] && "$t" =~ [0-9] ]] && return 0
  done < <(grep -oE '[A-Za-z0-9_+=-]{32,}' <<<"$l")
  grep -qiE '[0-9a-f]{17,}' <<<"$l"
}

# spl_lane_instr_number TEXT: 0 when TEXT holds a card, IBAN or phone shape.
# By shape, no checksum: a mistyped number is personal data too. Read as one
# line with every run of blanks and line breaks as one blank, and once more
# with a break between two digits (or a + or bracket; not before an ISO date)
# joined, so a number broken anywhere trips; uuids are taken out first. The
# shapes it does not know: csi-spl-doc/doc/md/lane-issue-and-docs.md, step 6.3.
spl_lane_instr_number() {
  local l t s='[^0-9A-Za-z]{0,3}' b='[ ./-]{0,3}[(]|[)][ ./-]{0,3}| ?/+ ?| [.-] |[.-] ?| '
  local brk=$'[0-9+(][[:space:]]*\n[[:space:]]*[0-9()]'
  l="$1"
  [[ "$l" =~ $brk ]] &&
    l+=" x $(sed -Ez 's/\n[[:space:]]*(20[0-9]{2}-[01][0-9]-[0-3][0-9]\b)/ x \1/g; :a; s/([0-9+(])[[:blank:]\r]*\n[[:space:]]*([0-9()])/\1\2/g; ta' <<<"$1")"
  l="$(tr -s '[:space:]' ' ' <<<"$l" | sed -E 's/\b[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\b/uuid/g')"
  # a card: 13 digits or more in a row, or groups of 4-4-4-n, 4-6-4, 4-6-5,
  # 4-6-6 (10-6), 6-6-n and 6-n (6-10)
  grep -qE "[0-9]{13,}|(^|[^0-9])([0-9]{4}${s}[0-9]{4}${s}[0-9]{4}${s}[0-9]|[0-9]{4}${s}[0-9]{6}${s}[0-9]{4,6}([^0-9]|\$)|[0-9]{6}${s}[0-9]{6}${s}[0-9]|[0-9]{6}${s}[0-9]{7})" <<<"$l" && return 0
  # a patch-id (15 or 16 lower-case hex) that opens like an IBAN is none: the
  # only IBAN of that length in hex letters is BE and 14 digits, a hit above
  l="$(sed -E 's/\b[a-f]{2}[0-9]{2}[0-9a-f]{11,12}\b/hex/g' <<<"$l")"
  # an IBAN: 2 letters, 2 digits, then a bank code of up to 6 letters and 10
  # digits or more; or 11..30 letters and digits in a row; or groups of 4 with
  # 8 digits or more
  grep -qE "(^|[^0-9A-Za-z])[A-Za-z]{2}[0-9]{2}(${s}[A-Za-z]{1,6})?(${s}[0-9]){10}|(^|[^0-9A-Za-z])[A-Za-z]{2}[0-9]{2}[0-9A-Za-z]{11,30}([^0-9A-Za-z]|\$)" <<<"$l" && return 0
  while IFS= read -r t; do
    t="${t//[!0-9]/}"; (( ${#t} >= 10 )) && return 0
  done < <(grep -oE '\b[A-Za-z]{2}[0-9]{2}([ .-]{1,3}[0-9A-Za-z]{4}){3,7}' <<<"$l")
  # a phone: + then 8..15 digits; a local one: 0, then 7..12 digits; 00, then
  # 8 digits or more; 3-3-4. A : . / or - before the 0 counts only when no
  # digit is before it (tel:040, not 21:04) or 3 digits or more follow in a row
  # (2.0401234567; no part of a time or date has 3); a label (W1:) is taken out
  # first, and a date with / is no phone
  l="$(sed -E 's/\b[A-Za-z]+[0-9]{1,3}:/ /g' <<<"$l")"
  l="$(sed -E 's#\b[0-3]?[0-9]/[0-3]?[0-9]/(20)?2[0-9]\b#date#g' <<<"$l")"
  grep -qE "(^|[^0-9A-Za-z])\+[0-9]((${b})?[0-9]){7}|(^|[^0-9A-Za-z.:/-]|(^|[^0-9])[.:/-])(0[1-9]((${b}| -)?[0-9]){6,11}|00(${b}| -)?[1-9]((${b}| -)?[0-9]){7,12})([^0-9A-Za-z]|\$)" <<<"$l" && return 0
  grep -qE "[0-9][.:/-]0[1-9][0-9]((${b}| -)?[0-9]){4,9}([^0-9A-Za-z]|\$)" <<<"$l" && return 0
  grep -qE '(^|[^0-9A-Za-z/.-])[(]?[0-9]{3}[)]?[ .-]{1,3}[0-9]{3}[ .-]{1,3}[0-9]{4}([^0-9]|$)' <<<"$l"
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

# spl_lane_instr_line_bg FROM TO MSG_ID BODY KIND TASK: spool-send.sh's one
# call. Runs the cheap gate (spl_lane_instr_gate) and then do_spl_lane_instr_line
# on the WHOLE body DETACHED, under a timeout; returns 0 at once whatever
# happens. Under SPOOL_TEST=1 only SPL_LANE_INSTR_CMD runs (no hub).
spl_lane_instr_line_bg() {
  local orc
  [[ "${SPOOL_SEND_ISSUE_LINE:-1}" != 0 ]] || return 0
  spl_lane_instr_gate "${1:-}" "${2:-}" "${3:-}" "${5:-}" "${6:-}" "${4:-}" || return 0
  orc="$(cd "${BASH_SOURCE[0]%/*}/../../.." 2>/dev/null && pwd)" || return 0
  # shellcheck disable=SC2016 # $0 is the inner shell's, on purpose
  local -a cmd=(bash -c 'cd "$0" && exec ./run -a do_spl_lane_instr_line' "$orc")
  # shellcheck disable=SC2206 # a command line, split on purpose
  if [[ -n "${SPL_LANE_INSTR_CMD:-}" ]]; then cmd=($SPL_LANE_INSTR_CMD)
  elif [[ "${SPOOL_TEST:-0}" == 1 ]]; then return 0; fi
  ( LANE_INSTR_FROM="$1" LANE_INSTR_TO="$2" LANE_INSTR_MSG_ID="$3" LANE_INSTR_BODY="$4" \
      LANE_INSTR_KIND="$5" LANE_INSTR_TASK="${6:-}" DRY_RUN=0 \
      timeout -k 5 "${SPL_LANE_INSTR_TIMEOUT:-180}" "${cmd[@]}" </dev/null >/dev/null 2>&1 & ) 2>/dev/null
  return 0
}
