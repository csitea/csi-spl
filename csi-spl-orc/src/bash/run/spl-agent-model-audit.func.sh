#!/bin/bash
#------------------------------------------------------------------------------
# @description The daily model audit (spec 184 section 11, SPL-7759; owner
# @description HUM-10 msg 5d24fb2f "this should not repeat", c-003 msg
# @description c982eabd): a non-intelligence check, run from cron on every box
# @description (box-crons manifest row agent-model-audit), no agent session.
# @description Per vendor with a log reader (agy, claude) it posts ONE line in
# @description the #alerts channel when (1) the CLI's signed-in account changed
# @description since the last run (sha256/8 of the address, never the address;
# @description a claude move between two trusted accounts, the Auth Replicator's
# @description SPL-8387 go, is one INFO line and no alert, SPL-8512),
# @description or (2) a seat's session log holds model calls of the last
# @description MODEL_AUDIT_HOURS that the cnf does not name (env.box.agent_model
# @description default and by_kind cells, and for agy the agy_fallback models):
# @description "<seat> ran <model> x<calls>". A vendor whose cnf names no model
# @description checks no calls. Dry run unless DRY_RUN=0 (prints the lines,
# @description writes no state). A post that fails is retried next run.
# @param MODEL_AUDIT_VENDORS (optional) - default "agy claude"
# @param MODEL_AUDIT_HOURS (optional) - the window of calls read, default 24
# @param MODEL_AUDIT_STATE (optional) - the account state file, default $XDG_STATE_HOME/csi-spl/agent-model-audit.tsv
# @param MODEL_AUDIT_CMD (optional, tests) - replaces the #alerts post: the line on stdin, exit 0 = posted
# @param SPOOL_AGENT_MODEL_CNF (optional) - the cnf, default this checkout's all.env.yaml
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ./run -a do_spl_agent_model_audit
# @example DRY_RUN=0 ./run -a do_spl_agent_model_audit
#------------------------------------------------------------------------------
do_spl_agent_model_audit() {
  local dry="${DRY_RUN:-1}" hours="${MODEL_AUDIT_HOURS:-24}" v line lines="" bad=0 feat
  local st="${MODEL_AUDIT_STATE:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/agent-model-audit.tsv}"
  local -A was=() now=()
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$hours" =~ ^[0-9]{1,4}$ ]] || { do_log "FATAL MODEL_AUDIT_HOURS must be whole hours, got: '$hours'"; return 1; }
  feat="${PROJ_PATH:-${APP_PATH:-}/csi-spl-orc}/src/bash/features/spawn-agents"
  # shellcheck source=/dev/null
  . "$feat/lib/spool-env.inc.sh" && . "$feat/lib/model-guard.inc.sh" || return 1
  SPOOL_ENV_NO_BINS=1 spool_env_resolve
  [[ -n "${MODEL_AUDIT_CMD:-}" ]] || spl_lane_init || return 1
  if [[ -r "$st" ]]; then
    while IFS=$'\t' read -r v line; do [[ "$v" =~ ^[a-z]+$ ]] && was[$v]="$line"; done <"$st"
  fi
  for v in ${MODEL_AUDIT_VENDORS:-agy claude}; do
    now[$v]="$(spool_agent_account_hash "$v" 2>/dev/null)" || now[$v]="${was[$v]:-}"
    if [[ -n "${was[$v]:-}" && -n "${now[$v]}" && "${was[$v]}" != "${now[$v]}" ]]; then
      if spl_agent_model_audit_trusted_move "$v" "${was[$v]}" "${now[$v]}"; then
        do_log "INFO the $v login moved between two trusted accounts (${was[$v]} -> ${now[$v]}, sha256/8): the Auth Replicator's move, no alert"
      else
        lines+="${lines:+$'\n'}${SPOOL_BOX_TAG:-${BOX_TAG:-this box}}: the $v login changed account (${was[$v]} -> ${now[$v]}, sha256/8); its models may differ"
      fi
    fi
    while IFS=$'\t' read -r line; do
      [[ -n "$line" ]] && { lines+="${lines:+$'\n'}$line"; bad=$((bad + 1)); }
    done < <(spl_agent_model_audit_calls "$v" "$feat" "$hours")
  done
  if [[ -z "$lines" ]]; then
    do_log "OK agent model audit: every seat ran a cnf model in the last ${hours} h; no login changed account but between trusted ones"
  elif [[ "$dry" == 1 ]]; then
    printf 'PLAN post in #alerts: %s\n' "$lines"
  elif spl_agent_model_audit_post "agent model audit (spec 184 11, SPL-7759):"$'\n'"$lines"; then
    do_log "ALERT posted in #alerts: $bad seat line(s)"
  else
    do_log "WARN the #alerts post failed; retried next run"; return 0
  fi
  [[ "$dry" == 1 ]] && return 0
  mkdir -p "$(dirname "$st")" || return 1
  for v in "${!now[@]}"; do [[ -n "${now[$v]}" ]] && printf '%s\t%s\n' "$v" "${now[$v]}"; done | sort >"$st.tmp.$$" &&
    mv -f "$st.tmp.$$" "$st"
}

