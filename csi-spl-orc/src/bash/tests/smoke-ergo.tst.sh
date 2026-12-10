#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_smoke_ergo (spec 201 section 9.2, row B8, SPL-7629), hermetic: a
#          temp agent home and cnf, do_install_opencode with an npm stub that
#          lays down an opencode stub playing Bedrock: it answers "ok" only for
#          the model global.amazon.ergo-1.0 with the canary key in its env,
#          else a Bedrock-style error. No network, no real key.
#   1. the right model and the key: exit 0, prints "model: ..." and "answer: ok";
#      ONE `opencode run <prompt>` call, the key in its env, not in its argv
#   2. CONTROL: a wrong model id (cnf + config) FAILS (exit 1) with the
#      fixed line "error: ValidationException (http 400)"; a config whose model is not the cnf one is refused
#      before any call (exit 3)
#   3. CONTROLS: no key file, no binary: exit 3, named, no call; an answer
#      without ok and a CLI exit != 0: exit 1
#   3b. CONTROL: a key file with no key line: exit 3, no call
#   4. the key value is in no output. Allow-list: every line the action prints
#      is one of the fixed lines, each fixed line appears for its case (a
#      throttle, an unknown error, a timeout), and stubs that print the key
#      back whole, URL-encoded, JSON-escaped, as a prefix, in base64 or split
#      over two lines leave 0 key-derived bytes: no run of 6 key characters in
#      the output nor in the base64 decode of any of its tokens (CONTROL: the
#      raw stub output fails that check). A CLI exit 3 with a text starting
#      "precondition" (base64 + hex of the key) is not the action's own
#      precondition: "crashed (rc 1)", 0 key-derived bytes (hex decode too).
#      Second layer: the runner alone cuts
#      every run of 8 key characters (CONTROL: the raw stub output has them)
#   6. the key is in opencode's env only: env probes on timeout and rm (the
#      runner's cleanup) see no key (CONTROL: the probe sees a planted one)
#   5. the help names the owner's AWS steps (spec 201 section 8)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }
export IN_ORC_RUN="install-agy-cli install-opencode set-ergo-key smoke-ergo"

ME="$(id -un)"
unset AWS_BEARER_TOKEN_BEDROCK
# random letters: a fixed key could match the action's own words by chance
k="$(head -c 600 /dev/urandom | tr -dc 'A-Za-z')"; KEY="ABSK${k:0:24}+/Zq="; unset k
MODEL="global.amazon.ergo-1.0"
MARK=".config/opencode/ergo-bedrock.env"
B="$T/bin"; H="$T/agent-home"; mkdir -p "$B" "$H" "$T/spool"
: >"$T/calls.log"; : >"$T/mode"

# the opencode stub: --version; `run <prompt>` answers like Bedrock behind
# OpenCode: the config's model must be amazon-ergo/<MODEL> and the key set.
# $T/mode switches it: echo-key (prints the key back) and its encodings,
# mute (no ok), crash, throttle, weird (an unknown error), slow.
cat >"$T/opencode.tpl" <<EOF
#!/usr/bin/env bash
echo "opencode \$* key-in-env=\${AWS_BEARER_TOKEN_BEDROCK:+yes} cwd=\$PWD" >>"\$STUB_LOG"
[[ "\$1" == --version ]] && { echo "@VER@"; exit 0; }
[[ "\$1" == run ]] || exit 9
m="\$(yq -r .model "\$HOME/.config/opencode/opencode.json")"
[[ "\$AWS_BEARER_TOKEN_BEDROCK" == "$KEY" ]] || { echo "Error: 403 AccessDeniedException: invalid bearer token"; exit 1; }
[[ "\$m" == "amazon-ergo/$MODEL" ]] || { echo "Error: 400 ValidationException: The provided model identifier is invalid."; exit 1; }
case "\$(cat "$T/mode")" in
  echo-key) echo "ok (token \$AWS_BEARER_TOKEN_BEDROCK)" ;;
  urlenc) echo "ok (token \$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | sed 's,+,%2B,g; s,/,%2F,g; s,=,%3D,g'))" ;;
  json) echo "ok {token: \$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | sed 's,/,\\\\/,g')}" ;;
  prefix) echo "ok (token \${AWS_BEARER_TOKEN_BEDROCK:0:20}...)" ;;
  base64) echo "ok (token \$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | base64 -w0))" ;;
  split) echo "ok (token \${AWS_BEARER_TOKEN_BEDROCK:0:15}"; echo "\${AWS_BEARER_TOKEN_BEDROCK:15})" ;;
  throttle) echo "Error: 429 ThrottlingException: Too many requests, token \$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | base64 -w0)"; exit 1 ;;
  weird) echo "panic: bad token +403/\$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | base64 -w0)"; exit 2 ;;
  precond) echo "precondition \$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | base64 -w0) hex=\$(printf %s "\$AWS_BEARER_TOKEN_BEDROCK" | od -An -tx1 | tr -d ' \\n')"; exit 3 ;;
  precondraw) echo "precondition \$AWS_BEARER_TOKEN_BEDROCK"; exit 3 ;;
  slow) sleep 5; echo ok ;;
  mute) echo "I cannot comply." ;;
  crash) echo "Error: 500 InternalServerException"; exit 1 ;;
  *) echo "ok" ;;
