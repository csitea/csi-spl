#!/bin/bash
# the desk path (spl_desk_dir) follows the desk user, also when sourced on its own
declare -F spl_desk_dir >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/spl-cloud-cnf.func.sh"
declare -F spl_desk_action_hop_to >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/spl-desk-moved.func.sh"

# spl_desk_issue <op> <spool issue args...>: the shared leg of the desk issue
# actions (specs/039 FR-008, issues-v1 §6). A seated desk agent files and
# advances its work as issues: `spool issue <op> --as <agent> ...` through the
# desk box's own spool, whose hub session the box key signs. Validates the
# desk ids, honours DRY_RUN (default 1: says what it would do, calls nothing),
# prints one JSON line {env, tenant, box, agent, op, result}.
spl_desk_issue() {
  local op="$1"; shift
  do_require_bin python3 yq || return 1
  do_spl_desk_cnf || return 1
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  local hub d
  hub="$SPL_HUB_URL"
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  if (( dry )); then
    do_log "INFO DRY_RUN would: spool issue $op --as $agent $* (box $box, tenant $tenant, $hub)"
    [[ -d "$d/spool/$agent" ]] || do_log "INFO DRY_RUN there is no desk for $agent on $box in $tenant yet ($d): do_spl_desk_up seats one"
    do_log "OK DRY_RUN nothing was sent. Re-run with DRY_RUN=0."
    return 0
  fi
  spl_desk_issue_run "$op" "$@"
}

# spl_desk_issue_once: resolve the desk cnf and the host spool once in this
# shell. do_spl_cloud_cnf replaces $SPL_STATE_DIR/<env>.env.yaml through a temp
# named with $$, and every background job of one script shares that pid, so a
# second call from the archive pool deletes the first temp before its mv.
spl_desk_issue_once() {
  [[ "${SPL_DESK_ISSUE_READY:-}" == 1 ]] && return 0
  do_require_bin python3 yq || return 1
  do_spl_desk_cnf || return 1
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  local d
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  [[ -d "$d/spool/$agent" ]] || { do_log "FATAL no desk for $agent on $box in $tenant: run do_spl_desk_up first ($d)"; return 1; }
  spl_host_spool || return 1
  SPL_DESK_ISSUE_READY=1
}

# spl_desk_issue_run <op> <args>: the hub call, ignoring DRY_RUN. A list is a
# read, so do_spl_issue_archive uses this to count keys while DRY_RUN=1.
# Stdout is the one JSON line and nothing else: callers redirect it to a file
# and parse it, so every log line here goes to stderr. A lane tree's
# "WARN keeping <spool>" from spl_host_spool used to lead the document and
# do_spl_issue_needs_owner died in json.load (SPL-2502).
spl_desk_issue_run() {
  local op="$1"; shift
  if [[ "$op" == list ]] && spl_desk_issue_hop_user; then
    spl_desk_issue_list_hop "$@"; return $?
  fi
  spl_desk_issue_once >&2 || return 1
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}"
  spl_desk_validate "$tenant" "$box" "$agent" >&2 || return 1
  local hub d
  hub="$SPL_HUB_URL"
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  [[ -d "$d/spool/$agent" ]] || { do_log "FATAL no desk for $agent on $box in $tenant: run do_spl_desk_up first ($d)" >&2; return 1; }
  local out rc=0
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- issue "$op" --as "$agent" "$@" 2>&1)" || rc=$?
  if (( rc != 0 )); then
    do_log "FATAL spool issue $op as $agent: $out" >&2
    return 1
  fi
  # The list of every issue is one JSON document. Passing it as an argv
  # blows past the kernel's argument limit once a tenant holds the git-spec
  # (measured: python3 "Argument list too long" on the prd t1 list).
  local raw prc=0
  raw="$(mktemp)"
  printf '%s' "$out" >"$raw"
  python3 - "$ENV" "$tenant" "$box" "$agent" "$op" "$raw" <<'EOF_PY' || prc=$?
import json, sys
env, tenant, box, agent, op, path = sys.argv[1:]
out = open(path, encoding="utf-8").read()
try:
    out = json.loads(out)
except ValueError:
    pass
