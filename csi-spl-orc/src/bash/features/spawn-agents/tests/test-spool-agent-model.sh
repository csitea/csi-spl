#!/usr/bin/env bash
# Spec 184 row L1: spool_agent_model (7.1.2) and spool_model_args (7.1.3) of
# lib/spool-env.inc.sh, against a fixture cnf of contract 7.1.1 (never the
# real one). Cases: the resolution order step by step, empty in -> nothing
# out, a model with a quote or a space refused (exit 3), an unknown vendor
# (exit 2), and the words per vendor.
# Red control: swap steps 3 and 4 in spool_agent_model -> case 4 fails.
# Usage: bash csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-agent-model.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.inc.sh
. "$HERE/lib.inc.sh"
# shellcheck source=../lib/spool-env.inc.sh
. "$T_FEAT/lib/spool-env.inc.sh"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
unset SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND SPOOL_AGENT_MODEL_HUB_ENV LANE_TENANT SPOOL_TENANT
# never the box push.env nor the live hub (case 8 names its own hub env)
export SPOOL_TEST=1

cat >"$T/full.yaml" <<'EOF'
env:
  box:
    agent_model:
      default: { claude: "opus", agy: "", grok: "grok-4.7", mistral: "mistral-large", qwen: "", codex: "" }
      by_kind:
        simple_coding: { claude: "sonnet", grok: "grok-4.6" }
        tests: { claude: "" }
EOF
cat >"$T/empty.yaml" <<'EOF'
env:
  box:
    agent_model:
      default: { claude: "", agy: "", grok: "", mistral: "", qwen: "", codex: "" }
      by_kind: {}
EOF
printf 'env:\n  box:\n    agent_split: {}\n' >"$T/nokey.yaml"
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "a b" }\n' >"$T/space.yaml"
printf 'env:\n  box:\n    agent_model:\n      default: { claude: "x'"'"'y" }\n' >"$T/quote.yaml"

# run VAR CMD...: stdout into VAR, the exit code into RC
out=""; RC=0
run() { local _v="$1" _o; shift; _o="$("$@" 2>"$T/err")"; RC=$?; printf -v "$_v" '%s' "$_o"; }
export SPOOL_AGENT_MODEL_CNF="$T/full.yaml"

