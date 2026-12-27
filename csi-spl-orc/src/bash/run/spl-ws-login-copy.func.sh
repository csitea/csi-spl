#!/bin/bash
#------------------------------------------------------------------------------
# @description Copy a workspace's new vendor login from THIS box to the peers
# @description of that workspace (spec 192 row L8, section 7.1, owner Q-2 B:
# @description "sign in once, then copy box-to-box over the ssh peer path").
# @description The sign-in relay runs it after a sign-in (seam 3 of
# @description do_spl_ws_signin_relay, op copy) with the hub's list of the
# @description workspace's enrolled pins in SIGNIN_RELAY_PEERS (box ids, row
# @description L2). The peer lines are the fleet's box.env SPOOL_LOGIN_PEERS
# @description (<box id>=<ssh dest>): SPOOL_BOX_ENV, else SPOOL_FLEET_ROOT's,
# @description else cnf env.box.spool_root's, never the desk's own spool
# @description (R7 W1). A line is copied to only when its box id is in that
# @description list (R5); a line not in it is skipped, a listed box with no
# @description line, or one ssh does not reach, is unreached (it gets a
# @description per-box sign-in, spec 7.1 step 3: a customer workspace's own
# @description OS user has no ssh path), an empty list copies to nothing.
# @description Every file op is agent-login-cred.sh's with LOGIN_TENANT: each
# @description box resolves the workspace's OS user from its OWN binding (spec
# @description 192 section 2) and refuses a workspace it does not serve (R7,
# @description R10); a peer gets the cnf's workspace bases, not this box's.
# @description Steps: the login here must probe ok; per peer `get | put`
# @description (temp + mv, mode 600, the old file kept), for claude also
# @description `acctget | acctput`, for agy its other files `fget | fput`;
# @description then the peer probes it. A peer not started before the
# @description deadline (WS_LOGIN_DEADLINE, under the relay's 90 s) is late.
# @description The login moves through that pipe only, never through the hub
# @description or a log: outputs carry a sha12 and the account label at most.
# @description Its last stdout line is the relay report: `SIGNIN_RELAY
# @description state=copied peers=<ids copied and ok> account=<label>
# @description [failed=] [skipped=] [unreached=] [late=]`, or state=failed
# @description with reason no_peers, not_signed_in, source_not_ok,
# @description wrong_user, bad_kind, timeout, unreached or copy_failed.
# @description Dry run unless DRY_RUN=0.
# @param TENANT_ID (required) - the workspace slug
# @param VENDOR_KIND (optional) - claude (default), grok or agy
# @param SIGNIN_RELAY_PEERS (optional) - the hub's enrolled pins of the workspace, box ids, comma separated; unset = no copy
# @param WS_LOGIN_USER (optional) - the user the relay bound; the copy refuses when this box binds another
# @param WS_LOGIN_PEERS (optional) - "<box id>=<ssh dest>,..." in place of the fleet box.env's SPOOL_LOGIN_PEERS
# @param WS_LOGIN_PROBE_TIMEOUT (optional) - s per probe, default 20
# @param WS_LOGIN_DEADLINE (optional) - s after which no new peer starts, default 80 (the relay kills the run at 90)
# @param WS_LOGIN_PEER_CMD (optional, tests) - under SPOOL_TEST=1 only: runs a helper op on a peer in place of ssh: <dest> env K=V... <op> <args...>
# @param DRY_RUN (optional) - 1 (default) or 0
# @example TENANT_ID=acme VENDOR_KIND=claude SIGNIN_RELAY_PEERS=box-b,box-c ./run -a do_spl_ws_login_copy
# @example TENANT_ID=acme VENDOR_KIND=grok SIGNIN_RELAY_PEERS=box-b DRY_RUN=0 ./run -a do_spl_ws_login_copy
#------------------------------------------------------------------------------

