#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_smoke_ergo (spec 201 section 9.2, row B8, SPL-7629), hermetic: a
#          temp agent home and cnf, do_install_opencode with an npm stub that
#          lays down an opencode stub playing Bedrock: it answers "ok" only for
#          the model global.amazon.ergo-1.0 with the canary key in its env,
#          else a Bedrock-style error. No network, no real key.
#   1. the right model and the key: exit 0, prints the model and the answer;
#      ONE `opencode run <prompt>` call, the key in its env, not in its argv
#   2. CONTROL: a wrong model id (cnf + config) FAILS (exit 1) with the
#      CLI's error line; a config whose model is not the cnf one is refused
#      before any call (exit 3)
#   3. CONTROLS: no key file, no binary: exit 3, named, no call; an answer
#      without ok and a CLI exit != 0: exit 1
#   3b. CONTROL: a key file with no key line: exit 3, no call
#   4. the key value is in no output; a stub that echoes the key back has it
#      cut out (CONTROL: the check catches a planted echo); so do stubs that
#      print it URL-encoded, JSON-escaped or as a 20-character prefix: no run
#      of 8 key characters is left (CONTROL: the raw stub output has them)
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
KEY="ABSKcanarySm0ke${RANDOM}${RANDOM}+/Zq="
MODEL="global.amazon.ergo-1.0"
MARK=".config/opencode/ergo-bedrock.env"
B="$T/bin"; H="$T/agent-home"; mkdir -p "$B" "$H" "$T/spool"
: >"$T/calls.log"; : >"$T/mode"

# the opencode stub: --version; `run <prompt>` answers like Bedrock behind
# OpenCode: the config's model must be amazon-ergo/<MODEL> and the key set.
# $T/mode switches it: echo-key (prints the key back), mute (no ok), crash.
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
[[ $rc -eq 0 ]] && grep -qx "model amazon-ergo/$MODEL" "$T/o" && grep -qx "answer ok" "$T/o" && [[ "$(runs)" == 1 ]] &&
  pass "1: the cnf model + the key: exit 0, prints the model and the answer, one opencode run" || fail "1: smoke (rc=$rc runs=$(runs)): $(cat "$T/o")"
grep -q "^opencode run Reply with the single word: ok key-in-env=yes cwd=/" "$T/calls.log" && ! grep -qF "$KEY" "$T/calls.log" &&
  ! grep "^opencode run" "$T/calls.log" | grep "cwd=$APP_ROOT" >/dev/null &&
  pass "1: the key reached opencode's env, never its argv; it ran outside the repo" || fail "1: call: $(grep '^opencode run' "$T/calls.log")"

# --- 2. a wrong model id ------------------------------------------------------------------------------
cnf "global.amazon.ergo-9.9"; oc do_install_opencode DRY_RUN=0 || fail "2: reinstall: $(cat "$T/o")"
n0="$(runs)"; oc do_smoke_ergo; rc=$?; outs+=("$T/o.2"); cp "$T/o" "$T/o.2"
[[ $rc -eq 1 && "$(runs)" == $((n0 + 1)) ]] && grep -qx "error Error: 400 ValidationException: The provided model identifier is invalid." "$T/o" &&
  grep -q 'FAIL Ergo smoke test' "$T/o" && ! grep -q '^answer' "$T/o" &&
  pass "2: CONTROL: a wrong model id (cnf + config) FAILS (exit 1) with the CLI's error line" || fail "2: wrong model (rc=$rc): $(cat "$T/o")"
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
[[ $rc -eq 1 ]] && grep -q 'no ok in the answer' "$T/o" && pass "3: CONTROL: an answer without ok fails (exit 1)" || fail "3: mute (rc=$rc): $(cat "$T/o")"
echo crash >"$T/mode"; oc do_smoke_ergo; rc=$?
[[ $rc -eq 1 ]] && grep -qx 'error Error: 500 InternalServerException' "$T/o" && pass "3: CONTROL: a CLI exit != 0 fails (exit 1), its error printed" ||
  fail "3: crash (rc=$rc): $(cat "$T/o")"

# --- 4. the key in no output ----------------------------------------------------------------------------
echo echo-key >"$T/mode"; oc do_smoke_ergo; rc=$?; outs+=("$T/o.4"); cp "$T/o" "$T/o.4"
[[ $rc -eq 0 ]] && grep -qx 'answer ok (token <key>)' "$T/o" && pass "4: a CLI that prints the key back has it cut out" || fail "4: echo-key (rc=$rc): $(cat "$T/o")"
: >"$T/mode"
hits() { cat "$@" | grep -cF -e "$KEY" -e "${KEY:0:12}"; }
[[ "$(hits "${outs[@]}")" == 0 ]] && pass "4: a grep for the fed key (whole, head) in all smoke output finds 0 (n=${#outs[@]} runs)" ||
  fail "4: leaked: $(hits "${outs[@]}") lines"
{ cat "$T/o.1"; echo "x ${KEY:0:12}"; } >"$T/o.planted"
[[ "$(hits "$T/o.planted")" != 0 ]] && pass "4: CONTROL: the grep catches a planted key prefix" || fail "4: CONTROL: the planted prefix was NOT caught"
# run8 <file>...: 0 when some run of 8 key characters is in the files
run8() { local i; for ((i = 0; i + 8 <= ${#KEY}; i++)); do grep -qF -- "${KEY:i:8}" "$@" && return 0; done; return 1; }
for m in urlenc json prefix; do
  echo "$m" >"$T/mode"; oc do_smoke_ergo; rc=$?
  echo "$m" >"$T/mode"; AWS_BEARER_TOKEN_BEDROCK="$KEY" STUB_LOG=/dev/null HOME="$H" "$H/.local/bin/opencode" run x >"$T/raw" 2>&1
  [[ $rc -eq 0 ]] && grep -q '^answer ok .*<key>' "$T/o" && ! run8 "$T/o" &&
    pass "4: a CLI that prints the key $m has every run of 8 key characters cut out" || fail "4: $m (rc=$rc): $(cat "$T/o")"
  run8 "$T/raw" && pass "4: CONTROL: the raw $m stub output has runs of 8 key characters" || fail "4: CONTROL: raw $m has none: $(cat "$T/raw")"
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
