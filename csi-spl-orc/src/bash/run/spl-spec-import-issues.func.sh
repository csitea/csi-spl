#!/bin/bash
#------------------------------------------------------------------------------
# @description Import git-spec task entries into Issues (SPL-76). One issue per
# @description entry in csi-spl-doc/specs/NNN-*/tasks.md (a cases.tsv register
# @description when that spec has no tasks.md). Title "[NNN <id>] <first
# @description sentence>". Parent is the existing epic titled "Spec NNN - ..."
# @description (never a new epic). Label task, or bug when the entry is a fix
# @description or defect. An indented checklist under a task is a subtask:
# @description its parent is the task issue while the hub still allows that,
# @description and the spec epic once the hub requires every parent to be an
# @description epic. Idempotent on the "[NNN <id>]" prefix: an existing issue
# @description is updated, a second run creates nothing. Dry run unless
# @description DRY_RUN=0. A dry run still lists issues (read-only) so the
# @description report can say would-create and would-update.
# @description SPEC_IMPORT_DOCS=1 also files each spec's other documents
# @description (spec.md, plan.md, research, contracts, checklists ...) as
# @description "doc" issues under its epic, split in parts when long, and
# @description writes the epic's description as their index: issue comments
# @description expire with channel retention, a description does not.
# @description A spec whose spec.md pins its epic ('Epic SPL-n') and whose epic
# @description the hub auto-closed (SPL-1729) gets it reopened, never a second
# @description one (SPL-3060); a dry run says it would.
# @description SPEC_IMPORT_PLAN=<file> SPEC_IMPORT_PLAN_TABLE=<heading> files
# @description a signed plan's table instead (spec 153 3.22.5, row Q12): one
# @description issue per row, status eval, under the plan's 'Epic:' line,
# @description linking its 'Topic:' line (else ISSUE_DISCUSSIONS). A row that
# @description names an SPL-n is not filed; an existing [NNN <row>] issue is
# @description left as it is, so a second run files none. A plan with no epic
# @description or no discussion is refused. The planner runs it as the last
# @description step of signing (csi-spl-doc/doc/md/lane-issue-and-docs.md 0.4).
# @param ENV - needed on a live run: dev or prd
# @param TENANT_ID - needed on a live run
# @param DESK_AGENT - needed on a live run: the seated agent id
# @param ISSUE_DISCUSSIONS - needed on a live run that creates: the topic(s) every issue it creates links (do_spl_issue_create; the hub refuses an issue with none)
# @param SPEC_DIR (optional) - specs root; default $APP_PATH/csi-spl-doc/specs
# @param SPEC_IMPORT_SPECS (optional) - comma list of NNN to limit the run
# @param SPEC_IMPORT_LABELS (optional) - comma list of extra labels put on every
# @param SPEC_IMPORT_LABELS   issue this import creates or updates (e.g. security)
# @param SPEC_IMPORT_CREATE_EPIC (optional) - 1 creates a 'Spec NNN - <heading>'
# @param SPEC_IMPORT_CREATE_EPIC   epic for any of this plan's specs that lacks
# @param SPEC_IMPORT_CREATE_EPIC   one (live run only); default 0 leaves it MISSING
# @param SPEC_IMPORT_DOCS (optional) - 1 also imports the spec documents (above);
# @param SPEC_IMPORT_DOCS   with SPEC_IMPORT_CREATE_EPIC=1 a doc-only spec gets its epic
# @param SPEC_IMPORT_REDACT (optional) - comma list of words (a user, a name) replaced
# @param SPEC_IMPORT_REDACT   by <REDACTED>; a first.last@ address always becomes <EMAIL>
# @param SPEC_IMPORT_LIMIT (optional) - max writes this run (0 = all)
# @param SPEC_IMPORT_INTERVAL (optional) - seconds between writes, default 0.25
# @param SPEC_IMPORT_OUT (optional) - where the markdown report is written.
# @param SPEC_IMPORT_OUT   Unset, the report is copied out of the work directory
# @param SPEC_IMPORT_OUT   before return, so the logged path still exists
# @param SPEC_IMPORT_OFFLINE (optional) - 1 parses and prints only; no hub
# @param SPEC_IMPORT_PLAN (optional) - a signed plan file: file its table's rows instead of the spec tree
# @param SPEC_IMPORT_PLAN_TABLE (optional) - with SPEC_IMPORT_PLAN: text of the heading the table sits under, e.g. 'The rows'
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=GRK-00 SPEC_IMPORT_OUT=/tmp/spec-import.md ./run -a do_spl_spec_import_issues
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=<seat> SPEC_IMPORT_PLAN=<plan.md> SPEC_IMPORT_PLAN_TABLE='The rows' ./run -a do_spl_spec_import_issues
#------------------------------------------------------------------------------
do_spl_spec_import_issues() {
  local specs="${SPEC_DIR:-${APP_PATH:-}/csi-spl-doc/specs}"
  local py="${PROJ_PATH:?}/src/bash/scripts/spec-import-issues.py"
  local interval="${SPEC_IMPORT_INTERVAL:-0.25}"
  local limit="${SPEC_IMPORT_LIMIT:-0}"
  local -a onlyarg=() parsearg=()
  _spl_spec_parse_args onlyarg parsearg
  _spl_spec_check_args "$py" "$specs" "$interval" "$limit" || return 1

  if [[ "${SPEC_IMPORT_OFFLINE:-0}" == 1 ]]; then
    _spl_spec_offline "$py" "$specs"
    return $?
  fi

  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi

  local work report
  work="$(mktemp -d)"
  report="${SPEC_IMPORT_OUT:-$work/report.md}"
  # Reset on the way out. Without it the trap stays set and fires again when
  # the caller returns. A report that lives in $work is copied out before the
  # log below, so the path in that log still exists after this removal.
  # shellcheck disable=SC2064
  trap "rm -rf '$work'; trap - RETURN" RETURN

  _spl_spec_make_plan "$py" "$specs" "$work/plan.json" || return 1
  # A plan's rows link its discussion (the hub refuses an issue with none).
  if [[ -n "${SPEC_IMPORT_PLAN:-}" ]]; then
    local ISSUE_DISCUSSIONS
    ISSUE_DISCUSSIONS="$(jq -r '.specs[0].discussion' "$work/plan.json")" || return 1
    export ISSUE_DISCUSSIONS
  fi
  _spl_spec_list_all "$py" "$work" "$dry" || return 1

  python3 "$py" reconcile --plan "$work/plan.json" --list "$work/list.out" --desc "$work/desc" --out "$work/ops.json" || return 1
  mkdir -p "$(dirname "$report")"
  python3 "$py" report --ops "$work/ops.json" --out "$report" || return 1
  cat "$report"

  _spl_spec_finish "$report" "$work" "$interval" "$limit" "$dry"
}

