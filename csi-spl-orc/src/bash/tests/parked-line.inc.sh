#!/usr/bin/env bash
#------------------------------------------------------------------------------
# parked_line ASK WHY PLACE compact|full: what a caller of `./run -a
# do_spl_spawn_enqueue` reads when the hub parked the row (SPL-9351): the line
# of the real spl_spawn_q_enqueue_said through the real do_log of run.sh, in
# that log mode. Source it after test-lib.inc.sh (PROJ_ROOT, T). Not a test.
#------------------------------------------------------------------------------
parked_line() {
  # shellcheck disable=SC2016 # expanded by the inner bash
  LOG_DIR="$T" PROJ=csi-spl-orc HOST_NAME=boxa RUN_STDOUT_IS_DATA=0 RUN_LOG_COMPACT="$([[ "$4" == full ]] && echo 0 || echo 1)" bash -c '
    source <(awk "/^(do_log|_do_log_[a-z_]+)\(\) \{/, /^\}/" "$1/src/bash/run/run.sh")
    source "$1/src/bash/run/spl-spawn-enqueue.func.sh"
    spl_spawn_q_enqueue_said "$2" bug "" "$4" "$(jq -nc --arg w "$3" "{state: \"paused\", parked: \$w}")"' _ "$PROJ_ROOT" "$1" "$2" "$3" 2>&1
}
