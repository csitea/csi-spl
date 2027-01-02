#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_agent_model_audit (spec 184 section 11, SPL-7759) on RECORDED
# agy transcripts (spawn-agents/tests/fixtures/model-guard) and fake cli logs
# under a fixture agent home, with a stub #alerts post (MODEL_AUDIT_CMD
# appends the text to a file). No agy, no claude, no hub:
#   1. a seat whose log ran Hydrogen while the cnf names Neon: ONE post naming
#      the seat, the model and the calls; the Neon seat is not named
#   2. DRY_RUN=1 (the default) prints the line, posts nothing, writes no state
#   3. the agy login: the first run records the account hash, a changed
#      account posts one line with both hashes (never the address), the same
#      account again posts nothing
#   4. a cnf that names no agy model checks no calls
#   5. the agy_fallback models count as named (a fallback seat is no alarm)
#   6. the manifest row agent-model-audit runs the cron script once a day
#   7. the claude login (SPL-8512): a move between two accounts the Auth
#      Replicator trusts (_ar_trusted, full sha256) is one INFO line and no
#      post; a move to an untrusted account posts its line (hashes only)
#      RED CONTROL 7: on the parent function the trusted move posts.
#   8. the seat is the one the FIRST user input names (SPL-8303), agy and claude:
#      a GC pass that reads a lane's file is gc@<box>, never that lane; an input
#      over 64 KiB, two ids, a broken first line, a resumed log, no input
#      RED CONTROL 8: on the parent model-audit.py the GC calls are a-900's.
#   9. a restarted lane's calls are its own (SPL-10389): the first inputs of
#      fixtures/model-guard/first-inputs.inc.sh, shared with test-model-guard.sh
#      RED CONTROL 9: on the parent model-audit.py the restart seed names nobody.
#   RED CONTROL: case 1 with the cnf naming Hydrogen names the Neon seat and
#   not the Hydrogen one, so the seat line is the cnf comparison's doing.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FX="$PROJ_ROOT/src/bash/features/spawn-agents/tests/fixtures/model-guard"
H="$T/home"; B="$H/.gemini/antigravity-cli/brain"; LOGS="$H/.gemini/antigravity-cli/log"
mkdir -p "$T/spool" "$LOGS"
for c in 136 137; do mkdir -p "$B/conv-$c/.system_generated/logs"; done
cp "$FX/agy-hydrogen.transcript.jsonl" "$B/conv-136/.system_generated/logs/transcript.jsonl"
cp "$FX/agy-neon.transcript.jsonl" "$B/conv-137/.system_generated/logs/transcript.jsonl"
printf '#!/bin/sh\ncat >>%q\necho >>%q\n' "$T/posts" "$T/posts" >"$T/post-ok"; chmod +x "$T/post-ok"
cnf() {  # AGY-DEFAULT [FALLBACK-MODEL]
  printf 'env:\n  box:\n    agent_model:\n      default: { claude: "", agy: "%s" }\n      by_kind: {}\n    agent_split:\n      agy_fallback:\n        models: [%s]\n' \
    "$1" "${2:-}" >"$T/cnf.yaml"
}
login() {  # ADDRESS STAMP: a cli log of a start at STAMP whose auth names ADDRESS
  printf 'I1211 20:43:40.1 1 auth.go:1] applyAuthResult: email=%s, tier=x\n' "$1" >"$LOGS/cli-$2.log"
}
hash8() { printf '%s' "$1" | sha256sum | cut -c1-8; }
run() {
  SNIPPET='do_spl_agent_model_audit' IN_ORC_RUN='spl-agent-model-audit spl-auth-replicator' in_orc SPOOL_ROOT="$T/spool" SPOOL_LIVE_OK=1 \
    SPOOL_AGENT_USER="$(id -un)" SPOOL_AGENT_HOME="$H" SPOOL_AGENT_MODEL_CNF="$T/cnf.yaml" SPOOL_BOX_TAG=box-a \
    AUTH_REPLICA_CNF="$T/ar.yaml" SPL_PRIVATE_CNF="$T/no-private.yaml" MODEL_AUDIT_CMD="$T/post-ok" MODEL_AUDIT_STATE="$T/st.tsv" MODEL_AUDIT_VENDORS=agy MODEL_AUDIT_HOURS=9999 "$@" 2>&1
}
n() { [ -s "$T/posts" ] && grep -c 'ran ' "$T/posts" || echo 0; }

# 1
cnf gemini-4-neon-high
out="$(run DRY_RUN=0)"
grep -q 'a-136 (agy) ran gemini-4-hydrogen-high x2; the cnf names gemini-4-neon-high' "$T/posts" 2>/dev/null &&
  pass "1. the Hydrogen seat is named, with its calls" || fail "1. Hydrogen seat ($out; $(cat "$T/posts" 2>/dev/null))"
