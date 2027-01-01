#!/bin/bash
#------------------------------------------------------------------------------
# The count of failed reviews acts (SPL-9993, spec 157 section 4.21), called by each
# live tick of do_spl_review_go; off unless cnf env.box.review_go.fail_rounds_act is
# true. dispatch/fail-rounds.log: `<ts> <msg> <task> <issue|-> <n|-> <act>`, acts first,
# older (a newer round failed, or withdrawn), same (acted before), no-line (line check
# failed), told (the holder), ask-owner, queuing (before the enqueue), rewrite.
#------------------------------------------------------------------------------

# _spl_review_go_rounds <holder> <dry> <scan rows>: judges each FAIL once
_spl_review_go_rounds() {
  local holder="$1" mid task line RR_LOG="$LEASE_DIR/fail-rounds.log" RR_V="$LEASE_DIR/verdicts.log"
  local RR_B="${SPAWN_PLACE_BRIEF_DIR:-$SPOOL_ROOT/dispatch/briefs}" cnf="${REVIEW_GO_PATHS_CNF:-$PROJ_PATH/../csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ "$2" == 0 && "$(yq -r '.env.box.review_go.fail_rounds_act' "$cnf" 2>/dev/null)" == true ]] || return 0
  while IFS=$'\t' read -r -u 6 mid task _ _ line; do
    awk -v m="$mid" '$1 == "VERDICT" && $3 == m && $6 == "FAIL" { f = 1 } END { exit !f }' "$RR_V" 2>/dev/null || continue
    awk -v m="$mid" '$2 == m && $6 != "queuing" { f = 1 } END { exit !f }' "$RR_LOG" 2>/dev/null || _spl_rounds_one
  done 6<<<"$3"
}

# _spl_rounds_rec <issue> <n> <act> [<line to the holder>]: the row, then the line,
# once per task and number. No row written: one line a day (automation.log), 1.
_spl_rounds_rec() {
  local say="${4:-}" day; day="$(date -u +%F)"
  [[ "$3" != told ]] || ! grep -qsF " $task $1 $2 told" "$RR_LOG" || say=
  if ! { printf '%s %s %s %s %s %s\n' "$(date -u +%FT%TZ)" "$mid" "$task" "$1" "$2" "$3" >>"$RR_LOG"; } 2>/dev/null; then
    ! grep -qs "^$day.* fail-rounds - action=no-log" "$LEASE_DIR/automation.log" || return 1
    printf '%s fail-rounds - action=no-log\n' "$(date -u +%FT%TZ)" >>"$LEASE_DIR/automation.log" &&
      _spl_lander_note "$holder" "FAIL ROUNDS (spec 157 4.21): $RR_LOG cannot be written, so no failed review is acted on"
    return 1
  fi
  [[ -z "$say" ]] || _spl_lander_note "$holder" "FAIL ROUNDS (spec 157 4.21): review msg $mid on task $task: $say"
}

_spl_rounds_body() {
  local f
  _spl_review_go_vseats "$holder" | sed "s#^#$SPOOL_ROOT/#" | xargs -r -d '\n' grep -rlsF --include='*.json' -- "$1" | while IFS= read -r f; do
    jq -er --arg m "$1" 'select(.msg_id == $m) | .body' "$f" 2>/dev/null && break
  done
}

_spl_rounds_one() {
  local body why rc=0 issue n k out unseen tmp="$LEASE_DIR/fail-rounds.tmp"; body="$(_spl_rounds_body "$mid")"
  why="$(REVIEW_LINE="${body:-$line}" REVIEW_LINE_REPO="${REVIEW_GO_REPO:-}" do_spl_review_line_check 2>&1)" || rc=$?
  # rc 2: the reviewer's log is on another box, only the line's form was checked
  (( rc == 0 || rc == 2 )) || { _spl_rounds_rec - - no-line "this FAIL counts for nothing, its line check failed (rc $rc): $(tail -n1 <<<"$why")"; return; }
  issue="$(_spl_review_fail_rounds_map "$RR_B" | awk -v t="$task" '$1 == t { print $2 }' | sort -u)"
  [[ "$issue" =~ ^[A-Z][A-Z0-9]*-[0-9]+$ ]] || { _spl_rounds_rec - - told "its failed rounds are not counted: the briefs here name no single issue for the task"; return; }
  { awk 'FILENAME == ARGV[1] { if ($6 == "no-line") bad[$2]; next } !($3 in bad)' <(cat "$RR_LOG" 2>/dev/null) "$RR_V" >"$tmp"; } 2>/dev/null ||
    { _spl_rounds_rec "$issue" - told "the failed rounds of $issue are not counted: $RR_V cannot be read or $tmp not written"; return; }
  out="$(REVIEW_VERDICTS_LOG="$tmp" REVIEW_BRIEFS_DIR="$RR_B" do_spl_review_fail_rounds "$issue" 2>&1)" || rc=9
  rm -f "$tmp"; n="${out%%$'\n'*}"
  [[ "$rc" != 9 && "$n" =~ ^[0-9]+$ ]] || { _spl_rounds_rec "$issue" - told "no count of the failed rounds of $issue: $(paste -sd' ' <<<"$out")"; return; }
  k="$(awk -v t="task=$task" '$1 == "round" && $3 == t { print $2 }' <<<"$out")"
  unseen="$(grep -lsE "^Issue:[[:space:]]*$issue([^0-9]|\$)" "$RR_B"/*-reviewer.md | while IFS= read -r f; do awk '/^Task:/ { print $2; exit }' "$f"; done |
    sort -u | awk 'FNR == NR { seen[$4]; next } !($1 in seen)' "$RR_V" - | paste -sd' ')"
  if [[ "$k" != "$n" ]]; then _spl_rounds_rec "$issue" "$n" older
  elif (( n > 3 )); then
    if grep -qsE " $issue [0-9]+ ask-owner$" "$RR_LOG"; then _spl_rounds_rec "$issue" "$n" same
    else _spl_rounds_rec "$issue" "$n" ask-owner "$issue has $n failed rounds, more than 3: queue no takeover and no rewrite, ask the owner (narrow the scope, another vendor or a bigger model, park it, or he decides)"; fi
  elif [[ -n "$unseen" ]]; then
    _spl_rounds_rec "$issue" "$n" told "$n failed round(s) of $issue read on this box, but no verdict of its review task(s) $unseen (read on another box, or still open): the count may be short, nothing queued"
  elif (( n == 1 )); then _spl_rounds_rec "$issue" 1 first
  else _spl_rounds_rewrite; fi
}

