#!/bin/bash
#------------------------------------------------------------------------------
# @description Is the Amazon Ergo vendor's OpenCode usable on this box for the
# @description AGENT user (spec 161, SPL-7319)? Prints exactly `opencode ready`
# @description (exit 0) only when the agent's ~/.local/bin/opencode runs and
# @description reports the cnf pin env.box.opencode.version, its
# @description ~/.config/opencode/opencode.json holds no literal key, AND the
# @description env var env.box.opencode.bedrock.key_env is set in the agent
# @description user's login environment. Otherwise one line
# @description `opencode not ready: <what is missing>` (exit 3), e.g. `no key on
# @description this box yet`. The key is tested for being non-empty only: it is
# @description never printed or logged, not even a prefix. No Bedrock call.
# @param SPOOL_AGENT_USER (optional) - the agent user, default from $SPOOL_ROOT/box.env
# @param OPENCODE_AGENT_HOME (optional) - the agent home, default its passwd entry
# @param OPENCODE_CNF (optional) - default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @example ./run -a do_check_opencode_ready
#------------------------------------------------------------------------------
do_check_opencode_ready() {
  # shellcheck disable=SC2034 # set by _spl_opencode_prep for its helpers
  local inst="" cnf="" pin="" agent="" home="" dry=() oc_pid="" oc_url="" oc_model="" oc_key="" oc_schema="" cur
  # shellcheck source=install-opencode.func.sh
  declare -F _spl_opencode_prep >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/install-opencode.func.sh" || return 1
  DRY_RUN=1 _spl_opencode_prep || return $?
  local bin="$home/.local/bin/opencode" cfg="$home/.config/opencode/opencode.json"
  cur="$(_spl_opencode_version "$bin")"
  [[ -n "$cur" ]] || { echo "opencode not ready: no opencode binary for $agent ($bin): DRY_RUN=0 ./run -a do_install_opencode"; return 3; }
  [[ "$cur" == "$pin" ]] || { echo "opencode not ready: $bin is $cur, not the pin $pin: DRY_RUN=0 ./run -a do_install_opencode"; return 3; }
  [[ -f "$cfg" ]] || { echo "opencode not ready: no config $cfg: DRY_RUN=0 ./run -a do_install_opencode"; return 3; }
  _spl_opencode_config_check "$cfg" >/dev/null 2>&1 || { echo "opencode not ready: $cfg holds a literal key"; return 3; }
  _spl_agent_cli_exec "$agent" "$home" OC_KEY="$oc_key" -- bash -lc '[ -n "${!OC_KEY:-}" ]' >/dev/null 2>&1 ||
    { echo "opencode not ready: no key on this box yet (\$$oc_key is not set for $agent)"; return 3; }
  echo "opencode ready"
}
