#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_queue_review (SPL-9998, spec 157 J4.1) on stubs, under a fixed clock.
#   1 empty queue: nothing; 5 h held row: one K/S/X question  2 rows that start by themselves  3 a chain, a circle
#   4 paused, on hold, closed, vendor off; 4b silent / disk box, no brief here  5 a failed read: FATAL, read-only
#   6 RED CONTROLS  7 cordons by the real sentence (spl_box_cordon_says): > 4 h asks, 20 min and lifted do not
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1 WORK_WINDOW_FORCE=open SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0; pos=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
mkdir -p "$T/spool/asks" "$T/briefs"
git init -q -b master "$T/repo" && git -C "$T/repo" -c user.name='FirstName LastName' -c user.email=dev@example.com commit -q --allow-empty -m 'feat(orc, SPL-90): landed' &&
  git -C "$T/repo" update-ref refs/remotes/origin/master HEAD
P=77777777-0000-4000-8000-000000000000  # the paused discussion
NOW=1798545600; source "$ROOT/src/bash/run/spl-box-cordon.func.sh"

# row <n> <hours in line> [After: target] [hub fields JSON] [brief line]: queued row n, issue SPL-<n>, slug s<n>
row() {
  pos=$((pos + 1)); printf '# Lane brief: job %s\n%s\n%s\n' "$1" "${3:+After: $3}" "${5:-}" >"$T/briefs/s$1.md"
  jq -n -c --arg n "$1" --argjson pos "$pos" --argjson w "$2" --argjson x "${4:-{\}}" '{ask_id: "0000\($n)-0000-4000-8000-000000000000", state: "queued", role: "orch", position: $pos, priority: 2,
    class: "feature", issue_key: "SPL-\($n)", placement: "claude:s\($n)", enqueued_at: (1798545600 - $w * 3600 | todate)} + $x'
}
asks() { jq -s -c '{asks: .}' >"$T/asks"; }
jq -n -c --argjson n "$NOW" '{hub: "ok", lanes: [{agent_id: "c-100", agent_box: "box-a", state: "live", issue_key: "SPL-70", branch: "c-100-s70"},
  {agent_id: "c-101", agent_box: "box-a", state: "done", issue_key: "SPL-80", branch: "c-101-s80"}], load: [{box: "box-a", here: true, cordon: {}},
  {box: "box-b", cordon: {"box-b": ($n + 1200)}}, {box: "box-c", cordon: {}}, {box: "box-e", cordon: {"box-e": ($n + 18000)}}]}' >"$T/lanes"
jq -n -c '{result: {issues: [range(1; 91) | select(. != 81) | {key: "SPL-\(.)", status: (if . == 52 then "onhold" else "todo" end), title: "Job \(.)"}]}}' >"$T/issues"
echo '{"agent_kinds_off":["qwen"],"agent_kind_box_pauses":{"grok":{"box-a":{"until":"2026-12-30T00:00:00Z"}}}}' >"$T/kinds"
printf '#!/bin/bash\necho "$*" >>"%s/calls"\ncase " $* " in *" ask list "*) cat "$HUB_ASKS" ;; *" --paused --topics "*) [ -z "$HUB_PAUSED_FAIL" ] || exit 1; echo "{\\"topics\\":[{\\"topic\\":\\"%s\\",\\"topic_paused_at\\":\\"2026-12-01T00:00:00Z\\"}]}" ;; *) echo "{\\"lanes\\":[]}" ;; esac\n' "$T" "$P" >"$T/hub"; chmod +x "$T/hub"

