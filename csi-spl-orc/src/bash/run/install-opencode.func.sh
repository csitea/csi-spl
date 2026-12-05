#!/bin/bash
#------------------------------------------------------------------------------
# @description Install the OpenCode CLI for the box's AGENT user, the binary of
# @description the Amazon Ergo vendor (spec 161, SPL-7319; owner HUM-10, t1
# @description 09282de1): EXACTLY the cnf pin env.box.opencode.version of the
# @description npm package @opencode/cli (never latest) into the agent's
# @description ~/.local, as the agent user (never the human user); an opencode
# @description already at the pin is not reinstalled. Install method and binary
# @description name: https://opencode.ai/docs/ (npm install -g @opencode/cli,
# @description binary opencode). Then the agent's
# @description ~/.config/opencode/opencode.json (600 in 700), schema
# @description https://opencode.ai/docs/config/ and
# @description https://opencode.ai/docs/providers/ (section Custom): one
# @description openai-compatible provider env.box.opencode.bedrock.provider_id
# @description at bedrock.base_url with model bedrock.model, its credential
# @description named by "env": [bedrock.key_env] only, never a value; update
# @description "disable" (the cnf pin updates it), share "disabled". A config
# @description that holds a literal key is refused (exit 5). npm and opencode
# @description never run with the key in their env. Off until the owner's key
# @description is on the box: do_check_opencode_ready. No Bedrock session is
# @description started. DRY_RUN=1 (the DEFAULT) prints the plan, changes nothing.
# @param DRY_RUN (optional) - 1 prints the plan, changes nothing (default 1); 0 installs
# @param SPOOL_AGENT_USER (optional) - the agent user, default from $SPOOL_ROOT/box.env
# @param OPENCODE_AGENT_HOME (optional) - the agent home, default its passwd entry
# @param OPENCODE_CNF (optional) - default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @param OPENCODE_NPM (optional, tests) - the npm to run, default npm on PATH
# @example ./run -a do_install_opencode
# @example DRY_RUN=0 ./run -a do_install_opencode
#------------------------------------------------------------------------------
do_install_opencode() {
  # shellcheck disable=SC2034 # inst is set by _spl_agent_cli_prep, unused here
  local inst="" cnf="" pin="" agent="" home="" dry=() oc_pid="" oc_url="" oc_model="" oc_key="" oc_schema=""
  _spl_opencode_prep || return $?
  local prefix="$home/.local" npm="${OPENCODE_NPM:-npm}" cfg="$home/.config/opencode/opencode.json" cur=""
  local cmd=("$npm" install --prefix "$prefix" -g "@opencode/cli@$pin")
  do_log "INFO @opencode/cli $pin (cnf ${cnf#"$APP_PATH"/}) for the agent user $agent ($home)${dry:+, DRY RUN}"
  cur="$(_spl_opencode_version "$prefix/bin/opencode")"
  if (( ${#dry[@]} )); then
    [[ "$cur" == "$pin" ]] && do_log "INFO would: nothing, $prefix/bin/opencode is at the pin $pin" ||
      do_log "INFO would: ${cmd[*]}${cur:+ (replacing $cur)}"
    do_log "INFO would: write $cfg (provider $oc_pid, model $oc_pid/$oc_model, key from \$$oc_key)"
    do_log "OK dry run: nothing installed (DRY_RUN=0 installs)"; return 0
  fi
  if [[ "$cur" == "$pin" ]]; then do_log "INFO $prefix/bin/opencode is at the pin $pin: not reinstalled"
  else
    _spl_agent_cli_exec "$agent" "$home" -- env -u "$oc_key" "${cmd[@]}" >&2 || {
      do_log "FAIL ${cmd[*]} failed"; return 3; }
    cur="$(_spl_opencode_version "$prefix/bin/opencode")"
  fi
  [[ "$cur" == "$pin" ]] || { do_log "FAIL opencode --version as $agent reads '${cur:-nothing}', not the pin $pin"; return 4; }
  _spl_opencode_write_config "$cfg" || return $?
  do_log "OK opencode $cur for $agent ($prefix/bin/opencode), config $cfg; off until \$$oc_key is set: do_check_opencode_ready"
}

# _spl_opencode_prep: the agent-cli prep (pin, DRY_RUN, agent, home) plus the
# cnf bedrock block; sets the caller's oc_pid, oc_url, oc_model, oc_key and
# oc_schema. A missing or malformed value is exit 2, before anything runs.
_spl_opencode_prep() {
  # shellcheck source=install-agy-cli.func.sh
  declare -F _spl_agent_cli_prep >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/install-agy-cli.func.sh" || return 1
  _spl_agent_cli_prep opencode "" "one pinned X.Y.Z" 1 "" "${OPENCODE_CNF:-}" "${OPENCODE_AGENT_HOME:-}" || return $?
  local region
  oc_pid="$(yq -r '.env.box.opencode.bedrock.provider_id // ""' "$cnf")"
  oc_url="$(yq -r '.env.box.opencode.bedrock.base_url // ""' "$cnf")"
  oc_model="$(yq -r '.env.box.opencode.bedrock.model // ""' "$cnf")"
  oc_key="$(yq -r '.env.box.opencode.bedrock.key_env // ""' "$cnf")"
  oc_schema="$(yq -r '.env.box.opencode.schema // ""' "$cnf")"
  region="$(yq -r '.env.box.opencode.bedrock.region // ""' "$cnf")"
  [[ "$oc_pid" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { do_log "FATAL cnf env.box.opencode.bedrock.provider_id '$oc_pid' is not [a-z0-9-]"; return 2; }
  [[ "$oc_model" =~ ^[A-Za-z0-9][A-Za-z0-9._:-]*$ ]] || { do_log "FATAL cnf env.box.opencode.bedrock.model '$oc_model' is not a model id"; return 2; }
  [[ "$oc_key" =~ ^[A-Z][A-Z0-9_]*$ ]] || { do_log "FATAL cnf env.box.opencode.bedrock.key_env must name an env var, got '$oc_key'"; return 2; }
  [[ "$oc_schema" =~ ^https://[^[:space:]\"]+$ ]] || { do_log "FATAL cnf env.box.opencode.schema '$oc_schema' is not an https URL"; return 2; }
  [[ "$oc_url" =~ ^https://[^[:space:]\"]+$ ]] || { do_log "FATAL cnf env.box.opencode.bedrock.base_url '$oc_url' is not an https URL"; return 2; }
  [[ -n "$region" && "$oc_url" == *".$region."* ]] || {
    do_log "FATAL cnf env.box.opencode.bedrock.base_url $oc_url is not in bedrock.region '$region'"; return 2; }
}

# _spl_opencode_version <bin>: the X.Y.Z that `<bin> --version` prints, run as
# the agent without the key in its env; empty when there is no such binary.
_spl_opencode_version() {
  [[ -x "$1" ]] || return 0
  _spl_agent_cli_exec "$agent" "$home" -- env -u "$oc_key" "$1" --version 2>/dev/null |
    sed -n '1s/^[^0-9]*\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\).*/\1/p'
}

# _spl_opencode_config: the agent's opencode.json on stdout, built by yq from
# the cnf values; the provider's credential is the env var NAME only.
_spl_opencode_config() {
  OC_SCHEMA="$oc_schema" OC_PID="$oc_pid" OC_URL="$oc_url" OC_MODEL="$oc_model" OC_KEY="$oc_key" yq -n -o json '
    ."$schema" = strenv(OC_SCHEMA) | .update = "disable" | .share = "disabled" |
    .model = strenv(OC_PID) + "/" + strenv(OC_MODEL) |
    .providers[strenv(OC_PID)] = {
      "name": "Amazon Ergo (Bedrock)", "env": [strenv(OC_KEY)],
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {"baseURL": strenv(OC_URL)},
      "models": {strenv(OC_MODEL): {"name": strenv(OC_MODEL)}}}'
}

# _spl_opencode_config_check <file>: refuses (exit 5) a config that holds a
# literal key: an apiKey (or any *key / *token setting) that is not an
# {env:VAR} reference, or the value of $oc_key itself. Names the file, never
# the value.
_spl_opencode_config_check() {
  local f="$1" val="${!oc_key:-}" lit
  lit="$(yq -r '[.. | select(tag == "!!map") | to_entries[] |
    select((.key | test("(?i)(key|token|secret)$")) and (.value | tag == "!!str") and (.value | test("^[{]env:[A-Za-z_][A-Za-z0-9_]*[}]$") | not)) | .key] | join(",")' "$f" 2>/dev/null)"
  [[ -z "$lit" ]] || { do_log "FATAL $f holds a literal key ($lit): only an {env:VAR} reference or \"env\": [\"$oc_key\"] may name it"; return 5; }
  [[ -z "$val" ]] || ! grep -qF -- "$val" "$f" || { do_log "FATAL $f holds the value of \$$oc_key: a config never holds the key"; return 5; }
}

# _spl_opencode_write_config <cfg>: writes the config when it differs, 600 in
# 700, as the agent user; an existing config with a literal key is refused.
_spl_opencode_write_config() {
  local cfg="$1" tmp
  tmp="$(mktemp)" || { do_log "FAIL no temp file"; return 1; }
  _spl_opencode_config >"$tmp" || { rm -f "$tmp"; do_log "FAIL cannot render the opencode config"; return 1; }
  _spl_opencode_config_check "$tmp" || { rm -f "$tmp"; return 5; }
  if [[ -f "$cfg" ]] && ! _spl_opencode_config_check "$cfg"; then rm -f "$tmp"; return 5; fi
  if [[ -f "$cfg" ]] && cmp -s "$tmp" "$cfg"; then rm -f "$tmp"; do_log "INFO $cfg is current: not rewritten"; return 0; fi
  chmod 644 "$tmp"
  _spl_agent_cli_exec "$agent" "$home" -- bash -c 'umask 077 && mkdir -p "$(dirname "$2")" && chmod 700 "$(dirname "$2")" &&
    cat "$1" >"$2.tmp" && chmod 600 "$2.tmp" && mv -f "$2.tmp" "$2"' _ "$tmp" "$cfg" || {
    rm -f "$tmp"; do_log "FAIL cannot write $cfg as $agent"; return 1; }
  rm -f "$tmp"; do_log "INFO $cfg written (provider $oc_pid, model $oc_pid/$oc_model, key from \$$oc_key)"
}
