#!/bin/bash
#------------------------------------------------------------------------------
# @description The asks timer (CLE-77929; SPEC-spool-fleet-roles.md 4.3), run by
# @description the dispatch lease loop on EVERY machine of the fleet each tick:
# @description   1. every machine: push its journal asks the hub has not got
# @description      (do_spl_asks_sync), so a sender whose hub was down is heard
# @description   2. ONE machine (the dispatch holder's, or the first healthy box
# @description      of the orch ranking while that box is benched or its
# @description      holder silent, SPL-7377): ALERT the owner once
# @description      when no orchestrator is live on any box (the hub's orch
# @description      holder silent past ASKS_ORCH_STALE s, from the lease loop's
# @description      <dir>/fleet.orch.age); the alert clears itself (below)
# @description   3. only the machine whose agent holds the orch role (the fleet
# @description      lease's <dir>/lease.orch, else the local LEASE_ORCH):
# @description      a. HANDOVER - the holder changed (or this is its first
# @description         tick): ONE blocker to the holder listing every open
# @description         ask, so a successor gets what the dead holder had
# @description         received and never acked
# @description      a0. LOCK TIMEOUT (CLE-77942, Kafka share-group acquisition
# @description         lock) - an acked ask whose holder has been quiet
# @description         ASKS_LOCK_MIN minutes (no re-ack, no close) is released:
# @description         acked -> open on the hub (op release, acked_by kept as
# @description         the last holder) and re-raised this tick, labelled
# @description         "lock expired, acked by X". Re-acking renews the lock
# @description      b. RE-RAISE - an ask still open (nobody acked it) and quiet
# @description         ASKS_RERAISE_MIN minutes, or acked and past its deadline,
# @description         or whose lock just expired, goes to the holder and then
# @description         to every other live DO seat (spl_asks_seats), ONE
# @description         blocker each; any of them may take it (ack as itself).
# @description         raised_n counts it on the hub (the delivery count). One
# @description         raised ASKS_MAX_RAISES times is not raised again
# @description      c. FALLBACK (owner HUM-10, t1 c9beaa77: an agent-to-agent
# @description         ask never pages the owner) - an ask still unacked
# @description         ASKS_OWNER_MIN minutes after it was raised goes ONCE
# @description         (escalated_at) to the fallback seats: c-001 on every
# @description         other box of the orch order, the dispatch holder, every
# @description         other live DO seat and ASKS_SEATS - ONE blocker each
# @description      d. DEAD-LETTER (CLE-77942, Kafka's archived after the
# @description         delivery limit) - an open ask raised ASKS_MAX_RAISES
# @description         times is closed as dead with the reason (op dead) and
# @description         named in the same fallback blocker, never to the owner.
# @description         Kept open instead while its last acker is live (SPL-8086)
# @description      e. ALERT - the owner gets ONE line in #alerts only for a
# @description         real failure: an ask the fallback seats left unacked
# @description         ASKS_ALERT_MIN minutes, or no fallback seat at all. Once
# @description         the cause clears, the alert edits itself to "cleared"
# @description         (do_spl_desk_edit, the hub cannot clear a post's mark
# @description         from a box): no new post, nothing for the owner to do
# @description No "resolved" reply is ever posted. The messages to agents carry
# @description kind blocker on task asks-open and are never recorded as asks
# @description themselves. One tick at a time (flock).
# @param ASKS_RERAISE_MIN (optional) - minutes an open ask may sit unacked before the re-raise, default 15 (also lease.conf)
# @param ASKS_OWNER_MIN (optional) - minutes after which an unacked ask goes to the fallback seats, default 60 (also lease.conf; the name is kept for the lease.conf already deployed)
# @param ASKS_ALERT_MIN (optional) - minutes the fallback seats may leave an ask unacked before the owner alert, default ASKS_OWNER_MIN (also lease.conf)
# @param ASKS_ORCH_STALE (optional) - seconds the hub's orch holder may be silent before the no-orchestrator alert, default 600 (also lease.conf); a dispatch holder silent as long no longer keeps that alert to its own box
# @param ASKS_ORCH_PAGE_MIN (optional) - minutes the no-orchestrator alert may stay open before the owner (ASKS_OWNER) gets ONE direct message, default 30, 0 = never (SPL-2521)
# @param ASKS_LOCK_MIN (optional) - minutes an acked ask's holder may stay quiet before the lock expires, default 60, 0 = never (also lease.conf)
# @param ASKS_MAX_RAISES (optional) - the delivery limit: raises after which an open ask is dead-lettered, default 4, 0 = never (also lease.conf)
# @param ASKS_OWNER (optional) - the owner's human id (HUM-<n>), mentioned in an alert (also lease.conf)
# @param ASKS_SEATS (optional) - more DO seats as <ID>@<box>, comma-separated, for the fallback (also lease.conf)
# @param ASKS_SEAT_STALE (optional) - seconds after which this box's agent-run.tsv no longer proves a seat live, default 300
# @param ASKS_SEATS_CMD (optional, tests) - replaces the live DO seat discovery: prints <ID>@<box> lines
# @param ASKS_ALERT_CMD (optional) - replaces the #alerts post and its edit: ASK_ALERT_OP=post|clear, ASK_ALERT_MSG the post id, the text on stdin, DESK_ALERT_KIND the kind of a post; post prints the msg id
# @param ASKS_SEND (optional, tests) - replaces spool-send.sh
# @param ASKS_HOLDER (optional, tests) - the holder as <ID>@<box>, instead of lease.orch
# @param ASKS_TICK_WAIT (optional) - seconds to wait for a tick already running (the lease loop's), default 60
# @description Every tick ends with ONE summary line (holder, open, unacked, due), so a
# @description tick that had nothing to do says so instead of printing nothing.
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_asks_tick
# @example ASKS_RERAISE_MIN=5 ASKS_OWNER_MIN=30 ./run -a do_spl_asks_tick
#------------------------------------------------------------------------------
# spl_role_seat: the role seat ids in their live vendor letter (SPL-1695)
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"

