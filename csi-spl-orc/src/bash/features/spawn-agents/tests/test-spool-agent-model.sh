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
unset SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND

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

# 8. SPL-7771: the settings' cells from the hub. A stub spool counts its calls
# in $T/calls and answers per STUB. ask BRIEF LANE_DIR VENDOR KIND [VAR=VAL..]:
# what a launcher gets from its load and resolve, then ":" and the hub calls.
unset LANE_TENANT SPOOL_TENANT SPAWN_REUSE_ID SPOOL_FLEET_TENANT; t_sandbox
cat >"$T/spool" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$T/calls"
case "${STUB:-ok}" in
  ok) printf '%s\n' "$STUB_LINE" ;;
  slow) sleep 30 & p=$!; trap 'kill "$p"; exit 143' TERM; wait; printf '%s\n' "$STUB_LINE" ;;
  rc1|rc3) printf '%s\n' "$STUB_LINE"; exit "${STUB#rc}" ;;
  old) echo "usage: spool agent-models report" >&2; exit 1 ;;
  plant) echo 'SPAWN_MODEL_MAP=claude:*=$(touch '"$T"'/pwned)' ;;
  two) printf '%s\n%s\n' "$STUB_LINE" "$STUB_LINE" ;;
esac
STUB
chmod +x "$T/spool"; mkdir -p "$T/wd" "$T/none"
printf 'SPOOL_KEYS_DIR=%s\nSPOOL_TENANT=t1\nSPL_SPOOL=%s\n' "$T" "$T/spool" >"$T/push.env"
export T SPOOL_AGENT_MODEL_HUB_ENV="$T/push.env" LIB="$T_FEAT/lib/spool-env.inc.sh"
export STUB_LINE='SPAWN_MODEL_MAP=claude:*=hub-claude,agy:*=hub-agy,grok:simple_coding=hub-grok,mistral:*=hub-mistral,codex:*=hub-codex,qwen:*=hub-qwen,claude:tests='
calls() { cat "$T/calls" 2>/dev/null | wc -l; }
ask() {
  local b="$1" d="$2" v="$3" k="$4"; shift 4; rm -f "$T/calls"
  # shellcheck disable=SC2016  # expands in the child
  out="$(env "$@" bash -c '. "$LIB"; spool_agent_model_map_load "$1" "$2"; spool_agent_model "$3" tests >/dev/null; spool_agent_model "$3" "$4"; env | grep "^SPAWN_MODEL_MAP="' _ "$b" "$d" "$v" "$k" 2>"$T/err"):$(calls)"
}
ws() { mkdir -p "$(dirname "$1")"; printf '# brief\n%s\nKind: simple_coding\n' "$2" >"$1"; }
ws "$T/own" "Workspace: t1"; ws "$T/cust" "Workspace: cust"; ws "$T/bare" ""; ws "$T/bad" 'Workspace: "Cust"'
for v in claude agy grok mistral codex qwen; do
  ask "$T/bare" "$T/none" "$v" simple_coding; eq "8a. $v: the hub cell beats the cnf, one call, not exported" "hub-$v:1" "$out"
done
ask "$T/bare" "$T/none" claude tests; eq "8b. an empty cell falls through to (vendor, *)" "hub-claude:1" "$out"
ask "$T/bare" "$T/none" grok tests; eq "8b. no cell for the kind: the cnf" "grok-4.7:1" "$out"
for s in slow rc1 rc3 old plant two; do
  ask "$T/bare" "$T/none" claude simple_coding STUB=$s
  eq "8c. $s: the cnf, one call, one WARN" "sonnet:1:1" "$out:$(grep -c WARN "$T/err")"