! grep -q 'a-137' "$T/posts" 2>/dev/null && pass "1. the Neon seat is not named" || fail "1. a-137 named"
[ "$(n)" = 1 ] && pass "1. one seat line" || fail "1. seat lines: $(n)"
# RED CONTROL
: >"$T/posts"; cnf gemini-4-hydrogen-high
out="$(run DRY_RUN=0)"
! grep -q 'a-136' "$T/posts" && grep -q 'a-137 (agy) ran gemini-4-neon-high' "$T/posts" &&
  pass "RED CONTROL: the cnf naming Hydrogen: a-136 is not named, a-137 is" || fail "RED CONTROL ($(cat "$T/posts"))"

# 2
: >"$T/posts"; rm -f "$T/st.tsv"; cnf gemini-4-neon-high
out="$(run)"
grep -q '^PLAN post in #alerts: a-136 (agy) ran gemini-4-hydrogen-high x2' <<<"$out" && [ ! -s "$T/posts" ] && [ ! -e "$T/st.tsv" ] &&
  pass "2. a dry run prints, posts nothing, writes no state" || fail "2. dry run ($out)"

# 3
rm -rf "$B"; mkdir -p "$B"; : >"$T/posts"
login First.User@example.com 20261211_100000
out="$(run DRY_RUN=0)"
grep -qx "agy	$(hash8 first.user@example.com)" "$T/st.tsv" 2>/dev/null && [ ! -s "$T/posts" ] &&
  pass "3. the first run records the account hash (lower-cased), posts nothing" || fail "3. first run ($out; $(cat "$T/st.tsv" 2>/dev/null))"
login other@example.com 20261211_204300
out="$(run DRY_RUN=0)"
grep -q "box-a: the agy login changed account ($(hash8 first.user@example.com) -> $(hash8 other@example.com), sha256/8)" "$T/posts" 2>/dev/null &&
  ! grep -q '@example.com' "$T/posts" && pass "3. an account change posts both hashes, never the address" || fail "3. change ($out; $(cat "$T/posts" 2>/dev/null))"
: >"$T/posts"; out="$(run DRY_RUN=0)"
[ ! -s "$T/posts" ] && pass "3. the same account again posts nothing" || fail "3. repeat ($(cat "$T/posts"))"

# 4 + 5
mkdir -p "$B/conv-136/.system_generated/logs"
cp "$FX/agy-hydrogen.transcript.jsonl" "$B/conv-136/.system_generated/logs/transcript.jsonl"
: >"$T/posts"; cnf ""
out="$(run DRY_RUN=0)"
[ "$(n)" = 0 ] && pass "4. a cnf naming no agy model checks no calls" || fail "4. ($(cat "$T/posts"))"
cnf gemini-4-neon-high gemini-4-hydrogen-high
out="$(run DRY_RUN=0)"
[ "$(n)" = 0 ] && pass "5. an agy_fallback model counts as named" || fail "5. ($(cat "$T/posts"))"

# 6
grep -qE '^agent-model-audit +\| 17 6 \* \* \* +\| src/bash/scripts/agent-model-audit-cron.sh +\| agent-model-audit/cron.log \| +\| desk \| \| Europe/Helsinki$' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" &&
  [ -x "$PROJ_ROOT/src/bash/scripts/agent-model-audit-cron.sh" ] &&
  pass "6. the manifest row runs the cron script daily" || fail "6. manifest row"

# 7
printf 'env:\n  box:\n    auth_replicator:\n      trusted_accounts: [Trusted.One@example.com, trusted.two@example.com]\n' >"$T/ar.yaml"
claude_login() { printf '{"oauthAccount":{"emailAddress":"%s"}}\n' "$1" >"$H/.claude.json"; }
rm -f "$T/st.tsv"; : >"$T/posts"; cnf gemini-4-neon-high
claude_login trusted.one@example.com; out="$(run DRY_RUN=0 MODEL_AUDIT_VENDORS=claude)"
grep -qx "claude	$(hash8 trusted.one@example.com)" "$T/st.tsv" 2>/dev/null &&
  pass "7. the first claude run records the account hash" || fail "7. first run ($out)"
claude_login Trusted.Two@example.com; out="$(run DRY_RUN=0 MODEL_AUDIT_VENDORS=claude)"
[ ! -s "$T/posts" ] && grep -q "INFO the claude login moved between two trusted accounts ($(hash8 trusted.one@example.com) -> $(hash8 trusted.two@example.com), sha256/8)" <<<"$out" &&
  ! grep -q '@example.com' <<<"$out" && grep -qx "claude	$(hash8 trusted.two@example.com)" "$T/st.tsv" &&
  pass "7. a trusted -> trusted move: an INFO line, no post, the new hash kept" || fail "7. trusted move ($out; $(cat "$T/posts"))"
claude_login stranger@example.com; out="$(run DRY_RUN=0 MODEL_AUDIT_VENDORS=claude)"
grep -q "box-a: the claude login changed account ($(hash8 trusted.two@example.com) -> $(hash8 stranger@example.com), sha256/8)" "$T/posts" &&
  ! grep -q '@example.com' "$T/posts" && ! grep -q '@example.com' <<<"$out" && pass "7. a trusted -> untrusted move posts its line, hashes only" || fail "7. untrusted move ($out; $(cat "$T/posts"))"

