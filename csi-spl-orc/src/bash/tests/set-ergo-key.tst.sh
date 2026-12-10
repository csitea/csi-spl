#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_set_ergo_key (spec 201 section 7.1, SPL-7629), hermetic: a temp
#          agent home and a temp cnf. No network, no real key: a canary.
#   1. ERGO_KEY_STDIN=1: the file at the cnf auth marker holds one line
#      AWS_BEARER_TOKEN_BEDROCK=<key> (the last such line of stdin wins), 600
#      in 700, the agent's; a re-run replaces it
#   2. the output names the length, path, mode and owner, and NO byte of the
#      key: a grep for the fed key in all output finds 0 (CONTROL: the check
#      catches a planted echo)
#   3. CONTROLS: a non-tty stdin without ERGO_KEY_STDIN, a short key, a key
#      with a blank, an absent or '..' auth marker are refused, nothing written;
#      ERGO_KEY_STDIN=1 on a tty (it would echo) and inside a fleet agent tmux
#      window (a tmux stub) are refused too, an own shell window is not
#   4. the help names the owner's AWS steps (spec 201 section 8)
#   5. the real cnf: auth_marker.ergo is a relative path outside the repo
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }
export IN_ORC_RUN="install-agy-cli install-opencode set-ergo-key"

ME="$(id -un)"
unset AWS_BEARER_TOKEN_BEDROCK TMUX
KEY="ABSKcanaryErg0${RANDOM}${RANDOM}+/Zq="
OLD="ABSKoldErg0${RANDOM}${RANDOM}Zqq"
MARK=".config/opencode/ergo-bedrock.env"
H="$T/agent-home"; mkdir -p "$H" "$T/spool"
# cnf [marker]: a cnf with the Bedrock block and the ergo auth marker
cnf() {
  printf 'env:\n  box:\n    opencode:\n      version: 2.4.5\n      schema: https://opencode.ai/config.json\n      bedrock:\n        provider_id: amazon-ergo\n        region: us-west-2\n        base_url: https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1\n        model: global.amazon.ergo-1.0\n        key_env: AWS_BEARER_TOKEN_BEDROCK\n    agent_split:\n      auth_marker:\n        ergo: %s\n' \
    "${1-$MARK}" >"$T/cnf.yaml"
}
cnf
# sk [VAR=value]...: the action as the hermetic agent, stdin from $T/in; output in $T/o
sk() {
  PATH="/usr/local/bin:/usr/bin:/bin" in_orc SPOOL_ROOT="$T/spool" SPOOL_AGENT_USER="$ME" OPENCODE_AGENT_HOME="$H" \
    OPENCODE_CNF="$T/cnf.yaml" SNIPPET=do_set_ergo_key "$@" <"$T/in" >"$T/o" 2>&1
}
f="$H/$MARK"
outs=()

# --- 1. stdin -------------------------------------------------------------------------------------
printf 'AWS_BEARER_TOKEN_BEDROCK=%s\n# note\nexport AWS_BEARER_TOKEN_BEDROCK="%s"\n' "$OLD" "$KEY" >"$T/in"
sk ERGO_KEY_STDIN=1; rc=$?; outs+=("$T/o.1"); cp "$T/o" "$T/o.1"
[[ $rc -eq 0 && "$(cat "$f" 2>/dev/null)" == "AWS_BEARER_TOKEN_BEDROCK=$KEY" ]] &&
  [[ "$(stat -c '%a %U' "$f") $(stat -c %a "$(dirname "$f")")" == "600 $ME 700" ]] &&
  pass "1: the last AWS_BEARER_TOKEN_BEDROCK= line is the one line of $MARK, 600 in 700, the agent's" || fail "1: stdin (rc=$rc): $(cat "$T/o")"
grep -qx "verify path=$f mode=600 dir_mode=700 owner=$ME length=${#KEY}" "$T/o" && grep -q "key read: length=${#KEY}$" "$T/o" &&
  pass "1: the output names length, path, mode and owner" || fail "1: verify line: $(cat "$T/o")"
printf '%s\n' "$OLD" >"$T/in"; sk ERGO_KEY_STDIN=1; rc=$?; outs+=("$T/o.2"); cp "$T/o" "$T/o.2"
[[ $rc -eq 0 && "$(cat "$f")" == "AWS_BEARER_TOKEN_BEDROCK=$OLD" && "$(find "$(dirname "$f")" -mindepth 1 -maxdepth 1 -name 'ergo*' | wc -l)" == 1 ]] &&
  pass "1: a re-run with a bare key replaces the line; no temp file left" || fail "1: re-run (rc=$rc): $(cat "$T/o"; find "$(dirname "$f")" -mindepth 1)"

# --- 2. no key bytes in any output -----------------------------------------------------------------
hits() { cat "$@" | grep -cF -e "$KEY" -e "$OLD" -e "${KEY:0:12}" -e "${OLD: -8}"; }
[[ "$(hits "${outs[@]}")" == 0 ]] && pass "2: a grep for the fed keys (whole, head, tail) in all output finds 0 (n=${#outs[@]} runs)" ||
  fail "2: leaked: $(hits "${outs[@]}") lines"
{ cat "$T/o.1"; echo "debug ${KEY:0:12}"; } >"$T/o.planted"
[[ "$(hits "$T/o.planted")" != 0 ]] && pass "2: CONTROL: the grep catches a planted key prefix" || fail "2: CONTROL: the planted prefix was NOT caught"

