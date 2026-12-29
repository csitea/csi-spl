#!/bin/bash
#------------------------------------------------------------------------------
# @description Close an ask when its answer is sent (SPL-9996, spec 157 row B9):
# @description an open or acked ask is closed done, with the id of the message,
# @description when the asked seat sent the asker a kind result on the ask's task
# @description after the ask. The asked seat is who acked it, else the orch
# @description holder. Each box closes only the asks of its own seats (the
# @description result is in that seat's outbox). Left open: a note; a result
# @description that says "in progress" or "taken", or asks something back;
# @description another agent's result; a spawn queue row (its placement closes
# @description it); one of several asks on a task, unless the result names its
# @description id. No hub book = nothing is closed. A dry run unless DRY_RUN=0.
# @param DRY_RUN (optional) - 1 (default) names what would be closed; 0 closes it, only while the cnf switch is on
# @param ASKS_AUTO_CLOSE_CNF (optional, tests) - the cnf file with env.box.asks_auto_close.enabled, default all.env.yaml
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD ASKS_HOLDER (optional) - as do_spl_asks_open and do_spl_asks_tick
# @example ./run -a do_spl_asks_auto_close
# @example DRY_RUN=0 ./run -a do_spl_asks_auto_close
#------------------------------------------------------------------------------
do_spl_asks_auto_close() {
  local dry=1 drc=0 on oa cnf="${ASKS_AUTO_CLOSE_CNF:-}" lock rc=0
  spl_dry_run || drc=$?
  (( drc < 2 )) || return 1
  (( drc == 0 )) || dry=0
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  on="$(yq -r '.env.box.asks_auto_close.enabled' "${cnf:-$(dirname "$PROJ_PATH")/$oa-cnf/$oa/all.env.yaml}" 2>/dev/null)"
  [[ "$on" == true || "$on" == false ]] || { do_log "FATAL cnf env.box.asks_auto_close.enabled must be true or false, got '$on'"; return 1; }
  [[ "$dry$on" != 0false ]] || { do_log "INFO asks-auto-close: off in the cnf: nothing done"; return 0; }
  spl_asks_init || return 1
  lock="$(spool_asks_dir)/.auto-close.lock" || { do_log "FATAL no journal dir under $SPOOL_ROOT"; return 1; }
  { flock -n 6 || { do_log "INFO asks-auto-close: another run holds the lock: skipped"; return 0; }
    spl_asks_auto_close_run "$dry" || rc=1; } 6>>"$lock"
  return "$rc"
}

spl_asks_auto_close_run() {  # DRY
  local cand sent id seat msg why n=0 rc=0
  spl_asks_load || return 1
  [[ "$ASKS_HUB_STATE" == ok ]] || { do_log "WARN asks-auto-close: no hub book ($ASKS_HUB_STATE): nothing closed"; return 1; }
  # all = the open asks that are no queue row; mine = the asked seat is on this box
  cand="$(jq -c --arg h "$(spl_asks_holder)" --arg b "@$ASKS_BOX" '
    [.[] | select((.state == "open" or .state == "acked") and (.topic // "") != "" and (.placement // "") == ""
        and (.enqueued_at // "") == "" and ((.summary // "") | test("^(QUEUE|LAND)\\b") | not))
      | {id: .ask_id, topic, from, at: .created_at[0:19], seat: (if .state == "acked" then .acked_by else $h end)}
      | . + {mine: (.seat | endswith($b))}]' <<<"$ASKS_ROWS")" || return 1
  sent="$(spl_asks_auto_close_sent "$cand")" || rc=1
  while IFS=$'\t' read -r id seat msg why; do
    [[ -n "$id" ]] || continue
    if [[ -n "$why" ]]; then do_log "INFO ask ${id:0:8} left open: result ${msg:0:8} of $seat $why"; continue; fi
    # read again: queued or closed since = not ours to close
    [[ "$(spl_asks_still_open "[{\"ask_id\":\"$id\"}]")" != '[]' ]] || continue
    if [[ "$1" == 1 ]]; then do_log "DRY ask ${id:0:8} would be closed: answered by result $msg of $seat"
    else ASK_ID="$id" ASK_STATE="done" ASK_BY="$seat" ASK_REASON="answered by result $msg" do_spl_ask_close || { rc=1; continue; }; fi
    n=$((n + 1))
  done < <(spl_asks_auto_close_match "$cand" <<<"$sent")
  do_log "INFO asks-auto-close: $(jq '[.[] | select(.mine)] | length' <<<"$cand") ask(s) of seats on $ASKS_BOX, $(grep -c . <<<"$sent") result(s) on their tasks, $n $([[ "$1" == 1 ]] && echo "would be closed (dry run)" || echo closed)"
  return "$rc"
}

# The kind result messages on the candidates' tasks in the asked seats'
# outboxes, one JSON line each; 1 = an outbox or a file could not be read.
spl_asks_auto_close_sent() {  # CAND
  local seat since box f rc=0
  while IFS=$'\t' read -r seat since; do
    box="$SPOOL_ROOT/${seat%@*}/outbox"
    [[ -r "$box" ]] || { do_log "WARN asks-auto-close: cannot read $box: the asks of $seat stay open" >&2; rc=1; continue; }
    while IFS= read -r -d '' f; do
      jq -c 'select(.kind == "result")' "$f" 2>/dev/null || { do_log "WARN asks-auto-close: cannot read $f" >&2; rc=1; }
    done < <(find "$box" -name '*.json' -newermt "${since}Z" -print0 |
      xargs -0r grep -lZF -f <(jq -r --arg s "$seat" '.[] | select(.mine and .seat == $s) | .topic' <<<"$1") --)
  done < <(jq -r '[.[] | select(.mine)] | group_by(.seat)[] | [.[0].seat, (map(.at) | min)] | @tsv' <<<"$1")
  return "$rc"
}

# stdin: the results. One line per ask of this box with a result of its seat:
# id, seat, message, and why it does not close the ask ("" = it does).
spl_asks_auto_close_match() {  # CAND
  jq -rs --argjson c "$1" '
    def bare: split("@")[0];
    def same($seat): . == $seat or . == ($seat | bare);
    # a relayed message names its real sender in line 1
    map(((.body | capture("^from_agent: *(?<a>[^\\s]+)\\n(?<b>[\\s\\S]*)$")) // {a: .from, b: .body}) as $m | . + {who: $m.a, text: $m.b}
      | . + {head: (.text | [splits("\n") | select(test("\\S"))][0] // "" | gsub("[*_`#>]"; "")
          | sub("^\\s*[a-z]-[0-9]{3}(@[a-z0-9-]+)?[^:]{0,60}:\\s*"; "") | sub("^[\\s-]+"; ""))}) as $res
    | $c[] | select(.mine) | . as $a
    | [$res[] | select(.task_id == $a.topic and .ts[0:19] >= $a.at and (.who | same($a.seat)) and (.to | same($a.from)))
        | . as $r | {msg: .msg_id, why: (
            if .head | test("^(in progress|interim|taken|taking|on it|noted|ack(ed)?|queued|started|working on|spawn-reply)\\b"; "i") then "is no answer yet"
            elif .text | test("```poll|\\?[*_)\"`]*(\\s|$)") then "asks something back"
            elif ([$c[] | select(.topic == $a.topic and .at <= $r.ts[0:19])] | length) > 1 and (.text | contains($a.id[0:8]) | not)
            then "names none of the asks on this task" else "" end)}]
    | select(length > 0) | (map(select(.why == ""))[0] // .[-1]) as $m
    | [$a.id, $a.seat, $m.msg, $m.why] | @tsv'
}
