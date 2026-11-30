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
# @description workspace row is deleted (its host row turns removing; a host
# @description never mapped is closed as removed), the run waits for wf 40 to
# @description remove a mapped host and trunk's cnf to drop its placeholder,
# @description then drops the overlay line under the overlay lock and marks
# @description the reserve unpublished, so its next cron run sets the secret.
# @description E1_CMD=teardown resumes that for a kept run. Runs only on the
# @description overlay's master box (the secret write, spec 10.8), as the box
# @description owner user. Dry run unless DRY_RUN=0. Engine:
# @description csi-spl-orc/src/bash/scripts/workspace-ready-e2e.py.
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
# @param SPL_PRIVATE_MASTER_BOX (optional) - default sat
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev ./run -a do_spl_workspace_ready_e2e
# @example ENV=dev DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e
# @example ENV=dev E1_CMD=teardown E1_RUN_ID=20261130t0400z DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e
#------------------------------------------------------------------------------
do_spl_workspace_ready_e2e() {
  do_require_bin yq jq python3 curl gcloud psql flock git || return 1
  [[ "${ENV:-}" == dev ]] || { do_log "FATAL do_spl_workspace_ready_e2e runs on dev only (ENV=dev), got '${ENV:-}'"; return 1; }
  local master="${SPL_PRIVATE_MASTER_BOX:-sat}" here cmd="${E1_CMD:-run}" dry=1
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
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_th_private_lib && spl_private_require || return 1
  local st="$SPL_STATE_DIR/workspace-ready-e2e/$rid"
  if [[ "$cmd" == teardown ]]; then
    [[ -s "$st/run.env" ]] || { do_log "FATAL no run $rid ($st/run.env)"; return 1; }
    spl_e1_teardown "$st"
    return
  fi
  [[ ! -e "$st" ]] || { do_log "FATAL run $rid exists ($st): pick another E1_RUN_ID"; return 1; }
  ( umask 077; mkdir -p "$st" ) || return 1
  local rc=0
  spl_e1_run "$st" "$rid" || rc=1
  if [[ "${E1_KEEP:-0}" == 1 ]]; then
    do_log "INFO E1_KEEP=1: the workspace stays; tear it down with: ENV=dev E1_CMD=teardown E1_RUN_ID=$rid DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e"
  else
    spl_e1_teardown "$st" || rc=1
  fi
  spl_e1_report "$st"
  return "$rc"
}

# spl_e1_admin_pw_ok: E1_ADMIN_PW_FILE is set, a readable non-empty file, no
# symlink, closed to group and others; the cnf names the join-check admin
spl_e1_admin_pw_ok() {
  local f="${E1_ADMIN_PW_FILE:-}"
  [[ -n "$f" ]] || { do_log "FATAL E1_ADMIN_PW_FILE is not set: the operator route needs the join-check admin's session (no default path)"; return 1; }
  [[ -r "$f" && -s "$f" && ! -L "$f" ]] || { do_log "FATAL E1_ADMIN_PW_FILE $f is missing, empty, unreadable or a symlink"; return 1; }
  [[ "$(stat -c %a "$f")" =~ ^[46]00$ ]] || { do_log "FATAL E1_ADMIN_PW_FILE $f is open to its group or others (mode $(stat -c %a "$f")): 600 or 400 only"; return 1; }
  E1_ADMIN_EMAIL="$(yq -r '.env.box.join_check_email // ""' "$SPL_CNF")"
  E1_ADMIN_TENANT="$(yq -r '.env.box.join_check_tenant // ""' "$SPL_CNF")"
  [[ -n "$E1_ADMIN_EMAIL" && -n "$E1_ADMIN_TENANT" ]] || { do_log "FATAL cnf env.box.join_check_email / join_check_tenant is not set in $SPL_CNF"; return 1; }
  export E1_ADMIN_EMAIL E1_ADMIN_TENANT E1_ADMIN_PW_FILE
}

