#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 193 4.7 O2 (row B7): an owner message that a dispatcher
# @description has answered never stays with neither a queued ask nor a
# @description blocking question. Companion of do_spl_unanswered_sweep: it reads
# @description the sweep's answered owner messages (OWNER_ASK_SWEEP_FILE, one JSON
# @description object per line: msg_id, topic, body, answered, ask_state, issue,
# @description issue_status, issue_labels, place, class, and optional question,
# @description options, panel) and, per message, in this order:
# @description   SKIP   not answered yet (the sweep's own work), its ask is
# @description          already queued or placing, its issue is done or diss,
# @description          or its issue already carries needs-owner
# @description   ASK    an open question (the item's `question`, else the
# @description          first sentence of the body that ends in `?`), or a
# @description          panel the work-process rules want (`panel`, or the
# @description          body names a spec, plan or panel): prints the one
# @description          blocking question as a poll form and the needs-owner
# @description          call for its issue (do_spl_issue_needs_owner)
# @description   ORDER  a clear order with a placement and a class: the
# @description          do_spl_ask_put + do_spl_spawn_enqueue calls, in the
# @description          same sweep
# @description   DRAFT  a clear order with no placement or class yet: the same
# @description          calls, with the missing values left for the dispatcher
# @description DRY_RUN=1 (the default) prints the calls; DRY_RUN=0 runs the ORDER
# @description enqueue and the ASK needs-owner call. It never posts: the poll
# @description text goes to stdout (and OWNER_ASK_SWEEP_OUT/<msg8>.poll.md) for
# @description the dispatcher's reply. One TOTAL line at the end.
# @param OWNER_ASK_SWEEP_FILE (required) - the sweep's owner messages, one JSON object per line (the fields above)
# @param DRY_RUN (optional) - 1 (default) prints the calls; 0 runs them
# @param OWNER_ASK_SWEEP_OUT (optional) - a dir: each poll form is also written to <msg8>.poll.md there
# @param ASK_BY (optional) - the acting agent for do_spl_ask_put, <ID>@<box>; default AGENT_ID, else orchestrator
# @param OWNER_ASK_ENQUEUE_CMD (optional, tests) - <cmd> <msg_id> <topic> <class> <vendor:slug>: the ORDER calls
# @param OWNER_ASK_NEEDS_OWNER_CMD (optional, tests) - <cmd> <issue key> <owner step>: the ASK call
# @example OWNER_ASK_SWEEP_FILE=/var/spool-hub/dispatch/owner-asks.jsonl ./run -a do_spl_owner_ask_sweep_enqueue
# @example OWNER_ASK_SWEEP_FILE=/var/spool-hub/dispatch/owner-asks.jsonl DRY_RUN=0 ./run -a do_spl_owner_ask_sweep_enqueue
#------------------------------------------------------------------------------

