#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Shared set-up of the do_spl_review_go tests (SPL-9478): spl-review-go.tst.sh
# and its parts spl-review-go-<theme>.tst.sh. One file took 17 of the 24
# minutes of a landing's tests; its cases now sit in parts that run side by
# side. Source it right after TEST_DIR is set. Each part gets its own temp dir
# ($T, test-lib.inc.sh) with its own spool, bare origin and clone, so the
# parts never meet. Not a test itself: run-all-tests.sh runs *.tst.sh only.
#
# A part ends with `parts_end <name>`. A fixture or helper used by one part
# stays in that part, beside its case; one used by two or more is here.
#------------------------------------------------------------------------------
# shellcheck disable=SC2034,SC2120,SC2154 # the parts read, call and set these
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FUNC="${REVIEW_GO_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-go.func.sh}"

NOW=2026-10-28T12:00:00Z
TASK=1c120227-ce10-5ffd-895a-2168872fce83
S="$T/s/spool"
LOG="$S/dispatch/automation.log"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)

# the sender stub logs its args
# shellcheck disable=SC2016 # the stub expands its own args at run time
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\nexit "${SEND_RC:-0}"\n' >"$T/send.sh"

# the repo: a bare origin, a clone, the review branch two commits deep
"${G[@]}" init -q --bare "$T/origin.git"
"${G[@]}" clone -q "$T/origin.git" "$T/repo" 2>/dev/null
echo a >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" add a.txt && "${G[@]}" -C "$T/repo" commit -qm base
"${G[@]}" -C "$T/repo" push -q origin HEAD:master
echo b >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" commit -qam change
SHA=$("${G[@]}" -C "$T/repo" rev-parse HEAD)
"${G[@]}" -C "$T/repo" push -q origin HEAD:refs/heads/review/c002-x

# reset [holder [age]]: a fresh spool; lease held by <holder> (default c-002@boxa)
reset() {
  rm -rf "$T/s" && mkdir -p "$S/dispatch" "$S/c-002/inbox" "$S/c-002/archive" "$T/s/logs"
  printf '%s %s\n' "${1:-c-002@boxa}" "$(( $(date +%s) - ${2:-5} ))" >"$S/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\nLEASE_ENV=prd\n' >"$S/dispatch/lease.conf"
  : >"$T/s/sent.log"
  rbrief g-111 "c-222@boxa (claude), SPL-1" "${SHA:0:12}"
  abrief c-222 "Do: a small orc fix. Tests green. Push only with do_spl_push_master."
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
}
# rbrief <reviewer> <author cell> <sha cell> [task]: the reviewer's placed brief
rbrief() {
  mkdir -p "$S/$1/lifetime"
  printf '# Lane brief: review\n\n## The row\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| %s | review/c002-x | %s | origin/master | %s |\n\nSend the verdict.\n' \
    "$2" "$3" "${4:-$TASK}" >"$S/$1/lifetime/brief.md"
}
# abrief <author> <text>: the author's brief
abrief() { mkdir -p "$S/$1/lifetime"; printf '# Lane brief\n\n%s\n' "$2" >"$S/$1/lifetime/brief.md"; }
# rlog <reviewer> <command>: the reviewer's session log, one command in it
rlog() {
  mkdir -p "$T/s/logs/-opt-csi-csi-spl-wt-$1"
  python3 -c 'import json,sys; print(json.dumps({"type":"assistant","input":{"command":sys.argv[1]}}))' "$2" \
    >"$T/s/logs/-opt-csi-csi-spl-wt-$1/s.jsonl"
}
# line <reviewer> <vendor> <verdict> [ran] [log box]: an R7 review line
line() {
  printf 'review: %s@boxa %s %s %s ran: %s | read: 1 PASS 0 failures | log: %s@%s:%s' "$1" "$2" "$3" "$SHA" \
    "${4:-bash csi-spl-orc/src/bash/tests/foo.tst.sh}" "$1" "${5:-boxa}" "$T/s/logs/-opt-csi-csi-spl-wt-$1/s.jsonl"
}
# msg <file-ts> <from> <body> <msg id> [kind] [dir]: one message in the holder's spool; prints its path
msg() {
  local f="$S/c-002/${6:-inbox}/$1--$2--review-${4:0:8}.json"
  python3 -c 'import json,sys; print(json.dumps({"body":sys.argv[1],"files":[],"from":sys.argv[2],"kind":sys.argv[5],
    "msg_id":sys.argv[3],"task_id":sys.argv[4],"to":"c-002","ts":sys.argv[6],"v":1}))' \
    "$3" "$2" "$4" "$TASK" "${5:-result}" "${1:0:4}-${1:4:2}-${1:6:2}T${1:9:2}:${1:11:2}:${1:13:2}Z" >"$f"
  echo "$f"
}
# RG_SOURCES: the files run() sources, all that do_spl_review_go reaches in
# these cases (from a trace of every case, SPL-9478). run() used to source
# every lib and run file, 904 of them: about 0.85 s per call, and each fork of
# the action then copied that large shell. A call of a function of a file that
# is not listed is written to $T/unlisted and fails the part (parts_end), so a
# case never passes because a function was missing: add the file here.
RG_SOURCES="lib/bash/funcs/require-bin lib/bash/funcs/spl-cloud-cnf lib/bash/funcs/spl-desk-box
  lib/bash/funcs/spl-run-paths src/bash/run/spl-asks-open src/bash/run/spl-dispatch-lease
  src/bash/run/spl-lane-map src/bash/run/spl-lane-phase src/bash/run/spl-n-notes-queue
  src/bash/run/spl-review-go src/bash/run/spl-review-go-hand src/bash/run/spl-review-go-lander
  src/bash/run/spl-review-go-lost src/bash/run/spl-review-line-check src/bash/run/spl-review-line-shown
  src/bash/run/spl-review-verdict src/bash/run/spl-risk-tier src/bash/run/spl-spawn-place"
