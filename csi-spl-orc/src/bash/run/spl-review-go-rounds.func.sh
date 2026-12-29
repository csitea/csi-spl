#!/bin/bash
#------------------------------------------------------------------------------
# The count of failed reviews acts (SPL-9993, spec 157 section 4.20).
# do_spl_review_go calls _spl_review_go_rounds on each live tick, under its
# review-go.lock, with the review messages it scanned. Off (cnf
# env.box.review_go.fail_rounds_act, false by default): nothing at all.
# Each FAIL is judged once, and acts by do_spl_review_fail_rounds' number:
#   1       nothing more than the hold note
#   2 or 3  ONE rewrite row (brief <key>-rewrite-r<n>.md, one spawn ask)
#   4 up    one line to the holder: ask the owner, nothing is queued
# What makes it once: dispatch/fail-rounds.log, one row per FAIL message,
# `<ts> <msg> <task> <issue|-> <n|-> <act>`; the `rewrite` row of the issue and
# number, or its `ask-owner` row, stops the other half of the round. The ask id is the uuid5
# of issue and number, so a run cut off before its row queues no second one.
# Other acts: first, same (acted before), older (a newer round failed too, or
# this FAIL is withdrawn), no-line (its line check failed: it counts for
# nothing), told (one line to the holder, who does it by hand).
#------------------------------------------------------------------------------

# _spl_review_go_rounds <holder> <dry> <scan rows>
_spl_review_go_rounds() {
  local holder="$1" cnf="${REVIEW_GO_PATHS_CNF:-${BASH_SOURCE[0]%/*}/../../../../csi-spl-cnf/csi-spl/all.env.yaml}"
  local mid task line RR_LOG="$LEASE_DIR/fail-rounds.log" RR_V="$LEASE_DIR/verdicts.log"
  local RR_B="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}"
  [[ "$2" == 0 && "$(yq -r '.env.box.review_go.fail_rounds_act' "$cnf" 2>/dev/null)" == true ]] || return 0
  declare -F do_spl_review_fail_rounds >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-fail-rounds.func.sh"
  declare -F _spl_lander_note >/dev/null || source "$PROJ_PATH/src/bash/run/spl-review-go-lander.func.sh"
  while IFS=$'\t' read -r -u 6 mid task _ _ line; do
    awk -v m="$mid" '$1 == "VERDICT" && $3 == m && $6 == "FAIL" { f = 1 } END { exit !f }' "$RR_V" 2>/dev/null || continue
    grep -q "^[^ ]* $mid " "$RR_LOG" 2>/dev/null || _spl_rounds_one
  done 6<<<"$3"
}

# _spl_rounds_rec <issue> <n> <act> [<line to the holder>]: the row, then the line
_spl_rounds_rec() {
  printf '%s %s %s %s %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$mid" "$task" "$1" "$2" "$3" >>"$RR_LOG" ||
    do_log "ERROR msg $mid: cannot write $RR_LOG: the next tick judges this FAIL again" >&2
  [[ -z "${4:-}" ]] || _spl_lander_note "$holder" "FAIL ROUNDS (spec 157 4.20): review msg $mid on task $task: $4"
}

# _spl_rounds_body <msg>: the body of a review message in a dispatch seat's spool
_spl_rounds_body() {
  local -a d; mapfile -t d < <(_spl_review_go_vseats "$holder")
  grep -rlsF --include='*.json' -- "$1" "${d[@]/#/$SPOOL_ROOT/}" | while IFS= read -r f; do
    jq -er --arg m "$1" 'select(.msg_id == $m) | .body' "$f" 2>/dev/null && break
  done
}