# review [VAR=value]...: the action (file $ACTION) on the stubs; sets out, rc
ACTION="$ROOT/src/bash/run/spl-queue-review.func.sh" JQF="$ROOT/src/bash/run/spl-queue-review-jq.func.sh"
review() {
  out="$(env SPOOL_ROOT="$T/spool" SPAWN_PLACE_BRIEF_DIR="$T/briefs" SPAWN_AFTER_GIT_DIR="$T/repo" ASKS_HUB_CMD="$T/hub" LANE_HUB_CMD="$T/hub" HUB_ASKS="$T/asks" ASKS_FLEET=main ASKS_ENV=dev \
    ASKS_TENANT=t1 ASKS_DESK_BOX=box-a SPAWN_AFTER_LANES_CMD="cat $T/lanes" SPAWN_FILL_ISSUES_CMD="cat $T/issues" QUEUE_REVIEW_KINDS_CMD="cat $T/kinds" PROJ_PATH="$ROOT" APP_PATH="$ROOT/.." "$@" bash -c '
    set -uo pipefail
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-{asks-open,lane-map,spawn-queue}.func.sh "$1" "$2"; do source "$f"; done
    do_log() { echo "$*"; }; date() { case "$*" in +%s|"-u +%s") echo 1798545600 ;; *) command date "$@" ;; esac; }
    do_spl_queue_review' _ "$ACTION" "$JQF" 2>"$T/err")"; rc=$?
}
# asked <question start>...: the WUI parser reads one form with exactly these questions, in order
asked() {
  local got
  got="$(printf '%s\n' "$out" | sed -n '/^```poll$/,/^```$/p' | sed '1d;$d' | node --input-type=module -e 'const { parsePoll } = await import(process.argv[1]); let s = ""; for await (const c of process.stdin) s += c
    for (const q of parsePoll(s)?.questions ?? []) console.log(q.text.split(" ")[0] + " " + q.options.map((o) => o.key).join("") + (/(\d+) more behind/.exec(q.text)?.[1] ?? ""))' "$ROOT/../csi-spl-wui/src/utils/poll.mjs")"
  (( rc == 0 )) && [[ "$got" == "$(printf '%s\n' "$@")" ]]
}
says() { grep -qF -- "$1" <<<"$out"; }
quiet() { (( rc == 0 )) && [[ -z "$out" ]] && (( $(grep -c . "$T/err") == 1 )) && grep -qF "$1" "$T/err"; }
broken() { (( rc == 1 )) && [[ -z "$out" ]] && (( $(grep -c . "$T/err") == 1 )) && grep -qF "FATAL queue-review: no answer from $1" "$T/err"; }
check() { local n="$1"; shift; if "$@"; then pass "$n"; else fail "$n (rc $rc): $out $(tail -3 "$T/err")"; fi; }

: | asks; review; check "1. an empty queue prints nothing and says why" quiet "no job is in line longer than 4 h"
row 11 5 SPL-80 | asks; review
check "1. one held row 5 h old is one K/S/X question" asked "SPL-11 KSX"
check "1. it names what the job waits on" says "Job 11: in line 5 h. It waits on SPL-80, which has not landed, and no agent works on it."
row 11 3 SPL-80 | asks; review; check "1. 3 h old: not yet" quiet "no job is in line"
{ row 21 9; row 22 9 SPL-70; row 23 9 s21; row 24 9 SPL-90; row 25 9 s70; row 26 9 '' '{"hold_reason":"no room: every box is past its load mark"}'; row 27 9 '' '{"placement":"grok:s27"}'
  row 28 9 '' '{"placement":"qwen:s28-reviewer"}'; } | asks; cp "$T/briefs/s28.md" "$T/briefs/s28-reviewer.md"; review
moves() { quiet "8 job(s) in line longer than 4 h, each one starts by itself"; }
check "2. jobs that start by themselves ask nothing" moves
{ row 31 2 SPL-80; row 32 9 SPL-31; row 33 9 s32; row 41 9 SPL-42; row 42 9 SPL-41; } | asks; review
chain() { asked "SPL-31 KSX2" "SPL-41 KSX1"; }
check "3. a chain asks once, on its first stuck job; a circle asks once" chain
check "3. the circle is named" says "It waits in a circle with SPL-42."
{ row 51 9 '' "{\"discussion\":\"$P\"}"; row 52 9; row 53 9 SPL-52; row 54 9 SPL-81; row 55 9 '' '{"placement":"qwen:s55"}'; row 56 9 '' '{"placement":"qwen:s56"}' 'Kind: secret'; } | asks; review
stuck() { asked "SPL-51 KSX" "SPL-52 KSX1" "SPL-54 KSX" "SPL-55 KSX" "SPL-56 KSX"; }
check "4. paused, on hold (with the job behind it), closed, vendor off" stuck
check "4. the reasons" eval 'says "Its discussion is paused." && says "Its issue is on hold." && says "SPL-81, which has not landed and is no open issue" && says "Its vendor qwen is switched off."'
backup() { [[ "$(grep -o 'Start now with .*' <<<"$out" | tr '\n' ,)" == "Start now with agy,Start now with claude," ]]; }
check "4. the next vendor that is on; never agy for secret work" backup
for w in "the lane map:SPAWN_AFTER_LANES_CMD" "the issues:SPAWN_FILL_ISSUES_CMD" "the vendor switches:QUEUE_REVIEW_KINDS_CMD"; do review "${w#*:}=false"; check "5. ${w%:*} not read" broken "${w%:*}"; done
review HUB_ASKS="$T/gone"; check "5. the hub is silent" broken "the queue"
review HUB_PAUSED_FAIL=1; check "5. the paused discussions not read" broken "the paused discussions"
check "5. the hub is only read" eval '[[ -s "$T/calls" ]] && ! grep -vE "ask list |lane .*--paused " "$T/calls"'

