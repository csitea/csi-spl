#!/usr/bin/env bash

#------------------------------------------------------------------------------
# @description Compare the tf-runner container DNS (Docker `# ExtServers:`)
#   with the host `/etc/resolv.conf` nameserver. On mismatch, restart the
#   three infra containers (`tf-runner`, `tpl-gen`, `conf-validator`) so they
#   pick up the host resolver (VPN/DHCP drift). Host-side action — no-op
#   inside a container, when Docker is missing, or when the tf-runner is not
#   running, so terraform apply can still proceed. The restart runs only
#   under the per-box restart lock and while the tf-runner is idle (SPL-6840):
#   busy (an exec session, e.g. terraform) or the lock held -> FATAL, nothing
#   restarted, rc 1.
# @param SKIP_CONTAINER_DNS_CHECK - 1 = skip the check entirely (default 0)
# @param CON_TF_RUNNER - override tf-runner container name
# @param CON_INF_PREFIX - override con-<org>-<app>[-<tree-slug>] prefix
# @param HOST_RESOLV_CONF - host resolv.conf path (default /etc/resolv.conf)
# @param DRY_RUN - 1 = log the restart, do not docker restart
# @param TF_RUNNER_RESTART_LOCK - the per-box restart lock file (default <var>/<org>/<app>/infra/tf-runner-restart.lock)
# @example ./run -a do_check_container_dns
# @example CON_TF_RUNNER=con-org-app-tf-runner ./run -a do_check_container_dns
#------------------------------------------------------------------------------

# The helpers this action calls, each defined by its real body: under ./run
# a not-yet-loaded lib function is a lazy stub (`_rl_load <k> <fn>`), which
# `declare -f` also reports, so a stub does not count as loaded.
_dns_helpers_loaded() {
  local f body
  for f in _dns_normalize_set _dns_host_nameservers_from_file \
    _dns_container_nameservers_from_resolv; do
    body="$(declare -f "$f" 2>/dev/null)" || return 1
    [[ "$body" == *_rl_load* ]] && return 1
  done
  return 0
}

_dns_ensure_helpers() {
  _dns_helpers_loaded && return 0
  # The helpers live in lib/bash/funcs. A bare source of this file (a test,
  # another caller) has none; under ./run they are lazy stubs. Either way,
  # source the lib and require the real bodies: a missing or broken lib
  # fails the action instead of skipping it. readlink -f: a symlinked copy
  # still finds the lib of the real tree.
  local here lib
  here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  lib="${here}/../../../lib/bash/funcs/dns-resolver-sets.func.sh"
  # shellcheck disable=SC1090
  if source "$lib" && _dns_helpers_loaded; then
    return 0
  fi
  if declare -f do_log >/dev/null 2>&1; then
    do_log "ERROR resolver-set helpers not loaded from ${lib}"
  else
    printf 'ERROR resolver-set helpers not loaded from %s\n' "$lib" >&2
  fi
  return 1
}