print(json.dumps({"env": env, "tenant": tenant, "box": box, "agent": agent, "op": op, "result": out}, sort_keys=True))
EOF_PY
  rm -f "$raw"
  return $prc
}

# spl_desk_issue_hop_user: 0 when this shell's desk lives under another
# user's root (spl_desk_action_hop_to), that user in SPL_DESK_ISSUE_HOP_TO;
# 1 when the read runs here. Asked once per env, workspace and desk id. Why
# (SPL-5465): sat's night crons run as the crontab user, whose t1 root has no
# seats; their issue reads said "FATAL no desk for" every night since
# 2026-11-10 (zombie-topics, reflection section 3), the agent user read them.
spl_desk_issue_hop_user() {
  [[ "${SPL_DESK_ISSUE_READY:-}" == 1 ]] && return 1
  local key="${ENV:-}/${TENANT_ID:-}/${DESK_BOX:-}"
  if [[ "${SPL_DESK_ISSUE_HOP_KEY:-}" != "$key" ]]; then
    do_spl_desk_cnf >&2 || return 1
    SPL_DESK_ISSUE_HOP_TO="$(spl_desk_action_hop_to "${TENANT_ID:-}" "${DESK_BOX:-$(spl_desk_box_default)}")" || SPL_DESK_ISSUE_HOP_TO=""
    SPL_DESK_ISSUE_HOP_KEY="$key"
  fi
  [[ -n "$SPL_DESK_ISSUE_HOP_TO" ]]
}

# spl_desk_issue_list_hop <list flags>: one `spool issue list` page read as
# SPL_DESK_ISSUE_HOP_TO (do_spl_issue_list with SPL_ISSUE_RAW_ARGS); stdout is
# its one JSON line, as spl_desk_issue_run prints it. Reads only: a write
# never hops from here.
spl_desk_issue_list_hop() {
  local a out rc=0 box="${DESK_BOX:-$(spl_desk_box_default)}"
  for a in "$@"; do
    [[ "$a" != *$'\n'* ]] || { do_log "FATAL spool issue list: a flag holds a newline, it cannot hop to $SPL_DESK_ISSUE_HOP_TO" >&2; return 1; }
  done
  out="$(SPL_ISSUE_RAW_ARGS="$(printf '%s\n' "$@")" DRY_RUN=0 \
    spl_desk_action_hop do_spl_issue_list "$SPL_DESK_ISSUE_HOP_TO" "${TENANT_ID:-}" "$box" "${DESK_AGENT:-}" SPL_ISSUE_RAW_ARGS)" || rc=$?
  (( rc == 0 )) || { do_log "FATAL spool issue list as $SPL_DESK_ISSUE_HOP_TO: rc $rc" >&2; return "$rc"; }
  out="$(grep '^{' <<<"$out" | tail -1)"
  [[ -n "$out" ]] || { do_log "FATAL spool issue list as $SPL_DESK_ISSUE_HOP_TO: no JSON line" >&2; return 1; }
  printf '%s\n' "$out"
}

# spl_issue_field_args: the create / update flags for every ISSUE_* variable
# that is SET (an empty value clears on update), each flag and value
# NUL-terminated: read it with `mapfile -d '' -t`. A newline-delimited stream
# split a multi-line ISSUE_DESCRIPTION into several argv words and spool's flag
# parser dropped every flag after it (SPL-1130). `create` adds
# ISSUE_DISCUSSIONS as --discussions: the hub links them at create only.
# The five attributes go to their own fields (spec 135 section 14, P2-05a),
# never into the description; ISSUE_TYPE_PRIO as its type alone. A blank one
# is not sent on create: it would clear the line the description carries.
spl_issue_field_args() {
  local v flag val op="${1:-}" extra=""
  [[ "$op" == create ]] && extra=DISCUSSIONS:discussions
  for v in TITLE:title DESCRIPTION:description STATUS:status PRIORITY:priority LEVEL:level \
           ASSIGNEE:assignee LABELS:labels DEADLINE:deadline PARENT:parent EPIC:epic KIND:kind DESCRIPTION_FILE:description-file $extra; do
    flag="${v#*:}"; v="ISSUE_${v%%:*}"
    [[ -n "${!v+x}" ]] && printf -- '--%s\0%s\0' "$flag" "${!v}"
  done
  for v in CONTEXT:context SCOPE:scope ACCEPTANCE:acceptance ANCHOR:anchor TYPE_PRIO:type; do
    flag="${v#*:}"; v="ISSUE_${v%%:*}"
    [[ -n "${!v+x}" ]] || continue
    val="${!v}"
    [[ "$op" == create && -z "${val//[[:space:]]/}" ]] && continue
    [[ "$flag" == type ]] && val="$(spl_issue_type_word "$val")"
    printf -- '--%s\0%s\0' "$flag" "$val"
  done
  return 0
}