# 1. step 1: SPAWN_MODEL beats the map and both cnf steps
SPAWN_MODEL=haiku SPAWN_MODEL_MAP='claude:simple_coding=opus' run out spool_agent_model claude simple_coding
eq "1. SPAWN_MODEL wins over map and cnf" haiku "$out"
# 2. step 2: (vendor, kind) of the map beats (vendor, *) and the cnf
export SPAWN_MODEL_MAP='grok:*=grok-4.5,claude:*=fable,claude:simple_coding=claude-opus-5-5'
run out spool_agent_model claude simple_coding
eq "2a. map (vendor, kind) wins" claude-opus-5-5 "$out"
run out spool_agent_model claude tests
eq "2b. map (vendor, *) when no (vendor, kind)" fable "$out"
run out spool_agent_model grok simple_coding
eq "2c. map (vendor, *) beats the cnf cell" grok-4.5 "$out"
SPAWN_MODEL_MAP='SPAWN_MODEL_MAP=claude:simple_coding=sonnet' run out spool_agent_model claude simple_coding
eq "2d. the show line with its SPAWN_MODEL_MAP= prefix reads the same" sonnet "$out"
SPAWN_MODEL_MAP='claude:simple_coding=,claude:*=fable' run out spool_agent_model claude simple_coding
eq "2e. an empty map cell falls through to (vendor, *)" fable "$out"
SPAWN_MODEL_MAP='xclaude:*=bad,claude:simple_codingx=bad' run out spool_agent_model claude simple_coding
eq "2f. a map entry of another vendor or kind is not matched" sonnet "$out"
unset SPAWN_MODEL_MAP
# 3. step 3: the cnf by_kind cell beats the vendor default
run out spool_agent_model claude simple_coding
eq "3a. cnf by_kind cell" sonnet "$out"
run out spool_agent_model grok SIMPLE_CODING
eq "3b. the task kind is read lower case" grok-4.6 "$out"
SPAWN_TASK_KIND=simple_coding run out spool_agent_model claude
eq "3c. TASK_KIND defaults to SPAWN_TASK_KIND" sonnet "$out"
# 4. step 4: the cnf vendor default when the kind has no cell (or an empty one)
run out spool_agent_model claude specs_and_docs
eq "4a. cnf default for a kind with no row" opus "$out"
run out spool_agent_model claude tests
eq "4b. cnf default for an empty by_kind cell" opus "$out"
run out spool_agent_model mistral simple_coding
eq "4c. cnf default for a vendor with no cell in the kind" mistral-large "$out"
run out spool_agent_model claude
eq "4d. no task kind: the vendor default" opus "$out"
# 5. step 5: empty in, nothing out
run out spool_agent_model agy simple_coding
eq "5a. empty default: nothing" "" "$out"; eq "5a. exit 0" 0 "$RC"
SPOOL_AGENT_MODEL_CNF="$T/empty.yaml" run out spool_agent_model claude simple_coding
eq "5b. the shipped-empty block: nothing" "" "$out"; eq "5b. exit 0" 0 "$RC"
SPOOL_AGENT_MODEL_CNF="$T/nokey.yaml" run out spool_agent_model grok tests
eq "5c. no agent_model key (C1 not landed): nothing, exit 0" "0:" "$RC:$out"
SPOOL_AGENT_MODEL_CNF="$T/missing.yaml" run out spool_agent_model grok tests
eq "5d. no cnf file: nothing, exit 0" "0:" "$RC:$out"
# 6. refusals
SPOOL_AGENT_MODEL_CNF="$T/quote.yaml" run out spool_agent_model claude
eq "6a. a cnf model with a quote: exit 3, nothing printed" "3:" "$RC:$out"
has "6a. the refusal names the syntax" REFUSED "$(cat "$T/err")"
SPOOL_AGENT_MODEL_CNF="$T/space.yaml" run out spool_agent_model claude
eq "6b. a cnf model with a space: exit 3" "3:" "$RC:$out"
SPAWN_MODEL="so'nnet" run out spool_agent_model claude
eq "6c. SPAWN_MODEL with a quote: exit 3" "3:" "$RC:$out"
SPAWN_MODEL="$(printf 'a%.0s' {1..81})" run out spool_agent_model claude
eq "6d. an 81-char model: exit 3" "3:" "$RC:$out"
SPAWN_MODEL="$(printf 'a%.0s' {1..80})" run out spool_agent_model claude
eq "6e. an 80-char model passes" "0:80" "$RC:${#out}"
SPAWN_MODEL='models/gemini-3:latest_v1.2' run out spool_agent_model claude
eq "6f. every allowed char class passes" "models/gemini-3:latest_v1.2" "$out"
run out spool_agent_model gpt simple_coding
eq "6g. unknown vendor: exit 2" "2:" "$RC:$out"
run out spool_agent_model ""
eq "6h. no vendor: exit 2" "2:" "$RC:$out"
# 7. spool_model_args: the words per vendor (7.1.3)
run out spool_model_args claude sonnet
eq "7a. claude" "--model 'sonnet'" "$out"
run out spool_model_args grok grok-4.6
eq "7b. grok, the long form" "--model 'grok-4.6'" "$out"
run out spool_model_args mistral mistral-large
eq "7c. mistral, the env assignment" "VIBE_ACTIVE_MODEL='mistral-large'" "$out"
run out spool_model_args agy gemini-4-neon-high
eq "7c2. agy, measured (spec 184 10.1)" "--model 'gemini-4-neon-high'" "$out"
run out spool_model_args codex gpt-6-luna
eq "7c3. codex, its -m/--model (SPL-7545)" "--model 'gpt-6-luna'" "$out"
run out spool_model_args qwen some-model
eq "7d. qwen (UNVERIFIED until M0): nothing, exit 0" "0:" "$RC:$out"
for v in $SPOOL_SPAWN_KINDS; do
  run out spool_model_args "$v" ""
  eq "7e. $v, empty model: nothing, exit 0" "0:" "$RC:$out"
done
run out spool_model_args claude "x'y"
eq "7f. a model with a quote: exit 3, no words" "3:" "$RC:$out"
run out spool_model_args claude 'a b'
eq "7g. a model with a space: exit 3" "3:" "$RC:$out"
run out spool_model_args gpt x
eq "7h. unknown vendor: exit 2" "2:" "$RC:$out"