esac
EOF
cat >"$B/npm" <<EOF
#!/usr/bin/env bash
if [[ "\$1 \$2" == "install --prefix" && "\$4 \$5" == "-g @opencode/cli@"* ]]; then
  mkdir -p "\$3/bin"; sed "s/@VER@/\${5##*@}/" "$T/opencode.tpl" >"\$3/bin/opencode"; chmod +x "\$3/bin/opencode"
fi
EOF
chmod +x "$B/npm"
# env probes: timeout and rm log whether the key is in their env, then run the real one
mkdir -p "$T/stub"
for b in timeout rm; do
  printf '#!/bin/bash\necho "envprobe %s key=${AWS_BEARER_TOKEN_BEDROCK:+yes}" >>"$STUB_LOG"\nexec /usr/bin/%s "$@"\n' "$b" "$b" >"$T/stub/$b"
  chmod +x "$T/stub/$b"
done
# cnf [model]
cnf() {
  printf 'env:\n  box:\n    opencode:\n      version: 2.4.5\n      schema: https://opencode.ai/config.json\n      bedrock:\n        provider_id: amazon-ergo\n        region: us-west-2\n        base_url: https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1\n        model: %s\n        key_env: AWS_BEARER_TOKEN_BEDROCK\n    agent_split:\n      auth_marker:\n        ergo: %s\n' \
    "${1:-$MODEL}" "$MARK" >"$T/cnf.yaml"
}
cnf
# oc <action> [VAR=value]...: an action as the hermetic agent, no key in its env; output in $T/o
oc() {
  local a="$1"; shift
  PATH="/usr/local/bin:/usr/bin:/bin" in_orc SPOOL_ROOT="$T/spool" SPOOL_AGENT_USER="$ME" OPENCODE_AGENT_HOME="$H" \
    OPENCODE_CNF="$T/cnf.yaml" OPENCODE_NPM="$B/npm" SNIPPET="$a" "$@" >"$T/o" 2>&1
}
runs() { grep -c '^opencode run ' "$T/calls.log"; }
outs=()
oc do_install_opencode DRY_RUN=0 || fail "setup: install: $(cat "$T/o")"
printf '%s\n' "$KEY" >"$T/key"
oc do_set_ergo_key ERGO_KEY_STDIN=1 <"$T/key" || fail "setup: set key: $(cat "$T/o")"

# --- 1. the right model -------------------------------------------------------------------------------
oc do_smoke_ergo; rc=$?; cp "$T/o" "$T/o.1"; outs+=("$T/o.1")
[[ $rc -eq 0 ]] && grep -qx "model: amazon-ergo/$MODEL" "$T/o" && grep -qx "answer: ok" "$T/o" && [[ "$(runs)" == 1 ]] &&
  pass "1: the cnf model + the key: exit 0, prints the model and the answer, one opencode run" || fail "1: smoke (rc=$rc runs=$(runs)): $(cat "$T/o")"
grep -q "^opencode run Reply with the single word: ok key-in-env=yes cwd=/" "$T/calls.log" && ! grep -qF "$KEY" "$T/calls.log" &&
  ! grep "^opencode run" "$T/calls.log" | grep "cwd=$APP_ROOT" >/dev/null &&
  pass "1: the key reached opencode's env, never its argv; it ran outside the repo" || fail "1: call: $(grep '^opencode run' "$T/calls.log")"

# --- 2. a wrong model id ------------------------------------------------------------------------------
cnf "global.amazon.ergo-9.9"; oc do_install_opencode DRY_RUN=0 || fail "2: reinstall: $(cat "$T/o")"
n0="$(runs)"; oc do_smoke_ergo; rc=$?; outs+=("$T/o.2"); cp "$T/o" "$T/o.2"
[[ $rc -eq 1 && "$(runs)" == $((n0 + 1)) ]] && grep -qx "error: ValidationException (http 400)" "$T/o" &&
  grep -q 'FAIL Ergo smoke test' "$T/o" && ! grep -q '^answer' "$T/o" &&
  pass "2: CONTROL: a wrong model id (cnf + config) FAILS (exit 1): error: ValidationException (http 400)" || fail "2: wrong model (rc=$rc): $(cat "$T/o")"
