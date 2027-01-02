#!/bin/bash
#------------------------------------------------------------------------------
# @description The open asks to the orchestrator, oldest first (CLE-77929,
# @description owner bug t1 #spool-hub-bugs 2f7996aa; SPEC-spool-fleet-roles.md
# @description 4.3). An ask is a blocker or task sent to the orchestrator (or any
# @description spool-send.sh --ask <kind>): the sender fires and forgets, and the
# @description ask stays OPEN until the acting orchestrator acks it
# @description (do_spl_ask_ack) and closes it (do_spl_ask_close, done | declined
# @description with a reason). The acting orchestrator runs this ON START and the
# @description lease loop re-raises what nobody acks (do_spl_asks_tick).
# @description Two halves, one ask id (the spool msg_id that carried it):
# @description   hub     - rdb 0097 fleet_asks via `spool ask` (every machine of
# @description             the fleet reads the same rows, so a successor on
# @description             another machine sees what the dead holder left)
# @description   journal - <spool root>/asks/<id>.json (lib/spool-asks.inc.sh),
# @description             written first by the sender, mirrored from the hub on
# @description             every read; an entry the hub has not got yet is
# @description             pushed here first (do_spl_asks_sync) and shown src
# @description             journal while the hub does not answer
# @description Without a fleet (no ASKS_FLEET / lease.conf LEASE_FLEET) the
# @description journal is the whole book: the one-machine behaviour.
# @description The truth for open and done (SPL-8467): the hub row, except a
# @description close journaled here the hub has not taken yet, which wins; a
# @description closed ask is never listed open (ack, close and the tick read
# @description the same book).
# @param ASKS_FORMAT (optional) - table (default) or json
# @param ASKS_ALL (optional) - 1 also lists the closed asks (the hub keeps them a week)
# @param ASKS_ROLE (optional) - the recipient role whose log this is (the topic), default orch
# @param ASKS_FLEET / ASKS_ENV / ASKS_TENANT / ASKS_DESK_BOX (optional) - the hub fleet, env, tenant and pinned desk box; default the LEASE_* values (env, then <spool root>/dispatch/lease.conf)
# @param ASKS_HUB_CMD (optional, tests) - replaces the hub call: gets `ask <op> <args>`, prints the hub's answer
# @param SPOOL_ROOT (optional) - default /var/spool-hub; the journal is <root>/asks
# @example ./run -a do_spl_asks_open
# @example ASKS_ALL=1 ASKS_FORMAT=json ./run -a do_spl_asks_open
#------------------------------------------------------------------------------
# spl_role_seat: the role seat ids in their live vendor letter (SPL-1695)
declare -F spl_role_seat >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../features/spawn-agents/lib/spool-env.inc.sh"

declare -F spl_lane_init >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/spl-lane-map.func.sh"

do_spl_asks_open() {
  local fmt="${ASKS_FORMAT:-table}" rows
  [[ "$fmt" =~ ^(table|json)$ ]] || { do_log "FATAL ASKS_FORMAT must be table or json"; return 1; }
  spl_asks_init || return 1
  spl_asks_sync_pending
  spl_asks_load || return 1
  rows="$ASKS_ROWS"
  [[ "${ASKS_ALL:-0}" == 1 ]] || rows="$(jq -c '[.[] | select(.state == "open" or .state == "acked")]' <<<"$rows")"
  if [[ "$fmt" == json ]]; then
    jq -c --arg f "${LANE_FLEET:-}" --arg h "$ASKS_HUB_STATE" '{fleet: $f, hub: $h, asks: .}' <<<"$rows"
  else
    spl_asks_table "$rows"
    do_log "INFO $(jq '[.[] | select(.state == "open")] | length' <<<"$rows") open, $(jq '[.[] | select(.state == "acked")] | length' <<<"$rows") in progress (hub: $ASKS_HUB_STATE); work one: ASK_ID=<id> ./run -a do_spl_ask_ack | do_spl_ask_close"
  fi
}