# spl_issue_type_word <Type & Priority value>: its type, `Bug` of `Bug, prio 2`
# (the hub's issueTypeRe ends the word the same way); `to be defined` whole.
spl_issue_type_word() {
  local t="${1#"${1%%[![:space:]]*}"}"
  [[ "$t" =~ ^to\ be\ defined[[:space:]]*$ ]] && t='to be defined' || t="${t%%[[:space:],;:.(]*}"
  printf '%s' "$t"
}

# spl_issue_status_alias STATUS -> STATUS with each paused, in a comma list
# too, as onhold: paused is onhold's alias, never stored (SPL-6895, owner msg
# 58b65193), so a box whose spool binary predates the alias sends onhold.
spl_issue_status_alias() {
  local IFS=, s out=()
  for s in $1; do [[ "$s" == paused ]] && s=onhold; out+=("$s"); done
  printf '%s' "${out[*]}"
}

# spl_issue_check_fields: the shape checks the hub would refuse anyway, so a
# typo fails here with the variable's name.
spl_issue_check_fields() {
  [[ -z "${ISSUE_STATUS:-}" ]] || ISSUE_STATUS="$(spl_issue_status_alias "$ISSUE_STATUS")"
  # rdb 0055: the owner's statuses; the first set's names still map (backlog -> eval, ...)
  [[ -z "${ISSUE_STATUS:-}" || "$ISSUE_STATUS" =~ ^(eval|todo|wip|diss|blocked|onhold|qas|done|backlog|in_progress|in_review|canceled)$ ]] ||
    { do_log "FATAL ISSUE_STATUS must be eval, todo, wip, diss, blocked, onhold (alias paused), qas or done (01-eval .. 09-done), got: '$ISSUE_STATUS'"; return 1; }
  [[ -z "${ISSUE_PRIORITY:-}" || "$ISSUE_PRIORITY" =~ ^[1-5]$ ]] ||
    { do_log "FATAL ISSUE_PRIORITY (prio) must be 1 (highest) .. 5 (lowest), got: '$ISSUE_PRIORITY'"; return 1; }
  # rdb 0056: level is the tree's (1 epic / feature, 2 issue, 3 subtask); the hub derives it
  [[ -z "${ISSUE_LEVEL:-}" || "$ISSUE_LEVEL" =~ ^[1-3]$ ]] ||
    { do_log "FATAL ISSUE_LEVEL must be 1 (epic / feature), 2 (issue) or 3 (subtask), got: '$ISSUE_LEVEL'"; return 1; }
  [[ -z "${ISSUE_KIND:-}" || "$ISSUE_KIND" =~ ^(epic|feature|issue)$ ]] ||
    { do_log "FATAL ISSUE_KIND must be epic, feature or issue, got: '$ISSUE_KIND'"; return 1; }
  [[ -z "${ISSUE_EPIC:-}" || "$ISSUE_EPIC" =~ ^([A-Za-z][A-Za-z0-9]{0,9}-)?[1-9][0-9]*$ ]] ||
    { do_log "FATAL ISSUE_EPIC must be an epic's key like SPL-17, got: '$ISSUE_EPIC'"; return 1; }
  local t="${ISSUE_TYPE_PRIO:-}"
  [[ -z "${t//[[:space:]]/}" || "$(spl_issue_type_word "$t")" =~ ^(Feature|Bug|Chore|to\ be\ defined)$ ]] ||
    { do_log "FATAL ISSUE_TYPE_PRIO must start with Feature, Bug or Chore, in that spelling, got: '$t'"; return 1; }
  [[ -z "${ISSUE_DESCRIPTION_FILE:-}" || -r "$ISSUE_DESCRIPTION_FILE" ]] ||
    { do_log "FATAL ISSUE_DESCRIPTION_FILE is not a readable file: '$ISSUE_DESCRIPTION_FILE'"; return 1; }
  return 0
}

