#!/bin/bash
#------------------------------------------------------------------------------
# @description Every topic carries a done deployment issue (owner HUM-10, t1
# @description feb11733 msg 4e36d1f4: "foreach topic there MUST be at least 1
# @description deployment issue which MUST be done"; SPL-8233, spec 206). A
# @description deployment issue is an issue linked to the topic that carries
# @description the label cnf env.box.topic_deploy_issue_label (default deploy).
# @description It reads every issue the topic links (spool issue list
# @description --discussion, any status, any assignee; the links are matched
# @description again here, so a box CLI that predates the filter still
# @description answers right) and prints one TSV line:
# @description   <topic> ok       <keys>   min_done deployment issue(s) done
# @description   <topic> pending  <keys>   a lane issue of the topic is still open
# @description   <topic> no-lanes -        no other issue linked, or every one diss (nothing landed)
# @description   <topic> MISSING  <keys>   its lane issues are closed, no deployment issue
# @description   <topic> NOT-DONE <keys>   its lane issues are closed, too few deployment issues done
# @description A lane issue is any linked issue without the label; closed is
# @description done or diss, and "landed" needs at least one done. Exit 0
# @description for ok, pending and no-lanes, 3 for MISSING and NOT-DONE, 1
# @description when the hub read failed. do_spl_topic_archive refuses the
# @description archive of a topic this check answers 3 for. Read-only, but
# @description like every desk read it calls the hub only with DRY_RUN=0.
# @param TOPIC (required) - the topic's task uuid
# @param ENV (optional) - dev or prd, the hub of the issues; needed with DRY_RUN=0
# @param TENANT_ID (optional) - the tenant the desk is seated in; needed with DRY_RUN=0
# @param DESK_AGENT (optional) - the agent that reads (a desk seated on this box); needed with DRY_RUN=0
# @param DESK_BOX (optional) - default the box's desk (spl_desk_box_default)
# @param TOPIC_DEPLOY_LABEL (optional) - replaces cnf env.box.topic_deploy_issue_label (default deploy)
# @param TOPIC_DEPLOY_MIN_DONE (optional) - replaces cnf env.box.topic_deploy_issue_min_done (default 1)
# @param DRY_RUN (optional) - must be 0 for the hub read; 1 prints what it would read
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=c-001 TOPIC=feb11733-ec39-490e-a4eb-5ad415c24658 DRY_RUN=0 ./run -a do_spl_topic_deploy_issue_check
#------------------------------------------------------------------------------
do_spl_topic_deploy_issue_check() {
  do_require_bin python3 || return 1
  local topic="${TOPIC:-}" label min list rc=0
  [[ "$topic" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL TOPIC must be the topic's lowercase task UUID, got: '$topic'"; return 1; }
  label="$(spl_tdi_cnf TOPIC_DEPLOY_LABEL topic_deploy_issue_label deploy)"
  min="$(spl_tdi_cnf TOPIC_DEPLOY_MIN_DONE topic_deploy_issue_min_done 1)"
  [[ "$label" =~ ^[A-Za-z0-9._-]+$ ]] || { do_log "FATAL the deployment label must be a label id, got: '$label'"; return 1; }
  [[ "$min" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL the deployment issues to be done must be 1 or more, got: '$min'"; return 1; }
  if [[ "${DRY_RUN:-1}" != 0 ]]; then
    do_log "OK DRY_RUN would read the issues topic $topic links (label $label, $min done); DRY_RUN=0 reads them"
    return 0
  fi
  list="$(mktemp)"
  if ! spl_issue_list_fetch --discussion "$topic" --status eval,todo,wip,blocked,onhold,qas,diss,done --limit 500 >"$list"; then
    rm -f "$list"; do_log "FATAL cannot read the issues of topic $topic"; return 1
  fi
  spl_tdi_judge "$topic" "$label" "$min" "$list" || rc=$?
  rm -f "$list"
  return "$rc"
}

# spl_tdi_cnf VAR KEY DEFAULT: the env var, else cnf env.box.KEY, else DEFAULT.
spl_tdi_cnf() {
  local v="${!1:-}"
  if [[ -z "$v" ]]; then
    declare -F spl_box_ws_cnf >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-workspace.func.sh" 2>/dev/null
    declare -F spl_box_ws_cnf >/dev/null && v="$(spl_box_ws_cnf "$2")"
  fi
  printf '%s\n' "${v:-$3}"
}

# spl_tdi_judge TOPIC LABEL MIN LIST: the verdict line of one topic from the
# issue list JSON in file LIST; exit 0 / 3 as the action, 1 on a bad list.
spl_tdi_judge() {
  python3 - "$@" <<'EOF_PY'
import json, sys
topic, label, min_done, path = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
try:
    doc = json.load(open(path, encoding="utf-8"))
    res = doc.get("result", doc)
    issues = res.get("issues") or []
except (ValueError, AttributeError, OSError) as e:
    print(f"{topic}\tunknown\tthe issue list is no JSON: {e}")
    raise SystemExit(1)
def links(i):
    return any((d or {}).get("task_id", "").lower() == topic for d in (i.get("discussions") or []))
mine = [i for i in issues if isinstance(i, dict) and links(i)]
deploy = [i for i in mine if label in (i.get("labels") or [])]
lanes = [i for i in mine if i not in deploy]
key = lambda i: i.get("key") or str(i.get("number", "?"))
keys = lambda rows: ",".join(key(i) for i in rows) or "-"
open_lanes = [i for i in lanes if i.get("status") not in ("done", "diss")]
done = [i for i in deploy if i.get("status") == "done"]
if len(done) >= min_done:
    verdict, rows, rc = "ok", done, 0
elif open_lanes:
    verdict, rows, rc = "pending", open_lanes, 0
elif not any(i.get("status") == "done" for i in lanes):
    verdict, rows, rc = "no-lanes", [], 0
elif not deploy:
    verdict, rows, rc = "MISSING", lanes, 3
else:
    verdict, rows, rc = "NOT-DONE", deploy, 3
print(f"{topic}\t{verdict}\t{keys(rows)}")
raise SystemExit(rc)
EOF_PY
}

# spl_tdi_archive_guard TOPIC: 0 when the topic may be archived, 1 when this
# check answers MISSING or NOT-DONE for it (do_spl_topic_archive refuses).
# TOPIC_DEPLOY_OVERRIDE=<owner msg id> lets that one archive through; a hub
# read that fails warns and lets it through (a flaky read never holds a close).
spl_tdi_archive_guard() {
  local topic="$1" out rc=0
  out="$(TOPIC="$topic" DRY_RUN=0 do_spl_topic_deploy_issue_check 2>&1)" || rc=$?
  case "$rc" in
    0) return 0 ;;
    3) if [[ "${TOPIC_DEPLOY_OVERRIDE:-}" =~ ^[0-9a-f]{8}([0-9a-f-]{0,28})$ ]]; then
         do_log "WARN $topic has no done deployment issue, archived on the owner's override ${TOPIC_DEPLOY_OVERRIDE}: $(tail -n 1 <<<"$out")"
         return 0
       fi
       do_log "FATAL $topic: its lanes landed but no deployment issue is done ($(tail -n 1 <<<"$out")). File one: ISSUE_LABELS=$(spl_tdi_cnf TOPIC_DEPLOY_LABEL topic_deploy_issue_label deploy) ISSUE_DISCUSSIONS=$topic ISSUE_CONTEXT='<why: the change of $topic is not yet served on dev and prd>' ./run -a do_spl_issue_create, and close it once dev and prd serve the change (SPL-8233)"
       return 1 ;;
    *) do_log "WARN the deployment issue check of $topic did not read (rc $rc), archive goes on: $(tail -n 1 <<<"$out")"
       return 0 ;;
  esac
}
