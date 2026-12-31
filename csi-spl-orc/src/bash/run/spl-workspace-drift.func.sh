#!/bin/bash
#------------------------------------------------------------------------------
# @description The drift check (spec 158 R6, section 7.3, rows T15 and T16,
# @description SPL-5034): every workspace stays on the baseline
# @description (spl_workspace_baseline, section 7.1 items 1-5, plus the
# @description box-wui pin of 10.6 and the host of 10.5). That list drives
# @description the run: an item is checked only while it is on the list, its
# @description <who acts> column says whether this box repairs its own row,
# @description and an item on the list with no check here is itself reported
# @description (item baseline). One read-only
# @description operator-scope query reads the facts: each workspace that is
# @description not suspended or archived, the fleet desk boxes and their live
# @description pins, the role seats' roster rows, their missing channel
# @description memberships, the open tenant_hosts rows and each fleet desk
# @description box's host report. Test workspaces (spl_test_workspace, the
# @description sweep's rule) are left out; `system` is exempt from the
# @description box-wui pin only (10.6 item 4). Each row off the baseline is either
# @description   repaired - this box's own pin (do_spl_desk_fleet_seat, needs
# @description              TENANT_ID), a role seat live here and missing from
# @description              a roster (do_spl_desk_up), or this box's missing
# @description              channel membership (do_spl_dispatch_subscribe)
# @description   reported - everything else, and an own row whose repair did
# @description              not hold on the next run: ONE spool blocker per run
# @description              to the orchestrator, task workspace-drift. A row
# @description              repeats when it is new and again after
# @description              WORKSPACE_DRIFT_REALERT seconds while it stays
# @description              (memory: <spool root>/dispatch/workspace-drift.state)
# @description A box whose never_workspaces lists a workspace (SPL-7916,
# @description spl_desk_never_pairs) needs no pin there, and this box then seats
# @description no role agent in it; limits that do not read repair neither,
# @description with one WARN. The operator workspace (TENANT_ID) is exempt.
# @description The check never flips fleet_seating (the backfill's job, row
# @description T12) and never restarts or re-seats a desk on another box; the
# @description channel repair is the dispatch subscribe spec 7.3 names, which
# @description subscribes the role seats of every fleet box. Item 5 (T16, measured on
# @description dev 2026-11-29, spec 7.1: each of 10 host reports held the
# @description .version floor its spool was built with, not the minted
# @description release) accepts the floor on origin/master and the newest
# @description release on origin/master. Item 4 is checked only when
# @description do_spl_dispatch_tenants exists, exits 0 and prints a workspace. In fleet mode only
# @description the dispatch lease holder's machine sends; every box repairs
# @description its own rows. Dry run unless DRY_RUN=0: the report and the plan,
# @description nothing repaired, sent or written. The desk-reconcile cron runs it
# @description when DESK_WORKSPACE_DRIFT=1 (ships off, spec 158 section 8 item 3).
# @param ENV (required) - dev or prd
# @param TENANT_ID (optional) - the operator workspace, for the own pin repair (do_spl_desk_fleet_seat)
# @param DESK_BOX (optional) - this box's desk box id, default spl_desk_box_default
# @param HOST_WAIT_LIMIT (optional) - minutes a pending host may wait before it is stuck, default 30 (spec 10.5)
# @param WORKSPACE_DRIFT_REALERT (optional) - seconds before a row still off the baseline is reported again, default 3600
# @param WORKSPACE_DRIFT_RELEASES (optional) - the spool versions that count as current, space separated; default the .version and the newest v-tag of origin/master
# @param WORKSPACE_DRIFT_TO (optional) - who gets the blocker, default LEASE_ORCH (lease.conf), else the orchestrator seat
# @param WORKSPACE_DRIFT_FROM (optional) - the sender, default the agent id this caller's process chain proves (spool-send.sh sends only as the caller, SPL-7850), else WORKSPACE_DRIFT_TO (a cron job)
# @param WORKSPACE_DRIFT_ROWS_FILE (optional) - read the facts from this file, not the hub DB (tests)
# @param WORKSPACE_DRIFT_SEND (optional) - the spool sender script (tests)
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd ./run -a do_spl_workspace_drift
# @example ENV=dev TENANT_ID=t1 DRY_RUN=0 ./run -a do_spl_workspace_drift
#------------------------------------------------------------------------------
declare -F spl_workspace_baseline >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-workspace-baseline.func.sh"
declare -F spl_desk_never_pairs >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-desk-never-ws.func.sh"