done
check "8c. nothing of a planted line ran" test ! -e "$T/pwned"
ask "$T/bare" "$T/none" claude tests SPAWN_MODEL=haiku; eq "8d. SPAWN_MODEL by hand wins, no call" "haiku:0" "$out"
ask "$T/bare" "$T/none" claude simple_coding SPOOL_AGENT_MODEL_HUB_ENV="$T/no.env"; eq "8d. no hub env: the cnf, a WARN" "sonnet:0:1" "$out:$(grep -c WARN "$T/err")"
# 9. whose lane: the hub is asked only on proof; L = the lane's spool dir
L="$T/lane"; yes=hub-claude:1 no=sonnet:0
who() { local w="$1" n="$2"; shift 2; ask "$1" "$2" claude simple_coding "${@:3}"; eq "9. $n" "$w" "$out"; }
who $yes "a brief naming t1" "$T/own" "$T/none"
who $no "a brief naming cust, LANE_TENANT=t1 (the placer)" "$T/cust" "$T/none" LANE_TENANT=t1
who $no "an unreadable Workspace: line" "$T/bad" "$T/none"
who $no "nothing known, LANE_TENANT=t1 is no proof" "" "$T/none" LANE_TENANT=t1
who $no "LANE_TENANT=cust" "$T/own" "$T/none" LANE_TENANT=cust
who $no "SPOOL_TENANT=cust" "$T/own" "$T/none" SPOOL_TENANT=cust
who $no "a respawn's seed with no line proves nothing" "$T/bare" "$T/none" SPAWN_REUSE_ID=1
who $no "no line on a box of another fleet workspace" "$T/bare" "$T/none" SPOOL_FLEET_TENANT=cust
who $yes "a role seat with no brief" "" "$T/c-002"
ws "$L/lifetime/brief.md" ""; who $yes "a restore, its recorded brief has no line" "" "$L"
ws "$L/lifetime/brief.md" "Workspace: cust"; who $no "a seed with no line, the recorded brief cust" "$T/bare" "$L"
rm "$L/lifetime/brief.md"; printf 'cust\tprd\n' >"$L/lifetime/issue-tenant"; who $no "issue-tenant cust" "$T/bare" "$L"
printf 't1\tprd\n' >"$L/lifetime/issue-tenant"; who $yes "issue-tenant t1" "" "$L"
# 10. every caller in the tree. load: it runs the loader with what it knows
# first; cnf: no lane, so no hub call. A new caller is red until it is listed.
want="csi-spl-orc/src/bash/features/gc/gc-session.sh cnf
csi-spl-orc/src/bash/features/spawn-agents/scripts/restore-core.inc.sh load
csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-chain-core.inc.sh load
csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh load
csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh load
csi-spl-orc/src/bash/run/spl-lane-restart.func.sh load"
top="$(cd "$T_FEAT/../../../../.." && pwd)"
got="$(cd "$top" && git grep --threads 2 -nF spool_agent_model -- ':!*/tests/*' ':!*.md' ':!*.go' | grep -E '^[^:]+:[0-9]+:[^#]*\bspool_agent_model[ "]' | cut -d: -f1 | sort -u |
  while read -r f; do grep -qE '^ *(SPAWN_REUSE_ID=1 )?spool_agent_model_map_load "' "$f" && echo "$f load" || echo "$f cnf"; done)"
eq "10. the callers of spool_agent_model" "$want" "$got"
# and run, for a lane of cust (0 calls, never our cell) and one of ours (1 call)
# shellcheck disable=SC2016  # expands in the child
restart='ROTATE_FEAT="$T_FEAT" ID=c-077; spl_rotate_conf() { :; }; . "$LIB"; . "$T_FEAT/../../run/spl-lane-restart.func.sh"; spool_agent_models() { return 4; }; spl_lane_restart_bin() { :; }; spl_lane_restart_model r; echo "$LANE_RESTART_MODEL"'
export T_FEAT CHAIN_PRINT=1 RESTORE_PRINT=1 SPAWN_DRY_RUN=1 SPAWN_REQUESTER=- CLAUDE_BIN=/bin/true AGY_BIN=/bin/true SPOOL_ENV_NO_BINS=1; t_tmux  # no CLI, no live list
for w in cust:0 bare:1; do
  ws "$SPOOL_ROOT/c-077/lifetime/brief.md" "$(sed -n 2p "$T/${w%:*}")"
  ws "$SPOOL_ROOT/a-077/lifetime/brief.md" "$(sed -n 2p "$T/${w%:*}")"
  for c in "$T_SCRIPTS/spawn-claude-task.sh c-077 $T/wd $T/${w%:*}" "$T_SCRIPTS/spawn-claude-chain.sh - $T/wd $T/${w%:*}" \
    "$T_SCRIPTS/restore-agy.sh a-077 $T/wd conv-1" "$T_SCRIPTS/spawn-window.sh claude c-078 $T/wd $T/${w%:*} slug" restart; do
    rm -f "$T/calls"
    if [ "$c" = restart ]; then out="$(bash -c "$restart" 2>&1)"; else out="$(bash $c 2>&1)"; fi
    eq "10. ${w%:*}: $(basename "${c%% *}"): hub calls, our cell on the line" "${w#*:}:${w#*:}" "$(calls):$(grep -cm1 -E 'hub-(claude|agy)' <<<"$out")"
  done
done
rm -f "$T/calls"; out="$(bash "$T_SCRIPTS/spawn-claude-chain.sh" - "$T/wd" "$T/own" "$T/cust" 2>&1)"
eq "10. a chain of ours, then cust: the second brief takes the cnf" "1:hub-claude opus" "$(calls):$(grep -oP "(?<=--model ')[^']+" <<<"$out" | paste -sd' ')"

t_done