# run [VAR=value]...: the action in a fresh bash; output in $T/out, rc returned
run() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$T/s/state" \
    REVIEW_GO_NOW="$NOW" REVIEW_GO_SEND="$T/send.sh" SEND_LOG="$T/s/sent.log" REVIEW_GO_REPO="$T/repo" \
    REVIEW_LINE_BOX=boxa DRY_RUN=0 REVIEW_GO_REMOTE_VERIFY=0 REVIEW_DEPTH_DOCS=full REVIEW_GO_LANDER=0 \
    RG_SOURCES="$RG_SOURCES" RG_UNLISTED="$T/unlisted" "$@" bash -c '
    set -uo pipefail
    # the real do_log (run.sh) writes these globals; a caller local of the same name takes the write (b27-01)
    do_log() { read -r type_of_msg action rest_of_msg <<<"$*"; msg=" [$type_of_msg] $*"; echo "$*"; }
    do_require_bin() { return 0; }
    for f in $RG_SOURCES; do source "$PROJ_PATH/$f.func.sh" || { echo "FATAL cannot source $f"; exit 97; }; done
    command_not_found_handle() { echo "$1" >>"$RG_UNLISTED"; echo "bash: $1: command not found" >&2; return 127; }
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    eval "${RUN_PRE:-}"
    do_spl_review_go' "$FUNC" >"$T/out" 2>&1
}
count() { local n; n=$(grep -c -- "${2:-.}" "$1" 2>/dev/null); echo "${n:-0}"; }
gos() { count "$T/s/sent.log" ' --kind task '; }
holds() { count "$T/s/sent.log" ' --to c-002 --kind note --task review-go '; }
# refused <case> <rc> <want rc> <log grep>: rc, no GO, one hold note, one refused log line
refused() {
  if (( $2 == $3 )) && [[ $(gos) == 0 && $(holds) == 1 && $(count "$LOG" "review-go .* action=refused rc=$3 ") == 1 ]] &&
    ! grep -q '^PASS ' "$LOG" && grep -q -- "$4" "$LOG"; then
    pass "$1: rc $3, no GO, the holder told once, logged refused"
  else fail "$1: rc=$2 (want $3) gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}
# a helper that stayed in another part: its call would only skip a check
command_not_found_handle() { echo "$1" >>"$T/undefined"; echo "$1: command not found" >&2; return 127; }
# parts_end <part>: the verdict line of a part and its rc
parts_end() {
  local fn
  while read -r fn; do
    grep -qsE "^[[:space:]]*(function[[:space:]]+)?${fn//./\\.}[[:space:]]*\\(\\)" "$PROJ_ROOT"/lib/bash/funcs/*.func.sh "$PROJ_ROOT"/src/bash/run/*.func.sh &&
      fail "RG_SOURCES (spl-review-go.inc.sh) does not list the file that defines $fn"
  done < <(sort -u "$T/unlisted" 2>/dev/null)
  while read -r fn; do fail "this part calls $fn, defined neither in it nor in spl-review-go.inc.sh"; done < <(sort -u "$T/undefined" 2>/dev/null)
  echo "$1: ${fails} failure(s)"
  [ "$fails" -eq 0 ]
}

# --- a retired reviewer and its placed brief (cases 14, 16.., 66) ---
# pbrief <slug> <text>: a placement brief in dispatch/briefs (the prose form)
# shellcheck disable=SC2016 # the backticks are markdown, not an expansion
pbrief() { printf '# Lane brief: review\n\nPlacement slug `%s`. %s\n' "$1" "$2" >"$S/dispatch/briefs/$1.md"; }
# retire <reviewer> <spawned> <slug>: the seat is gone; its retired identity record keeps the slug as title
retire() {
  rm -rf "${S:?}/$1" && mkdir -p "$S/agents/retired" "$S/dispatch/briefs"
  printf '{"id":"%s","title":"%s","v":1}\n' "$1" "$3" >"$S/agents/retired/$1.$2.json"
}
prose() { echo "Author c-222@boxa (claude). Branch \`review/c002-x\` at \`$SHA\`. Author brief: $S/dispatch/briefs/c002-x.md;"; }
reset14() {
  reset; retire g-111 20261028T100000Z c002-x-grok-reviewer; rm -rf "${S:?}/c-222"
  pbrief c002-x-grok-reviewer "$(prose)"; pbrief c002-x "Do: a small orc fix. Tests green."
}

# --- a second review seat of the same author and sha (cases 16.., 70e) ---
waits() { count "$LOG" '^WAIT '; }
reset16() {
  reset14; retire a-333 20261028T100000Z c002-x-agy-strings; rlog a-333 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
  pbrief c002-x-agy-strings "Author c-222@boxa (claude). Author brief: $S/dispatch/briefs/c002-x.md; Branch \`review/c002-x\` at \`${SHA:0:12}\`. Strings only."
}
# live <id> <slug>: the seat is up; its live identity record has the slug as title
live() { mkdir -p "$S/agents"; printf '{"id":"%s","title":"%s","v":1}\n' "$1" "$2" >"$S/agents/$1.json"; }

# --- a re-placed seat: the sibling retired with no review line (cases 17, 51, 67) ---
# the sat case (msg 7f1bd557): m-874 (c002-x-mistral-reviewer) failed 2 tries, retired, re-placed by g-111
reset17() {
  reset16; rm -f "$S/dispatch/briefs/c002-x-agy-strings.md"; retire m-874 20261028T090000Z c002-x-mistral-reviewer
  pbrief c002-x-mistral-reviewer "Author c-222@boxa (claude). Author brief: $S/dispatch/briefs/c002-x.md; Branch \`review/c002-x\` at \`${SHA:0:12}\`."
}

# --- seats on another box, read from the lane map (cases 18, 19, 57, 67) ---
# the hub stub prints the lane map rows of $LANES_JSON; the lane read is do_spl_lane_map's (spl_lane_hub_read);
# a list with --state answers that state's rows only, as the hub (SPL-4630): the rows below are done, so a
# live-only read finds no reviewer (RED without LANE_ALL=1 on the cron's read, W1)
cat >"$T/hub.sh" <<'HUB'
#!/bin/sh
st=""; while [ $# -gt 0 ]; do [ "$1" = --state ] && st="$2"; shift; done
jq -c --arg st "$st" '{lanes: [.lanes[] | select($st == "" or .state == $st)]}' "$LANES_JSON"
HUB
chmod +x "$T/hub.sh"
# lanes <id@box|branch|scope>...: the lane map's rows
lanes() {
  local r rows=() id box br sc ik
  for r in "$@"; do
    IFS='|' read -r id br sc ik <<<"$r"; box="${id#*@}" id="${id%@*}"
    rows+=("$(jq -cn --arg i "$id" --arg b "$box" --arg br "$br" --arg s "$sc" --arg k "$ik" \
      '{agent_id: $i, agent_box: $b, branch: $br, scope: $s, issue_key: $k, state: "done", updated_at: "2026-10-28T11:00:00Z"}')")
  done
  printf '{"lanes":[%s]}\n' "$(IFS=,; echo "${rows[*]}")" >"$T/s/lanes.json"
}
# dbrief <slug> <author cell> <heading>: a reviewer brief (the table row) in dispatch/briefs
dbrief() {
  mkdir -p "$S/dispatch/briefs"
  printf '# %s\n\n| author | review branch | sha | base | task |\n|---|---|---|---|---|\n| %s | review/c002-x | %s | origin/master | %s |\n' \
    "$3" "$2" "${SHA:0:12}" "$TASK" >"$S/dispatch/briefs/$1.md"
}

# --- the review-verified note of the other box (cases 53, 55, 57, 62..69) ---
# vnote <file-ts> <from> <msg id> <line state> [brief text|-] [extra header tokens] [sha]: one
# review-verified note in the holder's spool, as do_spl_review_verify sends it (the brief's text
# after its separator line, its trailing newline cut by the sender's $(cat); hash of the file)
vnote() {
  local h=none body
  [[ "${5:--}" != - ]] && h=$(printf '%s\n' "$5" | sha256sum | cut -d' ' -f1)
  body="review-verified: $3 ${7:-$SHA} line=$4 author-brief=$h${6:+ $6}"
  [[ "${5:--}" != - ]] && body+=$'\n\n'"--- author brief (sha256 $h) ---"$'\n'"$5"
  msg "$1" "$2" "$body" "5$(printf '%07d' "$RANDOM")-0000-4000-8000-${3: -12}" note >/dev/null
}
# run50: the action with the default REVIEW_GO_REMOTE_VERIFY (1; run() pins 0 for cases 1-52)
run50() { run REVIEW_GO_REMOTE_VERIFY= "$@"; }
# xline: the R7 line of g-111, its log on boxb (the reviewer's box)
xline() { line g-111 grok PASS 'bash csi-spl-orc/src/bash/tests/foo.tst.sh' boxb | sed 's/^review: g-111@boxa /review: g-111@boxb /'; }
# waited <case> <rc>: the message waits: rc 0 (REVIEW_GO_MSG), no GO, no note, nothing logged
waited() {
  if (( $2 == 0 )) && [[ $(gos) == 0 && $(holds) == 0 && ! -s "$LOG" ]] && grep -q 'waits for a review-verified note from role seat 1 of boxb' "$T/out"; then
    pass "$1: waits, nothing sent or logged"
  else fail "$1: rc=$2 gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
}
goed() {
  if (( $2 == 0 )) && [[ $(gos) == 1 && $(holds) == 0 ]] && grep -qE "^PASS [^ ]+ $3 $TASK c-222 g-111 $SHA$" "$LOG"; then pass "$1: GO, one PASS row"
  else fail "$1: rc=$2 gos=$(gos) holds=$(holds) log=$(cat "$LOG" 2>/dev/null) out=$(tail -4 "$T/out")"; fi
}
LATE=2026-10-28T12:25:00Z
r13() {
  reset; f=$(msg 20261028T115900Z g-111@boxa "$(line g-111 grok PASS | sed "s#| read: 1 PASS 0 failures |#| read: $2 |#")" $M)
  run50 REVIEW_GO_MSG="$f"; rc=$?
  if [[ "$3" == 13 ]]; then refused "53. rc 13: $1" $rc 13 "open blocking finding"; else goed "53. rc 13 control: $1" $rc $M; fi
}

# --- the two halves of a split review (cases 56.., 62.., 67) ---
# half <reviewer> <CODE|TESTS> <other slug>: the reviewer's placed brief is one seat of a two-seat review
half() { printf 'Review-Half: %s\nReview-Pair: %s\n' "$2" "$3" >>"$S/$1/lifetime/brief.md"; }
# other <file-ts> <verdict> <msg id> [sha]: a-333@boxb's line in the holder's archive (its brief is on boxb)
other() { msg "$1" a-333@boxb "$(line a-333 agy "$2" | sed "s/^review: a-333@boxa/review: a-333@boxb/; s/ $SHA / ${4:-$SHA} /")" "$3" result archive >/dev/null; }
# paired: the CODE seat's PASS verified on its box and logged (its WAIT row), SPL-8929: a half never GOes alone
paired() { printf 'WAIT 2026-10-28T11:55:30Z %s %s c-222 a-333 %s c002-x-code-r7\n' "$1" "$TASK" "${2:-$SHA}" >>"$LOG"; }

# --- a placed seat of the sha and its log (cases 63, 67) ---
# seat63 <id> <HALF or -> <pair slug>: a placed seat of the sha (its lifetime brief) and its log
seat63() { rbrief "$1" "c-222@boxa (claude), SPL-1" "${SHA:0:12}"; [[ "$2" == - ]] || half "$1" "$2" "$3"; rlog "$1" "bash csi-spl-orc/src/bash/tests/foo.tst.sh"; }