do_spl_asks_tick() {
  spl_asks_init || return 1
  local lock
  lock="$(spool_asks_dir)/.tick.lock" || { do_log "FATAL no journal dir under $SPOOL_ROOT"; return 1; }
  exec 7>>"$lock"
  # wait, not skip: a manual tick that meets the lease loop's must still run
  flock -w "${ASKS_TICK_WAIT:-60}" 7 || { do_log "WARN another asks tick held the lock ${ASKS_TICK_WAIT:-60}s: skipped"; return 0; }
  spl_asks_sync_pending
  spl_asks_orch_alert
  local holder
  holder="$(spl_asks_holder)"
  if [[ -z "$holder" ]]; then
    do_log "INFO no orchestrator holds the orch role right now: nothing to raise"
    return 0
  fi
  if [[ "${holder##*@}" != "$ASKS_BOX" ]]; then
    do_log "INFO the orch role is held on ${holder##*@} ($holder): its machine raises the asks"
    return 0
  fi
  spl_asks_alert_issue "$holder"
  local rows seats
  spl_asks_load || return 1
  rows="$(jq -c --argjson l "$(( ${ASKS_LOCK_MIN:-60} * 60 ))" '[.[] | select(.state == "open" or .state == "acked")
    | . + {lock_expired: ($l > 0 and .state == "acked" and .quiet_s >= $l)}]' <<<"$ASKS_ROWS")"
  seats="$(spl_asks_seats "$holder")"
  rows="$(spl_asks_keep "$rows" "$seats")"
  spl_asks_summary "$holder" "$rows"
  rows="$(spl_asks_release "$holder" "$rows")"
  spl_asks_handover "$holder" "$rows" || spl_asks_reraise "$holder" "$rows" "$seats"
  spl_asks_fallback "$holder" "$rows" "$(spl_asks_fallback_seats "$holder" "$seats")"
  spl_asks_fallback_alert "$holder" "$rows" "$(spl_asks_fallback_seats "$holder" "$seats")"
  return 0
}

# The alert -> issue tick (SPL-4828, do_spl_alert_issue_tick) on the orch
# holder's machine: its own process, rate-limited by itself. A dry run unless
# lease.conf (or the env) sets ALERT_ISSUE_DRY_RUN=0; the caller's DRY_RUN is
# never passed on. Off with ALERT_ISSUE=0, and under SPOOL_TEST=1 unless
# ALERT_ISSUE_IN_TESTS=1.
spl_asks_alert_issue() {
  local dry="${ALERT_ISSUE_DRY_RUN:-}" f="$SPOOL_ROOT/dispatch/lease.conf"
  [[ "${SPOOL_TEST:-0}" != 1 || "${ALERT_ISSUE_IN_TESTS:-0}" == 1 ]] || return 0
  [[ "${ALERT_ISSUE:-1}" == 1 ]] || return 0
  [[ -n "$dry" ]] || dry="$(sed -n 's/^ALERT_ISSUE_DRY_RUN=\([01]\)$/\1/p' "$f" 2>/dev/null | tail -1)"
  mkdir -p "$SPOOL_ROOT/dispatch/alert-issue" 2>/dev/null || return 0
  ( ALERT_ISSUE_HOLDER="$1" ALERT_ISSUE_BOX="$ASKS_BOX" DRY_RUN="${dry:-1}" timeout "${ALERT_ISSUE_TICK_TIMEOUT:-600}" \
      "${ALERT_ISSUE_TICK_RUN:-$PROJ_PATH/run}" -a do_spl_alert_issue_tick \
      >>"$SPOOL_ROOT/dispatch/alert-issue/tick.out" 2>&1 7>&- 8>&- & ) 2>/dev/null
  return 0
}

# One line: what this tick sees and what is due, before it acts.
spl_asks_summary() {
  jq -r --arg h "$1" --argjson r "$(( ${ASKS_RERAISE_MIN:-15} * 60 ))" --argjson o "$(( ${ASKS_OWNER_MIN:-60} * 60 ))" \
    --arg rm "${ASKS_RERAISE_MIN:-15}" --arg om "${ASKS_OWNER_MIN:-60}" --arg hub "$ASKS_HUB_STATE" \
    --arg lm "${ASKS_LOCK_MIN:-60}" --argjson x "${ASKS_MAX_RAISES:-4}" '
    "asks tick: holder \($h), hub \($hub): \(length) open (\([.[] | select(.state == "open")] | length) unacked, \([.[] | select(.state == "acked")] | length) acked); "
    + "re-raise due \([.[] | select(.quiet_s >= $r and (.state == "open" or .overdue))] | length) (quiet >= \($rm) min); "
    + "fallback due \([.[] | select(.state == "open" and .age_s >= $o and ((.escalated_at // "") == ""))] | length) (open >= \($om) min); "
    + "lock expired \([.[] | select(.lock_expired)] | length) (acked quiet >= \($lm) min); "
    + "dead-letter due \([.[] | select((.state == "open" or .lock_expired) and $x > 0 and (.raised_n // 0) >= $x and (.kept | not))] | length) (raised >= \($x)); "
    + "kept \([.[] | select(.kept)] | length) (at that limit, last acker live)"' <<<"$2" |
    while IFS= read -r line; do do_log "INFO $line"; done
}

