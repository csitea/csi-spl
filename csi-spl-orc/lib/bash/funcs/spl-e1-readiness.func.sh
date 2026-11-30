#!/bin/bash
# spl-e1-readiness.func.sh: the shared legs of do_spl_workspace_ready_e2e (spec 158 row E1): the operator
# call, the engine, and the readiness reads its steps wait on.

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
