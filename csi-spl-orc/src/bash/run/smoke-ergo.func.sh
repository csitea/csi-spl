#!/bin/bash
#------------------------------------------------------------------------------
# @description Smoke-test Amazon Ergo on Bedrock through the installed OpenCode
# @description (spec 201 section 9.2, row B8, SPL-7629): ONE
# @description `opencode run "Reply with the single word: ok"` as the AGENT user
# @description in a scratch dir, with the model of its opencode.json, which
# @description must be the cnf env.box.opencode.bedrock provider_id/model
# @description (global.amazon.ergo-1.0, spec section 2). Prints the model and a
# @description short answer; exit 0 only when the answer says ok. Else the
# @description CLI's error lines (e.g. the AWS ThrottlingException,
# @description AccessDeniedException or a 400) and exit 1; exit 3 when a
# @description precondition is missing. The key file of do_set_ergo_key is put
# @description into OpenCode's own env only, never in argv; every line printed
# @description has the key value cut out. One Bedrock call, a few tokens.
# @description PRECONDITION: the owner's AWS steps (spec 201 section 8: account,
# @description Ergo access in us-west-2, the IAM invoke policy, a long-term
# @description Bedrock API key, a budget alarm), DRY_RUN=0 ./run -a
# @description do_install_opencode, then ./run -a do_set_ergo_key.
# @param ERGO_SMOKE_TIMEOUT (optional) - seconds for the one call, default 180
# @param SPOOL_AGENT_USER (optional) - the agent user, default from $SPOOL_ROOT/box.env
# @param OPENCODE_AGENT_HOME (optional) - the agent home, default its passwd entry
# @param OPENCODE_CNF (optional) - default <checkout>/csi-spl-cnf/csi-spl/all.env.yaml
# @example ./run -a do_smoke_ergo
#------------------------------------------------------------------------------
do_smoke_ergo() {
  local xt=0; [[ $- == *x* ]] && xt=1; set +x
  local rc=0; spl_ergo_smoke_main || rc=$?
  (( xt )) && set -x
  return "$rc"
}

spl_ergo_smoke_main() {
  # shellcheck disable=SC2034 # set by _spl_opencode_prep for its helpers
  local inst="" cnf="" pin="" agent="" home="" dry=() oc_pid="" oc_url="" oc_model="" oc_key="" oc_schema=""
  local marker="" out rc=0 to="${ERGO_SMOKE_TIMEOUT:-180}"
  # shellcheck source=install-opencode.func.sh
  declare -F _spl_opencode_prep >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/install-opencode.func.sh" || return 1
  # shellcheck source=set-ergo-key.func.sh
  declare -F spl_ergo_key_marker >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/set-ergo-key.func.sh" || return 1
  DRY_RUN=1 _spl_opencode_prep || return $?
  marker="$(spl_ergo_key_marker)" || return 2
  [[ "$to" =~ ^[1-9][0-9]{0,3}$ ]] || { do_log "FATAL ERGO_SMOKE_TIMEOUT must be 1..9999 seconds, got '$to'"; return 2; }
  spl_ergo_smoke_ready || return 3
  echo "model $oc_pid/$oc_model"
  out="$(_spl_agent_cli_exec "$agent" "$home" -- bash -c "$(spl_ergo_smoke_script)" smoke-ergo \
    "$home/.local/bin/opencode" "$home/$marker" "$oc_key" "$to")" || rc=$?
  spl_ergo_smoke_judge "$rc" "$out"
}

# spl_ergo_smoke_ready: the binary, a config naming the cnf model and the key file;
# each missing one is named with the action that makes it.
spl_ergo_smoke_ready() {
  local bin="$home/.local/bin/opencode" cfg="$home/.config/opencode/opencode.json" m
  [[ -x "$bin" ]] || { do_log "FAIL no opencode for $agent ($bin): DRY_RUN=0 ./run -a do_install_opencode"; return 3; }
  [[ -f "$cfg" ]] || { do_log "FAIL no config $cfg: DRY_RUN=0 ./run -a do_install_opencode"; return 3; }
  m="$(yq -r '.model // ""' "$cfg" 2>/dev/null)"
  [[ "$m" == "$oc_pid/$oc_model" ]] || {
    do_log "FAIL $cfg names the model '${m:-none}', the cnf says $oc_pid/$oc_model: DRY_RUN=0 ./run -a do_install_opencode"; return 3; }
  _spl_agent_cli_exec "$agent" "$home" -- test -s "$home/$marker" ||
    { do_log "FAIL no key on this box yet ($home/$marker): the owner runs ./run -a do_set_ergo_key"; return 3; }
}

# spl_ergo_smoke_judge <rc> <runner output>: pass on exit 0 and an answer with the
# word ok; else the CLI's error lines (or its last lines), exit 1.
spl_ergo_smoke_judge() {
  local rc="$1" out="$2" ans errs
  ans="$(sed -n '/[^[:space:]]/{p;q}' <<<"$out" | cut -c1-200)"
  if (( rc == 0 )) && grep -qiE '(^|[^a-z])ok([^a-z]|$)' <<<"$out"; then
    echo "answer $ans"; do_log "OK Ergo answered through OpenCode ($oc_pid/$oc_model)"; return 0
  fi
  errs="$(grep -iE 'error|exception|denied|throttl|unauthori|forbidden|invalid|(^|[^0-9])(4[0-9][0-9]|5[0-9][0-9])([^0-9]|$)' <<<"$out" | sed -n 1,5p | cut -c1-300)"
  [[ -n "$errs" ]] || errs="$(grep -v '^[[:space:]]*$' <<<"$out" | tail -n3 | cut -c1-300)"
  (( rc == 124 )) && errs="timed out after ${to}s${errs:+; $errs}"
  printf 'error %s\n' "${errs:-opencode exit $rc, no output}"
  do_log "FAIL Ergo smoke test: opencode exit $rc$( (( rc == 0 )) && printf ', no ok in the answer')"
  return 1
}

# The runner, as the agent user in its own $HOME: $1 opencode, $2 the key
# file, $3 the var name, $4 the timeout. The key goes from the file into
# opencode's env (export is a builtin: no argv), the output comes back with
# the key value cut out; the runner's exit is opencode's.
spl_ergo_smoke_script() {
  cat <<'SCRIPT'
set +x; umask 077
k="$(sed -n "s/^$3=//p" "$2" | tail -n1)"
[ -n "$k" ] || { echo "error the key file $2 holds no $3= line: ./run -a do_set_ergo_key"; exit 3; }
d="$(mktemp -d)" || { echo "error no scratch dir"; exit 1; }
cd "$d" || exit 1
export "$3=$k" OPENCODE_DISABLE_CLAUDE_CODE=1
o="$(timeout "$4" "$1" run "Reply with the single word: ok" </dev/null 2>&1)"; rc=$?
cd / && rm -rf "$d"
printf '%s\n' "${o//"$k"/<key>}"
exit "$rc"
SCRIPT
}