# red <what> <case> <sed script>: the broken copy (action + jq file) must run and fail the case
red() {
  local real="$ACTION" rj="$JQF"
  [[ -s "$real" && -s "$rj" ]] || { fail "6. RED CONTROL $1: no action file $real"; return; }
  sed "$3" "$real" >"$T/red.func.sh"; sed "$3" "$rj" >"$T/red-jq.func.sh"; ACTION="$T/red.func.sh" JQF="$T/red-jq.func.sh"; review; ACTION="$real" JQF="$rj"
  if cmp -s "$real" "$T/red.func.sh" && cmp -s "$rj" "$T/red-jq.func.sh"; then fail "6. RED CONTROL $1: nothing was planted"; elif $2; then fail "6. RED CONTROL $1: not seen"; else pass "6. RED CONTROL: $1"; fi
}
red "agy is proposed for secret work" backup 's/then \["agy"\] else/then [] else/'
red "an issue on hold is not seen" stuck 's/== "onhold" then "Its/== "never" then "Its/'
{ row 21 9; row 22 9 SPL-70; row 23 9 s21; row 24 9 SPL-90; row 25 9 s70; row 26 9; row 27 9; row 28 9; } | asks
red "a running job is not seen" moves 's/select(.state == "live")/select(false)/'
# held for a box: silent, disk ask; no room, weekly quota do not. 7: box-a (here) cordoned 5 h by its marker, the others as the lane map publishes them
mkdir -p "$T/spool/dispatch/cordon"; echo "until=$((NOW + 18000)) at=x by=t min=300" >"$T/spool/dispatch/cordon/box-a"
hr() { jq -n -c --arg r "$1" '{hold_reason: $r}'; }
{ row 61 9 '' '{"hold_reason":"no reply from box-a since 2026-12-29T00:00:00Z"}'; row 62 9 '' '{"hold_reason":"box-a is over the disk headroom mark"}'
  row 63 9 '' "$(hr "$(spl_box_cordon_says box-a)")"; row 64 9 '' "$(hr "placer: $(spl_box_cordon_says box-e)")"; row 65 9 '' "$(hr "$(spl_box_cordon_says box-b)")"
  row 69 9 '' "$(hr "$(spl_box_cordon_says box-c)")"; row 70 9 '' '{"hold_reason":"every box with a sample is CORDONED (box-a box-e)"}'
  row 71 9 '' '{"hold_reason":"every box with a sample is CORDONED (box-a box-b)"}'; row 66 9 '' '{"hold_reason":"no room: every box is past its load mark"}'
  row 67 9 '' '{"hold_reason":"claude weekly quota used up"}'; row 68 9; } | asks; rm "$T/briefs/s68.md"; review
boxes() { asked "SPL-61 KSX" "SPL-62 KSX" "SPL-63 KSX" "SPL-64 KSX" "SPL-70 KSX"; }
check "4b. a box silent or over its disk mark asks; no room, weekly quota do not" boxes
check "7. a 5 h cordon (here or published, one box or every box) asks with its end; 20 min and lifted do not" says "cordoned until 2026-12-29T17:00:00Z."
check "4b. the rows with no brief here are counted" says "Not checked, their brief is not on this box: 1."
red "a cordon's end is not read" boxes 's/min <= \$now + 14400/false/'
row 68 9 | asks; rm "$T/briefs/s68.md"; review; check "4b. no brief here: the INFO line counts it" quiet "1 job(s) in line longer than 4 h, 1 with no brief on this box could not be checked"
echo "spl-queue-review: $fails failure(s)"
((fails == 0))