# spl_e1_op_call <state> <METHOD> <PATH> [JSON]: the operator route with the
# admin's session (<state>/cookie-admin, never on argv); sets
# SPL_HUB_OP_STATUS / SPL_HUB_OP_BODY as spl_hub_operator_call does
spl_e1_op_call() {
  local st="$1" method="$2" path="$3" body="${4:-}" cfg="$1/op.cfg" out="$1/op.body" code rc=0
  [[ -s "$st/cookie-admin" ]] || { do_log "FATAL no operator session ($st/cookie-admin)"; return 1; }
  ( umask 077; printf 'header = "Cookie: %s"\n' "$(cat "$st/cookie-admin")" >"$cfg" )
  local -a args=(-sS -m 30 -o "$out" -w '%{http_code}' -K "$cfg" -X "$method")
  [[ -n "$body" ]] && args+=(-H 'Content-Type: application/json' --data "$body")
  code="$(umask 077; curl "${args[@]}" "$SPL_HUB_URL$path" 2>/dev/null)" || rc=$?
  rm -f "$cfg"
  (( rc == 0 )) && [[ -n "$code" ]] || { rm -f "$out"; do_log "FATAL no HTTP response from $SPL_HUB_URL$path"; return 1; }
  SPL_HUB_OP_STATUS="$code"
  SPL_HUB_OP_BODY="$(cat "$out" 2>/dev/null)"
  rm -f "$out"
}

# spl_e1_run <state> <run id>: U1..U6 in order; the first step that fails ends
# the run (rc 1). <state>/run.env keeps the slug, the invitee and t0.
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
    { do_log "FATAL the operator admin did not sign in ($(jq -c . "$st/admin-login.json" 2>/dev/null)): stop; no password reset without the orchestrator"; spl_m3_imap_forget; return 1; }
  spl_e1_u1 "$st" "$slug" "$email" && spl_e1_u2 "$st" && spl_e1_u3 "$st" &&
    spl_e1_u4 "$st" && spl_e1_u5 "$st" && spl_e1_u6 "$st"
  local rc=$?
  spl_m3_imap_forget
  rm -f "$st"/cookie-* "$st"/pw-*
  return "$rc"
}

# spl_e1_engine_env <state> <slug> <email> <mailbox>: the M3_* env of the engine
spl_e1_engine_env() {
  local st="$1" host api
  spl_cnf_api_fqdn api || return 1
  host="$(yq -r '.env.mail.env.SPOOL_HUB_MAIL_SMTP_HOST // ""' "$SPL_CNF")"
  export M3_HUB_URL="https://$api" M3_AUTH_URL="https://$api" M3_TENANT="$2" M3_STATE="$st" \
    M3_HUMAN_EMAIL="$3" M3_OUTSIDER_EMAIL="" M3_NOTIFY_CMD="" M3_ROOT_KEY="" M3_SPOOL="" \
    M3_IMAP_USER="$4" M3_IMAP_HOST="${M3_IMAP_HOST:-imap.${host#smtp.}}" M3_IMAP_PASS_FILE="$st/imap-pass" \
    E1_HOST_URL="https://$2.$SPL_FQDN"
  spl_m3_imap_pass "$M3_IMAP_PASS_FILE"
}

# spl_e1_engine <state> <subcommand>: one leg of workspace-ready-e2e.py; its
# JSON line goes to <state>/<subcommand>.json
spl_e1_engine() {
  python3 "$APP_PATH/$SPL_ORG_APP-orc/src/bash/scripts/workspace-ready-e2e.py" "$2" >"$1/$2.json" 2>"$1/$2.err"
}

# spl_e1_t <state> -> seconds since t0 (the create)
spl_e1_t() {
  local t0
  t0="$(sed -n 's/^t0=//p' "$1/run.env")"
  echo $(( $(date +%s) - t0 ))
}

# spl_e1_step <state> <U> <PASS|FAIL> <evidence>: one result line, logged
spl_e1_step() {
  local t
  t="$(spl_e1_t "$1")"
  printf '%s\t%s\t%s\t%s\n' "$2" "$3" "$t" "$4" >>"$1/results.tsv"
  do_log "$3 $2 +${t}s $4"
  [[ "$3" == PASS ]]
}