# Source the spool libs, settle the hub settings (spl_lane_init: the same
# fleet, env, tenant and desk box the lane map uses) and this machine's box.
spl_asks_init() {
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  local feat
  feat="$(cd "${BASH_SOURCE[0]%/*}/../features/spawn-agents/lib" && pwd)"
  declare -F spool_valid_id >/dev/null || source "$feat/spool-env.inc.sh"
  declare -F spool_fleet_orchestrator >/dev/null || source "$feat/spool-fleet.inc.sh"
  declare -F spool_ask_journal_open >/dev/null || source "$feat/spool-asks.inc.sh"
  spl_asks_conf
  local k
  for k in FLEET ENV TENANT DESK_BOX; do
    local a="ASKS_$k" l="LANE_$k"
    [[ -n "${!a:-}" ]] && printf -v "$l" '%s' "${!a}"
  done
  # read by spl_lane_init (a tests' hub stub)
  # shellcheck disable=SC2034
  [[ -n "${ASKS_HUB_CMD:-}" ]] && LANE_HUB_CMD="$ASKS_HUB_CMD"
  ASKS_HUB_STATE=off
  if ! spl_lane_init; then
    # a fleet whose hub cannot be reached from here (no pinned desk): the
    # journal still works; the hub half is reported, never a reason to drop
    # an ask
    do_log "WARN the hub half is not configured on this machine: journal only"
    LANE_MODE=local
  fi
  [[ "$LANE_MODE" == hub ]] && ASKS_HUB_STATE=ok
  ASKS_BOX="${LANE_BOX:-$(spl_desk_box_default)}"
  return 0
}

# The ASKS_* knobs from the dispatch lease.conf for the keys not already in
# the environment. Read, never sourced.
spl_asks_conf() {
  local f="$SPOOL_ROOT/dispatch/lease.conf" k v
  [[ -f "$f" ]] || return 0
  while IFS='=' read -r k v; do
    [[ -z "${!k:-}" ]] && printf -v "$k" '%s' "$v"
  done < <(grep -E "^(ASKS_(RERAISE_MIN|OWNER_MIN|ALERT_MIN|ORCH_STALE|OWNER|LOCK_MIN|MAX_RAISES)=[A-Za-z0-9-]+|(ASKS_SEATS|LEASE_PRIORITY|LEASE_PRIORITY_ORCH)=[a-z0-9@,-]+|LEASE_ORCH=${SPOOL_PARTICIPANT_RX})\$" "$f")
  return 0
}

# `spool ask <op> <args>` through the lane map's hub call (same desk, same timeout).
spl_asks_hub() {
  if [[ -n "${ASKS_HUB_CMD:-}" ]]; then "$ASKS_HUB_CMD" ask "$@"; return; fi
  spl_lane_desk_spool "${ASKS_TIMEOUT:-30}" ask "$@"
}

# The hub's asks (all states) as a JSON array, or exit 1 when it does not
# answer. Tried ASKS_HUB_TRIES times (default 3), ASKS_HUB_BACKOFF seconds
# apart (default 2): one dropped read turned that ask action into "journal
# only", and a close of an ask written on another box then FATALed "no ask in
# this fleet's book" (SPL-8623, 2026-12-19: the orchestrator's reads failed
# now and then while other reads on the same box mirrored hub rows minutes
# apart). Each failed try is logged on stderr with its rc and the hub's last
# line (ASKS_ERR, when set, gets the raw stderr too): the tries went to
# /dev/null, so "the hub did not answer" never said why.
spl_asks_hub_list() {
  local out rc n why tries="${ASKS_HUB_TRIES:-3}" wait="${ASKS_HUB_BACKOFF:-2}" errf
  [[ "$LANE_MODE" == hub ]] || return 1
  [[ "$tries" =~ ^[1-9][0-9]?$ ]] || tries=3
  [[ "$wait" =~ ^[0-9]+$ ]] || wait=2
  errf="$(mktemp)" || return 1
  for (( n = 1; n <= tries; n++ )); do
    rc=0
    out="$(spl_asks_hub list --fleet "$LANE_FLEET" --role "${ASKS_ROLE:-orch}" --all 2>"$errf")" || rc=$?
    if (( rc == 0 )) && jq -e -c '.asks | if type == "array" then . else error("no asks") end' <<<"$out" 2>/dev/null; then
      rm -f "$errf"; return 0
    fi
    why="rc $rc: $(spl_asks_hub_reason "$(cat "$errf"; (( rc == 0 )) && printf 'no asks in the answer\n')")"
    [[ -n "${ASKS_ERR:-}" ]] && cat "$errf" >>"$ASKS_ERR" 2>/dev/null
    do_log "WARN the hub asks read try $n/$tries: $why" >&2
    (( n < tries )) && sleep "$wait"
  done
  rm -f "$errf"
  return 1
}

# ASK_DISCUSSION, when set, is the owner topic id the hub stores (rdb 0241).
spl_asks_discussion_ok() {
  [[ -z "${ASK_DISCUSSION:-}" || "$ASK_DISCUSSION" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL ASK_DISCUSSION must be the owner topic id (a full lowercase UUID), got '$ASK_DISCUSSION'" >&2; return 1; }
}

# `spool ask put` of one journal record, the hub's answer on stdout. Empty
# discussion or source_msg_ids sends no flag: a box whose spool binary predates
# it keeps syncing.
spl_asks_put_rec() {  # RECORD-JSON
  local disc sm
  local -a extra=()
  disc="$(jq -r '.discussion // ""' <<<"$1")"
  [[ -n "$disc" ]] && extra+=(--discussion "$disc")
  while IFS= read -r sm; do
    [[ -n "$sm" ]] && extra+=(--source-msg "$sm")
  done < <(jq -r 'if (.source_msg_ids | type) == "array" then .source_msg_ids[] else empty end' <<<"$1")
  spl_asks_hub put --fleet "$LANE_FLEET" --id "$(jq -r '.ask_id' <<<"$1")" --kind "$(jq -r '.kind' <<<"$1")" \
    --role "$(jq -r '.role // "orch"' <<<"$1")" --from "$(jq -r '.from' <<<"$1")" --topic "$(jq -r '.topic' <<<"$1")" \
    --summary "$(jq -r '.summary' <<<"$1")" --deadline "$(jq -r '.deadline_at // ""' <<<"$1")" "${extra[@]}"
}

# The hub's own words for a refusal: its last non-empty output line, one line.
spl_asks_hub_reason() {  # OUTPUT
  local r
  r="$(printf '%s\n' "$1" | sed '/^[[:space:]]*$/d' | tail -n 1 | tr -d '\000-\037\177' | cut -c1-300)"
  printf '%s' "${r:-(no answer text)}"
}

# Push every journal entry the hub has not got (synced false): a new ask is
# put, a later state is replayed as its op. A 409 (closed elsewhere) takes the
# hub's row. Best effort: what fails stays unsynced for the next tick, and is
# named with the hub's reason (SPL-7536: a count alone hid a topic refusal).
spl_asks_sync_pending() {
  [[ "$LANE_MODE" == hub ]] || return 0
  local rec id state by out n=0 bad=0
  while IFS= read -r rec; do
    [[ -n "$rec" ]] || continue
    id="$(jq -r '.ask_id' <<<"$rec")"; state="$(jq -r '.state' <<<"$rec")"
    if ! out="$(spl_asks_put_rec "$rec" 2>&1)"; then
      do_log "WARN ask ${id:0:8} not on the hub: $(spl_asks_hub_reason "$out")"
      bad=$((bad + 1)); continue
    fi
    if [[ "$state" != open ]]; then
      by="$(jq -r 'if .state == "acked" then .acked_by else .closed_by end' <<<"$rec")"
      local op="$state"
      case "$state" in acked) op=ack ;; declined) op=decline ;; esac
      if ! out="$(spl_asks_hub "$op" --fleet "$LANE_FLEET" --id "$id" --by "${by:-${ASKS_BY:-$(spl_role_seat 1)}}" --reason "$(jq -r '.reason' <<<"$rec")" 2>&1)" &&
         ! grep -q 'ask_closed' <<<"$out"; then
        do_log "WARN ask ${id:0:8} not on the hub ($op): $(spl_asks_hub_reason "$out")"
        bad=$((bad + 1)); continue
      fi
    fi
    spool_ask_journal_set "$id" '{"synced":true}' sync hub
    n=$((n + 1))
  done < <(spool_ask_journal_list | jq -c 'select(.synced == false)')
  (( n > 0 )) && do_log "INFO pushed $n journal ask(s) to the hub"
  (( bad > 0 )) && { do_log "WARN $bad journal ask(s) not on the hub yet (kept, retried next tick)"; ASKS_HUB_STATE=partial; }
  return 0
}

# The merged book as a JSON array, open first then oldest first. Hub rows win
# for the ids the hub knows and are mirrored into the journal; a journal
# entry the hub does not know is kept while unsynced (src journal) and dropped
# once synced (the hub pruned it a week after it closed). One exception
# (SPL-8467): a close (done, declined, dead) journaled here that the hub has
# not taken yet (synced false) wins over the hub's open or acked row, src
# journal: a closed ask is never listed or re-raised as open because only
# one source knows it is closed.
spl_asks_rows() {
  local hub="" now ok=false
  now="$(date -u +%s)"
  if [[ "$LANE_MODE" == hub ]]; then
    if hub="$(spl_asks_hub_list)"; then
      ok=true
      spl_asks_mirror "$hub"
    else
      ASKS_HUB_STATE=unreachable hub=""
      do_log "WARN the hub did not answer: these are this machine's journal asks only" >&2
    fi
  fi
  # the hub's book goes in on stdin, never as an argument: past ARG_MAX (or
  # 128 KiB in one argument) exec fails with "Argument list too long"
  TZ=UTC jq -c --argjson ok "$ok" --arg role "${ASKS_ROLE:-orch}" --argjson now "$now" --slurpfile loc <(spool_ask_journal_list) '
    def secs: if . == null or . == "" then null else (sub("\\.[0-9]+"; "") | fromdateiso8601) end; # TZ=UTC jq
    def shut: .state == "done" or .state == "declined" or .state == "dead";
    ([ $loc[] | select(type == "object" and (.ask_id | type) == "string" and .synced == false and shut) | {key: .ask_id, value: .} ] | from_entries) as $closed
    | map(. + {src: "hub"} | ($closed[.ask_id] // null) as $j
          | if $j != null and (shut | not) then . + {state: $j.state, closed_by: ($j.closed_by // ""), reason: ($j.reason // ""), src: "journal"} else . end) as $h
    | ($h | map({key: .ask_id, value: true}) | from_entries) as $known
    | $h + [ $loc[] | select((.role // "orch") == $role) | select(($known[.ask_id] // false) | not) | select(.synced == false or ($ok | not))
             | . + {src: "journal", age_s: ($now - (.created_at | secs)),
                    quiet_s: ($now - ([(.updated_at | secs), (.raised_at | secs // 0)] | max))} ]
    | map(. + {overdue: ((.deadline_at | secs) as $d | $d != null and $d < $now and (.state == "open" or .state == "acked"))})
    | sort_by((if .state == "open" or .state == "acked" then 0 else 1 end), -(.age_s // 0))' <<<"${hub:-[]}"
}

# spl_asks_rows into ASKS_ROWS in THIS shell (not a $(...) subshell), so the
# ASKS_HUB_STATE it settles (unreachable) reaches the caller.
spl_asks_load() {
  local tmp rc=0
  tmp="$(mktemp)" || return 1
  spl_asks_rows >"$tmp" || rc=$?
  ASKS_ROWS="$(cat "$tmp")"; rm -f "$tmp"
  return "$rc"
}

# Write the hub's rows into this machine's journal, so the file system holds
# the state too; a local change the hub has not got yet (synced false) wins.
# One jq picks the rows to write against the whole journal (a jq per row was
# ~5 forks x every hub row, ~40 s on sat, c-509). The rows are written in one
# batch (SPL-10288: cat, mv, date and a jq per row cost ~17 ms each, and a read
# from a pipe goes byte by byte, 2.5 s for a 3 MB book): a hidden dir beside the
# journal, then one mv, a rename per file as _spool_ask_write does.
spl_asks_mirror() {
  local out d tmp now rc=0
  out="$(spl_asks_mirror_rows "$1")"
  [[ -n "$out" ]] || return 0
  d="$(spool_asks_dir)" && tmp="$(mktemp -d "$d/.mirror.XXXXXX")" || return 1
  now="$(spool_asks_now)"
  (
    umask 002
    while read -r id state rec; do
      printf '%s\n' "$rec" >"$tmp/$id.json" || { rm -f "$tmp/$id.json"; continue; }
      printf '%s mirror %s hub %s\n' "$now" "$id" "$state" >>"$tmp/log"
    done <<<"$out"
    printf '%s\0' "$tmp"/*.json | xargs -0 mv -f -t "$d" -- || exit 1
    cat "$tmp/log" 2>/dev/null >>"$d/journal.log" || true
  ) || rc=1
  rm -rf "$tmp"
  return "$rc"
}

# "<ask id> <state> <record>" of each hub row the journal lacks or holds older.
spl_asks_mirror_rows() {
  jq -r --slurpfile loc <(spool_ask_journal_list) '
    # the hub omits empty fields: compare them as "" / [] so an unchanged row is not rewritten
    def key: [.state, (.raised_n // 0), (.acked_by // ""), (.closed_by // ""), (.escalated_at // ""), (.discussion // ""), (.source_msg_ids // [])];
    ($loc | map(select(type == "object" and (.ask_id | type) == "string") | {key: .ask_id, value: .}) | from_entries) as $j
    | .[] | select((.ask_id | type) == "string") | . as $row | $j[$row.ask_id] as $cur
    | select($cur == null or ($cur.synced != false and ($cur | key) != ($row | key)))
    | "\($row.ask_id) \($row.state | if . == "" then "-" else . end) \($row | {ask_id, role: (.role // "orch"), kind, from, to: "", topic, summary, deadline_at: (.deadline_at // ""), discussion: (.discussion // ""), source_msg_ids: (.source_msg_ids // []), state,
            acked_by: (.acked_by // ""), closed_by: (.closed_by // ""), reason: (.reason // ""),
            raised_n, raised_at: (.raised_at // ""), escalated_at: (.escalated_at // ""),
            created_at, updated_at, synced: true} | tojson)"' <<<"$1"
}

# One ask by its id or a unique prefix of it (8 hex digits is the usual
# hand-typed form): prints the full id, exit 1 when none or several match.
spl_asks_resolve() {
  local want="$1" rows="$2" hits
  [[ "$want" =~ ^[0-9a-f-]{4,36}$ ]] || { do_log "FATAL ASK_ID must be an ask id (or its first 8 hex digits), got '$want'" >&2; return 1; }
  hits="$(jq -r --arg w "$want" '[.[] | select(.ask_id | startswith($w)) | .ask_id] | unique | .[]' <<<"$rows")"
  case "$(grep -c . <<<"$hits")" in
    1) printf '%s' "$hits" ;;
    0) do_log "FATAL no ask $want in this fleet's book (do_spl_asks_open ASKS_ALL=1)" >&2; return 1 ;;
    *) do_log "FATAL $want matches several asks: $(tr '\n' ' ' <<<"$hits")" >&2; return 1 ;;
  esac
}

# The acting agent, as <ID>@<box>: ASK_BY, else SPOOL_AGENT_ID, else the
# caller's PROVEN id (spl_asks_proven_id), else this machine's orchestrator.
# `sudo -u <user> ./run` drops SPOOL_AGENT_ID, so a seat 2 or 3 action fell
# to LEASE_ORCH and sent its reply as seat 1, which spool-send.sh refuses
# since SPL-7850 (SPL-8125). A cron job proves no id and keeps the fallback.
spl_asks_by() {
  local by="${ASK_BY:-${SPOOL_AGENT_ID:-}}"
  [[ -n "$by" ]] || by="$(spl_asks_proven_id)"
  [[ -n "$by" ]] || by="${LEASE_ORCH:-${SPOOL_ORCHESTRATOR_ID:-}}"
  [[ "$by" == *@* ]] || by="$by@$ASKS_BOX"
  { spl_is_participant_id "${by%@*}" && [[ "${by##*@}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]]; } || { do_log "FATAL ASK_BY must be <ID>@<box>, got '$by'" >&2; return 1; }
  printf '%s' "$by"
}

# The agent id this caller's process chain proves (spool-caller.inc.sh
# send_caller_proof, the proof spool-send.sh judges --from by): its tmux
# window's id, or nothing (a box job, the GC window, a detached process).
# Under SPOOL_TEST=1 only the seam is read (SPOOL_FROM_GUARD_PROC, a fake
# /proc), never the real one: a test run from an agent's window would take
# that agent's id.
spl_asks_proven_id() {
  local mode=real id how
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then
    [[ -n "${SPOOL_FROM_GUARD_PROC:-}" ]] || return 0
    mode=seam
  fi
  declare -F send_caller_proof >/dev/null ||
    source "${BASH_SOURCE[0]%/*}/../features/spawn-agents/lib/spool-caller.inc.sh" || return 0
  # the tmux socket and box user the pane leg reads, as spool-send.sh resolves
  # them; in the subshell only (no bins, no build: SPOOL_ENV_NO_BINS)
  read -r id how < <(
    { [[ -n "${SPOOL_TMUX_SOCKET:-}" && -n "${SPOOL_BOX_USER:-}" ]] ||
      SPOOL_BIN="${SPOOL_BIN:-spool}" SPOOL_ENV_NO_BINS=1 spool_env_resolve; } >/dev/null 2>&1
    send_caller_proof "$mode" 2>/dev/null)
  [[ "$how" == pane ]] && spl_is_agent_id "$id" && printf '%s' "$id"
  return 0
}

spl_asks_table() {
  jq -r '
    def cut($n): if length > $n then .[0:$n-1] + "~" else . end;
    def dur: if . == null then "-" elif . < 3600 then "\(. / 60 | floor)m" elif . < 172800 then "\(. / 3600 | floor)h" else "\(. / 86400 | floor)d" end;
    (["ASK", "KIND", "STATE", "AGE", "QUIET", "RAISED", "FROM", "TOPIC", "BY", "SUMMARY", "SRC"] | @tsv),
    (.[] | [ .ask_id[0:8], .kind, (.state + (if .overdue then "!" else "" end)), (.age_s | dur), (.quiet_s | dur),
             (.raised_n | tostring), .from, (.topic | cut(10)),
             ((if .state == "acked" then .acked_by else .closed_by end) // "" | if . == "" then "-" else . end),
             ((.summary + (if .reason != "" and .reason != null then " | " + .reason else "" end)) | cut(70)), .src ] | @tsv)' <<<"$1" |
    column -t -s $'\t'
}
