#!/bin/bash
# spl-auth-replica-standin.func.sh - the stand-in renewer of the Claude login
# (SPL-9719, spec 058 auth-replicator.md section 2.9; owner HUM-10 t1
# 0bb05176 msg 1f788c5b: "use the god damin Auth Replicator").
#
# One box renews the login (its login-check, 20 min before the end); every
# other trusted box holds a copy without the renewal token (SPL-8436). When
# that box is away, nobody renewed and the fleet lost the login. Now, while
# the hub's copy ends within cnf env.box.auth_replicator.standin.lead_min and
# nobody renewed it, exactly ONE box of cnf standin.order renews it once: it
# fetches the hub copy (which carries the token) into its 0700 tmpfs dir,
# renews it in a throwaway folder (agent-login-cred.sh renewfrom), publishes
# it, installs it here without the token, and removes the dir: it keeps none.
#
# Who renews is the hub's word, never a guess: the fleet lease (rdb 0094,
# `spool lease`, an atomic compare-and-set on gen, aged by the hub's clock),
# fleet "auth-replica", role "claude-login-renew". Holder BOX-1@<desk> = this
# box holds the renewal; BOX-2@<desk> = its renewal token is in use. A row
# younger than standin.lease_ttl_s is busy for every other box; a stale
# BOX-2 row is a renewal that may have spent the token: nobody tries again
# (a second use revokes the sign-in). A renewal that succeeded gives the row
# back as BOX-1 (spl_ars_release): busy for lease_ttl_s, then free, so the
# next copy can be renewed by any box. The renewing box's early renew takes
# the same lease (spl_ars_renewer_gate), so the two never race. The order is
# a rank: box n acts from lead_min - n * step_min minutes before the end, so
# the first one goes first and the next one only when it did not.
#
# Off while the cnf order is empty: then nothing here calls the hub.
# This file: the order and the lease. The tick: spl-auth-replica-standin-
# tick.func.sh; the renewal: spl-auth-replica-standin-renew.func.sh (split
# for the new-script cap, SPL-9759).
# AUTH_REPLICA_HUB_CMD (tests) stands in for the hub (`lease ...` too).

_ars_say() { echo "auth-replica-standin: $*"; }

# spl_ars_cnf <key> <default>: cnf env.box.auth_replicator.standin.<key>.
spl_ars_cnf() { spl_auth_replica_cnf "standin.$1" "$2"; }