# _spl_spec_parse_args <only array> <parse array>: the parser arguments the
# SPEC_IMPORT_* env asks for, into the caller's two arrays. The offline report
# takes the spec filter and the docs args; the parse also the extra labels.
_spl_spec_parse_args() {
  local -n _only="$1" _parse="$2"
  local -a docarg=()
  [[ -n "${SPEC_IMPORT_SPECS:-}" ]] && _only=(--only "$SPEC_IMPORT_SPECS")
  _parse=("${_only[@]}")
  [[ -n "${SPEC_IMPORT_LABELS:-}" ]] && _parse+=(--extra-labels "$SPEC_IMPORT_LABELS")
  [[ "${SPEC_IMPORT_DOCS:-0}" == 1 ]] && docarg+=(--docs)
  [[ -n "${SPEC_IMPORT_REDACT:-}" ]] && docarg+=(--redact "$SPEC_IMPORT_REDACT")
  _only+=("${docarg[@]}")
  _parse+=("${docarg[@]}")
}

# _spl_spec_make_plan <parser> <spec dir> <out>: the plan.json, from the
# signed plan's table (SPEC_IMPORT_PLAN) or the spec tree; reads the caller's
# parsearg. A refused plan (no epic, no discussion, no table) returns 1.
_spl_spec_make_plan() {
  if [[ -n "${SPEC_IMPORT_PLAN:-}" ]]; then
    python3 "$1" plan --plan-file "$SPEC_IMPORT_PLAN" --table "$SPEC_IMPORT_PLAN_TABLE" \
      --discussions "${ISSUE_DISCUSSIONS:-}" --root "${APP_PATH:-}" \
      --redact "${SPEC_IMPORT_REDACT:-}" --out "$3" || return 1
    return 0
  fi
  python3 "$1" parse --specs "$2" "${parsearg[@]}" --out "$3"
}