do_spl_owner_ask_sweep_enqueue() {
  local line it verdict n=0 bad=0 rc=0 dry="${DRY_RUN:-1}"
  local -A cnt=([SKIP]=0 [ASK]=0 [ORDER]=0 [DRAFT]=0)
  [[ "$dry" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  [[ -r "${OWNER_ASK_SWEEP_FILE:-}" ]] || { do_log "FATAL OWNER_ASK_SWEEP_FILE is not a readable file: '${OWNER_ASK_SWEEP_FILE:-}'"; return 1; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -n "${line//[[:space:]]/}" ]] || continue
    n=$((n + 1))
    it="$(jq -ce 'select(type == "object" and ((.msg_id // "") | test("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")))' <<<"$line" 2>/dev/null)" ||
      { do_log "WARN $OWNER_ASK_SWEEP_FILE item $n: not a JSON object with a msg_id uuid, skipped" >&2; bad=$((bad + 1)); continue; }
    verdict="$(spl_owner_ask_verdict "$it")"
    cnt[${verdict%%$'\t'*}]=$(( ${cnt[${verdict%%$'\t'*}]} + 1 ))
    spl_owner_ask_act "$it" "$verdict" "$dry" || rc=1
  done <"$OWNER_ASK_SWEEP_FILE"
  printf 'TOTAL\titems=%d\tskip=%d\task=%d\torder=%d\tdraft=%d\tbad=%d\tdry_run=%s\n' \
    "$n" "${cnt[SKIP]}" "${cnt[ASK]}" "${cnt[ORDER]}" "${cnt[DRAFT]}" "$bad" "$dry"
  (( bad == 0 )) || rc=1
  return "$rc"
}

# "<SKIP|ASK|ORDER|DRAFT>\t<why or question>" for one item.
spl_owner_ask_verdict() {  # ITEM
  jq -r '
    def has_label($l): ((.issue_labels // []) | index($l)) != null;
    (.body // "") as $b
    | ((.question // "") | if . != "" then . else
        ([$b | scan("[^.!?\n]*\\?")] | map(gsub("^\\s+|\\s+$"; "")) | map(select(length > 1)) | first // "")
      end) as $q
    | (if .panel == null then ($b | test("\\b(spec|plan|panel)s?\\b"; "i")) else (.panel == true) end) as $panel
    | if (.answered // false) != true then "SKIP\tnot answered yet: do_spl_unanswered_sweep lists it"
      elif ((.ask_state // "") | test("^(queued|paused|acked|placing)$")) then "SKIP\tits ask is already \(.ask_state) in the spawn queue"
      elif ((.issue_status // "") | test("^(done|diss|archived)$")) then "SKIP\tits issue \(.issue) is \(.issue_status)"
      elif has_label("needs-owner") then "SKIP\tits issue \(.issue) already carries needs-owner"
      elif $q != "" then "ASK\t\($q)"
      elif $panel then "ASK\tThis needs a panel first (spec or plan): open one?"
      elif ((.place // "") != "" and (.class // "") != "") then "ORDER\tclear order"
      else "DRAFT\tclear order, no placement or class yet" end' <<<"$1"
}

# Prints the verdict's line and its calls; DRY_RUN=0 runs them.
spl_owner_ask_act() {  # ITEM VERDICT DRY
  local v="${2%%$'\t'*}" why="${2#*$'\t'}" id topic issue place class
  id="$(jq -r '.msg_id' <<<"$1")"; topic="$(jq -r '.topic // ""' <<<"$1")"; issue="$(jq -r '.issue // ""' <<<"$1")"
  place="$(jq -r '.place // ""' <<<"$1")"; class="$(jq -r '.class // ""' <<<"$1")"
  printf '%s\t%s\t%s\n' "$v" "${id:0:8}" "$why"
  case "$v" in
    SKIP) return 0 ;;
    ASK) spl_owner_ask_poll "$1" "$why" "$id"; spl_owner_ask_needs_owner "$issue" "$topic" "$3" ;;
    ORDER|DRAFT)
      printf '  ASK_ID=%s ASK_KIND=task ASK_FROM=%s ASK_TOPIC=%s ASK_DISCUSSION=%s ./run -a do_spl_ask_put\n' "$id" "$(spl_owner_ask_by)" "${topic:-<topic>}" "${topic:-<topic>}"
      printf '  ASK_ID=%s SPAWN_CLASS=%s SPAWN_PLACE=%s ./run -a do_spl_spawn_enqueue\n' "${id:0:8}" "${class:-<class>}" "${place:-<vendor:slug>}"
      [[ "$v" == ORDER && "$3" == 0 ]] || return 0
      "${OWNER_ASK_ENQUEUE_CMD:-spl_owner_ask_enqueue}" "$id" "$topic" "$class" "$place" >&2 ||
        { printf 'FAILED\t%s\tthe enqueue refused it (its FATAL above)\n' "${id:0:8}"; return 1; } ;;
  esac
}

spl_owner_ask_by() { printf '%s' "${ASK_BY:-${AGENT_ID:-orchestrator}}"; }

# The one blocking question as a poll form (csi-spl-doc/doc/help/how-to-post.md
# section 7): the item's options, else (Y) Yes / (N) No; a panel ask is a Go.
spl_owner_ask_poll() {  # ITEM QUESTION MSG_ID
  local form
  form="$(jq -r --arg q "$2" '
    ((.options // []) | map(select(type == "string" and length > 0))) as $o
    | [$q, "", "```poll", $q]
      + (if ($o | length) > 0 then [$o | to_entries[] | "(\(.key + 1)) \(.value)"]
         elif ($q | startswith("This needs a panel first")) then ["(GO) Go"]
         else ["(Y) Yes", "(N) No"] end)
      + ["```"] | .[]' <<<"$1")"
  printf '%s\n' "$form" | sed 's/^/  | /'
  [[ -z "${OWNER_ASK_SWEEP_OUT:-}" ]] || { mkdir -p "$OWNER_ASK_SWEEP_OUT" && printf '%s\n' "$form" >"$OWNER_ASK_SWEEP_OUT/${3:0:8}.poll.md"; }
}

# The needs-owner call of the ASK's issue: printed, run on DRY_RUN=0.
spl_owner_ask_needs_owner() {  # ISSUE TOPIC DRY
  local step="answer the poll in /t/${2:-<topic>}"
  if [[ -z "$1" ]]; then
    printf '  no issue yet: file it (LANE_ISSUE_OP=discussion ./run -a do_spl_lane_issue), then mark it needs-owner\n'
    return 0
  fi
  printf "  ISSUE_REF=%s OWNER_STEP='%s' DRY_RUN=0 ./run -a do_spl_issue_needs_owner\n" "$1" "$step"
  [[ "$3" == 0 ]] || return 0
  "${OWNER_ASK_NEEDS_OWNER_CMD:-spl_owner_ask_needs_owner_run}" "$1" "$step" >&2 ||
    { printf 'FAILED\t%s\tneeds-owner was not set (its FATAL above)\n' "$1"; return 1; }
}

spl_owner_ask_needs_owner_run() {  # ISSUE STEP
  (cd "$PROJ_PATH" && ISSUE_REF="$1" OWNER_STEP="$2" DRY_RUN=0 ./run -a do_spl_issue_needs_owner)
}

# DRY_RUN=0 ORDER: the ask on the journal and the hub, then into the queue.
spl_owner_ask_enqueue() {  # MSG_ID TOPIC CLASS PLACE
  (cd "$PROJ_PATH" &&
    ASK_ID="$1" ASK_KIND=task ASK_FROM="$(spl_owner_ask_by)" ASK_TOPIC="$2" ASK_DISCUSSION="$2" ./run -a do_spl_ask_put &&
    ASK_ID="$1" SPAWN_CLASS="$3" SPAWN_PLACE="$4" ./run -a do_spl_spawn_enqueue)
}
