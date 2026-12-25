#!/usr/bin/env bash
# kill-your-self-report.sh — read-only discovery for /exit-clean and
# /kill-your-self (ported from the frozen box engine, specs/048 SPL-1160):
# which agent this is, what is still unread in its spool inbox, what git
# holds unpushed, and the candidate spec tasks.md files to tick. Edits nothing;
# the agent owns the checkboxes, the commit and the /exit.
#
# Usage: kill-your-self-report.sh [WORKDIR]      (default: $PWD)
#        kill-your-self-report.sh --result --outcome "<one line>" [--sha <sha>]...
#          [--numbers "<text>"] [--detail <file>|-] [--detail-path <doc>] [WORKDIR]
#        kill-your-self-report.sh --reporter [--no-gate] [WORKDIR]
#        kill-your-self-report.sh --gate [WORKDIR]
#
# --result prints ONLY the final report body, at most RESULT_MAX (800) chars:
# the one-line outcome, the numbers, the sha(s) and the path to the full
# detail. With no --sha it names the commits THIS SESSION made (SPL-8959:
# origin/<trunk>..HEAD, committed at or after the pane process started, see
# ksr_session_start), oldest first, else "none": c-002 named a 12-02 unlanded
# commit its worktree sat on in every retire report; and a role seat on
# someone else's trunk commit named
# that commit as its own (c-002's d751a5070, SPL-5928). A lane whose commit
# already landed (HEAD == origin/<trunk>) reads "none" too; it passes --sha. --detail copies a file (or stdin) to
# ${REPORT_DIR:-$SPOOL_ROOT/reports}/<id>.md; --detail-path names a doc
# instead. Text cut to fit the cap is kept whole in that file. The report
# file is never left empty (m-897 sent a 0-byte one, 2026-10-10): a --detail
# that cannot be read is refused, and an empty one, or none, gets the outcome,
# numbers and sha(s) written into it.
#
# --reporter prints the id the exit-clean report goes to, first match wins:
# $REPORT_TO; the brief's own "Spawner:" / "Reporter:" / "Report to:" line
# naming an id (<spool root>/<id>/lifetime/brief.md); the brief's report line
# naming "the (CURRENT) dispatch lease holder", resolved to the live holder by
# LEASE_CMD=show do_spl_dispatch_lease (from=brief-lease; a failed read falls
# through, said on stderr; KSR_LEASE_CMD replaces it in tests); the seed's "your
# spawner: ... --to <id>" (lifetime/prompt.txt); the registry row's requester;
# else "orchestrator". stderr says which source won. It runs --gate first
# (refused: exit 3, nothing on stdout, so the report send has no recipient);
# --no-gate is only for `--rebirth` and `report-only`, which neither close
# nor retire the lane.
#
# --gate: exit 0 only when this lane may exit (m-930 ran /exit-clean after
# c-928's REJECT b26ebbb9, 2026-10-10; a rule in prose did not stop it). It
# reads every message in <spool root>/<id>/{inbox,archive}: the newest one
# whose body starts with ACCEPTED, from the dispatch holder or the spawner (a
# role seat c-001..c-003 or a lease.conf LEASE_* id, any box; the --reporter;
# a HUM- id), must be newer than every review REJECT / SEND-BACK from those
# same senders (kind reject, or a body starting with one of those words).
# A delivery bounce never counts, whoever sent it: BounceRetired
# (internal/spool/retired.go) writes kind=reject from the retired id, body
# "<id> retired at <rfc3339>. Your <kind> (msg <id>) was not delivered and
# does not queue". c-376 was locked out by a-380's bounce f95f26fd after an
# ACCEPTED. Else one line on stderr names the missing ACCEPTED or the newer
# REJECT, and exit 3. With no ACCEPTED, a READY that li_ready_pushed
# accepts counts in its place (SPL-8535, 67117faf); a newer REJECT still
# refuses first.
# After the ACCEPTED or that READY, the lane's issue (li_gate, lib/lane-issue.inc.sh; rule:
# csi-spl-doc/doc/md/lane-issue-and-docs.md): refused while its key is still
# wip with no commit on origin/<trunk> citing it and no end reason
# (lifetime/issue-end), or when those commits change behaviour with no
# csi-spl-doc/ change and no `Docs: none (<why>)` line. A lane with no key
# (placed before the rule) is not checked.
# A paused discussion is a third way out (spec 179 3.3.2 step 4): a message
# whose body starts with PAUSED, from the senders an ACCEPTED counts from (the
# role seats, do_spl_paused_seats_free's sender, among them), when the
# lane's lifetime/issue-end records onhold (or the lane only shares its issue,
# li_review_lane, e.g. `Issue-Role: shared`: do_spl_lane_issue refuses it an
# end, SPL-9008) and its push is not RUNNING; the issue gate (li_gate) still
# runs. do_spl_paused_seats_free sends that note.
# A FREED note (Free up resources / Close lane, SPL-7064) counts the same way.
# The ways out with no ACCEPTED (c-767 cd0d55925; READY is SPL-8535):
#   - the rotation: it retires only role seats, and a role seat's id passes;
#   - a human who typed /exit-clean in the pane: EXIT_CLEAN_BY=human plus a
#     non-empty EXIT_CLEAN_REASON. A refusal never names it, and every use
#     appends a line to <spool root>/exit-override.log for the dispatcher;
#   - a READY that li_ready_pushed accepts (owner 67117faf): newest outbox
#     kind=result body opening READY, to a role seat or the reporter, names
#     a review/ or wip/ branch origin has at a sha the READY names (7+ hex),
#     the worktree clean and HEAD at or behind that sha. stderr:
#     `exit gate: READY <id8> at <ts> on <branch>@<sha12>; no ACCEPTED
#     needed (67117faf)`. A REJECT/SEND-BACK newer than any ACCEPTED still
#     refuses first. Then li_gate runs as today.
# Two more for a review seat (li_review_lane: an R7 / reviewer heading and an
# Author: that is not itself), never for a coding lane (SPL-8241):
#   - its PASS landed: a `review: ... PASS <sha>` in its outbox, newer than
#     any counted REJECT, whose sha is on origin/master (or whose review/
#     branch is gone and the issue landed), with a `Read-only:` or an
#     ACCEPTED IN ADVANCE brief line;
#   - ACCEPTED IN ADVANCE (owner order, SPL-8240): its brief has those
#     words at a line start, after a sentence end (SPL-9102) or in brackets
#     behind an exit instruction (SPL-9267), and its outbox holds its one
#     verdict line,
#     `review: <its id>[@<box>] <vendor> PASS|FAIL <40-hex sha>`, sent to
#     another agent and newer than any counted REJECT.
set -uo pipefail
_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
# shellcheck source=../lib/agent-state.inc.sh
. "$_here/../lib/agent-state.inc.sh"
# shellcheck source=../lib/lane-issue.inc.sh
. "$_here/../lib/lane-issue.inc.sh"
# shellcheck source=../lib/spool-caller.inc.sh
. "$_here/../lib/spool-caller.inc.sh"
SPOOL_ENV_NO_BINS=1 spool_env_resolve