# 0 when VENDOR is claude and both WAS and NOW (sha256/8 of the lower-cased
# address) are trusted accounts: _ar_trusted (the Auth Replicator's own list,
# cnf env.box.auth_replicator.trusted_accounts + the private overlay's
# claude_trusted_accounts) gives each as the full sha256 of the lower-cased
# address, so an 8-hex hash matches the first 8 hex of one of them. The
# replicator moves claude logins only; an agy change always alerts. No
# address reaches argv or a line: only hashes are compared.
spl_agent_model_audit_trusted_move() {  # VENDOR WAS NOW
  local t
  [[ "$1" == claude && "$2" =~ ^[0-9a-f]{8}$ && "$3" =~ ^[0-9a-f]{8}$ ]] || return 1
  declare -F _ar_trusted >/dev/null || return 1
  t=",$(_ar_trusted claude_trusted_accounts 2>/dev/null),"
  [[ "$t" =~ ,$2[0-9a-f]{56}, && "$t" =~ ,$3[0-9a-f]{56}, ]]
}

# The models the cnf names for VENDOR, comma-joined: the default, every
# by_kind cell, and for agy the agy_fallback models. Empty: none named.
spl_agent_model_audit_allowed() {  # VENDOR
  local cnf="${SPOOL_AGENT_MODEL_CNF:-${PROJ_PATH:-${APP_PATH:-}/csi-spl-orc}/../csi-spl-cnf/csi-spl/all.env.yaml}"
  [[ -r "$cnf" ]] || return 0
  {
    V="$1" yq -r '.env.box.agent_model as $a
      | [($a.default // {})[strenv(V)]] + [($a.by_kind // {})[] | .[strenv(V)]] | .[]' "$cnf" 2>/dev/null
    [[ "$1" != agy ]] || yq -r '(.env.box.agent_split.agy_fallback.models // [])[]' "$cnf" 2>/dev/null
  } | awk 'NF && $0 != "null" && !seen[$0]++' | paste -sd, -
}

# "<seat> ran <model> x<n>" per seat and model outside the cnf's names, from
# the agent user's logs of the last HOURS (model-audit.py, as the agent user).
spl_agent_model_audit_calls() {  # VENDOR FEAT HOURS
  local allowed since cmd
  allowed="$(spl_agent_model_audit_allowed "$1")"
  [[ -n "$allowed" ]] || return 0
  since=$(( $(date +%s) - $3 * 3600 ))
  printf -v cmd '%q ' python3 -I "$2/scripts/model-audit.py" --vendor "$1" --home "$(_mg_home)" --since "$since" --allowed "$allowed"
  if [[ -n "${SPOOL_AGENT_USER:-}" && "$SPOOL_AGENT_USER" != "$(id -un)" ]] && declare -F spool_agent_exec >/dev/null; then
    spool_agent_exec "$cmd"
  else
    eval "$cmd"
  fi | awk -F'\t' -v v="$1" -v a="$allowed" 'NF == 3 { printf "%s (%s) ran %s x%s; the cnf names %s\n", $1, v, $2, $3, a }'
}

# The #alerts post: MODEL_AUDIT_CMD replaces it, else the weekly alert's own
# post (do_spl_desk_post as the lease's orch, a box with no hub logs it).
spl_agent_model_audit_post() {  # TEXT
  if [[ -n "${MODEL_AUDIT_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $MODEL_AUDIT_CMD <<<"$1" >/dev/null
    return
  fi
  spl_weekly_alert_post "$1" model-audit
}
