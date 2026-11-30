#!/usr/bin/env bash

#------------------------------------------------------------------------------
# @description Before a make do-tf-* target enters the long-lived tf-runner,
#   resolve a name INSIDE it. A runner started on another network keeps that
#   network's upstreams in Docker's embedded resolver (127.0.0.11) and every
#   terraform call then fails with "server misbehaving" (SPL-6833). On failure
#   restart the tf-runner alone, and only while nothing but its own init runs
#   in it (an apply or any other exec session in flight is never cut), then
#   re-check once; still failing, or busy: fail fast with one FATAL line.
#   The busy check and the restart run under the box's one restart lock
#   (shared with do_check_container_dns, SPL-6840): held -> FATAL, no restart.
#   Host-side: a no-op inside a container, without docker, or with no runner.
# @param SKIP_CONTAINER_DNS_CHECK - 1 = skip the check entirely (default 0)
# @param CON_TF_RUNNER - override the tf-runner container name
# @param TF_RUNNER_RESTART_LOCK - the per-box restart lock file (default <var>/<org>/<app>/infra/tf-runner-restart.lock)
# @param TF_RUNNER_DNS_PROBE_HOST - the name to resolve (default oauth2.googleapis.com, the first host every terraform google call needs)
# @example ./run -a do_check_tf_runner_dns
# @example CON_TF_RUNNER=con-org-app-tf-runner ./run -a do_check_tf_runner_dns
#------------------------------------------------------------------------------

# The container-name, skip and wait helpers live beside do_check_container_dns.
# Under ./run they are lazy stubs that load on first call; a bare source (a
# test) gets them from the sibling file.
_tfdns_ensure_helpers() {
  declare -f _dns_tf_runner_name >/dev/null 2>&1 && return 0
  local here
  here="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
  # shellcheck disable=SC1091
  source "${here}/check-container-dns.func.sh"
}

# _tfdns_resolves <con> <host> -> 0 when <host> resolves inside <con>.
_tfdns_resolves() {
  docker exec "$1" getent hosts "$2" >/dev/null 2>&1
}

# _tfdns_busy <con> -> 0, with the busy commands on stdout, when a process
# other than the container's init (and its direct children: the init's
# `sleep infinity`) runs in it: a docker exec session, e.g. terraform. Also 0
# when the process table cannot be read: unknown is never safe to restart.
_tfdns_busy() {
  local con="$1" init top busy
  init="$(docker inspect -f '{{.State.Pid}}' "$con" 2>/dev/null)" || init=""
  top="$(docker top "$con" -o pid,ppid,comm 2>/dev/null)" || top=""
  if [[ -z "$init" || -z "$top" ]]; then
    echo "process table unreadable"
    return 0
  fi
  busy="$(printf '%s\n' "$top" | awk -v i="$init" \
    'NR > 1 && $1 != i && $2 != i {print $3}' | sort -u | tr '\n' ' ')"
  [[ -n "$busy" ]] || return 1
  printf '%s\n' "${busy% }"
  return 0
}

# _tfdns_restart_and_recheck <con> <host>: one restart, only while the runner
# is idle and under the box's restart lock (_dns_restart_if_idle, SPL-6840),
# then one re-check.
_tfdns_restart_and_recheck() {
  local con="$1" host="$2" rc
  _dns_restart_if_idle "$con" "$con"; rc=$?
  if ((rc == 1)); then
    do_log "FATAL ${con} cannot resolve ${host} and ${DNS_RESTART_WHY}: not restarting it, an apply in flight is never cut; retry when it is idle"
    return 1
  fi
  if ((rc != 0)); then
    do_log "FATAL docker restart ${con} failed; ${host} does not resolve in it, so the tf target would fail"
    return 1
  fi
  do_log "WARN ${con} could not resolve ${host} (stale Docker resolver upstreams?): restarted ${con}"
  _dns_wait_tf_runner "$con" || return 1
  if _tfdns_resolves "$con" "$host"; then
    do_log "OK ${con} resolves ${host} after the restart"
    return 0
  fi
  do_log "FATAL ${con} still cannot resolve ${host} after a restart: fix the host's network or DNS, then retry"
  return 1
}

do_check_tf_runner_dns() {
  _tfdns_ensure_helpers || return 1
  _dns_check_skipped && return 0
  _dns_restart_lock_ensure >/dev/null || true
  if [[ -z "${ORG:-}" || -z "${APP:-}" ]] && type do_resolve_oap >/dev/null 2>&1; then
    do_resolve_oap ORG 2>/dev/null || true
    do_resolve_oap APP 2>/dev/null || true
  fi
  local con host="${TF_RUNNER_DNS_PROBE_HOST:-oauth2.googleapis.com}"
  con="$(_dns_tf_runner_name)" || con=""
  if [[ -z "$con" ]]; then
    do_log "WARN could not resolve the tf-runner container name: skipping the tf-runner DNS check"
    return 0
  fi
  if [[ "$(docker inspect -f '{{.State.Running}}' "$con" 2>/dev/null)" != "true" ]]; then
    do_log "WARN ${con} is not running: skipping the tf-runner DNS check"
    return 0
  fi
  if _tfdns_resolves "$con" "$host"; then
    do_log "OK ${con} resolves ${host}"
    return 0
  fi
  _tfdns_restart_and_recheck "$con" "$host"
}