# 8. SPL-7771: the settings' cells from the hub (spool agent-models map) as
# step 2 when SPAWN_MODEL and SPAWN_MODEL_MAP are unset. A stub spool counts
# its calls in $T/calls and answers per STUB (ok|slow|rc1|rc3|old|plant|two).
# Red on origin/master 7e490806d9 (n=1): 17 of 8a..8g, 8h TERM + WARN, 8i WARN, 8k, 8l, 8o.
cat >"$T/spool" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$STUB_DIR/calls"
[ "$1 $2" = "agent-models map" ] || exit 9
case "${STUB:-ok}" in
  ok) printf '%s\n' "${STUB_LINE:-SPAWN_MODEL_MAP=}" ;;
  slow) sleep 30 & p=$!; trap 'kill "$p"; echo term >>"$STUB_DIR/term"; exit 143' TERM; wait; echo SPAWN_MODEL_MAP=claude:*=late ;;
  rc1) echo "spool: agent-models map: refused" >&2; exit 1 ;;
  rc3) exit 3 ;;
  old) echo "usage: spool agent-models report" >&2; exit 1 ;;
  plant) echo 'SPAWN_MODEL_MAP=claude:*=$(touch '"$STUB_DIR"'/pwned)' ;;
  two) printf 'SPAWN_MODEL_MAP=claude:*=a\nclaude:*=b\n' ;;
esac
STUB
chmod +x "$T/spool"
printf 'SPOOL_ROOT=%s\nSPOOL_KEYS_DIR=%s\nSPOOL_BOX_ID=box-a\nSPOOL_HUB_URL=http://127.0.0.1:9\nSPOOL_TENANT=t1\nSPL_SPOOL=%s\n' \
  "$T" "$T" "$T/spool" >"$T/push.env"
export STUB_DIR="$T" SPOOL_AGENT_MODEL_HUB_ENV="$T/push.env"
calls() { if [ -f "$T/calls" ]; then grep -c . "$T/calls"; else echo 0; fi; }
# 8a..8f: one per vendor, the hub cell differs from the cnf (full.yaml)
export STUB_LINE='SPAWN_MODEL_MAP=claude:*=claude-fable-5-2,agy:*=gemini-9,grok:simple_coding=grok-9,mistral:*=devstral-9,codex:*=gpt-9,qwen:*=qwen-9'
run out spool_agent_model claude simple_coding; eq "8a. claude: the hub cell beats the cnf by_kind" claude-fable-5-2 "$out"
run out spool_agent_model agy simple_coding; eq "8b. agy: the hub cell beats the empty cnf" gemini-9 "$out"
run out spool_agent_model grok simple_coding; eq "8c. grok: the hub (vendor, kind) cell" grok-9 "$out"
run out spool_agent_model mistral tests; eq "8d. mistral: the hub cell beats the cnf default" devstral-9 "$out"
run out spool_agent_model codex tests; eq "8e. codex: the hub cell" gpt-9 "$out"
run out spool_agent_model qwen tests; eq "8f. qwen: the resolver answers the hub cell (no model words yet, 7d)" qwen-9 "$out"
# 8g: ONE hub call per start: the loader outside $(...) exports the map
rm -f "$T/calls"
out="$( spool_agent_model_map_load; for _ in 1 2 3; do spool_agent_model claude tests >/dev/null; done
  bash -c ". '$T_FEAT/lib/spool-env.inc.sh'; spool_agent_model claude tests" 2>/dev/null )"
eq "8g. a child process reads the exported map" claude-fable-5-2 "$out"
eq "8g. loader + 3 calls + a child process: 1 hub call" 1 "$(calls)"
# 8h: a hung hub is ended by the loader's timeout (the stub records its TERM),
# the cnf decides, one WARN
rm -f "$T/calls" "$T/term"
STUB=slow run out spool_agent_model claude simple_coding
eq "8h. a hung hub: the cnf model" sonnet "$out"
check "8h. the timeout ended the hung call (TERM seen)" test -s "$T/term"
eq "8h. exactly one WARN line" 1 "$(grep -c WARN "$T/err")"
# 8i: refused, off or an old program without `map`: the cnf, one WARN, never the CLI default
for st in rc1 rc3 old; do
  STUB=$st run out spool_agent_model mistral tests
  eq "8i. $st: the cnf default" mistral-large "$out"; has "8i. $st: WARN" WARN "$(cat "$T/err")"
