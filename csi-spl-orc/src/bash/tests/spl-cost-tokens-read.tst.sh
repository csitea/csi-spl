#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_cost_tokens_read (spec 123 section 4.3) on synthetic
# transcripts and spool agent records in a mktemp dir; no live file is read.
#   1. a bad DAY is refused (exit 2), nothing written
#   2. dedupe: one message id on 3 rows (output 100 each) counts once, the
#      MAX of each field kept; control: the same code with a per-row sum
#      reads 307, not 107
#   3. the exact sums of every kind, per agent, model and service_tier; a
#      row of another day is not counted
#      in the day file; stdout carries counts and ratios, never a total
#   4. a <synthetic> zero-usage row is skipped and counted as skipped
#   5. an id listed in COST_METERED_IDS is skipped (counted once); without
#      the list it is counted
#   6. attribution: the agent record naming the session (a subagent file
#      too), else the -wt-<id> project dir
#   7. another vendor's agent seen that day gets one "unmetered" row, never
#      0; a claude agent in the day log gets none
#   8. under ./run's shell options (set -Eu -o pipefail, as every read here
#      runs) a day with no day log, no agent record updated that day and no
#      transcript still writes the day file (rc 0, no unmetered row);
#      control: without the empty-source guard the read fails with one
#      FATAL line naming the step and leaves no stray tokens-<day>.tsv.<pid>
#   9. the default transcript user is SPOOL_AGENT_USER, else the box's agent
#      user from box.env (the cron sets neither), else the current user
#  10. grok (SPL-2461): the turns of DAY in COST_GROK_HOMES' usage.json,
#      summed per agent and model (input less cache reads), named as the
#      live collector names them; a turn of another day is not counted and
#      the lane gets no "unmetered" row. Control: without COST_GROK_HOMES
#      g-201 is unmetered. SPL-8922: a /opt session whose history names its
#      seat (the seed path /spool-hub/g-901, "--as g-901") is g-901; one with
#      no id is "unattributed (cwd /opt, session <id>, user <OS user>)"
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0

DAY=2026-10-09 R="$T/spool" P="$T/projects" S2=22222222-2222-2222-2222-222222222222
mkdir -p "$R/agents" "$R/dispatch" "$P/-opt-x-wt-c-101" "$P/-opt/$S2/subagents"
# row <ts> <model> <id> <in> <out> <cache_read> <cache_creation>
row() {
  printf '{"type":"assistant","timestamp":"%s","uuid":"u","message":{"id":"%s","model":"%s","content":[],"usage":{"input_tokens":%s,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":%s,"service_tier":"standard"}}}\n' \
    "$1" "$3" "$2" "$4" "$5" "$6" "$7"
}
{
  row "${DAY}T01:00:00.000Z" m-x msg_A 2 100 0 50
  row "${DAY}T01:00:01.000Z" m-x msg_A 2 100 500 50
  row "${DAY}T01:00:02.000Z" m-x msg_A 2 100 1000 50
  row "${DAY}T02:00:00.000Z" m-x msg_B 5 7 11 13
  row "${DAY}T03:00:00.000Z" "<synthetic>" msg_S 0 0 0 0
  row "${DAY}T04:00:00.000Z" m-x msg_M 1000 1000 1000 1000
  row "2026-10-08T23:59:59.000Z" m-x msg_OLD 9 9 9 9
  echo '{"type":"user","timestamp":"'"$DAY"'T01:00:00.000Z","message":{"role":"user","content":"x"}}'
} > "$P/-opt-x-wt-c-101/11111111-1111-1111-1111-111111111111.jsonl"
row "${DAY}T05:00:00.000Z" m-y msg_C 1 2 3 4 > "$P/-opt/$S2/subagents/agent-a1.jsonl"
printf '{\n "id": "c-102",\n "kind": "claude",\n "session_id": "%s",\n "updated_at": "%sT05:00:00Z"\n}\n' "$S2" "$DAY" > "$R/agents/c-102.json"
printf '{\n "id": "g-201",\n "kind": "grok",\n "session_id": null,\n "updated_at": "%sT06:00:00Z"\n}\n' "$DAY" > "$R/agents/g-201.json"
printf '{\n "id": "a-301",\n "kind": "agy",\n "updated_at": "2026-10-01T00:00:00Z"\n}\n' > "$R/agents/a-301.json"
printf '1791000000 a-301 run\n1791000000 c-101 run\n' > "$R/dispatch/agent-run-$DAY.log"
echo msg_M > "$T/metered"

