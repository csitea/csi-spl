#!/bin/bash
# shellcheck disable=SC2015 # A && B || { refuse; } is meant: either one failing refuses
#------------------------------------------------------------------------------
# @description Erase the files of deleted workspaces from the off-site backup
# @description (046) 30 days after the deletion (spec 203 row B10, decision
# @description D7). For each row of workspace_deletion_journal that is due and
# @description not scrubbed yet: list every version under <env>/files/t/<WS>/
# @description and <env>/files/tmp/<WS>/, delete them, list again, and only at
# @description 0 set offsite_scrubbed_at. The database dumps there are not
# @description touched, they age out. The journal is read and marked as the
# @description env's SA, the bucket as the SA of the backup project
# @description (spl_bkp_key), the one identity that may delete there.
# @description Refused, and never marked: an id that is no workspace slug or a
# @description protected one, and an id that is in use again. What the bucket
# @description still holds under its 30-day retention is tried again by the
# @description next run. A row that fails does not stop the others. A live run
# @description that did not finish posts one #alerts note; it names the
# @description deletion_id, never the workspace. Exit: 0 done (or another run
# @description is at it); 1 a row or the run failed or was refused; 3 versions
# @description are left. Runbook: csi-spl-doc/doc/md/runbook-workspace-delete.md
# @param ENV (required) - dev or prd
# @param DRY_RUN (optional) - 1 (default) counts only; 0 erases and marks
# @example ENV=dev ./run -a do_spl_workspace_offsite_scrub
# @example ENV=dev DRY_RUN=0 ./run -a do_spl_workspace_offsite_scrub
#------------------------------------------------------------------------------
do_spl_workspace_offsite_scrub() {
  local dry=1 drc=0 rc=0 f lk SPL_WOS_BAD=""
  spl_require_cloud_env || return 1
  spl_dry_run || drc=$?
  ((drc < 2)) || return 1
  ((drc == 0)) || dry=0
  do_require_bin yq jq gcloud psql python3 flock || return 1
  # no workspace id starts with _, so this is never a deletion's own file
  spl_run_paths && f="$(spl_wdel_state_file _offsite scrub.lock)" && exec {lk}>"$f" || return 1
  flock -n "$lk" || { do_log "INFO another run of this scrub ($ENV) is at it: nothing done here"; exec {lk}>&-; return 0; }
  _spl_wos_run "$dry" || rc=$?
  ((rc == 0 || dry)) || _spl_wos_alert
  exec {lk}>&-
  return "$rc"
}

_spl_wos_run() {
  do_spl_cloud_cnf && spl_offsite_cnf && spl_bkp_key >/dev/null || return 1
  do_gcp_pin_account "$SPL_CNF" && do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_wos_rows "$1"
}

# _spl_wos_rows <dry>: every due row, one after the other
_spl_wos_rows() {
  local out row one rc=0
  local -a rows=()
  out="$(_spl_wos_due)" && [[ "$(tail -n 1 <<<"$out")" == wos-end ]] ||
    { _spl_wos_bad "the deletion journal cannot be read"; return 1; }
  mapfile -t rows < <(sed '$d' <<<"$out")
  do_log "INFO $ENV: ${#rows[@]} deletion(s) due for the off-site scrub"
  for row in "${rows[@]}"; do
    one=0
    _spl_wos_one "$1" "$row" || one=$?
    ((one == 0 || rc == 1)) || rc=$((one == 3 ? 3 : 1))
  done
  ((rc != 0)) || do_log "OK $ENV: $( (($1)) && echo "DRY_RUN nothing was changed" || echo "off-site scrub done")"
  return "$rc"
}