do_spl_workspace_drift() {
  declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"
  [[ "${ENV:-}" =~ ^(dev|prd)$ ]] || { do_log "FATAL ENV must be dev or prd"; return 1; }
  local v dry="${DRY_RUN:-1}"
  for v in WORKSPACE_DRIFT_REALERT HOST_WAIT_LIMIT; do
    [[ -z "${!v:-}" || "${!v}" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL $v must be a positive integer, got: '${!v}'"; return 1; }
  done
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  spl_lease_init ro || return 1
  spl_lease_conf
  WSD_TO="${WORKSPACE_DRIFT_TO:-${LEASE_ORCH:-$(spl_role_seat 1)}}"
  WSD_FROM="${WORKSPACE_DRIFT_FROM:-$(spl_wsd_proven_id)}"
  WSD_FROM="${WSD_FROM:-$WSD_TO}"
  WSD_BOX="${DESK_BOX:-$(spl_desk_box_default)}"
  for v in "$WSD_TO" "$WSD_FROM"; do
    [[ "$v" =~ ^[A-Za-z0-9][A-Za-z0-9._@-]*$ ]] || { do_log "FATAL '$v' is not an agent id"; return 1; }
  done
  [[ "$WSD_BOX" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL DESK_BOX '$WSD_BOX' is not a box id"; return 1; }
  WSD_SEND=1
  if (( ! dry )) && [[ -z "${WORKSPACE_DRIFT_TO:-}" ]] && spl_lease_read && spl_lease_remote; then
    do_log "INFO the fleet's dispatch lease is held by $LH: this machine repairs its own rows and reports nothing"
    WSD_SEND=0
  fi
  local tmp rc=0
  tmp="$(mktemp -d)" || return 1
  if (( dry )); then
    spl_wsd_run "$tmp" 0 || rc=1
  else
    mkdir -p "$LEASE_DIR" || { do_log "FATAL cannot create $LEASE_DIR"; rm -rf "$tmp"; return 1; }
    ( flock -n 9 || { do_log "INFO another drift check holds $LEASE_DIR/workspace-drift.lock - skipped"; exit 0; }
      spl_wsd_run "$tmp" 1 ) 9> "$LEASE_DIR/workspace-drift.lock" || rc=1
  fi
  rm -rf "$tmp"
  return $rc
}

# spl_wsd_run <tmp> <deliver>: read, judge, report, repair, alarm.
spl_wsd_run() {
  local tmp="$1" deliver="$2" rc=0 i w b d
  spl_wsd_facts "$tmp/facts" || return 1
  spl_wsd_eval "$tmp/facts" "$tmp" >"$tmp/drift" || return 1
  echo "## Workspace drift $ENV on $WSD_BOX: $(wc -l <"$tmp/drift") row(s) off the baseline (spl_workspace_baseline)"
  spl_wsd_table "$tmp/drift"
  spl_wsd_pick "$tmp/drift" "$tmp"
  if (( ! deliver )); then
    while IFS=$'\t' read -r i w b d _; do echo "PLAN repair $i $w $b: $d"; done <"$tmp/repair"
    [[ -s "$tmp/alert" ]] && echo "PLAN blocker to $WSD_TO: $(wc -l <"$tmp/alert") row(s)"
    do_log "OK DRY_RUN nothing was repaired, sent or written. Re-run with DRY_RUN=0."
    return 0
  fi
  [[ -s "$tmp/repair" ]] && { spl_wsd_repair "$tmp/repair" || rc=1; }
  if [[ -s "$tmp/alert" ]]; then
    spl_wsd_body "$tmp/alert" >"$tmp/alert.md"
    spl_wsd_send "$tmp/alert.md" ||
      { do_log "FATAL the drift report to $WSD_TO was not delivered; it repeats on the next run"; return 1; }
  fi
  mv -f "$tmp/state.new" "$LEASE_DIR/workspace-drift.state"
  return $rc
}

# spl_wsd_facts <out>: the fact lines (tab separated, kind first), read-only.
spl_wsd_facts() {
  if [[ -n "${WORKSPACE_DRIFT_ROWS_FILE:-}" ]]; then
    cp "$WORKSPACE_DRIFT_ROWS_FILE" "$1" || { do_log "FATAL cannot read WORKSPACE_DRIFT_ROWS_FILE $WORKSPACE_DRIFT_ROWS_FILE"; return 1; }
    return 0
  fi
  do_require_bin yq psql || return 1
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_wsd_read "$1" || { do_log "FATAL could not read the workspaces of $ENV"; return 1; }
}

# The facts, one statement each:
#   ws <tenant> <fleet_seating t|f> <notice t|f> <box-wui pin t|f>
#   fbox <box>                      a fleet desk box (fleet_desk_boxes)
#   pin <tenant> <box>              a fleet desk box's live pin
#   seat <tenant> <box> <agent>     a role seat's roster row (any vendor letter)
#   nosub <tenant> <channel> <agent> <box>  a rostered role seat not in a live channel
#   host <tenant> <status> <minutes since requested>  an open tenant_hosts row
#   ver <box> <spool version>       a fleet desk box's newest host report
_spl_wsd_read() {
  PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
    psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 -v rs="$(spl_wsd_role_rx)" >/dev/null <<SQL
BEGIN READ ONLY;
SET LOCAL app.rls_scope = 'operator';
\\o $1
SELECT 'ws', t.tenant_id, CASE WHEN t.fleet_seating THEN 't' ELSE 'f' END,
       CASE WHEN EXISTS (SELECT 1 FROM messages m WHERE m.tenant_id = t.tenant_id
                            AND m.msg_id = spool_public_notice_id(t.tenant_id)) THEN 't' ELSE 'f' END,
       CASE WHEN EXISTS (SELECT 1 FROM pins p WHERE p.tenant_id = t.tenant_id AND p.box_id = 'box-wui'
                            AND p.revoked_at IS NULL) THEN 't' ELSE 'f' END
  FROM tenants t WHERE t.suspended_at IS NULL AND t.archived_at IS NULL ORDER BY 2;
SELECT 'fbox', f.box_id FROM fleet_desk_boxes f ORDER BY 2;
SELECT 'pin', p.tenant_id, p.box_id FROM pins p JOIN fleet_desk_boxes f ON f.box_id = p.box_id
 WHERE p.revoked_at IS NULL ORDER BY 2, 3;
SELECT 'seat', r.tenant_id, r.box_id, r.agent_id FROM roster r WHERE r.agent_id ~ :'rs' ORDER BY 2, 3, 4;
SELECT 'nosub', r.tenant_id, c.channel_id, r.agent_id, r.box_id
  FROM roster r
  JOIN tenants t ON t.tenant_id = r.tenant_id AND t.fleet_seating
   AND t.suspended_at IS NULL AND t.archived_at IS NULL
  JOIN channels c ON c.tenant_id = r.tenant_id AND c.deleted_at IS NULL AND c.archived_at IS NULL
   AND c.humans_only_at IS NULL AND c.channel_id NOT IN ('issues', 'tasks')
 WHERE r.agent_id ~ :'rs'
   AND NOT EXISTS (SELECT 1 FROM channel_subscriptions s
                    WHERE s.tenant_id = r.tenant_id AND s.channel_id = c.channel_id
                      AND s.agent_id = r.agent_id AND s.box_id = r.box_id AND s.origin <> 'removed'
                      AND NOT (s.origin = 'announce' AND s.channel_id IN ('lobby', 'alerts', 'feedback')))
 ORDER BY 2, 3, 4, 5;
SELECT 'host', h.tenant_id, h.status, floor(extract(epoch FROM now() - h.requested_at) / 60)::bigint
  FROM tenant_hosts h WHERE h.status IN ('pending', 'failed', 'removing') ORDER BY 2;
SELECT DISTINCT ON (x.box_id) 'ver', x.box_id, coalesce(x.sheet->'runtimes'->>'spool', '')
  FROM box_facts x JOIN fleet_desk_boxes f ON f.box_id = x.box_id
 ORDER BY x.box_id, x.reported_at DESC;
\\o
COMMIT;
SQL
}

# spl_wsd_role_seats: the role seat ids (spl_role_seat 1..3), one per line.
spl_wsd_role_seats() {
  local n
  for n in 1 2 3; do spl_role_seat "$n" && echo; done | awk 'NF && !seen[$0]++'
}

# spl_wsd_role_aliases: the other vendor letters' ids of the role seats
# (spl_role_seat_ids: c-001 -> a-001 g-001 m-001 q-001), one per line. A row
# of one is that role seat (its roster row already counts for item seat), so
# its missing channel membership is not reported while another id of that
# number on the same (workspace, box) is a member (SPL-8731: 36 a-001 / a-003
# rows on prd were reported off the baseline); a sole alias is (R7 W1).
spl_wsd_role_aliases() {
  local s
  while read -r s; do spl_role_seat_ids "$s" | grep -vxF -- "$s"; done < <(spl_wsd_role_seats)
}

# spl_wsd_role_rx: a roster agent id holding one of the role seats under any
# vendor letter (c-001 -> [a-z]-001), as the dispatch subscribe counts them.
spl_wsd_role_rx() {
  printf '^[a-z]-(%s)$' "$(spl_wsd_role_seats | sed 's/^[a-z]-//' | paste -sd'|')"
}

# spl_wsd_releases: the spool versions that count as current (item 5).
spl_wsd_releases() {
  if [[ -n "${WORKSPACE_DRIFT_RELEASES+x}" ]]; then echo "$WORKSPACE_DRIFT_RELEASES"; return 0; fi
  local floor tag
  floor="$(git -C "$APP_PATH" show origin/master:.version 2>/dev/null | tr -d '[:space:]')"
  tag="$(git -C "$APP_PATH" describe --tags --abbrev=0 --match 'v[0-9]*' origin/master 2>/dev/null)"
  tag="${tag#v}"; tag="${tag%%-c*}"
  echo "$floor $tag"
}

# spl_wsd_dispatch <out>: the workspaces do_spl_dispatch_tenants prints, one
# per line; rc 1 when that action is absent, fails or prints nothing, so a
# broken list never reports every workspace as missing (R7 N3).
spl_wsd_dispatch() {
  local out
  declare -F do_spl_dispatch_tenants >/dev/null || return 1
  out="$( (do_spl_dispatch_tenants) 2>/dev/null)" || return 1
  tr -s ' \t,' '\n\n\n' <<<"$out" | awk 'NF' >"$1"
  [[ -s "$1" ]]
}

# spl_wsd_eval <facts> <tmp>: the rows off the baseline, sorted:
#   <item> <workspace> <box or seat> <detail> <own: 1 this box repairs it>
spl_wsd_eval() {
  local facts="$1" tmp="$2" w skip="" here rel
  while read -r w; do spl_test_workspace "$w" && skip+=" $w"; done < <(awk -F'\t' '$1 == "ws" { print $2 }' "$facts")
  here="$(spl_desk_fleet_role_seats 2>/dev/null | tr '\n' ' ')"
  rel="$(spl_wsd_releases)"
  spl_workspace_baseline >"$tmp/baseline" || return 1
  : >"$tmp/dispatch"
  spl_wsd_dispatch "$tmp/dispatch" || { : >"$tmp/dispatch"; do_log "INFO item dispatch (7.1.4) not checked: do_spl_dispatch_tenants is absent, failed or printed nothing" >&2; }
  spl_desk_never_pairs "$WSD_BOX" >"$tmp/never" || echo "* $WSD_BOX" >"$tmp/never"
  ! grep -qxF -- "* $WSD_BOX" "$tmp/never" || do_log "WARN the limits of $WSD_BOX do not read: no pin and no seat is repaired here (but in the operator workspace) until they do" >&2
  [[ -n "${rel// /}" ]] || do_log "WARN item spool_version (7.1.5) not checked: no .version or v-tag on origin/master" >&2
  awk -F'\t' -v OFS='\t' -v box="$WSD_BOX" -v ids="$(spl_wsd_role_seats | tr '\n' ' ')" -v here="$here" \
    -v rel="$rel" -v skip="$skip" -v alias="$(spl_wsd_role_aliases | tr '\n' ' ')" -v lim="${HOST_WAIT_LIMIT:-30}" -v dispf="$tmp/dispatch" -v basef="$tmp/baseline" -v neverf="$tmp/never" -v op="${TENANT_ID:-}" -f <(spl_wsd_eval_awk) "$facts" | sort
}

spl_wsd_eval_awk() {
  cat <<'AWK'
# out: one row, only for an item on the list; "box" in its <who acts> column
# lets this box repair its own row, anything else is reported.
function out(i, w, b, d, o) { if (i in on) print i, w, b, d, (who[i] == "box" ? o : 0) }
# never: box b's never_workspaces lists workspace w, or ("*") does not read.
function never(w, b) { return w != op && ((w " " b) in NV || ("* " b) in NV) }
# covered: an alias row (a-001 for c-001) is that role seat only when its
# (workspace, box) rosters another id of the same number that IS a member of
# the channel (no nosub row); a sole alias missing it is reported (R7 W1).
function covered(t, c, x, b,   s, X, m, j) { s = x; sub(/^[a-z]-/, "", s); m = split(RI[t, b, s], X, " ")
  for (j = 1; j <= m; j++) if (X[j] != x && !((t, c, X[j], b) in NB)) return 1
  return 0 }
BEGIN { nk = split("fleet_seating notice pin seat channel dispatch spool_version wui_pin host", K, " ")
  for (k = 1; k <= nk; k++) chk[K[k]] = 1
  while ((getline l < basef) > 0) { split(l, a, "\t"); if (a[1] == "") continue; on[a[1]] = 1; who[a[1]] = a[3]
    if (!(a[1] in chk)) print "baseline", "-", a[1], "item on spl_workspace_baseline with no check in do_spl_workspace_drift", 0 }
  n = split(ids, I, " "); split(rel, R, " "); for (k in R) okv[R[k]] = 1
  split(skip, S, " "); for (k in S) sk[S[k]] = 1; split(alias, AA, " "); for (k in AA) al[AA[k]] = 1; split(here, H, " "); for (k in H) hr[H[k]] = 1
  while ((getline l < neverf) > 0) NV[l] = 1
  while ((getline l < dispf) > 0) { dchk = 1; dp[l] = 1 } }
$1 == "ws" && !($2 in sk) { W[++nw] = $2; fl[$2] = $3; no[$2] = $4; wp[$2] = $5 }
$1 == "fbox" { B[++nb] = $2 }
$1 == "pin" { P[$2, $3] = 1 }
$1 == "seat" { s = $4; sub(/^[a-z]-/, "", s); SN[$2, s] = 1; RI[$2, $3, s] = RI[$2, $3, s] " " $4 }
$1 == "nosub" && !($2 in sk) { NU[++nr] = $2 SUBSEP $3 SUBSEP $4 SUBSEP $5; NB[$2, $3, $4, $5] = 1 }
$1 == "host" { HS[$2] = $3; HA[$2] = $4 }
$1 == "ver" { V[$2] = $3 }
END {
  for (i = 1; i <= nw; i++) { w = W[i]
    if (fl[w] != "t") out("fleet_seating", w, "-", "fleet_seating is false", 0)
    if (no[w] != "t") out("notice", w, "-", "no #public notice", 0)
    if (wp[w] != "t" && w != "system") out("wui_pin", w, "box-wui", "no live box-wui pin", 0)
    if ((w in HS) && (HS[w] == "failed" || HA[w] >= lim)) out("host", w, "-", "tenant_hosts " HS[w] " since " HA[w] " min", 0)
    if (fl[w] != "t") continue
    if (dchk && !(w in dp)) out("dispatch", w, "-", "not printed by do_spl_dispatch_tenants", 0)
    for (j = 1; j <= nb; j++) if (!((w, B[j]) in P) && (w == op || !((w " " B[j]) in NV))) out("pin", w, B[j], "no live pin", B[j] == box && !never(w, box) ? 1 : 0)
    for (j = 1; j <= n; j++) { s = I[j]; sub(/^[a-z]-/, "", s)
      if ((w, s) in SN) continue
      if ((I[j] in hr) && !never(w, box)) out("seat", w, I[j] "@" box, "role seat in no roster row", 1)
      else out("seat", w, I[j], "role seat in no roster row", 0) } }
  for (i = 1; i <= nr; i++) { split(NU[i], a, SUBSEP)
    if ((a[3] in al) && covered(a[1], a[2], a[3], a[4])) continue
    k = a[1] SUBSEP a[3] "@" a[4]; if (!(k in NS)) NK[++nn] = k; NS[k] = NS[k] " #" a[2] }
  for (i = 1; i <= nn; i++) { split(NK[i], a, SUBSEP)
    if (!(a[1] in fl) || fl[a[1]] != "t") continue
    b = a[2]; sub(/^.*@/, "", b)
    out("channel", a[1], a[2], "not a member of" NS[NK[i]], b == box ? 1 : 0) }
  if (rel ~ /[0-9]/) for (j = 1; j <= nb; j++) {
    if (!(B[j] in V)) out("spool_version", "-", B[j], "no host report", 0)
    else if (!(V[B[j]] in okv)) out("spool_version", "-", B[j], "spool " V[B[j]] ", current: " rel, 0) } }
AWK
}

# spl_wsd_table <rows>: the markdown table, or a line saying none.
spl_wsd_table() {
  [[ -s "$1" ]] || { echo; echo "none"; return 0; }
  echo
  echo "| item | workspace | box or seat | detail |"
  echo "|---|---|---|---|"
  awk -F'\t' '{ printf "| %s | %s | %s | %s |\n", $1, $2, $3, $4 }' "$1"
}

# spl_wsd_pick <rows> <tmp>: $tmp/repair (own rows not repaired before),
# $tmp/alert (rows to report now) and $tmp/state.new (key \t last report \t
# repaired at). An own row still there after its repair is reported, once
# and then hourly. Without WSD_SEND no report time is stamped.
spl_wsd_pick() {
  local state="$LEASE_DIR/workspace-drift.state" now
  now="${WORKSPACE_DRIFT_NOW:-$(date +%s)}"
  : >"$2/repair"; : >"$2/alert"; : >"$2/state.new"
  awk -F'\t' -v OFS='\t' -v now="$now" -v re="${WORKSPACE_DRIFT_REALERT:-3600}" -v snd="$WSD_SEND" -v stf="$state" \
      -v rep="$2/repair" -v out="$2/alert" -v nst="$2/state.new" '
    BEGIN { while ((getline l < stf) > 0) { split(l, f, "\t"); at[f[1]] = f[2]; rp[f[1]] = f[3] } }
    { k = $1 "|" $2 "|" $3; a = (k in at) ? at[k] : 0; r = (k in rp) ? rp[k] : 0
      if ($5 == 1 && r == 0) { print > rep; print k, a, now > nst; next }
      if ($5 == 1) $4 = $4 " (the repair of this box did not hold)"
      if (snd && now - a >= re) { print > out; a = now }
      print k, a, r > nst }' "$1"
}

# spl_wsd_repair <rows>: this box's own rows, each through its named action.
spl_wsd_repair() {
  local rc=0 i w b d op="${TENANT_ID:-}"
  if grep -q $'^pin\t' "$1"; then
    if [[ -z "$op" ]]; then
      do_log "WARN this box misses a pin and TENANT_ID (the operator workspace) is not set: do_spl_desk_fleet_seat not run"; rc=1
    else
      ( DRY_RUN=0 do_spl_desk_fleet_seat ) || rc=1
      echo "REPAIR pin: do_spl_desk_fleet_seat exit $rc"
    fi
  fi
  while IFS=$'\t' read -r i w b d _; do
    [[ "$i" == seat ]] || continue
    ( unset ROOT_KEY_JSON SPOOL_JOIN_TOKEN
      TENANT_ID="$w" DESK_BOX="$WSD_BOX" DESK_AGENT="${b%@*}" DESK_PIN_MODE=fleet \
        DESK_FLEET_OP_TENANT="$op" DRY_RUN=0 do_spl_desk_up ) || rc=1
    echo "REPAIR seat ${b%@*} in $w: do_spl_desk_up"
  done <"$1"
  if grep -q $'^channel\t' "$1"; then
    ( DRY_RUN=0 do_spl_dispatch_subscribe ) || rc=1
    echo "REPAIR channel: do_spl_dispatch_subscribe"
  fi
  return $rc
}

# spl_wsd_body <alert rows>: the blocker text.
spl_wsd_body() {
  echo "**Workspace drift $ENV (spec 158 R6):** these rows are off the baseline (\`spl_workspace_baseline\`) and the check on $WSD_BOX does not repair them."
  spl_wsd_table "$1"
  echo
  echo "Who fixes what: \`fleet_seating\` the backfill (\`do_spl_fleet_seating_switch\`, owner's go on prd); another box's \`pin\`, \`seat\` or \`channel\` that box's desk cron; \`spool_version\` a rebuild of that box's spool from master; \`wui_pin\` the hub's \`box_wui_pin_sweep\` (row P2); \`host\` wf 40 (\`do_spl_tenant_host_reconcile\`). Check: \`ENV=$ENV ./run -a do_spl_workspace_drift\`."
}

# spl_wsd_proven_id: the agent id this caller's process chain proves (its
# tmux window's), or nothing (a cron job, a shell outside any agent window).
# spool-send.sh's send_from_guard sends only as that id (SPL-7850), so a
# check run by hand from c-003's window that sent --from c-001 was refused,
# and the refusal was thrown away (SPL-8731). The one reader of the proof is
# spl_asks_proven_id (spl-asks-open.func.sh).
spl_wsd_proven_id() {
  declare -F spl_asks_proven_id >/dev/null ||
    source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/spl-asks-open.func.sh" 2>/dev/null || return 0
  spl_asks_proven_id
}

# spl_wsd_send <body file>: one spool blocker on task workspace-drift. A
# refused send logs spool-send's own lines (SPL-8731: it was a bare WARN).
spl_wsd_send() {
  local send="${WORKSPACE_DRIFT_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" err rc l
  err="$(mktemp)" || return 1
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "$WSD_FROM" --to "$WSD_TO" \
    --kind blocker --task workspace-drift --body-file "$1" >/dev/null 2>"$err" 8>&- 9>&-
  rc=$?
  if (( rc != 0 )); then
    do_log "WARN could not send the drift report from $WSD_FROM to $WSD_TO: spool-send exit $rc"
    while IFS= read -r l; do [[ -n "$l" ]] && do_log "WARN spool-send: $l"; done <"$err"
    [[ -s "$err" ]] || do_log "WARN spool-send: (no error line)"
    rm -f "$err"
    return 1
  fi
  rm -f "$err"
  echo "SENT $WSD_TO: $(head -1 "$1" | cut -c1-120)"
}
