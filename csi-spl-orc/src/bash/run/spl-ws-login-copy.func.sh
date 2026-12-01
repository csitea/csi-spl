#!/bin/bash
#------------------------------------------------------------------------------
# @description Copy a workspace's new vendor login from THIS box to the peers
# @description of that workspace (spec 192 row L8, section 7.1, owner Q-2 B:
# @description "sign in once, then copy box-to-box over the ssh peer path").
# @description The sign-in relay runs it after a sign-in (seam 3 of
# @description do_spl_ws_signin_relay, op copy) with the hub's list of the
# @description workspace's enrolled pins in SIGNIN_RELAY_PEERS (box ids, row
# @description L2). Each peer line of box.env SPOOL_LOGIN_PEERS
# @description (<box id>=<ssh dest>) is copied to only when its box id is in
# @description that list (R5); a line not in it is skipped, a listed box with
# @description no line is unreached (it gets a per-box sign-in), an empty
# @description list copies to nothing. Every file op is agent-login-cred.sh's
# @description with LOGIN_TENANT: each box resolves the workspace's OS user
# @description from its OWN binding (spec 192 section 2) and refuses a
# @description workspace it does not serve (R7, R10). Steps: the login here
# @description must probe ok; per peer `get | put` (temp + mv, mode 600, the
# @description old file kept), for claude also `acctget | acctput`, for agy
# @description its other files `fget | fput`; then the peer probes it. The
# @description login moves through that pipe only, never through the hub or
# @description a log: outputs carry a sha12 and the account label at most.
# @description Its last stdout line is the relay report: `SIGNIN_RELAY
# @description state=copied peers=<ids copied and ok> account=<label>
# @description [failed=<ids>] [skipped=<ids>] [unreached=<ids>]`, or
# @description state=failed with reason no_peers, not_signed_in, source_not_ok,
# @description wrong_user, bad_kind, unreached or copy_failed. Dry run unless DRY_RUN=0.
# @param TENANT_ID (required) - the workspace slug
# @param VENDOR_KIND (optional) - claude (default), grok or agy
# @param SIGNIN_RELAY_PEERS (optional) - the hub's enrolled pins of the workspace, box ids, comma separated; unset = no copy
# @param WS_LOGIN_USER (optional) - the user the relay bound; the copy refuses when this box binds another
# @param WS_LOGIN_PEERS (optional) - "<box id>=<ssh dest>,..." in place of box.env's SPOOL_LOGIN_PEERS
# @param WS_LOGIN_PROBE_TIMEOUT (optional) - s per probe, default 25
# @param WS_LOGIN_PEER_CMD (optional, tests) - runs a helper op on a peer in place of ssh: <dest> env K=V... <op> <args...>
# @param DRY_RUN (optional) - 1 (default) or 0
# @example TENANT_ID=acme VENDOR_KIND=claude SIGNIN_RELAY_PEERS=box-b,box-c ./run -a do_spl_ws_login_copy
# @example TENANT_ID=acme VENDOR_KIND=grok SIGNIN_RELAY_PEERS=box-b DRY_RUN=0 ./run -a do_spl_ws_login_copy
#------------------------------------------------------------------------------