# spl_e1_ready <state>: one readiness read to <state>/ready.json; the first
# time a step reads its good state is kept in <state>/seen.tsv (step, t)
spl_e1_ready() {
  local st="$1" slug step t
  slug="$(sed -n 's/^slug=//p' "$st/run.env")"
  spl_e1_op_call "$st" GET "/v1/operator/workspaces/$slug/readiness" && [[ "$SPL_HUB_OP_STATUS" == 200 ]] || return 1
  printf '%s\n' "$SPL_HUB_OP_BODY" >"$st/ready.json"
  t="$(spl_e1_t "$st")"
  while read -r step; do
    grep -q "^$step	" "$st/seen.tsv" || printf '%s\t%s\n' "$step" "$t" >>"$st/seen.tsv"
  done < <(jq -r '.steps[]? | select(
      (.step == "invite" and .state == "accepted") or (.step == "host" and .state == "ready") or
      (.step == "docs" and .state == "ok") or (.step == "pin" and .state == "ok") or
      (.step == "seats" and .state == "seated") or (.step == "first_answer" and .state == "answered")) | .step' "$st/ready.json")
}

# spl_e1_state <state> <step> -> "state; detail[; row]" of the last read
spl_e1_state() {
  jq -r --arg s "$2" '[.steps[]? | select(.step == $s)][0] // {} |
    "\(.state // "unread"); \(.detail // "")\(if (.row // "") != "" then "; row \(.row)" else "" end)"' "$1/ready.json" 2>/dev/null || echo "unread"
}

# spl_e1_wait <state> <step> <budget s>: 0 once the step reads its good state
# (seen.tsv), 1 when the budget ends first
spl_e1_wait() {
  local st="$1" step="$2" end
  end=$(( $(date +%s) + $3 ))
  while :; do
    spl_e1_ready "$st" || do_log "WARN the readiness read failed (${SPL_HUB_OP_STATUS:-no answer}); read again"
    grep -q "^$step	" "$st/seen.tsv" && return 0
    (( $(date +%s) < end )) || return 1
    sleep "${E1_POLL:-20}"
  done
}

# spl_e1_u1 <state> <slug> <email>: the create through the operator route
spl_e1_u1() {
  local st="$1" body inv mail ev
  body="$(jq -cn --arg i "$2" --arg e "$3" '{id: $i, display_name: "Readiness check", first_admin_email: $e, first_admin_role: "admin"}')"
  spl_e1_op_call "$st" POST /v1/operator/workspaces "$body" || { spl_e1_step "$st" U1 FAIL "no answer from the operator route"; return 1; }
  jq -n --argjson s "$SPL_HUB_OP_STATUS" --arg b "$SPL_HUB_OP_BODY" '{status: $s, body: ($b | try fromjson catch $b | if type == "object" then del(.root_private_key) else . end)}' >"$st/create.json"
  inv="$(jq -r '.body.invite.status // "none"' "$st/create.json")"
  mail="$(jq -r '.body.invite.mail // "none"' "$st/create.json")"
  ev="status $SPL_HUB_OP_STATUS, invite $inv, mail $mail, box_wui_pin $(jq -r '.body.box_wui_pin.status // "none"' "$st/create.json")"
  [[ "$SPL_HUB_OP_STATUS" == 201 && "$inv" == invited && "$mail" != none && ! "$mail" =~ ^(not_sent|not_configured|send_failed)$ ]] ||
    { spl_e1_step "$st" U1 FAIL "$ev"; return 1; }
  spl_e1_step "$st" U1 PASS "$ev"
}

# spl_e1_u2 <state>: the invitee reads the mail and signs in; invite accepted
spl_e1_u2() {
  local st="$1"
  spl_e1_engine "$st" accept || { spl_e1_step "$st" U2 FAIL "accept: $(cat "$st/accept.json" 2>/dev/null)"; return 1; }
  spl_e1_wait "$st" invite "${E1_STEP_WAIT:-300}" || { spl_e1_step "$st" U2 FAIL "invite: $(spl_e1_state "$st" invite)"; return 1; }
  spl_e1_step "$st" U2 PASS "mail after $(jq -r .mail_after_s "$st/accept.json") s, signed in, invite accepted"
}

# spl_e1_u3 <state>: the host is ready, then a sign-in on it (target 60 min)
spl_e1_u3() {
  local st="$1" t tgt
  spl_e1_wait "$st" host "${E1_HOST_WAIT:-5400}" ||
    { spl_e1_step "$st" U3 FAIL "host: $(spl_e1_state "$st" host) (the operator page shows the same)"; return 1; }
  spl_e1_engine "$st" signin-host || { spl_e1_step "$st" U3 FAIL "host ready, sign-in: $(cat "$st/signin-host.json" 2>/dev/null)"; return 1; }
  t="$(awk -F'\t' '$1 == "host" { print $2 }' "$st/seen.tsv")"
  tgt="within the 60 min target"; (( t <= 3600 )) || tgt="OVER the 60 min target"
  spl_e1_step "$st" U3 PASS "host ready at +${t}s ($tgt), signed in on the address, no hop"
}

