#!/bin/bash
#------------------------------------------------------------------------------
# @description End the automatic blocker issues whose work has ended, as diss
# @description (SPL-10299, csi-spl-doc/specs/157-dispatch-automation/
# @description blocker-answer-rules.md section 6). MOVE only when ALL hold:
# @description status todo; the description starts "Unanswered blocker from";
# @description the assignee is not HUM-*; the hub did not cut the quoted text;
# @description it names at least one other issue key, and every key it names is
# @description done or diss; one of them stands in the title as SPL-n, in
# @description capitals, and was ended after the issue was filed. A key that
# @description cannot be read (deleted, unknown, another workspace's) keeps the
# @description issue. DRY_RUN=1 (the default)
# @description prints the plan, one TSV line per issue: key, status, verdict,
# @description why, title. DRY_RUN=0 reads each MOVE item and its keys again and
# @description skips one the rule no longer ends, comments the ended keys, sets
# @description diss, never deletes, and writes a 0600 undo file.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the tenant slug (e.g. t1)
# @param DESK_AGENT (required) - the agent the desk writes as
# @param ISSUE_PLAN (optional) - default $SPL_STATE_DIR/issue-blocker-ended/<tenant>-<utc>.plan.tsv
# @param ISSUE_UNDO (optional) - default the plan path, .undo.sh
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=c-996 ./run -a do_spl_issue_blocker_ended_diss
#------------------------------------------------------------------------------
do_spl_issue_blocker_ended_diss() {
  local dry=1 plan
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  # shellcheck source=spl-issue-blocker-rca-close.func.sh
  declare -F _spl_issue_brc_run_plan >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-issue-blocker-rca-close.func.sh"
  ISSUE_EPIC_NUM='' ISSUE_EXTRA_NUMS='' spl_issue_brc_check 1 || return 1
  do_spl_cloud_cnf || return 1
  plan="$(spl_issue_brc_plan_path issue-blocker-ended)" || return 1
  _spl_issue_brc_run_plan "$dry" "$plan" spl_issue_be_read spl_issue_be_verdicts spl_issue_be_apply
}

# spl_issue_be_read -> the rows below, read-only from the hub Postgres as the SA.
spl_issue_be_read() {
  local provider
  provider="$(do_spl_cloud_provider)" && spl_db_require_bins "$provider" || return 1
  spl_db_query_rc "$provider" _spl_issue_be_query
}
_spl_issue_be_query() { _spl_issue_brc_query spl_issue_be_sql; }

# spl_issue_be_sql -> P <own prefix>, X <another workspace's prefix>, S <key>
# <status> <ended at> of every issue not deleted (an archived one keeps its
# status), then I <key> <status> <assignee> <filed at> <title> <base64
# description> per candidate. The times are epoch seconds.
spl_issue_be_sql() {
  cat <<EOF_SQL
SELECT concat_ws(E'\t', 'P', prefix) FROM issue_counters WHERE tenant_id = '$TENANT_ID';
SELECT DISTINCT concat_ws(E'\t', 'X', prefix) FROM issue_counters
WHERE prefix NOT IN (SELECT prefix FROM issue_counters WHERE tenant_id = '$TENANT_ID');
SELECT concat_ws(E'\t', 'S', c.prefix || '-' || i.number, i.status,
  COALESCE(extract(epoch FROM COALESCE(i.completed_at, i.canceled_at)), 0))
FROM issues i JOIN issue_counters c USING (tenant_id) WHERE i.tenant_id = '$TENANT_ID' AND i.deleted_at IS NULL;
SELECT concat_ws(E'\t', 'I', c.prefix || '-' || i.number, i.status, i.assignee,
  extract(epoch FROM i.created_at), regexp_replace(i.title, E'[\\t\\r\\n]', ' ', 'g'),
  replace(encode(convert_to(i.description, 'UTF8'), 'base64'), E'\n', ''))
FROM issues i JOIN issue_counters c USING (tenant_id)
WHERE i.tenant_id = '$TENANT_ID' AND i.deleted_at IS NULL AND i.archived_at IS NULL AND i.status = 'todo' AND
  i.description LIKE 'Unanswered blocker from%' ORDER BY i.number;
EOF_SQL
}