# run_read <func file> [VAR=val...]: the action on the fixture; prints its output
run_read() {
  local f="$1"; shift
  env SPOOL_ROOT="$R" COST_TRANSCRIPT_DIRS="$P" COST_DAY_DIR="$T/cost" DAY="$DAY" "$@" bash -c '
    set -Eu -o pipefail
    source "$1/lib/bash/funcs/spl-cost-source.func.sh"; source "$0"; do_spl_cost_tokens_read' "$f" "$PROJ_ROOT" 2>&1
}
F="$PROJ_ROOT/src/bash/run/spl-cost-tokens-read.func.sh"
OUT="$T/cost/tokens-$DAY.tsv"
units() { awk -F'\t' -v a="$1" -v k="$2" '$2 == a && $6 == k {print $7}' "$OUT"; }

out="$(run_read "$F" DAY=2026-13-01)"; rc=$?
[[ "$rc" == 2 && "$out" == *"FATAL DAY"* && ! -e "$T/cost" ]] && pass "1. a bad DAY is refused (exit 2), nothing written" || fail "1. rc=$rc $out"

run_read "$F" COST_METERED_IDS="$T/metered" >/dev/null
[[ "$(units c-101 output)" == 107 && "$(units c-101 cache_read)" == 1011 ]] &&
  pass "2. one message id on 3 rows counts once, the max of each field kept" || fail "2. dedupe: $(cat "$OUT")"
cp "$F" "$T/naive.func.sh"
python3 - "$T/naive.func.sh" <<'EOF'
import sys; p = sys.argv[1]; s = open(p).read()
old = 'if ($k > mx[$4, k]) mx[$4, k] = $k'
assert old in s; open(p, 'w').write(s.replace(old, 'mx[$4, k] += $k'))
EOF
run_read "$T/naive.func.sh" COST_METERED_IDS="$T/metered" >/dev/null
[[ "$(units c-101 output)" == 307 ]] && pass "2. control: a per-row sum reads 307 (the guard is what makes it 107)" || fail "2. control: $(units c-101 output)"

out="$(run_read "$F" COST_METERED_IDS="$T/metered")"
[[ "$(units c-101 input)" == 7 && "$(units c-101 cache_creation)" == 63 &&
   "$(awk -F'\t' '$2 == "c-101" && $6 == "output" {print $4, $5, $3}' "$OUT")" == "m-x standard claude" ]] &&
  pass "3. exact sums per agent, model, tier and kind; the other day's row is not counted" || fail "3. sums: $(cat "$OUT")"
[[ "$out" == *"rows=7 ids=3 synthetic_skipped=1 metered_skipped=1"* && "$out" == *"# output per_row/per_id=12.01"* ]] &&
  grep -q '^# output per_row=1309 per_id=109$' "$OUT" &&
  pass "3. stats: rows, distinct ids, per-row vs per-id totals in the file, the ratio on stdout" || fail "3. stats: $out"
[[ "$out" != *"per_row="* && "$out" != *1309* && "$out" != *107* ]] &&
  pass "3. stdout carries no token total (cost data is HUM-10 only)" || fail "3. totals leaked: $out"
! grep -q '<synthetic>' "$OUT" && pass "4. a <synthetic> zero-usage row is skipped" || fail "4. synthetic: $(cat "$OUT")"

[[ "$out" == *"metered_skipped=1"* && "$(units c-101 output)" == 107 ]] &&
  pass "5. a metered message id is skipped" || fail "5. metered: $out"