MODE=discovery OUTCOME="" NUMBERS="" DETAIL="" DETAIL_PATH="" SHAS=() GATE=1
while [ $# -gt 0 ]; do
  case "$1" in
    --result) MODE=result ;;
    --reporter) MODE=reporter ;;
    --gate) MODE=gate ;;
    --no-gate) GATE=0 ;;
    --outcome) OUTCOME="${2:-}"; shift ;;
    --numbers) NUMBERS="${2:-}"; shift ;;
    --sha) SHAS+=("${2:-}"); shift ;;
    --detail) DETAIL="${2:-}"; shift ;;
    --detail-path) DETAIL_PATH="${2:-}"; shift ;;
    -*) echo "kill-your-self-report: unknown option $1" >&2; exit 2 ;;
    *) WORKDIR="${WORKDIR:-$1}" ;;
  esac
  shift
done
WORKDIR="${WORKDIR:-$PWD}"

# The id: the session's own env first, then the worktree path, then the window.
ID="${SPOOL_AGENT_ID:-${MCP_BOT_AGENT_ID:-}}" SRC=env
if [ -z "$ID" ] && [[ "$WORKDIR" =~ (^|[^A-Za-z0-9])${SPOOL_AGENT_ID_RX}([^0-9]|$) ]]; then ID="${BASH_REMATCH[2]}" SRC=path; fi
wname=""
if [ -n "${TMUX_PANE:-}" ]; then
  spool_tmux_argv
  wname="$("${SPOOL_TM[@]}" list-panes -a -F '#{pane_id}	#{window_name}' 2>/dev/null | awk -F '\t' -v p="$TMUX_PANE" '$1 == p { print $2; exit }')"
  if [ -z "$ID" ]; then ID="$(an_strip "$wname" | grep -oE "^${SPOOL_AGENT_ID_RX}" || true)"; SRC=window; fi
fi

# A brief's report line naming the holder, as dispatcher briefs word it: "Kind
# result to the CURRENT dispatch lease holder", "To the dispatch lease holder",
# "- Report on `--task x`, kind result, to the CURRENT ...", "reporter: the
# dispatch lease holder." (c-236's final 3209514a and c-625's f6ccf61c
# went to the spawner, 2026-10-20..25, SPL-3418).
KSR_HOLDER_RX='^[-*_ ]*(reporter[*_ ]*:[*_` ]*the (current )?dispatch lease holder|((report|send|kind)[^.]{0,60})?(result )?to the (current )?dispatch lease holder)'

# The live dispatch holder's <id>@<box>, or nothing when the read fails.
ksr_lease_holder() {
  local out
  if [ -n "${KSR_LEASE_CMD:-}" ]; then
    out="$($KSR_LEASE_CMD 2>/dev/null)"
  else
    out="$(cd "$_here/../../../../.." && env SPOOL_ROOT="$SPOOL_ROOT" LEASE_CMD=show RUN_STDOUT_IS_DATA=1 timeout 30 ./run -a do_spl_dispatch_lease 2>/dev/null </dev/null)"
  fi
  out="$(printf '%s\n' "$out" | awk 'NR == 1 { print $1 }')"
  [[ "$out" =~ ^${SPOOL_AGENT_ID_RX}@[A-Za-z0-9._-]+$ ]] && printf '%s\n' "$out"
  return 0
}