cnf; n0="$(runs)"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 3 && "$(runs)" == "$n0" ]] && grep -q "names the model 'amazon-ergo/global.amazon.ergo-9.9', the cnf says amazon-ergo/$MODEL" "$T/o" &&
  pass "2: CONTROL: a config off the cnf model is refused before any call (exit 3)" || fail "2: mismatch (rc=$rc): $(cat "$T/o")"
oc do_install_opencode DRY_RUN=0 || fail "2: reinstall: $(cat "$T/o")"

# --- 3. preconditions and bad answers -------------------------------------------------------------------
mv "$H/$MARK" "$T/keyfile.bak"; n0="$(runs)"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 3 && "$(runs)" == "$n0" ]] && grep -q 'no key on this box yet' "$T/o" && grep -q do_set_ergo_key "$T/o" &&
  pass "3: CONTROL: no key file: exit 3, names do_set_ergo_key, no call" || fail "3: no key (rc=$rc): $(cat "$T/o")"
mv "$T/keyfile.bak" "$H/$MARK"; mv "$H/.local/bin/opencode" "$T/oc.bak"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 3 ]] && grep -q 'no opencode for' "$T/o" && pass "3: CONTROL: no binary: exit 3, named" || fail "3: no bin (rc=$rc): $(cat "$T/o")"
mv "$T/oc.bak" "$H/.local/bin/opencode"
cp "$H/$MARK" "$T/keyfile.bak"; echo "OTHER_VAR=x" >"$H/$MARK"; n0="$(runs)"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 3 && "$(runs)" == "$n0" ]] && grep -q 'holds no AWS_BEARER_TOKEN_BEDROCK= line' "$T/o" && grep -q do_set_ergo_key "$T/o" &&
  pass "3: CONTROL: a key file with no key line: exit 3 (a precondition), named, no call" || fail "3: no key line (rc=$rc): $(cat "$T/o")"
mv "$T/keyfile.bak" "$H/$MARK"
echo mute >"$T/mode"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 1 ]] && grep -q 'no ok in the answer' "$T/o" && grep -qx 'answer: not ok' "$T/o" && pass "3: CONTROL: an answer without ok fails (exit 1)" || fail "3: mute (rc=$rc): $(cat "$T/o")"
echo crash >"$T/mode"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 1 ]] && grep -qx 'error: InternalServerException (http 500)' "$T/o" && pass "3: CONTROL: a CLI exit != 0 fails (exit 1): error: InternalServerException (http 500)" ||
  fail "3: crash (rc=$rc): $(cat "$T/o")"

