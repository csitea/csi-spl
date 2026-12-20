#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an empty or blank source is never read as good by a `jq -e` check
#          (SPL-8637, same class as SPL-8517). Under -e jq 1.6 exits 0 on
#          empty input, jq 1.7 exits 4, so a check that relies on that exit
#          code takes an unreadable source as good on a jq 1.6 box. A `jq`
#          shim on PATH models jq 1.6 for that one case only (-e, blank
#          stdin: exit 0, no output) and runs the real jq for everything else,
#          so the cases fail on any jq that a later edit lets through:
#           0. the shim models jq 1.6: `jq -e .` on empty input exits 0.
#           1. spl_box_health_verdicts "" -> rc 1, no output (the box-health
#              lib, spl-box-pick case 12 "no beats").
#           2. topic-status-card _card_array "" -> rc 1 and its WARN line.
#           3. spawn-window sw_cordoned with an empty cordon map -> not
#              cordoned (rc 1).
#          Each case has a CONTROL with a good source (rc 0).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
REAL_JQ="$(command -v jq)" || { echo "FAIL: jq is required"; exit 1; }
SCRIPTS="$PROJ_ROOT/src/bash/features/spawn-agents/scripts"

mkdir -p "$T/bin"
cat >"$T/bin/jq" <<EOF
#!/usr/bin/env bash
# jq 1.6 on -e with blank stdin: exit 0, no output; else the real jq
for a in "\$@"; do
  if [[ "\$a" == -e || "\$a" =~ ^-[a-zA-Z]*e[a-zA-Z]*\$ ]]; then
    in="\$(cat)"
    [[ "\$in" == *[![:space:]]* ]] || exit 0
    exec "$REAL_JQ" "\$@" <<<"\$in"
  fi
done
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$T/bin/jq"
PATH="$T/bin:$PATH"

# fn_src FILE NAME: the text of function NAME from FILE (its line to the first `}`)
fn_src() { awk -v n="$2" '$0 ~ "^"n"\\(\\) *\\{" {p=1} p {print} p && /^}/ {exit}' "$1"; }

# 0. the shim
jq -e . >/dev/null 2>&1 <<<"" && pass "0. the shim models jq 1.6: -e on empty input exits 0" ||
  fail "0. the shim does not model jq 1.6"

# 1. spl_box_health_verdicts
# shellcheck source=/dev/null
source "$PROJ_ROOT/lib/bash/funcs/spl-box-health.func.sh"
spl_box_health_cnf /nonexistent/all.env.yaml
out="$(spl_box_health_verdicts "")"; rc=$?
[[ "$rc" == 1 && -z "$out" ]] && pass "1. box health: an empty beats answer -> rc 1, no output" ||
  fail "1. box health: empty answer rc=$rc out='$out'"
out="$(spl_box_health_verdicts '{"rows":[]}')"; rc=$?
[[ "$rc" == 0 && "$out" == "{}" ]] && pass "1. CONTROL an empty rows array -> rc 0, {}" ||
  fail "1. CONTROL rc=$rc out='$out'"

# 2. _card_array
src="$(fn_src "$SCRIPTS/topic-status-card.sh" _card_array)"
[[ -n "$src" ]] || fail "2. _card_array not found in topic-status-card.sh"
say() { printf '%s\n' "$*"; }
eval "$src"
out="$(_card_array "" '.result.issues' 'the issue list')"; rc=$?
[[ "$rc" == 1 && "$out" == *"WARN the issue list could not be read"* ]] &&
  pass "2. topic card: an empty answer -> rc 1 and its WARN" || fail "2. topic card: rc=$rc out='$out'"
out="$(_card_array '{"result":{"issues":[]}}' '.result.issues' 'the issue list')"; rc=$?
[[ "$rc" == 0 && -z "$out" ]] && pass "2. CONTROL an array -> rc 0" || fail "2. CONTROL rc=$rc out='$out'"

# 3. sw_cordoned
src="$(fn_src "$SCRIPTS/spawn-window.sh" sw_cordoned)"
[[ -n "$src" ]] || fail "3. sw_cordoned not found in spawn-window.sh"
eval "$src"
CORDON_MAP=""
sw_cordon_map() { printf '%s\n' "$CORDON_MAP"; }
sw_cordoned box-a; rc=$?
[[ "$rc" == 1 ]] && pass "3. spawn-window: an empty cordon map -> box-a not cordoned" ||
  fail "3. spawn-window: empty map reads box-a as cordoned (rc=$rc)"
CORDON_MAP='{"box-a": 4102444800}'
sw_cordoned box-a; rc=$?
[[ "$rc" == 0 ]] && pass "3. CONTROL box-a in the map -> cordoned" || fail "3. CONTROL rc=$rc"

[[ "$fails" == 0 ]] && echo "jq-e-empty-input: 0 failure(s)" || { echo "jq-e-empty-input: $fails failure(s)"; exit 1; }