run_read "$F" >/dev/null
[[ "$(units c-101 output)" == 1107 ]] && pass "5. control: without the metered list it is counted" || fail "5. control: $(units c-101 output)"

[[ "$(units c-102 output)" == 2 ]] && pass "6. a subagent file is attributed through its session's agent record" || fail "6. record: $(cat "$OUT")"
! grep -q 'unattributed' "$OUT" && pass "6. a -wt-<id> project dir names its agent" || fail "6. slug: $(cat "$OUT")"

[[ "$(units g-201 tokens)" == unmetered && "$(units a-301 tokens)" == unmetered &&
   "$(grep -c unmetered "$OUT")" == 2 && "$(grep -cP '\tclaude\t-\t' "$OUT")" == 0 ]] &&
  pass "7. other vendors (record updated that day, or in the day log) read unmetered, never 0; claude none" || fail "7. unmetered: $(cat "$OUT")"

# 8. no day log, no record updated that day, no transcript (a non-lease box
# on the day before its first day log)
E="$T/empty" DAY8=2026-10-07
mkdir -p "$E/agents" "$E/dispatch" "$E/projects"
cp "$R/agents/g-201.json" "$E/agents/"
run8() { run_read "$1" SPOOL_ROOT="$E" COST_TRANSCRIPT_DIRS="$E/projects" COST_DAY_DIR="$E/cost" DAY="$DAY8"; }
out="$(run8 "$F")"; rc=$?
[[ "$rc" == 0 && -s "$E/cost/tokens-$DAY8.tsv" && "$(grep -c unmetered "$E/cost/tokens-$DAY8.tsv")" == 0 && "$out" == *"files=0 rows=0"* ]] &&
  pass "8. pipefail, no day log, no record of the day, no transcript: the day file is written (rc 0)" || fail "8. rc=$rc $out"
sed -e '/agent-run-$day\.log/s#2>/dev/null || true$#2>/dev/null#' -e "s#sed 's/\\\\.json\$//' || true\$#sed 's/\\\\.json\$//'#" "$F" > "$T/unguarded.func.sh"
[[ "$(diff "$F" "$T/unguarded.func.sh" | grep -c '^>')" == 2 ]] || fail "8. control: the guard was not removed"
rm -rf "$E/cost"
out="$(run8 "$T/unguarded.func.sh")"; rc=$?
[[ "$rc" == 1 && "$(grep -c '^FATAL fleet_tokens: listing the unmetered agents of 2026-10-07 failed$' <<<"$out")" == 1 &&
   ! -e "$E/cost/tokens-$DAY8.tsv" && -z "$(compgen -G "$E/cost/tokens-$DAY8.tsv.*")" ]] &&
  pass "8. control: without the guard it fails rc 1 with one FATAL line naming the step, no stray .tsv.<pid>" ||
  fail "8. control: rc=$rc $out $(ls "$E/cost" 2>&1)"
sed 's#| { grep \. || true; } | while#| grep . | while#' "$F" > "$T/unguarded2.func.sh"
[[ "$(diff "$F" "$T/unguarded2.func.sh" | grep -c '^>')" == 1 ]] || fail "8. control 2: the guard was not removed"
out="$(run8 "$T/unguarded2.func.sh")"; rc=$?
[[ "$rc" == 1 && "$(grep -c '^FATAL fleet_tokens: reading the 2026-10-07 transcripts failed$' <<<"$out")" == 1 ]] &&
  pass "8. control: no transcript of the day without its guard fails rc 1 with one FATAL line" || fail "8. control 2: rc=$rc $out"

# 9. who the transcripts are read as
users9() { env -u SPOOL_AGENT_USER -u COST_AGENT_USERS -u SPOOL_BOX_ENV "$@" bash -c 'source "$0"; spl_cost_agent_users "$1"' "$F" "$E"; }
printf 'SPOOL_BOX_TAG=x\nSPOOL_AGENT_USER=agentx\n' > "$E/box.env"
[[ "$(users9)" == agentx && "$(users9 SPOOL_AGENT_USER=other)" == other ]] &&
  pass "9. the box's agent user from box.env is read; SPOOL_AGENT_USER wins over it" || fail "9. $(users9) / $(users9 SPOOL_AGENT_USER=other)"