# _spl_spec_offline <parser> <spec dir>: the offline report (no hub), of the
# signed plan's table or of the spec tree; the report's exit code.
_spl_spec_offline() {
  if [[ -z "${SPEC_IMPORT_PLAN:-}" ]]; then
    python3 "$1" report --specs "$2" "${onlyarg[@]}"
    return $?
  fi
  local tmp rc=0
  tmp="$(mktemp)" || return 1
  _spl_spec_make_plan "$1" "$2" "$tmp" && python3 "$1" report --from-plan "$tmp" || rc=$?
  rm -f -- "$tmp"
  return "$rc"
}

# _spl_spec_list_all <parser> <work dir> <dry 0|1>: every read-only list the
# reconcile needs, into <work>/list.out: the epics (an auto-closed pinned one
# reopened), the missing ones created on SPEC_IMPORT_CREATE_EPIC=1, then the
# children of each of this plan's epics.
_spl_spec_list_all() {
  local py="$1" work="$2" dry="$3"
  # Read-only listing, EPIC-SCOPED (SPL-963, CLE-001 2026-09-30). The hub filters
  # in memory and returns every match in one frame, so a whole-tenant list of the
  # done set (thousands of rows) overruns the CLI socket ("hub unreachable: socket
  # closed"). One small call for the epics (a handful, all statuses), then the
  # children of each of THIS plan's epics one epic at a time, merged. Every
  # response is bounded by a single spec, so it never breaks the socket, and an
  # existing [NNN id] is still found so it is updated, never duplicated.
  local all_status=eval,todo,wip,diss,blocked,onhold,qas,done
  do_log "INFO listing epics (read-only) to scope the child list to this plan's specs"
  _spl_spec_list_epics "$work" "$all_status" || { do_log "FATAL the epic list failed"; return 1; }
  _spl_spec_reopen_auto_closed "$py" "$work" "$all_status" "$dry" || return 1

  # SPEC_IMPORT_CREATE_EPIC=1 creates the 'Spec NNN - <heading>' epic of a plan
  # spec with none (a pinned auto-closed one was reopened above), then re-lists;
  # a dry run and the default leave it MISSING with the do_spl_issue_create command.
  if [[ "${SPEC_IMPORT_CREATE_EPIC:-0}" == 1 ]] && (( dry == 0 )); then
    _spl_spec_create_missing_epics "$py" "$work" "$all_status" || return 1
  fi

  _spl_spec_list_children "$py" "$work" "$all_status"
}

# _spl_spec_finish <report> <work dir> <pause secs> <limit> <dry 0|1>: the
# ending. A dry run publishes the report and stops; a live run ensures the
# labels, applies every planned write, then publishes. 1 on any failed write.
_spl_spec_finish() {
  local report="$1" work="$2" interval="$3" limit="$4" dry="$5"
  if (( dry )); then
    report="$(_spl_spec_publish_report "$report" "$work")" || return 1
    do_log "OK DRY_RUN nothing was written. Re-run with DRY_RUN=0. Report: $report"
    return 0
  fi

  _spl_spec_ensure_labels "$work/ops.json" || return 1

  _spl_spec_ops_tsv "$work/ops.json" "$work/ops.tsv" "$work/keys.tsv" || return 1

  local n=0 fails=0
  _spl_spec_apply_rows "$work" "$interval" "$limit"

  report="$(_spl_spec_publish_report "$report" "$work")" || return 1
  do_log "INFO spec import wrote $n issue(s), $fails failed. Report: $report"
  (( fails == 0 ))
}