# spl_e1_u4 <state>: Docs on the address
spl_e1_u4() {
  local st="$1"
  spl_e1_wait "$st" docs "${E1_STEP_WAIT:-300}" || { spl_e1_step "$st" U4 FAIL "docs: $(spl_e1_state "$st" docs)"; return 1; }
  spl_e1_engine "$st" docs || { spl_e1_step "$st" U4 FAIL "docs store ok, the member's read: $(cat "$st/docs.json" 2>/dev/null)"; return 1; }
  spl_e1_step "$st" U4 PASS "docs ok, the member's read answers 200"
}

# spl_e1_u5 <state>: a member post, signed for the boxes
spl_e1_u5() {
  local st="$1"
  spl_e1_engine "$st" post || { spl_e1_step "$st" U5 FAIL "post: $(cat "$st/post.json" 2>/dev/null)"; return 1; }
  spl_e1_wait "$st" pin "${E1_STEP_WAIT:-300}" || { spl_e1_step "$st" U5 FAIL "pin: $(spl_e1_state "$st" pin)"; return 1; }
  spl_e1_step "$st" U5 PASS "posted and acked; pin: $(spl_e1_state "$st" pin)"
}

# spl_e1_u6 <state>: an agent answers within E1_ANSWER_WAIT of the post (R4);
# the seats' time against R1's 5 minutes is reported with it
spl_e1_u6() {
  local st="$1" posted at ans seats r1
  posted="$(jq -r '.posted_at' "$st/post.json")"
  spl_e1_wait "$st" first_answer "${E1_ANSWER_WAIT:-180}" ||
    { spl_e1_step "$st" U6 FAIL "first_answer: $(spl_e1_state "$st" first_answer); seats: $(spl_e1_state "$st" seats)"; return 1; }
  at="$(jq -r '[.steps[] | select(.step == "first_answer")][0].at // ""' "$st/ready.json")"
  ans=$(( $(date -u -d "$at" +%s 2>/dev/null || date +%s) - posted ))
  seats="$(awk -F'\t' '$1 == "seats" { print $2 }' "$st/seen.tsv")"
  r1="seats seated at +${seats:-?}s"
  [[ -n "$seats" ]] && (( seats > 300 )) && r1="$r1, OVER R1's 5 min"
  (( ans <= ${E1_ANSWER_WAIT:-180} )) || { spl_e1_step "$st" U6 FAIL "answered ${ans}s after the post, over ${E1_ANSWER_WAIT:-180}s; $r1"; return 1; }
  spl_e1_step "$st" U6 PASS "answered ${ans}s after the post; $r1"
}

# spl_e1_report <state>: the result lines, one per step, for the commit body
spl_e1_report() {
  [[ -s "$1/results.tsv" ]] || return 0
  do_log "INFO E1 results (seconds since the create), $1/results.tsv:"
  awk -F'\t' '{ printf "  %s %s +%ss %s\n", $1, $2, $3, $4 }' "$1/results.tsv"
}

# spl_e1_teardown <state>: the run's workspace goes, then its host (wf 40) and
# its overlay line. Only the run's own slug (rdy-<8 hex>) is ever touched.
spl_e1_teardown() {
  local st="$1" slug tok mapped
  slug="$(sed -n 's/^slug=//p' "$st/run.env")"
  [[ "$slug" =~ ^rdy-[0-9a-f]{8}$ ]] || { do_log "FATAL teardown: $st/run.env holds no E1 slug"; return 1; }
  tok="$(spl_private_token "$slug")" || return 1
  mapped=0; spl_e1_cnf_names "$tok" && mapped=1
  spl_via_proxy _spl_e1_delete_sql "$slug" "$mapped" >/dev/null 2>&1 ||
    { do_log "FATAL teardown: the workspace delete failed (its output withheld)"; return 1; }
  do_log "OK teardown: the workspace row is deleted (host mapped on trunk: $mapped)"
  if (( mapped )); then
    spl_e1_wait_removed "$st" "$slug" "$tok" ||
      { do_log "WARN teardown: wf 40 has not removed the host yet; resume: ENV=dev E1_CMD=teardown E1_RUN_ID=$(basename "$st") DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e"; return 1; }
  fi
  [[ "$tok" != "$slug" ]] || { do_log "OK teardown: no overlay line to drop"; return 0; }
  spl_e1_overlay_drop "$tok" "$slug"
}