done
# 8j: a planted or broken line is refused whole and never run
STUB=plant run out spool_agent_model claude simple_coding
eq "8j. a planted \$(...) line: the cnf" sonnet "$out"
check "8j. nothing of it ran" test ! -e "$T/pwned"
STUB=two run out spool_agent_model claude simple_coding
eq "8j2. two lines: refused, the cnf" sonnet "$out"
# 8k: an empty cell falls through; 8l: a kind cell beats the vendor's *
STUB_LINE='SPAWN_MODEL_MAP=claude:simple_coding=,claude:*=opus-x' run out spool_agent_model claude simple_coding
eq "8k. an empty hub cell falls through to (vendor, *)" opus-x "$out"
STUB_LINE='SPAWN_MODEL_MAP=agy:specs_and_docs=gem-med,agy:*=gem-high' run out spool_agent_model agy specs_and_docs
eq "8l. a kind cell beats *" gem-med "$out"
STUB_LINE='SPAWN_MODEL_MAP=agy:specs_and_docs=gem-med,agy:*=gem-high' run out spool_agent_model agy tests
eq "8l. another kind reads *" gem-high "$out"
# 8m: a lane of another workspace never asks; 8n: SPAWN_MODEL by hand wins, no ask
rm -f "$T/calls"
LANE_TENANT=cust run out spool_agent_model claude simple_coding
eq "8m. LANE_TENANT of another workspace: the cnf" sonnet "$out"
SPOOL_TENANT=cust run out spool_agent_model claude simple_coding
eq "8m. SPOOL_TENANT of another workspace: the cnf" sonnet "$out"
SPAWN_MODEL=haiku run out spool_agent_model claude simple_coding
eq "8n. SPAWN_MODEL by hand wins" haiku "$out"
eq "8m/8n. no hub call" 0 "$(calls)"
# 8o: a role seat (gc-session asks kind orchestration)
STUB_LINE='SPAWN_MODEL_MAP=claude:orchestration=opus-orc' run out spool_agent_model claude orchestration
eq "8o. a role seat's kind reads its cell" opus-orc "$out"
# 8p: under SPOOL_TEST=1 with no hub env named, no push.env is read, no WARN
rm -f "$T/calls"
SPOOL_AGENT_MODEL_HUB_ENV='' run out spool_agent_model claude simple_coding
eq "8p. SPOOL_TEST=1, no hub env: the cnf, no call, no WARN" "sonnet:0:0" "$out:$(calls):$(grep -c WARN "$T/err")"
# 9. SPL-7771 W1: whose lane (spool_lane_foreign): a lane of another
# workspace by its brief or its spool dir never asks (0 calls, the cnf); ours
# asks once. push.env's workspace is t1. Red on ef53d7a77e (n=1): 9b, 9d, 9e,
# 9f, 9g, 9h, 9j, 9k x2, 9l x2 (the loader judged LANE_TENANT and SPOOL_TENANT
# only).
export STUB_LINE='SPAWN_MODEL_MAP=claude:*=t1-only-claude,agy:*=t1-only-agy'
mkdir -p "$T/lane/lifetime" "$T/nolane" "$T/wd"
wsb() { { echo "# brief"; [ -z "$2" ] || printf '%s\n' "$2"; echo "Kind: tests"; } >"$1"; }
wsb "$T/b-own" "Workspace: t1"; wsb "$T/b-cust" "Workspace: cust"; wsb "$T/b-none" ""
wsb "$T/b-bad" 'Workspace: "Cust"'
# load BRIEF LANE_DIR [VAR=VAL...]: the model a launcher gets after its load,
# then ":" and the hub calls
load() {
  local b="$1" d="$2"; shift 2; rm -f "$T/calls"
  out="$(env "$@" bash -c ". '$T_FEAT/lib/spool-env.inc.sh'; spool_agent_model_map_load '$b' '$d'; spool_agent_model claude simple_coding" 2>"$T/err")"
  out="$out:$(calls)"
}
load "$T/b-own" "$T/nolane";  eq "9a. brief Workspace: t1 (ours): the hub cell, 1 call" "t1-only-claude:1" "$out"
load "$T/b-cust" "$T/nolane"; eq "9b. brief Workspace: cust: the cnf, 0 calls" "sonnet:0" "$out"
load "$T/b-none" "$T/nolane"; eq "9c. brief with no Workspace: line: ours, 1 call" "t1-only-claude:1" "$out"
load "$T/b-bad" "$T/nolane";  eq "9d. an unreadable Workspace: line: never a guess, 0 calls" "sonnet:0" "$out"
load "$T/b-cust" "$T/nolane" LANE_TENANT=t1; eq "9e. brief cust, LANE_TENANT t1 (spawn-place): 0 calls" "sonnet:0" "$out"
cp "$T/b-cust" "$T/lane/lifetime/brief.md"
load "" "$T/lane"; eq "9f. no brief (a restore), lifetime/brief.md cust: 0 calls" "sonnet:0" "$out"
load "$T/b-none" "$T/lane"; eq "9g. a rotation seed with no line, lifetime/brief.md cust: 0 calls" "sonnet:0" "$out"
rm "$T/lane/lifetime/brief.md"; printf 'cust\tSPL-1\n' >"$T/lane/lifetime/issue-tenant"
load "" "$T/lane"; eq "9h. lifetime/issue-tenant cust: 0 calls" "sonnet:0" "$out"
printf 't1\tSPL-1\n' >"$T/lane/lifetime/issue-tenant"
load "" "$T/lane"; eq "9h2. lifetime/issue-tenant t1: ours, 1 call" "t1-only-claude:1" "$out"
rm "$T/lane/lifetime/issue-tenant"
load "" "$T/lane" LANE_TENANT=cust; eq "9i. LANE_TENANT cust, nothing else: 0 calls" "sonnet:0" "$out"
load "" "$T/lane" LANE_TENANT=t1; eq "9i2. LANE_TENANT t1, nothing else: ours, 1 call" "t1-only-claude:1" "$out"
load "" ""; eq "9i3. nothing names a workspace: ours, 1 call" "t1-only-claude:1" "$out"
sed -i 's/SPOOL_TENANT=t1/SPOOL_TENANT=cust/' "$T/push.env"
load "$T/b-own" "$T/nolane"; eq "9j. brief Workspace: t1 on a box of workspace cust: 0 calls" "sonnet:0" "$out"
sed -i 's/SPOOL_TENANT=cust/SPOOL_TENANT=t1/' "$T/push.env"
# 9k, 9l: the launchers themselves (the reviewer's commands, brief Workspace: cust)
mkdir -p "$T/a-077/lifetime"; cp "$T/b-cust" "$T/a-077/lifetime/brief.md"; rm -f "$T/calls"
out="$(SPOOL_ROOT="$T" RESTORE_PRINT=1 bash "$T_FEAT/scripts/restore-agy.sh" a-077 "$T/wd" conv-1 2>&1)"
eq "9k. restore-agy of a cust lane: 0 hub calls" 0 "$(calls)"
check "9k. restore-agy of a cust lane: not our agy cell" bash -c '! grep -q t1-only-agy <<<"$1"' _ "$out"
rm -f "$T/calls"
out="$(SPOOL_ROOT="$T" SPAWN_DRY_RUN=1 SPAWN_REQUESTER=- LANE_TENANT=t1 bash "$T_FEAT/scripts/spawn-claude.sh" c-077 "$T/wd" "$T/b-cust" slug 2>&1)"
eq "9l. spawn-claude of a cust lane: 0 hub calls" 0 "$(calls)"
check "9l. spawn-claude of a cust lane: not our claude cell" bash -c '! grep -q t1-only-claude <<<"$1"' _ "$out"
rm -f "$T/calls"
out="$(SPOOL_ROOT="$T" SPAWN_DRY_RUN=1 SPAWN_REQUESTER=- LANE_TENANT=t1 bash "$T_FEAT/scripts/spawn-claude.sh" c-078 "$T/wd" "$T/b-own" slug 2>&1)"
has "9l2. spawn-claude of our lane: our claude cell" "model=t1-only-claude" "$out"
eq "9l2. spawn-claude of our lane: 1 hub call" 1 "$(calls)"
unset SPOOL_AGENT_MODEL_HUB_ENV STUB_LINE

t_done