# _spl_spec_publish_report <report> <work>: the path to log. The RETURN trap
# removes <work>, so a report inside it would be gone once this function
# returns. Copy that one out. A path outside <work> is already kept.
_spl_spec_publish_report() {
  local report="$1" work="$2" kept
  if [[ "$report" != "$work"/* ]]; then
    printf '%s\n' "$report"
    return 0
  fi
  kept="$(mktemp)" || return 1
  cp -- "$report" "$kept" || { rm -f "$kept"; return 1; }
  printf '%s\n' "$kept"
}

# _spl_spec_check_args <parser> <spec dir> <pause secs> <limit>: 0 when the
# importer's inputs are sane, else the FATAL that names the bad one.
_spl_spec_check_args() {
  [[ -f "$1" ]] || { do_log "FATAL spec-import parser is missing: $1"; return 1; }
  [[ -d "$2" ]] || { do_log "FATAL SPEC_DIR is not a directory: $2"; return 1; }
  [[ "$3" =~ ^[0-9]+([.][0-9]+)?$ ]] || { do_log "FATAL SPEC_IMPORT_INTERVAL must be seconds, got: '$3'"; return 1; }
  [[ "$4" =~ ^[0-9]+$ ]] || { do_log "FATAL SPEC_IMPORT_LIMIT must be a number, got: '$4'"; return 1; }
  [[ -z "${SPEC_IMPORT_PLAN:-}" ]] && return 0
  [[ -f "$SPEC_IMPORT_PLAN" ]] || { do_log "FATAL SPEC_IMPORT_PLAN is not a file: $SPEC_IMPORT_PLAN"; return 1; }
  [[ -n "${SPEC_IMPORT_PLAN_TABLE:-}" ]] || { do_log "FATAL SPEC_IMPORT_PLAN needs SPEC_IMPORT_PLAN_TABLE: the heading its table sits under"; return 1; }
}

# _spl_spec_apply_rows <work dir> <pause secs> <limit>: every row of
# <work>/ops.tsv through _spl_spec_apply_row, at most <limit> (0 = all);
# counts into the caller's n (rows tried) and fails.
_spl_spec_apply_rows() {
  local work="$1" interval="$2" limit="$3" row
  while IFS= read -r row; do
    if (( limit > 0 && n >= limit )); then
      do_log "INFO SPEC_IMPORT_LIMIT=$limit reached; the rest waits for the next run"
      break
    fi
    n=$((n + 1))
    _spl_spec_apply_row "$work" "$interval" "$row" || fails=$((fails + 1))
  done <"$work/ops.tsv"
}

# _spl_spec_apply_row <work dir> <pause secs> <ops.tsv row>: one planned write
# - resolve the parent key (an item filed earlier in this run), set the
# ISSUE_* env, write with retries, record the new key; 1 (with the FATAL) when
# the row has no parent, the write fails or a create returns no key.
_spl_spec_apply_row() {
  local work="$1" interval="$2" action item ref pkey pitem status labels desc kind title_b64 title key out rc
  IFS=$'\x1f' read -r action item ref pkey pitem status labels desc kind title_b64 <<<"$3"
  title="$(printf '%s\n' "$title_b64" | base64 -d)"
  if [[ -z "$pkey" && -n "$pitem" ]]; then
    pkey="$(awk -F '\t' -v k="$pitem" '$1==k {print $2; exit}' "$work/keys.tsv")"
  fi
  if [[ -z "$pkey" && "$kind" != epic ]]; then
    do_log "FATAL $item has no parent to file under"
    return 1
  fi
  _spl_spec_issue_env "$kind" "$desc" "$title" "$status" "$labels" "$pkey"
  [[ "$action" == create ]] && _spl_spec_attrs_env "$kind" "$labels" "$pkey" "${item%/*}"
  _spl_spec_write_op "$action" "$ref"
  if (( rc != 0 )); then
    do_log "FATAL $action $item failed: $(printf '%s\n' "$out" | tail -n 1)"
    return 1
  fi
  key="$(printf '%s\n' "$out" | _spl_spec_reply_key)"
  if [[ "$action" == create && -z "$key" ]]; then
    do_log "FATAL $item was created but the reply had no key"
    return 1
  fi
  [[ -n "$key" ]] && printf '%s\t%s\n' "$item" "$key" >>"$work/keys.tsv"
  do_log "INFO $action $item -> ${key:-$ref}"
  sleep "$interval"
}

# _spl_spec_list_epics <work dir> <statuses>: the tenant's epics (every status),
# read-only, into <work>/epics.out.
_spl_spec_list_epics() {
  local work="$1" all_status="$2"
  (
    DRY_RUN=0
    ISSUE_ASSIGNEE=
    ISSUE_KIND=epic
    ISSUE_STATUS="$all_status"
    ISSUE_SORT=number
    unset ISSUE_LABEL ISSUE_EPIC ISSUE_PRIORITY ISSUE_LEVEL ISSUE_REF ISSUE_TITLE
    do_spl_issue_list
  ) >"$work/epics.out"
}

# _spl_spec_reopen_auto_closed <parser> <work dir> <statuses> <dry 0|1>: a
# MISSING spec whose spec.md pins its epic ('Epic SPL-n', pinnedmissing) and
# whose epic the hub auto-closed (SPL-1729: archived with auto_closed) gets that
# epic back, the way the placer does (li_epic_reopen: unarchive, wip, comment),
# then the epics are re-listed (SPL-3060). Without it a spec epic dies the
# moment its spec-writing issue lands, before any build row is filed, and
# SPEC_IMPORT_CREATE_EPIC=1 would make a second epic. A dry run says what it
# would reopen; an epic a person closed or archived is left as it is.
_spl_spec_reopen_auto_closed() {
  local py="$1" work="$2" all_status="$3" dry="$4" mspec key out n=0
  while IFS=$'\t' read -r mspec key; do
    [[ -n "$key" ]] || continue
    out="$(spl_desk_issue_run get --ref "$key")" || { do_log "WARN spec $mspec pins epic $key, but the hub did not answer for it; it stays MISSING"; continue; }
    [[ "$(tail -n 1 <<<"$out" | jq -r '(.result.issue // .result) | (.archived == true and .auto_closed == true)' 2>/dev/null)" == true ]] || continue
    if (( dry )); then
      do_log "INFO DRY_RUN would reopen epic $key of spec $mspec: the hub auto-closed it (SPL-1729); DRY_RUN=0 reopens it and files under it"
      continue
    fi
    declare -F li_epic_reopen >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/lane-issue.inc.sh" >&2 || return 1
    li_epic_reopen "$key" "Reopened by do_spl_spec_import_issues: auto-closed (SPL-1729), and spec $mspec pins it as its epic: its build rows are filed under it (SPL-3060)." ||
      { do_log "FATAL reopening the auto-closed epic $key of spec $mspec failed"; return 1; }
    do_log "OK epic $key of spec $mspec reopened: the hub had auto-closed it (SPL-1729)"
    n=$((n + 1))
  done < <(python3 "$py" pinnedmissing --plan "$work/plan.json" --list "$work/epics.out")
  (( n == 0 )) && return 0
  do_log "INFO reopened $n epic(s); re-listing"
  _spl_spec_list_epics "$work" "$all_status" || { do_log "FATAL the epic re-list failed"; return 1; }
}

# _spl_spec_create_missing_epics <parser> <work dir> <statuses>
# (SPEC_IMPORT_CREATE_EPIC=1): create the 'Spec NNN - <heading>' epic of each
# plan spec that has none, then re-list the epics.
_spl_spec_create_missing_epics() {
  local py="$1" work="$2" all_status="$3"
  local mspec mhead ecreated=0
  while IFS=$'\t' read -r mspec mhead; do
    [[ -n "$mspec" ]] || continue
    (
      DRY_RUN=0
      unset ISSUE_LABELS ISSUE_PARENT ISSUE_STATUS ISSUE_DESCRIPTION_FILE ISSUE_REF ISSUE_EPIC
      ISSUE_KIND=epic
      ISSUE_TITLE="Spec $mspec - $mhead"
      export ISSUE_KIND ISSUE_TITLE
      do_spl_issue_create
    ) >/dev/null || { do_log "FATAL could not create epic 'Spec $mspec'"; return 1; }
    do_log "INFO created epic: Spec $mspec - $mhead"
    ecreated=$((ecreated + 1))
  done < <(python3 "$py" missingepics --plan "$work/plan.json" --list "$work/epics.out")
  if (( ecreated > 0 )); then
    do_log "INFO created $ecreated epic(s); re-listing"
    _spl_spec_list_epics "$work" "$all_status" || { do_log "FATAL the epic re-list failed"; return 1; }
  fi
}

# _spl_spec_list_children <parser> <work dir> <statuses>: the children of each
# of this plan's epics, one read-only list per epic, merged with the epic list
# into <work>/list.out.
_spl_spec_list_children() {
  local py="$1" work="$2" all_status="$3"
  local -a lists=("$work/epics.out") epicrefs=()
  mapfile -t epicrefs < <(python3 "$py" epics --plan "$work/plan.json" --list "$work/epics.out")
  local ref idx=0
  for ref in "${epicrefs[@]}"; do
    [[ -n "$ref" ]] || continue
    idx=$((idx + 1))
    (
      DRY_RUN=0
      ISSUE_ASSIGNEE=
      ISSUE_EPIC="$ref"
      ISSUE_STATUS="$all_status"
      ISSUE_SORT=number
      unset ISSUE_LABEL ISSUE_KIND ISSUE_PRIORITY ISSUE_LEVEL ISSUE_REF ISSUE_TITLE
      do_spl_issue_list
    ) >"$work/children.$idx.out" || { do_log "FATAL the issue list for epic $ref failed"; return 1; }
    lists+=("$work/children.$idx.out")
  done
  do_log "INFO read $idx epic-scoped list(s); merging"
  python3 "$py" mergelists --out "$work/list.out" "${lists[@]}" || return 1
}

# _spl_spec_ensure_labels <ops.json>: every label the plan needs is in the
# tenant's catalogue (an existing one is fine); 1 on any other refusal.
_spl_spec_ensure_labels() {
  local name color rc=0
  while IFS= read -r name; do
    [[ -n "$name" ]] || continue
    case "$name" in
      task) color="#2563eb" ;;
      bug) color="#b91c1c" ;;
      subtask) color="#0f766e" ;;
      doc) color="#7c3aed" ;;
      *) color="#6b7280" ;;
    esac
    local out
    out="$(spl_desk_issue label --name "$name" --color "$color" 2>&1)" || rc=$?
    if (( rc != 0 )); then
      if [[ "$out" == *exist* || "$out" == *conflict* ]]; then
        rc=0
      else
        do_log "FATAL label $name: $out"
        return 1
      fi
    else
      do_log "INFO label $name is in the catalogue"
    fi
    rc=0
  done < <(_spl_spec_needed_labels "$1")
}

# _spl_spec_issue_env <kind> <description file> <title> <status> <labels>
# <parent>: the ISSUE_* environment of one write. An epic op (SPEC_IMPORT_DOCS)
# writes the description only: the epic's title, status, labels and place stay
# the owner's.
_spl_spec_issue_env() {
  local kind="$1" desc="$2" title="$3" status="$4" labels="$5" pkey="$6"
  unset ISSUE_TITLE ISSUE_DESCRIPTION ISSUE_DESCRIPTION_FILE ISSUE_STATUS ISSUE_LABELS \
    ISSUE_PARENT ISSUE_EPIC ISSUE_KIND ISSUE_REF ISSUE_ASSIGNEE ISSUE_PRIORITY \
    ISSUE_LEVEL ISSUE_DEADLINE ISSUE_BODY ISSUE_BODY_FILE ISSUE_CONTEXT ISSUE_SCOPE ISSUE_ACCEPTANCE \
    ISSUE_ANCHOR ISSUE_TYPE_PRIO
  ISSUE_DESCRIPTION_FILE="$desc"
  export ISSUE_DESCRIPTION_FILE
  if [[ "$kind" != epic ]]; then
    ISSUE_TITLE="$title"
    ISSUE_STATUS="$status"
    ISSUE_LABELS="$labels"
    ISSUE_PARENT="$pkey"
    export ISSUE_TITLE ISSUE_STATUS ISSUE_LABELS ISSUE_PARENT
  fi
}

# _spl_spec_attrs_env <kind> <labels> <parent key> <spec dir>: a created task
# or doc row carries the required attribute lines (SPL-8203, SPL-8204,
# SPL-8205, SPL-8206, SPL-8207; do_spl_issue_create appends them; csi-spl-doc/doc/help/issues.md
# section 7). An epic needs none; an update never sets them, so an issue
# already filed is not rewritten.
_spl_spec_attrs_env() {
  [[ "$1" == epic ]] && return 0
  local type='Feature, prio 5'  # the hub's class default: the import names no priority
  case ",$2," in *,bug,*) type='Bug, prio 2' ;; *,refactor,*) type='Chore, prio 2' ;; esac
  ISSUE_CONTEXT="a task of spec $4 under epic $3, imported from its tasks.md (do_spl_spec_import_issues); the why is the spec's"
  ISSUE_SCOPE="in scope: this task's line of $4/tasks.md; out of scope: the spec's other tasks, each its own issue"
  ISSUE_ACCEPTANCE="this task's line of $4/tasks.md is done as written there and ticked"
  ISSUE_ANCHOR="epic $3, spec csi-spl-doc/specs/$4${ISSUE_DISCUSSIONS:+, discussion $ISSUE_DISCUSSIONS}"
  ISSUE_TYPE_PRIO="$type (the default; a priority set on the discussion wins)"
  export ISSUE_CONTEXT ISSUE_SCOPE ISSUE_ACCEPTANCE ISSUE_ANCHOR ISSUE_TYPE_PRIO
}

# _spl_spec_write_op <create|update> <ref>: the write, up to 3 tries with a
# growing pause; sets the caller's out (the last reply) and rc.
_spl_spec_write_op() {
  local action="$1" ref="$2" try=0
  rc=0
  out=""
  while (( try < 3 )); do
    try=$((try + 1))
    if [[ "$action" == create ]]; then
      out="$(do_spl_issue_create 2>&1)" && rc=0 || rc=$?
    else
      ISSUE_REF="$ref"
      export ISSUE_REF
      out="$(do_spl_issue_update 2>&1)" && rc=0 || rc=$?
    fi
    (( rc == 0 )) && break
    sleep "$try"
  done
}

# _spl_spec_needed_labels <ops.json>: the label names the plan needs in the
# tenant's catalogue, one per line.
_spl_spec_needed_labels() {
  python3 -c 'import json,sys
for n in json.load(open(sys.argv[1], encoding="utf-8"))["needed_labels"]:
    print(n)' "$1"
}

# _spl_spec_ops_tsv <ops.json> <ops.tsv> <keys.tsv>: the plan's write ops as
# \x1f-separated rows (tasks first; skips dropped; the title base64), and the
# keys already known per item as item<TAB>key.
_spl_spec_ops_tsv() {
  python3 - "$1" "$2" "$3" <<'PY'
import base64, json, sys
doc = json.load(open(sys.argv[1], encoding="utf-8"))
ops = sorted(doc["ops"], key=lambda o: (0 if o["kind"] == "task" else 1, o["spec"], o["id"]))
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    for op in ops:
        if op["action"] == "skip":
            continue
        title = base64.b64encode(op["title"].encode()).decode()
        cols = [op["action"], op["item"], op.get("ref") or "", op.get("parent_key") or "",
                op.get("parent_item") or "", op["status"], ",".join(op["labels"]),
                op["description_path"], op["kind"], title]
        fh.write("\x1f".join(cols) + "\n")
with open(sys.argv[3], "w", encoding="utf-8") as fh:
    for item, key in doc["known_keys"].items():
        fh.write(f"{item}\t{key}\n")
PY
}

# _spl_spec_reply_key: the issue key in a do_spl_issue_create / _update reply
# on stdin (its last JSON line that carries one), or "".
_spl_spec_reply_key() {
  python3 -c '
import json, sys
key = ""
for line in sys.stdin:
    line = line.strip()
    if not line.startswith("{"):
        continue
    try:
        obj = json.loads(line)
    except json.JSONDecodeError:
        continue
    res = obj.get("result", obj)
    iss = res.get("issue") if isinstance(res, dict) else None
    if isinstance(iss, dict) and iss.get("key"):
        key = iss["key"]
print(key)
'
}
