#!/bin/bash
#------------------------------------------------------------------------------
# @description Give the channel seats back-filled before SPL-7368 the delivery
# @description rows their back-fill never wrote (SPL-7540). A box's hub-tail
# @description (BoxTaskEnvelopes) returns what the box sent, was addressed or
# @description has a delivery row for; until SPL-7368 the invite back-fill
# @description wrote the recv frames but no row, so a seat invited after a
# @description post holds it in its inbox and its hub-tail of the topic still
# @description reads empty (rc 0). Since SPL-7368 the hub writes the rows;
# @description this action writes the missing ones for seats stamped before.
# @description
# @description THE RULE, the hub's back-fill (internal/hub/backfill.go) replayed
# @description at each seat's own stamp T: an invited seat (origin invite) that
# @description was really back-filled (backfilled_at after subscribed_at; rdb
# @description 0066 stamped the older seats with subscribed_at and sent them
# @description nothing), stamped before STAMPED_BEFORE; the channel's signed
# @description rows received up to T, alive at T and not archived, of a topic
# @description active in the BACKFILL_WINDOW_HOURS before T, the newest
# @description BACKFILL_MAX of them (ChannelBackfill); of those only an
# @description envelope whose SIGNED channel tag is the seat's channel
# @description (backfillable), still alive now. A box with a box lock is
# @description skipped whole (its lock withheld posts; counted as locked). A
# @description row the box sent or was addressed needs nothing: its tail
# @description returns it already. No box gets a row for a channel none of its
# @description agents was seated in.
# @description
# @description THE ROW, as RecordBackfillDeliveries writes it: state sent, acked
# @description (never re-sent), received, sent and acked at T, expiring a queue
# @description TTL (168 h) from now; ON CONFLICT DO NOTHING, so a live row stays
# @description as it is and a second run inserts 0. One statement, under
# @description app.rls_scope operator (every workspace, or the named ones).
# @description
# @description DRY_RUN=1 (default) prints workspace|seats|locked_seats|missing,
# @description read only. DRY_RUN=0 prints workspace|inserted after the write.
# @description Message ids and bodies are never printed.
# @param ENV (required) - dev or prd
# @param TENANT_IDS (optional) - space- or comma-separated workspaces; default every workspace
# @param STAMPED_BEFORE (optional) - only seats stamped before it; default 2026-12-07T23:58:00Z (SPL-7368 live in dev and prd)
# @param BACKFILL_WINDOW_HOURS (optional) - the hub's SPOOL_HUB_BACKFILL_WINDOW in hours, default 168
# @param BACKFILL_MAX (optional) - the hub's SPOOL_HUB_BACKFILL_MAX, default 200
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev ./run -a do_spl_backfill_delivery_repair
# @example ENV=dev DRY_RUN=0 ./run -a do_spl_backfill_delivery_repair
#------------------------------------------------------------------------------
do_spl_backfill_delivery_repair() {
  do_require_bin yq psql || return 1
  do_spl_cloud_cnf || return 1
  local dry=1 t tenants before="${STAMPED_BEFORE:-2026-12-07T23:58:00Z}"
  local window="${BACKFILL_WINDOW_HOURS:-168}" max="${BACKFILL_MAX:-200}"
  local -a tlist=()
  # Pure bash split (no quote parsing, no globbing) of one line; a set
  # TENANT_IDS with a newline, ending in a comma (an empty last item) or
  # naming no workspace fails closed rather than narrowing or widening.
  if [[ -n "${TENANT_IDS:-}" ]]; then
    [[ "$TENANT_IDS" != *$'\n'* ]] || { do_log "FATAL TENANT_IDS must be one line, got: '$TENANT_IDS'"; return 1; }
    [[ ! "$TENANT_IDS" =~ ,[[:space:]]*$ ]] || { do_log "FATAL TENANT_IDS ends in an empty item, got: '$TENANT_IDS'"; return 1; }
    IFS=$', \t' read -r -a tlist <<<"$TENANT_IDS"
    (( ${#tlist[@]} )) || { do_log "FATAL TENANT_IDS names no workspace, got: '$TENANT_IDS'"; return 1; }
    for t in "${tlist[@]}"; do spl_require_tenant_slug "$t" || return 1; done
  fi
  printf -v tenants '%s ' "${tlist[@]}"; tenants="${tenants% }"
  [[ "$before" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] ||
    { do_log "FATAL STAMPED_BEFORE must be YYYY-MM-DDTHH:MM:SSZ, got: '$before'"; return 1; }
  [[ "$window" =~ ^[1-9][0-9]{0,4}$ ]] || { do_log "FATAL BACKFILL_WINDOW_HOURS must be a whole number of hours, got: '$window'"; return 1; }
  [[ "$max" =~ ^[1-9][0-9]{0,4}$ ]] || { do_log "FATAL BACKFILL_MAX must be a positive whole number, got: '$max'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi

  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_BDR_TENANTS="$tenants" SPL_BDR_BEFORE="$before" SPL_BDR_WINDOW="$window" SPL_BDR_MAX="$max" SPL_BDR_DRY="$dry" \
    spl_via_proxy _spl_backfill_delivery_repair_run
}

# _spl_backfill_delivery_repair_run: the count (always, read only) and, unless
# SPL_BDR_DRY, the insert. Values reach psql as -v variables only.
_spl_backfill_delivery_repair_run() {
  local scope="${SPL_BDR_TENANTS:-every workspace}" out
  local -a v=(-v tenants="$SPL_BDR_TENANTS" -v before="$SPL_BDR_BEFORE" -v window_h="$SPL_BDR_WINDOW" -v max="$SPL_BDR_MAX")
  out="$(_spl_bdr_count_sql |
    PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 "${v[@]}")" ||
    { do_log "FATAL cannot count the missing back-fill delivery rows in $ENV ($scope)"; return 1; }
  do_log "INFO $ENV ($scope), seats stamped before $SPL_BDR_BEFORE, window ${SPL_BDR_WINDOW}h, max $SPL_BDR_MAX:"
  printf 'workspace|seats|locked_seats|missing\n'
  [[ -z "$out" ]] || printf '%s\n' "$out"
  if (( SPL_BDR_DRY )); then
    do_log "OK DRY_RUN $(awk -F'|' '{s += $4} END {print s + 0}' <<<"$out") missing delivery row(s) in $ENV; nothing was written. Re-run with DRY_RUN=0."
    return 0
  fi
  out="$(_spl_bdr_insert_sql | spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 "${v[@]}")" ||
    { do_log "FATAL the insert failed in $ENV ($scope); nothing was committed"; return 1; }
  printf 'workspace|inserted\n'
  [[ -z "$out" ]] || printf '%s\n' "$out"
  do_log "OK inserted $(awk -F'|' '{s += $2} END {print s + 0}' <<<"$out") back-fill delivery row(s) in $ENV ($GCP_ACCOUNT)"
}

# _spl_bdr_owed_cte: the WITH list both statements share: `seat` (the seats in
# scope, locked or not) and `owed`, one (tenant_id, msg_id, box_id, t) per
# missing row. A read-only transaction may CREATE nothing, so it is text.
_spl_bdr_owed_cte() {
  cat <<'SQL'
WITH seat AS (
  SELECT cs.tenant_id, cs.channel_id, cs.box_id, cs.agent_id, cs.backfilled_at AS t,
         EXISTS (SELECT 1 FROM box_locks l WHERE l.tenant_id = cs.tenant_id AND l.box_id = cs.box_id) AS locked
    FROM channel_subscriptions cs
   WHERE cs.origin = 'invite' AND cs.backfilled_at > cs.subscribed_at
     AND cs.backfilled_at < :'before'::timestamptz
     AND (:'tenants' = '' OR cs.tenant_id = ANY (string_to_array(:'tenants', ' ')))),
ranked AS (
  SELECT s.tenant_id, s.channel_id, s.box_id, s.t, m.msg_id, m.from_box, m.to_box, m.expires_at,
         CASE WHEN pg_input_is_valid(convert_from(m.env, 'UTF8'), 'jsonb')
              THEN convert_from(m.env, 'UTF8')::jsonb END AS e,
         row_number() OVER (PARTITION BY s.tenant_id, s.channel_id, s.box_id, s.agent_id
                            ORDER BY m.received_at DESC, m.msg_id DESC) AS rn
    FROM seat s
    JOIN messages m ON m.tenant_id = s.tenant_id AND m.channel = s.channel_id
   WHERE NOT s.locked AND m.env_sig <> '' AND m.archived_at IS NULL
     AND m.received_at <= s.t AND m.expires_at > s.t
     AND m.task_id IN (SELECT a.task_id FROM messages a
                        WHERE a.tenant_id = s.tenant_id AND a.channel = s.channel_id
                          AND a.received_at >= s.t - make_interval(hours => :'window_h'::int)
                          AND a.received_at <= s.t)),
owed AS (
  SELECT DISTINCT ON (r.tenant_id, r.msg_id, r.box_id) r.tenant_id, r.msg_id, r.box_id, r.t
    FROM ranked r
   WHERE r.rn <= :'max'::int AND r.expires_at > now()
     AND r.from_box <> r.box_id AND r.to_box <> r.box_id
     AND coalesce(r.e ->> 'sig', '') <> ''
     AND CASE WHEN r.e ->> 'channel' = 'general' THEN 'lobby' ELSE r.e ->> 'channel' END = r.channel_id
     AND NOT EXISTS (SELECT 1 FROM deliveries d
                      WHERE d.tenant_id = r.tenant_id AND d.msg_id = r.msg_id AND d.to_box = r.box_id)
   ORDER BY r.tenant_id, r.msg_id, r.box_id, r.t)
SQL
}

# _spl_bdr_count_sql: workspace|seats|locked_seats|missing, read only.
_spl_bdr_count_sql() {
  printf "BEGIN TRANSACTION READ ONLY;\nSET LOCAL app.rls_scope = 'operator';\n"
  _spl_bdr_owed_cte
  cat <<'SQL'
SELECT s.tenant_id, count(*), count(*) FILTER (WHERE s.locked),
       (SELECT count(*) FROM owed o WHERE o.tenant_id = s.tenant_id)
  FROM seat s GROUP BY s.tenant_id ORDER BY s.tenant_id;
ROLLBACK;
SQL
}

# _spl_bdr_insert_sql: the rows as RecordBackfillDeliveries writes them, in
# one statement; workspace|inserted, then COMMIT.
_spl_bdr_insert_sql() {
  printf "BEGIN;\nSET LOCAL app.rls_scope = 'operator';\n"
  _spl_bdr_owed_cte
  cat <<'SQL'
, ins AS (
  INSERT INTO deliveries (tenant_id, msg_id, to_box, state, received_at, expires_at, sent_at, acked_at)
  SELECT o.tenant_id, o.msg_id, o.box_id, 'sent', o.t, now() + interval '168 hours', o.t, o.t FROM owed o
  ON CONFLICT (tenant_id, msg_id, to_box) DO NOTHING
  RETURNING tenant_id)
SELECT tenant_id, count(*) FROM ins GROUP BY tenant_id ORDER BY tenant_id;
COMMIT;
SQL
}
