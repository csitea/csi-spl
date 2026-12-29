#!/bin/bash
#------------------------------------------------------------------------------
# @description The orchestrator's one-command view of its work (CLE-77929;
# @description SPEC-spool-fleet-roles.md 4.3). Its inbox held 954 messages and
# @description 0 archived on 2026-10-02: nothing ever marked a message handled,
# @description so it read by poke lines and two escalations sank under the
# @description notes that followed them. This prints, in this order:
# @description   1. OPEN ASKS - do_spl_asks_open: every ask still waiting on the
# @description      orchestrator, oldest first, from the hub and the journal
# @description   2. UNTRACKED - blocker / task messages in the inbox that are
# @description      not in the ask book (sent before it existed, or with
# @description      --no-ask), newest first
# @description   3. FYI - notes, results, rejects and msgs collapsed to ONE row
# @description      per sender: count, newest time, newest first line
# @description ORCH_INBOX_ARCHIVE=1 makes the state real: it moves to
# @description <inbox>/../archive/ every FYI message older than
# @description ORCH_INBOX_KEEP_MIN minutes and every blocker / task whose ask is
# @description closed. Without it, it only says how many it would move.
# @description Of the scheduled prompts of one box cron (tasks headed "Scheduled
# @description prompt (box cron <name>") only the newest stays. An open ask's
# @description message, a human's message and a message that arrives during the
# @description run stay. Moved, never deleted; a move that fails is a FATAL, rc 1.
# @description ORCH_INBOX_CRON=1 is the hourly box cron row orch-inbox-archive
# @description (SPL-9997): only when cnf env.box.orch_inbox_archive.enabled is true
# @description and a fresh lease.orch names an orchestrator on this box, whose
# @description inbox it cleans; else one line says why it did nothing.
# @param ORCH_ID (optional) - whose inbox; default this machine's orchestrator (LEASE_ORCH, else SPOOL_ORCHESTRATOR_ID)
# @param ORCH_INBOX_ARCHIVE (optional) - 1 moves the handled messages to archive/
# @param ORCH_INBOX_KEEP_MIN (optional) - FYI messages younger than this stay, default 60
# @param ORCH_INBOX_CRON (optional) - 1: the cron's rules above; default 0
# @param ORCH_INBOX_CNF (optional, tests) - default <checkout>/<org>-<app>-cnf/<org>-<app>/all.env.yaml
# @param ORCH_INBOX_NOW (optional, tests) - the clock, epoch seconds
# @param ORCH_INBOX_UNTRACKED (optional) - how many untracked asks to list, default 20
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_orch_inbox
# @example ORCH_INBOX_ARCHIVE=1 ./run -a do_spl_orch_inbox
#------------------------------------------------------------------------------