# spl_e1_cnf_names <placeholder>: trunk's dev cnf maps it (env.dns.mapped_tenants)
spl_e1_cnf_names() {
  git -C "$APP_PATH" fetch -q origin master 2>/dev/null || do_log "WARN git fetch failed: trunk's cnf read as last fetched"
  git -C "$APP_PATH" show "origin/master:$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV.env.yaml" 2>/dev/null |
    yq -r '.env.dns.mapped_tenants // [] | .[]' | grep -xF "$1" >/dev/null
}

# spl_e1_wait_removed <state> <slug> <placeholder>: the host row is removed and
# trunk's cnf no longer maps the placeholder, within E1_TEARDOWN_WAIT
spl_e1_wait_removed() {
  local end out
  end=$(( $(date +%s) + ${E1_TEARDOWN_WAIT:-3600} ))
  while :; do
    out="$(spl_via_proxy _spl_e1_host_sql "$2" 2>/dev/null | awk '$1 == "host" { print $2 }' | tail -1)"
    [[ "$out" == removed || "$out" == none ]] && ! spl_e1_cnf_names "$3" && { do_log "OK teardown: wf 40 removed the host"; return 0; }
    (( $(date +%s) < end )) || return 1
    sleep "${E1_POLL:-20}"
  done
}

# spl_e1_overlay_drop <placeholder> <slug>: drop that one workspaces: line under
# the overlay lock, then mark the reserve unpublished (its next cron run syncs
# the box users and sets the secret) and forget its dispatch of the
# placeholder, so a reused number is dispatched again (tasks.md N4)
spl_e1_overlay_drop() {
  local tok="$1" slug="$2" f rs
  f="$(spl_private_cnf_path)"
  (
    umask 077
    exec {lk}>"$f.lock" || exit 1
    flock -w "${SPL_PRIVATE_LOCK_WAIT:-30}" "$lk" || { do_log "FATAL teardown: another writer holds $f.lock"; exit 1; }
    awk -v k="  $tok: $slug" 'index($0, k) == 1 && (length($0) == length(k) || substr($0, length(k) + 1, 1) ~ /[ \t]/) { next } { print }' \
      "$f" >"$f.tmp.$$" && chmod 600 "$f.tmp.$$" && mv -f "$f.tmp.$$" "$f" || { rm -f "$f.tmp.$$"; exit 1; }
  ) || return 1
  [[ "$(spl_private_token "$slug")" == "$slug" ]] || { do_log "FATAL teardown: the overlay still maps $tok"; return 1; }
  rs="${RESERVE_STATE_DIR:-}"
  [[ -n "$rs" ]] || spl_var_app_subdir rs tenant-host-reserve || { do_log "FATAL teardown: no reserve state dir (set RESERVE_STATE_DIR)"; return 1; }
  mkdir -p "$rs" && touch "$rs/unpublished" || return 1
  if [[ -f "$rs/dispatched" ]]; then
    grep -vxF "$ENV $tok" "$rs/dispatched" >"$rs/dispatched.tmp.$$"; mv -f "$rs/dispatched.tmp.$$" "$rs/dispatched"
  fi
  do_log "OK teardown: $tok dropped from the overlay; the reserve cron publishes the secret on its next run"
}

_spl_e1_delete_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" -v mapped="$2" <<'SQL'
BEGIN;
SET LOCAL app.rls_scope = 'operator';
DELETE FROM tenants WHERE tenant_id = :'t';
UPDATE tenant_hosts SET status = 'removed', detail = 'E1 workspace deleted before any address existed', updated_at = now()
 WHERE tenant_id = :'t' AND :'mapped' = '0' AND status IN ('pending', 'failed', 'removing');
COMMIT;
SQL
}

_spl_e1_host_sql() {
  PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
    psql -X -q -At -F ' ' -v ON_ERROR_STOP=1 -v t="$1" <<'SQL'
BEGIN TRANSACTION READ ONLY;
SET LOCAL app.rls_scope = 'operator';
SELECT 'host', coalesce((SELECT status FROM tenant_hosts WHERE tenant_id = :'t'), 'none');
ROLLBACK;
SQL
}