# ROWS with kept set on each ask at the delivery limit whose last acker
# (acked_by, which a release keeps) is live (SPL-8086): it is held on purpose,
# so it is not closed as dead and raises no owner alert. Live = one of SEATS,
# or any agent this box's fresh agent-run.tsv shows running. An acker on
# another box that is not in SEATS is unknown here, so not live. An id with
# no @box comes from this box's own journal.
spl_asks_keep() {  # ROWS SEATS
  jq -c --arg live "$2"$'\n'"$(spl_asks_run_here)" --arg box "$ASKS_BOX" --argjson x "${ASKS_MAX_RAISES:-4}" '
    ($live | split("\n") | map(select(. != "") | {key: ., value: true}) | from_entries) as $l
    | map((.acked_by // "") as $a | . + {kept: ((.state == "open" or .lock_expired) and $x > 0 and (.raised_n // 0) >= $x
        and ($l[if ($a | contains("@")) then $a else "\($a)@\($box)" end] // false))})' <<<"$1"
}

# The orch holder as <ID>@<box>: ASKS_HOLDER, else the fleet lease mirror
# (lease.orch "<ID>@<box> <epoch>"; none@unreachable = nobody), else the
# local LEASE_ORCH / SPOOL_ORCHESTRATOR_ID at this machine's box.
spl_asks_holder() {
  local h=""
  if [[ -n "${ASKS_HOLDER:-}" ]]; then h="$ASKS_HOLDER"
  elif [[ -r "$SPOOL_ROOT/dispatch/lease.orch" ]]; then read -r h _ <"$SPOOL_ROOT/dispatch/lease.orch"
  fi
  case "$h" in
    none@*|unknown:*) return 0 ;;
    *@*) ;;
    '') h="${LEASE_ORCH:-${SPOOL_ORCHESTRATOR_ID:-}}"; [[ -n "$h" ]] && h="$h@$ASKS_BOX" ;;
    *) h="$h@$ASKS_BOX" ;;
  esac
  [[ "$h" =~ ^${SPOOL_PARTICIPANT_RX}@[a-z0-9][a-z0-9-]{0,31}$ ]] && printf '%s' "$h"
  return 0
}

# One line per ask for a message body.
spl_asks_lines() {
  jq -r '.[] | "- **\(.ask_id[0:8])** \(.kind) from \(.from), open \(.age_s / 60 | floor) min\(if .raised_n > 0 then ", raised \(.raised_n)x" else "" end)\(if .lock_expired then ", LOCK EXPIRED, acked by \(.acked_by)" elif .state == "acked" then ", acked by \(.acked_by)" elif (.acked_by // "") != "" then ", last acked by \(.acked_by)" else "" end)\(if .overdue then ", PAST DEADLINE \(.deadline_at)" else "" end), topic \(.topic): \(.summary)"' <<<"$1"
}

spl_asks_footer() {
  printf '\nAck: `ASK_ID=<8 hex> ./run -a do_spl_ask_ack`; close: `ASK_ID=<8 hex> ASK_REASON=... ./run -a do_spl_ask_close` (ASK_STATE=declined needs a reason). Book: `./run -a do_spl_asks_open`.'
}

# Send ONE blocker to a seat (never recorded as an ask). 0 = delivered.
# The spool binary is the host one the hub calls use (SPL_SPOOL, built from
# this tree): spool-send.sh otherwise prefers the tree's own bin/spool, which
# in the box user's checkout was a 2026-09-18 build that refuses kind blocker
# (measured 2026-10-02: every re-raise failed there, exit 11).
spl_asks_send() {  # SEAT BODY [FROM, default the seat's own id]
  local holder="$1" body="$2" id="${1%@*}" box="${1##*@}" to rc=0 err from="${3:-${1%@*}}"
  local send="${ASKS_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  to="$id"; [[ "$box" != "$ASKS_BOX" ]] && to="$id@$box"
  err="$(mktemp)"
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 SPOOL_BIN="${SPL_SPOOL:-${SPOOL_BIN:-}}" bash "$send" --from "$from" --to "$to" --kind note \
    --task asks-open --no-ask --body "$body" >/dev/null 2>"$err" 7>&- 8>&- || rc=$?
  # spool-send.sh: 1-9 = delivered, only the poke did not ring
  if (( rc >= 10 || rc == 2 )); then
    do_log "WARN the asks blocker did NOT reach $holder (spool-send exit $rc): $(grep -v '^to:' "$err" | tr '\n' ' ' | cut -c1-300)"
    rm -f "$err"; return 1
  fi
  rm -f "$err"
  return 0
}

# Record a tick op (raise | escalate | release | dead) on the hub (best
# effort) and in the journal. 1 = the hub refused it (logged).
spl_asks_mark() {  # OP ID HOLDER [REASON]
  local op="$1" id="$2" by="$3" reason="${4:-}" cur n rc=0
  if [[ "$LANE_MODE" == hub ]]; then
    spl_asks_hub "$op" --fleet "$LANE_FLEET" --id "$id" --by "$by" --reason "$reason" >/dev/null 2>&1 ||
      { do_log "WARN the hub did not record the $op of ${id:0:8}" >&2; rc=1; }
  fi
  cur="$(spool_ask_journal_get "$id" 2>/dev/null)" || return "$rc"
  case "$op" in
    raise)
      n="$(jq -r '.raised_n // 0' <<<"$cur")"
      spool_ask_journal_set "$id" "$(jq -n -c --argjson n "$((n + 1))" --arg t "$(spool_asks_now)" '{raised_n: $n, raised_at: $t}')" raise "$by" ;;
    escalate) spool_ask_journal_set "$id" "$(jq -n -c --arg t "$(spool_asks_now)" '{escalated_at: $t}')" escalate "$by" ;;
    release) spool_ask_journal_set "$id" '{"state":"open"}' release "$by" ;;
    dead) spool_ask_journal_set "$id" "$(jq -n -c --arg b "$by" --arg r "$reason" '{state: "dead", closed_by: $b, reason: $r}')" dead "$by" ;;
  esac
  return "$rc"
}