do_spl_ws_login_copy() {
  local tenant="${TENANT_ID:-}" kind="${VENDOR_KIND:-claude}" dry=1 sst label p id dest rc start="$SECONDS"
  local -a ids=() envh=() envp=() ok=() bad=() skip=() unr=() late=() extra=()
  spl_require_tenant_slug "$tenant" || { spl_wsr_report failed bad_tenant; return 1; }
  [[ "$kind" =~ ^(claude|grok|agy)$ ]] || { do_log "FATAL VENDOR_KIND is claude, grok or agy, got: '$kind'"; spl_wsr_report failed bad_kind; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  _wlc_ids ids || { spl_wsr_report failed no_peers; return 1; }
  _wlc_env envh envp "$tenant" "$kind"
  [[ "$kind" == agy ]] && mapfile -t extra < <(_wlc_agy_files)
  sst="$(_wlc_at here "${envh[@]}" -- stat 2>/dev/null | sed -n 1p)"
  [[ "$sst" =~ ^[0-9a-f]{12}\  ]] || { do_log "FATAL no $kind login of '$tenant' here to copy (${sst:-refused})"; spl_wsr_report failed not_signed_in; return 1; }
  _wlc_user_ok "$tenant" || { spl_wsr_report failed wrong_user; return 1; }
  label=unknown
  [[ "$kind" == claude ]] && label="$(_wlc_at here "${envh[@]}" -- acct 2>/dev/null | sed -n 1p)"
  if (( ! dry )); then
    p="$(_wlc_at here "${envh[@]}" -- probe 2>/dev/null | sed -n 1p)"
    [[ "${p%% *}" == ok ]] || { do_log "FATAL the $kind login of '$tenant' does not work here (${p%% *}): not copied"; spl_wsr_report failed source_not_ok; return 1; }
  fi
  while IFS='=' read -r id dest; do
    [[ -n "$id" ]] || continue
    if [[ " ${ids[*]} " != *" $id "* ]]; then skip+=("$id"); do_log "WARN peer '$id' is not a pin of '$tenant': skipped (spec 192 R5)"; continue; fi
    if (( dry )); then do_log "OK DRY_RUN would copy the $kind login of '$tenant' (${sst%% *}) to $id"; continue; fi
    if ! _wlc_in_time "$start"; then late+=("$id"); do_log "WARN no time left for $id before the relay's limit: late"; continue; fi
    _wlc_copy "$dest" "${sst%% *}" "${extra[@]}"; rc=$?
    case "$rc" in 0) ok+=("$id") ;; 2) unr+=("$id") ;; *) bad+=("$id") ;; esac
  done < <(_wlc_lines)
  for id in "${ids[@]}"; do [[ " ${ok[*]} ${bad[*]} ${skip[*]} ${unr[*]} ${late[*]} " == *" $id "* ]] || _wlc_line_of "$id" || unr+=("$id"); done
  _wlc_report "$dry" "$label" ok bad skip unr late
}

