#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_install_opencode and do_check_opencode_ready (spec 161,
#          SPL-7319), hermetic: a temp agent home, a temp cnf, an npm stub that
#          lays down an opencode stub. No network, no key.
#   1. DRY_RUN is the default: the plan names the npm line with the cnf pin,
#      npm never runs, nothing is written
#   2. DRY_RUN=0: one npm install of @opencode/cli@<pin> into the agent's
#      prefix; opencode.json (600 in 700) holds the cnf base URL, model and
#      "env": [<key_env>], update off, no apiKey and no key value; a re-run
#      at the pin installs and rewrites nothing
#   3. the ready check: no binary, then no key ("no key on this box yet"),
#      then a key in the agent's login env = exactly "opencode ready"; the
#      key value is in no output and no stub log, npm and opencode never ran
#      with it (CONTROL: the leak check catches a planted echo)
#   4. CONTROLS: a cnf pin of latest, empty or absent is refused (exit 2)
#      before npm runs; a base_url outside the cnf region, a key_env that is
#      not a var name are refused (exit 2); a config with a literal apiKey or
#      the key value itself is refused by the install (exit 5) and by the
#      ready check; an opencode off the pin is not ready
#   5. the real cnf: a pinned X.Y.Z, the Bedrock values the brief names
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v yq >/dev/null || { echo "SKIP: no yq"; exit 0; }
export IN_ORC_RUN="install-agy-cli install-opencode check-opencode-ready"

ME="$(id -un)"
unset AWS_BEARER_TOKEN_BEDROCK
PIN=2.4.5
URL="https://bedrock-runtime.us-west-2.amazonaws.com/openai/v1"
MODEL="global.amazon.ergo-1.0"
KEY="canaryBedr0ck${RANDOM}${RANDOM}Z"
B="$T/bin"; mkdir -p "$B" "$T/spool"
: >"$T/calls.log"

# the opencode an npm stub install lays down: --version, and whether the key reached it
cat >"$T/opencode.tpl" <<'EOF'
#!/usr/bin/env bash
echo "opencode $* key-in-env=${AWS_BEARER_TOKEN_BEDROCK:+yes}" >>"$STUB_LOG"
[[ "$1" == --version ]] && echo "@VER@"
EOF
cat >"$B/npm" <<EOF
#!/usr/bin/env bash
echo "npm \$* key-in-env=\${AWS_BEARER_TOKEN_BEDROCK:+yes}" >>"\$STUB_LOG"
if [[ "\$1 \$2" == "install --prefix" && "\$4 \$5" == "-g @opencode/cli@"* ]]; then
  mkdir -p "\$3/bin"; sed "s/@VER@/\${5##*@}/" "$T/opencode.tpl" >"\$3/bin/opencode"; chmod +x "\$3/bin/opencode"
fi
EOF
chmod +x "$B/npm"
# cnf [pin] [base_url] [key_env]
cnf() {
  if [[ "${1:-$PIN}" == none ]]; then printf 'env:\n  box: {}\n'; return; fi >"$T/cnf.yaml"
  printf 'env:\n  box:\n    opencode:\n      version: %s\n      schema: https://opencode.ai/config.json\n      bedrock:\n        provider_id: amazon-ergo\n        region: us-west-2\n        base_url: %s\n        model: %s\n        key_env: %s\n' \
    "${1:-$PIN}" "${2:-$URL}" "$MODEL" "${3:-AWS_BEARER_TOKEN_BEDROCK}" >"$T/cnf.yaml"
}
cnf

H="$T/agent-home"; mkdir -p "$H"
# oc <action> [VAR=value]...: the action as the hermetic agent, no key in the
# env unless the caller passes one; output in $T/o.
oc() {
  local a="$1"; shift
  PATH="$H/.local/bin:/usr/local/bin:/usr/bin:/bin" in_orc SPOOL_ROOT="$T/spool" \
    SPOOL_AGENT_USER="$ME" OPENCODE_AGENT_HOME="$H" OPENCODE_CNF="$T/cnf.yaml" OPENCODE_NPM="$B/npm" \
    SNIPPET="$a" "$@" >"$T/o" 2>&1
}
installs() { grep -c '^npm install' "$T/calls.log"; }
cfg="$H/.config/opencode/opencode.json"
logs=()

# --- 1. DRY_RUN is the default ----------------------------------------------------------------
oc do_install_opencode; rc=$?
[[ $rc -eq 0 && "$(installs)" == 0 && -z "$(ls -A "$H")" ]] &&
  grep -q "would: $B/npm install --prefix $H/.local -g @opencode/cli@$PIN" "$T/o" && grep -q "would: write $cfg" "$T/o" &&
  pass "1: DRY_RUN unset = a dry run: the npm line with the cnf pin $PIN planned, npm never ran, the home is empty" ||
  fail "1: dry default (rc=$rc installs=$(installs)): $(cat "$T/o")"

