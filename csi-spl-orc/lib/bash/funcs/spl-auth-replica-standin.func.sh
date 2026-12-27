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
# (a second use revokes the sign-in). The renewing box's early renew takes
# the same lease (spl_ars_renewer_gate), so the two never race. The order is
# a rank: box n acts from lead_min - n * step_min minutes before the end, so
# the first one goes first and the next one only when it did not.
#
# Off while the cnf order is empty: then nothing here calls the hub.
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

# spl_ars_tick: the stand-in step of one replicator tick (do_spl_auth_replicator,
# under its tick lock). Nothing unless the order names this box, this box
# does not renew (box.env <login_renew.box_env_key>=0) and the hub's copy
# ends inside this box's window. Dry run: a PLAN line, no lease, no fetch.
spl_ars_tick() {
  local dry="${DRY_RUN:-1}" order rank lead step win now rcp hexp left label st
  order="$(spl_ars_order)"; [[ -n "$order" ]] || return 0
  [[ "$(_ars_renew_here)" == 0 ]] || return 0
  spl_ars_rank "$order" >/dev/null || return 0
  lead="$(spl_ars_cnf lead_min 12)"; step="$(spl_ars_cnf step_min 4)"
  [[ "$lead" =~ ^[0-9]+$ && "$step" =~ ^[0-9]+$ ]] || { _ars_say "FATAL cnf standin.lead_min and step_min must be minutes"; return 1; }
  now="${AUTH_REPLICA_NOW:-$(date +%s)}"
  rcp="$(spl_auth_replica_spool recipients --kind claude 2>&1)" || { _ars_hub_down "$order" "$now" "$(tail -n 1 <<<"$rcp")"; return 0; }
  rcp="$(grep -m 1 '^{' <<<"$rcp")"
  # the box that published the hub's copy cannot open it (own_copy): the
  # others of the order move up one place
  rank="$(spl_ars_rank "$order" "$(jq -r '.published_by // empty' <<<"$rcp" 2>/dev/null)")" || return 0
  win=$((lead - rank * step)); ((win > 0)) || return 0
  label="$(jq -r '.account_label // empty' <<<"$rcp" 2>/dev/null)"
  hexp="$(jq -r '.expires_at // empty' <<<"$rcp" | xargs -r -I{} date -u -d {} +%s 2>/dev/null)"
  [[ "$hexp" =~ ^[0-9]+$ && "$label" =~ ^acct-[0-9a-f]{8}$ ]] || return 0
  left=$((hexp - now))
  ((left < win * 60)) || return 0
  st="$(spl_auth_replica_state_dir 2>/dev/null)" || return 1
  [[ "$(cat "$st/standin.spent" 2>/dev/null)" == "$hexp" ]] && { _ars_say "the renewal of this copy failed here before (its token may be spent): not tried again"; return 0; }
  _ars_say "the hub's login $label ends in $((left / 60)) min and nobody renewed it: stand-in $((rank + 1)) of the order"
  ((dry == 0)) || { _ars_say "PLAN take the lease, renew the hub copy, publish it, install it here without the renewal token (DRY_RUN)"; return 0; }
  _ars_lease_or_say 1 || return 0
  _ars_renew "$st" "$hexp" "$label"
}

# _ars_renew_here: 1 when this box renews the login itself (box.env key of
# cnf login_renew.box_env_key, unset = login_renew.default), else 0.
_ars_renew_here() {
  local key v
  key="$(spl_auth_replica_cnf login_renew.box_env_key SPOOL_LOGIN_RENEW)"
  v="$(spl_box_key "$key")"; [[ -n "$v" ]] || v="$(spl_auth_replica_cnf login_renew.default 1)"
  echo "$v"
}

# _ars_lease_or_say <n>: spl_ars_take with its line; 0 = won.
_ars_lease_or_say() {
  local rc
  spl_ars_take "$1"; rc=$?
  case "$rc" in
    0) return 0 ;;
    1) _ars_say "the renewal is held by ${SPL_ARS_ROW%% *}: not renewed here" ;;
    2) _ars_say "WARN the hub does not answer the lease: not renewed here" ;;
    3) _ars_say "WARN ${SPL_ARS_ROW%% *} began a renewal and went silent: its token may be spent, not renewed again"
       _ars_blocker "spent:${SPL_ARS_ROW%% *}" "BLOCKED BY a stand-in renewal of the Claude login that went silent (${SPL_ARS_ROW%% *}) IN the Auth Replicator, BECAUSE its renewal token may be spent and no box may use it again. A human: run claude /login as the fleet agent user on any trusted box before the login ends; the replicator spreads it." ;;
  esac
  return 1
}

# _ars_hub_down <order> <now> <why>: the hub does not answer. The first box
# of the order sends ONE blocker per login (<state>/standin.blocked) once
# the login here ends within cnf standin.blocker_lead_min (75) minutes.
_ars_hub_down() {
  local lead exp user left
  _ars_say "WARN the hub does not answer ($3): no stand-in renewal"
  [[ "$(spl_ars_rank "$1")" == 0 ]] || return 0
  lead="$(spl_ars_cnf blocker_lead_min 75)"; [[ "$lead" =~ ^[0-9]+$ ]] || lead=75
  user="$(spl_auth_replica_agent_user 2>/dev/null)" || return 0
  read -r _ exp _ < <(spl_auth_replica_cred "$user" stat 2>/dev/null)
  [[ "$exp" =~ ^[0-9]+$ ]] && left=$((exp / 1000 - $2)) && ((left < lead * 60)) || return 0
  _ars_blocker "hub:$exp" "BLOCKED BY the hub not answering IN the Auth Replicator, BECAUSE the Claude login ends at $(_ar_utc "$exp") (in $((left / 60)) min) and no stand-in can renew it without the hub. A human, before then: bring the hub back, or run claude /login as the fleet agent user on any trusted box (the replicator spreads it once the hub answers)."
}