# _spl_rounds_one: one FAIL (the caller's mid, task, line)
_spl_rounds_one() {
  local body why rc=0 issue n k out tmp unseen
  body="$(_spl_rounds_body "$mid")"
  why="$(REVIEW_LINE="${body:-$line}" REVIEW_LINE_REPO="${REVIEW_GO_REPO:-}" do_spl_review_line_check 2>&1)" || rc=$?
  # rc 2: the reviewer's log is on another box, only the line's form was checked
  (( rc == 0 || rc == 2 )) || { _spl_rounds_rec - - no-line "this FAIL counts for nothing, its line check failed (rc $rc): $(tail -n1 <<<"$why")"; return; }
  issue="$(_spl_review_fail_rounds_map "$RR_B" | awk -v t="$task" '$1 == t { print $2 }' | sort -u)"
  [[ "$issue" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { _spl_rounds_rec - - told "its FAIL rounds are not counted: the briefs here name no single issue for the task"; return; }
  tmp="$(mktemp)" || return
  awk 'FILENAME == ARGV[1] { if ($6 == "no-line") bad[$2]; next } !($3 in bad)' <(cat "$RR_LOG" 2>/dev/null) "$RR_V" >"$tmp"
  rc=0; out="$(REVIEW_VERDICTS_LOG="$tmp" REVIEW_BRIEFS_DIR="$RR_B" do_spl_review_fail_rounds "$issue" 2>&1)" || rc=$?
  n="${out%%$'\n'*}"
  if (( rc != 0 )) || [[ ! "$n" =~ ^[0-9]+$ ]]; then
    _spl_rounds_rec "$issue" - told "no count of the FAIL rounds of $issue: $(paste -sd' ' <<<"$out")"; rm -f "$tmp"; return
  fi
  k="$(awk -v t="task=$task" '$1 == "round" && $3 == t { print $2 }' <<<"$out")"
  unseen="$(_spl_rounds_unseen "$issue")"
  if [[ "$k" != "$n" ]]; then _spl_rounds_rec "$issue" "$n" older
  elif (( n < 4 )) && [[ -n "$unseen" ]]; then
    _spl_rounds_rec "$issue" "$n" told "$n FAIL round(s) of $issue read on this box, but it has no verdict of its review task(s) $unseen (read on another box, or still open): the count may be short, nothing queued"
  elif (( n == 1 )); then _spl_rounds_rec "$issue" 1 first
  elif (( n < 4 )); then _spl_rounds_rewrite
  elif grep -qE " $issue [0-9]+ ask-owner$" "$RR_LOG" 2>/dev/null; then _spl_rounds_rec "$issue" "$n" same
  else _spl_rounds_rec "$issue" "$n" ask-owner "$issue has $n FAIL rounds, more than 3: no takeover, no rewrite. Ask the owner with a form: narrow the scope, another vendor or a bigger model, park it, or he decides himself"; fi
  rm -f "$tmp"
}

# _spl_rounds_unseen <issue>: its review tasks (the briefs) with no verdict row here
_spl_rounds_unseen() {
  local f
  for f in "$RR_B"/*-reviewer.md; do
    grep -qsE "^Issue:[[:space:]]*$1([^0-9]|\$)" "$f" && sed -nE 's/^Task:[[:space:]]*([^[:space:]]+).*/\1/p;T;q' "$f"
  done | sort -u | awk 'FNR == NR { seen[$4]; next } !($1 in seen)' "$RR_V" - | paste -sd' '
}

# _spl_rounds_rewrite: the one rewrite row of this issue and number (the
# caller's issue, n, out, tmp), else one line to the holder
_spl_rounds_rewrite() {
  local slug rb ab disc cls ask rows live old
  slug="$(tr '[:upper:]' '[:lower:]' <<<"${issue//-/}")-rewrite-r$n"
  old="$(awk -v i="$issue" -v n="$n" '$4 == i && $5 == n && $6 == "rewrite" { print $3; exit }' "$RR_LOG" 2>/dev/null)"
  [[ "$old" != "$task" ]] || { _spl_rounds_rec "$issue" "$n" same; return; }
  [[ -z "$old" ]] || { _spl_rounds_rec "$issue" "$n" told "$issue stands at $n FAIL rounds again (a FAIL was withdrawn); a rewrite was queued at that number before (task $old), no second one. Decide by hand"; return; }
  rb="$(grep -lsE "^Task:[[:space:]]*${task}[[:space:]]*\$" "$RR_B"/*.md | sed -n 1p)"
  ab="$(sed -nE 's/^Author brief:[[:space:]]*([^[:space:]]+).*/\1/p' "$rb" | sed -n 1p)"
  [[ -r "$ab" ]] || ab="$rb"
  cls="$(_spl_lander_field "$ab" Class '(ci|refactor|bug|feature)')"
  disc="$(_spl_lander_disc "$ab" "$rb" "$task")"
  [[ -n "$cls" && "$disc" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] ||
    { _spl_rounds_rec "$issue" "$n" told "$issue has $n FAIL rounds; its rewrite is not queued: ${ab##*/} names no Class: or no whole Discussion: uuid. Queue it by hand"; return; }
  declare -F spl_spawn_q_rows >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue.func.sh"
  declare -F spl_spawn_place_review_row_jq >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-place.func.sh"
  rows="$(spl_spawn_q_init >/dev/null 2>&1 && spl_spawn_q_rows 2>/dev/null)" &&
    live="$(jq -r --arg i "$issue" --arg k "${slug%%-*}" "$(spl_spawn_place_review_row_jq)"'
      [.[] | select(rewriterow and (.issue_key == $i or (rslug | test("(^|-)" + $k + "-")))) | rslug][0] // ""' <<<"$rows" 2>/dev/null)" ||
    { _spl_rounds_rec "$issue" "$n" told "$issue has $n FAIL rounds; its rewrite is not queued: the spawn queue cannot be read. Queue it by hand"; return; }
  [[ -z "$live" ]] || { _spl_rounds_rec "$issue" "$n" rewrite "$issue has $n FAIL rounds; its rewrite $live is in the queue already, no second one"; return; }
  ask="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-go-rounds:" + sys.argv[1]))' "$slug")"
  if _spl_rounds_brief >"$RR_B/$slug.md.tmp" && mv -f "$RR_B/$slug.md.tmp" "$RR_B/$slug.md" &&
    ASK_ID="$ask" ASK_KIND=task ASK_FROM="$holder@$(_spl_review_go_here)" ASK_TOPIC="dispatch-$slug" ASK_DISCUSSION="$disc" ASK_SUMMARY="REWRITE $issue after $n FAIL rounds" do_spl_ask_put &&
    ASK_ID="$ask" SPAWN_CLASS="$cls" SPAWN_PLACE="claude:$slug" ASK_DISCUSSION="$disc" do_spl_spawn_enqueue; then
    _spl_rounds_rec "$issue" "$n" rewrite "$issue has $n FAIL rounds: its rewrite $slug is queued (ask $ask, brief $RR_B/$slug.md). Queue no takeover"
  else _spl_rounds_rec "$issue" "$n" told "$issue has $n FAIL rounds; its rewrite $slug was not queued (ask $ask). Queue it by hand"; fi
}

# _spl_rounds_brief: the brief; quoted, no line of a finding reads as its header
_spl_rounds_brief() {
  local f m kind; kind="$([[ "$ab" == "$rb" ]] || _spl_lander_field "$ab" Kind '[a-z0-9_]+')"
  printf '# Lane brief: REWRITE of %s after %s failed review rounds\n\nIssue: %s\nIssue-Role: own\n' "$issue" "$n" "$issue"
  for f in Epic Spec Priority Topic; do grep -m1 "^$f:" "$ab"; done
  printf 'Class: %s\nKind: %s\nDiscussion: %s\nTask: dispatch-%s\n' "$cls" "${kind:-complex_coding}" "$disc" "$slug"
  printf 'Report to: the CURRENT dispatch lease holder (LEASE_CMD=show ./run -a do_spl_dispatch_lease), kind result, on the Task above.\n\n'
  printf '## Do\nWrite the change anew from origin/master on a NEW branch. The old branch and the findings below are input only: never patch, rebase or push the old branch. Spec 208 rules: at most about 200 changed lines, tests included (more: send the holder a split), the 5-line Author-Summary, the red test first.\n\n'
  printf '## Inputs, Outputs, Edge cases, Touched modules, Red test\nThose of the first brief, %s; every finding below is an edge case with its own test.\n\n## The failed rounds\n' "$ab"
  sed -n '2,$p' <<<"$out"
  while read -r m; do printf '\nReview msg %s:\n' "$m"; { _spl_rounds_body "$m" | grep . || echo '(not on this box)'; } | sed 's/^/> /'; done < <(
    awk 'FNR == NR { if ($1 == "round") t[substr($3, 6)]; else if ($1 == "withdrawn:") w[$4]; next } $6 == "FAIL" && ($4 in t) && !($3 in w) && !d[$3]++ { print $3 }' <(printf '%s\n' "$out") "$tmp")
  printf '\n## Hand-over\nPush your review branch only, do_spl_review_ready, READY to the holder, then /exit-clean.\n\n## Do NOT\nPush master; force-push; post in any topic; edit a prompt or a Qto doc.\n'
}