# _spl_wos_one <dry> <row>: one deletion. The id is checked inside jq: a
# newline at its end would be lost in the shell.
_spl_wos_one() {
  local id ws d rc=0
  id="$(jq -er .id <<<"$2" 2>/dev/null)" || { _spl_wos_bad "a journal row cannot be read"; return 1; }
  ws="$(jq -er 'select(.ws | test("\\A[a-z0-9][a-z0-9-]{0,31}\\z")) | .ws' <<<"$2" 2>/dev/null)" && _spl_wsgcs_slug_ok "$ws" >/dev/null ||
    { _spl_wos_bad "$id: its workspace id is empty, malformed or protected: refused"; return 1; }
  jq -e '.live == false' >/dev/null <<<"$2" ||
    { _spl_wos_bad "$id: a workspace with the same id exists now, its copies are in the same place: refused, a person decides"; return 1; }
  d="$(umask 077 && mktemp -d)" || return 1
  _spl_wos_as_bkp "$d" _spl_wos_scrub "$1" "$ws" "$id" || rc=$?
  case "$rc" in
    0) ;;
    3) _spl_wos_bad "$id: $(grep -c '' "$d/del") version(s) are left (still under the bucket's retention, or the delete failed): not marked, the next run tries again" ;;
    2) _spl_wos_bad "$id: the delete list was refused: nothing deleted" ;;
    *) _spl_wos_bad "$id: the off-site bucket cannot be read as the backup project's SA: not marked" ;;
  esac
  rm -rf "$d"
  ((rc == 0 && $1 == 0)) || return "$rc"
  [[ "$(_spl_wos_mark "$id")" == "$id" ]] || { _spl_wos_bad "$id: 0 versions are left, but the journal row could not be marked"; return 1; }
  do_log "OK $id: 0 versions left, marked"
}

# _spl_wos_as_bkp <dir> <cmd...>: runs cmd as the backup project's SA, as
# spl_bkp_gcloud does, so the listing, the guard and the delete of
# spl-workspace-gcs-purge.func.sh work on the off-site bucket as they are.
_spl_wos_as_bkp() (
  cfg="$1/gcloud" key="$(spl_bkp_key)" || exit 1
  shift
  mkdir -m 700 "$cfg" || exit 1
  export CLOUDSDK_CONFIG="$cfg" CLOUDSDK_AUTH_CREDENTIAL_FILE_OVERRIDE="$key"
  GCP_ACCOUNT="$(do_gcp_sa_key_email "$key")" || { do_log "FATAL the key of $SPL_BKP_PROJECT carries no client_email"; exit 1; }
  export GCP_ACCOUNT
  "$@"
)

# _spl_wos_scrub <dry> <ws> <id>: list, guard, delete, list again. Uses d, the
# caller's scratch dir; $d/del is always the last whole listing.
_spl_wos_scrub() {
  local b="gs://$SPL_OFFSITE_BUCKET/$ENV/files" ws="$2" left
  printf '%s\n' "$b/t/$ws/" "$b/tmp/$ws/" >"$d/allow"
  _spl_wos_list "$b" "$ws" || return 1
  do_log "INFO $3: $(grep -c '' "$d/del") version(s) in the off-site copy"
  _spl_wsgcs_guard "$ws" 046 "$d/allow" "$d/del" || return 2
  (($1 == 0)) || return 0
  _spl_wsgcs_rm "$d/del" || do_log "WARN $3: a delete call failed: the second count decides"
  _spl_wos_list "$b" "$ws" || return 1
  left="$(grep -c '' "$d/del")"
  ((left == 0)) || return 3
}

_spl_wos_list() {
  _spl_wsgcs_ls "$1/t/$2/**" "$d/t" || return 1
  _spl_wsgcs_ls "$1/tmp/$2/**" "$d/tmp" || return 1
  cat "$d/t" "$d/tmp" >"$d/del"
}

# _spl_wos_bad <why>: one line for the log and for the alert
_spl_wos_bad() {
  do_log "FATAL $1"
  SPL_WOS_BAD+="- $1"$'\n'
}

_spl_wos_alert() {
  local nl=$'\n' why="${SPL_WOS_BAD:-- the run could not start, its log says why}"
  why="**Off-site backup, $ENV: the files of a deleted workspace are not all erased**$nl$nl${why%"$nl"}$nl$nl"
  why+="The daily run tries again. By hand: \`ENV=$ENV ./run -a do_spl_workspace_offsite_scrub\` (runbook-workspace-delete.md section 6)"
  (ALERTS_NOTE_BODY="$why" DESK_ALERT_KIND=erase-copy-failed do_spl_alerts_note) || do_log "WARN the alert was not posted"
}