rm -f "$E/box.env"
[[ "$(users9)" == "$(id -un)" ]] && pass "9. control: no box.env, no env: the current user" || fail "9. control: $(users9)"

G="$T/ghome/.grok/sessions"
mkdir -p "$G/%2Fopt%2Fx-wt%2Fg-201/s1" "$G/%2Fopt/s2" "$G/%2Fopt/s3"
gt() { printf '{"endedAt":"%s.123456789+00:00","inputTokens":%s,"cachedReadTokens":%s,"outputTokens":%s,"cacheCreationTokens":0,"primaryModelId":"grok-x"}' "$1" "$2" "$3" "$4"; }
printf '{"sessionId":"s1","updatedAt":"%s","session":{"primaryModelId":"grok-x"},"turns":[%s,%s,%s]}\n' "2026-10-10T00:30:00Z" \
  "$(gt 2026-10-08T23:00:00 999 0 9)" "$(gt "${DAY}T10:00:00" 500 300 20)" "$(gt "${DAY}T22:00:00" 70 10 5)" >"$G/%2Fopt%2Fx-wt%2Fg-201/s1/usage.json"
printf '{"sessionId":"s2","updatedAt":"%sT08:00:00Z","session":{"primaryModelId":"grok-x"},"turns":[%s]}\n' "$DAY" "$(gt "${DAY}T08:00:00" 4 0 1)" >"$G/%2Fopt/s2/usage.json"
printf '{"sessionId":"s3","updatedAt":"%sT09:00:00Z","session":{"primaryModelId":"grok-x"},"turns":[%s]}\n' "$DAY" "$(gt "${DAY}T09:00:00" 6 0 2)" >"$G/%2Fopt/s3/usage.json"
printf '%s\n' '{"role":"system","content":"made-up"}' '{"role":"user","content":"read /var/x/spool-hub/g-901/lifetime/prompt.txt then spool recv --as g-901"}' >"$G/%2Fopt/s3/chat_history.jsonl"
me="$(id -un)"
out="$(run_read "$F" COST_GROK_HOMES="$T/ghome")"; rc=$?
g="$(awk -F'\t' '$3 == "grok" { print $2 "|" $4 "|" $6 "=" $7 }' "$OUT" | sort | paste -sd' ')"
[[ "$rc" == 0 && "$g" == "g-201|grok-x|cache_read=310 g-201|grok-x|input=260 g-201|grok-x|output=25 g-901|grok-x|input=6 g-901|grok-x|output=2 unattributed (cwd /opt, session s2, user $me)|grok-x|input=4 unattributed (cwd /opt, session s2, user $me)|grok-x|output=1" ]] &&
  pass "10. grok: the turns of DAY per agent and model, input less cache reads, named apart; a /opt seat by the id its history names, else session + user" || fail "10. grok rows: $g | $out"
[[ -z "$(awk -F'\t' '$2 == "g-201" && $7 == "unmetered"' "$OUT")" ]] && pass "10. a grok lane with rows gets no unmetered row" || fail "10. g-201 still unmetered"
run_read "$F" >/dev/null
[[ -n "$(awk -F'\t' '$2 == "g-201" && $7 == "unmetered"' "$OUT")" && -z "$(awk -F'\t' '$3 == "grok" && $7 != "unmetered"' "$OUT")" ]] &&
  pass "10. control: without COST_GROK_HOMES g-201 is unmetered, no grok row" || fail "10. control: $(grep grok "$OUT")"