# _ars_blocker <key> <body>: one spool blocker to the dispatch lease holder
# per key (<state>/standin.blocked); AUTH_REPLICA_SEND (tests) is the sender.
_ars_blocker() {
  local st to from tag
  st="$(spl_auth_replica_state_dir 2>/dev/null)" || return 0
  [[ "$(cat "$st/standin.blocked" 2>/dev/null)" == "$1" ]] && return 0
  declare -F _lc_alert_to >/dev/null || source "$PROJ_PATH/src/bash/run/spl-agent-login-check.func.sh"
  _lc_deps; SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"; tag="$(spl_box_key SPOOL_BOX_TAG)"
  to="$(LC_TAG="$tag" _lc_alert_to 2>/dev/null)"; from="$(_lc_alert_from 2>/dev/null)"
  if [[ "${DRY_RUN:-1}" != 0 ]]; then _ars_say "PLAN blocker to ${to:-orchestrator}: $2"; return 0; fi
  SPOOL_ROOT="$SPOOL_ROOT" SPOOL_ASKS=0 bash "${AUTH_REPLICA_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}" \
    --from "${from:-orchestrator}" --to "${to:-orchestrator}" --kind blocker --task dispatch-auth-replica-standin --no-ask --body "$2" >/dev/null 2>&1 ||
    { _ars_say "WARN the blocker to ${to:-orchestrator} was not sent"; return 0; }
  printf '%s\n' "$1" >"$st/standin.blocked"
  _ars_say "BLOCKER sent to ${to:-orchestrator}: $2"
}

# _ars_renew <state dir> <hub expiry s> <label>: fetch with the token, mark
# the token in use (BOX-2), renew, publish, install without the token. The
# 0700 dir is removed on every path.
_ars_renew() {
  local st="$1" hexp="$2" label="$3" d f out rc user nexp fexp ARS_UNPUBLISHED=0
  user="$(spl_auth_replica_agent_user 2>&1)" || { _ars_say "$user"; return 2; }
  d="$(spl_auth_replica_tmpdir)" || { _ars_say "FATAL no private temp directory"; return 1; }
  f="$d/$(spl_auth_replica_files files | sed -n 1p)"
  out="$(_ar_fetch "$d")" || { rm -rf -- "$d"; _ars_say "not renewed: the fetch says $out"; return 0; }
  fexp="$(jq -r '.claudeAiOauth.expiresAt // 0' "$f" 2>/dev/null)"; [[ "$fexp" =~ ^[0-9]+$ ]] || fexp=0
  if ((fexp / 1000 - hexp > 60 || hexp - fexp / 1000 > 60)); then
    rm -rf -- "$d"; _ars_say "the fetched copy is not the one about to end: renewed meanwhile, nothing to do"; return 0
  fi
  _ars_lease_or_say 2 || { rm -rf -- "$d"; return 0; }
  printf '%s\n' "$hexp" >"$st/standin.spent"
  (umask 077 && spl_auth_replica_cred "$user" renewfrom <"$f" >"$f.new" 2>"$d/err"); rc=$?
  if ((rc != 0)); then
    out="$(tail -n 1 "$d/err")"; rm -rf -- "$d"
    if ((rc == 3)); then rm -f -- "$st/standin.spent"; spl_ars_take 1 >/dev/null; _ars_say "not started ($out): the token was not used, tried again at the next tick"; return 0; fi
    _ars_say "FAILED the renewal ($out): its token may be spent, never tried again"; return 1
  fi
  mv -f -- "$f.new" "$f"; nexp="$(jq -r '.claudeAiOauth.expiresAt' "$f")"
  _ars_say "renewed the hub's login $label, now ends $(_ar_utc "$nexp")"
  _ars_publish "$d" "$label" "$nexp" ||
    { ARS_UNPUBLISHED=1; _ars_say "WARN the renewed login is not on the hub: installed here WITH its token, this box's publisher sends it at its next tick"; }
  _ars_install "$st" "$d" "$user" "$out"
  rm -rf -- "$d"
}

# _ars_publish <dir> <label> <expiresAt ms>: the renewed copy to the hub, as
# a renewal (the same account, a later expiry), up to 3 tries; rc 1 = not
# stored (the token then stays in <dir>, the caller keeps it).
_ars_publish() {
  local n out
  for n in 1 2 3; do
    out="$(spl_auth_replica_spool publish --kind claude --dir "$1" --account "$2" --expires-at "$3" 2>&1)" &&
      { _ars_say "published the renewed login $2 (try $n)"; return 0; }
    _ars_say "WARN the publish failed (try $n): $(tail -n 1 <<<"$out")"
    [[ "$out" =~ refused: ]] && return 1
    sleep "${AUTH_REPLICA_RETRY_S:-5}"
  done
  return 1
}

# _ars_install <state dir> <dir> <user> <fetch answer>: the renewed login
# here, through the replicator's own install (strip, sync, fetched.sha, the
# seats' resume). A copy the hub did not take keeps its token (no strip).
_ars_install() {
  local here
  here="$(spl_box_key SPOOL_BOX_TAG)"
  AR_STANDIN_KEEP_TOKEN="${ARS_UNPUBLISHED:-0}" _ar_install "$1" "$2" "$3" "$here" 0 "$4"
}