# Resolve con-<org>-<app>[-<tree-slug>]-tf-runner. TREE_SLUG covers the
# ws-f `main` naming; CON_TF_RUNNER wins when tests/operators set it.
_dns_tf_runner_name() {
  if [[ -n "${CON_TF_RUNNER:-}" ]]; then
    printf '%s\n' "$CON_TF_RUNNER"
    return 0
  fi
  local org="${ORG:-}" app="${APP:-}" slug="${TREE_SLUG:-}"
  local names=() n
  if [[ -n "$org" && -n "$app" ]]; then
    [[ -n "$slug" ]] && names+=("con-${org}-${app}-${slug}-tf-runner")
    names+=("con-${org}-${app}-tf-runner")
    names+=("con-${org}-${app}-main-tf-runner")
  fi
  if command -v docker >/dev/null 2>&1; then
    for n in "${names[@]}"; do
      if docker inspect "$n" >/dev/null 2>&1; then
        printf '%s\n' "$n"
        return 0
      fi
    done
  fi
  if ((${#names[@]} > 0)); then
    printf '%s\n' "${names[0]}"
    return 0
  fi
  return 1
}

_dns_wait_tf_runner() {
  local tf_con="$1"
  for _ in {1..30}; do
    if docker exec "$tf_con" true >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  do_log "ERROR ${tf_con} did not become ready after resolver restart"
  return 1
}

do_check_container_dns() {
  _dns_ensure_helpers || return 1

  _dns_check_skipped && return 0

  if [[ -z "${ORG:-}" || -z "${APP:-}" ]]; then
    if type do_resolve_oap >/dev/null 2>&1; then
      do_resolve_oap ORG 2>/dev/null || true
      do_resolve_oap APP 2>/dev/null || true
    fi
  fi

  local tf_con
  tf_con="$(_dns_tf_runner_name)" || tf_con=""
  if [[ -z "$tf_con" ]]; then
    do_log "WARN could not resolve tf-runner container name — skipping container DNS check"
    return 0
  fi

  local running
  running="$(docker inspect -f '{{.State.Running}}' "$tf_con" 2>/dev/null || true)"
  if [[ "$running" != "true" ]]; then
    do_log "WARN ${tf_con} is not running — skipping container DNS check"
    return 0
  fi

  local host_file="${HOST_RESOLV_CONF:-/etc/resolv.conf}"
  local host_ns con_blob con_ns rc
  host_ns="$(_dns_host_nameservers_from_file "$host_file")"
  con_blob="$(docker exec "$tf_con" cat /etc/resolv.conf 2>/dev/null || true)"
  if [[ -z "$con_blob" ]]; then
    do_log "WARN could not read ${tf_con} /etc/resolv.conf — skipping container DNS check"
    return 0
  fi
  con_ns="$(_dns_container_nameservers_from_resolv "$con_blob")"

  # An empty HOST set leaves nothing to compare against: skip. An empty
  # CONTAINER set under a non-empty host set ("NO EXTERNAL NAMESERVERS
  # DEFINED") is the broken state this check exists for: a mismatch.
  if [[ -z "$host_ns" ]]; then
    do_log "WARN host resolver set empty (container '${con_ns}') — skipping container DNS check"
    return 0
  fi

  if [[ "$host_ns" == "$con_ns" ]]; then
    do_log "OK container DNS matches host (${host_ns})"
    return 0
  fi

  local to_restart=()
  mapfile -t to_restart < <(_dns_infra_containers "$tf_con")

  if [[ "${DRY_RUN:-}" == "1" ]]; then
    do_log "WARN resolver changed (host ${host_ns}, container ${con_ns}) — restarted"
    do_log "INFO DRY_RUN: would docker restart ${to_restart[*]}"
    return 0
  fi

  do_log "INFO docker restart ${to_restart[*]}"
  _dns_restart_if_idle "$tf_con" "${to_restart[@]}"; rc=$?
  if ((rc == 1)); then
    do_log "FATAL resolver changed (host ${host_ns}, container ${con_ns}) but ${tf_con} ${DNS_RESTART_WHY}: not restarting ${to_restart[*]}, an apply in flight is never cut; retry when it is idle"
    return 1
  fi
  ((rc == 0)) || { do_log "ERROR docker restart failed after resolver mismatch"; return 1; }
  do_log "WARN resolver changed (host ${host_ns}, container ${con_ns}) — restarted"

  _dns_wait_tf_runner "$tf_con" || return $?
  do_log "OK infra containers ready after DNS restart"
  return 0
}

# _dns_check_skipped -> 0 (with the reason logged) when this host cannot or
# must not run the check: SKIP_CONTAINER_DNS_CHECK=1, inside a container, or
# no docker CLI / daemon.
_dns_check_skipped() {
  if [[ "${SKIP_CONTAINER_DNS_CHECK:-}" == "1" ]]; then
    do_log "INFO skipping container DNS check (SKIP_CONTAINER_DNS_CHECK=1)"
    return 0
  fi
  # The iac provision action typically runs *inside* tf-runner via docker exec. Restarting
  # ourselves from in here would kill the apply. make do-provision runs this
  # action on the host first.
  if [[ -f /.dockerenv && "${DNS_CHECK_FORCE_HOST:-}" != "1" ]]; then
    do_log "INFO skipping container DNS check (already inside a container)"
    return 0
  fi
  if ! command -v docker >/dev/null 2>&1; then
    do_log "WARN docker CLI not on PATH — skipping container DNS check"
    return 0
  fi
  if ! docker info >/dev/null 2>&1; then
    do_log "WARN Docker daemon not reachable — skipping container DNS check"
    return 0
  fi
  return 1
}

# _dns_infra_containers <tf-runner container>: the infra stack's containers
# that exist (tf-runner, tpl-gen, conf-validator under CON_INF_PREFIX), one per
# line; the tf-runner alone when none is found.
_dns_infra_containers() {
  local tf_con="$1" prefix="${CON_INF_PREFIX:-${1%-tf-runner}}" svc n found=0
  for svc in tf-runner tpl-gen conf-validator; do
    n="${prefix}-${svc}"
    if docker inspect "$n" >/dev/null 2>&1; then
      printf '%s\n' "$n"; found=1
    fi
  done
  (( found )) || printf '%s\n' "$tf_con"
}

# _dns_restart_lock_file -> the one restart lock of this box: every worktree
# derives the same <var>/<org>/<app> (spl_run_paths), so two agents' make
# targets share it. TF_RUNNER_RESTART_LOCK overrides it (tests).
_dns_restart_lock_file() {
  if [[ -n "${TF_RUNNER_RESTART_LOCK:-}" ]]; then
    printf '%s\n' "$TF_RUNNER_RESTART_LOCK"; return 0
  fi
  local here f
  if ! declare -F spl_var_app_subdir >/dev/null; then
    here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
    # shellcheck disable=SC1091
    source "${here}/../../../lib/bash/funcs/spl-run-paths.func.sh" || return 1
  fi
  spl_var_app_subdir f infra/tf-runner-restart.lock || return 1
  printf '%s\n' "$f"
}

# _dns_restart_lock_ensure -> the lock path on stdout, the file created
# (group-writable) when missing; rc 1 when there is no path. The terraform
# targets of tf-tasks.func.mk take it shared only once it exists, so
# do_check_tf_runner_dns, their prerequisite, creates it first.
_dns_restart_lock_ensure() {
  local f d
  f="$(_dns_restart_lock_file)" || return 1
  d="${f%/*}"
  [[ -d "$d" ]] || (umask 0002; mkdir -p "$d") 2>/dev/null
  [[ -e "$f" ]] || (umask 0002; : >>"$f") 2>/dev/null
  printf '%s\n' "$f"
}

# _dns_restart_lock_take -> 0 with the lock held on fd DNS_RESTART_LOCK_FD;
# 1, DNS_RESTART_WHY set, when another holder has it (a restarter, or a
# terraform target holding it shared) or it cannot be opened. Never waits.
_dns_restart_lock_take() {
  local f
  f="$(_dns_restart_lock_ensure)" || { DNS_RESTART_WHY="has no restart lock path"; return 1; }
  if [[ ! -w "$f" ]]; then
    DNS_RESTART_WHY="cannot open the restart lock ${f}"; return 1
  fi
  exec {DNS_RESTART_LOCK_FD}>>"$f"
  flock -n "$DNS_RESTART_LOCK_FD" && return 0
  exec {DNS_RESTART_LOCK_FD}>&-
  DNS_RESTART_WHY="is locked (${f} is held by another restart or terraform target)"
  return 1
}

# _dns_restart_if_idle <tf-runner> <container...>: docker restart the
# containers, holding the restart lock from the busy check to the end of the
# restart, so no other restarter acts in between. rc 0 restarted; rc 1,
# DNS_RESTART_WHY set, nothing restarted: the lock is held, or the tf-runner
# is busy (_tfdns_busy, SPL-6833: any exec session; an unreadable process
# table counts as busy); rc 2 docker restart failed. Every child runs with
# the lock fd closed ({fd}>&-), so no process outlives the lock with it.
_dns_restart_if_idle() {
  local con="$1" busy rc=0
  shift
  DNS_RESTART_WHY=""
  if ! declare -F _tfdns_busy >/dev/null; then
    # shellcheck disable=SC1091
    source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/check-tf-runner-dns.func.sh" || return 1
  fi
  _dns_restart_lock_take || return 1
  if busy="$(_tfdns_busy "$con" {DNS_RESTART_LOCK_FD}>&-)"; then
    DNS_RESTART_WHY="is busy (${busy})"; rc=1
  elif ! docker restart "$@" >/dev/null {DNS_RESTART_LOCK_FD}>&-; then
    rc=2
  fi
  exec {DNS_RESTART_LOCK_FD}>&-
  return "$rc"
}