# The lane's named reporter (c-894 finding 2): the skill's {{ORCHESTRATOR_ID}}
# rendered as "orchestrator", so m-897's report skipped c-894, the spawner its
# brief named. Sets REP_TO and REP_FROM.
ksr_reporter() {
  local life="$SPOOL_ROOT/${ID:-none}/lifetime" to="" from=""
  if [ -n "${REPORT_TO:-}" ]; then to="$REPORT_TO" from=env; fi
  if [ -z "$to" ] && [ -r "$life/brief.md" ]; then
    to="$(sed -nE "s/^[-*_ ]*(spawner|reporter|report to)[*_ ]*:[*_\` ]*(${SPOOL_AGENT_ID_RX}(@[A-Za-z0-9._-]+)?)([^A-Za-z0-9@._-].*)?\$/\2/Ip" "$life/brief.md" | sed -n 1p)"
    [ -n "$to" ] && from=brief
  fi
  if [ -z "$to" ] && [ -r "$life/brief.md" ] && grep -qiE "$KSR_HOLDER_RX" "$life/brief.md"; then
    to="$(ksr_lease_holder)"
    if [ -n "$to" ]; then from="brief-lease"; else echo "reporter: the brief names the dispatch lease holder, but the lease read failed; trying the next source" >&2; fi
  fi
  if [ -z "$to" ] && [ -r "$life/prompt.txt" ]; then
    to="$(grep -oE "your spawner: spool-send\.sh --to ${SPOOL_AGENT_ID_RX}(@[A-Za-z0-9._-]+)?" "$life/prompt.txt" | sed -n 1p | sed 's/.* --to //')"
    [ -n "$to" ] && from=seed
  fi
  if [ -z "$to" ] && [ -n "$ID" ] && [ -r "$SPOOL_ROOT/registry.tsv" ]; then
    to="$(awk -F '\t' -v id="$ID" '$1 == id && $6 != "" && $6 != "-" { r = $6 } END { print r }' "$SPOOL_ROOT/registry.tsv")"
    [ -n "$to" ] && { [[ "$to" == *@* ]] || to="$(spool_decorate "$to")"; from=registry; }
  fi
  [ -n "$to" ] || { to=orchestrator from=fallback; }
  REP_TO="$to" REP_FROM="$from"
}

# Role-seat ids live in send_role_seat of spool-caller.inc.sh (their one copy).
# A review counts only from the same senders an ACCEPTED counts from.
ksr_reviewer() {  # bare-from rep-bare
  send_role_seat "$1" && return 0
  [ "$1" = "$2" ] && return 0
  [[ "$1" =~ ^HUM-[0-9]+$ ]]
}

# BounceRetired is kind=reject and opens "<id> retired at <rfc3339>. Your
# <kind> (msg <id>) was not delivered and does not queue". The gate reads the
# first 120 characters; the opener and "(msg " are in that window. A review
# does not open that way, so a delivery bounce never counts.
ksr_is_bounce() {  # body
  [[ "$1" =~ ^[A-Za-z][A-Za-z0-9]*-[0-9]+[[:space:]]retired[[:space:]]at[[:space:]][0-9]{4}-[0-9]{2}-[0-9]{2}T ]] &&
    [[ "$1" == *"(msg "* ]]
}

# ksr_shared_owner -> the lane that owns this lane's issue, rc 0, when this
# lane only shares or reviews it: the test do_spl_lane_issue's
# spl_lane_issue_shared refuses an end with (li_review_lane on the placed key,
# e.g. `Issue-Role: shared`). rc 1 for a lane that owns its issue.
ksr_shared_owner() {
  local key
  key="$(li_key_of_agent "$SPOOL_ROOT" "$ID")"
  [ -n "$key" ] && li_review_lane "$SPOOL_ROOT" "$ID" "$key" 2>/dev/null
}

# ksr_paused_why: nothing when a PAUSED may close the lane, else why not:
# its issue-end is not onhold, or its push is RUNNING. A lane that shares its
# issue (ksr_shared_owner) needs no end: do_spl_lane_issue refuses it one, and
# the owner lane keeps the issue (SPL-9008, c-862 closed by hand).
ksr_paused_why() {
  local life="$SPOOL_ROOT/$ID/lifetime" end gd f
  end="$(sed -n 1p "$life/issue-end" 2>/dev/null)"
  [ "${end%%$'\t'*}" = onhold ] || ksr_shared_owner >/dev/null || { echo "its issue is not ended onhold (lifetime/issue-end: ${end:-none}); run LANE_ISSUE_OP=end LANE_ISSUE_STATUS=onhold first"; return 0; }
  gd="$(git -C "$WORKDIR" rev-parse --absolute-git-dir 2>/dev/null)"
  for f in "$life/push-master/status" ${gd:+"$gd/spl-push-master/status"}; do
    if [ -r "$f" ] && [ "$(sed -n 1p "$f")" = RUNNING ]; then echo "its push is RUNNING ($f); poll PUSH_CMD=status until it ends"; return 0; fi
  done
  return 0
}

# ksr_topic_paused_on_hub -> "<by> <at>" (rc 0) when the hub confirms this
# lane's bound topic (Ask-Topic: / Task: / Topic: / Discussion:) is paused
# (SPL-7068 Fix 4 backstop when the PAUSED inbox note did not arrive).
ksr_topic_paused_on_hub() {
  local brief="$SPOOL_ROOT/$ID/lifetime/brief.md" line tok out
  [ -r "$brief" ] || return 1
  line="$(grep -m1 -E '^Ask-Topic:' "$brief" 2>/dev/null)"
  [ -n "$line" ] || line="$(grep -m1 -E '^[*]*(Task|Topic|Discussion)[*]*:' "$brief" 2>/dev/null)"
  tok="$(printf '%s' "$line" | sed -nE 's/^[*]{0,2}(Ask-Topic|Task|Topic|Discussion)[*]{0,2}:[*_`[:space:]]*(dispatch-)?([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8}).*/\3/Ip')"
  [ -n "$tok" ] || return 1
  if [ -n "${KSR_TOPIC_PAUSED_CMD:-}" ]; then
    out="$($KSR_TOPIC_PAUSED_CMD "$tok" 2>/dev/null)" || return 1
  elif [ "${SPOOL_TEST:-}" = 1 ]; then
    return 1
  else
    out="$(SPOOL_ROOT="$SPOOL_ROOT" timeout 15 bash "$_here/spool-topic-paused-check.sh" --query "$tok" 2>/dev/null)" || return 1
  fi
  [ -n "$out" ] && printf '%s\n' "$out"
}

