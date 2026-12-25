#!/bin/bash
#------------------------------------------------------------------------------
# @description UNSTUCK THE QUEUE (SPL-8403; owner HUM-10, 2026-12-18). READ THIS
# @description BEFORE YOU RUN IT: it is printed at the start of every run too.
# @description
# @description WHAT IT IS FOR. A catch-22: priority-1 work that cannot start
# @description (its After: prerequisite has not landed, its discussion is
# @description paused, it names no brief) holds EVERY other row of the spawn
# @description queue (PRIO-01 first, SPL-8310), and a new fleet blocker must go
# @description first. One call, three inputs, puts that one issue
# @description (UNSTUCK_ISSUE) first over EVERYTHING and frees the queue.
# @description
# @description WHAT IT CHANGES - DRASTIC AND FLEET-WIDE, every workspace:
# @description  A rows   every queued priority-1 row of another issue that
# @description           cannot start gets OWN priority 2 (its topic untouched)
# @description  B shift  n+1 on every topic that is set below 5 and not
# @description           archived, every open issue (the rdb 0390 trigger moves
# @description           the linked ones; the rest get +1 once, never twice)
# @description           and every waiting queue row ranked by its own
# @description           priority. 5 stays 5; priority 0 (none) stays 0
# @description  C pin    UNSTUCK_ISSUE to 1, the topics it links to 1 (listed
# @description           in the dry run), its waiting queue rows to own 1.
# @description           It REFUSES when a pinned topic would put any other
# @description           open issue, lane or queue row back at 1 (CONFLICT)
# @description  D tell   after the COMMIT, one spool note to every live and
# @description           paused lane agent of the fleet, any box, plus the
# @description           dispatch lease holder and the orch: the fleet
# @description           priority shifted. Those lanes are NOT stopped or
# @description           resumed, only told.
# @description A-C run in ONE transaction with count guards and a read-back:
# @description afterwards UNSTUCK_ISSUE is the only open priority-1 issue of the
# @description instance and its rows the only priority-1 rows, or nothing is
# @description committed. Role seats (001-003) are never written for their own
# @description sake: the hub ranks a role seat 1 anyway, they stay at 1.
# @description
# @description WHEN NOT TO USE IT. Not to re-rank ordinary work (set a
# @description discussion's priority), not to start one row (a hand
# @description placement), not while the owner has not named the issue and given
# @description his msg id. At most 3 runs may be open at once ("open unstuck
# @description runs: n of 3"): a 4th would squash every priority into 5, so it
# @description refuses and names the open ones. A run closes when its issue is
# @description done.
# @description
# @description HOW. 1) DRY_RUN=1 (the default) first: it runs every write and
# @description rolls back, so its counts are exact; READ its AROW, PIN,
# @description CONFLICT, PLAN and TELL lines. 2) DRY_RUN=0 only on the OWNER's
# @description order, by his msg id (UNSTUCK_OWNER_MSG), and only within
# @description UNSTUCK_PLAN_MAX_MIN (60) of that dry run: it refuses when the
# @description counts moved since ("count mismatch": dry-run again). Every row
# @description it writes carries "<owner msg id> unstuck-the-queue". 3) The
# @description backup (CSVs of topic_priorities, issues, fleet_asks) goes to
# @description /var/tmp/<run id>/ before any write; the run prints the exact
# @description undo: do_spl_unstuck_the_queue_undo with UNSTUCK_RUN=<run id>,
# @description refused while a LATER run is still open. 4) The same three inputs
# @description again resend only the notes that failed (one per agent per run).
# @description Ledger: <spool root>/dispatch/unstuck/ledger.tsv (run id, env, key,
# @description owner msg, time, backup dir, state).
# @param ENV (required) - dev or prd
# @param UNSTUCK_ISSUE (required) - the issue that must go first, <PREFIX>-<n> of the operator workspace
# @param UNSTUCK_OWNER_MSG (required) - the owner's msg id (uuid) that ordered it; the writer of every row
# @param DRY_RUN (optional) - 1 (default): plan, counts and the would-send list, nothing written; 0 writes
# @param AGENT_ID (optional) - the sender of the step D notes; needed with DRY_RUN=0
# @param UNSTUCK_PLAN_MAX_MIN (optional) - minutes a dry run stays valid for DRY_RUN=0, default 60
# @param SPL_UNSTUCK_DIR (optional) - the ledger dir, default <spool root>/dispatch/unstuck (tests)
# @param SPL_UNSTUCK_BACKUP_ROOT (optional) - where <run id>/ backups go, default /var/tmp (tests)
# @param SPL_UNSTUCK_SEND (optional) - replaces spool-send.sh (tests)
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=prd UNSTUCK_ISSUE=SPL-8402 UNSTUCK_OWNER_MSG=<uuid> ./run -a do_spl_unstuck_the_queue
# @example ENV=prd UNSTUCK_ISSUE=SPL-8402 UNSTUCK_OWNER_MSG=<uuid> AGENT_ID=c-001 DRY_RUN=0 ./run -a do_spl_unstuck_the_queue
#------------------------------------------------------------------------------
do_spl_unstuck_the_queue() {
  _spl_unstuck_banner "${BASH_SOURCE[0]}"
  do_require_bin psql jq flock || return 1
  local key="${UNSTUCK_ISSUE:-}" owner_msg="${UNSTUCK_OWNER_MSG:-}" dry=1 dir lock rc=0
  [[ "$key" =~ ^([A-Z][A-Z0-9]{0,9})-([1-9][0-9]{0,8})$ ]] ||
    { do_log "FATAL UNSTUCK_ISSUE must be an issue key like SPL-123, got: '$key'"; return 1; }
  [[ "$owner_msg" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL UNSTUCK_OWNER_MSG must be the owner's msg id (a uuid), got: '$owner_msg'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  (( dry )) || [[ "${AGENT_ID:-}" =~ ^[a-zA-Z]+-[0-9]+$ ]] ||
    { do_log "FATAL DRY_RUN=0 needs AGENT_ID (your id: the sender of the step D notes)"; return 1; }
  dir="$(_spl_unstuck_dir)"
  mkdir -p "$dir" || { do_log "FATAL cannot create the ledger dir $dir"; return 1; }
  lock="$dir/.lock"
  exec {SPL_UNSTUCK_FD}>>"$lock" || return 1
  flock -n "$SPL_UNSTUCK_FD" || { do_log "FATAL another unstuck run holds $lock: refused"; exec {SPL_UNSTUCK_FD}>&-; return 1; }
  _spl_unstuck_main "$key" "$owner_msg" "$dry" "$dir" || rc=$?
  exec {SPL_UNSTUCK_FD}>&-
  return "$rc"
}

# The run under the ledger lock: the resume of an applied run's notes, the
# stack limit, the dry-run-first rule, then the cloud step.
_spl_unstuck_main() {  # KEY MSG DRY DIR
  local key="$1" owner_msg="$2" dry="$3" dir="$4" open run plan
  open="$(_spl_unstuck_open "$dir")"
  do_log "INFO open unstuck runs: $(grep -c . <<<"$open") of 3 ($ENV)${open:+: $(cut -f1,3 <<<"$open" | tr '\t\n' ' ;')}"
  run="$(awk -F'\t' -v k="$key" -v m="$owner_msg" '$3 == k && $4 == m { print $1 }' <<<"$open" | tail -n 1)"
  if [[ -n "$run" ]]; then
    do_log "INFO $key was applied by run $run on owner msg $owner_msg: nothing is written again; only the notes not yet sent go out"
    (( dry )) && { _spl_unstuck_tell_list "$dir/$run"; return 0; }
    _spl_unstuck_tell "$dir/$run" "$key" "$owner_msg"; return
  fi
  plan="$dir/plan-$ENV-$(_spl_unstuck_label "$key")-$owner_msg.txt"
  if (( ! dry )); then
    [[ -s "$plan" ]] && (( $(date +%s) - $(stat -c %Y "$plan") <= ${UNSTUCK_PLAN_MAX_MIN:-60} * 60 )) ||
      { do_log "FATAL DRY_RUN=0 needs a dry run of $(_spl_unstuck_label "$key") on owner msg $owner_msg in the last ${UNSTUCK_PLAN_MAX_MIN:-60} min: run it with DRY_RUN=1 first and read it"; return 1; }
  fi
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_UNSTUCK_KEY="$key" SPL_UNSTUCK_MSG="$owner_msg" SPL_UNSTUCK_DRY="$dry" SPL_UNSTUCK_LEDGER="$dir" \
    SPL_UNSTUCK_PLAN="$plan" SPL_UNSTUCK_OPEN_KEYS="$(cut -f3 <<<"$open" | paste -sd,)" \
    spl_via_proxy _spl_unstuck_run
}

# The SQL step (run.sql), then the dry run's plan or the real run's ledger
# row, notes and undo line. In the proxy's shell (SPL_PROXY_DSN).
_spl_unstuck_run() {
  local key="$SPL_UNSTUCK_KEY" dry="$SPL_UNSTUCK_DRY" dir="$SPL_UNSTUCK_LEDGER" run bk="/dev/null" out expect=""
  run="unstuck-$(date -u +%Y%m%dT%H%M%SZ)-$(_spl_unstuck_label "$key")"
  if (( ! dry )); then
    bk="${SPL_UNSTUCK_BACKUP_ROOT:-/var/tmp}/$run"
    (umask 077; mkdir -p "$bk") || { do_log "FATAL cannot create the backup dir $bk: nothing was written"; return 1; }
    expect="$(cat "$SPL_UNSTUCK_PLAN")"
  fi
  out="$(_spl_unstuck_psql "$key" "$dry" "$expect" "$bk")"; local rc=$?
  if [[ "$key" == +* ]]; then _spl_triage_report "$out"; else _spl_unstuck_report "$out"; fi
  _spl_unstuck_close "$dir" "$out" "$dry"
  if (( rc != 0 )); then
    do_log "FATAL the unstuck statement failed or was refused on $ENV (nothing was committed): $(grep -E 'ERROR|FATAL' <<<"$out" | sed -n 1,3p)"
    [[ "$bk" == /dev/null ]] || rm -rf "$bk"
    return 1
  fi
  if (( dry )); then
    grep $'^PLAN\t' <<<"$out" | cut -f2 >"$SPL_UNSTUCK_PLAN"
    _spl_unstuck_tell_list "" "$out"
    do_log "OK DRY_RUN rolled back: nothing was written. To apply it (owner's order only): ${SPL_UNSTUCK_AGAIN:-ENV=$ENV UNSTUCK_ISSUE=$key UNSTUCK_OWNER_MSG=$SPL_UNSTUCK_MSG AGENT_ID=<your id> DRY_RUN=0 ./run -a do_spl_unstuck_the_queue}"
    return 0
  fi
  grep -qx COMMITTED <<<"$out" || { do_log "FATAL $ENV: no COMMITTED line: treat it as not applied and read the output above"; return 1; }
  mkdir -p "$dir/$run" && grep $'^TELL\t' <<<"$out" | cut -f2- >"$dir/$run/tell.tsv"
  awk -F'\t' '$1 == "KEY" { print $5 }' <<<"$out" >"$dir/$run/title"
  printf '%s\t%s\t%s\t%s\t%s\t%s\topen\n' "$run" "$ENV" "$key" "$SPL_UNSTUCK_MSG" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$bk" >>"$dir/ledger.tsv"
  rm -f "$SPL_UNSTUCK_PLAN"
  do_log "OK $ENV: run $run committed by $GCP_ACCOUNT; backup $bk"
  do_log "INFO undo (owner's order only, refused while a later run is open): ENV=$ENV UNSTUCK_RUN=$run UNSTUCK_OWNER_MSG=<owner msg of the undo> DRY_RUN=0 ./run -a do_spl_unstuck_the_queue_undo"
  _spl_unstuck_tell "$dir/$run" "$key" "$SPL_UNSTUCK_MSG"
}

# One run.sql transaction; prints its lines (and its error), returns psql's code.
_spl_unstuck_psql() {  # KEY DRY EXPECT BACKUP_DIR
  local bk="$4" f_tp=/dev/null f_is=/dev/null f_fa=/dev/null f_ia=/dev/null sql=run
  [[ "$1" == +* ]] && sql=triage
  [[ "$bk" == /dev/null ]] || { f_tp="$bk/topic_priorities.before.csv"; f_is="$bk/issues.before.csv"; f_fa="$bk/fleet_asks.before.csv"; f_ia="$bk/issues.after.csv"; }
  (umask 077; spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 \
    -v prefix="${1%-*}" -v num="${1##*-}" -v keep="$1" -v by="$(_spl_unstuck_by "$1" "$SPL_UNSTUCK_MSG")" -v dry="$2" -v expect="$3" \
    -v bk_tp="$f_tp" -v bk_is="$f_is" -v bk_fa="$f_fa" -v bk_ia="$f_ia" -v ledger_keys="${SPL_UNSTUCK_OPEN_KEYS:-}" \
    -f "$PROJ_PATH/src/sql/unstuck-the-queue/$sql.sql" </dev/null 2>&1)
}

# KEY in a file name and a run id. A triage run's key is its whole keep list
# (+SPL-1+SPL-2: the ledger closes the run when none of them is open any more).
_spl_unstuck_label() {  # KEY
  [[ "$1" == +* ]] || { printf '%s' "$1"; return 0; }
  printf 'triage-%s' "$(printf '%s' "$1" | sha256sum | cut -c1-8)"
}

# The writer a run leaves on every row, "<owner msg id> <action>".
_spl_unstuck_by() {  # KEY MSG
  if [[ "$1" == +* ]]; then printf '%s priority-triage-shift' "$2"; else printf '%s unstuck-the-queue' "$2"; fi
}

# The run's lines, for the agent who reads it.
_spl_unstuck_report() {  # OUT
  awk -F'\t' '
    $1 == "KEY"      { printf "KEY %s (%s) %s, priority %s now -> 1\n", $3, $2, $5, $4 }
    $1 == "AROW"     { printf "A   row %s (%s) cannot start: %s -> own priority 2\n", $2, $3, $4 }
    $1 == "KEYROW"   { printf "C   key row %s (%s) -> own priority 1%s\n", $2, $3, ($4 == "-" ? "" : "; it HOLDS: " $4) }
    $1 == "PIN"      { printf "C   topic %s/%s (after the shift: %s) -> 1, raised through the issue-to-discussion follow\n", $2, $3, $4 }
    $1 == "CONFLICT" { printf "REFUSED %s %s/%s would go to 1 with topic %s\n", $2, $3, $4, $5 }
    $1 == "P1LEFT"   { printf "REFUSED read-back: %s %s still at priority 1\n", $2, $3 }
    $1 == "PLAN"     { split($2, a, ","); printf "PLAN rows(A)=%s own-ranked asks(B)=%s topics(B)=%s open issues 1-4(B)=%s pin topics(C)=%s\n", a[1], a[2], a[3], a[4], a[5] }
    $1 == "LEDGER_DONE" { printf "LEDGER run of %s closes: the issue is no longer open\n", $2 }
    $1 == "DONE"     { printf "DONE %s: %s\n", $2, $3 }
    $1 == "AFTER"    { after[$2] = after[$2] " p" $3 "=" $4 }
    $1 == "TELL"     { n++; if ($8 == 1) r++ }
    END { for (t in after) printf "AFTER %s:%s\n", t, after[t]
          printf "D   %d live or paused lane agent(s) to tell (%d role seat(s): FYI, they stay at 1)\n", n, r }' <<<"$1"
  grep -E '^(psql:|ERROR)' <<<"$1" || true
}

# The header block above, printed at the start of every run.
_spl_unstuck_banner() {  # FILE
  sed -n 's/^# @description \{0,1\}//p' "$1"
  echo "------------------------------------------------------------------------------"
}

# The ledger dir: SPL_UNSTUCK_DIR, else <spool root>/dispatch/unstuck.
_spl_unstuck_dir() {
  printf '%s' "${SPL_UNSTUCK_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/unstuck}"
}

# The open runs of ENV, one ledger line each (run env key msg at backup state).
_spl_unstuck_open() {  # DIR
  [[ -r "$1/ledger.tsv" ]] || return 0
  awk -F'\t' -v e="$ENV" '$2 == e && $7 == "open"' "$1/ledger.tsv"
}

# A run whose key is no longer open closes (DRY_RUN=0 only; a dry run names it).
_spl_unstuck_close() {  # DIR OUT DRY
  local keys
  keys="$(awk -F'\t' '$1 == "LEDGER_DONE" { print $2 }' <<<"$2" | paste -sd,)"
  [[ -n "$keys" && "$3" == 0 && -r "$1/ledger.tsv" ]] || return 0
  awk -F'\t' -v OFS='\t' -v e="$ENV" -v k=",$keys," '$2 == e && $7 == "open" && index(k, "," $3 ",") { $7 = "closed" } 1' \
    "$1/ledger.tsv" >"$1/ledger.tsv.$$" && mv -f "$1/ledger.tsv.$$" "$1/ledger.tsv"
  do_log "INFO ledger: the runs of $keys closed (their issue is no longer open)"
}

# Step D. One spool note per live or paused lane agent of the run (any box,
# role seats too), then one to the dispatch lease holder and one to the orch; each
# address once per run (<run dir>/told.tsv), so the same inputs again send
# only what failed. A failed send is listed, never undoes the COMMIT.
_spl_unstuck_tell() {  # RUN_DIR KEY MSG
  local rd="$1" key="$2" owner_msg="$3" head step queue addr seen="" sent=0 failed=() agent box issue old new role body
  queue="Queued rows at priority 2 and lower wait behind $key (PRIO-01 first)"
  step=" Finish or park your current step as your brief says; ${queue/#Q/q}."
  head="FLEET PRIORITY SHIFT: a new fleet blocker $key \"$(cat "$rd/title" 2>/dev/null)\" was found and is now the only priority 1 (owner msg $owner_msg)."
  [[ "$key" == +* ]] && { { IFS= read -r head; IFS= read -r step; IFS= read -r queue; } < <(_spl_triage_note "$key" "$owner_msg"); key="$(_spl_unstuck_label "$key")"; }
  touch "$rd/told.tsv"
  while IFS=$'\t' read -r _ agent box issue old new role; do
    addr="$agent@$box"
    [[ " $seen " == *" $addr "* ]] && continue
    seen+=" $addr"
    if (( role )); then body="$head Your lane $issue is a role seat: it stays at priority 1 (FYI)."
    else body="$head Your lane $issue moved from priority $old to $new."
    fi
    body+="$step"
    _spl_unstuck_send_once "$rd" "$addr" "$key" "$body" && sent=$((sent + 1)) || failed+=("$addr")
  done <"$rd/tell.tsv"
  body="$head Run $(basename "$rd") on $ENV: $sent lane agent(s) told${failed[*]:+, NOT reached: ${failed[*]}}. $queue; running lanes were told, not stopped."
  for addr in "$(_spl_unstuck_holder)" orchestrator; do
    [[ -n "$addr" ]] || continue
    _spl_unstuck_send_once "$rd" "$addr" "$key" "$body" || failed+=("$addr")
  done
  if (( ${#failed[@]} )); then
    do_log "WARN step D: ${#failed[@]} note(s) NOT delivered: ${failed[*]} - the DB step stands; run the same command again to resend only these"
    return 0
  fi
  do_log "OK step D: every live and paused lane agent, the dispatch lease holder and the orch are told (task dispatch-unstuck-$key)"
}

# 0 = ADDR has the note of this run: sent now, or before (told.tsv).
_spl_unstuck_send_once() {  # RUN_DIR ADDR KEY BODY
  local rc=0 send="${SPL_UNSTUCK_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  grep -qxF "$2" "$1/told.tsv" && return 0
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" SPOOL_ASKS=0 bash "$send" --from "$AGENT_ID" --to "$2" --kind note \
    --task "dispatch-unstuck-$3" --no-ask --body "$4" >/dev/null 2>&1 </dev/null || rc=$?
  # spool-send.sh: 1-9 = delivered, only the poke did not ring
  (( rc >= 10 || rc == 2 )) && return 1
  printf '%s\n' "$2" >>"$1/told.tsv"
}

# The dispatch lease holder <ID>@<box> (<spool root>/dispatch/lease), or nothing.
_spl_unstuck_holder() {
  local h=""
  read -r h _ <"${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease" 2>/dev/null || true
  [[ "$h" == *@* && "$h" != none* ]] && printf '%s' "$h"
  return 0
}

# What step D WOULD send (a dry run): the TELL lines of OUT, or of a run's
# tell.tsv minus the addresses it already told.
_spl_unstuck_tell_list() {  # RUN_DIR [OUT]
  local rows
  if [[ -n "${2:-}" ]]; then rows="$(grep $'^TELL\t' <<<"$2" | cut -f2-)"
  else rows="$(cat "$1/tell.tsv" 2>/dev/null)"
  fi
  awk -F'\t' -v told="$(cat "$1/told.tsv" 2>/dev/null)" 'BEGIN { n = split(told, t, "\n"); for (i = 1; i <= n; i++) done[t[i]] = 1 }
    !done[$2 "@" $3] && !seen[$2 "@" $3]++ { printf "WOULD-TELL %s@%s lane %s: priority %s -> %s%s\n", $2, $3, $4, $5, $6, ($7 == 1 ? " (role seat, stays 1)" : "") }' <<<"$rows"
  printf 'WOULD-TELL the dispatch lease holder %s and the orchestrator (task dispatch-unstuck-%s)\n' "$(_spl_unstuck_holder)" "$(_spl_unstuck_label "${SPL_UNSTUCK_KEY:-$UNSTUCK_ISSUE}")"
}