do_spl_ws_login_copy() {
  local tenant="${TENANT_ID:-}" kind="${VENDOR_KIND:-claude}" dry=1 sst label p id dest
  local -a ids=() env=() ok=() bad=() skip=() unr=() extra=()
  spl_require_tenant_slug "$tenant" || { spl_wsr_report failed bad_tenant; return 1; }
  [[ "$kind" =~ ^(claude|grok|agy)$ ]] || { do_log "FATAL VENDOR_KIND is claude, grok or agy, got: '$kind'"; spl_wsr_report failed bad_kind; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  _wlc_ids ids || { spl_wsr_report failed no_peers; return 1; }
  _wlc_env env "$tenant" "$kind"
  [[ "$kind" == agy ]] && mapfile -t extra < <(_wlc_agy_files)
  sst="$(_wlc_at here "${env[@]}" -- stat 2>/dev/null | sed -n 1p)"
  [[ "$sst" =~ ^[0-9a-f]{12}\  ]] || { do_log "FATAL no $kind login of '$tenant' here to copy (${sst:-refused})"; spl_wsr_report failed not_signed_in; return 1; }
  _wlc_user_ok "$tenant" || { spl_wsr_report failed wrong_user; return 1; }
  label=unknown
  [[ "$kind" == claude ]] && label="$(_wlc_at here "${env[@]}" -- acct 2>/dev/null | sed -n 1p)"
  if (( ! dry )); then
    p="$(_wlc_at here "${env[@]}" -- probe 2>/dev/null | sed -n 1p)"
    [[ "${p%% *}" == ok ]] || { do_log "FATAL the $kind login of '$tenant' does not work here (${p%% *}): not copied"; spl_wsr_report failed source_not_ok; return 1; }
  fi
  while IFS='=' read -r id dest; do
    [[ -n "$id" ]] || continue
    if [[ " ${ids[*]} " != *" $id "* ]]; then skip+=("$id"); do_log "WARN peer '$id' is not a pin of '$tenant': skipped (spec 192 R5)"; continue; fi
    if (( dry )); then do_log "OK DRY_RUN would copy the $kind login of '$tenant' (${sst%% *}) to $id"; continue; fi
    if _wlc_copy "$dest" "${sst%% *}" "${extra[@]}"; then ok+=("$id"); else bad+=("$id"); fi
  done < <(_wlc_lines)
  for id in "${ids[@]}"; do [[ " ${ok[*]} ${bad[*]} ${skip[*]} " == *" $id "* ]] || _wlc_line_of "$id" || unr+=("$id"); done
  _wlc_report "$dry" "$label" ok bad skip unr
}

# _wlc_ids VAR: the hub's pins (SIGNIN_RELAY_PEERS), each a box id; none = 1.
_wlc_ids() {
  local -n _ids="$1"
  local p
  local list="${SIGNIN_RELAY_PEERS:-}"
  for p in ${list//,/ }; do
    [[ "$p" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL SIGNIN_RELAY_PEERS names no box id: '$p'"; return 1; }
    _ids+=("$p")
  done
  (( ${#_ids[@]} )) && return 0
  do_log "FATAL SIGNIN_RELAY_PEERS is empty: the hub named no pin of the workspace to copy to (spec 192 R5)"
  return 1
}

# _wlc_env VAR <tenant> <kind>: the helper's settings, the same on every box:
# the workspace and kind, and where a box looks for its binding.
_wlc_env() {
  local -n _e="$1"
  local fb=""
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then fb="${SPL_FLEET_WS_BASE:-}"; else fb="$(spl_box_ws_cnf fleet_workspace_base)"; fi
  _e=(LOGIN_TENANT="$2" LOGIN_KIND="$3" LOGIN_WS_BASE="$(spl_box_ws_base)" LOGIN_FLEET_WS_BASE="$fb"
    LOGIN_WS_USER_PREFIX="$(spl_box_ws_prefix)" LOGIN_PROBE_TIMEOUT="${WS_LOGIN_PROBE_TIMEOUT:-25}")
}

# _wlc_agy_files: agy's login files after its main one (cnf
# env.box.agent_cred_sync.agy.main.files), each relative to the user's home.
_wlc_agy_files() {
  local cnf
  [[ "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || return 0
  cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  yq -r '.env.box.agent_cred_sync.agy.main.files // [] | .[1:] | .[]' "$cnf" 2>/dev/null | grep -E '^[A-Za-z0-9._/-]+$'
}

# _wlc_user_ok <tenant>: the user this box binds is the one the relay bound.
_wlc_user_ok() {
  [[ -z "${WS_LOGIN_USER:-}" || "$WS_LOGIN_USER" == "$(id -un)" ]] && return 0
  do_log "FATAL the relay bound '$WS_LOGIN_USER' for '$1', but the copy runs as '$(id -un)'"
  return 1
}

# _wlc_lines: "<box id>=<ssh dest>" a line, from WS_LOGIN_PEERS or box.env.
_wlc_lines() {
  local p
  if [[ -n "${WS_LOGIN_PEERS+x}" ]]; then p="${WS_LOGIN_PEERS//,/ }"; else p="$(_lc_peer_list)"; fi
  for p in $p; do
    [[ "${p%%=*}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$p" == *=?* ]] && printf '%s\n' "$p"
  done
}

_wlc_line_of() { [[ $'\n'"$(_wlc_lines)" == *$'\n'"$1="* ]]; }

# _wlc_at here|<dest> K=V... -- OP ARG...: one agent-login-cred.sh op there.
_wlc_at() {
  local at="$1" helper="$PROJ_PATH/src/bash/scripts/agent-login-cred.sh" a
  local -a e=()
  shift
  while [[ $# -gt 0 && "$1" != -- ]]; do e+=("$1"); shift; done
  shift
  if [[ "$at" == here ]]; then env "${e[@]}" bash "$helper" "$@"; return; fi
  if [[ -n "${WS_LOGIN_PEER_CMD:-}" ]]; then bash -c "$WS_LOGIN_PEER_CMD \"\$@\"" _ "$at" env "${e[@]}" "$@"; return; fi
  a="$(printf ' %q' "$@")"
  ssh -o BatchMode=yes -o ConnectTimeout="${LOGIN_SSH_TIMEOUT:-30}" "$at" \
    "$(printf '%q ' env "${e[@]}")bash -c $(printf '%q' "$(cat "$helper")") _$a"
}

# _wlc_copy <dest> <sha12> [agy file...]: the login to one peer, then its
# probe there. 0 = copied and ok there.
_wlc_copy() {
  local dest="$1" sha="$2" got f ts pv; shift 2
  local -a e=("${env[@]}")
  got="$(_wlc_at here "${e[@]}" -- get 2>/dev/null </dev/null | _wlc_at "$dest" "${e[@]}" -- put 2>/dev/null | tail -n 1)"
  [[ "$got" == "$sha" ]] || { do_log "WARN the copy to $dest failed (${got:-no answer})"; return 1; }
  if [[ "$kind" == claude ]]; then
    got="$(_wlc_at here "${e[@]}" -- acctget 2>/dev/null </dev/null | _wlc_at "$dest" "${e[@]}" -- acctput 2>/dev/null | tail -n 1)"
    [[ "$got" =~ ^acct- ]] || { do_log "WARN the account fields did not reach $dest"; return 1; }
  fi
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  for f in "$@"; do
    got="$(_wlc_at here "${e[@]}" -- fget "$f" 2>/dev/null </dev/null | _wlc_at "$dest" "${e[@]}" -- fput "$f" "$ts" 2>/dev/null | tail -n 1)"
    [[ "$got" =~ ^[0-9a-f]{12}$ ]] || { do_log "WARN a login file did not reach $dest"; return 1; }
  done
  pv="$(_wlc_at "$dest" "${e[@]}" -- probe 2>/dev/null </dev/null | sed -n 1p)"
  [[ "${pv%% *}" == ok ]] || { do_log "WARN the copied login does not work on $dest (${pv%% *})"; return 1; }
  do_log "OK copied the $kind login ($sha) to $dest; it works there"
}

# _wlc_report <dry> <label> OK BAD SKIP UNR: the relay's report line.
_wlc_report() {
  local dry="$1" label="$2" kv
  local -n _ok="$3" _bad="$4" _sk="$5" _un="$6"
  kv="peers=$(_wlc_join "${_ok[@]}") account=${label:-unknown}"
  (( ${#_bad[@]} )) && kv+=" failed=$(_wlc_join "${_bad[@]}")"
  (( ${#_sk[@]} )) && kv+=" skipped=$(_wlc_join "${_sk[@]}")"
  (( ${#_un[@]} )) && kv+=" unreached=$(_wlc_join "${_un[@]}")"
  if (( dry )); then spl_wsr_report failed dry_run "" "$kv"; return 0; fi
  if (( ${#_ok[@]} )); then spl_wsr_report copied "" "" "$kv"; return 0; fi
  if (( ${#_bad[@]} )); then spl_wsr_report failed copy_failed "" "$kv"; return 1; fi
  spl_wsr_report failed unreached "" "$kv"; return 1
}

_wlc_join() { local IFS=,; printf '%s' "$*"; }
