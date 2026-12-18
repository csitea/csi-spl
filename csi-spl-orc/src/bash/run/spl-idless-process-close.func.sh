#!/bin/bash
#------------------------------------------------------------------------------
# @description End a process that runs in no tmux window and carries NO agent
# @description id (SPL-8449; an agent with an id: tmux-close-window.sh --agent
# @description <ID> --retire, SPL-8341). Owner rule: anything not visible via
# @description tmux cannot run. The process is named by pid AND start time, so
# @description a reused pid is refused; the owner's or the orchestrator's
# @description message id that approved this end is required and written to
# @description the log (<spool root>/.close-idless/close.log) before anything
# @description is signalled. Refused: a process under a tmux pane, one whose
# @description tree carries an agent id, tmux, init, systemd, sshd, cron, the
# @description caller. Dry run unless DRY_RUN=0.
# @param PROC_PID (optional) - the pid to end; refused (exit 2) when unset
# @param PROC_START (optional) - its start time, /proc/<pid>/stat field 22; refused (exit 2) when unset
# @param CLOSE_APPROVAL (optional) - the approving owner or orchestrator msg id; refused (exit 2) when unset
# @param DRY_RUN (optional) - 1 (default) or 0
# @example PROC_PID=4242 PROC_START=1234567 CLOSE_APPROVAL=8df2aabf ./run -a do_spl_idless_process_close
# @example PROC_PID=4242 PROC_START=1234567 CLOSE_APPROVAL=8df2aabf DRY_RUN=0 ./run -a do_spl_idless_process_close
#------------------------------------------------------------------------------
do_spl_idless_process_close() {
  local dry="${DRY_RUN:-1}" args=()
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 2; }
  [[ "$dry" == 0 ]] && args+=(--apply)
  bash "$PROJ_PATH/src/bash/features/spawn-agents/scripts/close-idless-process.sh" \
    --pid "${PROC_PID:-}" --start "${PROC_START:-}" --approval "${CLOSE_APPROVAL:-}" "${args[@]}"
}
