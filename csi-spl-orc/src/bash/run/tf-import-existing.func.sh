#!/bin/bash
#------------------------------------------------------------------------------
# @description Import the live objects of a terraform step into its state,
#   THROUGH the tf-runner: for each row of tf-import-table.sh <step> that is
#   not already in state, `docker exec con-<org>-<app>-tf-runner ./run -a
#   do_tf_import` (the same call as `make do-tf-import`). IMPORT ONLY, never
#   apply. Idempotent: an address already in state (read with do_tf_state_list
#   in the same container) is skipped; a failed import (NotFound: not live) is
#   reported and skipped, non-fatal -- the next apply creates it.
#   A NEW TOOL, not a csi-rel port (csi-rel has no importer for these steps);
#   its model is csi-rel's tf-030 importer.
#   Steps: 040-cloud-sql-postgres.
#   Every exec runs under the box's tf-runner restart lock, held shared
#   (SPL-6854), so a DNS-check restart never cuts an import in flight.
# @param ENV (required) - dev or prd
# @param STEP (required) - 040-cloud-sql-postgres
# @param DRY_RUN - 1 = read the state and print the plan, import nothing [default: 0]
# @param CON_TF_RUNNER - tf-runner container [default: con-<ORG>-<APP>-tf-runner]
# @param TF_RUNNER_RESTART_LOCK - the per-box restart lock file [default: <var>/<org>/<app>/infra/tf-runner-restart.lock]
# @param TF_RUNNER_LOCK_WAIT_S - seconds to wait while a restart holds the lock, then rc 75 [default: 300]
# @example ENV=dev STEP=040-cloud-sql-postgres DRY_RUN=1 ./run -a do_tf_import_existing
# @example ENV=prd STEP=040-cloud-sql-postgres ./run -a do_tf_import_existing
#------------------------------------------------------------------------------
# do_tf_import (iac) reports its verdict only in its log line, not in its exit
# code. The iac do_log rewrites that line: `do_log "OK Resource imported
# successfully: T -> I"` prints `[OK] <date> [<proj>][@<host>] [<pid>]
# Resource imported successfully: T -> I` -- the leading "OK" moves into a
# tag, so match the message text, and treat its FATAL twin as a failure.
_tf_import_succeeded() { # <do_tf_import output>
  printf '%s\n' "$1" | grep -F "Resource imported successfully:" >/dev/null &&
    ! printf '%s\n' "$1" | grep -F "Failed to import resource:" >/dev/null
}

do_tf_import_existing() {
  local env_name="${ENV:-}" step="${STEP:-}" dry_run="${DRY_RUN:-0}"
  case "$env_name" in
    dev|prd) ;;
    *) do_log "FATAL ENV must be one of dev|prd (got '${env_name}')"; return 1 ;;
  esac
  case "$step" in
    040-cloud-sql-postgres) ;;
    *) do_log "FATAL STEP must be 040-cloud-sql-postgres (got '${step}')"; return 1 ;;
  esac

  # tfvars from THIS checkout (as do_tf_030_import_existing_cloud_run does).
  local orc_dir root
  orc_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
  root="$(cd "${orc_dir}/.." && pwd)"
  local table_sh="${orc_dir}/src/bash/scripts/tf-import-table.sh"
  local vars="${root}/csi-spl-cnf/csi-spl/${env_name}/tf/${step}.vars.tfvars"
  [[ -f "$vars" ]] || { do_log "FATAL missing tfvars $vars"; return 1; }

  local table
  table="$(sh "$table_sh" "$step" "$vars")" || { do_log "FATAL no import table for ${step}"; return 1; }

  # ORG / APP / container exactly as the tf-tasks make targets derive them.
  local org app
  declare -F _tf_plan_ref_oap >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/tf-plan-ref.func.sh"
  org="$(_tf_plan_ref_oap ORG "$root" "$orc_dir")"
  app="$(_tf_plan_ref_oap APP "$root" "$orc_dir")"
  local con="${CON_TF_RUNNER:-con-${org}-${app}-tf-runner}"

  command -v docker >/dev/null 2>&1 || { do_log "FATAL docker is required"; return 1; }
  docker ps --format '{{.Names}}' | grep -xF "$con" >/dev/null || {
    do_log "FATAL tf-runner ${con} is not running (bring the orc stack up first)"
    return 1
  }

  _tf_import_under_lock _tf_import_existing_rows "$con" "$org" "$app" "$env_name" "$step" "$dry_run" "$table"
}