# _spl_rounds_plain: 0 = plain work, sets ab (the author brief) and kind; else 1
# and why. Every brief of the issue on this box counts, any letter case
# (spawn-remote/briefs: those placed from other boxes); unsure is not plain.
_spl_rounds_plain() {
  local f t p='^[-*_>#[:space:]]*' d=("$RR_B") a=() b=()
  [[ ! -e "$SPOOL_ROOT/spawn-remote/briefs" ]] || d+=("$SPOOL_ROOT/spawn-remote/briefs")
  f="$(find -L "${d[@]}" -maxdepth 1 ! -readable -print -quit 2>&1)"; [[ -z "$f" ]] || { why="a brief cannot be read (${f##*/})"; return 1; }
  mapfile -t a < <(grep -lE "^Task:[[:space:]]*${task}[[:space:]]*\$" "$RR_B"/*.md | xargs -r -d '\n' sed -nE 's/^Author brief:[[:space:]]*([^[:space:]]+).*/\1/p' | sort -u)
  (( ${#a[@]} > 0 )) || { why="its reviewer brief names no author brief"; return 1; }
  mapfile -t b < <(grep -rliE --include='*.md' "${p}issue[*_ ]*:[*_[:space:]]*$issue([^0-9]|\$)" "${d[@]}")
  for f in "${a[@]}" "${b[@]}"; do
    t="$(tr '[:upper:]' '[:lower:]' 2>/dev/null <"$f")" && [[ -n "$t" ]] || { why="the brief ${f##*/} cannot be read"; return 1; }
    [[ "$(tr '[:upper:]' '[:lower:]' <<<"${f##*/}")" != *hand-* ]] && ! grep -qE '(placement slug[^a-z0-9]*|spawn_place=[a-z]*:)[a-z0-9._-]*hand-' <<<"$t" || { why="${f##*/} is pinned to a box by hand"; return 1; }
    ! grep -qE "$p(box|data|data rule)[*_[:space:]]*:" <<<"$t" || { why="${f##*/} has a Box:, Data: or Data rule: line"; return 1; }
    ! grep -qE 'kind[*_ ]*:[*_`[:space:]]*(secret|orchestration)' <<<"$t" || { why="${f##*/} is of kind secret or orchestration"; return 1; }
    [[ "$t" != *customer* ]] || { why="${f##*/} names a customer"; return 1; }
  done
  ab="${a[0]}" kind="$(spl_lane_mix_brief_kind "${a[0]}")"
  [[ -n "$kind" ]] || { why="its author brief ${ab##*/} has no Kind:"; return 1; }
}

# _spl_rounds_brief: the brief; no reader of header lines skips the `| ` of a finding
_spl_rounds_brief() {
  local f m
  printf '# Lane brief: REWRITE of %s after %s failed review rounds\n\nIssue: %s\n' "$issue" "$n" "$issue"
  for f in Issue-Role Epic Spec Priority Topic; do grep -m1 "^$f:" "$ab"; done
  printf 'Class: %s\nKind: %s\nDiscussion: %s\nTask: dispatch-%s\nReport to: the CURRENT dispatch lease holder (LEASE_CMD=show ./run -a do_spl_dispatch_lease), kind result, on the Task above.\n\n' "$cls" "$kind" "$disc" "$slug"
  printf '## Do\nWrite the change anew from origin/master on a NEW branch. The old branch and the findings below are input only: never patch, rebase or push the old branch. At most about 200 changed lines, tests included (more: send the holder a split).\n\n'
  for f in Inputs Outputs 'Edge cases' 'Touched modules' 'Red test'; do printf '%s: as in the first brief, %s, and each finding below with its own test\n' "$f" "$ab"; done
  printf '\n## Hand-over\nPush your review branch only, do_spl_review_ready, READY to the holder, then /exit-clean.\n\n## Do NOT\nPush master; force-push; post in any topic; edit a prompt or a Qto doc.\n\n## The failed rounds and their findings\n'
  sed -nE '/^(round|withdrawn:) /s/^/| /p' <<<"$out"
  while read -r m; do printf '\nReview msg %s:\n' "$m"; { _spl_rounds_body "$m" | grep . || echo '(not on this box)'; } | sed 's/^/| /'; done < <(
    awk 'FNR == NR { if ($1 == "round") t[substr($3, 6)]; else if ($1 == "withdrawn:") w[$4]; next } $6 == "FAIL" && ($4 in t) && !($3 in w) && !d[$3]++ { print $3 }' <(printf '%s\n' "$out") "$RR_V")
}

_spl_rounds_no() { _spl_rounds_rec "$issue" "$n" told "$issue has $n failed rounds; its rewrite is not queued$1. Queue it by hand if it is due"; }

# _spl_rounds_rewrite: the one rewrite row (the caller's issue, n, out), else one line
_spl_rounds_rewrite() {
  local slug ab kind why disc cls ask live old SPAWN_ENQUEUE_PARKED=""
  slug="$(tr '[:upper:]' '[:lower:]' <<<"${issue//-/}")-rewrite-r$n"
  old="$(awk -v i="$issue" -v n="$n" '$4 == i && $5 == n && $6 == "rewrite" { print $3; exit }' "$RR_LOG" 2>/dev/null)"
  [[ "$old" != "$task" ]] || { _spl_rounds_rec "$issue" "$n" same; return; }
  [[ -z "$old" ]] || { _spl_rounds_no ": one was queued at that number before (task $old), and a FAIL was withdrawn since"; return; }
  _spl_rounds_plain || { _spl_rounds_no ", this is not plain work: $why"; return; }
  live="$(spl_spawn_q_init >/dev/null 2>&1 && spl_spawn_q_rows 2>/dev/null | jq -er --arg i "$issue" --arg k "${slug%%-*}" "$(spl_spawn_place_review_row_jq)"'
    [.[] | select(rewriterow and (.issue_key == $i or (rslug | test("(^|-)" + $k + "-")))) | rslug][0] // ""' 2>/dev/null)" || { _spl_rounds_no ": the spawn queue cannot be read"; return; }
  [[ -z "$live" ]] || { _spl_rounds_rec "$issue" "$n" rewrite "$issue has $n failed rounds; its rewrite $live is in the queue already, no second one"; return; }
  ! grep -qs " $issue $n queuing$" "$RR_LOG" || { _spl_rounds_no " for sure: a run ended while it queued $slug, and the queue does not show it. Look for its lane first"; return; }
  cls="$(_spl_lander_field "$ab" Class '(ci|refactor|bug|feature)')" disc="$(_spl_lander_field "$ab" Discussion '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}')"
  [[ -n "$cls" && -n "$disc" ]] || { _spl_rounds_no ": ${ab##*/} names no Class: or no whole Discussion: uuid"; return; }
  ask="$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-go-rounds:" + sys.argv[1]))' "$slug")" &&
    { _spl_rounds_brief >"$RR_B/$slug.tmp" && mv -f "$RR_B/$slug.tmp" "$RR_B/$slug.md"; } 2>/dev/null || { _spl_rounds_no ": its brief $RR_B/$slug.md cannot be written"; return; }
  ASK_ID="$ask" ASK_KIND=task ASK_FROM="$holder@$(_spl_review_go_here)" ASK_TOPIC="dispatch-$slug" ASK_DISCUSSION="$disc" ASK_SUMMARY="REWRITE $issue after $n failed rounds" do_spl_ask_put || { _spl_rounds_no ": the ask $ask of $slug was refused"; return; }
  _spl_rounds_rec "$issue" "$n" queuing || return
  ASK_ID="$ask" SPAWN_CLASS="$cls" SPAWN_PLACE="claude:$slug" ASK_DISCUSSION="$disc" do_spl_spawn_enqueue || { _spl_rounds_no ": the queue refused $slug (ask $ask)"; return; }
  # parked by the hub (SPL-9351): the rewrite row too, the stored ask is queued by the unarchive
  [[ -z "$SPAWN_ENQUEUE_PARKED" ]] || { _spl_rounds_rec "$issue" "$n" rewrite "$issue has $n failed rounds: its rewrite $slug is PARKED, not queued: $SPAWN_ENQUEUE_PARKED (ask $ask, brief $RR_B/$slug.md). Queue no takeover. Nothing rewrites it until you do one of two: (1) unarchive discussion $disc, the hub then queues it by itself; or (2) close the parked ask (ASK_ID=$ask ASK_STATE=declined ASK_REASON='queued by hand' ./run -a do_spl_ask_close) and queue the brief by hand as a new ask on a live discussion (change its Discussion: line)"; return; }
  _spl_rounds_rec "$issue" "$n" rewrite "$issue has $n failed rounds: its rewrite $slug is queued (ask $ask, brief $RR_B/$slug.md). Queue no takeover"
}