A_HOME="$T/ahome"
mkdir -p "$A_HOME/.gemini/antigravity-cli/brain/s_agy/.system_generated/logs"   "$A_HOME/.gemini/antigravity-cli/brain/s_agy_c101/.system_generated/logs"   "$A_HOME/.gemini/antigravity-cli/brain/s_agy_unattr/.system_generated/logs"
python3 - "$A_HOME/.gemini/antigravity-cli/conversation_summaries.db" <<'EOF'
import sqlite3, sys
con = sqlite3.connect(sys.argv[1])
con.execute("CREATE TABLE conversation_summaries (conversation_id TEXT, workspace_uris TEXT)")
con.execute("INSERT INTO conversation_summaries VALUES ('s_agy_c101', 'file:///opt/x-wt/c-101')")
con.commit()
EOF
printf '{"model":"Gemini 3.8 Flash (High)"}\n' >"$A_HOME/.gemini/antigravity-cli/settings.json"
cat >"$A_HOME/.gemini/antigravity-cli/brain/s_agy/.system_generated/logs/transcript.jsonl" <<EOF
{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","created_at":"${DAY}T00:00:00Z","content":"seed: /var/spool-hub/a-301/lifetime/prompt.txt"}
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"${DAY}T08:00:00Z","input_tokens":100,"output_tokens":20,"cache_read_tokens":500}
{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"${DAY}T09:00:00Z","input_tokens":50,"output_tokens":10,"cache_read_tokens":200}
{"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-10-08T23:59:59Z","input_tokens":999,"output_tokens":999,"cache_read_tokens":999}
EOF
cat >"$A_HOME/.gemini/antigravity-cli/brain/s_agy_c101/.system_generated/logs/transcript.jsonl" <<EOF
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"${DAY}T10:00:00Z","input_tokens":40,"output_tokens":8,"cache_read_tokens":60}
EOF
cat >"$A_HOME/.gemini/antigravity-cli/brain/s_agy_unattr/.system_generated/logs/transcript.jsonl" <<EOF
{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"${DAY}T11:00:00Z","input_tokens":30,"output_tokens":6,"cache_read_tokens":25}
EOF
out="$(run_read "$F" COST_AGY_HOMES="$T/ahome")"; rc=$?
a_rows="$(awk -F'\t' '$3 == "agy" && $7 != "unmetered" { print $2 "|" $4 "|" $6 "=" $7 }' "$OUT" | sort | paste -sd' ')"
[[ "$rc" == 0 && "$a_rows" == "a-301|gemini-3.8-flash|cache_read=700 a-301|gemini-3.8-flash|input=150 a-301|gemini-3.8-flash|output=30 c-101 (agy)|gemini-3.8-flash|cache_read=60 c-101 (agy)|gemini-3.8-flash|input=40 c-101 (agy)|gemini-3.8-flash|output=8 unattributed (agy)|gemini-3.8-flash|cache_read=25 unattributed (agy)|gemini-3.8-flash|input=30 unattributed (agy)|gemini-3.8-flash|output=6" ]] &&
  pass "11. agy: the turns of DAY per agent and model, non-agy worktrees and unattributed named apart" || fail "11. agy rows: $a_rows | $out"
[[ -z "$(awk -F'\t' '$2 == "a-301" && $7 == "unmetered"' "$OUT")" ]] && pass "11. an agy lane with rows gets no unmetered row" || fail "11. a-301 still unmetered"
run_read "$F" >/dev/null
[[ -n "$(awk -F'\t' '$2 == "a-301" && $7 == "unmetered"' "$OUT")" && -z "$(awk -F'\t' '$3 == "agy" && $7 != "unmetered"' "$OUT")" ]] &&
  pass "11. control: without COST_AGY_HOMES a-301 is unmetered, no agy metered row" || fail "11. control: $(grep a-301 "$OUT")"