# a0. The acquisition lock: an acked ask whose holder went quiet
# ASKS_LOCK_MIN is released (acked -> open). Prints the rows with those
# asks open again (lock_expired stays set, for the re-raise's label).
spl_asks_release() {
  local holder="$1" rows="$2" id by n=0
  while IFS=' ' read -r id by; do
    [[ -n "$id" ]] || continue
    spl_asks_mark release "$id" "$holder" >&2 || true
    do_log "INFO ask ${id:0:8}: the lock of $by expired (quiet >= ${ASKS_LOCK_MIN:-60} min): released to open" >&2
    n=$((n + 1))
  done < <(jq -r '.[] | select(.lock_expired) | "\(.ask_id) \(.acked_by)"' <<<"$rows")
  jq -c 'map(if .lock_expired then .state = "open" else . end)' <<<"$rows"
}

# a. A new holder (or this machine's first tick as holder) gets every open
# ask in one message. Returns 0 when it sent (the re-raise waits a tick).
spl_asks_handover() {
  local holder="$1" rows="$2" f prev n id
  f="$(spool_asks_dir)/.holder"
  prev="$(cat "$f" 2>/dev/null)"
  [[ "$prev" == "$holder" ]] && return 1
  rows="$(spl_asks_still_open "$rows")"
  n="$(jq length <<<"$rows")"
  if (( n == 0 )); then echo "$holder" >"$f"; return 1; fi
  spl_asks_send "$holder" "$(printf '**ASKS HANDOVER: %s open ask(s) for %s** (the orch role was %s). Each one is OPEN until you ack and close it; whoever held the role before you may have read them and died before acking.\n\n%s\n%s' \
    "$n" "$holder" "${prev:-not seen on this machine}" "$(spl_asks_lines "$rows")" "$(spl_asks_footer)")" || return 1
  echo "$holder" >"$f"
  while IFS= read -r id; do spl_asks_mark raise "$id" "$holder"; done < <(jq -r '.[].ask_id' <<<"$rows")
  do_log "OK handover: $n open ask(s) sent to $holder (was ${prev:-none})"
  return 0
}

# b. Unacked and quiet past ASKS_RERAISE_MIN, or acked and past the deadline,
# or its lock just expired - and below the delivery limit (d takes the rest).
# The holder first, then every other live DO seat (any may take it).
spl_asks_reraise() {  # HOLDER ROWS SEATS
  local holder="$1" rows="$2" due n id seat sent=0 body
  due="$(jq -c --argjson m "$(( ${ASKS_RERAISE_MIN:-15} * 60 ))" --argjson x "${ASKS_MAX_RAISES:-4}" \
    '[.[] | select(($x == 0 or (.raised_n // 0) < $x) and (.lock_expired or (.quiet_s >= $m and (.state == "open" or .overdue))))]' <<<"$rows")"
  n="$(jq length <<<"$due")"
  (( n > 0 )) || return 0
  due="$(spl_asks_still_open "$due")"
  n="$(jq length <<<"$due")"
  (( n > 0 )) || return 0
  body="$(printf '**ASKS STILL OPEN: %s ask(s) nobody has acked for %s+ min, or whose holder went quiet %s+ min after acking** - re-raised to %s and every live DO seat (delivery limit %s); any DO seat may take one: ack it as yourself, then close it.\n\n%s\n%s' \
    "$n" "${ASKS_RERAISE_MIN:-15}" "${ASKS_LOCK_MIN:-60}" "$holder" "${ASKS_MAX_RAISES:-4}" "$(spl_asks_lines "$due")" "$(spl_asks_footer)")"
  while IFS= read -r seat; do
    spl_asks_send "$seat" "$body" "${holder%@*}" && sent=$((sent + 1))
  done < <(printf '%s\n%s\n' "$holder" "${3:-}" | spl_asks_seat_filter)
  (( sent > 0 )) || return 0
  while IFS= read -r id; do spl_asks_mark raise "$id" "$holder"; done < <(jq -r '.[].ask_id' <<<"$due")
  do_log "OK re-raised $n ask(s) to $holder and $((sent - 1)) more DO seat(s)"
}