# spl_issue_be_verdicts: those rows on stdin -> the plan (key, status, verdict,
# why, title); the why of a MOVE is the ended keys. A key also counts in
# lower case and without its dash (a branch name: c003-spl10281-land), but not
# where the hub cut a long title (SPL-9...: the rest of the number is gone).
# The key that shows what the note is about is stricter: as SPL-n in the title.
spl_issue_be_verdicts() {
  python3 -c '
import base64, re, sys
own, other, status, ended, issues = "", set(), {}, {}, []
for line in sys.stdin:
    r = line.rstrip("\n").split("\t")
    if r[0] == "P": own = r[1]
    elif r[0] == "X": other.add(r[1])
    elif r[0] == "S": status[r[1]], ended[r[1]] = r[2], float(r[3])
    elif r[0] == "I": issues.append(r[1:7])
if not own: sys.exit("FATAL no issue prefix read for the workspace")
rx = re.compile(r"(?<![A-Za-z0-9])(?:(%s)-?|(%s)-)([1-9][0-9]*)(?![0-9\u2026])" % (own, "|".join(sorted(other)) or "(?!)"), re.I)
def verdict(key, st, assignee, filed, title, text):
    named = {(m[1] or m[2]).upper() + "-" + m[3]: 1 for m in rx.finditer(title + "\n" + text)}
    named.pop(key, None)
    if st != "todo": return "KEEP", "status " + st
    if not text.startswith("Unanswered blocker from"): return "KEEP", "not an automatic blocker issue"
    if assignee.startswith("HUM-"): return "KEEP", "assigned to a person"
    if "\u2026\n\n[Open the message]" in text: return "KEEP", "the quoted text is cut"
    if not named: return "KEEP", "names no other issue"
    for k in named:
        if status.get(k) not in ("done", "diss"): return "KEEP", k + " is " + status.get(k, "unreadable")
    about = [k for k in named if re.search(r"(?<![A-Za-z0-9])" + k + r"(?![0-9\u2026])", title)]
    if not about: return "KEEP", "no ended key in the title"
    if not any(ended[k] > float(filed) for k in about): return "KEEP", "the key in the title ended before the note"
    return "MOVE", ", ".join(k + " " + status[k] for k in named)
for key, st, assignee, filed, title, b64 in issues:
    v, why = verdict(key, st, assignee, filed, title, base64.b64decode(b64).decode())
    print(key, st, v, why, title, sep="\t")
'
}

# spl_issue_be_apply PLAN: per MOVE item, read and judge it again, comment, then
# diss; the undo file grows a line as each item changes.
spl_issue_be_apply() {
  local undo="${ISSUE_UNDO:-${1%.tsv}.undo.sh}" key status verdict now n=0 kept=0 fail=0
  (umask 077; printf '#!/bin/bash\n# undo do_spl_issue_blocker_ended_diss (%s): each item back to its old status\n' "$1" >"$undo") && chmod 600 "$undo" || return 1
  spl_desk_issue_once || return 1
  while IFS=$'\t' read -r key status verdict _; do
    [[ "$verdict" == MOVE ]] || continue
    now="$(spl_issue_be_read </dev/null | spl_issue_be_verdicts | awk -F'\t' -v k="$key" '$1 == k { print $3 "|" $4 }')"
    if [[ "$now" != "MOVE|"* ]]; then
      do_log "INFO $key left alone, it changed since the plan: ${now:-no longer an open candidate, or unreadable}"
      kept=$((kept + 1)); continue
    fi
    if spl_issue_brc_one "$key" "Closed as diss: this automatic note is about work that has ended (${now#*|}). Nothing was deleted; if the blocker is still real, set the status back to $status." </dev/null; then
      printf 'cd %q && ENV=%q TENANT_ID=%q DESK_AGENT=%q ISSUE_REF=%q ISSUE_STATUS=%q DRY_RUN=0 ./run -a do_spl_issue_update\n' \
        "$PROJ_PATH" "$ENV" "$TENANT_ID" "$DESK_AGENT" "$key" "$status" >>"$undo"
      n=$((n + 1))
    else fail=$((fail + 1)); fi
  done <"$1"
  do_log "UNDO $undo"
  (( fail == 0 )) || { do_log "FATAL moved $n, $fail failed (above)"; return 1; }
  do_log "OK moved $n items to diss, $kept left alone"
}
