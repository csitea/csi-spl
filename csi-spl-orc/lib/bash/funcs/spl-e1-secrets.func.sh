#!/bin/bash
# spl-e1-secrets.func.sh: no secret of a do_spl_workspace_ready_e2e run (spec 158 row E1) outlives it.

# spl_e1_secrets_rm <state>: the run's sessions, passwords and the operator
# call's files (op.body can hold the create's root key) go
spl_e1_secrets_rm() {
  rm -f -- "$1"/cookie-* "$1"/pw-* "$1/imap-pass" "$1/op.cfg" "$1/op.body"
}

# spl_e1_guard <state> <run id>: from here on an exit or a signal removes the
# secrets first; spl_e1_unguard ends it
spl_e1_guard() {
  SPL_E1_GUARD_ST="$1" SPL_E1_GUARD_RID="$2" SPL_E1_OLD_TRAPS="$(trap -p EXIT INT TERM HUP)"
  trap 'spl_e1_secrets_rm "$SPL_E1_GUARD_ST"; ! declare -F do_wait_tees >/dev/null || do_wait_tees' EXIT
  trap 'spl_e1_stopped INT 130' INT
  trap 'spl_e1_stopped TERM 143' TERM
  trap 'spl_e1_stopped HUP 129' HUP
}

# spl_e1_stopped <signal> <rc>: the secrets go, the resume is named, then exit
# through the caller's own EXIT trap
spl_e1_stopped() {
  spl_e1_secrets_rm "$SPL_E1_GUARD_ST"
  do_log "FATAL stopped by $1: the run's sessions and passwords are removed, its workspace is not; $(spl_e1_resume "$SPL_E1_GUARD_RID")"
  spl_e1_unguard
  exit "$2"
}

# spl_e1_unguard: the traps that were there before spl_e1_guard
spl_e1_unguard() {
  trap - EXIT INT TERM HUP
  eval "$SPL_E1_OLD_TRAPS"
}

# spl_e1_resume <run id> -> the command that tears a run down
spl_e1_resume() {
  echo "tear it down with: ENV=dev SPL_PRIVATE_MASTER_BOX=$SPL_PRIVATE_MASTER_BOX E1_CMD=teardown E1_RUN_ID=$1 DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e"
}