# ROWS without the asks a fresh read of the book (hub and journal,
# spl_asks_load) no longer shows open or acked (SPL-8467): the tick's book
# was read before the summary, the lock release and the seat lookup, and a
# close that lands in between must not go out as "still open". The book
# comes in by file, never as an argument (section 11 of asks.tst.sh: a 3 MB
# book). A failed read keeps ROWS: an open ask is never dropped for it.
spl_asks_still_open() {  # ROWS
  local rows="$1" tmp gone
  spl_asks_load || { printf '%s' "$rows"; return 0; }
  tmp="$(mktemp)" || { printf '%s' "$rows"; return 0; }
  printf '%s' "$ASKS_ROWS" >"$tmp"
  gone="$(jq -r --slurpfile cur "$tmp" '($cur[0] | map(select(.state == "open" or .state == "acked") | {key: .ask_id, value: true}) | from_entries) as $o
    | [.[] | select(($o[.ask_id] // false) | not) | .ask_id[0:8]] | join(" ")' <<<"$rows")"
  [[ -n "$gone" ]] && do_log "INFO closed since this tick read the book, not raised: $gone" >&2
  jq -c --slurpfile cur "$tmp" '($cur[0] | map(select(.state == "open" or .state == "acked") | {key: .ask_id, value: true}) | from_entries) as $o
    | [.[] | select($o[.ask_id] // false)]' <<<"$rows"
  rm -f "$tmp"
}

# The live DO seats as <ID>@<box>, the holder first, one per line, unique:
# ASKS_SEATS_CMD (tests), else this box's c-001..c-003 that the lease loop's
# agent-run.tsv shows running (fresh within ASKS_SEAT_STALE s) and the
# dispatch lease holder (the lease mirror: it renews only while live).
spl_asks_seats() {  # HOLDER
  local d=""
  {
    printf '%s\n' "$1"
    if [[ -n "${ASKS_SEATS_CMD:-}" ]]; then
      "$ASKS_SEATS_CMD" 2>/dev/null
    else
      spl_asks_seats_here
      [[ -r "$SPOOL_ROOT/dispatch/lease" ]] && read -r d _ <"$SPOOL_ROOT/dispatch/lease"
      printf '%s\n' "$d"
    fi
  } | spl_asks_seat_filter
}

# This box's DO seats (ids 001-003) among its running agents.
spl_asks_seats_here() {
  local s
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  while IFS= read -r s; do
    spl_is_role_seat "$s" && printf '%s\n' "$s"
  done < <(spl_asks_run_here)
  return 0
}

# Every agent of this box, as <ID>@<box>, that a fresh agent-run.tsv ("#
# agent-run v1 <epoch>", then "<id>\t<state>" rows) shows running (run = live
# and able). An old or missing file proves nobody live.
spl_asks_run_here() {
  local f="$SPOOL_ROOT/dispatch/agent-run.tsv" at="" id st
  [[ -r "$f" ]] || return 0
  read -r _ _ _ at _ <"$f"
  [[ "$at" =~ ^[0-9]+$ ]] && (( $(date +%s) - at <= ${ASKS_SEAT_STALE:-300} )) || return 0
  while IFS=$'\t' read -r id st _; do
    [[ "$id" != \#* && "$st" == run ]] && printf '%s@%s\n' "$id" "$ASKS_BOX"
  done <"$f"
  return 0
}

# stdin -> the well-formed <ID>@<box> lines, first occurrence kept.
spl_asks_seat_filter() {
  local s
  declare -A uniq=()
  while IFS= read -r s; do
    [[ "$s" =~ ^${SPOOL_PARTICIPANT_RX}@[a-z0-9][a-z0-9-]{0,31}$ && -z "${uniq[$s]:-}" ]] || continue
    uniq[$s]=1
    printf '%s\n' "$s"
  done
  return 0
}

# The fallback seats (owner HUM-10, t1 c9beaa77): the orchestrator id on
# every other box of the orch order first, then every live DO seat but the
# holder, then ASKS_SEATS. Empty = nobody to fall back to.
spl_asks_fallback_seats() {  # HOLDER SEATS
  local h="$1" b
  {
    for b in $(tr ',' ' ' <<<"${LEASE_PRIORITY_ORCH:-${LEASE_PRIORITY:-}}"); do
      [[ "$b" != "${h##*@}" ]] && printf '%s@%s\n' "${h%@*}" "$b"
    done
    printf '%s\n' "$2"
    tr ' ,' '\n' <<<"${ASKS_SEATS:-}"
  } | grep -vxF -- "$h" | spl_asks_seat_filter
}

# c + d. Open and unacked ASKS_OWNER_MIN without a fallback yet, or at the
# delivery limit: ONE blocker to each fallback seat (never the owner), then
# escalated_at on each, and the ones at the limit closed as dead.
spl_asks_fallback() {  # HOLDER ROWS FALLBACK_SEATS
  local holder="$1" seats="$3" due n seat sent=0 id maxed told why tail
  due="$(jq -c --argjson m "$(( ${ASKS_OWNER_MIN:-60} * 60 ))" --argjson x "${ASKS_MAX_RAISES:-4}" \
    '[.[] | select(.state == "open") | . + {maxed: ($x > 0 and (.raised_n // 0) >= $x and (.kept | not))}
      | select(.maxed or (.age_s >= $m and ((.escalated_at // "") == "")))]' <<<"$2")"
  n="$(jq length <<<"$due")"
  (( n > 0 )) || return 0
  due="$(spl_asks_still_open "$due")"  # SPL-9996: queued or closed since the tick read the book = not dead-lettered
  n="$(jq length <<<"$due")"
  (( n > 0 )) || return 0
  if [[ -z "$seats" ]]; then
    do_log "WARN $n ask(s) due for the fallback and no DO seat besides $holder: the owner alert decides"
    tail="no DO seat to tell"
  else
    while IFS= read -r seat; do
      spl_asks_send "$seat" "$(spl_asks_fallback_body "$holder" "$due" "$n")" "${holder%@*}" && sent=$((sent + 1))
    done <<<"$seats"
    if (( sent == 0 )); then do_log "WARN the fallback reached no DO seat; retried next tick"; return 0; fi
    do_log "OK fallback: $n ask(s) sent to $sent DO seat(s): $(tr '\n' ' ' <<<"$seats")"
    tail="the DO seats were told"
  fi
  while IFS=$'\t' read -r id maxed told; do
    [[ -n "$id" ]] || continue
    [[ -n "$seats" && -z "$told" ]] && spl_asks_mark escalate "$id" "$holder"
    why="max delivery count ${ASKS_MAX_RAISES:-4} reached"
    [[ "$maxed" == true ]] && spl_asks_dead "$id" "$holder" "$why (raised $(jq -r --arg i "$id" '.[] | select(.ask_id == $i) | .raised_n // 0' <<<"$due")x); $tail"
  done < <(jq -r '.[] | [.ask_id, (.maxed | tostring), (.escalated_at // "")] | @tsv' <<<"$due")
  return 0
}

spl_asks_fallback_body() {  # HOLDER DUE N
  printf '**ASKS FALLBACK: %s ask(s) the orchestrator %s has not acked for %s+ min** - any DO seat may take one: ack it as yourself, handle it, close it. The owner is not paged for these; one they all leave %s+ min becomes an #alerts line.\n\n%s\n%s' \
    "$3" "$1" "${ASKS_OWNER_MIN:-60}" "${ASKS_ALERT_MIN:-${ASKS_OWNER_MIN:-60}}" \
    "$(jq -r '.[] | "- **\(.ask_id[0:8])** \(.kind) from \(.from), open \(.age_s / 60 | floor) min, raised \(.raised_n // 0)x\(if .maxed then ", DEAD-LETTERED at the delivery limit" else "" end), topic \(.topic): \(.summary)"' <<<"$2")" \
    "$(spl_asks_footer)"
}

# e1. The asks the fallback left unanswered: open ASKS_ALERT_MIN after the
# fallback (escalated_at, on the hub's clock: created_at + age_s), or open
# ASKS_OWNER_MIN with no fallback seat at all. ONE alert while any is. Never an
# ask's text: people from outside read #alerts (SPL-10221); the id finds it.
spl_asks_fallback_alert() {  # HOLDER ROWS FALLBACK_SEATS
  local holder="$1" stuck n=0 text="" none=false
  [[ -z "$3" ]] && none=true
  stuck="$(TZ=UTC jq -c --argjson m "$(( ${ASKS_ALERT_MIN:-${ASKS_OWNER_MIN:-60}} * 60 ))" --argjson o "$(( ${ASKS_OWNER_MIN:-60} * 60 ))" --argjson none "$none" '
    [.[] | select(.state == "open" and (.kept | not))
      | ((.created_at // "") | try fromdateiso8601 catch 0) as $c | ($c + (.age_s // 0)) as $t # TZ=UTC jq
      | ((.escalated_at // "") | if . == "" then null else (try fromdateiso8601 catch null) end) as $e # TZ=UTC jq
      | select(($e != null and $c > 0 and $t - $e >= $m) or ($none and .age_s >= $o))]' <<<"$2")"
  n="$(jq length <<<"$stuck")"
  if (( n > 0 )); then
    text="$(jq -r --arg h "$holder" --arg who "$(spl_asks_alert_who)" --argjson none "$none" --arg m "${ASKS_ALERT_MIN:-${ASKS_OWNER_MIN:-60}}" --arg seats "$(spl_role_seat 1)/$(spl_role_seat 2)/$(spl_role_seat 3)" '
      (sort_by(-.age_s) | .[0]) as $o |
      "**ALERT**\($who): \(length) ask(s) to the orchestrator \(if $none then "and no DO seat besides \($h) to fall back to" else "unanswered by every DO seat \($m)+ min after the fallback" end). "
      + "Oldest \($o.ask_id[0:8]) from \($o.from), \($o.age_s / 60 | floor) min. "
      + "Blocks: \([.[].from | split("@")[0]] | unique | join(", ")). "
      + "Do: wake a DO seat (\($seats)), or take it: `ASK_ID=\($o.ask_id[0:8]) ./run -a do_spl_ask_ack`."' <<<"$stuck" | tr -d '\n')"
  fi
  spl_asks_alert fallback "$(( n > 0 ))" "$text" "${holder%@*}" asks-unanswered
}

# SPL-7377: who says it. On 2026-12-06 the alert came 462 min late: only the
# dispatch holder's box could raise it, and that box was benched. Now ONE box is
# picked from what every box reads alike, the hub's dispatch row and the beat
# verdicts of the bench: the dispatch holder's box while it is not benched and
# its holder renews, else the first healthy box of the orch ranking
# (LEASE_PRIORITY_ORCH, else LEASE_PRIORITY), else the holder's box as before.
# Both reads come from the lease loop's files (<dir>/fleet.health, written by
# spl_fleet_health_get, and <dir>/fleet.dispatch.age); no dial here. One older
# than ASKS_SEAT_STALE s is no data: a box cut off from the hub judges nobody.
# The .alert.orch marker is per box: a pick that changes while the alert is open
# costs one more post, from the new box, and each box clears its own.

# spl_asks_orch_poster DISPATCH_HOLDER NOW: the box that says it.
spl_asks_orch_poster() {
  local d="$1" now="$2" box="${1##*@}" fresh="${ASKS_SEAT_STALE:-300}" at="" v="" age="" seen="" st m first=""
  local f="$SPOOL_ROOT/dispatch"
  [[ -r "$f/fleet.health" ]] && read -r at v <"$f/fleet.health"
  [[ "$at" =~ ^[0-9]+$ ]] && (( now - at >= 0 && now - at <= fresh )) || v=""
  [[ -n "$v" && "$v" != '{}' ]] || { echo "$box"; return 0; }
  st="$(jq -r --arg b "$box" '.[$b].state // "none"' <<<"$v" 2>/dev/null)"
  [[ -r "$f/fleet.dispatch.age" ]] && read -r _ age seen _ <"$f/fleet.dispatch.age"
  if [[ "$age" =~ ^[0-9]+$ && "$seen" =~ ^[0-9]+$ ]] && (( now - seen >= 0 && now - seen <= fresh )) &&
    (( age + now - seen > ${ASKS_ORCH_STALE:-600} )); then st=silent; fi
  [[ "$st" == degraded || "$st" == recovering || "$st" == silent ]] || { echo "$box"; return 0; }
  for m in $(tr ',' ' ' <<<"${LEASE_PRIORITY_ORCH:-${LEASE_PRIORITY:-}}"); do
    [[ "$(jq -r --arg b "$m" '.[$b].state // "none"' <<<"$v" 2>/dev/null)" == healthy ]] && { first="$m"; break; }
  done
  echo "${first:-$box}"
}

# e2. Run on every machine, said by one (above): no live orchestrator on
# any box = the hub's orch holder silent past ASKS_ORCH_STALE s. The lease
# loop writes <dir>/fleet.orch.age "<holder> <silent s> <epoch read>" every
# tick; without it nothing is known and nothing is said. A read older than
# ASKS_ORCH_AGE_MAX (1 day), or an age below 0 or past it, is no data either
# (SPL-2654: 2026-10-20 01:19Z "silent 29874319 min", an epoch-sized age,
# while the holder was live).
# SPL-3462: while row 05's <dir>/fleet.hub-stall is set the holder cannot
# renew, so the alert holds (neither posts nor clears). Row 05 rewrites the
# file every lease tick while the stall holds; one unwritten past
# ASKS_ORCH_STALE was left by a stopped loop and holds nothing. The stall's last seen
# epoch stays in <asks dir>/.orch.hub-stall: until a renewal after it, the
# silence counts from there, not from the last renewal before the stall.
spl_asks_orch_alert() {
  local dh="" h="" age="" seen="" active=0 text="" now max="${ASKS_ORCH_AGE_MAX:-86400}" m="" se="" hs="$SPOOL_ROOT/dispatch/fleet.hub-stall" by said=""
  [[ -r "$SPOOL_ROOT/dispatch/lease" ]] && read -r dh _ <"$SPOOL_ROOT/dispatch/lease"
  # none@unreachable: this box's lease loop cannot read the hub
  [[ "$dh" == *@* && "$dh" != *@unreachable ]] || return 0
  [[ -r "$SPOOL_ROOT/dispatch/fleet.orch.age" ]] && read -r h age seen _ <"$SPOOL_ROOT/dispatch/fleet.orch.age"
  [[ "$age" =~ ^[0-9]+$ && "$seen" =~ ^[0-9]+$ ]] || return 0
  now="$(date +%s)"
  (( now - seen >= 0 && now - seen <= max )) || return 0
  age=$(( age + now - seen ))
  (( age >= 0 && age <= max )) || return 0
  m="$(spool_asks_dir)/.orch.hub-stall" || m=""
  if [[ -s "$hs" ]] && (( now - $(stat -c %Y "$hs" 2>/dev/null || echo 0) <= ${ASKS_ORCH_STALE:-600} )); then
    [[ -n "$m" ]] && printf '%s\n' "$now" >"$m.tmp.$$" && mv -f "$m.tmp.$$" "$m"
    return 0
  fi
  [[ -n "$m" && -s "$m" ]] && read -r se _ <"$m"
  if [[ "$se" =~ ^[0-9]+$ ]] && (( age > now - se )); then age=$(( now - se )); elif [[ -n "$m" ]]; then rm -f "$m"; fi
  if [[ "$h" != *@* ]] || (( age > ${ASKS_ORCH_STALE:-600} )); then
    active=1
    # another box says it; a post of ours stays open until its cause clears
    [[ "$(spl_asks_orch_poster "$dh" "$now")" == "$ASKS_BOX" ]] || return 0
    by="${dh%@*}"
    if [[ "${dh##*@}" != "$ASKS_BOX" ]]; then
      by="$(spl_role_seat 1)"
      said=" Said by $ASKS_BOX: the dispatch holder $dh is silent or on a benched box."
    fi
    text="**ALERT**$(spl_asks_alert_who): no live orchestrator on any box - ${h:-nobody} has held the orch lease silent $(( age / 60 )) min. Blocks: every ask to the orchestrator, spawns and lane placement. Do: $(spl_asks_orch_do "$h")$said"
  fi
  spl_asks_alert orch "$active" "$text" "${by:-}" no-orchestrator
}

# The alert's "Do:": the restore runs on the box whose seat holds the orch
# lease (<id>@<box>), the only map with that id's record (SPL-3378: the owner
# ran it on another box, which had none, while c-001 was on sat). No box, no restore.
spl_asks_orch_do() {  # HOLDER
  if [[ "$1" != ?*@?* ]]; then
    echo "no box has a seat to restore (the orch lease names no box): start an orchestrator seat on a box."
    return 0
  fi
  echo "on ${1#*@} (the box whose seat ${1%@*} holds the orch lease), restart it there: \`cd csi-spl-orc && IDENTITY_RESTORE_IDS=${1%@*} DRY_RUN=0 ./run -a do_spl_agent_identity_restore\`; no other box has a record of ${1%@*} to restore."
}

# " @HUM-n" when the owner id is known, so the #alerts line reaches them.
spl_asks_alert_who() { [[ "${ASKS_OWNER:-}" =~ ^HUM-[0-9]+$ ]] && printf ' @%s' "$ASKS_OWNER"; return 0; }

# ONE alert per cause: posted once while the cause holds (<asks dir>/.alert.
# <cause>: post id, author, text, the epoch it was posted); when the cause
# clears, the post is edited to say so and how long it was open - no new post,
# nothing for the owner to answer.
# The no-orchestrator alert (cause orch) is the one exception (SPL-2521): on
# 2026-10-18 it was posted 12:07:09Z and sat open 19 h 30 min, an #alerts line
# nobody read, while the owner was away. Open ASKS_ORCH_PAGE_MIN (30) with no
# seat of any vendor taking the role (the lease's claude -> grok -> agy
# fallback), the owner gets ONE direct message (spl_asks_owner_page).
# KIND (spec 175 3.5) goes with the post only: the edit and the page have none.
spl_asks_alert() {  # CAUSE ACTIVE(0|1) TEXT AUTHOR KIND
  local f msg="" by="" old="" at=""
  f="$(spool_asks_dir)/.alert.$1" || return 0
  if [[ "$2" == 1 ]]; then
    if [[ -s "$f" ]]; then
      [[ "$1" == orch ]] && spl_asks_owner_page "$f"
      return 0
    fi
    msg="$(spl_asks_alert_post "$4" "$3" "$5")" || msg=""
    if [[ -z "$msg" ]]; then do_log "WARN the $1 alert did not post; retried next tick"; return 0; fi
    printf '%s\n%s\n%s\n%s\n' "$msg" "$4" "$3" "$(date +%s)" >"$f.tmp.$$" && mv -f "$f.tmp.$$" "$f"
    rm -f "$f.paged"
    do_log "ALERT $1 (once, until it clears): $3"
    return 0
  fi
  [[ -s "$f" ]] || return 0
  { IFS= read -r msg; IFS= read -r by; IFS= read -r old; IFS= read -r at; } <"$f"
  if spl_asks_alert_clear "$by" "$msg" "$old" "$at"; then
    rm -f "$f" "$f.paged"
    do_log "OK the $1 alert cleared itself (post $msg edited, no new post)"
  else
    do_log "WARN the $1 alert could not be marked cleared; retried next tick"
  fi
  return 0
}

# The #alerts post (do_spl_desk_post, kind note: a blocker would become an
# issue for the owner). Prints the post id; "unposted" when this machine has
# no hub (a stub hub, or journal only), logged instead. KIND is its
# DESK_ALERT_KIND, never one left over from an outer call.
spl_asks_alert_post() {  # AUTHOR TEXT KIND
  local out msg
  if [[ -n "${ASKS_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    out="$(ASK_ALERT_OP=post ASK_ALERT_MSG='' DESK_ALERT_KIND="${3:-}" $ASKS_ALERT_CMD <<<"$2")" || return 1
  elif [[ -n "${ASKS_HUB_CMD:-}" || "${LANE_MODE:-}" != hub ]]; then
    do_log "ALERT (not posted, no hub on this machine): $2" >&2
    printf 'unposted'; return 0
  else
    out="$(ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$1" DESK_CHANNEL=alerts \
      DESK_ALERT_KIND="${3:-}" DESK_KIND=note DESK_BODY="$2" DRY_RUN=0 do_spl_desk_post 2>/dev/null)" || return 1
  fi
  msg="$(grep '^{' <<<"$out" | tail -1 | jq -r '.send.msg_id // .msg_id // empty' 2>/dev/null)"
  [[ -n "$msg" ]] || msg="$(tail -1 <<<"$out")"
  printf '%s' "$msg"
}

# "19 h 30 min" / "12 min" for <seconds>.
spl_asks_dur() {
  local m=$(( $1 / 60 ))
  if (( m >= 60 )); then printf '%d h %d min' $(( m / 60 )) $(( m % 60 )); else printf '%d min' "$m"; fi
}

# ONE direct message to the owner while the no-orchestrator alert <file> has
# been open ASKS_ORCH_PAGE_MIN; <file>.paged marks it sent (until it clears).
# A blocker: the fleet waits on him, the one DM the hub lets an agent open
# (SPL-2584, how-to-post.md rule 18).
# ASKS_ALERT_CMD (ASK_ALERT_OP=page) replaces the message. No owner = a WARN.
spl_asks_owner_page() {  # ALERT_FILE
  local f="$1" msg by text at now min="${ASKS_ORCH_PAGE_MIN:-30}" body out
  [[ "$min" =~ ^[0-9]+$ ]] && (( min > 0 )) || return 0
  [[ -e "$f.paged" ]] && return 0
  { IFS= read -r msg; IFS= read -r by; IFS= read -r text; IFS= read -r at; } <"$f"
  [[ "$at" =~ ^[0-9]+$ ]] || return 0
  now="$(date +%s)"
  (( now - at >= min * 60 )) || return 0
  body="No live orchestrator for $(spl_asks_dur $(( now - at ))) and no seat (claude, grok, agy) on any box took the role over. The #alerts post ($msg) says what to do: ${text/\*\*ALERT\*\* @${ASKS_OWNER:-HUM-none}: /}"
  if [[ -n "${ASKS_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    ASK_ALERT_OP=page ASK_ALERT_MSG="$msg" $ASKS_ALERT_CMD <<<"$body" >/dev/null || { do_log "WARN the owner page failed; retried next tick"; return 0; }
  elif [[ ! "${ASKS_OWNER:-}" =~ ^HUM-[0-9]+$ ]]; then
    do_log "WARN the orch alert is open ${min}+ min and no ASKS_OWNER to page"
  elif [[ -n "${ASKS_HUB_CMD:-}" || "${LANE_MODE:-}" != hub ]]; then
    do_log "PAGE (not sent, no hub on this machine): $body"
  else
    out="$(ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$by" DESK_TO="$ASKS_OWNER" \
      DESK_TASK="$(cat /proc/sys/kernel/random/uuid)" DESK_KIND=blocker DESK_BODY="$body" DRY_RUN=0 do_spl_desk_reply 2>&1)" ||
      { do_log "WARN the owner page failed; retried next tick: $(tail -1 <<<"$out")"; return 0; }
  fi
  date +%s >"$f.paged"
  do_log "PAGE the owner once: the orch alert is open $(spl_asks_dur $(( now - at )))"
}

# The cleared alert: the same post, edited in place (its author edits it). It
# keeps how long it was open (SPL-2521: "Cleared" alone hid 19 h 30 min); an
# alert file from before has no posted time and says nothing about it.
spl_asks_alert_clear() {  # AUTHOR MSG TEXT [POSTED_EPOCH]
  local body open=""
  [[ "$2" == unposted ]] && return 0
  [[ "${4:-}" =~ ^[0-9]+$ ]] && open=" after $(spl_asks_dur $(( $(date +%s) - $4 ))) open"
  body="Cleared $(date -u +%Y-%m-%dT%H:%M:%SZ)$open, nothing to do. Was: ${3/ @${ASKS_OWNER:-HUM-none}/}"
  if [[ -n "${ASKS_ALERT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    ASK_ALERT_OP=clear ASK_ALERT_MSG="$2" $ASKS_ALERT_CMD <<<"$body" >/dev/null
    return
  fi
  ENV="$LANE_ENV" TENANT_ID="$LANE_TENANT" DESK_BOX="$LANE_DESK_BOX" DESK_AGENT="$1" MSG_ID="$2" \
    DESK_BODY="$body" DRY_RUN=0 do_spl_desk_edit >/dev/null 2>&1
}

# d. Close an ask as dead with the reason (Kafka: archived).
spl_asks_dead() {  # ID HOLDER REASON
  spl_asks_mark dead "$1" "$2" "$3" &&
    do_log "OK ask ${1:0:8} dead-lettered: $3"
}