# --- 3. controls -----------------------------------------------------------------------------------
rm -rf "$H/.config"
printf '%s\n' "$KEY" >"$T/in"; sk; rc=$?
[[ $rc -ne 0 && ! -e "$f" ]] && grep -q 'stdin is not a terminal' "$T/o" &&
  pass "3: CONTROL: a non-tty stdin without ERGO_KEY_STDIN is refused, nothing written" || fail "3: no tty (rc=$rc): $(cat "$T/o")"
printf 'short\n' >"$T/in"; sk ERGO_KEY_STDIN=1; rc=$?
[[ $rc -ne 0 && ! -e "$f" ]] && grep -q 'is not 16..4096 characters' "$T/o" &&
  pass "3: CONTROL: a 5-character key is refused, nothing written" || fail "3: short (rc=$rc): $(cat "$T/o")"
printf 'ABSKtwo words here 1234567890\n' >"$T/in"; sk ERGO_KEY_STDIN=1; rc=$?
[[ $rc -ne 0 && ! -e "$f" ]] && ! grep -q 'words here' "$T/o" &&
  pass "3: CONTROL: a key with blanks is refused, nothing written, not echoed" || fail "3: blanks (rc=$rc): $(cat "$T/o")"
printf '%s\n' "$KEY" >"$T/in"
for m in '' '../outside.env' '.config/../../x.env' 'flat.env' '/abs/key.env'; do
  cnf "$m"; sk ERGO_KEY_STDIN=1; rc=$?
  [[ $rc -eq 2 && -z "$(ls -A "$H")" ]] && grep -q 'auth_marker.ergo' "$T/o" &&
    pass "3: CONTROL: auth marker '$m' refused (exit 2), nothing written" || fail "3: marker '$m' (rc=$rc): $(cat "$T/o")"
done
cnf
# W3: ERGO_KEY_STDIN=1 with a terminal on stdin (a pty through script) is refused before any read
export -f in_orc; export T PROJ_ROOT APP_ROOT H ME IN_ORC_RUN
SHELL=/bin/bash timeout 20 script -qec 'PATH="/usr/local/bin:/usr/bin:/bin" in_orc SPOOL_ROOT="$T/spool" SPOOL_AGENT_USER="$ME" \
  OPENCODE_AGENT_HOME="$H" OPENCODE_CNF="$T/cnf.yaml" SNIPPET="[[ -t 0 ]] && echo stdin-is-tty; do_set_ergo_key" ERGO_KEY_STDIN=1 >"$T/o" 2>&1' \
  /dev/null </dev/null >/dev/null 2>&1
[[ ! -e "$f" ]] && grep -q stdin-is-tty "$T/o" && grep -q 'ERGO_KEY_STDIN=1 wants the key piped or redirected' "$T/o" &&
  pass "3: CONTROL: ERGO_KEY_STDIN=1 on a tty is refused (a terminal echoes), nothing written" || fail "3: tty stdin: $(cat "$T/o")"
# W3: the stdin path inside a fleet agent tmux window; a tmux stub names the window ($T/win, FAIL = tmux fails)
mkdir -p "$T/stub"
printf '#!/bin/sh\nw="$(cat "%s/win")"\n[ "$w" = FAIL ] && exit 1\necho "$w"\n' "$T" >"$T/stub/tmux"; chmod +x "$T/stub/tmux"
for w in 'sat: c-279 review' 'c-001' 'FAIL'; do
  echo "$w" >"$T/win"; sk ERGO_KEY_STDIN=1 TMUX="$T/tmux-stub,1,0"; rc=$?
  [[ $rc -ne 0 && ! -e "$f" ]] && grep -q 'fleet agent tmux window' "$T/o" &&
    pass "3: CONTROL: ERGO_KEY_STDIN=1 in tmux window '$w' is refused, nothing written" || fail "3: fleet window '$w' (rc=$rc): $(cat "$T/o")"
done
echo 'my-own-shell' >"$T/win"; sk ERGO_KEY_STDIN=1 TMUX="$T/tmux-stub,1,0"; rc=$?
[[ $rc -eq 0 && -s "$f" ]] && pass "3: ERGO_KEY_STDIN=1 in an own tmux window 'my-own-shell' writes the key" || fail "3: own window (rc=$rc): $(cat "$T/o")"
rm -rf "$H/.config"

# --- 4. the help -----------------------------------------------------------------------------------
src="$PROJ_ROOT/src/bash/run/set-ergo-key.func.sh"
grep -q 'PRECONDITION, the owner.s AWS steps (spec 201 section 8' "$src" && grep -q 'IAM' "$src" && grep -q 'LONG-TERM Bedrock API key' "$src" &&
  grep -q 'Budgets' "$src" && pass "4: the action help names the owner's AWS steps of spec 201 section 8" || fail "4: help"

# --- 5. the real cnf -------------------------------------------------------------------------------
REAL="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
[[ "$(yq -r '.env.box.agent_split.auth_marker.ergo' "$REAL")" == "$MARK" ]] &&
  pass "5: the real cnf: auth_marker.ergo = $MARK" || fail "5: real marker: $(yq -r '.env.box.agent_split.auth_marker.ergo' "$REAL")"

echo "---"; [[ $fails -eq 0 ]] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
