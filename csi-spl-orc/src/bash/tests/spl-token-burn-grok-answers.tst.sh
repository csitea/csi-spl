#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: a grok lane's model answers reach the hub before its turn ends
# (SPL-8608). grok writes its token counts (usage.json) only when a turn
# ends; a new lane's first turn ran 10 min 10 s on the deb box (g-544,
# 20:40:19Z -> 20:50:29Z), so the placer on another box saw no proof of it
# and held the launch gap to its 10 min cap. The collector now reads the
# session's updates.jsonl and sends one unmetered grok sample for a minute
# with a model answer (a line with "_meta":{"totalTokens":...}). On synthetic
# sessions in a mktemp home; no live transcript, tmux or hub is touched.
#   1. a g- session with model answers and no usage.json yet: an unmetered
#      grok sample (model null, 0 tokens) in the minute of its newest answer,
#      pushed with is_metered false. RED on origin/master: no bucket
#   2. control: a session whose updates.jsonl holds only the prompt submit
#      and the user message (no model answer): no sample
#   3. a grok session in a claude lane's cwd ("c-101 (grok)"): no sample
#   4. usage.json arrives for the same minute: the bucket is metered and
#      carries usage.json's counters only (the answers add no token)
#   5. no prompt or answer text reaches the state dir or the frame
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null && command -v python3 >/dev/null || { echo "FAIL: jq and python3 are required"; exit 1; }

NOW=1792080000 H="$T/home" S="$T/state" R="$T/spool" TXT=PROMPT-TEXT-MUST-NOT-LEAK
M0=$((NOW - NOW % 60 - 120))
mkdir -p "$R/agents" "$H/.grok/sessions"
printf '#!/usr/bin/env bash\ncat >>"%s/pushed"; echo "{\\"inserted\\":1}"\n' "$T" >"$T/push"
printf '#!/usr/bin/env bash\n:\n' >"$T/live"
chmod +x "$T/push" "$T/live"

tick() {
  env TOKEN_BURN_STATE_DIR="$S" TOKEN_BURN_HOMES="$H" TOKEN_BURN_NOW="$NOW" TOKEN_BURN_LIVE_CMD="$T/live" \
    TOKEN_BURN_PUSH_CMD="$T/push" SPOOL_ROOT="$R" COLLECT_FUNC="${COLLECT_FUNC:-$PROJ_ROOT/src/bash/run/spl-token-burn-collect.func.sh}" \
    bash -c 'source "$COLLECT_FUNC"; do_spl_token_burn_collect' 2>&1
}
# bucket <agent> -> "vendor model in out cache_read cache_write metered minute" of its newest minute
bucket() {
  awk -F'\t' -v a="$1" '$1 == a && $4 >= t { t = $4; l = $2 " " ($3 == "" ? "-" : $3) " " $5 " " $6 " " $7 " " $8 " " $9 " " $4 }
    END { print l }' "$S/buckets.tsv"
}
# updates <encoded cwd> <sid> <line...>: an updates.jsonl; a line is
# "hook:<epoch>", "user:<epoch>" or "answer:<epoch>"
updates() {
  local d="$H/.grok/sessions/$1/$2" l k e
  mkdir -p "$d"; shift 2
  for l in "$@"; do
    k="${l%%:*}" e="${l#*:}"
    case "$k" in
      hook) printf '{"timestamp":%s,"timestamp_us":%s000000,"method":"_x.ai/session/update","params":{"sessionId":"s","update":{"sessionUpdate":"hook_execution","event_name":"user_prompt_submit"}}}\n' "$e" "$e" ;;
      user) printf '{"timestamp":%s,"timestamp_us":%s000000,"method":"session/update","params":{"sessionId":"s","update":{"sessionUpdate":"user_message_chunk","content":{"type":"text","text":"%s"}}}}\n' "$e" "$e" "$TXT" ;;
      answer) printf '{"timestamp":%s,"timestamp_us":%s000000,"method":"session/update","params":{"sessionId":"s","update":{"sessionUpdate":"agent_thought_chunk","content":{"type":"text","text":"%s"}},"_meta":{"totalTokens":1927,"requestTrimmedTokens":0}}}\n' "$e" "$e" "$TXT" ;;
    esac
  done >>"$d/updates.jsonl"
}

tick >/dev/null # the first tick only starts every file at its end
updates "%2Fopt%2Fx-wt%2Fg-401" s1 "hook:$((M0 + 1))" "user:$((M0 + 1))" "answer:$((M0 + 4))" "answer:$((M0 + 64))"
updates "%2Fopt%2Fx-wt%2Fg-402" s2 "hook:$((M0 + 2))" "user:$((M0 + 2))"
updates "%2Fopt%2Fx-wt%2Fc-101" s3 "answer:$((M0 + 5))"
out="$(tick)"

[[ "$(bucket g-401)" == "grok - 0 0 0 0 0 $((M0 + 60))" ]] &&
  pass "1. a g- lane with model answers, no usage.json yet: an unmetered grok sample in the newest answer's minute" ||
  fail "1. g-401: [$(bucket g-401)] | $out"
smp="$(jq -c '.samples[]? | select(.agent_id == "g-401")' "$T/pushed" 2>/dev/null | tail -1)"
[[ "$(jq -r '"\(.vendor) \(.model) \(.is_metered) \(.tokens_in + .tokens_out + .cache_read + .cache_write)"' <<<"$smp" 2>/dev/null)" == "grok null false 0" ]] &&
  pass "1. pushed as vendor grok, model null, is_metered false, 0 tokens" || fail "1. frame: [$smp]"
[[ "$out" == *"grok_answers=1"* ]] && pass "1. the tick counts it (grok_answers=1)" || fail "1. stats: $out"
[[ -z "$(bucket g-402)" ]] && pass "2. control: only the prompt submit and the user message, no model answer: no sample" ||
  fail "2. g-402: [$(bucket g-402)]"
[[ -z "$(bucket 'c-101 (grok)')" && -z "$(bucket c-101)" ]] && pass "3. a grok session in a claude lane's cwd: no sample" ||
  fail "3. c-101: [$(bucket 'c-101 (grok)')] [$(bucket c-101)]"

d="$H/.grok/sessions/%2Fopt%2Fx-wt%2Fg-401/s1"
printf '{"sessionId":"s1","updatedAt":"%s.5+00:00","session":{"inputTokens":900,"outputTokens":30,"cachedReadTokens":400,"cacheCreationTokens":0,"primaryModelId":"grok-x"},"turns":[{"turnNumber":1,"endedAt":"%s.5+00:00","inputTokens":900,"cachedReadTokens":400,"outputTokens":30,"cacheCreationTokens":0}]}\n' \
  "$(date -u -d "@$((M0 + 70))" +%Y-%m-%dT%H:%M:%S)" "$(date -u -d "@$((M0 + 70))" +%Y-%m-%dT%H:%M:%S)" >"$d/usage.json"
updates "%2Fopt%2Fx-wt%2Fg-401" s1 "answer:$((M0 + 75))"
out="$(tick)"
[[ "$(bucket g-401)" == "grok grok-x 500 30 400 0 1 $((M0 + 60))" ]] &&
  pass "4. usage.json for the same minute: metered, usage.json's counters only" || fail "4. g-401: [$(bucket g-401)] | $out"

leak="$(grep -rlF "$TXT" "$S" "$T/pushed" 2>/dev/null)"
[[ -z "$leak" && -s "$S/buckets.tsv" ]] && pass "5. no prompt or answer text in the state dir or the pushed frames" || fail "5. text leaked into: $leak"

echo "spl-token-burn-grok-answers: $fails failure(s)"
exit "$fails"