# --- 2. DRY_RUN=0 ---------------------------------------------------------------------------------
oc do_install_opencode DRY_RUN=0; rc=$?; logs+=("$(cat "$T/o")")
[[ $rc -eq 0 && "$(installs)" == 1 && -x "$H/.local/bin/opencode" ]] &&
  grep -qx "npm install --prefix $H/.local -g @opencode/cli@$PIN key-in-env=" "$T/calls.log" &&
  pass "2: one npm install of @opencode/cli@$PIN (the cnf pin) into the agent's prefix" ||
  fail "2: install (rc=$rc installs=$(installs)): $(tail -n4 "$T/o")"
q() { yq -r "$1" "$cfg" 2>/dev/null; }
[[ "$(q '.providers["amazon-ergo"].settings.baseURL')" == "$URL" && "$(q '.model')" == "amazon-ergo/$MODEL" &&
   "$(q '.providers["amazon-ergo"].env | join(",")')" == AWS_BEARER_TOKEN_BEDROCK &&
   "$(q '.providers["amazon-ergo"].package')" == @opencode/ai/providers/openai-compatible &&
   "$(q '.providers["amazon-ergo"].models | keys | join(",")')" == "$MODEL" && "$(q '.update')" == disable &&
   "$(q '."$schema"')" == https://opencode.ai/config.json ]] &&
  pass "2: opencode.json: the cnf base URL, model and \"env\": [AWS_BEARER_TOKEN_BEDROCK], update off" || fail "2: config: $(cat "$cfg" 2>&1)"
[[ "$(stat -c %a "$cfg") $(stat -c %a "$(dirname "$cfg")")" == "600 700" ]] && ! grep -qi apikey "$cfg" &&
  pass "2: the config is 600 in 700 and holds no apiKey field" || fail "2: mode/apiKey: $(stat -c %a "$cfg") $(grep -i apikey "$cfg")"
sum="$(sha256sum <"$cfg")"; oc do_install_opencode DRY_RUN=0; rc=$?
[[ $rc -eq 0 && "$(installs)" == 1 && "$(sha256sum <"$cfg")" == "$sum" ]] && grep -q "at the pin $PIN: not reinstalled" "$T/o" &&
  grep -q 'is current: not rewritten' "$T/o" && pass "2: a re-run at the pin installs nothing, rewrites nothing" ||
  fail "2: re-run (rc=$rc installs=$(installs)): $(tail -n3 "$T/o")"

# --- 3. the ready check -----------------------------------------------------------------------------
mv "$H/.local/bin/opencode" "$T/oc.bak"; oc do_check_opencode_ready; rc=$?
[[ $rc -eq 3 && "$(cat "$T/o")" == "opencode not ready: no opencode binary for $ME ($H/.local/bin/opencode): DRY_RUN=0 ./run -a do_install_opencode" ]] &&
  pass "3: no binary: not ready (exit 3), one line naming it" || fail "3: no binary (rc=$rc): $(cat "$T/o")"
mv "$T/oc.bak" "$H/.local/bin/opencode"; oc do_check_opencode_ready; rc=$?
[[ $rc -eq 3 && "$(wc -l <"$T/o")" == 1 ]] && grep -qx "opencode not ready: no key on this box yet (\$AWS_BEARER_TOKEN_BEDROCK is not set for $ME)" "$T/o" &&
  pass "3: no key: 'no key on this box yet' (exit 3), one line" || fail "3: no key (rc=$rc): $(cat "$T/o")"
printf 'export AWS_BEARER_TOKEN_BEDROCK=%s\n' "$KEY" >"$H/.bash_profile"
oc do_check_opencode_ready; rc=$?; logs+=("$(cat "$T/o")")
[[ $rc -eq 0 && "$(cat "$T/o")" == "opencode ready" ]] && pass "3: the pinned binary + the key in the agent's login env: exactly 'opencode ready'" ||
  fail "3: ready (rc=$rc): $(cat "$T/o")"
oc do_install_opencode DRY_RUN=0 AWS_BEARER_TOKEN_BEDROCK="$KEY"; rc=$?; logs+=("$(cat "$T/o")")
[[ $rc -eq 0 ]] && pass "3: the install with the key in its env still passes (no literal key written)" || fail "3: install with key (rc=$rc): $(tail -n2 "$T/o")"
no_leak() { ! printf '%s\n' "$@" | grep -F "$KEY" >/dev/null && ! grep -qF "$KEY" "$T/calls.log" "$cfg"; }
no_leak "${logs[@]}" && pass "3: the key value is in no output, no stub log and not in the config" || fail "3: the key leaked"
! grep -qE '^(opencode|npm) .*key-in-env=yes' "$T/calls.log" && grep -q '^opencode --version' "$T/calls.log" &&
  pass "3: npm and opencode never ran with the key in their env" || fail "3: key in env: $(grep key-in-env=yes "$T/calls.log")"
no_leak "${logs[@]}" "planted $KEY" && fail "3: CONTROL: a planted echo was NOT caught" || pass "3: CONTROL: the leak check catches a planted echo"
rm -f "$H/.bash_profile"

# --- 4. controls ------------------------------------------------------------------------------------
n0="$(installs)"; rm -f "$H/.local/bin/opencode"
for p in latest '""' none; do
  cnf "$p"; oc do_install_opencode DRY_RUN=0; rc=$?
  [[ $rc -eq 2 && "$(installs)" == "$n0" ]] && grep -q 'must be one pinned X.Y.Z' "$T/o" &&
    pass "4: CONTROL: cnf pin $p refused (exit 2), npm never ran" || fail "4: pin $p (rc=$rc): $(tail -n2 "$T/o")"
done
cnf "$PIN" "https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1"; oc do_install_opencode DRY_RUN=0; rc=$?
[[ $rc -eq 2 && "$(installs)" == "$n0" ]] && grep -q 'is not in bedrock.region' "$T/o" &&
  pass "4: CONTROL: a base_url outside the cnf region is refused (exit 2)" || fail "4: region (rc=$rc): $(tail -n2 "$T/o")"
cnf "$PIN" "$URL" "$KEY"; oc do_install_opencode DRY_RUN=0; rc=$?
[[ $rc -eq 2 && "$(installs)" == "$n0" ]] && pass "4: CONTROL: a key_env that is not a var name (a value pasted there) is refused (exit 2)" ||
  fail "4: key_env (rc=$rc): $(tail -n2 "$T/o")"
cnf; oc do_install_opencode DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] || fail "4: reinstall (rc=$rc): $(tail -n2 "$T/o")"
yq -i -o json '.providers["amazon-ergo"].settings.apiKey = "ABSKliteral"' "$cfg"
oc do_install_opencode DRY_RUN=0; rc=$?
[[ $rc -eq 5 ]] && grep -q 'holds a literal key (apiKey)' "$T/o" && ! grep -q ABSKliteral "$T/o" && grep -q ABSKliteral "$cfg" &&
  pass "4: CONTROL: a config with a literal apiKey is refused (exit 5), kept, the value not printed" || fail "4: literal apiKey (rc=$rc): $(tail -n2 "$T/o")"
oc do_check_opencode_ready AWS_BEARER_TOKEN_BEDROCK=x; rc=$?
[[ $rc -eq 3 && "$(cat "$T/o")" == "opencode not ready: $cfg holds a literal key" ]] &&
  pass "4: CONTROL: the ready check refuses that config too" || fail "4: ready literal (rc=$rc): $(cat "$T/o")"
yq -i -o json '.providers["amazon-ergo"].settings.apiKey = "{env:AWS_BEARER_TOKEN_BEDROCK}"' "$cfg"
oc do_install_opencode DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && pass "4: an {env:VAR} apiKey reference is not a literal key (control of the control)" || fail "4: env ref (rc=$rc): $(tail -n2 "$T/o")"
yq -i -o json ".providers[\"amazon-ergo\"].headers.X = \"Bearer $KEY\"" "$cfg"
oc do_install_opencode DRY_RUN=0 AWS_BEARER_TOKEN_BEDROCK="$KEY"; rc=$?
[[ $rc -eq 5 ]] && grep -q 'holds the value of $AWS_BEARER_TOKEN_BEDROCK' "$T/o" && ! grep -qF "$KEY" "$T/o" &&
  pass "4: CONTROL: a config holding the key value anywhere is refused (exit 5), the value not printed" || fail "4: key value (rc=$rc): $(tail -n2 "$T/o")"
rm -f "$cfg"; oc do_install_opencode DRY_RUN=0; sed -i 's/^\[\[ "\$1" == --version \]\] && echo .*/[[ "$1" == --version ]] \&\& echo 2.4.4/' "$H/.local/bin/opencode"
oc do_check_opencode_ready AWS_BEARER_TOKEN_BEDROCK=x; rc=$?
[[ $rc -eq 3 ]] && grep -q "is 2.4.4, not the pin $PIN" "$T/o" && pass "4: CONTROL: an opencode off the pin is not ready" || fail "4: off pin (rc=$rc): $(cat "$T/o")"

# --- 5. the real cnf ----------------------------------------------------------------------------------
REAL="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml"
v="$(yq -r '.env.box.opencode.version // ""' "$REAL")"
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && pass "5: the real cnf pins one X.Y.Z ($v)" || fail "5: real pin '$v'"
r="$(yq -r '.env.box.opencode.bedrock | [.base_url, .model, .key_env, .region] | join(" ")' "$REAL")"
[[ "$r" == "$URL $MODEL AWS_BEARER_TOKEN_BEDROCK us-west-2" ]] && pass "5: the real cnf: the brief's endpoint, model, key var and region" || fail "5: real bedrock '$r'"

echo "---"; [[ $fails -eq 0 ]] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
