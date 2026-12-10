#!/bin/bash
#------------------------------------------------------------------------------
# @description Smoke-test Amazon Ergo on Bedrock through the installed OpenCode
# @description (spec 201 section 9.2, row B8, SPL-7629): ONE
# @description `opencode run "Reply with the single word: ok"` as the AGENT user
# @description in a scratch dir, with the model of its opencode.json, which
# @description must be the cnf env.box.opencode.bedrock provider_id/model
# @description (global.amazon.ergo-1.0, spec section 2). Prints ONLY fixed
# @description lines, never the CLI's text: "model: <provider>/<model>", then
# @description "answer: ok" (exit 0; the answer itself is not printed),
# @description "answer: not ok", "error: <AWS error class>[ (http <code>)]"
# @description (AccessDeniedException, ThrottlingException,
# @description ValidationException, ... from a fixed list), "error: http
# @description <code>", "timed out" or "crashed (rc N)" (exit 1); exit 3 when a
# @description precondition is missing (binary, config, key file, a key file
# @description with no key line; a fixed line, never the CLI's text, and an
# @description OpenCode exit 3 counts as 1); exit 2 on a bad cnf marker or
# @description ERGO_SMOKE_TIMEOUT. The key file of do_set_ergo_key is read by
# @description the shell that `timeout` starts and exported there only, so it
# @description is in OpenCode's env alone (not timeout's, not the cleanup's),
# @description never in argv. A second layer: the runner cuts the whole key
# @description and any run of 8 or more of its characters out of the CLI text
# @description before the judge reads it. One Bedrock call.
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
  echo "model: $oc_pid/$oc_model"
  out="$(_spl_agent_cli_exec "$agent" "$home" -- bash -c "$(spl_ergo_smoke_script)" smoke-ergo \
    "$home/.local/bin/opencode" "$home/$marker" "$oc_key" "$to")" || rc=$?
  if (( rc == 3 )); then
    do_log "FAIL the key file $home/$marker holds no $oc_key= line: ./run -a do_set_ergo_key"; return 3
  fi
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

# spl_ergo_smoke_judge <rc> <runner output>: an allow-list verdict. Pass on exit
# 0 and an answer with the word ok ("answer: ok"); else one fixed line: the
# first known AWS error class and HTTP code, "timed out", "answer: not ok" or
# "crashed (rc N)", exit 1. Only the fixed words above and 3 digits are printed;
# the code counts only as a word of its own (space, "(" or ":" around it), so
# no digits are taken from inside a token such as a base64 copy of the key.
# The error list: the AWS error classes the judge may name (Bedrock runtime and
# the AWS auth errors); a local, so sourcing this file runs nothing (eager).
spl_ergo_smoke_judge() {
  local rc="$1" out="$2" cls="" code="" c
  local -a aws_errors=(AccessDeniedException ThrottlingException ValidationException
    ResourceNotFoundException ServiceQuotaExceededException ServiceUnavailableException
    InternalServerException ModelTimeoutException ModelNotReadyException ModelErrorException
    ModelStreamErrorException UnrecognizedClientException ExpiredTokenException)
  if (( rc == 0 )) && grep -qiE '(^|[^a-z])ok([^a-z]|$)' <<<"$out"; then
    echo "answer: ok"; do_log "OK Ergo answered through OpenCode ($oc_pid/$oc_model)"; return 0
  fi
  for c in "${aws_errors[@]}"; do
    grep -qw -- "$c" <<<"$out" && { cls="$c"; break; }
  done
  code="$(grep -oE '(^|[[:space:](:])[45][0-9][0-9]([[:space:]):,]|$)' <<<"$out" | grep -oE '[45][0-9][0-9]' | sed -n 1p)"
  if (( rc == 124 )); then echo "timed out"
  elif [[ -n "$cls" ]]; then echo "error: $cls${code:+ (http $code)}"
  elif [[ -n "$code" ]]; then echo "error: http $code"
  elif (( rc == 0 )); then echo "answer: not ok"
  else echo "crashed (rc $rc)"
  fi
  do_log "FAIL Ergo smoke test: opencode exit $rc$( (( rc == 0 )) && printf ', no ok in the answer')"
  return 1
}

# The runner, as the agent user in its own $HOME: $1 opencode, $2 the key
# file, $3 the var name, $4 the timeout. The shell that timeout starts reads
# the file and exports the key, then execs opencode: only opencode's env holds
# it (export is a builtin: no argv). This shell keeps it unexported, to cut
# the whole key and every 8-character run of it out of the output (the second
# layer behind the judge's allow-list); a key file
# with no key line exits 3, and only that: an opencode exit 3 becomes 1, so
# the action's fixed precondition line is never taken for the CLI's text.
spl_ergo_smoke_script() {
  cat <<'SCRIPT'
set +x; umask 077
k="$(sed -n "s/^$3=//p" "$2" | tail -n1)"
[ -n "$k" ] || exit 3
d="$(mktemp -d)" || { echo "error no scratch dir"; exit 1; }
cd "$d" || exit 1
o="$(OPENCODE_DISABLE_CLAUDE_CODE=1 timeout "$4" bash -c 'export "$2=$(sed -n "s/^$2=//p" "$1" | tail -n1)"; exec "$3" run "Reply with the single word: ok"' \
  smoke-ergo-run "$2" "$3" "$1" </dev/null 2>&1)"; rc=$?
(( rc == 3 )) && rc=1
cd / && rm -rf "$d"
o="${o//"$k"/<key>}"
i=0; while (( i + 8 <= ${#k} )); do o="${o//"${k:i:8}"/<key>}"; i=$((i + 1)); done
while [[ "$o" == *"<key><key>"* ]]; do o="${o//"<key><key>"/<key>}"; done
unset k
printf '%s\n' "$o"
exit "$rc"
SCRIPT
}