python3 - "$F" "$T/ctl11.func.sh" <<'EOF_CTL11'
import sys; s = open(sys.argv[1]).read()
old = 'if not re.match(r"^(?:a|AGY)-[0-9]+$", agent_id):\n                    agent_id = f"{agent_id} (agy)"'
assert old in s; open(sys.argv[2], "w").write(s.replace(old, "pass"))
EOF_CTL11
run_read "$T/ctl11.func.sh" COST_AGY_HOMES="$T/ahome" >/dev/null
[[ -n "$(awk -F'\t' '$3 == "agy" && ($2 == "c-101" || $2 == "unattributed")' "$OUT")" ]] &&
  pass "11. control 2: without the agy_id guard, non-agy worktree and unattributed rows collide on bare c-101 / unattributed" ||
  fail "11. control 2: $(grep $'\tagy\t' "$OUT")"

# 11b. spl_cost_tokens_agy_agent (bash helper, R2) and spl_cost_tokens_agent cross-vendor (N3)
agy_fn() {
  bash -c 'source "$0"; for p in "${@:1}"; do spl_cost_tokens_agy_agent "$p"; done' "$1" \
    "$A_HOME/.gemini/antigravity-cli/brain/s_agy/.system_generated/logs/transcript.jsonl" \
    "$A_HOME/.gemini/antigravity-cli/brain/s_agy_c101/.system_generated/logs/transcript.jsonl" \
    "$T/x-wt-g-201/transcript.jsonl" \
    "$A_HOME/.gemini/antigravity-cli/brain/s_agy_unattr/.system_generated/logs/transcript.jsonl" | paste -sd'|'
}
mkdir -p "$T/x-wt-g-201"; : >"$T/x-wt-g-201/transcript.jsonl"
[[ "$(agy_fn "$F")" == "a-301|c-101 (agy)|g-201 (agy)|unattributed (agy)" ]] &&
  pass "11b. spl_cost_tokens_agy_agent: keeps a-301, qualifies c-101, -wt-g-201 and unattributed with (agy)" ||
  fail "11b. agy_fn: $(agy_fn "$F")"
python3 - "$F" "$T/ctl11b.func.sh" <<'EOF_CTL11B'
import sys; s = open(sys.argv[1]).read()
old = '[[ "$id" =~ ^(a|AGY)-[0-9]+$ ]] && printf \'%s\\n\' "$id" || printf \'%s (agy)\\n\' "$id"'
assert old in s; open(sys.argv[2], "w").write(s.replace(old, 'printf \'%s\\n\' "$id"'))
EOF_CTL11B
[[ "$(agy_fn "$T/ctl11b.func.sh")" == "a-301|c-101|g-201|unattributed" ]] &&
  pass "11b. control: without spl_cost_tokens_agy_agent qualifier, non-agy sessions return bare c-101/g-201/unattributed" ||
  fail "11b. control: $(agy_fn "$T/ctl11b.func.sh")"

mkdir -p "$P/-opt-x-wt-a-301"
row "${DAY}T12:00:00.000Z" m-z msg_CA 3 9 0 11 > "$P/-opt-x-wt-a-301/33333333-3333-3333-3333-333333333333.jsonl"
run_read "$F" >/dev/null
[[ "$(units 'a-301 (claude)' output)" == 9 && "$(units a-301 tokens)" == unmetered ]] &&
  pass "12. claude in an a-NNN worktree: named 'a-301 (claude)' in the day file, matching the minute collector" ||
  fail "12. claude in a-301: $(grep a-301 "$OUT")"
python3 - "$F" "$T/ctl12.func.sh" <<'EOF_CTL12'
import sys; s = open(sys.argv[1]).read()
old = '[[ "$id" =~ ^(c|CLE)-[0-9]+$ ]] && echo "$id" || echo "$id (claude)"'
assert old in s; s = s.replace(old, 'echo "$id"')
open(sys.argv[2], "w").write(s)
EOF_CTL12
run_read "$T/ctl12.func.sh" >/dev/null
[[ "$(units a-301 output)" == 9 && -z "$(units 'a-301 (claude)' output)" ]] &&
  pass "12. control: without the (claude) qualifier in spl_cost_tokens_agent, claude in -wt-a-301 writes bare a-301" ||
  fail "12. control: $(grep a-301 "$OUT")"

echo "spl-cost-tokens-read: ${fails} failure(s)"
[ "$fails" -eq 0 ]