# _wlc_ids VAR: the hub's pins (SIGNIN_RELAY_PEERS), each a box id; none = 1.
_wlc_ids() {
  local -n _ids="$1"
  local p list="${SIGNIN_RELAY_PEERS:-}"
  for p in ${list//,/ }; do
    [[ "$p" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL SIGNIN_RELAY_PEERS names no box id: '$p'"; return 1; }
    _ids+=("$p")
  done
  (( ${#_ids[@]} )) && return 0
  do_log "FATAL SIGNIN_RELAY_PEERS is empty: the hub named no pin of the workspace to copy to (spec 192 R5)"
  return 1
}

# _wlc_box_env: the fleet's box.env (peer lines, agent user, fleet tenant):
# SPOOL_BOX_ENV, else SPOOL_FLEET_ROOT's, else cnf env.box.spool_root's (not
# read under SPOOL_TEST=1). Under the relay SPOOL_ROOT is the desk's own
# spool, which holds none, and sudo drops it (R7 W1).
_wlc_box_env() {
  local r=""
  [[ -n "${SPOOL_BOX_ENV:-}" ]] && { printf '%s' "$SPOOL_BOX_ENV"; return 0; }
  if [[ -n "${SPOOL_FLEET_ROOT:-}" ]]; then r="$SPOOL_FLEET_ROOT"
  elif [[ "${SPOOL_TEST:-}" != 1 ]]; then r="$(spl_box_ws_cnf spool_root)"; fi
  [[ -n "$r" ]] && printf '%s/box.env' "$r"
  return 0
}

# _wlc_env HERE PEER <tenant> <kind>: the helper's settings. Here: this box's
# own binding and the fleet box.env. A peer: the cnf's bases (a peer has no
# checkout; the cnf is the same on every box), never this box's SPL_WS_BASE
# (R7 N1: a fleet-hosted source's base is no peer's).
_wlc_env() {
  local -n _h="$1" _p="$2"
  local t="$3" k="$4" pt="${WS_LOGIN_PROBE_TIMEOUT:-20}" wb fb pre
  pre="$(spl_box_ws_prefix)"
  if [[ "${SPOOL_TEST:-}" == 1 ]]; then wb="${SPL_WS_BASE_CNF:-}" fb="${SPL_FLEET_WS_BASE:-}"
  else wb="$(spl_box_ws_cnf workspace_base)" fb="$(spl_box_ws_cnf fleet_workspace_base)"; fi
  _p=(LOGIN_TENANT="$t" LOGIN_KIND="$k" LOGIN_WS_BASE="$wb" LOGIN_FLEET_WS_BASE="$fb" LOGIN_WS_USER_PREFIX="$pre" LOGIN_PROBE_TIMEOUT="$pt")
  _h=(LOGIN_TENANT="$t" LOGIN_KIND="$k" LOGIN_WS_BASE="$(spl_box_ws_base)" LOGIN_FLEET_WS_BASE="$fb" LOGIN_WS_USER_PREFIX="$pre"
    LOGIN_PROBE_TIMEOUT="$pt" LOGIN_BOX_ENV="$(_wlc_box_env)")
}

# _wlc_agy_files: agy's login files after its main one (cnf
# env.box.agent_cred_sync.agy.main.legacy, else .files: the helper's agy file is
# the legacy token, SPL-7877), each relative to the user's home.
_wlc_agy_files() {
  local cnf
  [[ "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || return 0
  cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  yq -r '.env.box.agent_cred_sync.agy.main | (.legacy // .files // []) | .[1:] | .[]' "$cnf" 2>/dev/null | grep -E '^[A-Za-z0-9._/-]+$'
}

# _wlc_user_ok <tenant>: the user this box binds is the one the relay bound.
_wlc_user_ok() {
  [[ -z "${WS_LOGIN_USER:-}" || "$WS_LOGIN_USER" == "$(id -un)" ]] && return 0
  do_log "FATAL the relay bound '$WS_LOGIN_USER' for '$1', but the copy runs as '$(id -un)'"
  return 1
}

# _wlc_in_time <start>: one more peer fits before WS_LOGIN_DEADLINE (R7 N3):
# its budget is the probe timeout plus 10 s of ssh round trips.
_wlc_in_time() {
  local d="${WS_LOGIN_DEADLINE:-80}" pt="${WS_LOGIN_PROBE_TIMEOUT:-20}"
  [[ "$d" =~ ^[0-9]+$ && "$pt" =~ ^[0-9]+$ ]] || d=80 pt=20
  (( SECONDS - $1 + pt + 10 <= d ))
}

# _wlc_lines: "<box id>=<ssh dest>" a line, from WS_LOGIN_PEERS or the fleet box.env.
_wlc_lines() {
  local p f
  if [[ -n "${WS_LOGIN_PEERS+x}" ]]; then p="${WS_LOGIN_PEERS//,/ }"
  else
    f="$(_wlc_box_env)"
    declare -F spl_login_peers >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-config.func.sh" || return 1
    [[ -n "$f" ]] && p="$(unset LOGIN_PEERS; SPOOL_BOX_ENV="$f" spl_login_peers)"
  fi
  for p in ${p:-}; do
    [[ "${p%%=*}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$p" == *=?* ]] && printf '%s\n' "$p"
  done
  return 0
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
  if [[ "${SPOOL_TEST:-}" == 1 && -n "${WS_LOGIN_PEER_CMD:-}" ]]; then bash -c "$WS_LOGIN_PEER_CMD \"\$@\"" _ "$at" env "${e[@]}" "$@"; return; fi
  a="$(printf ' %q' "$@")"
  ssh -o BatchMode=yes -o ConnectTimeout="${LOGIN_SSH_TIMEOUT:-10}" "$at" \
    "$(printf '%q ' env "${e[@]}")bash -c $(printf '%q' "$(cat "$helper")") _$a"
}

# _wlc_same <dest>: 0 when this box and <dest> hold one claude login by its
# renewal-blind id (SPL-9559: the fleet's login on a peer with
# SPOOL_LOGIN_RENEW=0 loses its renewal token, so its sha is another one).
_wlc_same() {
  local a b
  [[ "$kind" == claude ]] || return 1
  a="$(_wlc_at here "${envh[@]}" -- ident 2>/dev/null </dev/null)"; b="$(_wlc_at "$1" "${envp[@]}" -- ident 2>/dev/null </dev/null)"
  [[ "$a" =~ ^[0-9a-f]{12}\ [0-9]+$ && "$a" == "$b" ]]
}

# _wlc_copy <dest> <sha12> [agy file...]: the login to one peer, then its
# probe there. 0 = copied and ok there; 2 = ssh did not reach it; 1 = failed.
_wlc_copy() {
  local dest="$1" sha="$2" got f ts pv rc; shift 2
  _wlc_at "$dest" "${envp[@]}" -- stat >/dev/null 2>&1 </dev/null; rc=$?
  (( rc != 255 )) || { do_log "WARN ssh does not reach $dest: unreached (a per-box sign-in serves it)"; return 2; }
  got="$(_wlc_at here "${envh[@]}" -- get 2>/dev/null </dev/null | _wlc_at "$dest" "${envp[@]}" -- put 2>/dev/null | tail -n 1)"
  [[ "$got" == "$sha" ]] || { [[ "$got" =~ ^[0-9a-f]{12}$ ]] && _wlc_same "$dest"; } || { do_log "WARN the copy to $dest failed (${got:-no answer})"; return 1; }
  if [[ "$kind" == claude ]]; then
    got="$(_wlc_at here "${envh[@]}" -- acctget 2>/dev/null </dev/null | _wlc_at "$dest" "${envp[@]}" -- acctput 2>/dev/null | tail -n 1)"
    [[ "$got" =~ ^acct- ]] || { do_log "WARN the account fields did not reach $dest"; return 1; }
  fi
  ts="$(date -u +%Y%m%dT%H%M%SZ)"
  for f in "$@"; do
    got="$(_wlc_at here "${envh[@]}" -- fget "$f" 2>/dev/null </dev/null | _wlc_at "$dest" "${envp[@]}" -- fput "$f" "$ts" 2>/dev/null | tail -n 1)"
    [[ "$got" =~ ^[0-9a-f]{12}$ ]] || { do_log "WARN a login file did not reach $dest"; return 1; }
  done
  pv="$(_wlc_at "$dest" "${envp[@]}" -- probe 2>/dev/null </dev/null | sed -n 1p)"
  [[ "${pv%% *}" == ok ]] || { do_log "WARN the copied login does not work on $dest (${pv%% *})"; return 1; }
  do_log "OK copied the $kind login ($sha) to $dest; it works there"
}

# _wlc_report <dry> <label> OK BAD SKIP UNR LATE: the relay's report line.
_wlc_report() {
  local dry="$1" label="$2" kv
  local -n _ok="$3" _bad="$4" _sk="$5" _un="$6" _lt="$7"
  kv="peers=$(_wlc_join "${_ok[@]}") account=${label:-unknown}"
  (( ${#_bad[@]} )) && kv+=" failed=$(_wlc_join "${_bad[@]}")"
  (( ${#_sk[@]} )) && kv+=" skipped=$(_wlc_join "${_sk[@]}")"
  (( ${#_un[@]} )) && kv+=" unreached=$(_wlc_join "${_un[@]}")"
  (( ${#_lt[@]} )) && kv+=" late=$(_wlc_join "${_lt[@]}")"
  if (( dry )); then spl_wsr_report failed dry_run "" "$kv"; return 0; fi
  if (( ${#_ok[@]} )); then spl_wsr_report copied "" "" "$kv"; return 0; fi
  if (( ${#_bad[@]} )); then spl_wsr_report failed copy_failed "" "$kv"; return 1; fi
  if (( ${#_lt[@]} )); then spl_wsr_report failed timeout "" "$kv"; return 1; fi
  spl_wsr_report failed unreached "" "$kv"; return 1
}

_wlc_join() { local IFS=,; printf '%s' "$*"; }