# _tf_import_under_lock <cmd...>: run <cmd> holding the box's tf-runner
# restart lock SHARED (SPL-6854), the lock every tf-tasks target takes
# ($(TF_RUNNER_LOCKED), SPL-6840), so a DNS-check restart is refused while
# the imports run. Waits only while a restart holds it (TF_RUNNER_LOCK_WAIT_S,
# default 300 s), then rc 75. It creates the lock file when missing (no
# make prerequisite has run here); one that cannot be read -> runs unlocked.
_tf_import_under_lock() {
  local f fd rc
  if ! declare -F _dns_restart_lock_ensure >/dev/null; then
    # shellcheck disable=SC1091
    source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/check-container-dns.func.sh" || return 1
  fi
  f="$(_dns_restart_lock_ensure)" || f=""
  if [[ -z "$f" || ! -r "$f" ]]; then
    "$@"; return
  fi
  exec {fd}<"$f"
  if ! flock -s -w "${TF_RUNNER_LOCK_WAIT_S:-300}" "$fd"; then
    exec {fd}<&-
    do_log "FATAL the tf-runner restart lock ${f} stayed held by a restart: importing nothing"
    return 75
  fi
  "$@"; rc=$?
  exec {fd}<&-
  return "$rc"
}

# _tf_import_existing_rows <con> <org> <app> <env> <step> <dry_run> <table>
_tf_import_existing_rows() {
  local con="$1" org="$2" app="$3" env_name="$4" step="$5" dry_run="$6" table="$7"

  local -a dexec=(docker exec -e "ORG=${org}" -e "ENV=${env_name}" -e "APP=${app#*-}" -e "STEP=${step}")

  do_log "INFO STATE LIST ${step} env=${env_name} via ${con}"
  local in_state
  if ! in_state="$("${dexec[@]}" "$con" ./run -a do_tf_state_list 2>&1)"; then
    do_log "FATAL do_tf_state_list failed for ${step} ${env_name}; importing nothing"
    printf '%s\n' "$in_state" | tail -n 5 >&2
    return 1
  fi

  local imported=0 skipped=0 failed=0 planned=0 addr id out
  while IFS=$'\t' read -r addr id; do
    [[ -n "$addr" ]] || continue
    if printf '%s\n' "$in_state" | grep -xF "$addr" >/dev/null; then
      echo "SKIP  already in state: $addr"
      skipped=$((skipped + 1))
      continue
    fi
    if [[ "$dry_run" == "1" ]]; then
      echo "PLAN  $addr  <-  $id"
      planned=$((planned + 1))
      continue
    fi
    echo "IMPORT $addr  <-  $id"
    out="$("${dexec[@]}" -e "TARGET=${addr}" -e "ID=${id}" "$con" ./run -a do_tf_import 2>&1)"
    if _tf_import_succeeded "$out"; then
      echo "OK    imported $addr"
      imported=$((imported + 1))
    else
      echo "WARN  could not import $addr (not live? -- skipped, non-fatal):"
      printf '%s\n' "$out" | grep -iE 'error|fatal' | sed -n 1,3p
      failed=$((failed + 1))
    fi
  done <<<"$table"

  echo "----------------------------------------------------------------"
  echo "${step} ${env_name}: imported=$imported skipped=$skipped failed=$failed planned=$planned"
  echo "Next: ENV=${env_name} STEP=${step} make do-tf-plan. This action never applies."
  return 0
}