do_spl_orch_inbox() {
  local ORCH_ID="${ORCH_ID:-}" gate=0
  if [[ "${ORCH_INBOX_CRON:-0}" == 1 ]]; then
    spl_orch_inbox_cron_gate || gate=$?
    (( gate == 0 )) || return $(( gate - 1 ))
  fi
  spl_asks_init || return 1
  local id="${ORCH_ID:-${LEASE_ORCH:-${SPOOL_ORCHESTRATOR_ID:-}}}" dir msgs rows total
  declare -F spl_is_agent_id >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  spl_is_participant_id "$id" || { do_log "FATAL ORCH_ID must be an agent id, got '$id'"; return 1; }
  dir="$(spl_orch_inbox_dir "$id")" || { do_log "FATAL no inbox for $id under $SPOOL_ROOT"; return 1; }
  spl_asks_sync_pending
  spl_asks_load || return 1
  rows="$ASKS_ROWS"
  total="$(find "$dir" -maxdepth 1 -name '*.json' | wc -l)"
  msgs="$(spl_orch_inbox_msgs "$dir")"
  (( $(jq length <<<"$msgs") >= total )) || do_log "WARN orch-inbox: only $(jq length <<<"$msgs") of $total messages could be read, the rest stay; first broken file: $(spl_orch_inbox_broken "$dir" "$msgs")"

  echo "== 1. OPEN ASKS (do_spl_asks_open) =="
  spl_asks_table "$(jq -c '[.[] | select(.state == "open" or .state == "acked")]' <<<"$rows")"
  echo
  echo "== 2. UNTRACKED blocker/task in $dir (not in the ask book), newest first =="
  # the ask book goes in as a file, never as an argument: past 128 KiB in one
  # argument exec fails with "Argument list too long" (2026-10-03)
  jq -r --slurpfile asks <(printf '%s' "$rows") --argjson n "${ORCH_INBOX_UNTRACKED:-20}" '
    (($asks[0] // []) | map({key: .ask_id, value: true}) | from_entries) as $known
    | [.[] | select((.kind == "blocker" or .kind == "task") and (($known[.msg_id] // false) | not))]
    | sort_by(.ts) | reverse | .[0:$n][]
    | [.ts, .kind, .from, (.task_id[0:8]), .msg_id[0:8], .line] | @tsv' <<<"$msgs" | column -t -s $'\t'
  echo
  echo "== 3. FYI (note/result/reject/msg), one row per sender =="
  jq -r '
    [.[] | select(.kind != "blocker" and .kind != "task")] | group_by(.from)
    | map(sort_by(.ts) | {from: .[0].from, n: length, last: .[-1]}) | sort_by(.last.ts) | reverse | .[]
    | [.from, "\(.n)x", .last.ts, .last.kind, .last.line] | @tsv' <<<"$msgs" | column -t -s $'\t'
  echo
  echo "== 4. QUEUED ROWS WHOSE BRIEF IS NOT ON THIS BOX (SPL-8503) =="
  declare -F spl_spawn_brief_missing_lines >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-brief-missing.func.sh"
  spl_spawn_brief_missing_lines "$rows"
  echo
  spl_orch_inbox_archive "$dir" "$msgs" "$rows"
}

# <root>/<ID>/inbox, or the qualified <root>/<ID>@<box>/inbox (specs/058 6).
spl_orch_inbox_dir() {
  local d
  for d in "$SPOOL_ROOT/$1/inbox" "$SPOOL_ROOT/$1@$ASKS_BOX/inbox"; do
    [[ -d "$d" ]] && { printf '%s' "$d"; return 0; }
  done
  return 1
}

# The inbox as a JSON array of {file, msg_id, ts, kind, from, task_id, line}.
spl_orch_inbox_msgs() {
  find "$1" -maxdepth 1 -name '*.json' -print0 2>/dev/null |
    xargs -0 -r jq -c '{file: input_filename, msg_id: (.msg_id // ""), ts: (.ts // ""), kind: (.kind // ""),
      from: (.from // ""), task_id: (.task_id // ""),
      line: ((.body // "") | split("\n") | map(select(test("\\S"))) | (.[0] // "") | gsub("\\*\\*"; "") | .[0:70])}' 2>/dev/null |
    jq -s -c '.'
}

# The first file that is no message, of those the read above missed: a broken
# file hides the ones after it. One with text after its message was read, so
# the file before a gap is looked at too. A file gone since is not broken.
spl_orch_inbox_broken() {  # DIR MSGS
  local f c prev=""
  local -A seen=()
  while IFS= read -r f; do seen["$f"]=1; done < <(jq -r '.[].file' <<<"$2")
  while IFS= read -r -d '' f; do
    if [[ -n "${seen["$f"]:-}" ]]; then prev="$f"; continue; fi
    for c in "$prev" "$f"; do
      [[ -n "$c" && -f "$c" ]] || continue
      jq -es 'length == 1 and (.[0] | type == "object" and (.body // "" | type == "string"))' "$c" >/dev/null 2>&1 ||
        { printf '%s' "${c##*/}"; return 0; }
    done
    prev=""
  done < <(find "$1" -maxdepth 1 -name '*.json' -print0 2>/dev/null)
  printf 'none found'
}

# The cron's two questions: is it on in the cnf, and is this the box of the
# orchestrator the fresh lease mirror names? Sets the caller's ORCH_ID.
# 0 go on; 1 nothing to do (one INFO line); 2 a fault (FATAL).
spl_orch_inbox_cron_gate() {
  local root="${SPOOL_ROOT:-/var/spool-hub}" cnf="${ORCH_INBOX_CNF:-}" oa on h="" at="" box
  oa="$(basename "$PROJ_PATH")"; oa="${oa%-orc}"
  [[ -n "$cnf" ]] || cnf="$(dirname "$PROJ_PATH")/$oa-cnf/$oa/all.env.yaml"
  on="$(yq -r '.env.box.orch_inbox_archive.enabled' "$cnf" 2>/dev/null)" || on=""
  case "$on" in
    true) ;;
    false) do_log "INFO orch-inbox: off in the cnf (env.box.orch_inbox_archive.enabled), nothing archived"; return 1 ;;
    *) do_log "FATAL orch-inbox: env.box.orch_inbox_archive.enabled in $cnf must be true or false, read '$on'"; return 2 ;;
  esac
  read -r h at _ 2>/dev/null <"$root/dispatch/lease.orch" || true
  box="$(spl_desk_box_default)"
  if ! [[ "$h" =~ ^[a-z]-[0-9]{3}@[a-z0-9][a-z0-9-]*$ && "$at" =~ ^[0-9]+$ ]]; then
    do_log "INFO orch-inbox: lease.orch names no orchestrator ('${h:0:60}'), nothing archived"; return 1
  elif (( ${ORCH_INBOX_NOW:-$(date +%s)} - at > 180 )); then
    do_log "INFO orch-inbox: lease.orch ($h) is older than 180s, nothing archived"; return 1
  elif [[ "${h##*@}" != "$box" ]]; then
    do_log "INFO orch-inbox: the orchestrator is $h, not on $box: nothing archived here"; return 1
  fi
  ORCH_ID="${h%@*}"
}

# <why><TAB><file> per handled message: `ask` its ask is closed, `fyi` a note,
# result, reject or msg (never a question) older than ORCH_INBOX_KEEP_MIN, `prompt` a scheduled prompt with a newer one of the
# same cron and task. A human's message is only ever `ask`.
spl_orch_inbox_handled() {  # MSGS ASK-ROWS
  TZ=UTC jq -r --slurpfile asks <(printf '%s' "$2") --argjson keep "$(( ${ORCH_INBOX_KEEP_MIN:-60} * 60 ))" --argjson now "${ORCH_INBOX_NOW:-$(date -u +%s)}" '
    (($asks[0] // []) | map({key: .ask_id, value: .state}) | from_entries) as $st
    | def at: (.ts | sub("\\.[0-9]+"; "") | fromdateiso8601?) // null; # TZ=UTC jq
      def human: .from | test("^(HUM|GST)-");
      def cron: (.line | capture("^Scheduled prompt \\(box cron (?<n>[a-z0-9-]+)") | .n) // null;
    ([.[] | select(.kind == "task" and (human | not) and cron != null and at != null
        and (($st[.msg_id] // "") | IN("open", "acked") | not))]
      | group_by([.task_id, cron]) | map(sort_by([at, .ts]) | .[:-1][] | {key: .file, value: true}) | from_entries) as $old
    | .[] | (if ($st[.msg_id] // "") | IN("done", "declined", "dead") then "ask"
        elif (.kind | IN("note", "result", "reject", "msg")) and (human | not) and $now - (at // $now) >= $keep then "fyi"
        elif $old[.file] then "prompt" else empty end) + "\t" + .file' <<<"$1"
}

# Moves the handled messages with ORCH_INBOX_ARCHIVE=1, else counts them. 1
# when they could not be judged or one could not be moved. A file gone since
# the read was archived by another run (an ack): no failure, not counted. A file
# of the same name in archive/ is never written over: the message stays, a WARN
# names it and the run fails like any failed move, as only a person can say
# which of the two to keep. Some versions of mv -n answer 0 without a move, so
# the inbox file, not the exit code, says whether it moved.
spl_orch_inbox_archive() {
  local dir="$1" files why f err rc moved=0 bad=0 failed=0
  local -A n=([ask]=0 [fyi]=0 [prompt]=0)
  files="$(spl_orch_inbox_handled "$2" "$3")" || { do_log "FATAL orch-inbox: the messages of $dir could not be judged, nothing archived"; return 1; }
  if [[ "${ORCH_INBOX_ARCHIVE:-0}" != 1 ]]; then
    do_log "INFO $(grep -c . <<<"$files") handled message(s) can move to archive/ (FYI older than ${ORCH_INBOX_KEEP_MIN:-60} min, closed asks, older scheduled prompts): ORCH_INBOX_ARCHIVE=1 moves them"
    return 0
  fi
  mkdir -p "${dir%/inbox}/archive" || { do_log "FATAL orch-inbox: no ${dir%/inbox}/archive, nothing archived"; return 1; }
  while IFS=$'\t' read -r why f; do
    [[ -n "$f" && -f "$f" ]] || continue
    rc=0; err="$(mv -n "$f" "${dir%/inbox}/archive/" 2>&1)" || rc=$?
    if [[ ! -f "$f" ]]; then (( rc != 0 )) || { moved=$((moved + 1)); n[$why]=$((n[$why] + 1)); }
    elif [[ -e "${dir%/inbox}/archive/${f##*/}" ]]; then bad=$((bad + 1)); do_log "WARN orch-inbox: ${f##*/} is already in archive/, not written over, it stays in the inbox"
    else bad=$((bad + 1)); (( failed++ )) || do_log "WARN orch-inbox: ${f##*/} did not move: ${err:0:300}"; fi
  done <<<"$files"
  do_log "OK archived $moved handled message(s): ${n[fyi]} FYI, ${n[ask]} closed ask(s), ${n[prompt]} older scheduled prompt(s); $(find "$dir" -maxdepth 1 -name '*.json' | wc -l) left in the inbox"
  (( bad == 0 )) || { do_log "FATAL orch-inbox: $bad handled message(s) could not be moved, they stay in the inbox"; return 1; }
}
