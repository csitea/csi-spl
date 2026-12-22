#!/bin/bash
#------------------------------------------------------------------------------
# @description Archive a channel as the operator (SPL-8259): the twin of the
# @description hub's ArchiveChannel (store/channels_postgres.go, rdb 0092).
# @description Stamps channels.archived_at / archived_by and, at the same
# @description instant, every topic card of the channel that is not archived
# @description yet, so the hub's unarchive brings back exactly those cards.
# @description Nothing is removed: members, agents and messages stay. Refused:
# @description a default channel, a channel not created by a HUM-* (the rdb
# @description 0092 CHECK), and a channel whose topics link an OPEN issue
# @description (the hub closes those issues with the archive; this action
# @description does not, so archive that channel in the WUI instead). Values
# @description travel as psql variables, in the tenant's RLS scope.
# @description DRY_RUN=1 (default): reads the row in a READ ONLY transaction
# @description and prints it with the card count; changes nothing.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the tenant slug
# @param CHANNEL (required) - the channel id (slug)
# @param ARCHIVED_BY (optional) - the archived_by stamp, default operator
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=t1 CHANNEL=old-probe DRY_RUN=0 ./run -a do_spl_channel_archive
#------------------------------------------------------------------------------
do_spl_channel_archive() {
  do_require_bin yq psql || return 1
  local tenant="${TENANT_ID:-}" channel="${CHANNEL:-}" by="${ARCHIVED_BY:-operator}"
  spl_require_tenant_slug "$tenant" || return 1
  [[ "$channel" =~ ^[a-z0-9][a-z0-9-]{0,63}$ ]] || { do_log "FATAL CHANNEL must be a channel slug, got: '$channel'"; return 1; }
  [[ "$by" =~ ^[A-Za-z0-9][A-Za-z0-9@._:-]{0,63}$ ]] || { do_log "FATAL ARCHIVED_BY must be an id (letters, digits, @._:-), got: '$by'"; return 1; }
  case "$channel" in
    lobby | general | alerts | feedback | public | scheduled-runs | issues | tasks)
      do_log "FATAL #$channel is a default or reserved channel: it is never archived (channels-v1)"; return 1 ;;
  esac
  local dry=1
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_channel_archive_run "$tenant" "$channel" "$by" "$dry"
}

# The topic cards of the channel that are not archived: the earliest
# is_parent=1 row of each task (the hub's ArchiveChannel predicate).
# Functions, not top-level variables, so run.sh loads this file lazily.
_spl_channel_archive_cards_sql() {
  printf '%s' "m.tenant_id = :'tenant' AND m.channel = :'channel' AND m.archived_at IS NULL AND m.is_parent = 1
  AND NOT EXISTS (SELECT 1 FROM messages e WHERE e.tenant_id = m.tenant_id AND e.task_id = m.task_id
    AND e.is_parent = 1 AND (e.received_at, e.msg_id) < (m.received_at, m.msg_id))"
}
# The open, live, non-epic issues one of the channel's topics links
# (store/issue_follow.go issueFollowHit).
_spl_channel_archive_open_issues_sql() {
  printf '%s' "SELECT 1 FROM issues i JOIN issue_discussions d ON d.tenant_id = i.tenant_id AND d.number = i.number
  JOIN messages t ON t.tenant_id = d.tenant_id AND t.task_id = d.task_id
  WHERE i.tenant_id = :'tenant' AND t.channel = :'channel' AND t.is_parent = 1 AND d.origin_tenant IS NULL
    AND i.deleted_at IS NULL AND i.archived_at IS NULL
    AND i.status IN ('eval', 'todo', 'wip', 'blocked', 'onhold') AND i.kind NOT IN ('epic', 'feature')"
}

# _spl_channel_archive_run <tenant> <channel> <by> <dry>: read the row, refuse
# what the hub refuses, then (dry=0) stamp it in one transaction.
_spl_channel_archive_run() {
  local tenant="$1" channel="$2" by="$3" dry="$4" row cards open_issues
  cards="$(_spl_channel_archive_cards_sql)"; open_issues="$(_spl_channel_archive_open_issues_sql)"
  row="$(_spl_channel_archive_psql "$tenant" "$channel" "$by" <<SQL
BEGIN READ ONLY;
SET LOCAL app.tenant_id = :'tenant';
SELECT format('row | %s | %s | %s | archived_at=%s | cards=%s | open_issues=%s', c.tenant_id, c.channel_id, c.created_by,
  coalesce(c.archived_at::text, '-'),
  (SELECT count(*) FROM messages m WHERE $cards),
  (SELECT count(*) FROM ($open_issues) o))
FROM channels c WHERE c.tenant_id = :'tenant' AND c.channel_id = :'channel';
COMMIT;
SQL
)" || { do_log "FATAL read of #$channel in $tenant failed: $row"; return 1; }
  [[ "$row" == "row | "* ]] || { do_log "FATAL $tenant #$channel: no such channel ($GCP_ACCOUNT)"; return 1; }
  do_log "INFO $row"
  local created_by; created_by="$(cut -d'|' -f4 <<<"$row" | tr -d ' ')"
  [[ "$created_by" == HUM-* ]] || { do_log "FATAL #$channel was created by '$created_by', not a HUM-*: the rdb 0092 CHECK allows no archive"; return 1; }
  [[ "$row" == *"archived_at=- "* ]] || { do_log "OK $tenant #$channel is already archived: nothing to do ($GCP_ACCOUNT)"; return 0; }
  [[ "$row" == *"open_issues=0" ]] || { do_log "FATAL #$channel has topics that link open issues: archive it in the WUI, which closes them with it"; return 1; }
  if (( dry )); then
    do_log "OK DRY_RUN would archive $tenant #$channel as '$by' (no change made). Re-run with DRY_RUN=0."
    return 0
  fi
  _spl_channel_archive_write "$tenant" "$channel" "$by"
}

# _spl_channel_archive_write: the guarded stamp; every refusal is repeated in
# the WHERE, so a change between the read and the write archives nothing.
_spl_channel_archive_write() {
  local out cards open_issues
  cards="$(_spl_channel_archive_cards_sql)"; open_issues="$(_spl_channel_archive_open_issues_sql)"
  out="$(_spl_channel_archive_psql "$1" "$2" "$3" <<SQL
BEGIN;
SET LOCAL app.tenant_id = :'tenant';
WITH ch AS (
  UPDATE channels SET archived_at = now(), archived_by = :'by'
  WHERE tenant_id = :'tenant' AND channel_id = :'channel' AND archived_at IS NULL AND created_by LIKE 'HUM-%'
    AND NOT EXISTS ($open_issues)
  RETURNING archived_at),
cards AS (
  UPDATE messages m SET archived_at = now(), archived_by = :'by'
  WHERE EXISTS (SELECT 1 FROM ch) AND $cards
  RETURNING 1)
SELECT format('archived | channels=%s | cards=%s', (SELECT count(*) FROM ch), (SELECT count(*) FROM cards));
COMMIT;
SQL
)" || { do_log "FATAL archive of #$2 in $1 failed: $out"; return 1; }
  if [[ "$out" == *"channels=1 "* ]]; then
    do_log "OK $1 #$2 archived ($GCP_ACCOUNT): $out; the way back: its creator's Unarchive in the WUI (PUT /v1/channels/{channel}/unarchive)"
  else
    do_log "FATAL $1 #$2 changed since the read, nothing archived: $out"; return 1
  fi
}

_spl_channel_archive_psql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v tenant="$1" -v channel="$2" -v by="$3" 2>&1
}