# 8 (invented logs; row VENDOR input|read|call TEXT prints one log row)
row() {
  jq -nc --arg k "$1-$2" --arg t "$3" '"2026-12-11T20:50:32Z" as $at | {
    "agy-input": {type: "USER_INPUT", source: "USER_EXPLICIT", created_at: $at, content: "<USER_REQUEST>\n\($t)\n</USER_REQUEST>"},
    "agy-read": {type: "GENERIC", source: "MODEL", created_at: $at, content: $t},
    "agy-call": {type: "PLANNER_RESPONSE", source: "MODEL", created_at: $at, model: $t},
    "claude-input": {type: "user", timestamp: $at, message: {content: $t}},
    "claude-read": {type: "user", timestamp: $at, message: {content: [{type: "tool_result", content: $t}]}},
    "claude-call": {type: "assistant", timestamp: $at, message: {model: $t}}}[$k]'
}
seats() {  # VENDOR, the log on stdin: the audit's lines, one log in a fresh home
  local d="$T/h8/.claude/projects/p"
  [ "$1" = agy ] && d="$T/h8/.gemini/antigravity-cli/brain/c/.system_generated/logs"
  rm -rf "$T/h8"; mkdir -p "$d"; cat >"$d/transcript.jsonl"
  python3 -I "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/model-audit.py" --vendor "$1" --home "$T/h8" --since 0 --allowed none | tr '\t' ' '
}
is() { [ "$2" = "$3" ] && pass "8. $1" || fail "8. $1: want '$3', got '$2'"; }
GC="You are the GC (garbage collector) agent of box box-a, pass r1, running as x. Read /x/gc-prompt.md"
SEED="Read and follow your seed: /s/a-901/lifetime/prompt.txt"; LANE=/s/a-900/lifetime/prompt.txt
big="$(head -c 70000 /dev/zero | tr '\0' x)"
for v in agy claude; do
  tail8() { row $v read "$LANE"; row $v call m-1; }
  is "$v: a GC pass that reads a lane's file is gc@<box>" "$({ row $v input "$GC"; tail8; } | seats $v)" "gc@box-a m-1 1"
  is "$v: a GC of an untagged box is gc@box" "$({ row $v input "${GC/box-a/this box}"; tail8; } | seats $v)" "gc@box m-1 1"
  is "$v: a normal seat keeps its seat" "$({ row $v input "$SEED"; tail8; } | seats $v)" "a-901 m-1 1"
  is "$v: a restore note names its seat" "$({ row $v input "Read and follow your restore note: /s/a-901/lifetime/kick.txt"; tail8; } | seats $v)" "a-901 m-1 1"
  is "$v: a first input over 64 KiB" "$({ row $v input "$big $SEED"; tail8; } | seats $v)" "a-901 m-1 1"
  is "$v: two ids: the seed's own counts" "$({ row $v input "After $LANE: $SEED"; tail8; } | seats $v)" "a-901 m-1 1"
  is "$v: two ids and no seed line: left out" "$({ row $v input "$LANE /s/a-901/lifetime/x"; tail8; } | seats $v)" ""
  is "$v: an input that names no seat is left out" "$({ row $v input "say ok"; tail8; } | seats $v)" ""
  is "$v: a log with no user input is left out" "$({ [ $v = claude ] || row $v read "$LANE"; row $v call m-1; } | seats $v)" ""
  is "$v: a broken line before the first input" "$({ echo "{\"x\": \"$LANE"; row $v input "$SEED"; tail8; } | seats $v)" "a-901 m-1 1"
  is "$v: a resumed log keeps its first seat" "$({ row $v input "$SEED"; tail8; row $v input "Read and follow your seed: $LANE"; row $v call m-1; } | seats $v)" "a-901 m-1 2"
done
rm -rf "$B/conv-136"; mkdir -p "$B/conv-gc/.system_generated/logs"; : >"$T/posts"; cnf gemini-4-neon-high
{ row agy input "$GC"; row agy read "$LANE"; row agy call m-1; } >"$B/conv-gc/.system_generated/logs/transcript.jsonl"
out="$(run DRY_RUN=0)"
grep -q '^gc@box-a (agy) ran m-1 x1; ' "$T/posts" && ! grep -q 'a-900' "$T/posts" &&
  pass "8. the action's alert names gc@<box>, not the lane" || fail "8. action ($out; $(cat "$T/posts"))"

# 9
. "$FX/first-inputs.inc.sh"
first_inputs >"$T/inputs" && [ "$(wc -l <"$T/inputs")" -eq 9 ] && pass "9. nine shared inputs" || fail "9. the shared inputs"
while IFS=$'\t' read -r seat text name; do
  want="$seat m-1 1"; [ "$seat" != - ] || want=""
  for v in agy claude; do
    got="$({ row $v input "$text"; row $v call m-1; } | seats $v)"
    [ "$got" = "$want" ] && pass "9. $v: $name: '$want'" || fail "9. $v: $name: want '$want', got '$got'"
  done
done <"$T/inputs"

echo "agent-model-audit: $fails failure(s)"
[ "$fails" -eq 0 ]
