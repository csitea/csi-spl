#!/bin/bash
#------------------------------------------------------------------------------
# @description Install (or remove, or check) the box-exec receiver (SPL-7994):
# @description ONE line in the box user's crontab running
# @description features/spawn-agents/scripts/box-exec.sh --serve every minute.
# @description Each tick runs the allow-listed ./run actions (cnf
# @description env.box.exec_allow) that the fleet's orch lease holder, or a role
# @description seat of a box in BOX_EXEC_FROM_BOXES, asked for through the spool
# @description (box-exec.sh --box <this box> on any machine), and replies with
# @description the exit and the output tail. Never a free shell: an action not
# @description on the list is refused. Inert while the list is empty. Tagged
# @description `# <org>-<app>:box-exec`, matched EXACTLY at the end of the line;
# @description idempotent. It points at the same self-updating checkout as the
# @description desk reconcile (<shared checkout>-desk-cron, DESK_CRON_SRC
# @description overrides; an agent worktree is refused). The line does NOT
# @description self-update (DESK_CRON_SELF_UPDATE defaults to 0 here).
# @description Dry run unless DRY_RUN=0 (prints the crontab diff).
# @param BOX_EXEC_CRON_ACTION (optional) - install (default) | remove | check
# @param CRON_REMOVE (optional) - 1 = BOX_EXEC_CRON_ACTION=remove
# @param BOX_EXEC_CRON_LOG_DIR (optional) - default /var/<org>/<org>-<app>/box-exec
# @param DESK_CRON_SRC / DESK_CRON_SELF_UPDATE / DESK_CRON_TRUNK (optional) - as do_spl_desk_install_service
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_box_exec_install_cron
# @example DRY_RUN=0 ./run -a do_spl_box_exec_install_cron
# @example BOX_EXEC_CRON_ACTION=check ./run -a do_spl_box_exec_install_cron
#------------------------------------------------------------------------------
declare -F spl_desk_cron_update_pre >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-cron-lock.func.sh"
declare -F spl_desk_cron_checkout >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-cron-checkout.func.sh"

do_spl_box_exec_install_cron() {
  do_require_bin crontab || return 1
  local act="${BOX_EXEC_CRON_ACTION:-install}"
  [[ "${CRON_REMOVE:-0}" == 1 ]] && act=remove
  case "$act" in install|remove|check) ;; *) do_log "FATAL BOX_EXEC_CRON_ACTION must be install, remove or check, got: '$act'"; return 1 ;; esac
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  SPL_ORG_APP="${SPL_ORG_APP:-$(basename "$PROJ_PATH")}"; SPL_ORG_APP="${SPL_ORG_APP%-orc}"

  local tag src script logdir line ns pre="" trunk="${DESK_CRON_TRUNK:-master}"
  tag="$SPL_ORG_APP:box-exec"
  DESK_CRON_SELF_UPDATE="${DESK_CRON_SELF_UPDATE:-0}" spl_desk_cron_src || return 1
  src="$SPL_DESK_CRON_SRC"
  script="$src/$SPL_ORG_APP-orc/src/bash/features/spawn-agents/scripts/box-exec.sh"
  logdir="${BOX_EXEC_CRON_LOG_DIR:-}"
  if [[ -z "$logdir" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir logdir box-exec || { do_log "FATAL cannot derive the box-exec receiver cron log dir (no tree for spl_run_paths): set BOX_EXEC_CRON_LOG_DIR"; return 1; }
  fi
  [[ "$trunk" =~ ^[A-Za-z0-9._/-]+$ ]] || { do_log "FATAL DESK_CRON_TRUNK is not a branch name: '$trunk'"; return 1; }
  [[ "$SPL_DESK_CRON_SELF_UPDATE" == 1 ]] &&
    pre="$(spl_desk_cron_update_pre "$src" "$trunk")"
  ns="$(spl_cron_no_stack_pre "$src/$SPL_ORG_APP-orc" "$logdir/cron.lock")" || return 1
  line="$(printf '* * * * * %s%s%s --serve >> %s/cron.out 2>&1 # %s' "$pre" "$ns" "$script" "$logdir" "$tag")"
  # shellcheck source=setup-box-stats-cron.func.sh
  declare -F _spl_simple_cron_apply >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/setup-box-stats-cron.func.sh"
  _spl_simple_cron_apply "$act" "$tag" "$src" "$trunk" "$script" "$logdir" "$line" \
    "box-exec receiver" "runs every minute as the box user" \
    ": exec requests to this box wait until they expire" ""
}
