#!/bin/bash
#------------------------------------------------------------------------------
# @description Tag, once, the existing messages of ONE workspace with the
# @description issues they name (spec 212 row M2b, decision D2, SPL-9439):
# @description every message that is not archived, and not in an archived
# @description topic, gets the tags a message sent today gets, source
# @description auto_issue_backfill. It runs `spool message-tags-backfill`, the
# @description hub's own extractor on the hub DB: 500 messages per transaction
# @description in (ts, msg_id) order. Nothing is removed or changed; a second
# @description run writes nothing.
# @description DRY_RUN=1 (default): prints how many messages it would read and
# @description tag, writes nothing and takes no row lock.
# @description STOP: Ctrl-C, or a TERM to the spool process: the batch in hand
# @description is rolled back. RESUME: the last line names the cursor, pass it
# @description as MESSAGE_TAGS_AFTER; or run it again from the start.
# @description UNDO: MESSAGE_TAGS_CMD=undo deletes the back-filled tags only,
# @description never a manual one or one from a message's own write.
# @description Same path as do_spl_db_query: the env's project service account
# @description (never the owner account), the Cloud SQL proxy, the DSN in the
# @description environment only.
# @param ENV (required) - dev or prd (prd only with the owner's go)
# @param WORKSPACE (required) - the workspace (tenant) id
# @param DRY_RUN (optional) - 1 (default) or 0
# @param MESSAGE_TAGS_CMD (optional) - run (default) or undo
# @param MESSAGE_TAGS_AFTER (optional) - <ts>,<msg_id>: continue a stopped run after this message
# @param MESSAGE_TAGS_BATCH (optional) - messages (undo: tags) per transaction, 1..500, default 500
# @param MESSAGE_TAGS_SPOOL (optional) - the spool binary, default the state dir's
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=dev WORKSPACE=t1 ./run -a do_spl_message_tags_backfill
# @example ENV=dev WORKSPACE=t1 DRY_RUN=0 ./run -a do_spl_message_tags_backfill
# @example ENV=dev WORKSPACE=t1 MESSAGE_TAGS_CMD=undo DRY_RUN=0 ./run -a do_spl_message_tags_backfill
#------------------------------------------------------------------------------
do_spl_message_tags_backfill() {
  do_require_bin yq jq python3 || return 1
  local dry=1 lobby bin="${MESSAGE_TAGS_SPOOL:-}"
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  spl_message_tags_args || return 1
  do_spl_cloud_cnf || return 1
  lobby="$(yq -r '.env.hub.env.SPOOL_HUB_LOBBY_TASK_ID // "none"' "$SPL_CNF")" && [[ -n "$lobby" ]] ||
    { do_log "FATAL cannot read env.hub.env.SPOOL_HUB_LOBBY_TASK_ID in $SPL_CNF"; return 1; }
  if [[ -z "$bin" ]]; then
    spl_host_spool || return 1
    bin="$SPL_SPOOL"
  fi
  grep -q 'message-tags-backfill' <<<"$("$bin" help 2>&1)" ||
    { do_log "FATAL $bin has no message-tags-backfill verb: build it from origin/master (SPL_SPOOL_REBUILD=1) or set MESSAGE_TAGS_SPOOL"; return 1; }
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_MT_BIN="$bin" SPL_MT_LOBBY="$lobby" SPL_MT_DRY="$dry" spl_via_proxy _spl_message_tags_run
}

# spl_message_tags_args -> refuses a bad WORKSPACE, MESSAGE_TAGS_CMD,
# MESSAGE_TAGS_AFTER or MESSAGE_TAGS_BATCH.
spl_message_tags_args() {
  local cmd="${MESSAGE_TAGS_CMD:-run}" after="${MESSAGE_TAGS_AFTER:-}" batch="${MESSAGE_TAGS_BATCH:-500}"
  [[ "${WORKSPACE:-}" =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,62}$ ]] ||
    { do_log "FATAL WORKSPACE must be a workspace id, got: '${WORKSPACE:-}'"; return 1; }
  [[ "$cmd" == run || "$cmd" == undo ]] || { do_log "FATAL MESSAGE_TAGS_CMD must be run or undo, got: '$cmd'"; return 1; }
  [[ "$batch" =~ ^[1-9][0-9]{0,2}$ ]] && ((batch <= 500)) ||
    { do_log "FATAL MESSAGE_TAGS_BATCH must be 1..500, got: '$batch'"; return 1; }
  [[ -z "$after" ]] && return 0
  [[ "$cmd" == run ]] || { do_log "FATAL MESSAGE_TAGS_AFTER is for a run; a stopped undo is continued by running it again"; return 1; }
  [[ "$after" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]{8,18}Z,[0-9a-f-]{36}$ ]] ||
    { do_log "FATAL MESSAGE_TAGS_AFTER must be <ts>,<msg_id> as a stopped run printed it, got: '$after'"; return 1; }
}