# spl_issue_check_discussions: a create links at least one discussion, or the
# hub refuses it (discussion_required, SPL-1593). ISSUE_DISCUSSIONS names them:
# topic uuids or /t/<id> links, comma separated. A /t/<id> link in the
# description stands in for it, as the hub reads one when the list is absent.
spl_issue_check_discussions() {
  local d
  if [[ -n "${ISSUE_DISCUSSIONS+x}" ]]; then
    for d in ${ISSUE_DISCUSSIONS//,/ }; do
      [[ "$d" =~ ^(.*/)?t/[0-9A-Za-z-]+$ || "$d" =~ ^[0-9A-Za-z-]{8,}$ ]] ||
        { do_log "FATAL ISSUE_DISCUSSIONS must be topic ids or /t/<id> links, comma separated, got: '$d'"; return 1; }
    done
    [[ -n "${ISSUE_DISCUSSIONS//[[:space:],]/}" ]] && return 0
  elif [[ "${ISSUE_DESCRIPTION:-}" =~ /t/[0-9A-Za-z-]+ ]] ||
       { [[ -r "${ISSUE_DESCRIPTION_FILE:-}" ]] && grep -qE '/t/[0-9A-Za-z-]+' "$ISSUE_DESCRIPTION_FILE"; }; then
    return 0
  fi
  do_log "FATAL ISSUE_DISCUSSIONS must name the discussion the issue links (topic id or /t/<id>, comma separated): the hub refuses an issue with none (discussion_required)"
  return 1
}

# spl_issue_qas_guard <create|update>: qas holds only a review a human asked
# for, nothing automatic enters it (spec 135 Q7, owner HUM-10 msg 910b14c9).
# ISSUE_STATUS=qas (or its first-set name in_review) needs ISSUE_QAS_ASKED_BY:
# who asked, or the message that did (HUM-10, msg 910b14c9). An update of an
# issue already in qas enters nothing (do_spl_issue_needs_owner re-sends its
# status) and passes; that read is made only when DRY_RUN=0.
spl_issue_qas_guard() {
  [[ "${ISSUE_STATUS:-}" == qas || "${ISSUE_STATUS:-}" == in_review ]] || return 0
  local asked="${ISSUE_QAS_ASKED_BY:-}" cur
  if [[ -n "${asked//[[:space:]]/}" ]]; then
    [[ "$asked" != *$'\n'* ]] || { do_log "FATAL ISSUE_QAS_ASKED_BY must be ONE line"; return 1; }
    do_log "INFO ${ISSUE_REF:-the new issue} -> qas: a review asked by $asked"
    return 0
  fi
  if [[ "$1" == update && "${DRY_RUN:-1}" == 0 ]]; then
    cur="$(spl_desk_issue_run get --ref "$ISSUE_REF" | python3 -c 'import json, sys
lines = sys.stdin.read().strip().splitlines()
d = json.loads(lines[-1]) if lines else {}
print(((d.get("result") or {}).get("issue") or {}).get("status") or "")')" || return 1
    [[ "$cur" == qas ]] && return 0
  fi
  do_log "FATAL qas holds only a review a human asked for (spec 135 Q7): set ISSUE_QAS_ASKED_BY=<HUM-n or the msg id that asked>, or use the status the work has (done when it lands)"
  return 1
}

# spl_issue_check_ref: ISSUE_REF is an issue key.
spl_issue_check_ref() {
  [[ "${ISSUE_REF:-}" =~ ^([A-Za-z][A-Za-z0-9]{0,9}-)?[1-9][0-9]*$ ]] ||
    { do_log "FATAL ISSUE_REF must be an issue key like SPL-12, got: '${ISSUE_REF:-}'"; return 1; }
}