# Format the READY line after li_ready_pushed has already accepted it
# (SPL-8535). Acceptance lives in li_ready_pushed; this only names the
# newest READY's id, ts, branch and origin sha for stderr.
ksr_ready_fields() {
  local f body br rsha
  f="$(find "$SPOOL_ROOT/$ID/outbox" -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null |
    xargs -0 -r jq -r 'select(type == "object" and .kind == "result" and ((.body // "") | test("^([[:space:]]|[*_#>`])*READY"))) | [(.ts // ""), input_filename] | @tsv' 2>/dev/null |
    sort | tail -n 1 | cut -f2)"
  [ -n "$f" ] || return 1
  body="$(jq -r '.body // ""' "$f" 2>/dev/null)"
  br="$(printf '%s\n' "$body" | grep -oE '(review|wip)/[A-Za-z0-9][A-Za-z0-9._/-]*[A-Za-z0-9]' | sed -n 1p)"
  rsha="$(timeout 30 git -c safe.directory='*' -C "$WORKDIR" ls-remote origin "refs/heads/$br" 2>/dev/null | awk 'NR == 1 { print $1 }')"
  printf '%s at %s on %s@%s' "$(jq -r '.msg_id // "" | .[0:8]' "$f" 2>/dev/null)" "$(jq -r '.ts // ""' "$f" 2>/dev/null)" "$br" "${rsha:0:12}"
}

# With no ACCEPTED, a READY that li_ready_pushed accepts stands in
# (SPL-8535, 67117faf). Prints one stderr line. 0 = continue; 3 = refuse.
# The li_ready_pushed line is the red-control delete in
# test-kill-your-self-gate.sh (spaces then the name, no leading if).
ksr_ready_gate() {
  local ok=0
  li_ready_pushed "$SPOOL_ROOT" "$ID" "$WORKDIR" "$(li_key_of_agent "$SPOOL_ROOT" "$ID")" >/dev/null 2>&1 && ok=1
  if [ "$ok" -eq 1 ]; then
    echo "exit gate: READY $(ksr_ready_fields); no ACCEPTED needed (67117faf)" >&2
    return 0
  fi
  echo "exit-clean refused: no ACCEPTED on your task from the dispatch holder or your spawner ($REP_TO) in $SPOOL_ROOT/$ID/{inbox,archive}; send your result and stay idle (nothing retired, closed or reported)" >&2
  return 3
}

# ksr_is_readonly_review: 0 when ID is a read-only review lane (brief names
# Read-only: and li_review_lane matches its placed key).
ksr_is_readonly_review() {
  local life="$SPOOL_ROOT/$ID/lifetime" key
  [ -r "$life/brief.md" ] || return 1
  grep -qiE '^[-*_ >]*(read-only:|accepted in advance([^a-z]|$))' "$life/brief.md" || return 1
  key="$(li_key_of_agent "$SPOOL_ROOT" "$ID")"
  [ -n "$key" ] && li_review_lane "$SPOOL_ROOT" "$ID" "$key" >/dev/null 2>&1
}

