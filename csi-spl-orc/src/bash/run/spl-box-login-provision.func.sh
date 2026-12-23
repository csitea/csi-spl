#!/bin/bash
#------------------------------------------------------------------------------
# @description Provision a box's agent CLI login sync from cnf (SPL-7869; owner
# @description HUM-10 t1 f1aa35af: "all its source code and the configs should
# @description be as usually in the csi-spl project , and there should be a
# @description script to provision it", "it should be for the" <the agent user>). The
# @description login is copied box to box every minute by
# @description do_spl_agent_login_check: the ONE refresher names its peers in
# @description box.env SPOOL_LOGIN_PEERS and pushes the agent user's claude
# @description login to them. This action writes the box.env keys of that
# @description sync, idempotently, then runs do_install_box_crons:
# @description   SPOOL_AGENT_USER  - the fleet's agent user, cnf
# @description                       env.steps.060-gcp-vm-satellite.box_agent_user
# @description                       (never the running user)
# @description   BOX_CRONS_ROLES   - the box's roles, the ones the cnf gives
# @description                       it (spl_box_roles), plus BOX_PROV_ROLES_ADD
# @description                       (a role is only added, never dropped)
# @description   SPOOL_LOGIN_PEERS - on the refresher only (its roles name cnf
# @description                       env.box.login_check.refresher_role): cnf
# @description                       env.box.login_check.peers less this box
# @description A box that is not the refresher gets no SPOOL_LOGIN_PEERS; one
# @description already there is kept with a WARN (a second refresher). A key
# @description already right is left as it is; a changed box.env is backed up
# @description first (<box.env>.bak-login-prov-<UTC>) and rewritten in place
# @description (its owner, mode and ACL kept). Box tags and the user name come
# @description from cnf and box.env, never from this file. Replaced by the
# @description Auth Replicator (SPL-7854) once it runs on the boxes.
# @description Dry run unless DRY_RUN=0 (the install is a dry run too).
# @param DRY_RUN (optional) - 1 (default) or 0
# @param BOX_PROV_ROLES_ADD (optional) - comma-separated roles ([a-z0-9-]+) to add to BOX_CRONS_ROLES, e.g. the refresher role on the box that holds the login
# @param BOX_PROV_ENV (optional) - the cnf env read, default prd (the fleet's boxes)
# @param BOX_PROV_CHECKOUT (optional) - the checkout whose rendered cnf <env>.env.json is read, default this one
# @param SPOOL_BOX_ENV (optional) - the box.env written, default ${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}/box.env
# @param BOX_PROV_INSTALL (optional) - 1 (default) runs do_install_box_crons after the keys; 0 skips it
# @example ./run -a do_spl_box_login_provision
# @example BOX_PROV_ROLES_ADD=home DRY_RUN=0 ./run -a do_spl_box_login_provision
#------------------------------------------------------------------------------
do_spl_box_login_provision() {
  local dry="${DRY_RUN:-1}" f tag user rrole peers roles cur k
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  f="${SPOOL_BOX_ENV:-${SPOOL_LIVE_ROOT:-${SPOOL_ROOT:-/var/spool-hub}}/box.env}"
  [[ -r "$f" ]] || { _blp_say "REFUSED no readable box.env at $f"; return 2; }
  tag="$(_blp_key "$f" SPOOL_BOX_TAG)"
  [[ "$tag" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { _blp_say "REFUSED box.env has no SPOOL_BOX_TAG (got '${tag}'): this box is unknown"; return 2; }
  user="$(_blp_cnf env.steps.060-gcp-vm-satellite.box_agent_user)"
  [[ "$user" =~ ^[a-z_][a-z0-9_-]*$ ]] || { _blp_say "REFUSED cnf has no agent user (env.steps.060-gcp-vm-satellite.box_agent_user, got '${user}')"; return 2; }
  rrole="$(_blp_cnf env.box.login_check.refresher_role)"
  [[ "$rrole" =~ ^[a-z0-9-]+$ ]] || { _blp_say "REFUSED cnf has no env.box.login_check.refresher_role"; return 2; }
  roles="$(_blp_roles "$(_blp_key "$f" BOX_CRONS_ROLES)" "$(_blp_cnf_roles "$f" | paste -sd' ' -) ${BOX_PROV_ROLES_ADD:-}")" || return 2
  declare -A want=([SPOOL_AGENT_USER]="$user" [BOX_CRONS_ROLES]="$roles")
  cur="$(_blp_key "$f" SPOOL_LOGIN_PEERS)"
  if [[ "$cur" == none ]]; then
    _blp_say "OK SPOOL_LOGIN_PEERS=none is kept: this box pushes to no peer on purpose"
  elif [[ ",$roles," == *",$rrole,"* ]]; then
    peers="$(_blp_peers "$(_blp_cnf env.box.login_check.peers)" "$tag")" || return 2
    [[ -n "$peers" ]] && want[SPOOL_LOGIN_PEERS]="$peers" || _blp_say "WARN $tag is the refresher but cnf env.box.login_check.peers names no other box"
  elif [[ -n "$cur" ]]; then
    _blp_say "WARN $tag is not the refresher (roles '${roles}' lack '$rrole') but box.env names peers '$cur': kept, two refreshers race"
  fi
  local changed=()
  for k in SPOOL_AGENT_USER BOX_CRONS_ROLES SPOOL_LOGIN_PEERS; do
    [[ -n "${want[$k]+x}" ]] || continue
    cur="$(_blp_key "$f" "$k")"
    if [[ "$cur" == "${want[$k]}" ]]; then _blp_say "OK $k=${want[$k]} (unchanged)"
    else _blp_say "$([[ "$dry" == 1 ]] && echo PLAN || echo SET) $k: '${cur}' -> '${want[$k]}'"; changed+=("$k=${want[$k]}"); fi
  done
  if ((${#changed[@]})) && [[ "$dry" == 0 ]]; then _blp_write "$f" "${changed[@]}" || return 1; fi
  [[ "${BOX_PROV_INSTALL:-1}" == 1 ]] || { _blp_say "OK box.env done, do_install_box_crons skipped (BOX_PROV_INSTALL=0)"; return 0; }
  BOX_CRONS_ROLES="$roles" SPOOL_BOX_ENV="$f" DRY_RUN="$dry" do_install_box_crons
}

_blp_say() { echo "box-login-provision: $*"; }

# _blp_key <file> <KEY>: the value of the last KEY= line, quotes and a
# trailing " # comment" removed; empty when absent.
_blp_key() {
  sed -n "s/^[[:space:]]*\(export[[:space:]]\+\)\?$2=//p" "$1" 2>/dev/null | tail -1 |
    sed 's/[[:space:]]\+#.*$//; s/^"\(.*\)"$/\1/; s/^'"'"'\(.*\)'"'"'$/\1/'
}

# _blp_cnf <dotted.key>: one value of the rendered cnf; a list is joined by ",".
_blp_cnf() {
  python3 - "${BOX_PROV_CHECKOUT:-$APP_PATH}/csi-spl-cnf/csi-spl/${BOX_PROV_ENV:-prd}.env.json" "$1" <<'PY'
import json, sys
try:
    v = json.load(open(sys.argv[1]))
    for k in sys.argv[2].split("."):
        v = v[k]
    print(",".join(map(str, v)) if isinstance(v, list) else ("" if v is None else v))
except Exception:
    print("")
PY
}

# _blp_cnf_roles <box.env>: its roles with the ones the cnf gives this box
# (spl_box_roles), one per line.
_blp_cnf_roles() {
  declare -F spl_box_roles >/dev/null || source "$PROJ_PATH/lib/bash/funcs/spl-box-config.func.sh" || return 1
  (unset BOX_CRONS_ROLES
    SPOOL_BOX_ENV="$1" SPL_BOX_CNF_JSON="${BOX_PROV_CHECKOUT:-$APP_PATH}/csi-spl-cnf/csi-spl/${BOX_PROV_ENV:-prd}.env.json" spl_box_roles)
}

# _blp_roles <current> <add>: the union, in order, comma-separated.
_blp_roles() {
  local r out=()
  for r in ${1//[, ]/ } ${2//[, ]/ }; do
    [[ "$r" =~ ^[a-z0-9-]+$ ]] || { _blp_say "REFUSED '$r' is no role ([a-z0-9-]+)" >&2; return 1; }
    [[ " ${out[*]} " == *" $r "* ]] || out+=("$r")
  done
  local IFS=,; echo "${out[*]}"
}

# _blp_peers <cnf peers> <this tag>: the "<tag>=<ssh dest>" entries of the
# other boxes, comma-separated; a malformed entry is refused.
_blp_peers() {
  local p out=()
  for p in ${1//,/ }; do
    [[ "$p" =~ ^[a-z0-9][a-z0-9-]{0,31}=[A-Za-z0-9._@-]+$ ]] || { _blp_say "REFUSED cnf peer '$p' is not <tag>=<ssh dest>" >&2; return 1; }
    [[ "${p%%=*}" == "$2" ]] || out+=("$p")
  done
  local IFS=,; echo "${out[*]}"
}

# _blp_write <file> KEY=VALUE...: back the file up, replace each KEY's lines
# with one KEY=VALUE (where its last line was, else appended) and write the
# result into the same file, so its owner, mode and ACL stay.
_blp_write() {
  local f="$1" tmp bak; shift
  bak="$f.bak-login-prov-$(date -u +%Y%m%dT%H%M%SZ)"
  cp -p "$f" "$bak" || { _blp_say "FATAL cannot back up $f: nothing written"; return 1; }
  tmp="$(mktemp)" || return 1
  python3 - "$f" "$@" >"$tmp" <<'PY' || { rm -f "$tmp"; _blp_say "FATAL cannot render $f: nothing written"; return 1; }
import re, sys
lines = open(sys.argv[1]).read().splitlines()
for kv in sys.argv[2:]:
    k = kv.split("=", 1)[0]
    rx = re.compile(r"^\s*(export\s+)?" + re.escape(k) + "=")
    idx = [i for i, l in enumerate(lines) if rx.match(l)]
    if idx:
        lines[idx[-1]] = kv
        lines = [l for i, l in enumerate(lines) if i not in idx[:-1]]
    else:
        lines.append(kv)
print("\n".join(lines))
PY
  cat "$tmp" >"$f" || { rm -f "$tmp"; _blp_say "FATAL cannot write $f (backup $bak)"; return 1; }
  rm -f "$tmp"
  _blp_say "OK wrote $f (backup $bak)"
}
