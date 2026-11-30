#!/bin/bash
#------------------------------------------------------------------------------
# @description Install (or remove, or check) the cron line of the channel move
# @description pick-up (spec 169, csi-spl-doc/specs/169-channel-workspace-move,
# @description section 10 row T16b): ONE line in the box user's crontab running
# @description `ENV=<env> DRY_RUN=0 ./run -a do_spl_channel_move_pickup` every 5
# @description minutes, with a PATH that has /usr/local/bin (yq) and under
# @description flock -n. The pick-up acts only on the box of the orch lease
# @description (<spool root>/dispatch/lease.orch); anywhere else the tick only
# @description logs that the role is held elsewhere, so the line follows the
# @description orch role as the spawn placer's does. Tagged
# @description `# <org>-<app>:channel-move-pickup`, matched EXACTLY at the end of
# @description the line; idempotent (another ENV replaces the one line). It runs
# @description from the self-updating desk-cron checkout (<shared
# @description checkout>-desk-cron, DESK_CRON_SRC overrides; an agent worktree is
# @description refused). Dry run unless DRY_RUN=0 (prints the crontab diff).
# @param ENV (optional) - dev or prd, baked into the line; needed with install
# @param CHANNEL_MOVE_PICKUP_CRON_ACTION (optional) - install (default) | remove | check
# @param CHANNEL_MOVE_PICKUP_CRON_LOG_DIR (optional) - default /var/<org>/<org>-<app>/channel-move-pickup
# @param DESK_CRON_SRC / DESK_CRON_TRUNK (optional) - as do_spl_desk_install_service
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd ./run -a do_spl_channel_move_pickup_install_cron
# @example ENV=prd DRY_RUN=0 ./run -a do_spl_channel_move_pickup_install_cron
# @example ENV=prd CHANNEL_MOVE_PICKUP_CRON_ACTION=check ./run -a do_spl_channel_move_pickup_install_cron
#------------------------------------------------------------------------------
declare -F spl_desk_cron_checkout >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-cron-checkout.func.sh"

do_spl_channel_move_pickup_install_cron() {
  do_require_bin crontab || return 1
  local act="${CHANNEL_MOVE_PICKUP_CRON_ACTION:-install}" env="${ENV:-}" tag src run logdir line trunk="${DESK_CRON_TRUNK:-master}"
  case "$act" in install|remove|check) ;; *) do_log "FATAL CHANNEL_MOVE_PICKUP_CRON_ACTION must be install, remove or check, got: '$act'"; return 1 ;; esac
  [[ "${DRY_RUN:-1}" == 0 || "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  [[ "$trunk" =~ ^[A-Za-z0-9._/-]+$ ]] || { do_log "FATAL DESK_CRON_TRUNK is not a branch name: '$trunk'"; return 1; }
  [[ -n "$env" || "$act" != install ]] || { do_log "FATAL ENV must be set for install: dev or prd (the pick-up's hub)"; return 1; }
  [[ "${env:-prd}" == dev || "${env:-prd}" == prd ]] || { do_log "FATAL ENV must be dev or prd, got: '$env'"; return 1; }
  SPL_ORG_APP="${SPL_ORG_APP:-$(basename "$PROJ_PATH")}"; SPL_ORG_APP="${SPL_ORG_APP%-orc}"
  tag="$SPL_ORG_APP:channel-move-pickup"
  DESK_CRON_SELF_UPDATE=0 spl_desk_cron_src || return 1
  src="$SPL_DESK_CRON_SRC"
  run="$src/$SPL_ORG_APP-orc/run"
  logdir="${CHANNEL_MOVE_PICKUP_CRON_LOG_DIR:-}"
  if [[ -z "$logdir" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir logdir channel-move-pickup || { do_log "FATAL cannot derive the channel move pick-up cron log dir (no tree for spl_run_paths): set CHANNEL_MOVE_PICKUP_CRON_LOG_DIR"; return 1; }
  fi
  # shellcheck disable=SC2016 # $HOME is for the cron shell, not this one
  line="$(printf '*/5 * * * * cd %s && PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$HOME/.local/bin ENV=%s DRY_RUN=0 flock -n %s/channel-move-pickup.lock ./run -a do_spl_channel_move_pickup >> %s/cron.out 2>&1 # %s' "${run%/run}" "${env:-prd}" "$logdir" "$logdir" "$tag")"
  # shellcheck source=spl-spawn-fill-install-cron.func.sh
  declare -F _spl_run_cron_apply >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-spawn-fill-install-cron.func.sh"
  _spl_run_cron_apply "$act" "$tag" "$src" "$trunk" "$run" "$logdir" "$line" \
    "channel move pick-up" \
    "runs every 5 min as the box user (it picks up only while this machine holds the orch role)" \
    ": a move a person confirmed in the web UI waits for a hand run"
}