# spl_ars_order: the cnf stand-in order, comma joined ("" = off).
spl_ars_order() {
  local cnf="${AUTH_REPLICA_CNF:-}"
  if [[ -z "$cnf" && "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]]; then
    cnf="$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml"
  fi
  yq -r '.env.box.auth_replicator.standin.order // [] | join(",")' "$cnf" 2>/dev/null
}

# spl_ars_rank <order> [skip]: this box's 0-based place in the order (its
# desk id, or a box-hidden-NN placeholder the private overlay maps to it),
# box <skip> left out; rc 1 when it is not in it (or is <skip>).
spl_ars_rank() {
  local list="$1" skip="${2:-}" me i=0 b
  me="$(spl_desk_box_default)"
  if [[ "$list" =~ (^|,)box-hidden- ]]; then
    declare -F _spl_auth_replica_unhide >/dev/null || source "$PROJ_PATH/src/bash/run/spl-auth-replica-trust.func.sh"
    # shellcheck source=/dev/null
    declare -F spl_private_cnf_path >/dev/null || source "$PROJ_PATH/../$(basename "$PROJ_PATH" -orc)-iac/lib/bash/funcs/spl-private-cnf.func.sh" 2>/dev/null
    list="$(_spl_auth_replica_unhide "$list" 2>/dev/null)" || return 1
  fi
  [[ "$me" == "$skip" ]] && return 1
  for b in ${list//,/ }; do
    [[ "$b" == "$skip" ]] && continue
    [[ "$b" == "$me" ]] && { echo "$i"; return 0; }
    i=$((i + 1))
  done
  return 1
}

# spl_ars_holder <n>: this box's holder name, BOX-<n>@<desk id>.
spl_ars_holder() { echo "BOX-$1@$(spl_desk_box_default)"; }

# spl_ars_lease [--holder H --if-gen G]: one lease read or write; prints
# "<holder|-> <gen> <age_s> <won>", rc != 0 when the hub does not answer.
spl_ars_lease() {
  local out
  out="$(spl_auth_replica_hub lease --fleet auth-replica --role claude-login-renew "$@" 2>&1)" || return 1
  jq -er '"\(if .holder == "" then "-" else .holder end) \(.gen) \(.age_s) \(.won)"' <<<"$(grep -m 1 '^{' <<<"$out")" 2>/dev/null
}

# spl_ars_take <n>: take the lease as BOX-<n> of this box. 0 = won; 1 =
# another box holds it (fresh); 3 = a stale BOX-2 row of another box (its
# renewal may have spent the token: never again); 2 = the hub did not answer.
# SPL_ARS_ROW is the row read.
spl_ars_take() {
  local ttl me h g a w
  ttl="$(spl_ars_cnf lease_ttl_s 600)"; [[ "$ttl" =~ ^[0-9]+$ ]] || ttl=600
  me="$(spl_ars_holder "$1")"
  SPL_ARS_ROW="$(spl_ars_lease)" || return 2
  read -r h g a _ <<<"$SPL_ARS_ROW"
  if [[ "$h" != - && "${h#*@}" != "${me#*@}" ]]; then
    ((a < ttl)) && return 1
    [[ "$h" == BOX-2@* ]] && return 3
  fi
  SPL_ARS_ROW="$(spl_ars_lease --holder "$me" --if-gen "$g")" || return 2
  read -r h g a w <<<"$SPL_ARS_ROW"
  [[ "$w" == true ]] || return 1
}

# spl_ars_release: after a renewal that succeeded (the renewed login on the
# hub, or installed here when the publish failed), the row this box holds as
# BOX-2 goes back to BOX-1 of this box (R7 g-963 W1): busy for lease_ttl_s,
# then free for the next copy. Only a BOX-2 row of this box is written (a
# row that is not ours: nothing to give back, 0); order empty (off): no hub
# call. rc 1 = the hub did not answer or the write lost: it stays BOX-2, as
# a crash would leave it.
spl_ars_release() {
  local row h g
  [[ -n "$(spl_ars_order)" ]] || return 0
  row="$(spl_ars_lease)" || return 1
  read -r h g _ <<<"$row"
  [[ "$h" == "$(spl_ars_holder 2)" ]] || return 0
  row="$(spl_ars_lease --holder "$(spl_ars_holder 1)" --if-gen "$g")" || return 1
  [[ "${row%% *}" == "$(spl_ars_holder 1)" ]]
}

# spl_ars_renewer_gate <left s>: the renewing box asks before its early
# renew. Order empty (off): 0, as before. Else 0 only when it holds the
# lease as BOX-2 (the token in use); a hub that does not answer lets it
# renew only while no stand-in may act yet (left >= lead_min).
spl_ars_renewer_gate() {
  local lead rc
  [[ -n "$(spl_ars_order)" ]] || return 0
  lead="$(spl_ars_cnf lead_min 12)"; [[ "$lead" =~ ^[0-9]+$ ]] || lead=12
  spl_ars_take 2; rc=$?
  case "$rc" in
    0) return 0 ;;
    1) echo "the renewal is held by ${SPL_ARS_ROW%% *} (the stand-in): not renewed here, the replicator takes its copy" ;;
    3) echo "a stand-in's renewal (${SPL_ARS_ROW%% *}) may have spent the renewal token: not renewed here" ;;
    2) ((${1:-0} >= lead * 60)) && { echo "the hub does not answer the lease: renewed anyway, no stand-in acts before $lead min"; return 0; }
       echo "the hub does not answer the lease and a stand-in may act now: not renewed here" ;;
  esac
  return 1
}