# --- 4. the key in no output ----------------------------------------------------------------------------
# allowed <file>: every line is a fixed line of the action or a do_log line of it
allowed() {
  ! grep -vxE "model: amazon-ergo/$MODEL|answer: (ok|not ok)|error: [A-Za-z]+Exception( \(http [45][0-9]{2}\))?|error: http [45][0-9]{2}|timed out|crashed \(rc [0-9]+\)|(OK|FAIL) Ergo .*" "$1" >/dev/null
}
# leak6 <file>: 0 when a run of 6 key characters is in the file or in the base64
# decode of one of its tokens, decoded from each of its first 4 offsets (a copy
# glued to other base64-alphabet characters, e.g. "+403/<base64>"), or in the
# hex decode of a hex token
leak6() {
  local t i o
  { cat "$1"; tr -c 'A-Za-z0-9+/=' '\n' <"$1" | while read -r t; do
      for o in 0 1 2 3; do (( ${#t} - o >= 8 )) && printf '%s' "${t:o}" | base64 -d 2>/dev/null; echo; done
    done
    grep -oE '[0-9a-fA-F]{12,}' "$1" | while read -r t; do printf '%s' "${t:0:$(( ${#t} / 2 * 2 ))}" | perl -ne 'print pack("H*", $_)'; echo; done; } >"$T/dec"
  for ((i = 0; i + 6 <= ${#KEY}; i++)); do grep -aqF -- "${KEY:i:6}" "$T/dec" && return 0; done; return 1
}
# raw <mode>: the stub's own output for a mode, the key in its env
raw() { echo "$1" >"$T/mode"; AWS_BEARER_TOKEN_BEDROCK="$KEY" STUB_LOG=/dev/null HOME="$H" "$H/.local/bin/opencode" run x >"$T/raw" 2>&1; }
declare -A want=([echo-key]='answer: ok' [urlenc]='answer: ok' [json]='answer: ok' [prefix]='answer: ok' [base64]='answer: ok' [split]='answer: ok'
  [throttle]='error: ThrottlingException (http 429)' [weird]='crashed (rc 2)' [precond]='crashed (rc 1)' [precondraw]='crashed (rc 1)')
for m in echo-key urlenc json prefix base64 split throttle weird precond precondraw; do
  echo "$m" >"$T/mode"; oc do_smoke_ergo; rc=$?; cp "$T/o" "$T/o.4.$m"; outs+=("$T/o.4.$m")
  [[ "${want[$m]}" == 'answer: ok' ]] && w=0 || w=1
  [[ $rc -eq $w ]] && grep -qxF "${want[$m]}" "$T/o" && allowed "$T/o" && ! leak6 "$T/o" &&
    pass "4: a CLI that prints the key ($m): only fixed lines, '${want[$m]}', 0 key-derived bytes (raw + base64 decode)" || fail "4: $m (rc=$rc): $(cat "$T/o")"
  raw "$m"; leak6 "$T/raw" && pass "4: CONTROL: the raw $m stub output fails the key-derived check" || fail "4: CONTROL: raw $m passes: $(cat "$T/raw")"
done
echo slow >"$T/mode"; oc do_smoke_ergo ERGO_SMOKE_TIMEOUT=1; rc=$?
[[ $rc -eq 1 ]] && grep -qx 'timed out' "$T/o" && allowed "$T/o" && pass "4: a hung CLI: exit 1, 'timed out'" || fail "4: slow (rc=$rc): $(cat "$T/o")"
: >"$T/mode"
{ cat "$T/o.1"; echo "x ${KEY:3:7}"; } >"$T/o.planted"
! allowed "$T/o.planted" && leak6 "$T/o.planted" && pass "4: CONTROL: the checks catch a planted line with 7 key characters" || fail "4: CONTROL: the planted line was NOT caught"
printf 'x hex=%s\n' "$(printf %s "$KEY" | od -An -tx1 | tr -d ' \n')" >"$T/o.hex"
leak6 "$T/o.hex" && pass "4: CONTROL: the check catches a hex-only copy of the key" || fail "4: CONTROL: a hex copy was NOT caught"
hits() { cat "$@" | grep -cF -e "$KEY" -e "${KEY:0:12}"; }
[[ "$(hits "${outs[@]}")" == 0 ]] && pass "4: a grep for the fed key (whole, head) in all smoke output finds 0 (n=${#outs[@]} runs)" ||
  fail "4: leaked: $(hits "${outs[@]}") lines"
# second layer: the runner alone (before the judge) cuts every run of 8 key characters
run8() { local i; for ((i = 0; i + 8 <= ${#KEY}; i++)); do grep -qF -- "${KEY:i:8}" "$@" && return 0; done; return 1; }
# shellcheck source=../run/smoke-ergo.func.sh
source "$PROJ_ROOT/src/bash/run/smoke-ergo.func.sh"
for m in echo-key urlenc json prefix split; do
  echo "$m" >"$T/mode"
  ( cd "$T" && HOME="$H" STUB_LOG=/dev/null PATH="/usr/local/bin:/usr/bin:/bin" bash -c "$(spl_ergo_smoke_script)" smoke-ergo \
    "$H/.local/bin/opencode" "$H/$MARK" AWS_BEARER_TOKEN_BEDROCK 30 ) >"$T/o.r" 2>&1; rc=$?
  raw "$m"
  [[ $rc -eq 0 ]] && grep -q '<key>' "$T/o.r" && ! run8 "$T/o.r" && run8 "$T/raw" &&
    pass "4: second layer: the runner cuts every run of 8 key characters ($m; CONTROL: the raw output has them)" || fail "4: runner $m (rc=$rc): $(cat "$T/o.r")"
done
: >"$T/mode"

# --- 5. the help --------------------------------------------------------------------------------------
src="$PROJ_ROOT/src/bash/run/smoke-ergo.func.sh"
grep -q "PRECONDITION: the owner's AWS steps (spec 201 section 8" "$src" && grep -q 'IAM invoke policy' "$src" &&
  pass "5: the action help names the owner's AWS steps of spec 201 section 8" || fail "5: help"

# --- 6. the key in opencode's env only ------------------------------------------------------------------
: >"$T/calls.log"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 0 ]] && grep -q 'key-in-env=yes' "$T/calls.log" && grep -qx 'envprobe timeout key=' "$T/calls.log" &&
  grep -qx 'envprobe rm key=' "$T/calls.log" && ! grep -q '^envprobe .*key=yes' "$T/calls.log" &&
  pass "6: the key is in opencode's env, not in the env of timeout or the cleanup rm" || fail "6: env (rc=$rc): $(grep -E '^(envprobe|opencode run)' "$T/calls.log")"
AWS_BEARER_TOKEN_BEDROCK=planted STUB_LOG="$T/probe.log" "$T/stub/timeout" 5 true
grep -qx 'envprobe timeout key=yes' "$T/probe.log" && pass "6: CONTROL: the probe sees a key planted in the env" || fail "6: CONTROL: probe blind"

echo "---"; [[ $fails -eq 0 ]] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