# _spl_message_tags_run -> runs the verb with the DSN of $SPL_PROXY_DSN in its
# environment (never argv). Its progress lines are logged as they come; the
# last one is what a stopped run has committed.
_spl_message_tags_run() {
  local cmd="${MESSAGE_TAGS_CMD:-run}" rc=0 line last="" tmp out
  local -a args=(--tenant "$WORKSPACE" --batch "${MESSAGE_TAGS_BATCH:-500}")
  if [[ "$cmd" == undo ]]; then args+=(--undo); else args+=(--lobby "$SPL_MT_LOBBY"); fi
  [[ -z "${MESSAGE_TAGS_AFTER:-}" ]] || args+=(--after "$MESSAGE_TAGS_AFTER")
  [[ "$SPL_MT_DRY" == 1 ]] || args+=(--write)
  tmp="$(mktemp -d)" || return 1
  # Ctrl-C reaches the verb too: it ends, and this reads on to say where.
  trap : INT
  while IFS= read -r line; do
    if [[ "$line" == "progress "* ]]; then last="${line#progress }"; do_log "INFO $ENV $WORKSPACE $cmd so far: $last"
    else do_log "WARN $line"; fi
  done < <(SPOOL_HUB_DB_DSN="$SPL_PROXY_DSN" "$SPL_MT_BIN" message-tags-backfill "${args[@]}" 2>&1 >"$tmp/out"; echo $? >"$tmp/rc")
  trap - INT
  rc="$(cat "$tmp/rc" 2>/dev/null)"; out="$(cat "$tmp/out" 2>/dev/null)"; rm -rf "$tmp"
  if [[ "$rc" != 0 ]] || ! jq -e .batches >/dev/null 2>&1 <<<"$out"; then
    spl_message_tags_stopped "$cmd" "${rc:-?}" "$last"
    return 1
  fi
  spl_message_tags_report "$cmd" "$out"
}

# spl_message_tags_stopped <cmd> <rc> <last progress json> -> what is
# committed and how to go on.
spl_message_tags_stopped() {
  local cursor=""
  [[ "$1" == run && -n "$3" ]] && cursor="$(jq -r '"\(.after_ts),\(.after_id)"' <<<"$3")"
  if [[ "$SPL_MT_DRY" == 1 ]]; then do_log "FATAL $ENV $WORKSPACE the count stopped (rc $2); nothing written"
  elif [[ -z "$3" ]]; then do_log "FATAL $ENV $WORKSPACE $1 stopped (rc $2) before its first commit; nothing written"
  else do_log "FATAL $ENV $WORKSPACE $1 stopped (rc $2); committed: $3. Continue with the same command${cursor:+ and MESSAGE_TAGS_AFTER=$cursor}"; fi
}

# spl_message_tags_report <cmd> <json> -> the totals line.
spl_message_tags_report() {
  local what
  if [[ "$1" == undo ]]; then what="$(jq -r '"back-filled tags=\(.links)"' <<<"$2")"
  else what="$(jq -r '"messages read=\(.read) to tag=\(.messages) tags=\(.tags) batches=\(.batches)"' <<<"$2")"; fi
  if [[ "$SPL_MT_DRY" == 1 ]]; then
    do_log "OK DRY_RUN $ENV $WORKSPACE $1: $what; nothing written. Re-run with DRY_RUN=0."
  else
    do_log "OK $ENV $WORKSPACE $1 committed: $what (${GCP_ACCOUNT:-})"
  fi
}
