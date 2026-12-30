#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 158 row E1 (section 10.8): ONE e2e on DEV, from the create
# @description to an answered post, with no agent step: U1..U6 of section
# @description 10.1 in order, each step's time since the create printed and
# @description kept in <state>/results.tsv (the commit body of the row).
# @description   U1 POST /v1/operator/workspaces (the operator route, which
# @description      admits only an admin session of the operator workspace:
# @description      the cnf join-check admin, env.box.join_check_email in
# @description      join_check_tenant, signed in once with the password in
# @description      E1_ADMIN_PW_FILE; never printed, never reset) answers 201, invite.status invited, invite.mail
# @description      neither not_sent, not_configured nor send_failed; the
# @description      invitee is a fresh plus-address of the cnf relay mailbox
# @description   U2 the invite mail is read over IMAP and the invitee signs up
# @description      and in with the workspace; readiness invite = accepted
# @description   U3 readiness host = ready (wf 40, fed by the master box's
# @description      reserve cron), then the invitee signs in on
# @description      https://<workspace>.<fqdn> with no hop to another host;
# @description      the time is set against the 60 min target
# @description   U4 readiness docs = ok and its Docs answers the member 200
# @description   U5 the member posts in the lobby; readiness pin = ok (the
# @description      post is stored with an env_sig, box-wui is the hub's key)
# @description   U6 readiness first_answer = answered within 180 s of the
# @description      post (R4); seats = seated, and when within 5 min (R1)
# @description A step that does not reach its state in its budget FAILS with
# @description the readiness step's state, detail and row (what the operator
# @description page, row V2, shows) and the run stops there.
# @description The workspace is a synthetic hidden slug rdy-<8 hex>, never an
# @description e2e* one (that would skip the reserve path), kept only in the
# @description 0700 state dir. TEARDOWN (always, unless E1_KEEP=1): the
# @description workspace row is deleted (its host row turns removing; one with
# @description no placeholder, never mapped, is closed as removed), the run
# @description waits for wf 40 to mark it removed and trunk's cnf not to map it,
# @description then drops the overlay line under the overlay lock and marks
# @description the reserve unpublished, so its next cron run sets the secret.
# @description A trunk cnf that does not read stops it before the delete.
# @description E1_CMD=teardown resumes that for a kept or killed run. The run's
# @description sessions and passwords go when it ends or is stopped by a
# @description signal, and first thing in E1_CMD=teardown. Runs only on the
# @description overlay's master box (the secret write, spec 10.8), as the box
# @description owner user. Dry run unless DRY_RUN=0. Engine:
# @description csi-spl-orc/src/bash/scripts/workspace-ready-e2e.py; the steps, the
# @description readiness reads and the teardown: lib/bash/funcs/spl-e1-*.func.sh.
# @param ENV (required) - dev only
# @param E1_CMD (optional) - run (default) or teardown (needs E1_RUN_ID)
# @param E1_RUN_ID (optional) - the run id, [a-z0-9-]{1,40}; default a UTC stamp
# @param E1_HOST_WAIT (optional) - seconds U3 waits for the host, default 5400
# @param E1_STEP_WAIT (optional) - seconds U2, U4 and U5 wait for their state, default 300
# @param E1_ANSWER_WAIT (optional) - seconds U6 waits for the answer, default 180 (R4)
# @param E1_TEARDOWN_WAIT (optional) - seconds the teardown waits for wf 40's remove, default 3600
# @param E1_POLL (optional) - seconds between readiness reads, default 20
# @param E1_ADMIN_PW_FILE (optional) - the join-check admin's password file (mode 600 or 400, no symlink), no default; needed with DRY_RUN=0 for E1_CMD=run
# @param E1_KEEP (optional) - 1: no teardown (resume it with E1_CMD=teardown)
# @param SPL_PRIVATE_MASTER_BOX (required) - the box id that holds the master private overlay; no default
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev SPL_PRIVATE_MASTER_BOX=<box> ./run -a do_spl_workspace_ready_e2e
# @example ENV=dev SPL_PRIVATE_MASTER_BOX=<box> DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e
# @example ENV=dev SPL_PRIVATE_MASTER_BOX=<box> E1_CMD=teardown E1_RUN_ID=20261130t0400z DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e
#------------------------------------------------------------------------------
do_spl_workspace_ready_e2e() {
  do_require_bin yq jq python3 curl gcloud psql flock git || return 1
  [[ "${ENV:-}" == dev ]] || { do_log "FATAL do_spl_workspace_ready_e2e runs on dev only (ENV=dev), got '${ENV:-}'"; return 1; }
  local master="${SPL_PRIVATE_MASTER_BOX:-}" here cmd="${E1_CMD:-run}" dry=1
  [[ -n "$master" ]] || { do_log "FATAL SPL_PRIVATE_MASTER_BOX is not set: the box id of the master private overlay (no default)"; return 1; }
  here="$(spl_desk_box_default)"
  [[ "$here" == "$master" ]] ||
    { do_log "FATAL this box ($here) does not hold the master private overlay (box $master): E1 runs there (spec 158 10.8, the secret write)"; return 1; }
  [[ "$cmd" == run || "$cmd" == teardown ]] || { do_log "FATAL E1_CMD must be run or teardown, got '$cmd'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local rid="${E1_RUN_ID:-}"
  [[ -n "$rid" || "$cmd" == run ]] || { do_log "FATAL E1_CMD=teardown needs E1_RUN_ID (the run's state dir name)"; return 1; }
  [[ -n "$rid" ]] || rid="$(date -u +%Y%m%dt%H%M%Sz)"
  [[ "$rid" =~ ^[a-z0-9-]{1,40}$ ]] || { do_log "FATAL E1_RUN_ID must be [a-z0-9-]{1,40}, got '$rid'"; return 1; }
  if (( dry )); then
    do_log "INFO DRY_RUN would $cmd E1 run $rid on dev: create a synthetic hidden workspace through the operator route, then U1..U6 with the readiness route, then the teardown"
    do_log "OK DRY_RUN nothing was called. Re-run with DRY_RUN=0"
    return 0
  fi
  do_spl_cloud_cnf || return 1
  [[ "$cmd" == teardown ]] || spl_e1_admin_pw_ok || return 1
  local st="$SPL_STATE_DIR/workspace-ready-e2e/$rid"
  if [[ "$cmd" == teardown ]]; then
    [[ -s "$st/run.env" ]] || { do_log "FATAL no run $rid ($st/run.env)"; return 1; }
    spl_e1_secrets_rm "$st" || { do_log "FATAL the sessions and passwords of run $rid were not removed ($st)"; return 1; }
  fi
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_th_private_lib && spl_private_require || return 1
  [[ "$cmd" != teardown ]] || { spl_e1_teardown "$st"; return; }
  [[ ! -e "$st" ]] || { do_log "FATAL run $rid exists ($st): pick another E1_RUN_ID"; return 1; }
  ( umask 077; mkdir -p "$st" ) || return 1
  local rc=0
  spl_e1_guard "$st" "$rid"
  spl_e1_run "$st" "$rid" || rc=1
  spl_e1_secrets_rm "$st" || rc=1
  spl_e1_unguard
  if [[ "${E1_KEEP:-0}" == 1 ]]; then
    do_log "INFO E1_KEEP=1: the workspace stays; $(spl_e1_resume "$rid")"
  else
    spl_e1_teardown "$st" || rc=1
  fi
  spl_e1_report "$st"
  return "$rc"
}

# spl_e1_admin_pw_ok: E1_ADMIN_PW_FILE is set, a readable non-empty file, no
# symlink, closed to group and others; the cnf names the join-check admin. No
# line names the path
spl_e1_admin_pw_ok() {
  local f="${E1_ADMIN_PW_FILE:-}"
  [[ -n "$f" ]] || { do_log "FATAL E1_ADMIN_PW_FILE is not set: the operator route needs the join-check admin's session (no default path)"; return 1; }
  [[ -f "$f" && -r "$f" && -s "$f" && ! -L "$f" ]] || { do_log "FATAL the file E1_ADMIN_PW_FILE names is missing, empty, unreadable or a symlink"; return 1; }
  [[ "$(stat -c %a "$f")" =~ ^[46]00$ ]] || { do_log "FATAL the file E1_ADMIN_PW_FILE names is open to its group or others (mode $(stat -c %a "$f")): 600 or 400 only"; return 1; }
  E1_ADMIN_EMAIL="$(yq -r '.env.box.join_check_email // ""' "$SPL_CNF")"
  E1_ADMIN_TENANT="$(yq -r '.env.box.join_check_tenant // ""' "$SPL_CNF")"
  [[ -n "$E1_ADMIN_EMAIL" && -n "$E1_ADMIN_TENANT" ]] || { do_log "FATAL cnf env.box.join_check_email / join_check_tenant is not set in $SPL_CNF"; return 1; }
  export E1_ADMIN_EMAIL E1_ADMIN_TENANT E1_ADMIN_PW_FILE
}

# spl_e1_run <state> <run id>: U1..U6 in order; the first step that fails ends
# the run (rc 1); the caller removes its secrets. <state>/run.env keeps the
# slug, the invitee and t0.
spl_e1_run() {
  local st="$1" rid="$2" user slug email
  user="$(yq -r '.env.mail.env.SPOOL_HUB_MAIL_SMTP_USER // ""' "$SPL_CNF")"
  [[ "$user" =~ ^[^@+]+@[^@]+$ ]] || { do_log "FATAL no mail.env.SPOOL_HUB_MAIL_SMTP_USER mailbox in the $ENV cnf (got '$user')"; return 1; }
  slug="rdy-$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
  email="${user%@*}+rdy-$rid@${user#*@}"
  printf 'slug=%s\nemail=%s\nt0=%s\n' "$slug" "$email" "$(date +%s)" >"$st/run.env"
  : >"$st/results.tsv"; : >"$st/seen.tsv"
  spl_e1_engine_env "$st" "$slug" "$email" "$user" || return 1
  do_log "INFO E1 run $rid on dev: hub $SPL_HUB_URL, the workspace and the invitee are in $st/run.env"
  spl_e1_engine "$st" admin-login ||
    { do_log "FATAL the operator admin did not sign in ($(jq -c . "$st/admin-login.json" 2>/dev/null)): stop; no password reset without the orchestrator"; return 1; }
  spl_e1_u1 "$st" "$slug" "$email" && spl_e1_u2 "$st" && spl_e1_u3 "$st" &&
    spl_e1_u4 "$st" && spl_e1_u5 "$st" && spl_e1_u6 "$st"
}

# spl_e1_report <state>: the result lines, one per step, for the commit body
spl_e1_report() {
  [[ -s "$1/results.tsv" ]] || return 0
  do_log "INFO E1 results (seconds since the create), $1/results.tsv:"
  awk -F'\t' '{ printf "  %s %s +%ss %s\n", $1, $2, $3, $4 }' "$1/results.tsv"
}