# ksr_advance_words FILE -> 0 when the brief FILE grants "ACCEPTED IN ADVANCE":
# the words stand at a line start, or mid-line right after a sentence end
# (". ", "; ", "! " or "? ", SPL-9102). A ":" before them is no sentence end
# ("never write: ...", "Rule: ..."), and a sentence end inside an open quote or
# backtick does not count. An open quote runs on over the next lines, up to a
# blank line, a heading or a new list item.
# Also a grant (SPL-9267): the words in brackets or after a colon right behind
# an exit instruction that opens a clause, "Then /exit-clean at once (ACCEPTED
# IN ADVANCE).", with nothing after them but the bracket end, ": <text>" or
# "once the verdict is sent". A negation or a condition earlier in the same
# sentence (also on the line before) or right behind the words is no grant. A
# backticked `/exit-clean` is masked by then: a backtick and 12 x.
ksr_advance_words() {
  LC_ALL=C awk '
    function exit_grant(out,    s, tail) {
      if (!match(out, /(^|[.;!?,] )[-*_ >]*((and|then|run) )*(\/?exit(-clean)?|`xxxxxxxxxxxx)( at once| now)?( [*_]*\(|: )[*_]*accepted in advance[*_]*/)) return 0
      tail = substr(out, RSTART + RLENGTH)
      if (tail !~ /^([):.]|$| for this seat| once (the|your) (verdict|result) is sent)/ || tail ~ /^: *(no|not|never)([^a-z]|$)/) return 0
      s = carry " " substr(out, 1, RSTART + 1)
      while (match(s, /[.;!?] /)) s = substr(s, RSTART + 2)
      return (" " s " ") !~ /[^a-z](no|not|never|without|if|unless|until|when)[^a-z]|n\047t /
    }
    { line = tolower($0); gsub(/\342\200[\234\235]/, "\"", line) }
    line ~ /^[-*_ >]*accepted in advance([^a-z]|$)/ { ok = 1; exit }
    line ~ /^[ \t>]*(#|[-*+] |[0-9]+[.)] |$)/ { q = ""; carry = "" }
    {
      out = ""; n = length(line)
      for (i = 1; i <= n; i++) {
        c = substr(line, i, 1); prev = substr(line, i - 1, 1); nxt = substr(line, i + 1, 1)
        if (i == 1) prev = " "
        if (q == "") {
          if (c == "\"" || c == "`" || (c == "\047" && prev !~ /[a-z0-9.,;:!?)\047]/ && nxt ~ /[^ ]/)) q = c
          out = out c
        } else {
          if (c == q && (c != "\047" || nxt !~ /[a-z0-9]/)) q = ""
          out = out "x"
        }
      }
      if (out ~ /[.;!?] [-*_ >]*accepted in advance([^a-z]|$)/ || exit_grant(out)) { ok = 1; exit }
      carry = (line ~ /^[ \t>]*#/) ? "" : carry " " out
    }
    END { exit !ok }' "$1"
}

# ksr_advance_verdict_ok REJ_TS -> 0 when ID is a review seat whose brief
# grants "ACCEPTED IN ADVANCE" (owner order, SPL-8240; ksr_advance_words) and
# whose outbox holds its own verdict line `review: <ID>[@<box>] <vendor>
# PASS|FAIL <40-hex sha>` sent to another agent, newer than REJ_TS. Sets
# REV_SHA and REV_VERDICT. A coding lane (no review heading) never passes.
ksr_advance_verdict_ok() {
  local rej_ts="$1" life="$SPOOL_ROOT/$ID/lifetime" key self="${ID%@*}" ts verdict sha
  [ -r "$life/brief.md" ] || return 1
  ksr_advance_words "$life/brief.md" || return 1
  key="$(li_key_of_agent "$SPOOL_ROOT" "$ID")"
  [ -n "$key" ] && li_review_lane "$SPOOL_ROOT" "$ID" "$key" >/dev/null 2>&1 || return 1
  IFS=$'\t' read -r ts verdict sha < <(find "$SPOOL_ROOT/$ID/outbox" -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null |
    xargs -0 -r jq -r 'select(type == "object") | [(.ts // ""), ((.to // "") | sub("@.*$"; "")), ((.body // "") | .[0:200])] | @tsv' 2>/dev/null |
    awk -F'\t' -v me="$self" '$2 != "" && $2 != me {
      n = split($3, w, /[[:space:]]+/)
      if (n < 5 || w[1] != "review:") next
      id = w[2]; sub(/@.*$/, "", id)
      if (id != me || (w[4] != "PASS" && w[4] != "FAIL") || w[5] !~ /^[0-9a-f]+$/ || length(w[5]) != 40) next
      if ($1 > best) { best = $1; v = w[4]; s = w[5] }
    } END { if (best != "") print best "\t" v "\t" s }')
  [ -n "${ts:-}" ] || return 1
  if [ -n "$rej_ts" ] && ! [[ "$ts" > "$rej_ts" ]]; then return 1; fi
  REV_SHA="$sha" REV_VERDICT="$verdict"
}

# ksr_review_landed_ok REJ_TS -> 0 when a read-only review lane sent a PASS
# verdict (newer than REJ_TS) whose reviewed sha is already on origin/master, or
# whose review/ branch is gone on origin and Issue: has landed / is done.
ksr_review_landed_ok() {
  local rej_ts="$1" life="$SPOOL_ROOT/$ID/lifetime" key pass_ts="" sha="" br=""
  ksr_is_readonly_review || return 1
  git -C "$WORKDIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  if git -C "$WORKDIR" rev-parse --verify -q origin/master >/dev/null; then
    [ "$(git -C "$WORKDIR" rev-list --count origin/master..HEAD 2>/dev/null)" = 0 ] || return 1
  fi
  IFS=$'\t' read -r pass_ts sha < <(find "$SPOOL_ROOT/$ID/outbox" -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null |
    xargs -0 -r jq -r 'select(type == "object") | [(.ts // ""), (.body // "")] | @tsv' 2>/dev/null |
    awk -F'\t' '$2 ~ /^review:[[:space:]].*[[:space:]]PASS[[:space:]]+[0-9a-f]+([[:space:]]|$)/ {
      s = $2; sub(/^.* PASS[[:space:]]+/, "", s); sub(/[^0-9a-f].*$/, "", s);
      if (length(s) == 40 && $1 > best_ts) { best_ts = $1; best_sha = s }
    } END { if (best_ts != "") print best_ts "\t" best_sha }')
  [ -n "$pass_ts" ] && [ -n "$sha" ] || return 1
  if [ -n "$rej_ts" ] && ! [[ "$pass_ts" > "$rej_ts" ]]; then return 1; fi
  if ! git -C "$WORKDIR" merge-base --is-ancestor "$sha" origin/master 2>/dev/null; then
    if [ "${SPOOL_TEST:-}" != 1 ] && git -C "$WORKDIR" remote get-url origin >/dev/null 2>&1; then
      GIT_TERMINAL_PROMPT=0 timeout 30 git -C "$WORKDIR" fetch --quiet origin master >/dev/null 2>&1 || true
    fi
  fi
  if git -C "$WORKDIR" merge-base --is-ancestor "$sha" origin/master 2>/dev/null; then
    REV_SHA="$sha"; return 0
  fi
  br="$(sed -nE 's/^[-*_ >]*Branch[*_ ]*:[*_` ]*([^[:space:]]+).*/\1/Ip' "$life/brief.md" 2>/dev/null | sed -n 1p)"
  key="$(li_key_of_agent "$SPOOL_ROOT" "$ID")"
  if [[ "$br" == review/* ]] && git -C "$WORKDIR" remote get-url origin >/dev/null 2>&1; then
    local lrc=0
    GIT_TERMINAL_PROMPT=0 timeout 20 git -C "$WORKDIR" ls-remote --exit-code origin "refs/heads/$br" >/dev/null 2>&1 || lrc=$?
    if [ "$lrc" -eq 2 ] && [ -n "$key" ]; then
      if [ -n "$(git -C "$WORKDIR" log -n 1 --grep="$key" origin/master --oneline 2>/dev/null)" ] ||
        [ "$(li_hub_status "$key" 2>/dev/null)" = "done" ]; then
        REV_SHA="$sha"; return 0
      fi
    fi
  fi
  return 1
}

# The exit gate (see the header). 0 = may exit; 3 = refused, one line on stderr.
ksr_gate() {
  local reason ts from kind task body id up bare rep_bare why REV_SHA="" REV_VERDICT=""
  local acc_ts="" acc_id="" acc_task="" rej_ts="" rej_id="" rej_from="" pau_ts="" pau_id="" pau_from=""
  if [ -z "$ID" ]; then
    echo "exit-clean refused: no agent id (SPOOL_AGENT_ID, worktree path or window); nothing retired, closed or reported" >&2
    return 3
  fi
  if send_role_seat "${ID%@*}"; then
    echo "exit gate: $ID is a role seat (the rotation retires it); no ACCEPTED needed" >&2
    return 0
  fi
  if [ "${EXIT_CLEAN_BY:-}" = human ]; then
    reason="$(printf '%s' "${EXIT_CLEAN_REASON:-}" | tr '\t\n\r' ' ' | sed 's/^ *//; s/ *$//' | cut -c1-200)"
    if [ -n "$reason" ]; then
      printf '%s\t%s\thuman\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$ID" "$reason" >>"$SPOOL_ROOT/exit-override.log" 2>/dev/null || true
      echo "exit gate: $ID exits on a human's /exit-clean ($reason); logged in $SPOOL_ROOT/exit-override.log" >&2
      return 0
    fi
  fi
  ksr_reporter
  rep_bare="${REP_TO%@*}"
  while IFS=$'\t' read -r ts from kind task body id; do
    [ -n "$ts" ] || continue
    body="$(printf '%s' "$body" | sed -E 's/^([[:space:]]|\\[nt]|[*_#>`])+//')"
    up="${body^^}" bare="${from%@*}"
    if [ "$kind" = reject ] && ksr_is_bounce "$body"; then
      continue
    fi
    if [ "$kind" = reject ] || [[ "$up" =~ ^(REJECT|SEND[-\ ]?BACK) ]]; then
      if ksr_reviewer "$bare" "$rep_bare"; then
        if [[ "$ts" > "$rej_ts" ]]; then rej_ts="$ts" rej_id="${id:0:8}" rej_from="$from"; fi
      fi
    elif [[ "$body" == ACCEPTED* ]] && ksr_reviewer "$bare" "$rep_bare"; then
      if [[ "$ts" > "$acc_ts" ]]; then acc_ts="$ts" acc_id="${id:0:8}" acc_task="$task"; fi
    elif [[ "$body" == PAUSED* || "$body" == FREED* ]] && ksr_reviewer "$bare" "$rep_bare"; then
      if [[ "$ts" > "$pau_ts" ]]; then pau_ts="$ts" pau_id="${id:0:8}" pau_from="$from"; fi
    fi
  done < <(find "$SPOOL_ROOT/$ID/inbox" "$SPOOL_ROOT/$ID/archive" -maxdepth 1 -type f -name '*.json' -print0 2>/dev/null |
    xargs -0 -r jq -r 'select(type == "object") | [(.ts // ""), (.from // ""), (.kind // ""), (.task_id // ""), ((.body // "") | .[0:120]), (.msg_id // "")] | @tsv' 2>/dev/null)
  # a PAUSED that may not close the lane yet: refused, unless an ACCEPTED does
  if [ -n "$pau_ts" ] && why="$(ksr_paused_why)" && [ -n "$why" ]; then
    [ -n "$acc_ts" ] || { echo "exit-clean refused: PAUSED $pau_id from $pau_from, but $why (nothing retired, closed or reported)" >&2; return 3; }
    pau_ts=""
  fi
  # SPL-7068 Fix 4: if no PAUSED inbox note arrived, allow self-close when
  # issue-end is onhold, no push is RUNNING, and the hub confirms topic paused.
  if [ -z "$pau_ts" ] && [ -z "$acc_ts" ] && [ -z "$(ksr_paused_why)" ]; then
    if why="$(ksr_topic_paused_on_hub)"; then
      pau_from="${why%% *}" pau_ts="${why#* }" pau_id="hub-paused"
    fi
  fi
  if [ -n "$pau_ts" ]; then
    if why="$(ksr_shared_owner)" && [ "$(sed -n '1s/\t.*//p' "$SPOOL_ROOT/$ID/lifetime/issue-end" 2>/dev/null)" != onhold ]; then
      echo "exit gate: PAUSED $pau_id from $pau_from at $pau_ts: the discussion is paused, the issue is $why's, this lane shares it (spec 179, SPL-9008)" >&2
    else
      echo "exit gate: PAUSED $pau_id from $pau_from at $pau_ts: the discussion is paused, the issue is ended onhold (spec 179)" >&2
    fi
  elif [ -n "$acc_ts" ] && { [ -z "$rej_ts" ] || [[ "$acc_ts" > "$rej_ts" ]]; }; then
    echo "exit gate: ACCEPTED $acc_id at $acc_ts on task $acc_task" >&2
  elif ksr_review_landed_ok "$rej_ts"; then
    echo "exit gate: read-only PASS review ${REV_SHA:0:12} landed on origin/master; no ACCEPTED needed (SPL-8241)" >&2
  elif ksr_advance_verdict_ok "$rej_ts"; then
    echo "exit gate: ACCEPTED IN ADVANCE review seat sent its $REV_VERDICT ${REV_SHA:0:12} verdict; no ACCEPTED needed (SPL-8241, SPL-8240)" >&2
  elif [ -n "$rej_ts" ]; then
    echo "exit-clean refused: REJECT $rej_id from $rej_from at $rej_ts is newer than any ACCEPTED; fix it, send your result, wait for an ACCEPTED (nothing retired, closed or reported)" >&2
    return 3
  else
    ksr_ready_gate || return 3
  fi
  # The lane's issue and docs (lib/lane-issue.inc.sh li_gate).
  li_gate "$SPOOL_ROOT" "$ID" "$WORKDIR" || return 3
  return 0
}

if [ "$MODE" = gate ]; then
  ksr_gate
  exit $?
fi

if [ "$MODE" = reporter ]; then
  if [ "$GATE" = 1 ]; then ksr_gate || exit 3; fi
  ksr_reporter
  echo "reporter: $REP_TO (from $REP_FROM)" >&2
  printf '%s\n' "$REP_TO"
  exit 0
fi

# The epoch this session started: KSR_SESSION_START, else the start of the
# pane's process ($TMUX_PANE or the vendor's *_TMUX_PANE; a `su -` launch
# drops TMUX_PANE). A rotation spawns the new session in a new window BEFORE
# it retires the old one (spl-dispatch-rotate), so lifetime/prompt.txt's
# mtime is the successor's start, never the retiring session's. Nothing on
# stdout when neither resolves.
ksr_session_start() {
  local pane pid et
  if [[ "${KSR_SESSION_START:-}" =~ ^[0-9]+$ ]]; then printf '%s\n' "$KSR_SESSION_START"; return 0; fi
  pane="${TMUX_PANE:-${CLE_TMUX_PANE:-${GRK_TMUX_PANE:-${AGY_TMUX_PANE:-${QWN_TMUX_PANE:-${MISTRAL_TMUX_PANE:-}}}}}}"
  [ -n "$pane" ] || return 1
  spool_tmux_argv
  pid="$("${SPOOL_TM[@]}" display-message -p -t "$pane" '#{pane_pid}' 2>/dev/null)"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  et="$(ps -o etimes= -p "$pid" 2>/dev/null | tr -d ' ')"
  [[ "$et" =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$(( $(date +%s) - et ))"
}

# The lane's own commits, origin/<trunk>..HEAD oldest first, kept only when
# committed (committer date, which a rebase re-stamps) at or after the session
# start: a role seat whose worktree sits on an old unlanded commit (c-002's
# bad4d9d583, SPL-8959) named it in every retire report. No session start:
# the whole range, as before.
ksr_session_shas() {
  local trunk start
  trunk="$(git -C "$1" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/master)"
  start="$(ksr_session_start)" || start=0
  git -C "$1" log --reverse --format='%h %ct' "$trunk..HEAD" 2>/dev/null | awk -v s="${start:-0}" '$2 >= s { print $1 }'
}

# Practice 07 (agent-token-focus-plan): a short result, the detail in a file.
if [ "$MODE" = result ]; then
  [ -n "$OUTCOME" ] || { echo "kill-your-self-report: --result needs --outcome" >&2; exit 2; }
  max="${RESULT_MAX:-800}"
  [ "${#SHAS[@]}" -gt 0 ] || mapfile -t SHAS < <(ksr_session_shas "$WORKDIR")
  [ "${#SHAS[@]}" -gt 0 ] || SHAS=(none)
  out="${DETAIL_PATH:-${REPORT_DIR:-$SPOOL_ROOT/reports}/${ID:-unknown}.md}"
  if [ -z "$DETAIL_PATH" ]; then
    # Read first, write after: a failed read never truncates the report.
    body=""
    if [ -n "$DETAIL" ]; then
      [ "$DETAIL" = - ] || [ -r "$DETAIL" ] || { echo "kill-your-self-report: cannot read --detail $DETAIL; nothing written" >&2; exit 2; }
      body="$(cat -- "$DETAIL")" || exit 1
    fi
    [ -n "${body//[[:space:]]/}" ] || body="$(printf '# %s report\n\n%s\n%ssha: %s\n' "${ID:-unknown}" "$OUTCOME" "${NUMBERS:+numbers: $NUMBERS$'\n'}" "${SHAS[*]}")"
    mkdir -p "$(dirname "$out")" && printf '%s\n' "$body" >"$out" || exit 1
  fi
  outcome="${OUTCOME//$'\n'/ }" numbers="${NUMBERS//$'\n'/ }"
  tail_="sha: ${SHAS[*]}"$'\n'"detail: $out"
  room=$(( max - ${#tail_} - 2 - (${#numbers} ? 10 : 0) ))
  if [ $(( ${#outcome} + ${#numbers} )) -gt "$room" ]; then
    # The body is cut to fit; the whole text stays in the detail file.
    [ -n "$DETAIL_PATH" ] || { mkdir -p "$(dirname "$out")" && printf '\n## outcome\n%s\n\n## numbers\n%s\n' "$OUTCOME" "$NUMBERS" >>"$out"; }
    (( room < 8 )) && room=8
    keep_n=$(( ${#numbers} < room / 2 ? ${#numbers} : room / 2 ))
    keep_o=$(( room - keep_n ))
    (( ${#outcome} > keep_o )) && outcome="${outcome:0:keep_o-3}..."
    (( ${#numbers} > keep_n )) && numbers="${numbers:0:keep_n-3}..."
  fi
  printf '%s\n%s%s\n' "$outcome" "${numbers:+numbers: $numbers$'\n'}" "$tail_"
  exit 0
fi

echo "=== kill-your-self discovery (read-only) ==="
echo "WORKDIR:  $WORKDIR"
echo "user:     $(id -un)"
echo "date:     $(date -u +%Y-%m-%dT%H:%M:%SZ)"
kind="$(spl_kind_of_agent_id "$ID")" || kind=unknown
echo "agent id: ${ID:-unknown}${ID:+ (from $SRC)}   kind: $kind"
echo "window:   ${wname:-n/a}"
if [ -n "$ID" ] && [ -d "$SPOOL_ROOT/$ID/inbox" ]; then
  echo "spool:    $(find "$SPOOL_ROOT/$ID/inbox" -maxdepth 1 -type f | wc -l) unread in $SPOOL_ROOT/$ID/inbox (spool recv --as $ID; --ack once acted on)"
fi

echo
echo "=== git ==="
if git -C "$WORKDIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  br="$(git -C "$WORKDIR" rev-parse --abbrev-ref HEAD 2>/dev/null)"
  up="$(git -C "$WORKDIR" rev-parse --abbrev-ref '@{upstream}' 2>/dev/null || true)"
  trunk="$(git -C "$WORKDIR" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/master)"
  echo "branch:   $br"
  echo "dirty:    $(git -C "$WORKDIR" status --porcelain 2>/dev/null | wc -l) path(s)"
  if git -C "$WORKDIR" rev-parse --verify -q "$trunk" >/dev/null; then
    echo "not on $trunk: $(git -C "$WORKDIR" rev-list --count "$trunk..HEAD" 2>/dev/null) commit(s) (as of the last fetch)"
  fi
  [ -n "$up" ] && echo "upstream: $up"
else
  echo "not a git work tree"
fi

echo
echo "=== candidate specs/*/tasks.md (newest first, cap 20) ==="
if [ -n "$ID" ] && ksr_is_readonly_review; then
  echo "  (skipped: read-only review lane)"
else
  find "$WORKDIR" \( -path '*/.git/*' -o -path '*/node_modules/*' -o -path '*/.venv/*' \) -prune -o \
    -type f -path '*/specs/*/tasks.md' -printf '%T@|%p\n' 2>/dev/null | sort -t'|' -k1,1nr | sed -n 1,20p |
  while IFS='|' read -r mt path; do
    slug="$(printf '%s' "$path" | sed -n 's|.*/specs/\([^/]*\)/tasks.md|\1|p')"
    open_n="$(grep -cE '^[[:space:]]*- \[ \]' "$path" 2>/dev/null)"; done_n="$(grep -cE '^[[:space:]]*- \[[xX]\]' "$path" 2>/dev/null)"
    echo "  $path"
    echo "    slug=$slug  open=${open_n:-0}  done=${done_n:-0}  mtime=$(date -u -d "@${mt%.*}" +%Y-%m-%dT%H:%M:%SZ)"
  done
fi

echo
echo "=== notes ==="
echo "- Open the active feature's tasks.md and tick only the boxes that are truly done."
echo "- Prefer the feature your brief names over the newest mtime."
echo "- This script never edits files and never exits the agent."
